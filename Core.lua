-- ATT Compass: shared state, saved settings, the background worker and game events.
local ADDON, ns = ...
_G.ATTCompass = ns

ns.db, ns.char = {}, {}
ns.session = { skipped = {} } -- "not right now", forgotten on reload
BINDING_NAME_ATTCOMPASS_TOGGLE = "Open or close the window"
BINDING_NAME_ATTCOMPASS_SKIP = "Skip to the next step"

function ns.Print(text) print("|cffffc83dATT Compass|r " .. text) end

-- Some values can be "secret" on this client (in combat, in instances): using them raises an error.
local issecret = _G.issecretvalue or function() return false end
function ns.Num(v)
	if v == nil or issecret(v) or type(v) ~= "number" then return nil end
	return v
end
function ns.Text(v)
	if v == nil or issecret(v) or type(v) ~= "string" or v == "" then return nil end
	return v
end

---------------------------------------------------------------------------
-- Messages between the files
---------------------------------------------------------------------------
local listeners = {}
function ns.On(name, func)
	listeners[name] = listeners[name] or {}
	table.insert(listeners[name], func)
end
function ns.Fire(name, ...)
	for _, func in ipairs(listeners[name] or {}) do func(...) end
end

---------------------------------------------------------------------------
-- Background worker: long scans run in slices so the game never stutters.
-- (never yield inside a pcall: the game's Lua can't do that)
---------------------------------------------------------------------------
ns.failed = {} -- [job name] = error, until the same job works again
-- Says it once in chat; the window explains the rest
local told
function ns.Fail(name, message)
	ns.failed[name], ns.lastError = message, message
	if ns.db.debug then ns.Print("|cffff6060" .. message .. "|r")
	elseif not told then
		told = true
		ns.Print("Something went wrong while reading ATT, so what you see may not be complete. Type /reload. If it comes back, /compass debug shows the error.")
	end
	ns.Fire("FAILED", name)
end
local BUDGET_MS = 5
local jobs, order, sliceStart = {}, {}, 0
local clock = _G.debugprofilestop or function() return 0 end
local worker = CreateFrame("Frame")
worker:Hide()
worker:SetScript("OnUpdate", function(self)
	local name = order[1]
	if not name then self:Hide() return end
	local job = jobs[name]
	sliceStart = clock()
	local ok, result = coroutine.resume(job.thread)
	if jobs[name] ~= job then return end -- replaced while it ran
	if not ok or coroutine.status(job.thread) == "dead" then
		jobs[name] = nil
		table.remove(order, 1)
		if ok then
			ns.failed[name] = nil
			if job.done then job.done(result) end
		else
			ns.Fail(name, tostring(result))
		end
	end
end)
-- Runs func in the background. Starting a job again under the same name restarts it.
function ns.Job(name, func, done)
	if not jobs[name] then table.insert(order, name) end
	jobs[name] = { thread = coroutine.create(func), done = done }
	worker:Show()
end
function ns.JobRunning(name) return jobs[name] ~= nil end
local ticks = 0
function ns.Breathe()
	ticks = ticks + 1
	if ticks < 15 then return end
	ticks = 0
	if clock() - sliceStart > BUDGET_MS and coroutine.running() then coroutine.yield() end
end

-- Calls func once, 'delay' seconds after the last request
local pending = {}
function ns.Debounce(name, delay, func)
	local token = {}
	pending[name] = token
	C_Timer.After(delay, function()
		if pending[name] == token then
			pending[name] = nil
			func()
		end
	end)
end

---------------------------------------------------------------------------
-- Start-up and events
---------------------------------------------------------------------------
local DEFAULTS = {
	arrow = true, scale = 1, minimap = {}, mapPins = true, sayDone = true, progress = true,
	kinds = { quest = true, explore = true, flight = true, look = true, recipe = true, special = true, reputation = true, achievement = true, title = true, other = true },
}
local function Defaults(target, source)
	for key, value in pairs(source) do
		if type(value) == "table" then
			if type(target[key]) ~= "table" then target[key] = {} end
			Defaults(target[key], value)
		elseif target[key] == nil then
			target[key] = value
		end
	end
end

-- Look again soon. Several requests in a row become one, but it never waits longer than MAX_WAIT:
-- the quest log can report changes without a pause.
local MAX_WAIT = 3
local firstAsked, due
function ns.Changed(delay)
	if not ns.ready then return end
	local now = GetTime()
	firstAsked = firstAsked or now
	local at = math.min(now + (delay or 0.6), firstAsked + MAX_WAIT)
	if due and due <= now + 0.1 then return end -- one is about to happen anyway
	due = at
	ns.Debounce("changed", math.max(0, at - now), function()
		firstAsked, due = nil, nil
		ns.Engine.Refresh()
	end)
end

local function HookATT()
	local att = _G.ATTC or _G.AllTheThings
	if not (att and att.AddEventHandler) then return false end
	ns.att = att
	-- ATT says when its own data is complete; everything before that would be half a list
	local function Ready()
		if ns.ready then return end
		ns.ready = true
		ns.Fire("READY")
	end
	att.AddEventHandler("OnRefreshComplete", function()
		Ready()
		ns.Engine.Forget()
		ns.Engine.ForgetIndex() -- also comes after a change in ATT's settings
		ns.Changed(0.3)
	end)
	for _, event in ipairs({ "OnThingCollected", "OnThingRemoved", "OnCurrentMapIDChanged", "OnPlayerLevelUp" }) do
		att.AddEventHandler(event, function()
			if event ~= "OnCurrentMapIDChanged" then ns.Engine.Forget() end
			ns.Changed()
		end)
	end
	-- in case that message was missed
	C_Timer.After(60, function()
		if not ns.ready and att.CurrentMapID and att.SearchForObject("mapID", 1420, "key") then
			Ready()
			ns.Changed(0)
		end
	end)
	return true
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
for _, event in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do
	pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, arg)
	if event == "ADDON_LOADED" then
		if arg ~= ADDON then return end
		ATTCompassDB = ATTCompassDB or {}
		ATTCompassCharDB = ATTCompassCharDB or {}
		ns.db, ns.char = ATTCompassDB, ATTCompassCharDB
		-- (these three were part of "Everything else" before)
		local kinds = type(ns.db.kinds) == "table" and ns.db.kinds
		if kinds and kinds.other == false and kinds.reputation == nil then
			kinds.reputation, kinds.achievement, kinds.title = false, false, false
		end
		Defaults(ns.db, DEFAULTS)
		ns.char.hidden = ns.char.hidden or {}
		ns.db.sides = ns.db.sides or {} -- [NPC] = "Alliance" or "Horde", as seen in the game
		local ok, hooked = pcall(HookATT)
		if not ok then ns.Fail("att", tostring(hooked))
		elseif not hooked then ns.Fail("att", "ALL THE THINGS isn't there, or no longer offers what this addon needs.") end
		ns.Fire("LOADED")
	elseif event == "PLAYER_LOGIN" then
		ns.Fire("LOGIN")
	elseif event == "QUEST_LOG_UPDATE" then
		ns.Changed(1.5) -- fires constantly
	else
		ns.Changed()
	end
end)

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
function ATTCompass_Toggle() ns.Window.Toggle() end
function ATTCompass_SkipStep() ns.Engine.SkipTarget() end

SLASH_ATTCOMPASS1 = "/compass"
SlashCmdList.ATTCOMPASS = function(message)
	local command, value = (message or ""):lower():match("^(%S*)%s*(.-)$")
	if command == "arrow" then
		ns.db.arrow = not ns.db.arrow
		ns.Fire("TARGET")
		ns.Print(ns.db.arrow and "Arrow shown." or "Arrow hidden.")
	elseif command == "progress" then
		ns.db.progress = not ns.db.progress
		ns.Fire("TARGET")
		ns.Print(ns.db.progress and "Progress bar shown." or "Progress bar hidden.")
	elseif command == "scale" and tonumber(value) then
		ns.db.scale = math.max(0.6, math.min(1.6, tonumber(value)))
		ns.Fire("SCALE")
	elseif command == "stop" then
		ns.Engine.StopGuiding()
		ns.Print("Stopped. Pick \"Guide me there\" on anything, or type /compass arrow, to bring the arrow back.")
	elseif command == "route" then
		local E = ns.Engine
		if ns.char.tour then E.StopTour() ns.Print("Stopped the route.")
		elseif E.here and not E.here.place.instance then E.StartTour(E.here.place) ns.Print("Guiding you through " .. E.here.place.name .. ".")
		else ns.Print("There is no route to follow here.") end
	elseif command == "unhide" then
		ns.Engine.Unhide()
		ns.Print("Everything you hid is back.")
	elseif command == "reset" then
		ns.Engine.Unhide()
		ns.session.skipped = {}
		ns.db.windowPoint, ns.db.arrowPoint, ns.db.progressPoint = nil, nil, nil
		ns.Fire("SCALE")
		ns.Changed(0)
		ns.Print("Window positions and everything you hid are back.")
	elseif command == "debug" then
		ns.db.debug = not ns.db.debug
		ns.Print("Debug " .. (ns.db.debug and "on." or "off.") .. (ns.lastError and (" Last error: " .. ns.lastError) or " No errors so far."))
		local E = ns.Engine
		local stop, me = E.target, E.PlayerWorld()
		ns.Print(("Zone %s (%s), step: %s, position %s, distance %s, you %s, facing %s"):format(
			E.here and E.here.place.name or "none", tostring(ns.att and ns.att.CurrentMapID), stop and E.Instruction(stop) or "none",
			stop and stop.point and table.concat(stop.point, " ") or "none", stop and stop.distance and ns.Theme.Yards(stop.distance) or "none",
			me and "known" or "unknown", ns.Num(GetPlayerFacing and GetPlayerFacing()) and "known" or "unknown"))
	elseif command == "help" then
		ns.Print("/compass - open the window; /compass route - start or stop the route through this zone; /compass stop - stop guiding; /compass unhide - bring back everything you hid; /compass arrow - show or hide the arrow; /compass progress - show or hide the progress bar; /compass scale 1.1 - resize; /compass reset - undo hidden steps and moved windows; /compass debug - show errors")
	else
		ATTCompass_Toggle()
	end
end
