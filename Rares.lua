-- Rares you left out of your steps. They are often not there, so Compass doesn't send you to them. It only tells you
-- which ones to look out for where you are, and when one is really there it is a step after all.
local _, ns = ...
local E = ns.Engine
local R = {}
ns.Rares = R

local CLOSE, LEAVES = 150, 225 -- yards to where it can be, to look out for it
local GONE = 20       -- seconds until one that is out of sight is no longer a step
local GONE_GOING = 180 -- the same for the one you are on your way to: a hill in between is no reason to give up
local missing = {}    -- [npc] = { id, things, points }: what you miss from the rares of this zone
local seen = {}       -- [npc] = the step for one that is there
local dead = {}       -- [guid]: another one of the same kind has a guid of its own
local plates = {}     -- [unit]: the name plates on screen
local around = {}     -- the ones that spawn around here

-- (the game hides some values in some situations: then it is as if it didn't say)
local function Known(value)
	if issecretvalue and issecretvalue(value) then return nil end
	return value
end
local function Creature(guid)
	guid = ns.Text(guid)
	if not guid then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	return (kind == "Creature" or kind == "Vehicle") and tonumber(id) or nil, guid
end

-- What you miss from which rare here. Only while they are left out: otherwise they are ordinary steps
local function Collect()
	missing = {}
	local report = E.here
	if not (report and E.IsLeftOut("rare")) or report.place.instance then return end
	for _, thing in ipairs(report.things) do
		if thing.rare and thing.whoKind == "n" and thing.whoID and thing.status ~= "locked" and thing.status ~= "other" and thing.status ~= "season" and thing.status ~= "item" and thing.status ~= "closed" and not thing.leave
			and ns.db.kinds[thing.kind] ~= false and not E.Hidden(thing) and not E.Collected(thing.o) and not ns.Auction.Away(thing) and E.InGroup(thing, report.place, "rare") then
			local rare = missing[thing.whoID]
			if not rare then
				rare = { id = thing.whoID, things = {}, points = thing.points }
				missing[thing.whoID] = rare
			end
			rare.points = rare.points or thing.points
			rare.things[#rare.things + 1] = thing
		end
	end
end

-- The ones that spawn close to you, closest first
local function LookAround(me)
	local list, listed = {}, {}
	for _, one in ipairs(around) do listed[one.id] = true end
	for id, rare in pairs(me and missing or {}) do
		local _, distance = E.Nearest(rare.points, me)
		-- (a bit further before it leaves again, or it comes and goes along the edge)
		if distance and distance <= (listed[id] and LEAVES or CLOSE) and not seen[id] then list[#list + 1] = { id = id, rare = rare, distance = distance } end
	end
	table.sort(list, function(a, b) return a.distance < b.distance end)
	return list
end

local function Say()
	ns.Fire("RARES")
end
local function Same(a, b)
	if #a ~= #b then return false end
	for _, one in ipairs(a) do
		local there = false
		for _, other in ipairs(b) do there = there or other.id == one.id end
		if not there then return false end
	end
	return true
end
local function Update()
	local list = LookAround(E.PlayerWorld())
	local same = Same(list, around)
	-- (in the order they were, so the names don't trade places while you walk)
	if not same then around = list end
	return not same
end

local function Forget(id, isDead)
	local stop = seen[id]
	if not stop then return end
	seen[id] = nil
	if E.target and E.target.key == stop.key then E.BackFromRare() end
	if isDead then ns.Changed(1) end
end
local function There(id, guid, map, x, y, marked, name)
	local rare = missing[id]
	if not (rare and x and y) or dead[guid] then return false end
	local stop, new = seen[id], false
	if not stop then
		local lead = {}
		for key, value in pairs(rare.things[1]) do lead[key] = value end
		-- (it is right there, so also the ones nobody has a place for)
		lead.status, lead.reason, lead.note = "ready", nil, nil
		stop = { key = "seen:" .. id, lead = lead, who = lead.who or E.NPCName(id), unlocks = 0, foreign = true, seen = true, place = E.here.place }
		seen[id], new = stop, true
	end
	stop.things, stop.guid, stop.at, stop.marked = rare.things, guid, GetTime(), marked
	stop.mob = ns.Text(name) or stop.mob or E.NPCName(id)
	stop.points = { { map, x * 100, y * 100 } }
	stop.lead.points = stop.points
	return new
end

-- The game marks a rare on the minimap when it is close. That also says where it is
local function ReadMarks()
	local new = false
	local map = E.here and E.here.place.map
	local ok, marks = pcall(function() return C_VignetteInfo.GetVignettes() end)
	for _, mark in ipairs(map and ok and type(marks) == "table" and marks or {}) do
		local fine, info = pcall(C_VignetteInfo.GetVignetteInfo, mark)
		local id, guid = Creature(fine and info and info.objectGUID)
		if id and missing[id] then
			if Known(info.isDead) then
				dead[guid] = true
				Forget(id, true)
			else
				local found, position = pcall(C_VignetteInfo.GetVignettePosition, mark, map)
				if found and position then
					local x, y = position:GetXY()
					new = There(id, guid, map, ns.Num(x), ns.Num(y), true, info.name) or new
				end
			end
		end
	end
	return new
end
-- One you see yourself, by its name plate, under the mouse or as your target: then it is about where you are
local function ReadUnit(unit)
	local ok, text = pcall(UnitGUID, unit)
	local id, guid = Creature(ok and text)
	if not (id and missing[id]) then return false end
	if Known(UnitIsDead(unit)) then
		dead[guid] = true
		Forget(id, true)
		return true
	end
	local stop = seen[id]
	-- (a mark on the minimap knows better where it is)
	if stop and stop.marked and GetTime() - stop.at < 3 then return false end
	local map = E.here.place.map
	local found, position = pcall(C_Map.GetPlayerMapPosition, map, "player")
	if not (found and position) then return false end
	local x, y = position:GetXY()
	local fine, name = pcall(UnitName, unit)
	return There(id, guid, map, ns.Num(x), ns.Num(y), false, fine and name or nil)
end

local ticking = false
local function Tick()
	ticking = false
	if next(seen) == nil then return end
	local before = {}
	for id in pairs(seen) do before[id] = true end
	ReadMarks()
	for unit in pairs(plates) do ReadUnit(unit) end
	local now, me = GetTime(), E.PlayerWorld()
	for id in pairs(before) do
		local stop = seen[id]
		if stop then
			local going = E.target and E.target.key == stop.key
			if not missing[id] or now - stop.at > (going and GONE_GOING or GONE) then Forget(id) end
		end
	end
	for _, stop in pairs(seen) do stop.point, stop.distance = E.Nearest(stop.points, me) end
	if next(seen) == nil then Update() end
	Say()
	if next(seen) ~= nil then
		ticking = true
		C_Timer.After(1, Tick)
	end
end
local function Watch()
	if next(seen) == nil or ticking then return end
	Tick()
end

-- What a click on it does: target it and put the skull on it. (when it is too far away for that nothing is targeted, so
-- the skull can't end up on something else)
function R.Macro(stop)
	local name = stop and stop.mob and stop.mob:gsub("[%c;%[%]]", "")
	return name and name ~= "" and "/cleartarget\n/targetexact " .. name .. "\n/tm 0\n/tm 8" or nil
end
-- Whether it is your target now. nil when the game doesn't say
function R.IsTargeted(stop)
	local ok, there = pcall(UnitExists, "target")
	there = Known(there)
	if not ok or there == nil then return nil end
	if not there then return false end
	local fine, text = pcall(UnitGUID, "target")
	local id = Creature(fine and text)
	if not id then return nil end
	return stop.key == "seen:" .. id
end

-- For the steps panel and the map
function R.Seen()
	local list = {}
	for _, stop in pairs(seen) do if not ns.session.skipped[stop.key] then list[#list + 1] = stop end end
	table.sort(list, function(a, b) return a.key < b.key end)
	return list
end
function R.Around()
	local list = {}
	for _, one in ipairs(around) do list[#list + 1] = { id = one.id, name = E.NPCName(one.id) or "a rare", things = one.rare.things, points = one.rare.points } end
	return list
end

ns.On("UPDATED", function()
	Collect()
	for id in pairs(seen) do if not missing[id] then Forget(id) end end
	ReadMarks()
	Update()
	Say()
	Watch()
end)
ns.On("MOVED", function() if Update() then Say() end end)
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "VIGNETTE_MINIMAP_UPDATED", "VIGNETTES_UPDATED", "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "UPDATE_MOUSEOVER_UNIT", "PLAYER_TARGET_CHANGED", "UNIT_DIED" }) do
		pcall(eyes.RegisterEvent, eyes, event)
	end
	eyes:SetScript("OnEvent", function(_, event, unit)
		if event == "NAME_PLATE_UNIT_REMOVED" then plates[unit] = nil return end
		if event == "NAME_PLATE_UNIT_ADDED" then plates[unit] = true end
		if next(missing) == nil then return end
		if event == "UNIT_DIED" then
			local id, guid = Creature(unit)
			if id and seen[id] and seen[id].guid == guid then
				dead[guid] = true
				Forget(id, true)
				Update()
				Say()
			end
			return
		end
		local fine, new
		if event:find("^VIGNETTE") then fine, new = pcall(ReadMarks)
		else fine, new = pcall(ReadUnit, event == "NAME_PLATE_UNIT_ADDED" and unit or event == "PLAYER_TARGET_CHANGED" and "target" or "mouseover") end
		if not fine then ns.lastError = tostring(new) return end
		if new then
			Update()
			Say()
		end
		Watch()
	end)
end)
