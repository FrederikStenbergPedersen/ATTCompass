-- The way on foot. The addon Shortest Path Forever knows where you can walk; Compass only asks it, and follows the answer
-- with its own arrow. Without that addon, or without an answer, the arrow points straight at the step as always.
local _, ns = ...
local E = ns.Engine
local P = {}
ns.Path = P

local OWNER = "ATTCompass"
local SAME, NEARBY = 5, 60  -- yards: still the same goal; close enough to keep the old way until the new one is here
local STRAY = 25            -- yards beside the way before asking for a new one
local AHEAD = 10            -- yards: the arrow points at the first bend at least this far on
local BACK, ON = 40, 80     -- yards along the way to look for where you are: a way that doubles back can't confuse it
local SOON, LATER = 3, 30   -- seconds until asking again: not possible right now, or there is no way
-- (it says these when it can't answer yet)
local WAIT = { combat = true, loading = true, floor = true, unavailable = true }

local route           -- { goal, spots, along = yards from the start of each, at = the piece you are on }
local asked           -- { goal, since } while waiting for an answer
local pause, paused = 0, nil -- no question before this moment, for this goal

local function Away(a, b) return math.sqrt((a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2) end
local function Close(a, b, yards) return a and b and a[1] == b[1] and Away(a, b) <= yards end

local function Finder()
	local api = type(_G.ShortestPathForever) == "table" and _G.ShortestPathForever.API
	if type(api) ~= "table" or api.version ~= 2 or (tonumber(api.minor) or 0) < 13 then return nil end
	return type(api.WalkPath) == "function" and api.WalkPath or nil
end
function P.Ready() return Finder() ~= nil end
function P.Reset() route, asked, pause, paused = nil, nil, 0, nil end

-- A place in the world as a map with 0 to 1 on it, which is how you ask
local function Place(world)
	if not C_Map.GetMapPosFromWorldPos then return nil end
	local ok, map, position = pcall(C_Map.GetMapPosFromWorldPos, world[1], CreateVector2D(world[2], world[3]))
	map = ok and ns.Num(map)
	if not (map and position) then return nil end
	local x, y = position:GetXY()
	x, y = ns.Num(x), ns.Num(y)
	return x and y and { map = map, x = x, y = y } or nil
end
local function Take(goal, path)
	local spots, along = {}, {}
	for index, bend in ipairs(type(path) == "table" and path.waypoints or {}) do
		local ok, continent, position = pcall(C_Map.GetWorldPosFromMapPos, bend.map, CreateVector2D(bend.x, bend.y))
		if not (ok and position and continent == goal[1]) then return nil end
		local north, west = position:GetXY()
		spots[index] = { continent, north, west }
		along[index] = index > 1 and along[index - 1] + Away(spots[index - 1], spots[index]) or 0
	end
	if #spots < 2 then return nil end
	return { goal = goal, spots = spots, along = along, at = 1, done = 0 }
end
local function Ask(goal)
	local now = GetTime()
	-- (a goal that moves along with somebody: let the first answer come)
	if asked and (Close(asked.goal, goal, SAME) or Close(asked.goal, goal, NEARBY) and now - asked.since < 1) then return end
	if now < pause and Close(paused, goal, SAME) then return end
	local find, place = Finder(), nil
	if find then place = Place(goal) end
	local function Wait(reason)
		asked, paused, pause = nil, goal, GetTime() + (WAIT[reason] and SOON or LATER)
	end
	if not place then return Wait() end
	local mine = { goal = goal, since = now }
	asked = mine
	local ok, cancel, reason = pcall(find, OWNER, "player", place, function(path, why)
		-- (an answer to an older question)
		if asked ~= mine then return end
		local found = path and Take(goal, path)
		if not found then return Wait(why) end
		-- (not again right away, also when you turn out to be beside it)
		route, asked, paused, pause = found, nil, goal, GetTime() + SOON
	end)
	if asked == mine and not (ok and cancel) then
		if not ok then ns.lastError = tostring(cancel) end
		Wait(ok and reason)
	end
end

-- Where you are on the way: the closest spot on the pieces around where you were. Returns yards beside it
local function Progress(me)
	local spots, along = route.spots, route.along
	local best, piece, done
	local first = route.at
	while first > 1 and route.done - along[first] < BACK do first = first - 1 end
	for index = first, #spots - 1 do
		if along[index] > route.done + ON and best then break end
		local a, b = spots[index], spots[index + 1]
		local north, west = b[2] - a[2], b[3] - a[3]
		local long = north * north + west * west
		local part = long > 0 and math.max(0, math.min(1, ((me[2] - a[2]) * north + (me[3] - a[3]) * west) / long)) or 0
		local beside = math.sqrt((a[2] + north * part - me[2]) ^ 2 + (a[3] + west * part - me[3]) ^ 2)
		if not best or beside < best then best, piece, done = beside, index, along[index] + math.sqrt(long) * part end
	end
	if best <= STRAY then route.at, route.done = piece, done end
	return best
end

-- Which spot to walk to now, and how many yards it still is on foot. Nothing: straight to the goal
function P.Lead(me, goal)
	if not (ns.db.path and me and goal and me[1] == goal[1] and Finder()) then return nil end
	if UnitOnTaxi and UnitOnTaxi("player") then return nil end
	if not (route and Close(route.goal, goal, SAME)) then Ask(goal) end
	if not (route and Close(route.goal, goal, NEARBY)) then return nil end
	local beside = Progress(me)
	if beside > STRAY then
		Ask(goal)
		-- (far off, the old way says nothing anymore)
		if beside > 2 * STRAY then return nil end
	end
	local spots, along = route.spots, route.along
	local left = beside + along[#along] - route.done + Away(spots[#spots], goal)
	for index = route.at + 1, #spots do
		if along[index] - route.done >= AHEAD then return spots[index], left end
	end
	return goal, left
end
-- Still a walk to go, although the goal is right there: above you, below you, or behind a wall
function P.Detour(me, goal, yards)
	local _, left = P.Lead(me, goal)
	return left ~= nil and left > yards
end
