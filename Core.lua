-- ATT Compass: shared state, saved settings, the background worker and game events.
local ADDON, ns = ...
_G.ATTCompass = ns

ns.db, ns.char = {}, {}
ns.session = { skipped = {} } -- "not right now", forgotten on reload
BINDING_NAME_ATTCOMPASS_TOGGLE = "Open or close the window"
BINDING_NAME_ATTCOMPASS_SKIP = "Skip to the next step"
_G["BINDING_NAME_CLICK ATTCompassRareKey:LeftButton"] = "Target who the arrow points to, or a rare that is near"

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
-- (a little more for what the arrow is waiting for)
local BUDGET_MS, URGENT_MS = 5, 8
local budget = BUDGET_MS
local jobs, order, sliceStart = {}, {}, 0
local clock = _G.debugprofilestop or function() return 0 end
local worker = CreateFrame("Frame")
worker:Hide()
worker:SetScript("OnUpdate", function(self)
	local name = order[1]
	if not name then self:Hide() return end
	local job = jobs[name]
	sliceStart, budget = clock(), job.urgent and URGENT_MS or BUDGET_MS
	local ok, result = coroutine.resume(job.thread)
	if jobs[name] ~= job then return end -- replaced while it ran
	if not ok or coroutine.status(job.thread) == "dead" then
		jobs[name] = nil
		for index, other in ipairs(order) do if other == name then table.remove(order, index) break end end
		if ok then
			ns.failed[name] = nil
			if job.done then job.done(result) end
		else
			ns.Fail(name, tostring(result))
		end
	end
end)
-- Runs func in the background. Starting a job again under the same name restarts it. An urgent one goes before the others.
function ns.Job(name, func, done, urgent)
	if not jobs[name] then table.insert(order, urgent and 1 or #order + 1, name) end
	jobs[name] = { thread = coroutine.create(func), done = done, urgent = urgent }
	worker:Show()
end
function ns.JobRunning(name) return jobs[name] ~= nil end
local ticks = 0
function ns.Breathe()
	ticks = ticks + 1
	if ticks < 15 then return end
	ticks = 0
	if clock() - sliceStart > budget and coroutine.running() then coroutine.yield() end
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
	arrow = true, model = true, arrowText = true, task = true, hints = true, travel = true, flightMap = true, hearth = true, path = true, questItem = true, nearby = true, arrowScale = 1, listScale = 1, listRows = 6, listFolded = false,
	progress = true, bagLooks = true, auction = true, rareSound = true, rareMessage = true, mapPins = true, routeLine = false, minimap = { hide = false }, sayDone = true, scale = 1,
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

-- Look again soon. Several requests in a row become one. A later one never puts off a look that is already planned: it
-- only makes sure there is another one after it.
local due, later
function ns.Changed(delay)
	if not ns.ready then return end
	local at = GetTime() + (delay or 0.6)
	if due and due <= at then later = math.max(later or 0, at) return end
	due = at
	ns.Debounce("changed", delay or 0.6, function()
		local more = later and later - GetTime()
		due, later = nil, nil
		ns.Engine.Refresh()
		if more and more > 0.05 then ns.Changed(more) end
	end)
end

-- The game says "something in the quest log changed" all the time, not what. So compare it with the last time:
-- a quest or an objective that is finished moves the arrow at once, "3/10" only changes the text below it.
local lookPlanned, lastQuests, lastCounts
local function LookAtQuests()
	lookPlanned = false
	if not ns.ready then return end
	local quests, counts = ns.Engine.QuestLog()
	if quests ~= lastQuests then ns.Changed(0.1)
	elseif counts ~= lastCounts then ns.Arrow.Update() end
	lastQuests, lastCounts = quests, counts
	ns.Changed(3) -- in case something else was meant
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
			ns.Changed(event == "OnCurrentMapIDChanged" and 0.6 or 0.1)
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
		-- (one size for everything before)
		ns.db.arrowScale = ns.db.arrowScale or ns.db.scale
		Defaults(ns.db, DEFAULTS)
		ns.db.again, ns.db.mapLine, ns.char.own, ns.char.onlyNew = nil, nil, nil, nil -- (choices of test versions)
		ns.char.hidden = ns.char.hidden or {}
		ns.char.buying = ns.char.buying or {} -- { [itemID] = { id, name, need, place } }, see Auction.lua
		ns.char.chose = ns.char.chose or {} -- { [NPC] = spell }: what you told them you want to be, false when it didn't take. See Q.CHOICES
		ns.char.mailed = ns.char.mailed or {} -- { [itemID] = { count, base } }: bought and not taken out of the mailbox yet
		ns.db.usedAt = ns.db.usedAt or {} -- { Auctioneer = { [map] = { map, x, y } } }, and Banker and Mailbox: where you used one
		ns.char.leftOut = ns.char.leftOut or {} -- { [group] = true }, see E.GROUPS
		-- (these three were one, up to 0.20.0)
		if ns.char.leftOut.special then
			for _, group in ipairs({ "mount", "pet", "toy" }) do ns.char.leftOut[group] = true end
			ns.char.leftOut.special = nil
		end
		ns.char.side, ns.db.lookAhead = nil, nil -- (from test versions)
		if ns.char.tour then ns.char.tour.done = nil end
		ns.db.progressScale, ns.db.progressPoint = nil, nil -- (the bar is part of the steps now)
		ns.db.sides = ns.db.sides or {} -- [NPC] = "Alliance" or "Horde", as seen in the game
		ns.db.onSpot = ns.db.onSpot or {} -- [quest] = whether you hand something over without accepting it, as seen in the game
		ns.db.sold = ns.db.sold or {} -- [NPC] = { [item] = whether it is for sale there }, where that differs from what Questie says
		ns.db.metAt = ns.db.metAt or {} -- [NPC] = { map, x, y }: where you met it, when everybody else had it wrong
		ns.db.soldAt = ns.db.soldAt or {} -- [NPC] = { map, x, y }, when nobody else knows where it is
		local ok, hooked = pcall(HookATT)
		if not ok then ns.Fail("att", tostring(hooked))
		elseif not hooked then ns.Fail("att", "ALL THE THINGS isn't there, or no longer offers what this addon needs.") end
		ns.Fire("LOADED")
	elseif event == "PLAYER_LOGIN" then
		ns.Fire("LOGIN")
	elseif event == "QUEST_LOG_UPDATE" then
		if not lookPlanned then
			lookPlanned = true
			C_Timer.After(0.05, LookAtQuests)
		end
	elseif event:find("^QUEST_") then
		ns.Changed(0.1)
		ns.Changed(1) -- (what a quest opens can come a moment later)
	else
		ns.Changed()
	end
end)

---------------------------------------------------------------------------
-- Options: a page of the game's own, under Options > AddOns. Every choice works at once.
---------------------------------------------------------------------------
function ns.ResetPlaces()
	ns.db.windowPoint, ns.db.arrowPoint, ns.db.listPoint = nil, nil, nil
	ns.Fire("SCALE")
end
-- key (or "head", "size", "button"), name, what it does, and the choice it depends on
local OPTIONS = {
	{ "head", "Arrow" },
	{ "arrow", "Show the arrow", "The arrow on your screen that leads you to the next step." },
	{ "model", "Show who to look for", "A picture of the creature or person next to the arrow. Click it to target and mark them.", "arrow" },
	{ "questItem", "Show the item a quest needs", "Next to the arrow, one click to use it. The game doesn't let addons change such a button in combat, so it follows when the fight is over.", "arrow" },
	{ "travel", "Lead to flights, boats and zeppelins", "When a step is far away, the arrow first leads you to the quickest ride. Off: always straight to the step.", "arrow" },
	{ "flightMap", "Show where to fly on the flight map", "At a flight master, an arrow points at the place to click. Off: only the text says where to fly.", "travel" },
	{ "hearth", "Use your Hearthstone", "When it is ready and saves you a long walk, the arrow says so and your Hearthstone lies next to it, one click to use it. Rather walk? Right-click the arrow.", "travel" },
	{ "path", "Follow the way on foot", "The arrow leads you around mountains, water and walls, and the distance is what you really walk. Routes are also planned with it. Needs Shortest Path Forever. Off, or without that addon: straight to the step.", "arrow" },
	{ "size", "Size of the arrow", "The arrow and what belongs to it.", "arrow", "arrowScale" },
	{ "head", "Steps" },
	{ "nearby", "Show the steps", "How far the zone is, every step to scroll through, and above it in boxes what you can do now. Drag it to where you want it. Off: the arrow says what to do." },
	{ "progress", "Show the progress bar", "How far you are in this zone. Click it to choose what to work on.", "nearby" },
	{ "count", "How many steps", "How many you see at once. Scroll for the rest.", "nearby", "listRows" },
	{ "size", "Size of the steps", "The boxes and the steps below them.", "nearby", "listScale" },
	{ "arrowText", "Show the details", "Which quest to pick up, what to buy, what is still missing. In the boxes, or below the arrow when the steps are hidden." },
	{ "task", "Say what a quest will ask of you", "For a quest you are about to take: also shows what it is about. Needs Questie.", "arrowText" },
	{ "hints", "Show hints from ALL THE THINGS", "For your step: what ATT adds about how to find or do something, when it has a hint.", "arrowText" },
	{ "bagLooks", "Remind me of looks in my bags", "Something dropped, but you don't have its look yet: a line below the steps says so, and at a vendor there is a button to sell it for its look. Off: what you carry still doesn't come back as a step." },
	{ "auction", "Use the auction house", "What a step wants you to hand over is a step of its own first: buy it at the auction house, when you are in a city that has one. For other steps: says when other players can sell you the item too. Right-click it and choose \"I'll buy this one\", and it goes away until you have it. At the auction house there is a list of what your zone still needs. Compass never buys anything." },
	{ "head", "Rares" },
	{ "rareSound", "Play a sound when a rare is near", "Once each time, and only for rares you still need something from. To hear and see it, type /compass testrare." },
	{ "rareMessage", "Show a message when a rare is near", "Large, at the top of the screen, and it fades by itself. It says which rare it is, and what you are missing from it." },
	{ "head", "Maps" },
	{ "mapPins", "Show steps on the world map", "Every step of \"What's next\". Click one to be guided there." },
	{ "routeLine", "Draw the route on the world map", "A gold line from step to step. Only while you follow a route: start one with \"Guide me through this zone\" in the window.", "mapPins" },
	{ "minimap", "Show the minimap button", "Without it, type /compass or use a key binding to open the window." },
	{ "head", "Window and messages" },
	{ "sayDone", "Say when something is done", "A short message above the arrow that fades by itself." },
	{ "size", "Size of the window", "The Compass window itself.", nil, "scale" },
	{ "button", "Welcome window", "Show it", "Which free addons make Compass better, what each one adds, and whether you have them.", function() ns.ShowAddons() end },
	{ "button", "Moved something out of sight?", "Put everything back", "Puts the window, the arrow and the steps back where they started." },
}
local function Get(key)
	if key == "minimap" then return not ns.db.minimap.hide end
	return ns.db[key] and true or false
end
local shownAs = {} -- what the page last knew: some choices also change elsewhere
local NEEDS = {}
for _, option in ipairs(OPTIONS) do NEEDS[option[1]] = option[1] ~= "size" and option[1] ~= "count" and option[1] ~= "button" and option[4] or nil end
-- On, and so is everything it depends on
local Works
function Works(key) return Get(key) and (not NEEDS[key] or Works(NEEDS[key])) end
-- The page only looks again at what hangs directly on a choice, not at what hangs on that: tell those too, or they stay grey
local category
local function Below(key)
	for _, option in ipairs(OPTIONS) do
		local child = option[1]
		if category and NEEDS[child] == key then
			pcall(Settings.NotifyUpdate, "ATTCompass_" .. child)
			Below(child)
		end
	end
end
local function Set(key, value)
	shownAs[key] = value
	if key == "minimap" then
		ns.db.minimap.hide = not value
		ns.Map.ShowButton(value)
	else
		ns.db[key] = value
	end
	ns.Map.Update()
	ns.Fire("TARGET")
	Below(key)
end
local function BuildOptions()
	local page, layout = Settings.RegisterVerticalLayoutCategory("ATT Compass")
	local made = {}
	for _, option in ipairs(OPTIONS) do
		local key, name, tip, needs, size = unpack(option, 1, 5)
		if key == "head" then layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(name))
		elseif key == "button" then layout:AddInitializer(CreateSettingsButtonInitializer(name, tip, size or ns.ResetPlaces, needs, true))
		else
			local row
			if key == "size" then
				local setting = Settings.RegisterProxySetting(page, "ATTCompass_" .. size, Settings.VarType.Number, name, 100,
					function() return math.floor((ns.db[size] or 1) * 100 + 0.5) end,
					function(value)
						ns.db[size] = value / 100
						ns.Fire("SCALE")
					end)
				local steps = Settings.CreateSliderOptions(60, 160, 5)
				steps:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(value) return math.floor(value + 0.5) .. "%" end)
				row = Settings.CreateSlider(page, setting, steps, tip)
			elseif key == "count" then
				local setting = Settings.RegisterProxySetting(page, "ATTCompass_" .. size, Settings.VarType.Number, name, DEFAULTS[size],
					function() return ns.db[size] end,
					function(value)
						ns.db[size] = math.floor(value + 0.5)
						ns.Fire("SCALE")
					end)
				local steps = Settings.CreateSliderOptions(3, 15, 1)
				steps:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(value) return tostring(math.floor(value + 0.5)) end)
				row = Settings.CreateSlider(page, setting, steps, tip)
			else
				shownAs[key] = Get(key)
				local setting = Settings.RegisterProxySetting(page, "ATTCompass_" .. key, Settings.VarType.Boolean, name, DEFAULTS[key] ~= false,
					function() return Get(key) end, function(value) Set(key, value) end)
				row = Settings.CreateCheckbox(page, setting, tip)
				made[key] = row
			end
			if needs and made[needs] then row:SetParentInitializer(made[needs], function() return Works(needs) end) end
		end
	end
	Settings.RegisterAddOnCategory(page)
	category = page
end
ns.On("LOADED", function()
	local ok, message = pcall(BuildOptions)
	if not ok then ns.lastError = "options: " .. tostring(message) end
end)
-- The arrow and the steps can also be hidden with a right-click: the page has to show that too
ns.On("TARGET", function()
	for _, key in ipairs({ "arrow", "nearby", "progress" }) do
		if category and shownAs[key] ~= Get(key) then
			shownAs[key] = Get(key)
			pcall(Settings.NotifyUpdate, "ATTCompass_" .. key)
			Below(key)
		end
	end
end)
function ns.HasOptions() return category ~= nil end
function ns.OpenOptions()
	if InCombatLockdown() then ns.Print("The options can't be opened in combat.") return end
	local ok = category and pcall(Settings.OpenToCategory, category:GetID())
	if not ok then ns.Print("The options page couldn't be opened. The most used choices are in the window.") end
end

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
	elseif command == "steps" or command == "progress" then
		ns.db.nearby = not ns.db.nearby
		ns.Fire("TARGET")
		ns.Print(ns.db.nearby and "Steps shown." or "Steps hidden.")
	elseif command == "scale" and tonumber(value) then
		local scale = math.max(0.6, math.min(1.6, tonumber(value)))
		ns.db.scale, ns.db.arrowScale, ns.db.listScale = scale, scale, scale
		ns.Fire("SCALE")
	elseif command == "options" or command == "config" then
		ns.OpenOptions()
	elseif command == "addons" or command == "welcome" then
		ns.ShowAddons()
	elseif command == "stop" then
		ns.Engine.StopGuiding()
		ns.Print("Stopped. Pick \"Guide me there\" on anything, or type /compass arrow, to bring the arrow back.")
	elseif command == "route" then
		local E = ns.Engine
		if ns.char.tour then E.StopTour() ns.Print("Stopped the route.")
		elseif E.here and not E.here.place.instance then E.StartTour(E.here.place) ns.Print("Guiding you through " .. E.here.place.name .. ".")
		else ns.Print("There is no route to follow here.") end
	elseif command == "testrare" then
		ns.Rares.Test()
	elseif command == "unhide" then
		ns.Engine.Unhide()
		ns.Print("Everything you hid is back.")
	elseif command == "reset" then
		ns.Engine.Unhide()
		ns.session.skipped = {}
		ns.ResetPlaces()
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
		for _, line in ipairs(E.DebugNeeds(stop)) do ns.Print(line) end
	elseif command == "help" then
		ns.Print("/compass - open the window; /compass options - all options; /compass addons - addons that make Compass better; /compass route - start or stop the route through this zone; /compass stop - stop guiding; /compass unhide - bring back everything you hid; /compass arrow - show or hide the arrow; /compass steps - show or hide the steps; /compass scale 1.1 - resize; /compass reset - undo hidden steps and moved windows; /compass testrare - try the alert for rares; /compass debug - show errors")
	else
		ATTCompass_Toggle()
	end
end
