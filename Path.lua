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
-- (right above each other, but on another map: not the same place)
local function Close(a, b, yards)
	return a and b and a[1] == b[1] and (not a.map or not b.map or a.map == b.map) and Away(a, b) <= yards
end

local function Finder()
	local api = type(_G.ShortestPathForever) == "table" and _G.ShortestPathForever.API
	if type(api) ~= "table" or api.version ~= 2 or (tonumber(api.minor) or 0) < 13 then return nil end
	return type(api.WalkPath) == "function" and api.WalkPath or nil
end
function P.Ready() return Finder() ~= nil end
function P.Reset() route, asked, pause, paused = nil, nil, 0, nil end

-- A place in the world as a map with 0 to 1 on it, which is how you ask. On its own map when that is known: one spot can
-- hold a city and the ground above it, and the map says which of them is meant
local function On(world, own)
	local ok, map, position = pcall(C_Map.GetMapPosFromWorldPos, world[1], CreateVector2D(world[2], world[3]), own)
	map = ok and ns.Num(map)
	if not (map and position) or own and map ~= own then return nil end
	local x, y = position:GetXY()
	x, y = ns.Num(x), ns.Num(y)
	return x and y and (not own or x >= 0 and x <= 1 and y >= 0 and y <= 1) and { map = map, x = x, y = y } or nil
end
local function Place(world)
	if not C_Map.GetMapPosFromWorldPos then return nil end
	return world.map and On(world, world.map) or On(world)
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

---------------------------------------------------------------------------
-- Real distances between the places of a route. They are asked one place at a time, in the background, and remembered: a
-- mountain doesn't move. Places close together count as one.
---------------------------------------------------------------------------
local ROUTE = "ATTCompassRoute"
local CELL, MOST, REACH = 60, 90, 100 -- yards; places to know at most; yards to the closest place that is known
local BATCH = 20                      -- answers until the route may look again
local more, places = {}, {}           -- [cell][cell] = yards more than in a straight line; [cell] = a place in it
local straight, real = 0, 0           -- all that was measured, to know how much longer walking is on average
local all, queue, busy, fresh, rest = {}, {}, nil, 0, 0

local function Measure()
	local api = type(_G.ShortestPathForever) == "table" and _G.ShortestPathForever.API
	if not Finder() or type(api.EstimateWalks) ~= "function" then return nil end
	return api.EstimateWalks
end
local function Cell(world)
	if not world.cell then world.cell = (world.map or 0) * 1e10 + world[1] * 1e8 + (math.floor(world[2] / CELL) + 2000) * 1e4 + math.floor(world[3] / CELL) + 2000 end
	return world.cell
end
-- (each direction by itself: you can jump down where you can't climb up)
local function Keep(a, b, yards)
	local gap = Away(places[a], places[b])
	-- (one spot that is hard to get out of says nothing about the rest)
	if yards and yards < 1000 + 5 * gap then straight, real = straight + gap, real + math.max(gap, yards) end
	more[a] = more[a] or {}
	-- (false: no way found, which is not the same as close by. Then it counts like what nobody measured)
	more[a][b] = yards and math.max(0, yards - gap)
end
-- What is known, and how much longer walking is on average. "from" counts as the closest known place
function P.Known(from)
	if not (ns.db.path and Measure() and real > 0) then return nil, 1 end
	local best, least
	for cell, world in pairs(places) do
		local distance = more[cell] and world[1] == from[1] and Away(world, from)
		if distance and distance <= REACH and (not least or distance < least) then best, least = cell, distance end
	end
	from.cell = best
	return more, math.max(1, real / math.max(1, straight))
end
local Next
local function Done()
	if fresh == 0 then return end
	fresh = 0
	E.CompareSoon()
end
function Next()
	if busy then return end
	local find = Measure()
	local cell = table.remove(queue, 1)
	if not (find and cell) then
		if find then Done() end
		return
	end
	local targets, cells = {}, {}
	for _, other in ipairs(all) do
		if other ~= cell and places[other][1] == places[cell][1] and (more[cell] and more[cell][other]) == nil then
			targets[#targets + 1], cells[#cells + 1] = Place(places[other]), Place(places[other]) and other
		end
	end
	local start = Place(places[cell])
	if not start or #targets == 0 then return Next() end
	local mine = {}
	busy = mine
	local function Later(seconds)
		busy = nil
		C_Timer.After(seconds, Next)
	end
	local ok, cancel, reason = pcall(find, ROUTE, start, targets, function(yards, why)
		if busy ~= mine then return end
		if WAIT[why] then
			table.insert(queue, 1, cell)
			return Later(SOON)
		end
		for index, other in ipairs(cells) do Keep(cell, other, yards[index]) end
		fresh = fresh + 1
		if fresh >= BATCH then Done() end
		Later(0.05)
	end)
	if busy == mine and not (ok and cancel) then
		if not ok then ns.lastError = tostring(cancel) end
		if ok and WAIT[reason] then
			table.insert(queue, 1, cell)
			Later(SOON)
		elseif reason == "nodata" then
			-- (nothing is known about this part of the world)
			queue, rest = {}, GetTime() + 300
			busy = nil
		else
			Later(0.05)
		end
	end
end
-- One way by itself, for choosing between riding and flying: yards on foot, or nil when that isn't known.
-- ask: find out, for the next time
local ways, line, asking, pauseUntil = {}, {}, nil, 0
local function AskNext()
	local find = Measure()
	if asking and GetTime() - asking.at < 20 or GetTime() < pauseUntil then return end
	local one = table.remove(line, 1)
	if not one or not find then line = {} return end
	local start, goal = Place(one.a), Place(one.b)
	if not (start and goal) then ways[one.key] = false return AskNext() end
	asking, one.at = one, GetTime()
	-- (false: no way found, so nobody knows)
	local function Answer(yards, why)
		if asking ~= one then return end
		asking = nil
		if WAIT[why] or why == "nodata" then
			line, pauseUntil = {}, GetTime() + (why == "nodata" and 300 or SOON)
			return
		end
		local far = type(yards) == "table" and tonumber(yards[1])
		ways[one.key] = far and math.max(far, Away(one.a, one.b)) or false
		C_Timer.After(0.05, AskNext)
	end
	local ok, cancel, reason = pcall(find, ROUTE .. "Ride", start, { goal }, Answer)
	if not ok then ns.lastError = tostring(cancel) end
	if not (ok and cancel) then Answer(nil, ok and reason or nil) end
end
function P.Between(a, b, ask)
	if a[1] ~= b[1] or not ns.db.path then return nil end
	local key = Cell(a) .. ":" .. Cell(b)
	local known = ways[key]
	if known ~= nil or not ask or not Measure() then return known or nil end
	for _, one in ipairs(line) do if one.key == key then return nil end end
	if asking and asking.key == key and GetTime() - asking.at < 20 then return nil end
	if #line < 8 then line[#line + 1] = { a = a, b = b, key = key } end
	AskNext()
end
-- Which places a route is about, the most important first
function P.Learn(spots)
	if not (ns.db.path and Measure()) or GetTime() < rest then return end
	local list, seen = {}, {}
	for _, world in ipairs(spots) do
		local cell = Cell(world)
		if not seen[cell] and #list < MOST then
			seen[cell], places[cell] = true, places[cell] or world
			list[#list + 1] = cell
		end
	end
	all, queue = list, { unpack(list) }
	Next()
end
