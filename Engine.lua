-- Turns ATT's data into plain answers: what is left here, can I do it now, where do I go, what comes first.
-- Only reads from ATT. No UI in this file.
local _, ns = ...
local E = {}
ns.Engine = E

local KIND_LABEL = {
	quest = "Quest", explore = "Exploration", flight = "Flight path", look = "Appearance",
	recipe = "Recipe", special = "Mount, pet or toy",
	reputation = "Reputation", achievement = "Achievement", title = "Title or rank", other = "Other",
}
E.KIND_LABEL = KIND_LABEL
E.KIND_PLURAL = {
	quest = "Quests", explore = "Areas to discover", flight = "Flight paths", look = "Appearances",
	recipe = "Recipes", special = "Mounts, pets and toys",
	reputation = "Reputations", achievement = "Achievements", title = "Titles and PvP ranks", other = "Everything else",
}
E.KINDS = { "quest", "explore", "flight", "look", "recipe", "special", "reputation", "achievement", "title", "other" }
-- what you earn over time, not at one spot
local EARNED = { reputation = true, achievement = true, title = true }

-- In the order the zone list shows them
E.STATUS = {
	turnin  = { order = 1, label = "Ready to turn in", doable = true },
	active  = { order = 2, label = "In progress", doable = true },
	ready   = { order = 3, label = "Available now", doable = true },
	blocked = { order = 4, label = "Needs another quest first" },
	level   = { order = 5, label = "Needs a higher level" },
	skill   = { order = 5.2, label = "Needs a higher profession skill" },
	money   = { order = 5.3, label = "Costs more than you have" },
	points  = { order = 5.5, label = "Needs more Legacy points" },
	rep     = { order = 6, label = "Needs reputation" },
	item    = { order = 6.2, label = "Needs an item you don't have" },
	season  = { order = 6.3, label = "Not in season" },
	closed  = { order = 6.4, label = "Not offered now" },
	other   = { order = 6.5, label = "Needs another character" },
	progress = { order = 6.8, label = "Earned over time" },
	dungeon = { order = 7, label = "Inside a dungeon or raid" },
	roam    = { order = 8, label = "Random drops" },
	unknown = { order = 9, label = "No location known" },
	locked  = { order = 10, label = "No longer available to you" },
}

---------------------------------------------------------------------------
-- Positions. A point is { map, x, y } with x and y from 0 to 100, as in ATT
---------------------------------------------------------------------------
local worldCache = {}
function E.World(point)
	if point.world then return point.world end -- a dock: only known by its place in the world
	local key = point[1] * 1e8 + math.floor(point[2] * 100) * 1e4 + math.floor(point[3] * 100)
	local world = worldCache[key]
	if world == nil then
		world = false
		local ok, continent, position = pcall(C_Map.GetWorldPosFromMapPos, point[1], CreateVector2D(point[2] / 100, point[3] / 100))
		if ok and continent and position then
			local north, west = position:GetXY()
			-- (with its map: under Undercity's place in the world lies the city, above it the ruins)
			world = { continent, north, west, map = point[1] }
		end
		worldCache[key] = world
	end
	return world or nil
end
function E.PlayerWorld()
	if UnitPosition then
		local north, west, _, continent = UnitPosition("player")
		north, west, continent = ns.Num(north), ns.Num(west), ns.Num(continent)
		if north and west and continent then return { continent, north, west, map = ns.Num(C_Map.GetBestMapForUnit("player")) } end
	end
	local map = ns.Num(C_Map.GetBestMapForUnit("player"))
	local position = map and C_Map.GetPlayerMapPosition(map, "player")
	if position then
		local x, y = position:GetXY()
		x, y = ns.Num(x), ns.Num(y)
		if x and y and (x > 0 or y > 0) then
			-- not cached: this one changes with every step
			local ok, continent, world = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x, y))
			if ok and continent and world then
				local north, west = world:GetXY()
				return { continent, north, west, map = map }
			end
		end
	end
end
-- Yards, or nil when it's on another continent or unknown
function E.Distance(from, point)
	local to = from and point and E.World(point)
	if not to or to[1] ~= from[1] then return nil end
	return math.sqrt((to[2] - from[2]) ^ 2 + (to[3] - from[3]) ^ 2)
end
function E.Nearest(points, from)
	local best, bestDistance
	for _, point in ipairs(points or {}) do
		local distance = E.Distance(from, point)
		if distance and (not bestDistance or distance < bestDistance) then best, bestDistance = point, distance end
	end
	return best or (points and points[1]), bestDistance
end

local function CoordPoints(coords)
	if not coords then return nil end
	local points
	for _, x, y, map in ns.att.EachCoord(coords) do
		if x and y and map and map > 0 then
			points = points or {}
			points[#points + 1] = { map, x, y }
		end
	end
	return points
end

---------------------------------------------------------------------------
-- Questie, when installed: knows spawns and turn-in NPCs that ATT has no position for
---------------------------------------------------------------------------
local Q = {}
E.Questie = Q
local MAX_SPAWNS = 60
local spawnCache = {}
local function QuestieModule(name)
	local questie, loader = _G.Questie, _G.QuestieLoader
	if not (questie and loader and questie.API and questie.API.isReady) then return nil end
	local ok, module = pcall(loader.ImportModule, loader, name)
	return ok and module or nil
end
local function SpawnPoints(kind, id)
	local db, zones = QuestieModule("QuestieDB"), QuestieModule("ZoneDB")
	if not (db and zones) then return nil end
	local key = kind .. id
	if spawnCache[key] ~= nil then return spawnCache[key] or nil end
	local points
	pcall(function()
		local query = kind == "n" and db.QueryNPCSingle or db.QueryObjectSingle
		for area, spots in pairs(query(id, "spawns") or {}) do
			local map = zones:GetUiMapIdByAreaId(area)
			for _, spot in ipairs(map and spots or {}) do
				if spot[1] and spot[1] > 0 and spot[2] and spot[2] > 0 then
					points = points or {}
					if #points < MAX_SPAWNS then points[#points + 1] = { map, spot[1], spot[2] } end
				end
			end
		end
	end)
	spawnCache[key] = points or false
	return points
end
-- Whether Questie knows anything to do for it. nil means nobody can say, so then it counts as something
function Q.HasObjective(questID)
	local db = QuestieModule("QuestieDB")
	if not db then return true end
	local ok, what = pcall(db.QueryQuestSingle, questID, "objectives")
	if not ok then return true end
	for _, list in pairs(type(what) == "table" and what or {}) do if type(list) ~= "table" or next(list) ~= nil then return true end end
	local fine, spot = pcall(db.QueryQuestSingle, questID, "triggerEnd")
	return not fine or type(spot) == "table" and next(spot) ~= nil
end
-- Who takes the finished quest: "n" or "o", id
function Q.TurnIn(questID)
	local db = QuestieModule("QuestieDB")
	if not db then return nil end
	local ok, finishers = pcall(db.QueryQuestSingle, questID, "finishedBy")
	if not ok or type(finishers) ~= "table" then return nil end
	if finishers[1] and finishers[1][1] then return "n", finishers[1][1] end
	if finishers[2] and finishers[2][1] then return "o", finishers[2][1] end
end

-- Where an NPC walks, as lines of places in the world, or false when it stands still. Only when all there are of it walk:
-- one of many that does says nothing about the one you find.
local PIECE, OFF_ROUTE = 15, 200 -- yards
local pathCache = {}
local function Paths(id)
	local db, zones = QuestieModule("QuestieDB"), QuestieModule("ZoneDB")
	if not (db and zones) then return nil end
	if pathCache[id] ~= nil then return pathCache[id] end
	local paths = {}
	local ok = pcall(function()
		local spawns = 0
		for _, spots in pairs(db.QueryNPCSingle(id, "spawns") or {}) do spawns = spawns + #spots end
		for area, lines in pairs(db.QueryNPCSingle(id, "waypoints") or {}) do
			local map = zones:GetUiMapIdByAreaId(area)
			for _, line in ipairs(map and lines or {}) do
				local path, last = { length = 0 }, nil
				for _, spot in ipairs(line) do
					local x, y = spot[1], spot[2]
					local world = x and y and x > 0 and y > 0 and E.World({ map, x, y })
					if world and not last then
						path[1], last = world, world
					elseif world and world[1] == last[1] then
						-- in pieces of about the same size, so it can be followed closely
						local north, west = world[2] - last[2], world[3] - last[3]
						local far = math.sqrt(north * north + west * west)
						local pieces = math.floor(far / PIECE + 0.5)
						for i = 1, pieces do path[#path + 1] = { world[1], last[2] + north * i / pieces, last[3] + west * i / pieces } end
						if pieces > 0 then path.length, last = path.length + far, world end
					end
				end
				if #path > 1 then
					local first, final = path[1], path[#path]
					path.loop = #path > 3 and (first[2] - final[2]) ^ 2 + (first[3] - final[3]) ^ 2 < (2 * PIECE) ^ 2
					paths[#paths + 1] = path
				end
			end
		end
		if #paths < spawns then paths = {} end
	end)
	pathCache[id] = ok and #paths > 0 and paths or false
	return pathCache[id]
end
-- The routes of whoever this step leads to
function E.Walks(stop)
	local lead = stop.lead
	if lead.whoKind ~= "n" or not lead.whoID or lead.around or lead.several or not stop.points then return nil end
	if stop.walks == nil then
		local paths = Paths(lead.whoID)
		if paths == nil then return nil end -- Questie is still loading
		stop.walks = false
		-- (when ATT knows it somewhere else entirely, ATT is right)
		for _, path in ipairs(paths or {}) do
			for _, point in ipairs(stop.points) do
				local world = E.World(point)
				for _, spot in ipairs(world and path or {}) do
					if world[1] == spot[1] and (world[2] - spot[2]) ^ 2 + (world[3] - spot[3]) ^ 2 < OFF_ROUTE ^ 2 then stop.walks = paths break end
				end
			end
		end
	end
	return stop.walks or nil
end
-- Whether you have this NPC in front of you: as your target, under the mouse, or talking to it
-- Whether someone is really near: you can have a target, or the mouse on somebody, from far away. In a fight the game
-- doesn't let an addon ask: then what it was before
function E.Close(unit)
	if not CheckInteractDistance then return true end
	if InCombatLockdown() then return E.close or false end
	local ok, near = pcall(CheckInteractDistance, unit, 4) -- (28 yards)
	E.close = not ok or near and true or false
	return E.close
end
function E.Sees(id)
	for _, unit in ipairs({ "target", "mouseover", "npc", "softinteract" }) do
		local ok, guid = pcall(UnitGUID, unit)
		guid = ok and ns.Text(guid)
		if guid and tonumber((select(6, strsplit("-", guid)))) == id and guid:sub(1, 8) == "Creature" and (unit == "npc" or unit == "softinteract" or E.Close(unit)) then return true end
	end
	return false
end
-- Where an unfinished quest takes you: positions, and which creature or object ("n" or "o", id)
-- (done: what is finished already, see Q.DoneTargets)
function Q.Objective(questID, done)
	local db = QuestieModule("QuestieDB")
	if not db then return nil end
	local ok, objectives = pcall(db.QueryQuestSingle, questID, "objectives")
	if not ok or type(objectives) ~= "table" then return nil end
	for index, kind in ipairs({ "n", "o" }) do
		for _, target in ipairs(type(objectives[index]) == "table" and objectives[index] or {}) do
			local points = type(target) == "table" and target[1] and not (done and done.Is(kind, target[1])) and SpawnPoints(kind, target[1])
			if points then return points, kind, target[1] end
		end
	end
	-- something to loot: from whoever has it
	for _, item in ipairs(type(objectives[3]) == "table" and objectives[3] or {}) do
		for field, kind in pairs({ npcDrops = "n", objectDrops = "o" }) do
			local read, sources = false, nil
			if type(item) == "table" and item[1] and db.QueryItemSingle and not (done and done.Is("i", item[1])) then read, sources = pcall(db.QueryItemSingle, item[1], field) end
			for index, id in ipairs(read and type(sources) == "table" and sources or {}) do
				if index > 10 then break end
				local points = SpawnPoints(kind, id)
				if points then return points, kind, id end
			end
		end
	end
end
-- Who has an item: "n" or "o", id, and whether there are more
function Q.Dropper(item)
	local db = QuestieModule("QuestieDB")
	if not (db and db.QueryItemSingle) then return nil end
	for _, source in ipairs({ { "npcDrops", "n" }, { "objectDrops", "o" } }) do
		local ok, ids = pcall(db.QueryItemSingle, item, source[1])
		if ok and type(ids) == "table" and ids[1] then return source[2], ids[1], #ids > 1 end
	end
end
-- What comes before a quest, for when ATT doesn't say: quests, and how many of them it takes
local beforeCache = {}
function Q.Before(questID)
	local db = QuestieModule("QuestieDB")
	if not db then return nil end
	local known = beforeCache[questID]
	if known == nil then
		known = false
		for _, field in ipairs({ "preQuestGroup", "preQuestSingle" }) do
			local ok, ids = pcall(db.QueryQuestSingle, questID, field)
			local list = {}
			for _, id in pairs(ok and type(ids) == "table" and ids or {}) do if type(id) == "number" and id > 0 and id ~= questID then list[#list + 1] = id end end
			if #list > 0 then
				-- (all of a group, any one of the others)
				known = { list = list, need = field == "preQuestGroup" and #list or 1, group = field == "preQuestGroup" }
				break
			end
		end
		beforeCache[questID] = known
	end
	if known then return known.list, known.need, known.group end
end
-- All that has to come first, when Questie knows of more than ATT does. Only where it takes every one of them: of several
-- where any one will do, you may have done another
Q.all = {}
function Q.BeforeAll(questID, one, many)
	local known = Q.all[questID]
	if known == nil then
		local list, need, group = Q.Before(questID)
		if not list and not QuestieModule("QuestieDB") then return nil end
		known = false
		if list and group then
			local all, had = {}, {}
			for _, id in ns.att.EachID(one, many) do all[#all + 1], had[id] = id, true end
			local count = #all
			for _, id in ipairs(list) do if not had[id] then all[#all + 1], had[id] = id, true end end
			if #all > count then known = all end
		end
		Q.all[questID] = known
	end
	return known or nil
end
-- Which quest one only leads to, and which ones it is another version of. ATT has some of these, Questie others
Q.LEADS = { [91734] = 3517, [91735] = 3517, [91737] = 3517 } -- (known by neither: Remote Contact, to Stealing Knowledge)
local linkCache = {}
function Q.Links(questID)
	local known = linkCache[questID]
	if known then return known end
	known = { others = {} }
	local db = QuestieModule("QuestieDB")
	if db then
		local ok, to = pcall(db.QueryQuestSingle, questID, "breadcrumbForQuestId")
		if ok and type(to) == "number" and to > 0 then known.to = to end
		local fine, others = pcall(db.QueryQuestSingle, questID, "exclusiveTo")
		for _, id in pairs(fine and type(others) == "table" and others or {}) do
			if type(id) == "number" and id > 0 and id ~= questID then known.others[#known.others + 1] = id end
		end
		linkCache[questID] = known
	end
	known.to = known.to or Q.LEADS[questID]
	return known
end
-- Some take a quest only from who brings the item for it, like the librarians: without the book they have nothing to ask.
-- That item, and whether you have it with you. Nothing when the item comes from the quest giver, or nobody knows from where
function Q.Carries(quest)
	if not (quest.qg or quest.qgs) then return nil end
	for _, item in ns.att.EachID(quest.qs, quest.qss) do
		local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(item) end)
		count = ok and ns.Num(count) or 0
		local known = E.Now.watched[item] or { needs = {} }
		E.Now.watched[item] = known
		-- (only the look at the bags below may change what is there: it compares)
		known.have, known.needs[1] = known.have or count, true
		if count > 0 then return item, true end
		local kind, from = Q.Dropper(item)
		local found = kind ~= nil
		for _, source in ipairs(found and {} or ns.att.SearchForObject("itemID", item, "field", true) or {}) do
			if source.key ~= "questID" then found = true end
		end
		for _, npc in ns.att.EachID(quest.qg, quest.qgs) do if kind == "n" and from == npc then found = false end end
		return found and item or nil, false
	end
end
-- Whether only an item starts a quest, and ATT's NPC is who takes it when it is done (one, many: what ATT names)
function Q.OnlyItem(questID, one, many)
	local db = QuestieModule("QuestieDB")
	if not db then return false end
	local ok, starters = pcall(db.QueryQuestSingle, questID, "startedBy")
	if not ok or type(starters) ~= "table" then return false end
	local function Some(list) return type(list) == "table" and next(list) ~= nil end
	if not Some(starters[3]) or Some(starters[1]) or Some(starters[2]) then return false end
	local read, finishers = pcall(db.QueryQuestSingle, questID, "finishedBy")
	for _, npc in ns.att.EachID(one, many) do
		for _, id in pairs(read and type(finishers) == "table" and type(finishers[1]) == "table" and finishers[1] or {}) do
			if id == npc then return true end
		end
	end
	return false
end
-- What a quest will ask of you, before you have it
-- Whether it knows the quest, but not what the quest log would say about it: then it never gets in there
function Q.OnTheSpot(questID)
	local db = QuestieModule("QuestieDB")
	if not db then return false end
	local ok, starts = pcall(db.QueryQuestSingle, questID, "startedBy")
	if not ok or type(starts) ~= "table" then return false end
	local fine, lines = pcall(db.QueryQuestSingle, questID, "objectivesText")
	return fine and (type(lines) ~= "table" or lines[1] == nil)
end
function Q.Task(questID)
	local db = QuestieModule("QuestieDB")
	if not db then return nil end
	local ok, lines = pcall(db.QueryQuestSingle, questID, "objectivesText")
	if not ok or type(lines) ~= "table" or type(lines[1]) ~= "string" then return nil end
	return table.concat(lines, " ")
end
-- Where the game itself puts a quest from your log: the same spot as on its map
local function GamePoints(questID)
	local function Point(map, x, y)
		map, x, y = ns.Num(map), ns.Num(x), ns.Num(y)
		if map and x and y and map > 0 and (x > 0 or y > 0) then return { { map, x * 100, y * 100 } } end
	end
	local here = ns.Num(C_Map.GetBestMapForUnit("player"))
	if here and C_QuestLog.GetQuestsOnMap then
		local ok, quests = pcall(C_QuestLog.GetQuestsOnMap, here)
		for _, quest in ipairs(ok and type(quests) == "table" and quests or {}) do
			local points = ns.Num(quest.questID) == questID and Point(here, quest.x, quest.y)
			if points then return points end
		end
	end
	if C_QuestLog.GetNextWaypoint then
		local ok, map, x, y = pcall(C_QuestLog.GetNextWaypoint, questID)
		if ok then return Point(map, x, y) end
	end
end

---------------------------------------------------------------------------
-- Names
---------------------------------------------------------------------------
local function Loaded(text)
	text = ns.Text(text)
	if not text or ns.att.Modules.RetrievingData.IsRetrieving(text) then return nil end
	return text
end
function E.NPCName(id)
	local ok, name = pcall(function() return ns.att.NPCNameFromID[id] end)
	return ok and Loaded(name) or nil
end
function E.ObjectName(id)
	return Loaded(ns.att.ObjectNames and ns.att.ObjectNames[id])
end
-- The name to show, and whether it's final (item and quest names arrive from the server a moment later)
function E.Name(object)
	local ok, name = pcall(function() return object.name end)
	name = ok and Loaded(name)
	local itemID = object.itemID
	if not name and itemID then
		local getName = C_Item and C_Item.GetItemNameByID or GetItemInfo
		name = Loaded((getName(math.floor(itemID))))
		if not name and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(math.floor(itemID)) end
	end
	if name then return name, true end
	E.waiting = true
	return "Loading...", false
end
function E.Icon(object)
	local ok, icon = pcall(function() return object.icon end)
	return ok and icon or 134400
end
function E.MapName(map)
	local ok, name = pcall(ns.att.GetMapName, map)
	return ok and ns.Text(name) or "Unknown place"
end

---------------------------------------------------------------------------
-- What a Thing is
---------------------------------------------------------------------------
local function IDs(one, many) return ns.att.EachID(one, many) end
local function Kind(o)
	local key = o.key
	if key == "questID" then return "quest" end
	if key == "explorationID" then return "explore" end
	if key == "flightpathID" then return "flight" end
	if key == "factionID" then return "reputation" end
	if key == "achievementID" then return "achievement" end
	if key == "titleID" or key == "pvpRankID" then return "title" end
	if key == "mountID" or key == "speciesID" or key == "toyID" or o.mountID or o.speciesID or o.toyID then return "special" end
	if key == "spellID" or key == "recipeID" then return "recipe" end
	if key == "sourceID" or o.sourceID then return "look" end
	return "other"
end
function E.Key(o) return tostring(o.key) .. ":" .. tostring(o[o.key]) end

local function OnQuest(id) return C_QuestLog.IsOnQuest(id) and true or false end
E.Now = E.Now or {}
-- A quest that only sends you to somebody: nothing to do for it but to talk to them. (the game doesn't always call it finished)
function E.Now.OnlyTalk(id)
	local talk = E.Now.talks and E.Now.talks[id]
	if talk == nil then
		talk = false
		pcall(function()
			local quest = ns.att.SearchForField("questID", id)[1]
			for _, child in ipairs(quest.g or {}) do if child.key == "objectiveID" then return end end
			if quest.cost or quest.provider or quest.providers and #quest.providers > 0 and not quest.isBreadcrumb then return end
			local _, finisher = Q.TurnIn(id)
			talk = finisher ~= nil and not Q.HasObjective(id) and (quest.isBreadcrumb and "there" or true)
		end)
		E.Now.talks = E.Now.talks or {}
		E.Now.talks[id] = talk
	end
	if not talk or C_QuestLog.IsFailed and C_QuestLog.IsFailed(id) then return false end
	-- (what the game itself still counts comes first: kills, items)
	local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, id)
	for _, objective in ipairs(ok and type(objectives) == "table" and objectives or {}) do
		local kind = ns.Text(objective.type)
		if not objective.finished and not (talk == "there" and (kind == "event" or kind == "log")) then return false end
	end
	return true
end
local function ReadyToTurnIn(id)
	local check = ns.att.IsQuestReadyForTurnIn or C_QuestLog.ReadyForTurnIn
	return check and check(id) and true or E.Now.OnlyTalk(id)
end
local function Failed(id) return C_QuestLog.IsFailed and C_QuestLog.IsFailed(id) and true or false end
-- How long an item in your bags lasts, in seconds. The game only says so in its tooltip: "Duration: 30 min"
E.Now.carried, E.Now.lasts = {}, {} -- { [quest] = item to use for it }, { [item] = { read at, seconds or false } }
E.Now.UNITS = { ITEM_DURATION_SEC = 1, ITEM_DURATION_MIN = 60, ITEM_DURATION_HOURS = 3600, ITEM_DURATION_DAYS = 86400 }
function E.Now.Lasts(item)
	local known, now = E.Now.lasts[item], GetTime()
	if not known or now - known[1] > 30 then
		known = { now, false }
		E.Now.lasts[item] = known
		pcall(function()
			for bag = 0, 4 do
				for slot = 1, C_Container.GetContainerNumSlots(bag) do
					if C_Container.GetContainerItemID(bag, slot) == item then
						for _, line in ipairs(C_TooltipInfo.GetBagItem(bag, slot).lines) do
							local text = ns.Text(line.leftText)
							for name, unit in pairs(text and E.Now.UNITS or {}) do
								-- (one or many: "|4day:days;")
								for _, form in ipairs(_G[name] and { "%1", "%2" } or {}) do
									local shape = _G[name]:gsub("|4(.-):(.-);", form):gsub("%%d", "\1"):gsub("%p", "%%%0"):gsub("\1", "(%%d+)")
									local count = tonumber((text:match("^" .. shape .. "$")))
									if count then known[2] = math.min(known[2] or math.huge, count * unit) break end
								end
							end
						end
					end
				end
			end
		end)
	end
	local left = known[2] and known[2] - (now - known[1])
	return left and left > 0 and left or nil
end
-- Quests against the clock: how many seconds are left, or nil. Also when what you carry for it runs out
function E.TimeLeft(id)
	local ok, timers = pcall(function() return C_QuestLog.GetQuestTimers and C_QuestLog.GetQuestTimers() end)
	for _, timer in ipairs(ok and type(timers) == "table" and timers or {}) do
		local left = ns.Num(timer.questID) == id and ns.Num(timer.questTimer)
		if left and left > 0 then return left end
	end
	local item = E.Now.carried[id]
	local held, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(item) end)
	if item and held and ns.Num(count) == 0 then return nil end -- (used up)
	return item and E.Now.Lasts(item)
end
local function Done(id) return ns.att.IsQuestFlaggedCompleted(id) and true or false end
-- Two goals: this character having everything it can get, and the account having everything. ATT can count what another
-- character did as collected here too, but it tells them apart: 1 is this character, 2 is another one.
local function Own(o)
	local state = o.collected
	if not state then return false end
	-- appearances, mounts, pets and toys are shared by the game itself: having one is having it everywhere
	local kind = Kind(o)
	if kind == "look" or kind == "special" then return true end
	if state ~= (ns.att.CollectionState or {}).CollectedByAnyCharacter and state ~= 2 then return true end
	-- (flight paths also say 2 for a quest this character did)
	for _, id in ipairs(o.key == "flightpathID" and o.altQuests or {}) do if Done(id) then return true end end
	return false
end
-- Under which name and number ATT keeps a Thing for each of your characters
local function Saved(o)
	local cache = o.CACHE
	if type(cache) ~= "string" then return nil end
	return cache, cache == "Quests" and o.questID or o[o.key]
end
-- By any of your characters, also when ATT itself is set to count every character separately
local function Any(o)
	if o.collected then return true end
	local cache, id = Saved(o)
	return id and ns.att.IsAccountCached and ns.att.IsAccountCached(cache, id) and true or false
end
-- Your other characters, as far as ATT has seen them. Highest level first.
local function Others()
	local others = {}
	for guid, character in pairs(_G.ATTCharacterData or {}) do
		if type(character) == "table" and guid ~= ns.att.GUID and character.classID and ns.Text(character.name) then others[#others + 1] = character end
	end
	table.sort(others, function(a, b)
		if (a.lvl or 0) ~= (b.lvl or 0) then return (a.lvl or 0) > (b.lvl or 0) end
		return a.name < b.name
	end)
	return others
end
local function HasIt(character, o)
	local kind = Kind(o)
	if kind == "look" or kind == "special" then return Any(o) end
	local cache, id = Saved(o)
	if id and type(character[cache]) == "table" and character[cache][id] then return true end
	for _, quest in ipairs(o.key == "flightpathID" and character.Quests and o.altQuests or {}) do if character.Quests[quest] then return true end end
	return false
end
-- "Collected" is always about this character
E.Collected = Own
-- Another character has it and this one doesn't: good for this character, but nothing new for the account
function E.Shared(thing)
	if thing.shared == nil then thing.shared = not Own(thing.o) and Any(thing.o) end
	return thing.shared
end
function E.Me() return ns.Text(UnitName("player")) or "This character" end
-- What you are working on, for this character: everything it can do itself ("own"), or only what nobody did yet
-- ("account"). Steps, route, lists and bars all follow it.
function E.Goal() return ns.char.goal == "account" and "account" or "own" end
function E.SetGoal(goal)
	if goal == E.Goal() then return end
	ns.char.goal = goal
	E.ForgetPlan()
	E.ForgetChosen()
	E.reports = {}
	ns.Changed(0)
	ns.Fire("TARGET")
end
-- "on Jaina" or "whole account"
function E.GoalName(goal) return (goal or E.Goal()) == "account" and "whole account" or "on " .. E.Me() end
-- How far a goal is: have, total
function E.Progress(count, goal)
	if (goal or E.Goal()) == "account" then return count.any or count.have, count.total end
	return count.have, count.total - count.other
end
-- How much of it can be done right now
function E.Ready(count) return E.Goal() == "account" and count.readyNew or count.ready end
-- "Already done by Jaina". Which of your characters did it, when ATT knows.
function E.DoneBy(o)
	local names = {}
	for _, character in ipairs(Others()) do if HasIt(character, o) then names[#names + 1] = character.name end end
	if #names > 2 then names = { names[1], (#names - 1) .. " others" } end
	return "Already done by " .. (#names > 0 and table.concat(names, " and ") or "another character")
end
local function FindQuest(id)
	return ns.att.SearchForObject("questID", id, "key") or ns.att.SearchForObject("questID", id, "field")
end

-- What comes before a quest, and how many of those it takes (nil: all)
local function Before(quest)
	local one, many, need = quest.sourceQuest, quest.sourceQuests, quest.sqreq
	if not quest.questID or need then return one, many, need end
	if not one and not many then many, need = Q.Before(quest.questID) return nil, many, need end
	-- (ATT can have only some of them: Nathanos wants three quests done before The Corpulent One, and it names one)
	local all = Q.BeforeAll(quest.questID, one, many)
	if all then return nil, all, nil end
	-- (or only the ones that lead to it, which you can do without: Egg Freezing takes Return to Tinkee first, and ATT just has
	-- the one that sends you back to Tinkee)
	for _, id in IDs(one, many) do
		local source = FindQuest(id)
		if not (source and source.isBreadcrumb) then return one, many, need end
	end
	local list, enough = Q.Before(quest.questID)
	for _, id in ipairs(list or {}) do
		local source = FindQuest(id)
		if source and not source.isBreadcrumb then return nil, list, enough end
	end
	return one, many, need
end
-- Quests which still have to be done before this one is offered
function E.Missing(quest)
	local missing, count, done, foreign = {}, 0, 0, 0
	local one, many, need = Before(quest)
	for _, id in IDs(one, many) do
		count = count + 1
		if Done(id) then done = done + 1 else
			local source = FindQuest(id)
			if source and not ns.att.CurrentCharacterFilters(source) then foreign = foreign + 1 end
			-- breadcrumbs are optional, and one this character can never take isn't in the way
			if source and not source.isBreadcrumb and not source.locked and not source.altcollected
				and ns.att.CurrentCharacterFilters(source) and not E.Now.Past(source) then
				missing[#missing + 1] = source
			end
		end
	end
	-- ("any 10 of these": then only what you really did counts, not what isn't in the way)
	-- ("one of these two", and one of them is for the other side: then it is the other one)
	if need == 1 and #missing > 0 then count = count - foreign end
	if (need and need > 1 and need < count and done or count - #missing) >= (need or count) then return {} end
	return missing
end
-- The chain up to this quest: first step to take now, ..., the quest itself
function E.Chain(quest)
	local chain, seen = { quest }, { [quest.questID or 0] = true }
	local current = quest
	while #chain < 40 do
		if OnQuest(current.questID) then break end
		local nextUp
		for _, source in ipairs(E.Missing(current)) do
			if not seen[source.questID] then
				-- one already in the quest log is the quickest way on
				if not nextUp or OnQuest(source.questID) then nextUp = source end
			end
		end
		if not nextUp then break end
		seen[nextUp.questID] = true
		table.insert(chain, 1, nextUp)
		current = nextUp
	end
	return chain
end

local function LevelNeeded(o)
	local level = o.lvl
	if type(level) == "table" then level = level[1] end
	return type(level) == "number" and level or 0
end
local STANDING_FROM = { -42000, -6000, -3000, 0, 3000, 9000, 21000, 42000 }
-- Points with a faction, counted from the start of Neutral as ATT does; nil when the game doesn't say
local function Reputation(id)
	local current = ns.att.WOWAPI and ns.att.WOWAPI.GetFactionCurrentReputation
	if not current then return nil end
	local ok, value = pcall(current, id)
	return ok and ns.Num(value) or nil
end
local function FactionName(id)
	local faction = ns.att.SearchForObject("factionID", id, "key")
	return faction and (E.Name(faction)) or "a faction"
end
Q.Standing, Q.FactionName = Reputation, FactionName
-- (it can also be asked by whoever sells or teaches it, or by what they are listed under)
local function ReputationNeeded(o)
	local group, depth = o, 0
	while group and depth < 25 do
		depth = depth + 1
		local need = group.minReputation
		if type(need) == "table" and need[1] and not (need[2] and (Reputation(need[1]) or 0) >= need[2]) then return FactionName(need[1]) end
		if group.key == "questID" or group.key == "instanceID" or group.key == "mapID" then break end
		group = group.sourceParent or group.parent
	end
end

-- ATT does not know it of every vendor (Tylana Clawhoof and her Lavender Kodo). Two more ways to find out what buying takes:
-- the item itself says so, in red when you are not there yet: "Requires Thunder Bluff - Exalted"
function E.Now.Holds(list, value, from)
	for index = from or 1, #list do if list[index] == value then return true end end
	return false
end
E.Now.free = {} -- items that ask for no standing
function E.Now.AsksStanding(o)
	local item = ns.Num(o.itemID)
	item = item and math.floor(item)
	if not item or E.Now.free[item] then return nil end
	local pattern = ns.Text(ITEM_REQ_REPUTATION) or "Requires %s - %s"
	pattern = "^" .. pattern:gsub("%%%d?%$?s", "\1"):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("\1", "(.+)") .. "$"
	local ok, tip = pcall(function() return C_TooltipInfo.GetItemByID(item) end)
	local lines = ok and type(tip) == "table" and tip.lines or {}
	for _, line in ipairs(lines) do
		local text, color = ns.Text(line.leftText), line.leftColor
		local faction = text and text:match(pattern)
		if faction then
			local red = type(color) == "table" and (ns.Num(color.r) or 0) > 0.9 and (ns.Num(color.g) or 1) < 0.3 and (ns.Num(color.b) or 1) < 0.3
			return red and faction or nil
		end
	end
	-- (only the name: the game is still looking it up)
	if #lines > 2 then E.Now.free[item] = true end
end
-- or it belongs with others that ask for one: a vendor's quest for one race lets you choose between mounts of that race, and
-- other races need the standing that ATT does know of the rest of them
function E.Now.KinStanding(o)
	local item, seller = ns.Num(o.itemID), nil
	local group, depth = o.sourceParent or o.parent, 0
	while group and not seller and depth < 5 do
		seller, depth, group = group.key == "npcID" and group.npcID, depth + 1, group.sourceParent or group.parent
	end
	if not item or not seller then return nil end
	for _, quest in ipairs(ns.att.SearchForField("npcID", seller) or {}) do
		if quest.key == "questID" and quest.sym and type(quest.races) == "table" and not E.Now.Holds(quest.races, ns.att.RaceIndex) then
			for _, command in ipairs(quest.sym) do
				if command[1] == "select" and command[2] == "itemID" and E.Now.Holds(command, math.floor(item), 3) then
					for index = 3, #command do
						for _, kin in ipairs(ns.att.SearchForField("itemID", command[index]) or {}) do
							local faction = kin.key ~= "questID" and ReputationNeeded(kin)
							if faction then return faction end
						end
					end
				end
			end
		end
	end
end
---------------------------------------------------------------------------
-- Reputations
---------------------------------------------------------------------------
-- Raising one of these can lower the others. ATT only says so in its notes, if at all.
local RIVALS = {
	[92] = { 93 }, [93] = { 92 }, -- Gelkis and Magram
	[70] = { 349 }, [349] = { 70 }, -- Syndicate and Ravenholdt
	[87] = { 21, 369, 470, 577 }, [21] = { 87 }, [369] = { 87 }, [470] = { 87 }, [577] = { 87 }, -- Bloodsail and the goblin towns
}
local function Read(o, field)
	local ok, value = pcall(function() return o[field] end)
	return ok and value or nil
end
local function Big(number) return BreakUpLargeNumbers and ns.Text(BreakUpLargeNumbers(number)) or tostring(number) end
-- "Honored, 4,200 of 12,000. Goal: Exalted."
local function StandingText(o)
	local goal = ns.Num(Read(o, "maxstanding"))
	if Read(o, "renownInfo") then
		local now = ns.Num(Read(o, "standing"))
		return now and "Renown " .. now .. "." .. (goal and " Goal: " .. goal .. "." or "") or nil
	elseif Read(o, "isFriend") then
		local name = ns.Text(Read(o, "standingName"))
		return name and name .. "." or nil
	end
	local function Name(standing) return ns.Text(_G["FACTION_STANDING_LABEL" .. standing]) or "?" end
	local text, value, at = "", Reputation(o.factionID), 0
	if value then
		at = 1
		for standing, from in ipairs(STANDING_FROM) do if value >= from then at = standing end end
		text = Name(at)
		local from, to = STANDING_FROM[at], STANDING_FROM[at + 1]
		if to then text = text .. ", " .. Big(value - from) .. " of " .. Big(to - from) end
		text = text .. "."
	end
	if goal and goal > at then text = text .. (text ~= "" and " " or "") .. "Goal: " .. Name(goal) .. "." end
	return text ~= "" and text or nil
end
-- The rival this character already chose, when that rules this one out. The point of no return is ATT's.
local function ChosenRival(o)
	if o.key == "titleID" then o = o.sourceParent or o.parent end
	if not o or o.key ~= "factionID" then return nil end
	local rival = o.maxReputation
	if type(rival) ~= "table" or not rival[2] or rival[1] == o.factionID then return nil end
	local value = Reputation(rival[1])
	return value and value >= rival[2] and rival[1] or nil
end
-- For /compass debug: what the step asks for, and what the game says you have
function E.DebugNeeds(stop)
	local text = {}
	for _, thing in ipairs(stop and stop.things or {}) do
		local line, group, depth = thing.key .. " " .. tostring(thing.status) .. " " .. tostring(thing.verb), thing.o, 0
		while group and depth < 25 do
			depth = depth + 1
			local need = group.minReputation
			if type(need) == "table" then
				local _, points = pcall(function() return ns.att.WOWAPI.GetFactionCurrentReputation(need[1]) end)
				local _, at = pcall(function() return ns.att.WOWAPI.GetFactionReaction(need[1]) end)
				line = line .. (", standing %s: needs %s, points %s, level %s, counted as %s"):format(tostring(need[1]), tostring(need[2]), tostring(ns.Num(points)), tostring(ns.Num(at)), tostring(Reputation(need[1])))
			end
			if depth < 5 then line = line .. " < " .. E.Key(group) end
			group = group.sourceParent or group.parent
		end
		text[#text + 1] = line
		if #text == 5 then break end
	end
	return text
end
-- What to know before starting on a reputation, and ATT's own advice on how to earn it. Only for the details: not cheap.
function E.ReputationNote(o)
	local lines, names = {}, {}
	for _, id in ipairs(RIVALS[o.factionID] or {}) do names[#names + 1] = FactionName(id) end
	if #names > 0 then lines[1] = "Careful: raising this can lower " .. table.concat(names, ", ") .. "." end
	local tooltip, advice = Read(o, "OnTooltip"), {}
	if type(tooltip) == "function" then pcall(tooltip, o, advice) end
	for _, line in ipairs(advice) do
		local left, right = ns.Text(line.left), ns.Text(line.right)
		if left and left ~= "" and #lines < 7 then
			-- "3 / 40 (37)": only what is left matters
			local more = right and right:match("%((%d+)%)%s*$")
			lines[#lines + 1] = "- " .. strtrim(left) .. (more and ": " .. more .. " more" or "")
		end
	end
	return #lines > 0 and table.concat(lines, "\n") or nil
end

---------------------------------------------------------------------------
-- Legacy points: the game keeps them as the level of a reward track
---------------------------------------------------------------------------
local function LegacyConstant(name)
	local list = Constants and Constants.LegacyConsts
	return list and list[name]
end
function E.LegacyPoints()
	local track, majors = LegacyConstant("LEGACY_REWARD_TRACK_FACTION_ID"), C_MajorFactions
	if not (track and majors and majors.GetCurrentRenownLevel) then return nil end
	local ok, points = pcall(majors.GetCurrentRenownLevel, track)
	return ok and ns.Num(points) or nil
end
-- { points, rewards = { { at, name } }, next }, or nil when the game doesn't say
function E.Legacy()
	local points, majors = E.LegacyPoints(), C_MajorFactions
	if not (points and majors.GetRenownLevels and majors.GetRenownRewardsForLevel) then return nil end
	local track = LegacyConstant("LEGACY_REWARD_TRACK_FACTION_ID")
	local ok, levels = pcall(majors.GetRenownLevels, track)
	local legacy = { points = points, rewards = {} }
	for _, info in ipairs(ok and type(levels) == "table" and levels or {}) do
		local at = ns.Num(info.level)
		local found, rewards = pcall(majors.GetRenownRewardsForLevel, track, at)
		local names = {}
		for _, reward in ipairs(at and found and type(rewards) == "table" and rewards or {}) do
			names[#names + 1] = ns.Text(reward.name) or reward.itemID and (E.Name({ itemID = reward.itemID })) or nil
		end
		if #names > 0 then
			local reward = { at = at, name = table.concat(names, ", ") }
			legacy.rewards[#legacy.rewards + 1] = reward
			if at > points then legacy.next = legacy.next or reward end
		end
	end
	return #legacy.rewards > 0 and legacy or nil
end
local function LegacyWorth(achievement)
	local currency = LegacyConstant("LEGACY_POINTS_TRAIT_CURRENCY_ID")
	if not (currency and C_Traits and C_Traits.GetTraitCurrencyForAchievement) then return 0 end
	local ok, worth = pcall(C_Traits.GetTraitCurrencyForAchievement, currency, achievement)
	return ok and ns.Num(worth) or 0
end
-- How far an achievement is: "210 of 225" or "3 of 8 done", and from 0 to 1
local function AchievementProgress(id)
	if not (GetAchievementNumCriteria and GetAchievementCriteriaInfo) then return nil, 0 end
	local ok, amount = pcall(GetAchievementNumCriteria, id)
	amount = ok and ns.Num(amount) or 0
	local done = 0
	for index = 1, amount do
		local read, _, _, completed, have, need = pcall(GetAchievementCriteriaInfo, id, index)
		if not read then return nil, 0 end
		have, need = ns.Num(have), ns.Num(need)
		if amount == 1 then
			if not (have and need and need > 1) then return nil, 0 end
			return Big(have) .. " of " .. Big(need), have / need
		end
		if completed then done = done + 1 end
	end
	if amount == 0 then return nil, 0 end
	return done .. " of " .. amount .. " done", done / amount
end
-- What still gives a Legacy point, closest to done first
function E.LegacyLeft()
	local left = {}
	for id, list in pairs(ns.att.GetRawFieldContainer and ns.att.GetRawFieldContainer("achievementID") or {}) do
		local object
		for _, o in ipairs(list) do if o.key == "achievementID" then object = o break end end
		if object and GetAchievementInfo and LegacyWorth(id) > 0 then
			local ok, _, _, _, completed = pcall(GetAchievementInfo, id)
			if ok and not completed then
				local text, part = AchievementProgress(id)
				left[#left + 1] = { o = object, text = text, part = part, id = tonumber(id) or 0 }
			end
		end
	end
	table.sort(left, function(a, b)
		if a.part ~= b.part then return a.part > b.part end
		return a.id < b.id
	end)
	return left
end
-- A quest which only opens at a number of points: ATT has it in its description
local function LegacyNeeded(quest)
	local text = rawget(quest, "description")
	return type(text) == "string" and tonumber(text:match("(%d+) Legacy Points")) or nil
end

-- Reputations, achievements, titles and PvP ranks have no spot to walk to; they show how far you are instead
local function DescribeEarned(thing, o)
	thing.status = "progress"
	if o.locked then
		thing.status, thing.reason = "locked", "This is closed off for your character."
	elseif thing.kind == "reputation" then
		thing.reason = StandingText(o)
	elseif thing.kind == "achievement" then
		local id = o.achievementID
		local ok, _, _, _, _, _, _, _, text = pcall(GetAchievementInfo or function() end, id)
		text = ok and ns.Text(text) or nil
		local progress = AchievementProgress(id)
		local parts = {}
		if progress then parts[1] = progress .. "." end
		if text and text ~= "" then parts[#parts + 1] = text end
		if #parts > 0 then thing.reason = table.concat(parts, " ") end
		local worth = LegacyWorth(id)
		if worth > 0 then thing.note = worth == 1 and "Gives a Legacy point." or "Gives " .. worth .. " Legacy points." end
		-- for defeating a boss: that does have a place
		local parent, depth, boss = o.sourceParent or o.parent, 0, nil
		while parent and depth < 25 do
			depth = depth + 1
			if parent.key == "encounterID" then boss = boss or parent
			elseif parent.key == "instanceID" then
				if boss then
					thing.status, thing.instance, thing.verb = "dungeon", parent, "Defeat"
					thing.who, thing.whoKey = E.Name(boss), "e" .. tostring(boss.encounterID)
					thing.points = CoordPoints(parent.coords)
				end
				break
			elseif parent.key == "mapID" then break end
			parent = parent.sourceParent or parent.parent
		end
	else
		local parent = o.sourceParent or o.parent
		if o.key == "pvpRankID" then thing.reason = "Earned by fighting other players."
		elseif parent and (parent.key == "factionID" or parent.key == "achievementID" or parent.key == "pvpRankID") then
			thing.reason = "Comes with " .. (E.Name(parent)) .. "."
		end
	end
end

---------------------------------------------------------------------------
-- Other characters. Only matters in ATT's Account Mode: otherwise ATT leaves out what this character can't get
---------------------------------------------------------------------------
local function AccountMode() return ns.att.MODE_DEBUG_OR_ACCOUNT and true or false end
E.AccountMode = AccountMode
local function Has(list, value)
	if type(list) ~= "table" then return list == value end
	for _, entry in ipairs(list) do if entry == value then return true end end
	return false
end
-- Which side an NPC deals with. ATT doesn't always say. What the game showed us comes first, then what
-- players reported, then Questie.
local REPORTED = { [270570] = "Alliance" } -- Justine Kai, Riverglades
local sideCache = {}
local function MySide() return ns.att.FactionID == 2 and "Alliance" or "Horde" end
local function SideOf(npc)
	local side = ns.db.sides[npc] or REPORTED[npc]
	if side then return side end
	if sideCache[npc] == nil then
		local db = QuestieModule("QuestieDB")
		if not db then return nil end -- (not loaded yet: ask again later)
		local ok, friendly = pcall(db.QueryNPCSingle, npc, "friendlyToFaction")
		sideCache[npc] = ok and (friendly == "A" and "Alliance" or friendly == "H" and "Horde") or false
	end
	return sideCache[npc] or nil
end
local function OtherSide(npc, mine)
	local side = type(npc) == "number" and SideOf(npc)
	return side and side ~= (mine or MySide()) and side or nil
end
-- The other side's NPC, when that is the only one to get this from. Enemies are fine: those you can defeat.
local function WrongSide(o, mine)
	local function All(one, many)
		local first
		for _, npc in IDs(one, many) do
			if not OtherSide(npc, mine) then return nil end
			first = first or npc
		end
		return first
	end
	if o.key == "questID" then return All(o.qg, o.qgs) end
	if o.key == "explorationID" then return nil end
	if o.cr or o.crs then return (o.cost or o.key == "flightpathID") and All(o.cr, o.crs) or nil end
	local sold, npc = o.cost or Kind(o) == "recipe" or o.key == "flightpathID", nil
	local parent, depth = o.sourceParent or o.parent, 0
	while parent and depth < 25 do
		depth = depth + 1
		if parent.key == "questID" then return All(parent.qg, parent.qgs) end
		if parent.key == "npcID" and not npc then npc = parent.npcID
		elseif parent.key == "headerID" and parent.headerID == (ns.att.HeaderConstants or {}).VENDORS then sold = true
		elseif parent.key == "instanceID" or parent.key == "mapID" then break end
		parent = parent.sourceParent or parent.parent
	end
	return sold and npc and OtherSide(npc, mine) and npc or nil
end
-- What this character lacks for it, or nil. The Thing itself or anything it is listed under can ask for something.
local function Lacking(o)
	local npc, lacks = WrongSide(o), nil
	if npc then lacks = { faction = OtherSide(npc) == "Alliance" and 2 or 1, npc = npc } end
	local rival = ChosenRival(o)
	if rival then lacks = lacks or {} lacks.rival = rival end
	-- (without Account Mode ATT leaves out the rest by itself)
	if not AccountMode() then return lacks end
	local filters = ns.att.Modules.Filter and ns.att.Modules.Filter.Filters or {}
	local group, depth = o, 0
	while group and depth < 25 do
		depth = depth + 1
		if group.nmc then lacks = lacks or {} lacks.classes = lacks.classes or group.c end
		if group.nmr then
			lacks = lacks or {}
			lacks.faction = lacks.faction or group.r
			lacks.races = lacks.races or group.races
		end
		if group.requireSkill and filters.RequireSkill and not filters.RequireSkill(group) then
			lacks = lacks or {}
			lacks.skill = lacks.skill or group.requireSkill
		end
		group = group.sourceParent or group.parent
	end
	-- armour and weapons of a type this class can't use; what isn't soulbound can still be sent
	local usable = o.f and o.sourceID and ns.att.Presets and ns.att.Presets[ns.att.Class]
	if usable and not usable[o.f] and o.b == 1 then lacks = lacks or {} lacks.gear = o.f end
	return lacks
end
local function CanDo(character, lacks, questID)
	if lacks.classes and not Has(lacks.classes, character.classID) then return false end
	if lacks.faction and lacks.faction ~= character.factionID then return false end
	if lacks.races and not Has(lacks.races, character.raceID) then return false end
	if lacks.rival and character.Factions and character.Factions[lacks.rival] then return false end
	if lacks.skill and not (character.Professions and character.Professions[lacks.skill]) then return false end
	if lacks.gear then
		local usable = ns.att.Presets[character.class]
		if not (usable and usable[lacks.gear]) then return false end
	end
	return not (questID and character.Quests and character.Quests[questID])
end
local function Names(ids, getInfo, field)
	local names = {}
	for _, id in ipairs(type(ids) == "table" and ids or { ids }) do
		local ok, info = pcall(getInfo, id)
		local name = ok and info and ns.Text(info[field])
		if name then names[#names + 1] = name end
	end
	return names
end
-- "Only for Mage or Priest. Yours who can: Jaina (level 40)."
local function OtherReason(lacks, questID)
	local parts, info = {}, C_CreatureInfo or {}
	local function Only(names, otherwise)
		parts[#parts + 1] = #names > 0 and #names <= 4 and "Only for " .. table.concat(names, " or ") .. "." or otherwise
	end
	if lacks.classes then Only(Names(lacks.classes, info.GetClassInfo, "className"), "Only for another class.") end
	if lacks.npc then parts[#parts + 1] = E.NPCName(lacks.npc) .. " only deals with the " .. (lacks.faction == 2 and "Alliance" or "Horde") .. "."
	elseif lacks.faction then parts[#parts + 1] = "Only for the " .. (lacks.faction == 2 and "Alliance" or "Horde") .. "."
	elseif lacks.races then Only(Names(lacks.races, info.GetRaceInfo, "raceName"), "Only for another race.") end
	if lacks.skill then
		local skill = ns.att.SearchForObject("professionID", lacks.skill, "key")
		parts[#parts + 1] = "Needs " .. (skill and E.Name(skill) or "a profession you don't have") .. "."
	end
	if lacks.rival then parts[#parts + 1] = "This character chose " .. FactionName(lacks.rival) .. "." end
	if lacks.gear then parts[#parts + 1] = "Your class can't wear this." end
	if lacks.missed then parts[#parts + 1] = "This character can't get it any more." end
	local able = {}
	for guid, character in pairs(_G.ATTCharacterData or {}) do
		if type(character) == "table" and guid ~= ns.att.GUID and character.name and CanDo(character, lacks, questID) then able[#able + 1] = character end
	end
	table.sort(able, function(a, b)
		if (a.lvl or 0) ~= (b.lvl or 0) then return (a.lvl or 0) > (b.lvl or 0) end
		return a.name < b.name
	end)
	for i, character in ipairs(able) do able[i] = character.name .. " (level " .. (character.lvl or "?") .. ")" end
	if #able > 3 then able[4] = "and " .. (#able - 3) .. " more" end
	parts[#parts + 1] = #able > 0 and "Could be done by " .. table.concat(able, ", ", 1, math.min(#able, 4)) .. "." or "None of your characters can yet."
	return table.concat(parts, " ")
end

-- Learns which side an NPC is on by seeing it: by mouse, as target, or from its name plate
local function Look(unit)
	local guid, side = ns.Text(UnitGUID(unit)), ns.Text((UnitFactionGroup(unit)))
	if not guid or (side ~= "Alliance" and side ~= "Horde") then return end
	local kind, _, _, _, _, id = strsplit("-", guid)
	id = tonumber(id)
	-- only what changes something: most NPCs are on our side, and we already thought so
	if kind ~= "Creature" or not id or (SideOf(id) or MySide()) == side then return end
	if #(ns.att.SearchForField("npcID", id) or {}) == 0 and #(ns.att.SearchForField("creatureID", id) or {}) == 0 then return end
	ns.db.sides[id] = side
	E.Forget()
	local target = E.target
	if target and target.lead.whoID == id and WrongSide(target.lead.viaQuest or target.lead.o) then
		E.target, E.pinned = nil, false
		ns.Print(E.NPCName(id) .. " only deals with the " .. side .. ", so that step is now under \"Needs another character\".")
	end
	ns.Changed(0)
end
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "UPDATE_MOUSEOVER_UNIT", "PLAYER_TARGET_CHANGED", "NAME_PLATE_UNIT_ADDED" }) do pcall(eyes.RegisterEvent, eyes, event) end
	eyes:SetScript("OnEvent", function(_, event, unit)
		pcall(Look, event == "NAME_PLATE_UNIT_ADDED" and unit or event == "PLAYER_TARGET_CHANGED" and "target" or "mouseover")
	end)
end)

-- status, reason for a quest
E.Now = E.Now or {}
-- Why this can't be had today: it belongs to a festival that isn't on. ATT can be set to show those all year.
-- nil when it can, or when the game's calendar has nothing to say.
function E.Now.Season(o)
	local events, id, depth = ns.att.Modules and ns.att.Modules.Events, nil, 0
	while o and not id and depth < 25 do
		id, o, depth = o.e, o.sourceParent or o.parent, depth + 1
	end
	if not (id and events and events.GetEventInformation) then return nil end
	local known = E.Now[id]
	if not known or GetTime() - known.at > 60 then
		known = { at = GetTime() }
		E.Now[id] = known
		local ok, info = pcall(events.GetEventInformation, id)
		local times = ok and type(info) == "table" and info.times
		local today = C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime and C_DateAndTime.GetCurrentCalendarTime()
		if type(times) == "table" and times[1] and today then
			-- (ATT's own list also counts the week before as active)
			local moment, on, coming = time({ year = today.year, month = today.month, day = today.monthDay, hour = today.hour, min = today.minute }), false, nil
			for _, one in ipairs(times) do
				local from, to = one.start, one["end"]
				if from and to then
					if from <= moment and moment < to then on = true end
					if from > moment and (not coming or from < coming) then coming = from end
				end
			end
			if not on then
				known.why = "Not in season: " .. (ns.Text(info.name) or "a festival") .. (coming and ", next from " .. date("%d %B", coming):gsub("^0", "") or "") .. "."
			end
		else
			-- one of the few without dates in the calendar
			local fine, active = pcall(events.GetEventActive, id)
			if fine and active == false and events.GetEventCache then
				local some, cache = pcall(events.GetEventCache)
				for key in pairs(some and type(cache) == "table" and cache or {}) do
					if type(key) == "number" then known.why = "Not in season: its festival is not on now." break end
				end
			end
		end
	end
	return known.why
end
-- Quests of a part of the game that is not out yet. ATT marks most of them, Questie keeps a list by phase
function Q.NotYet(questID)
	if not Q.later then
		local phases = QuestieModule("ContentPhases")
		if not phases then return false end
		local ok, list = pcall(function() return phases.BlacklistForeverQuestsByPhase({}, phases.activePhases.Forever) end)
		Q.later = ok and type(list) == "table" and list or {}
	end
	return Q.later[questID] == true
end
-- Whether the game itself calls a quest PvP (41 is its number for that). ATT only knows by where it lists one
function Q.IsPvP(questID)
	local db = QuestieModule("QuestieDB")
	local ok, tag = pcall(function() return db.GetQuestTagInfo(questID) end)
	return ok and ns.Num(tag) == 41
end
-- Quests that are no longer offered because of one in your log: the one this leads to, or another version of it
function E.Now.Closed(quest)
	for _, id in ipairs(quest.isBreadcrumb and quest.nextQuests or {}) do
		if OnQuest(id) then return "It only leads to a quest you already have." end
	end
	for _, id in ipairs(quest.altQuests or {}) do if OnQuest(id) then return "You have another version of this quest." end end
	local links = Q.Links(quest.questID)
	if links.to and OnQuest(links.to) then return "It only leads to a quest you already have." end
	for _, id in ipairs(links.others) do if OnQuest(id) then return "You have another version of this quest." end end
end
-- Some quests are only there for another one: digging at a grave, a candle from a crate, an antidote. ATT keeps them inside
-- the quest they are for, and nobody offers them without it
function E.Now.PartOf(quest)
	local own = FindQuest(quest.questID)
	local whole = own and own.repeatable and (own.sourceParent or own.parent)
	return whole and whole.key == "questID" and whole.questID ~= quest.questID and whole or nil
end
-- The same for one you did: this character can never take it any more. (the game marks many of these done by itself, not all)
function E.Now.Past(quest)
	if Done(quest.questID) then return nil end
	local links = Q.Links(quest.questID)
	local function Leads(id)
		if not Done(id) then return nil end
		local ok, name = pcall(function() return E.Name(FindQuest(id)) end)
		return "It only leads to " .. (ok and name and "\"" .. name .. "\"" or "another quest") .. ", which you already did."
	end
	if links.to then
		local why = Leads(links.to)
		if why then return why end
	end
	for _, id in ipairs(quest.isBreadcrumb and quest.nextQuests or {}) do
		local why = Leads(id)
		if why then return why end
	end
	for _, id in ipairs(links.others) do if Done(id) then return "You already did another version of this quest." end end
	local whole = E.Now.PartOf(quest)
	if whole and not whole.repeatable and not OnQuest(quest.questID) and Done(whole.questID) then return "It only helps with \"" .. E.Name(whole) .. "\", which you already did." end
end
-- Some quests ask for something an earlier quest gave you. Without it nobody offers them. { item, quest that gave it }
E.Now.gave, E.Now.lacking = {}, {}
function E.Now.Lacks(quest)
	local list = E.Now.gave[quest.questID]
	if not list then
		list = {}
		E.Now.gave[quest.questID] = list
		local from = {}
		local one, many = Before(quest)
		for _, id in IDs(one, many) do
			local source = FindQuest(id)
			for _, child in ipairs(source and source.g or {}) do
				if child.key ~= "objectiveID" and child.itemID then from[math.floor(child.itemID)] = source end
			end
		end
		for _, child in ipairs(next(from) and quest.g or {}) do
			for _, field in ipairs(child.key == "objectiveID" and { "providers", "cost" } or {}) do
				for _, item in ipairs(type(child[field]) == "table" and child[field] or {}) do
					if type(item) == "table" and item[1] == "i" and from[item[2]] then list[#list + 1] = { item[2], from[item[2]] } end
				end
			end
		end
	end
	for _, item in ipairs(list) do
		-- (in your bank counts: you can get it there)
		local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(item[1], true) end)
		if ok and ns.Num(count) == 0 then
			E.Now.lacking[item[1]] = true
			local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(item[1]))
			return "You need " .. (name or "the item") .. " for this, which you got from \"" .. (E.Name(item[2])) .. "\"."
		end
	end
end
-- How good you are at a profession. nil when you don't have it, or when the game doesn't say
E.Now.SMITHS = { [9787] = 164, [9788] = 164 } -- (a weaponsmith or armorsmith counts as a blacksmith)
E.Now.asked = {} -- { [skill] = { [level] = true } }: what steps wait for
function E.Now.Skills()
	local ranks = {}
	pcall(function()
		for index = 1, C_SkillInfo.GetNumSkillLines() do
			local line = C_SkillInfo.GetSkillLineInfo(index)
			local id, rank = line and not line.isHeader and ns.Num(line.skillID), line and ns.Num(line.rank)
			if id and rank then ranks[id] = rank end
		end
	end)
	-- (a folded heading in the skill window hides what is under it)
	pcall(function()
		for _, index in pairs({ GetProfessions() }) do
			local _, _, rank, _, _, _, id = GetProfessionInfo(index)
			id, rank = ns.Num(id), ns.Num(rank)
			if id and rank then ranks[id] = ranks[id] or rank end
		end
	end)
	E.Now.ranks = ranks
	return ranks
end
function E.Now.Skill(o)
	local skill, level = o.requireSkill, ns.Num(o.learnedAt)
	if not (skill and level) then return nil end
	skill = E.Now.SMITHS[skill] or skill
	E.Now.asked[skill] = E.Now.asked[skill] or {}
	E.Now.asked[skill][level] = true
	local rank = (E.Now.ranks or E.Now.Skills())[skill]
	if not rank or rank >= level then return nil end
	local ok, name = pcall(function() return E.Name(ns.att.SearchForField("professionID", skill)[1]) end)
	return "Come back with " .. (ok and name or "this profession") .. " at " .. level .. ". You have " .. rank .. "."
end
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL" }) do pcall(eyes.RegisterEvent, eyes, event) end
	eyes:SetScript("OnEvent", function()
		local old, new = E.Now.ranks or {}, E.Now.Skills()
		for skill, levels in pairs(E.Now.asked) do
			for level in pairs(levels) do
				if ((old[skill] or 0) >= level) ~= ((new[skill] or 0) >= level) then ns.Changed(1) return end
			end
		end
	end)
end)
-- What a vendor asks for something, in copper. Exactly once you had that window open, before that from what the item is
-- worth: vendors ask five times that for armor and weapons and four times for the rest. A good standing takes off up to a
-- tenth, so that is left out: better to go there and be short of a little than to miss what you could have had.
E.Now.fees = {} -- { [copper] = true }: what quests ask for
E.Now.prices, E.Now.waiting, E.Now.sums = {}, {}, {} -- { [item] = copper }, items the game still looks up, amounts asked for
function E.Now.Price(o)
	local item = ns.Num(o.itemID)
	item = item and math.floor(item)
	if type(o.cost) == "table" then return nil end
	if not item or E.Now.prices[item] or ns.Num(o.cost) then return item and E.Now.prices[item] or ns.Num(o.cost) end
	local ok, name, _, _, _, _, _, _, _, _, _, worth, class = pcall(C_Item and C_Item.GetItemInfo or GetItemInfo, item)
	if ok and not name and E.Now.waiting[item] == nil then E.Now.waiting[item] = true end
	worth, class = ok and ns.Num(worth), ok and ns.Num(class)
	if not worth or worth <= 0 then return nil end
	return math.floor(worth * ((class == 2 or class == 4) and 5 or 4) * 0.9), true
end
-- What a vendor would not sell to you when you had its window open: the game itself says so, so that beats what we worked out.
-- Until you open that window again, are another level, or a day later: what it takes can be done by then.
function E.Now.Today() return (ns.Num(UnitLevel("player")) or 0) .. ":" .. math.floor((ns.Num(time()) or 0) / 86400) end
function E.Now.Refused(o)
	local item = ns.Num(o.itemID)
	return item and ns.char.refused and ns.char.refused[math.floor(item)] == E.Now.Today() or false
end
-- What you can't pay for at these stops is no step now. Of several things at one vendor the cheapest go first.
function E.Now.Afford(stops)
	local money
	pcall(function() money = ns.Num(GetMoney()) end)
	E.Now.sums = {}
	if not money then return end
	for index = #stops, 1, -1 do
		local stop, goods = stops[index], {}
		for _, thing in ipairs(stop.things) do
			local price, about = nil, nil
			if thing.verb == "Buy from" and thing.status == "ready" and not thing.viaQuest then price, about = E.Now.Price(thing.o) end
			if price and price > 0 then goods[#goods + 1] = { thing = thing, price = price, about = about } end
		end
		table.sort(goods, function(a, b) if a.price ~= b.price then return a.price < b.price end return a.thing.key < b.thing.key end)
		local sum, short = 0, false
		for _, good in ipairs(goods) do
			sum = sum + good.price
			E.Now.sums[sum] = true
			if sum > money then
				local text = C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString or GetCoinTextureString
				local ok, costs = pcall(function() return text(good.price) end)
				good.thing.status, short = "money", true
				good.thing.reason = "You don't have enough money for this" .. (ok and ns.Text(costs) and ". It costs " .. (good.about and "about " or "") .. costs or "") .. "."
			end
		end
		if short then
			local left, lead = {}, nil
			for _, thing in ipairs(stop.things) do
				if thing.status ~= "money" then
					left[#left + 1] = thing
					if thing == stop.lead or not lead then lead = thing end
				end
			end
			stop.things, stop.lead = left, lead
			if #left == 0 then table.remove(stops, index) end
		end
	end
end
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "PLAYER_MONEY", "GET_ITEM_INFO_RECEIVED" }) do pcall(eyes.RegisterEvent, eyes, event) end
	local had
	pcall(function() had = ns.Num(GetMoney()) end)
	eyes:SetScript("OnEvent", function(_, event, item)
		if event == "GET_ITEM_INFO_RECEIVED" then
			item = ns.Num(item)
			if item and E.Now.waiting[item] then
				E.Now.waiting[item] = false
				ns.Debounce("prices", 1, function() ns.Changed(0) end)
			end
			return
		end
		-- (only when it makes a difference: not with every copper you loot)
		local ok, now = pcall(function() return ns.Num(GetMoney()) end)
		if not (ok and now) then return end
		for _, sums in ipairs({ E.Now.sums, E.Now.fees }) do
			for sum in pairs(sums) do
				if (sum > now) ~= (sum > (had or 0)) then ns.Changed(1) break end
			end
		end
		had = now
	end)
end)
-- What you hand over without ever accepting the quest: nobody can take it before you have all of it with you
E.Now.watched = {} -- { [item] = { have, needs } }
function E.Now.Need(item, need, count)
	local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(item))
	return "You need " .. need .. "x " .. (name or "an item") .. " with you for this. You have " .. count .. "."
end
function E.Now.Short(quest)
	local reason
	for _, item in ipairs(E.Bring(quest) or {}) do
		local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(item.id) end)
		count = ok and ns.Num(count)
		if count then
			local known = E.Now.watched[item.id] or { needs = {} }
			E.Now.watched[item.id] = known
			known.have, known.needs[item.need] = known.have or count, true
			if count < item.need and not reason and not E.Now.Opens(quest) then
				reason = E.Now.Need(item.id, item.need, count)
			end
		end
	end
	return reason
end
-- (it turned up after all)
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	pcall(eyes.RegisterEvent, eyes, "BAG_UPDATE_DELAYED")
	eyes:SetScript("OnEvent", function()
		for item in pairs(E.Now.lacking) do
			local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(item, true) end)
			if ok and (ns.Num(count) or 0) > 0 then
				E.Now.lacking[item] = nil
				ns.Changed(0.5)
			end
		end
		-- (only when it makes a difference: not with every piece of cloth you loot)
		for item, known in pairs(E.Now.watched) do
			local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(item) end)
			count = ok and ns.Num(count)
			if count and count ~= known.have then
				local matters = ns.Auction.Counts and ns.Auction.Counts(item)
				for need in pairs(known.needs) do matters = matters or (count >= need) ~= (known.have >= need) end
				known.have = count
				if matters then ns.Changed(0.5) end
			end
		end
	end)
end)
-- (ahead: as if what comes before it is done)
function E.QuestStatus(quest, ahead)
	local id = quest.questID
	if OnQuest(id) then return ReadyToTurnIn(id) and "turnin" or "active" end
	if quest.locked then return "locked", "You made a choice that closed this quest off." end
	local past = E.Now.Past(quest)
	if past then return "locked", past end
	local closed = E.Now.Closed(quest)
	if closed then return "closed", closed end
	if Q.NotYet(id) then return "closed", "Not in WoW Forever yet, as far as Questie knows." end
	local season = E.Now.Season(quest)
	if season then return "season", season end
	if not ahead and #E.Missing(quest) > 0 then return "blocked" end
	local no, why = Q.NotNow(quest)
	if no then return no, why end
	local lacks = E.Now.Lacks(quest)
	if lacks then return "item", lacks end
	local level = LevelNeeded(quest)
	if level > (ns.Num(UnitLevel("player")) or 1) then return "level", "Come back at level " .. level .. "." end
	local skill = E.Now.Skill(quest)
	if skill then return "skill", skill end
	local points = LegacyNeeded(quest)
	if points then
		local have = E.LegacyPoints()
		if not have then return "points", "This needs " .. points .. " Legacy points." end
		if have < points then return "points", "This needs " .. points .. " Legacy points. You have " .. have .. "." end
	end
	local faction = ReputationNeeded(quest)
	if faction then return "rep", "You need a better standing with " .. faction .. "." end
	local short = E.Now.Short(quest)
	if short then return "item", short end
	local fee = Q.CantPay(quest)
	if fee then return "money", fee end
	local other = Q.Unchosen(quest)
	if other then return "closed", other end
	return "ready"
end

---------------------------------------------------------------------------
-- Where to go for a Thing. Fills in: points, who, whoKey, verb
---------------------------------------------------------------------------
-- Where an NPC really is. ATT has a few dozen of them where they stand on the map of another version of the game, most of
-- them in Orgrimmar. So where you met them yourself comes first, then Questie when both know one spot in the same zone.
function Q.Spot(id, points)
	local met = ns.db.metAt[id]
	if met then return { met } end
	if points and #points == 1 then
		local spots = SpawnPoints("n", id)
		if spots and #spots == 1 and spots[1][1] == points[1][1] then return spots end
	end
	return points
end
local function UsePlace(thing, kind, id)
	local field = kind == "n" and "npcID" or "objectID"
	if not thing.who then
		thing.whoKey, thing.whoKind, thing.whoID = kind .. id, kind, id
		thing.who = kind == "n" and E.NPCName(id) or kind == "o" and E.ObjectName(id) or nil
	end
	if thing.points then return true end
	for _, source in ipairs(ns.att.SearchForObject(field, id, "key", true) or {}) do
		thing.points = CoordPoints(source.coords)
		if thing.points then break end
	end
	thing.points = thing.points or SpawnPoints(kind, id)
	if kind == "n" then thing.points = Q.Spot(id, thing.points) end
	return thing.points ~= nil
end
-- Who gives a quest. With one in each city it is the one at the spot the step leads to, not the first on the list
function Q.Giver(quest)
	local ids = {}
	for _, id in IDs(quest.qg, quest.qgs) do ids[#ids + 1] = id end
	if #ids < 2 then return ids[1] end
	local spots, all, mine = {}, {}, nil
	for _, id in ipairs(ids) do
		local one = {}
		if not OtherSide(id) then
			UsePlace(one, "n", id)
			mine = mine or id
		end
		spots[id] = one.points
		for _, point in ipairs(one.points or {}) do all[#all + 1] = point end
	end
	local at = E.Nearest(CoordPoints(quest.coords) or all, E.PlayerWorld())
	local world, best, least = at and E.World(at), nil, nil
	for _, id in ipairs(ids) do
		for _, point in ipairs(world and spots[id] or {}) do
			local distance = point[1] == at[1] and E.Distance(world, point)
			if distance and (not least or distance < least) then best, least = id, distance end
		end
	end
	return best or mine or ids[1]
end
-- You are talking to somebody who is not where Compass thinks: from now on it knows
local MISPLACED = 40 -- yards
function Q.Meet()
	local guid = ns.Text(UnitGUID("npc"))
	local id = guid and guid:sub(1, 8) == "Creature" and tonumber((select(6, strsplit("-", guid))))
	if not id or Paths(id) then return end
	local known, me = {}, E.PlayerWorld()
	UsePlace(known, "n", id)
	local _, distance = E.Nearest(known.points, me)
	-- (somewhere else altogether: a guest or somebody's own vendor)
	if not distance or distance <= MISPLACED then return end
	local map = C_Map.GetBestMapForUnit("player")
	local x, y = C_Map.GetPlayerMapPosition(map, "player"):GetXY()
	x, y = ns.Num(x), ns.Num(y)
	if not (x and y) then return end
	for _, point in ipairs(known.points) do
		if point[1] == map then
			ns.db.metAt[id] = { map, x * 100, y * 100 }
			ns.Changed(0.5)
			return
		end
	end
end
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE", "MERCHANT_SHOW", "TRAINER_SHOW" }) do pcall(eyes.RegisterEvent, eyes, event) end
	eyes:SetScript("OnEvent", function() pcall(Q.Meet) end)
end)
local function UseCreatures(thing, o)
	local found
	for index, id in IDs(o.cr, o.crs) do
		if index > 25 then break end
		if UsePlace(thing, "n", id) then found = true break end
		found = found or false
	end
	if found ~= nil and o.crs and #o.crs > 1 then thing.several = true end
	return found
end
local function UseProviders(thing, o)
	for _, provider in ipairs(o.providers or {}) do
		if (provider[1] == "n" or provider[1] == "o") and provider[2] > 0 and UsePlace(thing, provider[1], provider[2]) then return true end
	end
end

-- What a quest wants you to find, by where the item itself comes from: who drops it, or where it lies. Some things are made
-- of parts (a manual of its cover and pages): then to a part you don't have yet. Returns the place, and all the parts
-- when there are several: { id, who, several }.
function Q.Loot(quest, finished)
	local best, names, seen = nil, {}, {}
	local function Look(id)
		if seen[id] then return end
		seen[id] = true
		local place, own = {}, nil
		local function Use(source)
			if source.itemID and math.floor(source.itemID) == id and source.key ~= "questID" and not place.points then
				local parent = source.parent
				UseCreatures(place, source)
				if not place.points then UseProviders(place, source) end
				-- (an exact spot of its own counts for more than all places its owner can be)
				place.points = CoordPoints(source.coords) or place.points
				local from = parent and (parent.key == "npcID" and "n" or parent.key == "objectID" and "o")
				if not place.points and from and type(parent[parent.key]) == "number" and parent[parent.key] > 0 then UsePlace(place, from, parent[parent.key]) end
			end
		end
		for _, child in ipairs(quest.g or {}) do Use(child) end
		if not place.points then for _, source in ipairs(ns.att.SearchForObject("itemID", id, "field", true) or {}) do Use(source) end end
		if not place.points then
			local kind, who, several = Q.Dropper(id)
			if kind and UsePlace(place, kind, who) then place.several = several end
		end
		if not place.points then return end
		names[#names + 1] = { id = id, who = place.who, several = place.several }
		local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(id) end)
		place.have = ok and (ns.Num(count) or 0) > 0 or false
		-- (with some of everything: what many carry is what it takes more of)
		if not best or best.have and not place.have or best.have and place.have and place.several and not best.several then best = place end
	end
	for _, child in ipairs(quest.g or {}) do
		if child.key == "objectiveID" and not finished[child.objectiveID] and not best then
			for _, list in ipairs({ child.providers or {}, type(child.cost) == "table" and child.cost or {} }) do
				for _, item in ipairs(list) do if type(item) == "table" and item[1] == "i" and item[2] then Look(item[2]) end end
			end
		end
	end
	return best, #names > 1 and names or nil
end
-- What you hand over and don't have yet, when it can be got in the zone of the quest itself: first to where it is. Returns
-- the place, and what: { id, need }. What you can buy is another step (see Auction.lua), unless it just lies around.
-- (what lies around and neither ATT nor Questie knows the spots of: { [object] = points })
Q.SPOTS = {
	-- Bloodpetal Sprout: all over Un'Goro Crater, these are some of them
	[164958] = {
		{ 1449, 48, 14.1 }, { 1449, 51.8, 15.4 }, { 1449, 48.4, 17.8 }, { 1449, 38.3, 19.4 }, { 1449, 44, 20.4 }, { 1449, 33.8, 23.3 }, { 1449, 37.1, 25 },
		{ 1449, 45.4, 26.2 }, { 1449, 37.9, 27.7 }, { 1449, 34.5, 30.7 }, { 1449, 30, 31.4 }, { 1449, 51, 31.4 }, { 1449, 49.2, 33.4 }, { 1449, 41.5, 35.1 },
		{ 1449, 26.4, 37.4 }, { 1449, 47.4, 39.4 }, { 1449, 33.8, 39.1 }, { 1449, 29.3, 42.5 }, { 1449, 44.7, 42.4 }, { 1449, 33.7, 45.2 }, { 1449, 27.7, 46 },
		{ 1449, 24.8, 49.4 }, { 1449, 41.4, 50.4 }, { 1449, 31.1, 52.7 }, { 1449, 25.9, 55.4 }, { 1449, 43.2, 58.5 }, { 1449, 32.8, 60.9 }, { 1449, 37.5, 65.2 },
		{ 1449, 42.9, 66.1 }, { 1449, 27.8, 67.2 }, { 1449, 34.1, 68.3 }, { 1449, 47.4, 69.4 }, { 1449, 41.8, 73.8 }, { 1449, 35.9, 78.8 }, { 1449, 41.5, 80.4 },
	},
}
function Q.Fetch(quest, bring)
	local giver, maps, npc = { points = CoordPoints(quest.coords) }, {}, Q.Giver(quest)
	if not giver.points and npc then UsePlace(giver, "n", npc) end
	if not giver.points then UseProviders(giver, quest) end
	for _, point in ipairs(giver.points or {}) do maps[point[1]] = true end
	local function Here(place)
		local points = {}
		for _, point in ipairs(place and place.points or {}) do if maps[point[1]] then points[#points + 1] = point end end
		if #points == 0 then return nil end
		place.points = points
		return place
	end
	local db, best, what = QuestieModule("QuestieDB"), nil, nil
	local function Ask(item, field)
		local ok, ids = pcall(function() return db.QueryItemSingle(item, field) end)
		return ok and type(ids) == "table" and ids or {}
	end
	for _, item in ipairs(bring) do
		local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(item.id) end)
		if ok and (ns.Num(count) or 0) < item.need then
			local place
			-- (what everybody sells and many creatures carry, like cloth, is something to buy)
			local free = ns.Auction.Tradable and ns.Auction.Tradable(item.id) == false
			local lies = Ask(item.id, "objectDrops")
			local known, _, _, _, _, _, class = pcall(function() return (C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant)(item.id) end)
			local goods = known and ns.Num(class) == 7 -- (the game's own "Trade Goods")
			for _, id in ipairs((free or not goods and not Ask(item.id, "npcDrops")[1]) and lies or {}) do
				local one = { points = Q.SPOTS[id] }
				UsePlace(one, "o", id)
				place = place or Here(one)
			end
			-- (never to a creature for what lies around, and never to a vendor)
			if not place and not lies[1] then
				local sold = Ask(item.id, "vendors")[1] ~= nil or not free
				for _, source in ipairs(ns.att.SearchForObject("itemID", item.id, "field", true) or {}) do sold = sold or source.key ~= "questID" and source.cost ~= nil end
				place = not sold and Here((Q.Loot({ g = { { key = "objectiveID", objectiveID = 1, cost = { { "i", item.id, item.need } } } } }, {}))) or nil
			end
			-- (all of it has to be possible, or the rest is no use)
			if not place then return nil end
			if not best then best, what = place, { id = item.id, need = item.need } end
		end
	end
	return best, what
end
-- "3 of 15" of what you are getting, for all quests of this step together
function Q.Fetched(stop)
	local id, need, had = stop.lead.fetch.id, 0, {}
	for _, thing in ipairs(stop.things) do
		local quest = thing.viaQuest or thing.o
		if thing.fetch and thing.fetch.id == id and not had[quest.questID] then
			had[quest.questID] = true
			need = need + thing.fetch.need
		end
	end
	local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(id) end)
	return need > 1 and (ok and ns.Num(count) or 0) .. " of " .. need or nil
end
-- The profession that makes an item, by ATT: nil when nobody does
local makers = {}
function Q.Maker(id)
	if makers[id] == nil then
		makers[id] = false
		for _, source in ipairs(ns.att.SearchForObject("itemID", id, "field", true) or {}) do
			local parent, depth = source.sourceParent or source.parent, 0
			while parent and depth < 25 and not makers[id] do
				if parent.key == "professionID" then makers[id] = parent end
				parent, depth = parent.sourceParent or parent.parent, depth + 1
			end
			if makers[id] then break end
		end
	end
	return makers[id] or nil
end
-- A quest that only wants things you make or buy: there is no place to go to. Fills in wants ({ { id, need } }) and the note
function Q.Wants(thing, quest, finished)
	local wants, trades, seen, loose = {}, {}, {}, false
	for _, child in ipairs(quest.g or {}) do
		if child.key == "objectiveID" and not finished[child.objectiveID] then
			local some = false
			for _, item in ipairs(type(child.cost) == "table" and child.cost or {}) do
				if type(item) == "table" and item[1] == "i" and item[2] and Q.Held(item[2], item[3] or 1) >= (item[3] or 1) then some = true
				elseif type(item) == "table" and item[1] == "i" and item[2] then
					local maker = Q.Maker(item[2])
					if not maker and not (ns.Auction.Tradable and ns.Auction.Tradable(item[2])) then return end
					some, loose = true, loose or not maker
					wants[#wants + 1] = { id = item[2], need = item[3] or 1 }
					if maker and not seen[maker.professionID] then
						seen[maker.professionID] = true
						trades[#trades + 1] = (E.Name(maker))
					end
				end
			end
			if not some then return end
		end
	end
	if #wants == 0 then return end
	thing.wants = wants
	thing.note = (#trades > 0 and (loose and "Some of this is made with " or "Made with ") .. table.concat(trades, " and ") .. ". " or "")
		.. (loose and "Not found in one place: loot it along the way, or buy it from other players." or "Make it yourself, or buy it from other players.")
end
-- What using an item does, in the game's own words: "Join the cover and 5 pages to create the Samophlange Manual."
-- (the game only knows it a moment after it is asked: nil until then)
function Q.UseText(id)
	local ok, text = pcall(function()
		local _, spell = (C_Item and C_Item.GetItemSpell or GetItemSpell)(id)
		return spell and (C_Spell and C_Spell.GetSpellDescription or GetSpellDescription)(spell)
	end)
	text = ok and ns.Text(text) or nil
	if text and text ~= "" then return text end
	local trigger = ns.Text(ITEM_SPELL_TRIGGER_ONUSE) or "Use:"
	local fine, tip = pcall(function() return C_TooltipInfo.GetItemByID(id) end)
	for _, line in ipairs(fine and type(tip) == "table" and tip.lines or {}) do
		local words = ns.Text(line.leftText)
		if words and words:sub(1, #trigger) == trigger then return (words:sub(#trigger + 1):gsub("^%s+", "")) end
	end
end
-- The parts of something you put together: how, and of each whether you have it or who does
function Q.PartLines(parts, Say)
	local how
	for _, part in ipairs(parts) do how = how or Q.UseText(part.id) end
	if how then Say(how) end
	for _, part in ipairs(parts) do
		local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(part.id))
		local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(part.id) end)
		count = ok and ns.Num(count) or 0
		if not name then E.waiting = true
		elseif count > 0 and not part.several then Say("you have it", name .. ": ")
		else Say((count > 0 and "you have " .. count .. ", more " or "") .. (part.who and "from " .. part.who .. (part.several and " and others" or "") or "still to find"), name .. ": ") end
	end
end

-- Some quests are never accepted: you hand over the items and it is done (A Donation of Wool). What it takes, as a list of
-- { id, need }, or nil for an ordinary quest. ATT knows what a quest costs, and Questie has nothing to say about the
-- objectives of just these. What the game showed when you were there counts for more.
function E.Bring(quest)
	local id, items = quest.questID, {}
	local seen = ns.db.onSpot[id]
	if seen == false then return nil end
	local function Add(cost)
		for _, one in ipairs(type(cost) == "table" and cost or {}) do
			if type(one) == "table" and one[1] == "i" and one[2] then items[#items + 1] = { id = one[2], need = one[3] or 1 } end
		end
	end
	Add(quest.cost)
	for _, child in ipairs(quest.g or {}) do if child.key == "objectiveID" then Add(child.cost) end end
	-- (one that no longer costs you anything of your own: an item another quest gave you for it)
	if #items == 0 and (seen or Q.OnTheSpot(id)) then
		for _, item in ipairs(type(quest.qis) == "table" and quest.qis or { quest.qi }) do
			if ns.Num(item) then items[#items + 1] = { id = item, need = 1 } end
		end
	end
	if seen then return items end
	if #items == 0 or not Q.OnTheSpot(id) then return nil end
	return items
end
-- What a quest needs can still be inside something it gave you, like the Warsong Reports in the Bundle of Reports. That
-- something, when you have it with you: { id, icon, name }. The game knows what can be opened.
function E.Now.Opens(quest)
	local depth = 0
	while quest and depth < 5 do
		depth = depth + 1
		for _, item in ipairs(quest.key == "questID" and (type(quest.qis) == "table" and quest.qis or { quest.qi }) or {}) do
			local ok, found = pcall(function()
				if (ns.Num((C_Item and C_Item.GetItemCount or GetItemCount)(item)) or 0) == 0 then return nil end
				for bag = 0, 4 do
					for slot = 1, C_Container.GetContainerNumSlots(bag) do
						local info = C_Container.GetContainerItemInfo(bag, slot)
						if info and ns.Num(info.itemID) == item and info.hasLoot then return { id = item, icon = info.iconFileID } end
					end
				end
			end)
			if ok and found then
				found.name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(item)) or "what the quest gave you"
				return found
			end
		end
		quest = quest.parent
	end
end
-- What to open before this step can be done, or nil
function E.OpenFirst(thing)
	local quest = thing.viaQuest or thing.o.key == "questID" and thing.o
	if not quest then return nil end
	if thing.status == "active" then return E.Now.Opens(quest) end
	for _, item in ipairs(thing.status == "ready" and thing.bring or {}) do
		local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(item.id) end)
		if ok and (ns.Num(count) or 0) < item.need then return E.Now.Opens(quest) end
	end
end
-- "Wool Cloth 12/60": what is in your bags of it
function E.BringText(items)
	local texts = {}
	for _, item in ipairs(items) do
		local count = C_Item and C_Item.GetItemCount or GetItemCount
		local ok, have = pcall(function() return count(item.id) end)
		have = ok and ns.Num(have) or 0
		local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(item.id)) or "an item"
		texts[#texts + 1] = name .. " " .. math.min(have, item.need) .. "/" .. item.need
	end
	return table.concat(texts, ", ")
end
-- Whether there is only something to hand over at this stop, and no quest to accept
function E.OnlyBring(stop)
	for _, thing in ipairs(stop.things) do if not thing.bring then return false end end
	return #stop.things > 0
end
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "QUEST_DETAIL", "QUEST_PROGRESS" }) do pcall(eyes.RegisterEvent, eyes, event) end
	eyes:SetScript("OnEvent", function(_, event)
		local id = GetQuestID and ns.Num(GetQuestID())
		if not id or id == 0 or OnQuest(id) then return end
		-- (asked for the items without being on the quest, or offered it after all)
		local spot = event == "QUEST_PROGRESS"
		local quest = FindQuest(id)
		if not quest or (E.Bring(quest) ~= nil) == spot then return end
		ns.db.onSpot[id] = spot
		ns.Changed(0)
	end)
end)
-- A few quests are only offered after you told somebody else what you want to be. ATT and Questie don't know about it.
-- who to tell, where (for without Questie), and what you can choose: { spell that names it, quest, who offers that }
Q.CHOICES = {
	{ npc = 11176, name = "Krathok Moltenfist", at = { 1454, 80, 23.2 }, { 9788, 5301, 11177, "Armorsmith" }, { 9787, 5302, 11178, "Weaponsmith" } },
	{ npc = 11145, name = "Myolor Sunderfury", at = { 1455, 52, 41 }, { 9788, 5283, 5164, "Armorsmith" }, { 9787, 5284, 11146, "Weaponsmith" } },
}
function Q.ChoiceName(option)
	local ok, name = pcall(function() return ns.Text(C_Spell.GetSpellName(option[1])) end)
	return ok and name and name ~= "" and name or option[4]
end
function Q.Choice(id)
	for _, choice in ipairs(Q.CHOICES) do
		for _, option in ipairs(choice) do if option[2] == id then return choice, option end end
	end
end
-- You chose the other one: why this quest isn't offered
function Q.Unchosen(quest)
	local choice, option = Q.Choice(quest.questID)
	local chose = choice and ns.char.chose[choice.npc]
	if not chose or chose == option[1] then return nil end
	return "You chose something else. To get this one, tell " .. (E.NPCName(choice.npc) or choice.name) .. " you want to be: " .. Q.ChoiceName(option) .. "."
end
-- Not chosen yet: the step is to go and choose. The quest itself comes after that
function Q.Choose(thing, quest)
	local choice = Q.Choice(quest.questID)
	if not choice or ns.char.chose[choice.npc] then return false end
	UsePlace(thing, "n", choice.npc)
	thing.who, thing.points = thing.who or choice.name, thing.points or { choice.at }
	thing.verb, thing.choice = "Talk to", choice
	local names, offers = {}, {}
	for index, option in ipairs(choice) do
		names[index] = Q.ChoiceName(option)
		offers[index] = names[index] .. ": " .. (E.NPCName(option[3]) or "somebody else")
	end
	thing.note = (ns.char.chose[choice.npc] == false and "The quest wasn't offered to you, so choose once more. " or "")
		.. "Tell them what you want to be: " .. table.concat(names, " or ") .. ". You can't be both. After that you get the quest (" .. table.concat(offers, ", ") .. ")."
	return true
end
ns.On("READY", function()
	local said = {}
	local function Chose(npc, spell)
		if ns.char.chose[npc] == spell then return end
		ns.char.chose[npc] = spell
		ns.Changed(0)
	end
	local function Picked(option)
		local pick = option and said[option]
		if pick then Chose(pick[1], pick[2]) end
	end
	local function Look(event)
		local id = event == "QUEST_DETAIL" and GetQuestID and ns.Num(GetQuestID())
		local choice, option = Q.Choice(id or 0)
		-- (offered: so that is what you chose, however long ago)
		if choice then Chose(choice.npc, option[1]) end
		if event ~= "GOSSIP_SHOW" then return end
		said = {}
		local guid = ns.Text(UnitGUID("npc"))
		local npc = guid and guid:sub(1, 8) == "Creature" and tonumber((select(6, strsplit("-", guid))))
		for _, one in ipairs(npc and Q.CHOICES or {}) do
			if one.npc == npc then
				for _, line in ipairs(C_GossipInfo.GetOptions() or {}) do
					local text, found = (ns.Text(line.name) or ""):lower(), nil
					for _, what in ipairs(one) do
						-- (a line that names both says nothing)
						if text:find(Q.ChoiceName(what):lower(), 1, true) then found = found == nil and what[1] end
					end
					local key = ns.Num(line.gossipOptionID)
					if found and key then said[key] = { npc, found } end
				end
			end
			for _, what in ipairs(one) do
				if what[3] == npc and not OnQuest(what[2]) then
					local offered = false
					for _, quest in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do offered = offered or ns.Num(quest.questID) == what[2] end
					if offered then Chose(one.npc, what[1])
					elseif ns.char.chose[one.npc] == what[1] then Chose(one.npc, false) end
				end
			end
		end
	end
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "GOSSIP_SHOW", "QUEST_DETAIL" }) do pcall(eyes.RegisterEvent, eyes, event) end
	eyes:SetScript("OnEvent", function(_, event) pcall(Look, event) end)
	if C_GossipInfo and C_GossipInfo.SelectOption then hooksecurefunc(C_GossipInfo, "SelectOption", function(option) pcall(Picked, option) end) end
end)
local PlaceQuest
local function PlaceFromParents(thing, o)
	local constants = ns.att.HeaderConstants or {}
	local parent, depth = o.sourceParent or o.parent, 0
	while parent and depth < 25 do
		depth = depth + 1
		local key = parent.key
		if key == "questID" then
			thing.viaQuest = parent
			if Done(parent.questID) then
				thing.status, thing.reason = "locked", "This was a reward from a quest you already finished."
				return
			end
			PlaceQuest(thing, parent)
			return
		elseif (key == "npcID" or key == "objectID") and type(parent[key]) == "number" and parent[key] > 0 then
			if not thing.points then
				local kind = key == "npcID" and "n" or "o"
				if not thing.who then
					thing.whoKey, thing.whoKind, thing.whoID = kind .. parent[key], kind, parent[key]
					thing.who = kind == "n" and E.NPCName(parent[key]) or kind == "o" and E.ObjectName(parent[key]) or nil
				end
				thing.points = CoordPoints(parent.coords)
				if not thing.points then UsePlace(thing, kind, parent[key]) end
			end
		elseif key == "encounterID" then
			if not thing.who then UseCreatures(thing, parent) end
			thing.who = thing.who or E.Name(parent)
			thing.whoKey = thing.whoKey or ("e" .. tostring(parent.encounterID))
		elseif key == "instanceID" then
			thing.status, thing.instance = "dungeon", parent
			thing.points = CoordPoints(parent.coords)
			return
		elseif key == "headerID" then
			if parent.headerID == constants.VENDORS then thing.verb = "Buy from"
			elseif parent.headerID == constants.RARES then thing.rare = true
			elseif parent.headerID == constants.ZONE_DROPS and not thing.whoKey then thing.roam = true end
			if not thing.points and not thing.whoKey then thing.points = CoordPoints(parent.coords) end
		elseif key == "mapID" then
			return
		end
		parent = parent.sourceParent or parent.parent
	end
end

-- Where the objectives of a quest are, leaving out the ones that are done. nil when nobody knows.
local function ObjectivePlace(quest, finished)
	for _, child in ipairs(quest.g or {}) do
		if child.key == "objectiveID" and not finished[child.objectiveID] then
			local place = {}
			place.points = CoordPoints(child.coords)
			if not UseCreatures(place, child) then UseProviders(place, child) end
			if place.points then return place end
		end
	end
end
-- Some quests need something that only another quest gives: an antidote from someone who wants poison for it first. ATT
-- keeps such a quest inside the one that needs it. The step is then that quest, wherever it is: one to hand in goes
-- before one you are on, and that before a new one.
-- (one that gives something to use somewhere, not to collect, is over once you have it with you: the game only ticks the
-- objective off when it was used. Used up or expired: then you need it again)
function Q.HasFrom(objective, asked)
	if asked and asked.type == "item" then return false end
	for _, provider in ipairs(objective.providers or {}) do
		if provider[1] == "i" then
			local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(provider[2]) end)
			count = ok and ns.Num(count)
			if count then
				-- (look again when it arrives or runs out)
				local known = E.Now.watched[provider[2]] or { needs = {} }
				E.Now.watched[provider[2]] = known
				known.have, known.needs[1] = known.have or count, true
				local quest = objective.questID
				if count > 0 then
					E.Now.carried[quest or 0] = provider[2]
					return true
				end
				if E.Now.carried[quest or 0] == provider[2] then E.Now.carried[quest or 0] = nil end
				E.Now.lasts[provider[2]] = nil
			end
		end
	end
	return false
end
local function Helper(quest, finished, depth, objectives)
	if depth >= 3 then return nil end
	local best
	for _, other in ipairs(quest.g or {}) do
		local helps = false
		for _, child in ipairs(other.key == "questID" and other.g or {}) do
			helps = helps or child.key == "objectiveID" and child.questID == quest.questID and not finished[child.objectiveID]
				and not Q.HasFrom(child, objectives and objectives[child.objectiveID])
		end
		if helps and (OnQuest(other.questID) or other.repeatable or not Done(other.questID)) and ns.att.CurrentCharacterFilters(other) then
			local chain = E.Chain(other)
			-- (some are only offered while you are on the quest that needs it: then it is open now)
			local open = chain[1].questID == quest.questID and chain[2] == other
			local first = open and other or chain[1]
			if first.questID ~= quest.questID then
				local step = {}
				PlaceQuest(step, first, depth + 1, open)
				if E.STATUS[step.status].doable and step.points and not step.around and (not best or E.STATUS[step.status].order < E.STATUS[best.status].order) then
					best = step
					best.viaQuest = step.viaQuest or first
				end
			end
		end
	end
	return best
end
-- Where the current step of a quest is
PlaceQuest = function(thing, quest, depth, open)
	thing.status, thing.reason = E.QuestStatus(quest)
	if open and thing.status == "blocked" then thing.status = "ready" end
	local id = quest.questID
	if thing.status == "turnin" then
		thing.verb = "Turn in to"
		local kind, target = Q.TurnIn(id)
		if kind and UsePlace(thing, kind, target) then return end
		if kind and Q.UseInside(thing, Q.Inside(kind, target)) then return end
		thing.who, thing.whoKey, thing.points = nil, nil, GamePoints(id)
		if thing.points then
			thing.whoKey = "q" .. id
			return
		end
		thing.note = "Most quests end where they began. If not, check your quest log."
	elseif thing.status == "active" then
		thing.verb = "Finish the objectives"
		local finished = {}
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, id)
		for index, objective in ipairs(ok and objectives or {}) do finished[index] = objective.finished end
		thing.whoKey = "q" .. id
		if Failed(id) then
			thing.points = CoordPoints(quest.coords)
			local npc = Q.Giver(quest)
			if npc then
				UsePlace(thing, "n", npc)
				thing.whoKind, thing.whoID, thing.who = "n", npc, E.NPCName(npc)
			end
			if not thing.points then UseProviders(thing, quest) end
			thing.whoKey, thing.failed = "q" .. id, true
			thing.note = "You failed this quest. Abandon it in your quest log, then take it again" .. (thing.who and " from " .. thing.who or "") .. "."
			return
		end
		local place = ObjectivePlace(quest, finished)
		local step = not place and Helper(quest, finished, depth or 0, ok and objectives)
		if step then
			for key, value in pairs(step) do thing[key] = value end
			thing.helps = quest
			return
		end
		if place then
			thing.points, thing.who, thing.several = place.points, place.who, place.several
			thing.whoKind, thing.whoID = place.whoKind, place.whoID
			return
		end
		thing.points = not thing.unmarked and GamePoints(id) or nil
		local gone = Q.DoneTargets(quest, finished, ok and objectives)
		local points, kind, target = Q.Objective(id, gone)
		thing.points = thing.points or points
		if target then
			thing.whoKind, thing.whoID = kind, target
			thing.who = kind == "n" and E.NPCName(target) or kind == "o" and E.ObjectName(target) or nil
		end
		thing.note = "Follow your quest log for the exact objectives."
		-- (for what is inside a dungeon the game marks the entrance: that makes it no less a quest of the dungeon)
		if thing.points and not points then
			local other = { unmarked = true }
			PlaceQuest(other, quest, depth)
			if other.dungeon and other.status == "active" then
				other.unmarked, other.points = nil, other.points or thing.points
				for key, value in pairs(other) do thing[key] = value end
				return
			end
		end
		if not thing.points then
			local loot, parts = Q.Loot(quest, finished)
			if loot then
				thing.points, thing.who, thing.several = loot.points, loot.who, loot.several
				thing.whoKind, thing.whoID, thing.parts = loot.whoKind, loot.whoID, parts
				if parts then thing.note = "You put this together from parts." end
			end
		end
		-- nobody knows where: most are done near where the quest came from. Better there than forgotten
		if not thing.points then Q.Wants(thing, quest, finished) end
		if not thing.points and not thing.wants then Q.LookedUp(thing, quest) end
		if not thing.points and not thing.wants then Q.StraightOn(thing, quest) end
		if not thing.points and not thing.wants then
			local other = Q.OtherPlace(id, gone)
			if other then thing.points, thing.who, thing.whoKind, thing.whoID, thing.sold = other.points, other.who, other.whoKind, other.whoID, other.sold end
		end
		-- inside a dungeon: to its entrance
		local found, whose
		if not thing.points and not thing.wants then found, whose = Q.DungeonOf(quest, finished, gone) end
		if found then
			Q.UseInside(thing, found)
			if whose and not thing.who then thing.whoKind, thing.whoID, thing.who = whose[1], whose[2], (whose[1] == "n" and E.NPCName or E.ObjectName)(whose[2]) end
		end
		if not thing.points and not thing.wants then
			local from, back = {}, true
			local kind, target = Q.TurnIn(id)
			if kind then UsePlace(from, kind, target) end
			if not from.points then from, back = { points = CoordPoints(quest.coords) }, false end
			for _, npc in IDs(quest.qg, quest.qgs) do
				if not from.points then UsePlace(from, "n", npc) end
				break
			end
			if not from.points then UseProviders(from, quest) end
			thing.points, thing.around = from.points, from.points and true or nil
			if thing.around then
				thing.note = (thing.inside and "This is inside " .. thing.inside .. "." or back and "No other place is known for this." or "Nobody has recorded where this is.")
					.. (back and " The arrow leads to where you hand it in." or " The arrow leads to where you took the quest.")
			end
		end
		return
	end
	if thing.status == "ready" and Q.Choose(thing, quest) then return end
	thing.bring = E.Bring(quest)
	if thing.bring and thing.status == "item" and not E.Now.Lacks(quest) and not Q.Unchosen(quest) then
		local place, what = Q.Fetch(quest, thing.bring)
		if place then
			thing.bring, thing.status, thing.reason, thing.fetch, thing.verb = nil, "ready", nil, what, "Find"
			thing.points, thing.who, thing.several, thing.whoKind, thing.whoID = place.points, place.who, place.several, place.whoKind, place.whoID
			thing.whoKey = "fetch:" .. what.id
			return
		end
	end
	thing.verb = thing.verb or thing.bring and "Bring items to" or "Pick up from"
	local looted = (quest.qs or quest.qss) and (Q.OnlyItem(id, quest.qg, quest.qgs) or Q.OnlyItem(id, quest.cr, quest.crs))
	local carried, have
	if not looted and not thing.bring then carried, have = Q.Carries(quest) end
	if have then thing.bring, thing.verb = { { id = carried, need = 1 } }, "Bring items to"
	elseif carried then
		local npc, taker = Q.Giver(quest), {}
		if npc then UsePlace(taker, "n", npc) end
		local town = taker.points and E.MapName(taker.points[1][1])
		thing.taker = (taker.who or "the quest giver") .. (town and " in " .. town or "")
	end
	if not looted and (have or not carried) then
		local npc = Q.Giver(quest)
		if npc then thing.whoKey, thing.whoKind, thing.whoID, thing.who = "n" .. npc, "n", npc, E.NPCName(npc) end
		thing.points = CoordPoints(quest.coords)
		if thing.points and thing.whoKey then return end
		if thing.whoKey then UsePlace(thing, "n", thing.whoID) return end
		if UseProviders(thing, quest) then return end
	end
	-- started by an item: you have it, or go where it is
	if not carried and Q.Start(thing, quest) then return end
	for _, item in IDs(quest.qs, quest.qss) do
		thing.verb, thing.startItem = "Starts from an item:", item
		-- (ATT often keeps who drops it with the quest)
		if not thing.who and not looted and not carried then UseCreatures(thing, quest) end
		if thing.points and thing.who then return end
		for _, source in ipairs(ns.att.SearchForObject("itemID", item, "field", true) or {}) do
			-- (the quest itself is listed under its starting item too)
			if source.key ~= "questID" then
				thing.points = CoordPoints(source.coords)
				-- (also with a position: then only who has it)
				UseCreatures(thing, source)
				if not thing.who then UseProviders(thing, source) end
				local parent = source.parent
				local id = parent and (parent.key == "npcID" or parent.key == "objectID") and parent[parent.key]
				if not thing.who and type(id) == "number" and id > 0 then UsePlace(thing, parent.key == "npcID" and "n" or "o", id) end
				if not thing.points and parent and parent.key ~= "questID" and parent.key ~= "mapID" then
					thing.points = CoordPoints(parent.coords)
				end
				-- (some are for sale, and not to everyone)
				if source.cost then
					thing.itemSold = true
					local faction = ReputationNeeded(source)
					if faction and thing.status == "ready" then
						thing.status, thing.reason = "rep", "The item that starts it is for sale, but you need a better standing with " .. faction .. "."
					end
				end
				if thing.points and thing.who then return end
			end
		end
		if not thing.who then
			local kind, id, several = Q.Dropper(item)
			if kind then
				UsePlace(thing, kind, id)
				thing.several = several
			end
		end
		if thing.points then return end
	end
	-- (it has to be made or put together first)
	if carried and thing.status == "ready" then
		thing.verb, thing.startItem, thing.taker, thing.bring = "Bring items to", nil, nil, { { id = carried, need = 1 } }
		thing.status, thing.reason = "item", E.Now.Need(carried, 1, 0)
		thing.who, thing.points = nil, nil
		local npc = Q.Giver(quest)
		if npc then UsePlace(thing, "n", npc) end
	elseif thing.startItem then thing.reason = thing.reason or "Starts from an item you have to find first. Nobody has recorded who drops it." end
end

-- What a quest needs besides what ATT says, read from Questie: kept, because every quest of a zone is asked for it
do
	local rows, NOTHING = {}, {}
	local FIELDS = { spot = "triggerEnd", side = "requiredSourceItems", extra = "extraObjectives", skill = "requiredSkill", least = "requiredMinRep", most = "requiredMaxRep", during = "parentQuest" }
	function Q.Row(questID)
		if rows[questID] then return rows[questID] end
		local db = QuestieModule("QuestieDB")
		if not db then return NOTHING end
		local row = {}
		for name, field in pairs(FIELDS) do
			local ok, value = pcall(db.QueryQuestSingle, questID, field)
			row[name] = ok and value or nil
		end
		rows[questID] = row
		return row
	end
	-- How many of an item you have with you. From then on the steps follow when it comes or goes
	function Q.Held(item, need)
		local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(item) end)
		count = ok and ns.Num(count) or 0
		local known = E.Now.watched[item] or { needs = {} }
		E.Now.watched[item] = known
		known.have, known.needs[need or 1] = known.have or count, true
		return count
	end
	function Q.ItemName(item)
		local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(item))
		if not name then E.waiting = true end
		return name
	end
	local function List(value) return type(value) == "table" and value or {} end
	local function First(value) return type(value) == "table" and value[1] or value end

	-- Which of what a quest wants is done already: { ["n12"] = true, ["i34"] = true }. By ATT, which has the same order as
	-- the game, and by the names in the game's own list.
	function Q.DoneTargets(quest, finished, objectives)
		local done, words = {}, {}
		for _, child in ipairs(quest and quest.g or {}) do
			if child.key == "objectiveID" and finished[child.objectiveID] then
				for _, npc in IDs(child.cr, child.crs) do done["n" .. npc] = true end
				for _, list in ipairs({ child.providers or {}, List(child.cost) }) do
					for _, one in ipairs(list) do if type(one) == "table" and one[2] then done[tostring(one[1]) .. one[2]] = true end end
				end
			end
		end
		-- (needed for another part too: then it is not done)
		for _, child in ipairs(quest and quest.g or {}) do
			if child.key == "objectiveID" and not finished[child.objectiveID] then
				for _, npc in IDs(child.cr, child.crs) do done["n" .. npc] = nil end
				for _, list in ipairs({ child.providers or {}, List(child.cost) }) do
					for _, one in ipairs(list) do if type(one) == "table" and one[2] then done[tostring(one[1]) .. one[2]] = nil end end
				end
			end
		end
		for _, objective in ipairs(objectives or {}) do
			local text = objective.finished and ns.Text(objective.text)
			if text and text ~= "" then words[#words + 1] = text:lower() end
		end
		function done.Is(kind, id)
			if done[kind .. id] then return true end
			local name
			if #words > 0 then name = kind == "i" and Q.ItemName(id) or kind == "n" and ns.Text(E.NPCName(id)) or kind == "o" and ns.Text(E.ObjectName(id)) end
			for _, text in ipairs(name and name ~= "" and words or {}) do if text:find(name:lower(), 1, true) then return true end end
			return false
		end
		return done
	end

	-- Where it is, for quests neither ATT nor Questie has a place for. Looked up one by one: who or what is there, both know where
	-- that is. With words when you don't go there for them
	Q.AT = {
		[1789] = { "n", 6177 }, -- Narm Faulk, south of Helm's Bed Lake
		[1790] = { "n", 6172 }, -- Henze Faulk, at Heroes' Vigil
		[5526] = { "n", 11492 }, -- the Felvine, behind Alzzin the Wildshaper
		[92401] = { "n", 250657, "At the west side of the graveyard where Rath'mael is." },
		[92474] = { "n", 263113, "Jump from the top of this tower." },
		[94499] = { "n", 544, "Fill it in the water at Stonewatch Falls." }, -- Murloc Nightcrawler
		[94500] = { "n", 6738, "Fill it in the lake around Astranaar." }, -- the innkeeper there
		[97182] = { "n", 11878, item = 18775, after = { "n", 11489 } }, -- Nathanos Blightcaller has the feed, then Tendris Warpwood
	}
	function Q.LookedUp(thing, quest)
		local at = Q.AT[quest.questID]
		if not at then return end
		if at.item and Q.Held(at.item) > 0 then at = at.after end
		local place = {}
		if UsePlace(place, at[1], at[2]) then thing.points = place.points
		else Q.UseInside(thing, Q.Inside(at[1], at[2])) end
		if not thing.points then return end
		if at[3] then thing.note, thing.told = at[3], true
		else thing.who, thing.whoKind, thing.whoID = place.who or E.NPCName(at[2]), at[1], at[2] end
		thing.straight = true
	end

	-- Nothing to do on the way: bring it to somebody, or open what the quest is about. So that is where to go
	function Q.StraightOn(thing, quest)
		for _, child in ipairs(quest.g or {}) do if child.key == "objectiveID" then return end end
		if Q.HasObjective(quest.questID) or List(Q.Row(quest.questID).extra)[1] then return end
		local kind, target = Q.TurnIn(quest.questID)
		if not kind then return end
		local place = {}
		if not UsePlace(place, kind, target) then Q.UseInside(thing, Q.Inside(kind, target)) end
		thing.points, thing.who, thing.whoKind, thing.whoID, thing.straight = thing.points or place.points, place.who, place.whoKind, place.whoID, true
	end

	-- Everything a quest still wants, by Questie: { kind, id, item } each, item: who has it
	local SOURCES = { { "npcDrops", "n" }, { "objectDrops", "o" }, { "vendors", "n", true } }
	local function Sources(item)
		local db, list = QuestieModule("QuestieDB"), {}
		for _, source in ipairs(db and db.QueryItemSingle and SOURCES or {}) do
			local ok, ids = pcall(db.QueryItemSingle, item, source[1])
			for index, id in ipairs(ok and List(ids) or {}) do
				if index > (source[3] and 60 or 10) then break end
				if not (source[3] and OtherSide(id)) then list[#list + 1] = { source[2], id, sold = source[3] } end
			end
		end
		return list
	end
	-- Of all who have an item the one closest to where the quest is, never a vendor on the other side of the world. A vendor
	-- only when nobody else has it. Always the same one, so the step stays where it is
	local closest = {}
	local function Closest(item, quest)
		local key = item .. ":" .. quest.questID
		if closest[key] ~= nil then return closest[key] or nil end
		if not QuestieModule("QuestieDB") then return nil end
		local from = { points = CoordPoints(quest.coords) }
		local giver = Q.Giver(quest)
		if not from.points and giver then UsePlace(from, "n", giver) end
		if not from.points then UseProviders(from, quest) end
		if not from.points then
			local kind, target = Q.TurnIn(quest.questID)
			if kind then UsePlace(from, kind, target) end
		end
		local world, best, least = from.points and E.World(from.points[1]), nil, nil
		for _, source in ipairs(Sources(item)) do
			local place = { kind = source[1], id = source[2], sold = source.sold }
			local found = UsePlace(place, source[1], source[2])
			local _, distance = E.Nearest(found and place.points, world or nil)
			distance = (found and distance or found and 1e6 or 1e8) + (source.sold and best and not best.sold and best.points and 1e7 or 0)
			if not found then place.points = nil end
			if not best or distance < least then best, least = place, distance end
		end
		closest[key] = best or false
		return best
	end
	local function Targets(questID, done)
		local db, list = QuestieModule("QuestieDB"), {}
		if not db then return list end
		local ok, what = pcall(db.QueryQuestSingle, questID, "objectives")
		what = ok and List(what) or {}
		for index, kind in pairs({ "n", "o" }) do
			for _, target in pairs(List(what[index])) do
				local id = First(target)
				if type(id) == "number" and not done.Is(kind, id) then list[#list + 1] = { kind, id } end
			end
		end
		for _, target in pairs(List(what[3])) do
			local item = First(target)
			if type(item) == "number" and not done.Is("i", item) then
				for _, source in ipairs(Sources(item)) do list[#list + 1] = { source[1], source[2], item = item, sold = source.sold } end
			end
		end
		-- (any of these counts for it)
		for _, target in pairs(List(what[5])) do
			for _, id in pairs(List(First(target))) do if type(id) == "number" then list[#list + 1] = { "n", id } end end
		end
		return list
	end
	-- Spots as Questie writes them: { [area] = { { x, y }, ... } }
	local function Spots(areas)
		local zones, points = QuestieModule("ZoneDB"), nil
		for area, spots in pairs(zones and List(areas) or {}) do
			local ok, map = pcall(zones.GetUiMapIdByAreaId, zones, area)
			for _, spot in ipairs(ok and map and List(spots) or {}) do
				if type(spot) == "table" and spot[1] and spot[1] > 0 and spot[2] and spot[2] > 0 then
					points = points or {}
					points[#points + 1] = { map, spot[1], spot[2] }
				end
			end
		end
		return points
	end
	-- Places only Questie has: where to scout, what to use, who counts for it, who sells it
	function Q.OtherPlace(questID, done)
		local row = Q.Row(questID)
		local place = { points = Spots(List(row.spot)[2]) }
		if place.points then return place end
		for _, one in ipairs(List(row.extra)) do
			place.points = Spots(one[1])
			for _, target in ipairs(not place.points and List(one[5]) or {}) do
				local kind = target[1] == "object" and "o" or target[1] == "monster" and "n"
				if kind and type(target[2]) == "number" and UsePlace(place, kind, target[2]) then break end
			end
			if place.points then return place end
		end
		for _, target in ipairs(Targets(questID, done)) do
			local quest = target.item and FindQuest(questID)
			local one = quest and Closest(target.item, quest)
			if quest and one and one.points then
				if not (one.sold and Q.Held(target.item) > 0) then
					return { points = one.points, who = one.who, whoKind = one.whoKind, whoID = one.whoID, whoKey = one.whoKey, sold = one.sold }
				end
			elseif not target.item then
				one = {}
				if UsePlace(one, target[1], target[2]) then return one end
			end
		end
	end
	-- The dungeon somebody or something is in: its name, and its entrance when ATT has that
	local inside = {}
	-- ATT's number for a dungeon by Questie's: from who both of them know in there
	local numbers
	local function NumberOf(area)
		if not numbers then
			numbers = {}
			local db, zones = QuestieModule("QuestieDB"), QuestieModule("ZoneDB")
			local function Look(o, id, depth)
				for _, child in ipairs(o.g or {}) do
					local npc = child.key == "npcID" and child.npcID or child.cr or child.crs and child.crs[1]
					for at in pairs(npc and List(db.QueryNPCSingle(npc, "spawns")) or {}) do
						if not numbers[at] and zones:GetLocalizedDungeonName(at) then numbers[at] = id end
					end
					if depth < 4 then Look(child, id, depth + 1) end
				end
			end
			for id, list in pairs(ns.att.GetRawFieldContainer and ns.att.GetRawFieldContainer("instanceID") or {}) do
				for _, o in ipairs(list) do if o.key == "instanceID" then pcall(Look, o, id, 0) end end
			end
		end
		return numbers[area]
	end
	function Q.Inside(kind, id)
		local key = kind .. id
		if inside[key] ~= nil then return inside[key] or nil end
		local db, zones, found = QuestieModule("QuestieDB"), QuestieModule("ZoneDB"), nil
		if kind ~= "i" and db and zones then
			pcall(function()
				for area in pairs(List((kind == "n" and db.QueryNPCSingle or db.QueryObjectSingle)(id, "spawns"))) do
					-- (some are in there twice: then the one that is known by its number)
					local name = not (found and found.id) and ns.Text(zones:GetLocalizedDungeonName(area))
					if name and (not found or NumberOf(area)) then
						found = { name = name, id = NumberOf(area) }
						for _, spot in ipairs(List(zones:GetDungeonLocation(area))) do
							local map = zones:GetUiMapIdByAreaId(spot[1])
							if map and spot[2] and spot[2] > 0 then
								found.points = found.points or {}
								table.insert(found.points, { map, spot[2], spot[3] })
							end
						end
					end
				end
			end)
		end
		for _, source in ipairs(not (found and found.points and found.id) and ns.att.SearchForObject(kind == "n" and "npcID" or kind == "o" and "objectID" or "itemID", id, kind == "i" and "field" or "key", true) or {}) do
			local parent, depth = source, 0
			while parent and depth < 25 do
				if parent.key == "instanceID" then
					found = { id = parent.instanceID, name = found and found.name or (E.Name(parent)), points = found and found.points or CoordPoints(parent.coords) }
					break
				end
				parent, depth = parent.sourceParent or parent.parent, depth + 1
			end
			if found and found.points then break end
		end
		if db then inside[key] = found or false end
		return found
	end
	function Q.UseInside(thing, found)
		if not found then return false end
		thing.inside, thing.points, thing.dungeon = found.name, found.points, found
		thing.note = "This is inside " .. found.name .. "." .. (found.points and " The arrow leads to the entrance." or "")
		return found.points ~= nil
	end
	-- (and the name of who or what it is, when that is one)
	function Q.DungeonOf(quest, finished, done)
		local best, whose, several
		local function Try(kind, id, who)
			local found = Q.Inside(kind, id)
			if found and best and found.id and best.id and found.id ~= best.id then several = true end
			if best and best.points then return end
			if found and (found.points or not best) then best, whose = found, who end
		end
		for _, target in ipairs(Targets(quest.questID, done)) do if not target.sold then Try(target[1], target[2], target) end end
		for _, child in ipairs(quest.g or {}) do
			if child.key == "objectiveID" and not finished[child.objectiveID] then
				for _, npc in IDs(child.cr, child.crs) do Try("n", npc, { "n", npc }) end
				for _, list in ipairs({ child.providers or {}, List(child.cost) }) do
					for _, one in ipairs(list) do
						if type(one) == "table" and one[2] and (one[1] == "n" or one[1] == "o" or one[1] == "i") then Try(one[1], one[2], one[1] ~= "i" and { one[1], one[2] } or nil) end
					end
				end
			end
		end
		return best, whose, several
	end
	-- What to do for it, in Questie's words: "Place the NG-5 Explosives (Blue)". Not what the game's own list says already
	function Q.HowTo(questID, objectives)
		local texts, row = {}, Q.Row(questID)
		for _, one in ipairs(List(row.extra)) do
			local text, index = ns.Text(one[3]), ns.Num(one[4])
			local said = not text or text == "" or index and index > 0 and objectives and objectives[index] and objectives[index].finished
			for _, objective in ipairs(objectives or {}) do
				local words = ns.Text(objective.text)
				said = said or words and words:lower():find(text:lower(), 1, true) ~= nil
			end
			for _, before in ipairs(texts) do said = said or before == text end
			if not said and #texts < 4 then texts[#texts + 1] = text end
		end
		return texts
	end

	-- What you need on the way, and is nowhere in the objectives: a key, a charm, a part. { id, who, kind, whoID, sold } each,
	-- of what you don't have. Once you had it, it is used up and not asked for again.
	-- (these want any one of several things: named, but no step of their own)
	Q.EITHER = { [8867] = true, [8903] = true, [8904] = true }
	-- How many of it, by the quest's own words: "Collect 7 pieces of Living Rot". Not another thing with a longer name
	Q.NUMBERS = { two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9, ten = 10, twelve = 12, twenty = 20 }
	function Q.Many(questID, item)
		local text, name = ns.Text(Q.Task(questID)), Q.ItemName(item)
		if not text or not name then return 1 end
		local from, to = text:lower():find(name:lower(), 1, true)
		if not from or text:sub(to + 1):find("^ %u") then return 1 end
		local before = text:sub(1, from - 1)
		local many = tonumber(before:match("(%d+)[%l%s]*$"))
		if not many then many = Q.NUMBERS[(before:match("(%a+) $") or ""):lower()] end
		return many and many > 1 and many <= 50 and many or 1
	end
	-- What runs out while you carry it: the quest is against the clock then. Gone before its time: you used it. Otherwise it
	-- is needed again. Returns whether it runs out, and whether it was used
	local SOON = 7200 -- seconds: what stays longer is no hurry
	function Q.Rots(questID, item, count)
		ns.char.rots = ns.char.rots or {}
		E.Now.lasts[item] = nil
		local left = count > 0 and E.Now.Lasts(item)
		if left and left < SOON then
			ns.char.rots[item], E.Now.carried[questID] = time() + left, item
			return true, false
		end
		if E.Now.carried[questID] == item then E.Now.carried[questID] = nil end
		local gone = count == 0 and ns.char.rots[item]
		if count == 0 then ns.char.rots[item] = nil end
		return false, gone and time() < gone - 60 or false
	end
	-- How many of it are still to be used for a quest: what is made of them counts too
	local function StillNeeded(questID, many)
		if many == 1 then return 1 end
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, questID)
		for _, objective in ipairs(ok and type(objectives) == "table" and objectives or {}) do
			if ns.Num(objective.numRequired) == many then return many - (ns.Num(objective.numFulfilled) or 0) end
		end
		return many
	end
	function Q.Side(quest)
		local id, wants, asked = quest.questID, {}, {}
		ns.char.had = ns.char.had or {}
		local had = ns.char.had[id] or {}
		for _, child in ipairs(quest.g or {}) do
			for _, one in ipairs(child.key == "objectiveID" and List(child.cost) or {}) do if type(one) == "table" and one[1] == "i" then asked[one[2]] = true end end
		end
		for _, item in pairs(List(Q.Row(id).side)) do
			if type(item) == "number" and not asked[item] then
				local many = Q.Many(id, item)
				local need = StillNeeded(id, many)
				local count = Q.Held(item)
				Q.Held(item, need)
				local rots, used = Q.Rots(id, item, count)
				if count >= need and not rots or used then
					had[item] = many
					ns.char.had[id] = had
				end
				-- (true: from before it was counted)
				if count < need and (had[item] == true and 1 or had[item] or 0) < many then
					local from = Closest(item, quest)
					local want = from and { id = item, need = need, kind = from.kind, whoID = from.id, who = from.who, points = from.points, sold = from.sold }
					if want and not want.points then want.inside = Q.Inside(from.kind, from.id) end
					-- (from nobody: the quest gives it, or you make it on the way)
					if want then wants[#wants + 1] = want end
				end
			end
		end
		return #wants > 0 and wants or nil
	end
	function Q.SideText(want)
		local from = want.who and (((want.sold or want.kind == "o") and "from " or "dropped by ") .. want.who) or nil
		if want.inside then from = (from and from .. ", " or "") .. "inside " .. want.inside.name end
		return ((want.need or 1) > 1 and want.need .. "x " or "") .. (Q.ItemName(want.id) or "an item") .. (from and ", " .. from or "")
	end

	-- Some NPCs only deal with you when you look like one of them, or can see them at all. Nobody has this as data: each was
	-- looked up. item: what it takes. from: who changes you, and for how long that is counted on when the game doesn't say
	Q.NEEDS = {
		[1842] = { from = 11872, name = "Myranda the Hag", at = { 1422, 50.8, 77.8 }, spell = "Scarlet Illusion", say = "Ask for the Scarlet Illusion. Without that disguise Highlord Taelan Fordring attacks you." },
		[11898] = { item = 15875, say = "Use the Rotten Apple when you are close. Without that disguise Crusader Lord Valdelmar attacks you." },
		[3897] = { item = 5462, say = "Use Dartol's Rod of Transformation. Krolg only talks to you when you look like a furbolg." },
		[7233] = { item = 8051, quests = { [2458] = true }, say = "When you see the tower, fire two flares with the Flare Gun, go to Taskmaster Fizzule and type /salute. In that order, or you are attacked." },
		[11286] = { item = 13544, say = "Wear the Spectral Essence. Without it you can't see or talk to the ghosts of Caer Darrow." },
		[16033] = { item = 22115, say = "You need the Extra-Dimensional Ghost Revealer to see this ghost." },
		[16016] = { item = 22115, say = "You need the Extra-Dimensional Ghost Revealer to see this ghost." },
		[9299] = { item = 11243, quests = { [3912] = true }, say = "You have to be a ghost for this. Use the Videre Elixir at the graveyard outside Gadgetzan." },
		[10321] = { item = 16787, say = "Wear the Amulet of Draconic Subversion inside the den. Without it Emberstrife attacks you." },
		[9516] = { item = 18802, quests = { [7623] = true }, say = "Use a Shadowy Potion to get through Jaedenar. Gorzeeki Wildeyes in the Burning Steppes sells them." },
		[266847] = { quests = { [96784] = true }, say = "Be disguised as a member of the Syndicate." },
		[255191] = { item = 274795, say = "Use the Embroidered Scabbard to meet the Veteran of the Third War." },
	}
	local HELPED = 1800 -- seconds
	local function Changed(need)
		if not need.spell then return true end
		local found = false
		for index = 1, 40 do
			local ok, aura = pcall(function() return C_UnitAuras.GetBuffDataByIndex("player", index) end)
			if not ok or not aura then break end
			if ns.Text(aura.name) == need.spell then found = true break end
		end
		local when = ns.session.helped and ns.session.helped[need.from]
		return found or when and GetTime() - when < HELPED or false
	end
	Q.hostile = {} -- { [npc] = true }: the one a step leads to turned out to be an enemy
	local function After(thing, quest)
		local npc = thing.whoKind == "n" and thing.whoID
		if not npc or thing.status ~= "ready" and thing.status ~= "turnin" or thing.use or thing.startItem or thing.fetch or thing.helps then return end
		local need = Q.NEEDS[npc]
		if need and need.quests and not need.quests[quest.questID] then need = nil end
		if need then
			thing.need = need.say
			if need.item then thing.needItem = Q.Held(need.item) == 0 and need.item or nil end
			if need.from and Changed(need) then thing.need = nil
			elseif need.from then
				-- first to who changes you
				thing.visit, thing.goal = need.from, thing.who
				thing.whoKind, thing.whoID, thing.whoKey, thing.who, thing.points = "n", need.from, "visit:" .. need.from, nil, nil
				local place = {}
				UsePlace(place, "n", need.from)
				thing.who, thing.points = place.who or need.name, place.points or { need.at }
			end
		elseif Q.hostile[npc] then
			thing.need = "This NPC is hostile to you now, so something has to be done or worn first. Compass doesn't know what."
			local before = E.Now.Before(quest)
			local words = before and ns.Text(Q.Task(before))
			if words and words ~= "" then thing.need = thing.need .. " The quest before it said: " .. words end
		end
	end
	-- the quest that came right before one, when there is one
	function E.Now.Before(quest)
		local one, many = quest.sourceQuest, quest.sourceQuests
		if not one and not many then many = Q.Before(quest.questID) end
		for _, id in IDs(one, many) do if Done(id) then return id end end
	end

	-- You have all it takes to make what the quest wants: then use the tool for it, wherever you are
	function Q.Make(thing, quest)
		local parts, wanted, full = {}, {}, nil
		for _, item in pairs(List(Q.Row(quest.questID).side)) do
			if type(item) == "number" then
				parts[item] = true
				local many = Q.Many(quest.questID, item)
				if many > 1 and Q.Held(item, many) >= many then full = { id = item, need = many } end
			end
		end
		if not full then return end
		for _, child in ipairs(quest.g or {}) do
			for _, one in ipairs(child.key == "objectiveID" and List(child.cost) or {}) do if type(one) == "table" and one[1] == "i" then wanted[one[2]] = true end end
			for _, one in ipairs(child.key == "objectiveID" and List(child.providers) or {}) do if type(one) == "table" and one[1] == "i" then wanted[one[2]] = true end end
		end
		for _, child in ipairs(quest.g or {}) do
			local item = child.key == "itemID" and math.floor(child.itemID)
			if item and not parts[item] and not wanted[item] and Q.Held(item) > 0 then
				local points = E.Now.RightHere()
				if not points then return end
				thing.use, thing.make, thing.verb, thing.whoKey, thing.points = item, full, "Use", "use:" .. item, points
				thing.who, thing.whoKind, thing.whoID, thing.several, thing.note, thing.around, thing.wants, thing.parts, thing.inside, thing.dungeon = nil
				return
			end
		end
	end
	function E.Now.RightHere()
		local map = ns.Num(C_Map.GetBestMapForUnit("player"))
		local spot = map and C_Map.GetPlayerMapPosition(map, "player")
		local x, y
		if spot then x, y = spot:GetXY() end
		x, y = ns.Num(x), ns.Num(y)
		return x and y and { { map, x * 100, y * 100 } } or nil
	end
	-- What you need for it is in your bags: then not to whoever has more of it, but to what you need it for. ATT keeps both
	-- under the same objective. (nothing else to go to: you make something of it, and may need more)
	local function Onward(thing, quest)
		if not thing.whoID or thing.whoKind ~= "n" and thing.whoKind ~= "o" then return end
		local carried, from = {}, {}
		for _, item in pairs(List(Q.Row(quest.questID).side)) do
			if type(item) == "number" and Q.Held(item) > 0 then
				carried[item] = true
				for _, source in ipairs(Sources(item)) do from[source[1] .. source[2]] = true end
			end
		end
		if not next(carried) then return end
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, quest.questID)
		local goals = {}
		for _, child in ipairs(quest.g or {}) do
			local objective = child.key == "objectiveID" and ok and type(objectives) == "table" and objectives[child.objectiveID]
			if child.key == "objectiveID" and not (objective and objective.finished) then
				local uses = false
				for _, one in ipairs(child.providers or {}) do uses = uses or one[1] == "i" and carried[one[2]] end
				if uses then for _, npc in IDs(child.cr, child.crs) do from["n" .. npc] = true end end
				for _, one in ipairs(child.providers or {}) do
					if (one[1] == "n" or one[1] == "o") and one[2] > 0 then goals[#goals + 1] = { one[1], one[2], child.coords } end
				end
			end
		end
		if not from[thing.whoKind .. thing.whoID] then return end
		for _, target in ipairs(Targets(quest.questID, { Is = function() return false end })) do
			if not target.item then goals[#goals + 1] = target end
		end
		for _, goal in ipairs(goals) do
			local place = {}
			if not from[goal[1] .. goal[2]] then
				UsePlace(place, goal[1], goal[2])
				-- (there are forges all over the world: the spot ATT has for this quest says which one is meant)
				local own, near = CoordPoints(goal[3]), false
				for _, point in ipairs(own and place.points or {}) do
					for _, spot in ipairs(own) do near = near or spot[1] == point[1] end
				end
				if own and not near then place.points = own end
			end
			if place.points then
				thing.points, thing.who, thing.whoKind, thing.whoID, thing.several = place.points, place.who, goal[1], goal[2], nil
				thing.around, thing.onward = nil, true
				return
			end
		end
	end
	-- A quest from your log: what you need on the way comes first
	local function OnTheWay(thing, quest)
		if thing.status ~= "active" or thing.helps or thing.failed then return end
		local side = Q.Side(quest)
		if not side then
			Onward(thing, quest)
			return Q.Make(thing, quest)
		end
		thing.side = side
		if Q.EITHER[quest.questID] then return end
		for _, want in ipairs(side) do
			if want.points then
				thing.fetch, thing.verb, thing.status = { id = want.id, need = want.need or 1, sold = want.sold, way = true }, "Find", "ready"
				thing.points, thing.who, thing.several, thing.whoKind, thing.whoID, thing.whoKey = want.points, want.who, nil, want.kind, want.whoID, "fetch:" .. want.id
				thing.note, thing.around, thing.wants, thing.parts, thing.inside, thing.dungeon = nil, nil, nil, nil, nil, nil
				return
			end
		end
	end
	local place = PlaceQuest
	PlaceQuest = function(thing, quest, depth, open)
		place(thing, quest, depth, open)
		OnTheWay(thing, quest)
		After(thing, quest)
	end

	-- The item that starts a quest is in your bags: use it. The arrow leads to where that quest goes on
	function Q.Start(thing, quest)
		for _, item in IDs(quest.qs, quest.qss) do
			if Q.Held(item) > 0 then
				local on = ObjectivePlace(quest, {})
				if not on then
					local points, kind, target = Q.Objective(quest.questID)
					on = points and { points = points } or nil
				end
				if not on then
					local kind, target = Q.TurnIn(quest.questID)
					on = {}
					if not kind then kind, target = "n", (Q.Giver(quest)) end
					if target and UsePlace(on, kind, target) then
						local town = E.MapName(on.points[1][1])
						thing.taker = (on.who or "the quest giver") .. (town and " in " .. town or "")
					end
				end
				thing.points = on.points
				if not thing.points then
					-- (nobody knows how it goes on: it can be used right here)
					thing.points = E.Now.RightHere()
				end
				thing.use, thing.verb, thing.whoKey = item, "Use", "use:" .. item
				thing.who, thing.whoKind, thing.whoID = nil, nil, nil
				return true
			end
		end
		return false
	end
	function Q.UseItem(item)
		local ok, icon = pcall(function() return (C_Item and C_Item.GetItemIconByID or GetItemIcon)(item) end)
		return { id = item, icon = ok and icon or nil, name = Q.ItemName(item) or "the item" }
	end
	-- "150 gold", when the text of a quest names a price. In copper too
	function Q.Fee(questID)
		local text = ns.Text(Q.Task(questID))
		local gold, silver = text and tonumber(text:match("(%d+) gold")), text and tonumber(text:match("(%d+) silver coin"))
		if not gold and not silver then return nil end
		return (gold and gold .. " gold" or "") .. (gold and silver and " " or "") .. (silver and silver .. " silver" or ""), (gold or 0) * 10000 + (silver or 0) * 100
	end

	-- Only offered while you are on another one, by ATT's notes or looked up: { quest = { any of these } }
	Q.DURING = {
		[619] = { 618 }, [779] = { 793, 717 }, [795] = { 793, 717 }, [1191] = { 1190 }, [5421] = { 5386 },
		[339] = { 338 }, [340] = { 338 }, [341] = { 338 }, [342] = { 338 }, -- the chapters of The Green Hills of Stranglethorn
		[2842] = { 2841 }, -- Chief Engineer Scooty: taken first, it costs you Rig Wars
		[1462] = { 1520 }, [1463] = { 1517 }, -- another Earth Sapta, for when you lost it
	}
	-- Only on some days: { from month, day, to month, day }
	Q.DAYS = { [8860] = { 1231, 1231, "on 31 December" }, [8861] = { 1231, 1231, "on 31 December" }, [8827] = { 1225, 1299, "from 25 December" }, [8828] = { 1225, 1299, "from 25 December" } }
	-- Skills only ATT's notes have: { skill, level }
	Q.SKILLS = { [8799] = { 185, 300 }, [8763] = { 185, 300 }, [1579] = { 356, 30 } }
	-- Why a quest is not offered now, for what ATT only writes down in words or doesn't know: status, reason
	function Q.NotNow(quest)
		local id = quest.questID
		local row, with = Q.Row(id), Q.DURING[id]
		if not with and type(row.during) == "number" and row.during > 0 then with = { row.during } end
		if with and #with > 0 then
			local on = false
			for _, other in ipairs(with) do on = on or OnQuest(other) end
			local first = FindQuest(with[1])
			if not on then return "closed", "Only while you are on \"" .. (first and E.Name(first) or "another quest") .. "\"." end
		else
			local whole = E.Now.PartOf(quest)
			if whole and not OnQuest(whole.questID) then return "closed", "It is part of \"" .. E.Name(whole) .. "\". Take that one first." end
		end
		local days = Q.DAYS[id]
		if days then
			local ok, today = pcall(function() return C_DateAndTime.GetCurrentCalendarTime() end)
			local at = ok and today and (ns.Num(today.month) or 0) * 100 + (ns.Num(today.monthDay) or 0)
			if at and (at < days[1] or at > days[2]) then return "season", "Only " .. days[3] .. "." end
		end
		local skill = Q.SKILLS[id] or not quest.requireSkill and List(row.skill)[1] and row.skill
		if skill and (ns.Num(skill[2]) or 0) > 0 then
			local short = E.Now.Skill({ requireSkill = skill[1], learnedAt = skill[2] })
			if short then return "skill", short end
		end
		local least, most = not quest.minReputation and List(row.least), not quest.maxReputation and List(row.most)
		if least and least[1] and ns.Num(least[2]) then
			local have = Q.Standing(least[1])
			if have and have < least[2] then return "rep", "You need a better standing with " .. Q.FactionName(least[1]) .. "." end
		end
		if most and most[1] and ns.Num(most[2]) then
			local have = Q.Standing(most[1])
			if have and have >= most[2] then return "rep", "Your standing with " .. Q.FactionName(most[1]) .. " is too good for this." end
		end
	end
	-- What you hand over on the spot can cost money too
	function Q.CantPay(quest)
		local words, copper = Q.Fee(quest.questID)
		if words and E.Bring(quest) then
			local ok, money = pcall(function() return ns.Num(GetMoney()) end)
			E.Now.fees[copper] = true
			if ok and money and money < copper then return "This costs " .. words .. ", which you don't have yet." end
		end
	end

	ns.On("READY", function()
		local eyes = CreateFrame("Frame")
		for _, event in ipairs({ "PLAYER_TARGET_CHANGED", "GOSSIP_SHOW", "GOSSIP_CLOSED" }) do pcall(eyes.RegisterEvent, eyes, event) end
		pcall(function() eyes:RegisterUnitEvent("UNIT_AURA", "player") end)
		local talking
		local function Npc(unit)
			local guid = ns.Text(UnitGUID(unit))
			return guid and guid:sub(1, 8) == "Creature" and tonumber((select(6, strsplit("-", guid)))) or nil
		end
		local function Again()
			E.Forget()
			ns.Changed(0.3)
		end
		local function Look(event)
			local lead = E.target and E.target.lead
			if event == "GOSSIP_SHOW" then talking = Npc("npc")
			elseif event == "GOSSIP_CLOSED" then talking = nil
			elseif event == "UNIT_AURA" then
				for _, need in pairs(Q.NEEDS) do
					if need.spell then
						local now = Changed(need)
						if need.was ~= nil and need.was ~= now then Again() end
						need.was = now
					end
				end
			elseif lead and lead.whoKind == "n" and (lead.status == "ready" or lead.status == "turnin") and (lead.kind == "quest" or lead.viaQuest) and not lead.fetch then
				local npc = Npc("target")
				if npc ~= lead.whoID then return end
				local ok, enemy = pcall(function() return UnitCanAttack("player", "target") end)
				enemy = ok and enemy == true or false
				if enemy and ns.session.helped then
					local need = Q.NEEDS[npc]
					if need and need.from and ns.session.helped[need.from] then
						-- (the disguise ran out)
						ns.session.helped[need.from] = nil
						Again()
					end
				end
				if (Q.hostile[npc] or false) ~= enemy then
					Q.hostile[npc] = enemy or nil
					Again()
				end
			end
		end
		eyes:SetScript("OnEvent", function(_, event) pcall(Look, event) end)
		if C_GossipInfo and C_GossipInfo.SelectOption then
			hooksecurefunc(C_GossipInfo, "SelectOption", function()
				for _, need in pairs(Q.NEEDS) do
					if need.from and need.from == talking then
						ns.session.helped = ns.session.helped or {}
						ns.session.helped[talking] = GetTime()
						Again()
					end
				end
			end)
		end
	end)
end

-- Ordinary goods: ATT keeps those in one list for the whole game, without who sells them. Questie knows that, and what
-- a vendor really has is remembered when you open its window.
local stock -- { who = { [item] = { vendor, ... } }, goods = { [item] = { o, ... } }, places = { [place id] = { [vendor] = { o, ... } } }, chosen = {} }
local function SellerPoints(npc)
	return SpawnPoints("n", npc) or ns.db.soldAt[npc] and { ns.db.soldAt[npc] } or nil
end
-- (takes its time, so never from inside a pcall)
local function Stock()
	local db = QuestieModule("QuestieDB")
	if stock and (stock.questie or not db) then return stock end
	local new = { questie = db and true or false, who = {}, goods = {}, places = {}, chosen = {} }
	local function Collect(o)
		ns.Breathe()
		local item = o.collectible and o.itemID and math.floor(o.itemID)
		if item then
			new.goods[item] = new.goods[item] or {}
			table.insert(new.goods[item], o)
		end
		for _, child in ipairs(o.g or {}) do Collect(child) end
	end
	local header = (ns.att.HeaderConstants or {}).COMMON_VENDOR_ITEMS
	for _, group in ipairs(header and ns.att.SearchForField("headerID", header) or {}) do Collect(group) end
	local placeOf, at = {}, {}
	for item, goods in pairs(new.goods) do
		ns.Breathe()
		local who, seen = {}, {}
		local function Add(npc)
			if type(npc) == "number" and not seen[npc] and not (ns.db.sold[npc] and ns.db.sold[npc][item] == false) then
				seen[npc] = true
				who[#who + 1] = npc
			end
		end
		local ok, ids = false, nil
		if db and db.QueryItemSingle then ok, ids = pcall(db.QueryItemSingle, item, "vendors") end
		for _, npc in ipairs(ok and type(ids) == "table" and ids or {}) do Add(npc) end
		for npc, items in pairs(ns.db.sold) do if items[item] then Add(npc) end end
		new.who[item] = who
		for _, npc in ipairs(who) do
			if not at[npc] then
				ns.Breathe()
				at[npc] = {}
				for _, point in ipairs(SellerPoints(npc) or {}) do
					if placeOf[point[1]] == nil then
						local place = E.PlaceForMap(point[1])
						placeOf[point[1]] = place and place.id or false
					end
					if placeOf[point[1]] then at[npc][placeOf[point[1]]] = true end
				end
			end
			for id in pairs(at[npc]) do
				local sellers = new.places[id] or {}
				new.places[id] = sellers
				sellers[npc] = sellers[npc] or {}
				for _, o in ipairs(goods) do table.insert(sellers[npc], o) end
			end
		end
	end
	stock = new
	return new
end
-- What is still missing of that in one place, each with who to buy it from: as few vendors as possible. This stays as
-- it is while you buy, or a vendor could lose its step to another one halfway.
local function ForSale(place)
	local all = Stock()
	if all.chosen[place.id] then return all.chosen[place.id] end
	local left, chosen = {}, {}
	for npc, goods in pairs(all.places[place.id] or {}) do
		ns.Breathe()
		if not OtherSide(npc) then
			local missing = {}
			for _, o in ipairs(goods) do if not E.Collected(o) and ns.att.RecursiveGroupRequirementsFilter(o) then missing[#missing + 1] = o end end
			if #missing > 0 then left[npc] = missing end
		end
	end
	local taken = {}
	while true do
		local best, most
		for npc, goods in pairs(left) do
			local count = 0
			for _, o in ipairs(goods) do if not taken[o] then count = count + 1 end end
			if count == 0 then left[npc] = nil
			elseif not best or count > most or count == most and npc < best then best, most = npc, count end
		end
		if not best then break end
		for _, o in ipairs(left[best]) do
			if not taken[o] then
				taken[o] = true
				chosen[#chosen + 1] = { o = o, npc = best }
			end
		end
		left[best] = nil
	end
	all.chosen[place.id] = chosen
	return chosen
end
function E.ForgetChosen() if stock then stock.chosen = {} end end
-- Someone who sells it, when no place was asked for (only from what is known by now)
local function AnySeller(o)
	for _, npc in ipairs(stock and o.itemID and stock.who[math.floor(o.itemID)] or {}) do
		if not OtherSide(npc) and SellerPoints(npc) then return npc end
	end
end
-- Reads what a vendor has when you open its window. What Questie has wrong would be a step nobody can finish.
local function ReadVendor()
	local guid = ns.Text(UnitGUID("npc"))
	local npc = guid and guid:sub(1, 8) == "Creature" and tonumber((select(6, strsplit("-", guid))))
	local count = GetMerchantNumItems and ns.Num(GetMerchantNumItems())
	if not npc or not count or count == 0 or not GetMerchantItemID then return end
	-- (the game can leave out what isn't for your class)
	local refused = false
	ns.char.refused = ns.char.refused or {}
	local has, whole = {}, GetMerchantFilter and ns.Num(GetMerchantFilter()) == (LE_LOOT_FILTER_ALL or 1)
	for slot = 1, count do
		local item = ns.Num(GetMerchantItemID(slot))
		if item then has[item] = true else whole = false end
		local ok, price = pcall(function()
			if C_MerchantFrame and C_MerchantFrame.GetItemInfo then return C_MerchantFrame.GetItemInfo(slot).price end
			return (select(3, GetMerchantItemInfo(slot)))
		end)
		price = ok and ns.Num(price)
		if item and price and price > 0 then E.Now.prices[item] = price end
		local known, can = pcall(function()
			if C_MerchantFrame and C_MerchantFrame.GetItemInfo then return C_MerchantFrame.GetItemInfo(slot).isPurchasable end
			return (select(6, GetMerchantItemInfo(slot)))
		end)
		if item and known and type(can) == "boolean" then
			local no = not can and E.Now.Today() or nil
			if ns.char.refused[item] ~= no then ns.char.refused[item], refused = no, true end
		end
	end
	local map = ns.Num(C_Map.GetBestMapForUnit("player"))
	local spot = map and C_Map.GetPlayerMapPosition(map, "player")
	local x, y = nil, nil
	if spot then x, y = spot:GetXY() end
	x, y = ns.Num(x), ns.Num(y)
	ns.Job("vendor", function()
		local all, changed = Stock(), false
		for item in pairs(all.goods) do
			local listed = Has(all.who[item], npc)
			if has[item] and not listed or listed and whole and not has[item] then
				ns.db.sold[npc] = ns.db.sold[npc] or {}
				ns.db.sold[npc][item] = has[item] or false
				changed = true
			end
		end
		if refused and not changed then
			E.Forget()
			ns.Changed(0)
		end
		if changed then
			if not SellerPoints(npc) and map and x and y and (x > 0 or y > 0) then ns.db.soldAt[npc] = { map, x * 100, y * 100 } end
			stock = nil
			E.Forget()
			ns.Changed(0)
		end
	end)
end
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "MERCHANT_SHOW", "MERCHANT_UPDATE" }) do pcall(eyes.RegisterEvent, eyes, event) end
	-- (a moment later: the game asks the server for the list)
	eyes:SetScript("OnEvent", function() ns.Debounce("vendor", 0.3, function() pcall(ReadVendor) end) end)
end)

-- Everything there is to know about one uncollected Thing. Of ordinary goods also who to buy it from.
function E.Describe(o, seller)
	local thing = { key = E.Key(o), o = o, kind = Kind(o) }
	if o.key == "questID" then
		PlaceQuest(thing, o)
		-- no position of its own: the dungeon it is listed under has an entrance
		local parent = not thing.points and thing.status ~= "active" and o.parent
		while parent do
			if parent.key == "instanceID" then
				thing.points = CoordPoints(parent.coords)
				thing.note = "This one is inside " .. (E.Name(parent)) .. ". The position is its entrance."
				thing.dungeon = { id = parent.instanceID, name = (E.Name(parent)), points = thing.points }
				break
			end
			parent = parent.parent
		end
	elseif EARNED[thing.kind] then
		DescribeEarned(thing, o)
	else
		thing.points = CoordPoints(o.coords)
		if thing.kind == "explore" then
			thing.verb, thing.who = "Walk into", nil
		elseif thing.kind == "flight" then
			thing.verb = "Learn the flight path from"
			if UseCreatures(thing, o) == nil and not thing.points then PlaceFromParents(thing, o) end
		else
			local dropped = UseCreatures(thing, o)
			UseProviders(thing, o)
			PlaceFromParents(thing, o)
			if not seller and not thing.points and not thing.whoKey and not thing.status then seller = AnySeller(o) end
			if seller then
				thing.verb = "Buy from"
				if not UsePlace(thing, "n", seller) then thing.points = SellerPoints(seller) end
			end
			if not thing.verb then
				if o.cost then thing.verb = "Buy from"
				elseif thing.whoKind == "o" then thing.verb = "Open"
				elseif thing.kind == "recipe" and dropped == nil then thing.verb = "Learn from"
				else thing.verb = "Defeat" end
			end
		end
		if o.locked and not thing.status then thing.status, thing.reason = "locked", "This is closed off for your character." end
		if not thing.status then
			local level = LevelNeeded(o)
			local faction = ReputationNeeded(o)
			if not faction and thing.verb == "Buy from" then faction = E.Now.AsksStanding(o) or thing.kind == "special" and E.Now.KinStanding(o) end
			if (thing.verb == "Buy from" or thing.verb == "Learn from") and faction then
				thing.status, thing.reason = "rep", "You need a better standing with " .. faction .. "."
			elseif thing.verb == "Buy from" and E.Now.Refused(o) then
				thing.status, thing.reason = "rep", "The vendor doesn't sell you this yet. It needs a better standing, or something else first."
			elseif thing.kind ~= "look" and level > (ns.Num(UnitLevel("player")) or 1) then
				thing.status, thing.reason = "level", "Come back at level " .. level .. "."
			elseif (thing.verb == "Learn from" or thing.verb == "Buy from" and thing.kind == "recipe") and E.Now.Skill(o) then
				thing.status, thing.reason = "skill", E.Now.Skill(o)
			elseif thing.roam and not thing.points then
				thing.status, thing.reason = "roam", "Can drop from many enemies here. Not worth hunting on its own."
			else
				thing.status = "ready"
			end
		end
	end
	-- (quests and items have a position of their own, copied from who has them)
	if thing.whoKind == "n" and thing.points and not (thing.around or thing.instance or thing.note) then thing.points = Q.Spot(thing.whoID, thing.points) end
	-- something for another character? (not what is already in this one's quest log)
	if thing.status ~= "active" and thing.status ~= "turnin" and not thing.helps and (thing.status ~= "locked" or AccountMode()) then
		local lacks = Lacking(o)
		if not lacks and thing.status == "locked" and AccountMode() then lacks = { missed = true } end
		if lacks then
			local quest = thing.viaQuest or o.key == "questID" and o or nil
			thing.status, thing.reason = "other", OtherReason(lacks, quest and quest.questID)
			-- (nothing but a profession this character could still learn)
			local skill = lacks.skill
			lacks.skill = nil
			thing.craft = skill and next(lacks) == nil and skill or nil
			return thing
		end
	end
	-- what is only there during a festival
	if thing.status ~= "active" and thing.status ~= "turnin" and thing.status ~= "locked" and thing.status ~= "season" then
		local season = E.Now.Season(o)
		if season then thing.status, thing.reason = "season", season end
	end
	if E.STATUS[thing.status].doable and not thing.points then
		if thing.status == "ready" then
			thing.status = "unknown"
			thing.reason = thing.reason or "ATT lists this here, but nobody has recorded where."
		end
	end
	return thing
end

---------------------------------------------------------------------------
-- Places: an outdoor zone ("m1420") or a dungeon ("i230")
---------------------------------------------------------------------------
local function Contains(list, value)
	for _, entry in ipairs(list or {}) do if entry == value then return true end end
end
function E.PlaceForMap(map)
	if not map or map == 0 then return nil end
	local zone, instance
	for _, o in ipairs(ns.att.SearchForField("mapID", map)) do
		if o.key == "instanceID" then instance = instance or o
		elseif o.key == "mapID" and (o.mapID == map or Contains(o.maps, map)) then zone = zone or o end
	end
	if instance and not zone then return E.InstancePlace(instance) end
	-- a starting area or cave belongs to the zone around it
	while zone and zone.parent and zone.parent.key == "mapID" and not zone.parent.isContinent do zone = zone.parent end
	local id = zone and zone.mapID or map
	return { id = "m" .. id, map = id, root = zone, name = E.MapName(id) }
end
function E.InstancePlace(o)
	return { id = "i" .. o.instanceID, root = o, instance = true, name = (E.Name(o)) }
end
function E.AllPlaces()
	local places, seen = {}, {}
	local any = ns.att.SearchForObject("mapID", 1420, "key") or ns.att.SearchForObject("mapID", 1429, "key")
	while any and any.key == "mapID" do any = any.parent end
	local function AddZone(o)
		if o.key ~= "mapID" or seen[o.mapID] then return end
		seen[o.mapID] = true
		places[#places + 1] = { id = "m" .. o.mapID, map = o.mapID, root = o, name = E.MapName(o.mapID) }
	end
	for _, o in ipairs(any and any.g or {}) do
		if o.key == "mapID" then
			if o.isContinent then
				for _, zone in ipairs(o.g or {}) do AddZone(zone) end
			else
				AddZone(o)
			end
		end
	end
	for id, list in pairs(ns.att.GetRawFieldContainer and ns.att.GetRawFieldContainer("instanceID") or {}) do
		for _, o in ipairs(list) do
			if o.key == "instanceID" and o.g then
				places[#places + 1] = E.InstancePlace(o)
				break
			end
		end
	end
	return places
end

-- Calls visit(o) for every collectible Thing of the place which passes the player's ATT filters
local function Walk(o, visit)
	ns.Breathe()
	if not ns.att.GroupFilter(o) then return end
	if o.collectible then visit(o) end
	local children = o.g
	if children then
		for i = 1, #children do Walk(children[i], visit) end
	end
end
function E.Visit(place, visit)
	local filter = ns.att.RecursiveGroupRequirementsFilter
	if place.instance then
		if filter(place.root) then Walk(place.root, visit) end
		return
	end
	if place.everything then
		for _, group in ipairs(place.root.g or {}) do
			-- (ATT's shortcuts and automatic sections only repeat what is listed elsewhere)
			if not (group.sourceIgnored or group._nosearch or group.__type == "DynamicCategory") then Walk(group, visit) end
		end
		return
	end
	local maps, walked = { place.map }, {}
	for _, map in ipairs(place.root and place.root.maps or {}) do maps[#maps + 1] = map end
	for _, map in ipairs(maps) do
		local results = ns.att.SearchForField("mapID", map)
		for i = 1, #results do
			local o = results[i]
			if not walked[o] and not o.isContinent then
				walked[o] = true
				-- (the header above all zones carries the world map's ID)
				if not (o.key == "headerID" and o.headerID == (ns.att.HeaderConstants or {}).OUTDOOR_ZONES) and filter(o) then Walk(o, visit) end
			end
		end
	end
end

---------------------------------------------------------------------------
-- Reports
---------------------------------------------------------------------------
local BETTER = E.STATUS
-- Whether this can no longer be had by this character: it was a reward of a finished quest, or a choice closed it off.
-- The same answer as E.Describe gives with "locked", but cheap enough to ask for every Thing there is.
local function Missed(o)
	if o.key == "questID" then return not OnQuest(o.questID) and (o.locked or E.Now.Past(o)) and true or false end
	if o.key ~= "explorationID" and o.key ~= "flightpathID" and not EARNED[Kind(o)] then
		local parent, depth = o.sourceParent or o.parent, 0
		while parent and depth < 25 do
			depth = depth + 1
			if parent.key == "questID" then
				if Done(parent.questID) then return true end
				return E.QuestStatus(parent) == "locked"
			end
			if parent.key == "instanceID" or parent.key == "mapID" then break end
			parent = parent.sourceParent or parent.parent
		end
		if parent and parent.key == "instanceID" then return false end
	end
	return o.locked and true or false
end
-- (in Account Mode another character can still get it, so nothing is gone)
local function Gone(o) return not AccountMode() and Missed(o) end
-- Only another character can get it: the same answer as "other" from E.Describe
local function ForOther(o)
	-- what is in this one's quest log can be done here
	local parent, depth = o, 0
	while parent and depth < 25 do
		depth = depth + 1
		if parent.key == "questID" then
			if OnQuest(parent.questID) then return false end
			break
		end
		if o.key == "questID" or parent.key == "instanceID" or parent.key == "mapID" then break end
		parent = parent.sourceParent or parent.parent
	end
	return Lacking(o) ~= nil or AccountMode() and Missed(o)
end
local function Wanted(kind) return ns.db.kinds[kind] ~= false end
-- Everything about one place: totals, the Things left, and the stops to make
function E.Scan(place)
	local report = { place = place, total = 0, have = 0, any = 0, shared = 0, fresh = 0, other = 0, gone = 0, errors = 0, things = {}, finished = {}, kinds = {} }
	local seen, index = {}, {}
	E.Visit(place, function(o)
		local key = E.Key(o)
		if o.sourceID then key = "sourceID:" .. o.sourceID end
		local known = seen[key]
		if known == nil then
			known = E.Collected(o)
			seen[key] = known
			-- (the numbers only cover the kinds you chose to see)
			if Wanted(Kind(o)) then
				local kind = Kind(o)
				local part = report.kinds[kind] or { have = 0, any = 0, total = 0, other = 0 }
				report.kinds[kind] = part
				report.total, part.total = report.total + 1, part.total + 1
				if known then
					report.have, part.have = report.have + 1, part.have + 1
					report.any, part.any = report.any + 1, part.any + 1
					report.finished[#report.finished + 1] = { key = key, o = o, kind = kind }
				end
			end
		end
		if known then return end
		local ok, thing = pcall(E.Describe, o)
		if not ok then
			ns.lastError = tostring(thing)
			report.errors = report.errors + 1
			return
		end
		thing.key = key
		-- the same Thing can have several sources: keep the easiest one
		local old = index[key]
		if not old then
			report.things[#report.things + 1] = thing
			index[key] = #report.things
		elseif BETTER[thing.status].order < BETTER[report.things[old].status].order then
			report.things[old] = thing
		end
	end)
	-- What vendors here sell of the ordinary goods. ATT doesn't count these for a zone, so its numbers stay as they are.
	for _, good in ipairs(ForSale(place)) do
		ns.Breathe()
		local key = good.o.sourceID and "sourceID:" .. good.o.sourceID or E.Key(good.o)
		if seen[key] == nil and not E.Collected(good.o) then
			seen[key] = false
			local ok, thing = pcall(E.Describe, good.o, good.npc)
			if ok then
				thing.key, thing.extra = key, true
				report.things[#report.things + 1] = thing
			else
				ns.lastError, report.errors = tostring(thing), report.errors + 1
			end
		end
	end
	-- a slip here and there is one odd entry in ATT; when nothing can be read, something is really wrong
	if report.errors > 0 and #report.things == 0 then error(ns.lastError, 0) end
	-- what can never be had any more doesn't count, or no zone could ever be finished
	for _, thing in ipairs(report.things) do
		if thing.extra then -- (not one of ATT's for this zone)
		elseif thing.status == "locked" and Wanted(thing.kind) then
			report.gone = report.gone + 1
			report.total = report.total - 1
			report.kinds[thing.kind].total = report.kinds[thing.kind].total - 1
		elseif Wanted(thing.kind) then
			if E.Shared(thing) then
				report.any, report.kinds[thing.kind].any = report.any + 1, report.kinds[thing.kind].any + 1
				if thing.status ~= "other" then report.shared = report.shared + 1 end
			elseif thing.status ~= "other" then report.fresh = report.fresh + 1 end
		end
		if thing.status == "other" and Wanted(thing.kind) then
			-- part of the zone, but not of what this character can finish
			report.other = report.other + 1
			report.kinds[thing.kind].other = report.kinds[thing.kind].other + 1
			if thing.craft then
				report.crafts = report.crafts or {}
				report.crafts[thing.kind] = (report.crafts[thing.kind] or 0) + 1
			end
		end
	end
	return report
end
-- What the numbers of this character leave out: "Not counted: 3 quests and 257 recipes for professions you don't have"
function E.NotCounted(report)
	if E.Goal() == "account" or not report.crafts then return nil end
	local parts, rest = {}, 0
	local function Part(count, one, many) if count > 0 then parts[#parts + 1] = count .. " " .. (count == 1 and one or many) end end
	for kind, count in pairs(report.crafts) do if kind ~= "quest" and kind ~= "recipe" then rest = rest + count end end
	Part(report.crafts.quest or 0, "quest", "quests")
	Part(report.crafts.recipe or 0, "recipe", "recipes")
	Part(rest, #parts > 0 and "other" or "thing", #parts > 0 and "others" or "things")
	local last = table.remove(parts)
	return "Not counted: " .. (#parts > 0 and table.concat(parts, ", ") .. " and " or "") .. last .. " for professions you don't have"
end
-- Just the counts, for the list of all zones
function E.Count(place)
	local result = { place = place, any = 0, shared = 0, fresh = 0, total = 0, have = 0, other = 0, ready = 0, readyNew = 0, kinds = {} }
	local seen = {}
	E.Visit(place, function(o)
		local key = o.sourceID and ("sourceID:" .. o.sourceID) or E.Key(o)
		local kind = Kind(o)
		-- (one source being closed off doesn't matter when there is another)
		if seen[key] == true or not Wanted(kind) then return end
		local new, other = seen[key] == nil, false
		local got = Own(o)
		local shared = not got and Any(o)
		if not got then
			local ok, gone = pcall(Gone, o)
			if ok and gone then return end
			ok, other = pcall(ForOther, o)
			other = ok and other
		end
		local part = result.kinds[kind] or { have = 0, any = 0, total = 0, other = 0 }
		result.kinds[kind] = part
		if new then
			result.total, part.total = result.total + 1, part.total + 1
			if got or shared then result.any, part.any = result.any + 1, part.any + 1 end
			if other then result.other, part.other = result.other + 1, part.other + 1 end
		elseif not other then
			-- there is a source for this character after all
			result.other, part.other = result.other - 1, part.other - 1
		end
		seen[key] = other and "other" or true
		if other then return end
		local ready = result.ready
		if shared then result.shared = result.shared + 1 elseif not got then result.fresh = result.fresh + 1 end
		if got then
			result.have, part.have = result.have + 1, part.have + 1
		else
			if kind == "explore" or kind == "flight" then
				if o.coords and not Lacking(o) then result.ready = result.ready + 1 end
			elseif kind == "quest" then
				local ok, status = pcall(E.QuestStatus, o)
				if ok and E.STATUS[status].doable and not (status == "ready" and Lacking(o)) then result.ready = result.ready + 1 end
			end
		end
		if not shared then result.readyNew = result.readyNew + result.ready - ready end
	end)
	return result
end

---------------------------------------------------------------------------
-- All your characters in one place: what each did itself, what it could still do, and who can do the rest
---------------------------------------------------------------------------
-- Everything a Thing asks of a character, from itself and what it is listed under
local function Demands(o)
	local asks = { classes = {}, races = {}, sides = {}, skills = {} }
	local group, depth = o, 0
	local reward = not (o.key == "questID" or o.key == "explorationID" or o.key == "flightpathID" or EARNED[Kind(o)])
	while group and depth < 25 do
		depth = depth + 1
		if group.c then asks.classes[#asks.classes + 1] = group.c end
		if group.races then asks.races[#asks.races + 1] = group.races end
		if group.r and group.r ~= 0 then asks.sides[#asks.sides + 1] = group.r end
		if group.requireSkill then asks.skills[#asks.skills + 1] = group.requireSkill end
		if reward and not asks.quest and group ~= o and group.key == "questID" then asks.quest = group.questID end
		group = group.sourceParent or group.parent
	end
	return asks
end
local function CouldDo(character, o, asks)
	for _, classes in ipairs(asks.classes) do if not Has(classes, character.classID) then return false end end
	for _, races in ipairs(asks.races) do if not Has(races, character.raceID) then return false end end
	for _, side in ipairs(asks.sides) do if side ~= character.factionID then return false end end
	for _, skill in ipairs(asks.skills) do if not (character.Professions and character.Professions[skill]) then return false end end
	if WrongSide(o, character.factionID == 2 and "Alliance" or "Horde") then return false end
	local usable = o.f and o.sourceID and o.b == 1 and ns.att.Presets and ns.att.Presets[character.class]
	if usable and not usable[o.f] then return false end
	local done = character.Quests or {}
	-- a reward of a quest it already finished, or a quest closed off by another one it did
	if asks.quest and done[asks.quest] then return false end
	if o.key == "questID" then
		for _, id in ipairs(o.altQuests or {}) do if done[id] then return false end end
		for _, id in ipairs(o.isBreadcrumb and o.nextQuests or {}) do if done[id] then return false end end
	end
	local rival = o.key == "factionID" and o.maxReputation
	if type(rival) == "table" and rival[1] ~= o.factionID and character.Factions and character.Factions[rival[1]] then return false end
	return true
end
-- Whether it could take this quest today
local function Open(character, quest)
	if quest.key ~= "questID" or LevelNeeded(quest) > (character.lvl or 1) then return false end
	local count, missing = 0, 0
	local one, many, need = Before(quest)
	for _, id in IDs(one, many) do
		count = count + 1
		if not (character.Quests and character.Quests[id]) then missing = missing + 1 end
	end
	return missing == 0 or need and count - missing >= need or false
end
local function ScanTeam(report)
	local members, order, seen = {}, {}, {}
	for index, character in ipairs(Others()) do
		members[index] = { id = "c" .. (character.guid or character.name), name = character.name, level = character.lvl, class = character.class, character = character,
			have = 0, shared = 0, total = 0, other = 0, open = 0, left = {} }
	end
	E.Visit(report.place, function(o)
		if not Wanted(Kind(o)) then return end
		local key = o.sourceID and "sourceID:" .. o.sourceID or E.Key(o)
		local info = seen[key]
		if not info then
			info = { o = o, key = key, has = {}, able = {} }
			seen[key] = info
			order[#order + 1] = info
			for index, member in ipairs(members) do info.has[index] = HasIt(member.character, o) end
		end
		local asks
		for index, member in ipairs(members) do
			if not info.has[index] and not info.able[index] then
				asks = asks or Demands(o)
				info.able[index] = CouldDo(member.character, o, asks)
			end
		end
	end)
	local mine = {}
	for _, thing in ipairs(report.things) do mine[thing.key] = thing end
	for _, info in ipairs(order) do
		ns.Breathe()
		local any = Any(info.o)
		for index, member in ipairs(members) do
			if info.has[index] then member.have, member.total = member.have + 1, member.total + 1
			elseif info.able[index] then
				member.total = member.total + 1
				if any then member.shared = member.shared + 1 end
				local thing = mine[info.key]
				if not thing then
					local ok, described = pcall(E.Describe, info.o)
					thing = ok and described or { o = info.o, kind = Kind(info.o), status = "unknown" }
					thing.key = info.key
					mine[info.key] = thing
				end
				local open = Open(member.character, info.o)
				if open then member.open = member.open + 1 end
				member.left[#member.left + 1] = { thing = thing, shared = any, open = open }
			end
		end
	end
	-- what nobody did and this character can't: who can help with it
	local none = {}
	for _, thing in ipairs(report.things) do
		local info = thing.status == "other" and Wanted(thing.kind) and not E.Shared(thing) and seen[thing.key]
		if info then
			info.help = true
			local able = false
			for index in ipairs(members) do able = able or info.able[index] end
			if not able then none[#none + 1] = thing end
		end
	end
	for _, member in ipairs(members) do
		member.help, member.helpOpen = 0, 0
		for _, left in ipairs(member.left) do
			left.help = seen[left.thing.key].help or false
			if left.help then
				member.help = member.help + 1
				if left.open then member.helpOpen = member.helpOpen + 1 end
			end
		end
	end
	return { report = report, members = members, none = none }
end
E.teams = {}
local teamFor
-- The last answer for this place at once; a fresh one follows when something changed
function E.Team(report)
	local team = E.teams[report.place.id]
	if (not team or team.report ~= report) and teamFor ~= report then
		teamFor = report
		ns.Job("team", function() return ScanTeam(report) end, function(found)
			E.teams[report.place.id] = found
			teamFor = nil
			ns.Fire("TEAM")
		end)
	end
	return team
end

-- The id of the place a map belongs to: a cave or a starting area belongs to its zone
local placeOf = {}
local function PlaceOf(map)
	if placeOf[map] == nil then
		local ok, place = pcall(E.PlaceForMap, map)
		placeOf[map] = ok and place and place.id or false
	end
	return placeOf[map]
end

-- The named areas of a zone (Valley of Trials, Razor Hill...): every spot belongs to the one closest to it
-- (read straight from ATT's table of positions: its lists leave out what a player's settings hide)
local areas, askAreas = {}, {}
local function Areas(place)
	if areas[place.id] then return areas[place.id] end
	if place.instance or GetTime() < (askAreas[place.id] or 0) then return {} end
	local list, seen = {}, {}
	local function Add(id, coords)
		for _, point in ipairs(not seen[id] and CoordPoints(coords) or {}) do
			local world = PlaceOf(point[1]) == place.id and E.World(point)
			if world then
				seen[id] = true
				list[#list + 1] = { id = id, world = world }
			end
		end
	end
	local known = ns.att.ExplorationAreaPositionDB
	for id, coords in pairs(type(known) == "table" and known or {}) do Add(id, coords) end
	if #list == 0 then
		local function Look(o)
			if o.key == "explorationID" then Add(o.explorationID, o.coords) end
			for _, child in ipairs(o.g or {}) do Look(child) end
		end
		for _, o in ipairs(ns.att.SearchForField("mapID", place.map) or {}) do
			if not o.isContinent and (o.key == "explorationID" or o.key == "mapID" and o.mapID == place.map) then Look(o) end
		end
	end
	table.sort(list, function(a, b)
		if a.id ~= b.id then return a.id < b.id end
		return a.world[2] < b.world[2]
	end)
	-- (nothing yet: ask again later instead of remembering that)
	if #list > 0 then areas[place.id] = list else askAreas[place.id] = GetTime() + 30 end
	return list
end
function E.AreaOf(place, world)
	local best, closest
	for _, area in ipairs(world and Areas(place) or {}) do
		if area.world[1] == world[1] then
			local distance = (area.world[2] - world[2]) ^ 2 + (area.world[3] - world[3]) ^ 2
			if not closest or distance < closest then best, closest = area.id, distance end
		end
	end
	return best
end

---------------------------------------------------------------------------
-- On the side: a quest whose enemies live all over the zone belongs to no area. You meet them while doing the rest, so
-- it waits until there is nothing else left to do near them.
---------------------------------------------------------------------------
-- (for a plan over several zones: another zone is one area)
function Q.Area(place, world)
	if world.zone and world.zone ~= place.id then return "z" .. world.zone end
	return E.AreaOf(place, world) or 0
end
local ALL_OVER, SPREAD, MANY = 3, 2, 15 -- areas; or areas and enemies to defeat
local CELL = 150 -- yards: how close something has to be to count as near them
local fields = {}
-- What each objective needs: where all of it is in this zone, over how many areas, and the best chance of getting one
local function Fields(place, quest)
	local key = place.id .. ":" .. quest.questID
	if fields[key] then return fields[key] end
	local db, list = QuestieModule("QuestieDB"), {}
	local function Field(index)
		local field, count, seen = { index = index, points = {}, whose = {}, chance = nil, areas = 0 }, {}, {}
		function field.Add(kind, id, item)
			if seen[kind .. id] then return end
			seen[kind .. id] = true
			local found = { who = true }
			UsePlace(found, kind, id)
			field.Points(found.points, kind .. id)
			local ok, rate = pcall(function() return item and kind == "n" and db and db.GetItemDroprate(item, id) end)
			rate = ok and (type(rate) == "table" and rate[1] or rate) or nil
			if type(rate) == "number" and rate > 0 then field.chance = math.max(field.chance or 0, math.min(rate, 100) / 100) end
		end
		function field.Points(points, whose)
			for _, point in ipairs(points or {}) do
				local world = PlaceOf(point[1]) == place.id and E.World(point)
				if world then
					field.points[#field.points + 1] = point
					field.whose[#field.points] = whose
					local area = E.AreaOf(place, world) or 0
					count[area] = (count[area] or 0) + 1
				end
			end
		end
		-- what has this item
		function field.Item(item)
			for name, kind in pairs({ npcDrops = "n", objectDrops = "o" }) do
				local ok, sources = pcall(function() return db and db.QueryItemSingle(item, name) end)
				for at, id in ipairs(ok and type(sources) == "table" and sources or {}) do
					if at > 25 then break end
					field.Add(kind, id, item)
				end
			end
		end
		function field.Close()
			-- (one that strayed across the line doesn't count)
			for _, number in pairs(count) do if number >= 2 and number >= #field.points * 0.05 then field.areas = field.areas + 1 end end
			list[#list + 1] = field
		end
		return field
	end
	for _, child in ipairs(quest.g or {}) do
		if child.key == "objectiveID" then
			ns.Breathe()
			local field, item = Field(child.objectiveID), nil
			for _, provider in ipairs(child.providers or {}) do if provider[1] == "i" then item = provider[2] end end
			for at, id in IDs(child.cr, child.crs) do
				if at > 25 then break end
				field.Add("n", id, item)
			end
			for _, provider in ipairs(child.providers or {}) do
				if (provider[1] == "n" or provider[1] == "o") and provider[2] > 0 then field.Add(provider[1], provider[2]) end
			end
			if #field.points == 0 then field.Points(CoordPoints(child.coords)) end
			if #field.points == 0 and item then field.Item(item) end
			field.Close()
		end
	end
	-- ATT doesn't say what it takes: Questie may
	if #list == 0 and db then
		local ok, objectives = pcall(db.QueryQuestSingle, quest.questID, "objectives")
		for index, kind in ipairs({ "n", "o", "i" }) do
			for _, target in ipairs(ok and type(objectives) == "table" and type(objectives[index]) == "table" and objectives[index] or {}) do
				if type(target) == "table" and type(target[1]) == "number" then
					ns.Breathe()
					local field = Field(nil)
					if kind == "i" then field.Item(target[1]) else field.Add(kind, target[1]) end
					field.Close()
				end
			end
		end
	end
	-- (not while Questie is loading, or before ATT knows the areas)
	if #Areas(place) > 0 and (db or not _G.Questie) then fields[key] = list end
	return list
end
-- Where everything is that this quest still needs, when it is one to do on the side
local function OnTheSide(place, quest, started)
	if place.instance then return nil end
	local ok, objectives = false, nil
	if started then ok, objectives = pcall(C_QuestLog.GetQuestObjectives, quest.questID) end
	objectives = ok and type(objectives) == "table" and objectives or {}
	local list = Fields(place, quest)
	local points, known, all = {}, {}, #list > 0
	for _, field in ipairs(list) do
		local objective = objectives[field.index or 0]
		if field.index then known[field.index] = true end
		if not (objective and objective.finished) then
			local kills = (objective and ns.Num(objective.numRequired) or 1) / (field.chance or 1)
			all = all and (field.areas >= ALL_OVER or field.areas >= SPREAD and kills >= MANY)
			for _, point in ipairs(field.points) do points[#points + 1] = point end
		end
	end
	-- an objective nobody has a place for could be anything
	for index, objective in ipairs(objectives) do
		if list[1] and list[1].index and not objective.finished and not known[index] then all = false end
	end
	return all and #points > 0 and points or nil
end
-- The part of the world where that is, to see quickly whether something is close to it
local function Ground(points)
	local ground = {}
	for _, point in ipairs(points or {}) do
		local world = E.World(point)
		if world then
			local north, west = math.floor(world[2] / CELL), math.floor(world[3] / CELL)
			for i = -1, 1 do for j = -1, 1 do ground[(north + i) * 10000 + west + j] = true end end
		end
	end
	return ground
end
local function OnGround(ground, world) return ground[math.floor(world[2] / CELL) * 10000 + math.floor(world[3] / CELL)] or false end

-- Lower is better, in "yards worth walking"
local EFFORT = { quest = 0, explore = 0, flight = -150, special = 250, recipe = 350, look = 450, other = 350 }
E.Now.LATER = 50000 -- what mobs drop, while there is anything else to do in the zone
local HELD = 700 -- something for on the side, while there is more to do near it
local AGAINST_CLOCK = 10000000 -- a quest with a timer goes before everything else, also in another zone
local function Score(stop)
	-- what the arrow can lead to comes before what it can't
	local score = stop.distance or stop.point and 500000 or 1000000
	if stop.away then score = score + 100000 end -- first what is in this zone
	local best = math.huge
	for _, thing in ipairs(stop.things) do
		local effort = EFFORT[thing.kind] or 300
		if thing.viaQuest then effort = 0 end
		if thing.status == "turnin" then effort = -900
		elseif thing.status == "active" then effort = thing.around and 250 or 150
		elseif thing.rare then effort = effort + 500 end
		best = math.min(best, effort)
	end
	score = score + best + (stop.held and HELD or 0) + (stop.drop and E.Now.LATER or 0)
	score = score - math.min(#stop.things - 1, 6) * 90
	score = score - math.min(stop.unlocks, 6) * 70
	if stop.timed then score = score - AGAINST_CLOCK + stop.timed end
	return score
end

local OTHER_AREA = 250
local function Elsewhere(report, stop, here)
	return here and stop.point and E.AreaOf(report.place, E.World(stop.point)) ~= here and OTHER_AREA or 0
end
-- Whether a step is only killing ordinary mobs for what they can drop. That can take one or fifty of them, so it is for along
-- the way: a box when they are around, and a step of its own once the rest of the zone is done. Not for rares, and not for who
-- there is only one of: to those you go on purpose.
function E.Now.IsDrop(stop)
	if stop.run or stop.shop or not stop.points then return false end
	for _, thing in ipairs(stop.things) do
		if thing.verb ~= "Defeat" or thing.status ~= "ready" or thing.kind == "quest" or thing.viaQuest or thing.rare or thing.instance then return false end
	end
	local id = stop.lead.whoKind == "n" and stop.lead.whoID
	if not id then return false end
	local db = QuestieModule("QuestieDB")
	local ok, rank = pcall(function() return db.QueryNPCSingle(id, "rank") end)
	rank = ok and ns.Num(rank) or 0
	-- (2 to 4: a rare elite, a boss, a rare)
	if rank >= 2 then return false end
	return #stop.points > 1 or #(SpawnPoints("n", id) or {}) > 1
end
-- Everywhere in this zone that such mobs are: ATT often has a spot or two
function E.Now.AllOver(stop, place)
	local points, had = {}, {}
	stop.mobs = { [stop.lead.whoID] = true }
	local function Add(list)
		for _, point in ipairs(list or {}) do
			local key = ("%d:%.1f:%.1f"):format(point[1], point[2], point[3])
			if not had[key] and PlaceOf(point[1]) == place.id then points[#points + 1], had[key] = point, true end
		end
	end
	Add(stop.points)
	for _, thing in ipairs(stop.things) do
		for index, id in IDs(thing.o.cr, thing.o.crs) do
			stop.mobs[id] = true
			if index <= 10 then Add(SpawnPoints("n", id)) end
		end
	end
	Add(SpawnPoints("n", stop.lead.whoID))
	return #points > 0 and points or stop.points
end
-- You can see one of them: that says more than where they are supposed to be, because many walk or fly around
E.Now.met = {} -- { [npc] = when }
function E.Now.Met(stop)
	for id in pairs(stop.mobs or {}) do
		if E.Now.met[id] and GetTime() - E.Now.met[id] < 60 then return true end
	end
	return false
end
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "NAME_PLATE_UNIT_ADDED", "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT" }) do pcall(eyes.RegisterEvent, eyes, event) end
	eyes:SetScript("OnEvent", function(_, event, unit)
		unit = event == "NAME_PLATE_UNIT_ADDED" and unit or event == "PLAYER_TARGET_CHANGED" and "target" or "mouseover"
		local ok, guid = pcall(UnitGUID, unit)
		guid = ok and ns.Text(guid)
		local id = guid and guid:sub(1, 8) == "Creature" and tonumber((select(6, strsplit("-", guid))))
		if not id then return end
		for _, stop in ipairs(E.stops or {}) do
			if stop.drop and stop.mobs and stop.mobs[id] then
				local new = not E.Now.Met(stop)
				E.Now.met[id] = GetTime()
				if new then ns.Debounce("met", 0.2, function() ns.Fire("MOVED") end) end
				return
			end
		end
	end)
end)
function E.Hidden(thing) return ns.char.hidden and ns.char.hidden[thing.key] end
function E.Now.Special(o) return (o.key == "speciesID" or o.speciesID) and "pet" or (o.key == "toyID" or o.toyID) and "toy" or "mount" end
-- What you can leave out of the steps as a whole. It still counts, and stays in the lists of the window.
E.GROUPS = { { "rare", "Rares" }, { "pvp", "PvP" }, { "trade", "Waylaid Crates and writs" }, { "dungeon", "Dungeon quests" }, { "vendor", "Appearances from vendors" }, { "recipe", "Recipes from vendors" }, { "mount", "Mounts from vendors" }, { "pet", "Pets from vendors" }, { "toy", "Toys from vendors" } }
local TRADE = -808 -- ATT's header "Trade Logistics" (it has no name of its own there)
local function GroupOf(thing, place)
	local pvp = (ns.att.HeaderConstants or {}).PVP
	local group, depth, dungeon = thing.o, 0, false
	while group and depth < 25 do
		depth = depth + 1
		if group.pvp or group.key == "headerID" and pvp and group.headerID == pvp then return "pvp" end
		if group.key == "headerID" and group.headerID == TRADE then return "trade" end
		dungeon = dungeon or group.key == "instanceID"
		group = group.sourceParent or group.parent
	end
	local quest = thing.viaQuest or thing.o.key == "questID" and thing.o
	if quest and quest.questID and Q.IsPvP(quest.questID) then return "pvp" end
	-- (a rare that belongs to a quest you are on is not in here: that is the quest)
	if thing.rare and thing.verb == "Defeat" and not place.instance and thing.kind ~= "quest" and not thing.viaQuest then return "rare" end
	-- (looking at the dungeon itself, its quests are what you are there for)
	return (dungeon or thing.dungeon and thing.status == "active") and not place.instance and (thing.o.key == "questID" or thing.viaQuest) and "dungeon" or nil
end
local function LeftOut(thing, place)
	local out = ns.char.leftOut
	if not out or not next(out) then return nil end
	-- (whatever else it belongs to: what counts is that you would have to pay for it)
	if out.vendor and thing.kind == "look" and thing.verb == "Buy from" and not thing.viaQuest then return "vendor" end
	if out.recipe and thing.kind == "recipe" and thing.verb == "Buy from" and not thing.viaQuest then return "recipe" end
	if thing.kind == "special" and thing.verb == "Buy from" and not thing.viaQuest then
		local what = E.Now.Special(thing.o)
		if out[what] then return what end
	end
	if thing.group == nil then thing.group = GroupOf(thing, place) or false end
	return thing.group and out[thing.group] and thing.group or nil
end
-- (until Rares.lua is there: the game only finds a new file after a restart)
ns.Rares = { Seen = function() return {} end, Around = function() return {} end }
ns.Bags = { Has = function() return false end, List = function() return {} end, Stored = function() return {} end }
ns.Auction = {
	Line = function() return nil end, Offer = function() return {} end, Bought = function() return {} end,
	Away = function(thing) return not thing.viaQuest and ns.Bags.Has(thing.o) end,
}
function E.InGroup(thing, place, group) return GroupOf(thing, place) == group end
function E.IsLeftOut(group) return ns.char.leftOut[group] and true or false end
function E.LeaveOut(group, out)
	ns.char.leftOut[group] = out and true or nil
	-- never keep guiding to something that was just left out
	local target = E.target
	if out and target and E.here and LeftOut(target.lead, E.here.place) then
		E.target, E.pinned = nil, false
		ns.Fire("TARGET")
	end
	ns.Changed(0)
end
-- The names of what is left out and would have been a step in this place
function E.LeftOutOf(report)
	local names = {}
	for _, group in ipairs(E.GROUPS) do
		if E.IsLeftOut(group[1]) and report and report.leftOut and report.leftOut[group[1]] then names[#names + 1] = group[2] end
	end
	return names
end

---------------------------------------------------------------------------
-- Dungeons: one run for all there is to do in there, instead of going in for every quest by itself. What belongs to it and can be had
-- before going is a step first, the dungeon waits until then. Which quests fit in one run comes from the quests themselves: what opens
-- by handing something in at the door belongs to the same run, what sends you away in between is for another one.
---------------------------------------------------------------------------
do
	local Dun = {}
	E.Dungeons = Dun
	local NOTHING = { Is = function() return false end }
	-- The key to the door: one in the group is enough. Only those you get outside, with the quest that gives it
	Dun.KEYS = { [246] = { item = 13704, quests = { 5511, 5505 } } } -- Scholomance

	-- The dungeon a place on the map belongs to
	local function At(points)
		local point = points and points[1]
		local id = point and PlaceOf(point[1])
		if not id or id:sub(1, 1) ~= "i" then return nil end
		local place = E.PlaceForMap(point[1])
		return { id = place.root.instanceID, name = place.name, points = CoordPoints(place.root.coords) }
	end
	-- The dungeon this quest sends you into, nil when it can be done outside
	local where = {}
	function Dun.Where(quest)
		local id = quest.questID
		local known = where[id]
		if known == nil then
			local place = ObjectivePlace(quest, {})
			local points = place and place.points
			local found = At(points)
			if not found and points then points = nil found = false end
			if found == nil then
				if Q.Objective(id) then found = false else
					-- (things from several dungeons: that is collecting, no run for it)
					local one, _, several = Q.DungeonOf(quest, {}, NOTHING)
					found = not several and one
				end
			end
			known = found and found.id and found or false
			if QuestieModule("QuestieDB") or not _G.Questie then where[id] = known end
		end
		return known or nil
	end
	-- Every quest by the dungeon it is in, looked up once
	local index
	function Dun.Quests(id)
		if not index then
			local list = {}
			for questID in pairs(ns.att.GetRawFieldContainer and ns.att.GetRawFieldContainer("questID") or {}) do
				ns.Breathe()
				local quest = type(questID) == "number" and not Done(questID) and FindQuest(questID)
				local found = quest and quest.key == "questID" and Dun.Where(quest)
				if found then
					list[found.id] = list[found.id] or {}
					table.insert(list[found.id], quest)
				end
			end
			for _, quests in pairs(list) do table.sort(quests, function(a, b) return a.questID < b.questID end) end
			if not (QuestieModule("QuestieDB") or not _G.Questie) then return list[id] or {} end
			index = list
		end
		return index[id] or {}
	end

	-- At the door: in there, or as close to the entrance as two steps of one place are to each other
	local DOOR = 300 -- yards
	local function AtDoor(dungeon, kind, id, points)
		if kind then
			local inside = Q.Inside(kind, id)
			if inside and inside.id == dungeon.id then return true end
			local place = {}
			if UsePlace(place, kind, id) then points = place.points end
		end
		for _, gate in ipairs(dungeon.points or {}) do
			local _, distance = E.Nearest(points, E.World(gate))
			if distance and distance <= DOOR then return true end
		end
		return false
	end
	local function GivenAtDoor(dungeon, quest)
		local npc = Q.Giver(quest)
		return AtDoor(dungeon, npc and "n", npc, CoordPoints(quest.coords))
	end
	local function TakenAtDoor(dungeon, quest)
		local kind, target = Q.TurnIn(quest.questID)
		return AtDoor(dungeon, kind, target, not kind and CoordPoints(quest.coords) or nil)
	end

	-- What it takes to get this quest, before going into the dungeon:
	-- ready: nothing. prep: other quests outside. during: opens at the door on the way. other: another dungeon first.
	-- later: only after a run and a trip somewhere else. never: not for this character, or not now
	local STAGE = { ready = 0, prep = 1, during = 2, other = 3, later = 4, never = 5 }
	local NOT_NOW = { locked = true, closed = true, season = true, level = true, skill = true, points = true, rep = true, item = true }
	local function Stage(quest, dungeon, seen, depth)
		local result = { stage = "ready", steps = {}, others = {} }
		if OnQuest(quest.questID) then return result end
		local known = seen[quest.questID]
		if known then return known end
		seen[quest.questID] = { stage = "never", steps = {}, others = {} } -- (a circle in the data)
		ns.Breathe()
		local function Raise(stage) if STAGE[stage] > STAGE[result.stage] then result.stage = stage end end
		local status = E.QuestStatus(quest, true)
		if NOT_NOW[status] or Lacking(quest) or not ns.att.CurrentCharacterFilters(quest) or depth > 20 then Raise("never")
		else
			local missing = E.Missing(quest)
			local _, _, need = Before(quest)
			-- (any one of them will do: the one you are on, or the first)
			if need == 1 and #missing > 1 then
				local pick = missing[1]
				for _, one in ipairs(missing) do if OnQuest(one.questID) then pick = one break end end
				missing = { pick }
			end
			for _, one in ipairs(missing) do
				local before = Stage(one, dungeon, seen, depth + 1)
				Raise(before.stage)
				for _, step in ipairs(before.steps) do result.steps[#result.steps + 1] = step end
				for id, other in pairs(before.others) do result.others[id] = other end
				local found = Dun.Where(one)
				if found and found.id == dungeon.id then
					Raise(TakenAtDoor(dungeon, one) and GivenAtDoor(dungeon, quest) and "during" or "later")
					result.after = one
				elseif found then
					Raise("other")
					result.others[found.id] = found
					if #before.steps == 0 then result.steps[#result.steps + 1] = one end
				elseif before.stage == "during" and not (GivenAtDoor(dungeon, one) and TakenAtDoor(dungeon, one)) then Raise("later")
				else
					Raise("prep")
					-- (the step for now is the first of the chain)
					if #before.steps == 0 then result.steps[#result.steps + 1] = one end
				end
			end
		end
		seen[quest.questID] = result
		return result
	end

	-- You said you are going, or you are in there: then nothing holds it up any more, until it is done or you log in again
	function Dun.Go(id, going)
		ns.char.going = ns.char.going or {}
		ns.char.going[id] = going and true or nil
	end
	local function Counts(quest, thing, place)
		if quest.repeatable or quest.isDaily or quest.isWeekly or not Wanted("quest") or E.Hidden(thing) then return false end
		if thing.whoKey and ns.session.skipped[thing.whoKey] then return false end
		if E.Goal() == "account" and E.Shared(thing) then return false end
		return not LeftOut(thing, place)
	end
	-- Whether a step for it can be done now. What can't holds nothing up, also a quest there is no room for in your quest log
	function Dun.Open(step)
		return E.STATUS[step.status].doable and step.points and not (E.Now.TakesPlace(step) and E.Now.LogFull())
	end
	-- Whether something in one dungeon needs another one first
	function Dun.Needs(id, other)
		local root = ns.att.SearchForObject("instanceID", id, "key")
		local dungeon, seen = { id = id, points = root and CoordPoints(root.coords) }, {}
		for _, quest in ipairs(Dun.Quests(id)) do
			if not Done(quest.questID) and Stage(quest, dungeon, seen, 0).others[other] then return true end
		end
		return false
	end
	-- All about one run: what you have for it, what opens on the way, what to get first, and what is for another run
	function Dun.Plan(dungeon, place)
		local plan = { id = dungeon.id, name = dungeon.name, points = dungeon.points, have = {}, inside = {}, during = {}, first = {}, later = {}, others = {} }
		local seen, waits = {}, {}
		local quests, listed = {}, {}
		for _, quest in ipairs(Dun.Quests(dungeon.id)) do quests[#quests + 1], listed[quest.questID] = quest, true end
		-- (and what turns out to be in there now that the rest of it is done)
		for _, quest in ipairs(dungeon.also or {}) do if not listed[quest.questID] then quests[#quests + 1] = quest end end
		for _, quest in ipairs(quests) do
			ns.Breathe()
			local ok, thing = false, nil
			if not Done(quest.questID) then ok, thing = pcall(E.Describe, quest) end
			if ok and (OnQuest(quest.questID) or Counts(quest, thing, place)) then
				local status = thing.status
				if status == "active" and not thing.failed then
					if thing.dungeon and thing.dungeon.id == dungeon.id and not (thing.fetch or thing.visit) then plan.have[#plan.have + 1] = thing
					elseif thing.points and not thing.around then plan.first[#plan.first + 1] = { quest = quest, step = thing } end
				elseif status == "turnin" then
					if thing.dungeon and thing.dungeon.id == dungeon.id then plan.have[#plan.have + 1] = thing end
				elseif status == "ready" or status == "blocked" or status == "unknown" or status == "money" then
					local stage = Stage(quest, dungeon, seen, 0)
					local goal = { quest = quest, after = stage.after, others = stage.others, steps = stage.steps }
					if stage.stage == "during" and #stage.steps == 0 then plan.during[#plan.during + 1] = goal
					elseif stage.stage == "ready" or stage.stage == "prep" or stage.stage == "during" then
						local giver = Q.Giver(quest)
						local inside = giver and Q.Inside("n", giver)
						if thing.dungeon and stage.stage == "ready" or inside and inside.id == dungeon.id and #stage.steps == 0 then plan.inside[#plan.inside + 1] = goal
						elseif stage.steps[1] or thing.points then
							local fine, step = true, thing
							if stage.steps[1] then fine, step = pcall(E.Describe, stage.steps[1]) end
							-- (a step nobody can take now holds nothing up)
							if fine and Dun.Open(step) and (OnQuest(step.o.questID) or Counts(step.o, step, place)) then
								goal.step = step
								plan.first[#plan.first + 1] = goal
							end
						end
					elseif stage.stage == "other" then waits[#waits + 1] = goal
					elseif stage.stage == "later" then plan.later[#plan.later + 1] = goal end
				end
			end
		end
		-- the key to the door
		local key = Dun.KEYS[dungeon.id]
		if key and Q.Held(key.item) == 0 then
			plan.key = key.item
			for _, id in ipairs(key.quests) do
				local quest = FindQuest(id)
				local stage = quest and not Done(id) and Stage(quest, dungeon, seen, 0)
				if Done(id) then plan.lost = true
				elseif stage and (stage.stage == "ready" or stage.stage == "prep") then
					local fine, step = pcall(E.Describe, stage.steps[1] or quest)
					if fine and Dun.Open(step) and (OnQuest(step.o.questID) or Counts(step.o, step, place)) then
						table.insert(plan.first, 1, { quest = quest, step = step, key = key.item })
					end
				end
			end
		end
		-- another dungeon goes first when that saves a run. Not when you have to come back here anyway, not for a raid, and not when that
		-- one waits for this one
		local back = #plan.later > 0
		for _, goal in ipairs(waits) do
			local hold = not back and goal.steps[1]
			for id in pairs(hold and goal.others or {}) do
				local raid = ns.att.SearchForObject("instanceID", id, "key")
				if raid and raid.isRaid or Dun.Needs(id, dungeon.id) then hold = nil end
			end
			local fine, step = false, nil
			if hold then fine, step = pcall(E.Describe, hold) end
			if fine and Dun.Open(step) and (OnQuest(step.o.questID) or Counts(step.o, step, place)) then
				goal.step = step
				plan.first[#plan.first + 1] = goal
			else plan.later[#plan.later + 1] = goal end
		end
		-- (what opens first goes first)
		local after = {}
		for _, goal in ipairs(plan.during) do
			local ok, chain = pcall(E.Chain, goal.quest)
			after[goal] = ok and #chain or 0
		end
		table.sort(plan.during, function(a, b)
			if after[a] ~= after[b] then return after[a] < after[b] end
			return a.quest.questID < b.quest.questID
		end)
		local going = ns.char.going and ns.char.going[dungeon.id]
		if going and #plan.have == 0 and #plan.during == 0 and #plan.inside == 0 then Dun.Go(dungeon.id, false) going = nil end
		plan.going = going or false
		plan.held = not going and #plan.first > 0
		return plan
	end

	-- Puts the quests of a zone that are done in a dungeon together, or sets them aside until everything else for it is there
	function Dun.Arrange(report)
		local place, plans, order, listed = report.place, {}, {}, {}
		report.waiting = {}
		if place.instance then
			local dungeon = { id = place.root.instanceID, name = place.name, points = CoordPoints(place.root.coords) }
			local here = E.PlaceForMap(ns.att.CurrentMapID)
			if here and here.id == place.id then Dun.Go(dungeon.id, true) end
			local plan = Dun.Plan(dungeon, place)
			for _, thing in ipairs(report.things) do
				thing.back = nil
				for _, goal in ipairs(plan.during) do
					if goal.after and thing.key == "questID:" .. goal.after.questID then
						thing.back = thing.back or {}
						table.insert(thing.back, goal.quest)
					end
				end
			end
			return
		end
		for _, thing in ipairs(report.things) do
			ns.Breathe()
			listed[thing.key] = thing
			thing.run, thing.waits, thing.prepares = nil, nil, nil
			local dungeon, quest = thing.dungeon, thing.viaQuest or thing.o.key == "questID" and thing.o
			if dungeon and dungeon.id and quest and E.STATUS[thing.status].doable and not (thing.fetch or thing.visit or thing.failed)
				and ns.db.kinds[thing.kind] ~= false and not E.Hidden(thing) and not LeftOut(thing, place) then
				local plan = plans[dungeon.id]
				if not plan then
					plan = { dungeon = { id = dungeon.id, name = dungeon.name, points = dungeon.points, also = {} }, things = {} }
					plans[dungeon.id] = plan
					order[#order + 1] = plan
				end
				plan.things[#plan.things + 1] = thing
				table.insert(plan.dungeon.also, quest)
			end
		end
		for _, one in ipairs(order) do
			local ok, plan = true, Dun.Plan(one.dungeon, place)
			for _, thing in ipairs(one.things) do thing.run, thing.waits = plan, plan.held or nil end
			if plan.held then
				report.waiting[#report.waiting + 1] = plan
				-- what to get for it is part of the way, wherever it is. In the zone with its entrance: another one only has a quest for it
				local own = false
				for _, gate in ipairs(plan.points or {}) do own = own or PlaceOf(gate[1]) == place.id end
				for _, goal in ipairs(own and plan.first or {}) do
					local step = goal.step
					if listed[step.key] then listed[step.key].prepares = plan.name
					elseif not (step.dungeon and step.status == "active") then
						listed[step.key], step.prepares = step, plan.name
						report.things[#report.things + 1] = step
					end
				end
			end
		end
	end

	-- The run as a step, for when you want to go before everything is there
	function Dun.Stop(plan)
		local things = {}
		for index, thing in ipairs(plan.have) do things[index] = thing end
		if #things == 0 then
			local ok, thing = pcall(E.Describe, plan.inside[1].quest)
			if not ok then return nil end
			things[1] = thing
		end
		return { key = "run:" .. plan.id, things = things, lead = things[1], points = plan.points, run = plan, unlocks = 0, place = E.here and E.here.place }
	end
	-- (a new day, a new group)
	local login = CreateFrame("Frame")
	pcall(login.RegisterEvent, login, "PLAYER_ENTERING_WORLD")
	login:SetScript("OnEvent", function(_, _, first) if first == true and ns.char then ns.char.going = nil end end)

	-- "The Skeleton Key", or the quest it is about
	function Dun.Goal(goal)
		if goal.key then return Q.ItemName(goal.key) or (E.Name(goal.quest)) end
		return (E.Name(goal.quest))
	end
	local function Names(goals, most)
		local names = {}
		for index, goal in ipairs(goals) do
			if index <= most or #goals == most + 1 then names[#names + 1] = E.Name(goal.quest or goal.viaQuest or goal.o) end
		end
		return table.concat(names, ", ") .. (#goals > #names and " and " .. #goals - #names .. " more" or "")
	end
	-- "2 quests, 1 thing missing"
	function Dun.Count(plan)
		local ready, first = #plan.have + #plan.inside, #plan.first
		return (ready == 1 and "1 quest" or ready .. " quests") .. ", " .. (first == 1 and "1 thing" or first .. " things") .. " missing"
	end
	-- What a run is for, line by line. all: every quest by name
	function Dun.Lines(plan, all)
		local lines, most = {}, all and 40 or 2
		for index, thing in ipairs(plan.have) do
			if index <= most or #plan.have == most + 1 then lines[#lines + 1] = { text = (E.Name(thing.o)) } end
		end
		if #plan.have > #lines then lines[#lines + 1] = { label = "and " .. #plan.have - #lines .. " more", text = "" } end
		if #plan.inside > 0 then lines[#lines + 1] = { label = "Pick up inside: ", text = Names(plan.inside, all and 12 or 1) } end
		if #plan.during > 0 then lines[#lines + 1] = { label = "Opens during the run: ", text = Names(plan.during, all and 12 or 1) } end
		if all then
			local seen = {}
			for _, thing in ipairs(plan.have) do
				for _, want in ipairs(thing.side or {}) do
					if not seen[want.id] then
						seen[want.id] = true
						lines[#lines + 1] = { label = "Bring: ", text = Q.SideText(want) }
					end
				end
			end
			if plan.key then lines[#lines + 1] = { label = "The door: ", text = "Somebody in your group needs " .. (Q.ItemName(plan.key) or "the key") .. "." .. (plan.lost and " Yours is not in your bags." or "") } end
			for _, goal in ipairs(plan.first) do lines[#lines + 1] = { label = "Not ready yet: ", text = Dun.Goal(goal) } end
			if #plan.later > 0 then lines[#lines + 1] = { label = "For another run: ", text = Names(plan.later, 12) } end
		end
		return lines
	end
end

local function ByScore(a, b)
	if a.score ~= b.score then return a.score < b.score end
	return a.key < b.key
end
-- Groups what can be done now by where it is: one NPC with three quests is one stop
function E.Stops(report, from)
	local stops, byKey = {}, {}
	E.Dungeons.Arrange(report)
	local unlocks, needed, account = {}, {}, E.Goal() == "account"
	for _, thing in ipairs(report.things) do
		ns.Breathe()
		if thing.status == "blocked" then
			local quest = thing.viaQuest or thing.o
			local ok, chain = pcall(E.Chain, quest)
			local first = ok and chain[1]
			if first and first ~= quest and not thing.viaQuest then unlocks[first.questID] = (unlocks[first.questID] or 0) + 1 end
			-- quests another character did, which this one has to repeat to reach something new for the account
			if ok and account and not E.Shared(thing) and Wanted(thing.kind) and not E.Hidden(thing) then
				for _, step in ipairs(chain) do needed[step.questID] = needed[step.questID] or quest end
			end
		end
	end
	for _, thing in ipairs(report.things) do
		-- (looked at again each time, see E.Now.Afford)
		if thing.status == "money" then thing.status, thing.reason = "ready", nil end
		local again = account and E.Shared(thing)
		thing.needed = again and thing.o.key == "questID" and needed[thing.o.questID] or nil
		-- (what is already in the quest log stays a step)
		thing.leave = again and not thing.needed and thing.status ~= "active" and thing.status ~= "turnin" and not thing.helps or nil
	end
	report.leftOut, report.handIns, report.full = {}, {}, 0
	local full = E.Now.LogFull()
	for _, thing in ipairs(report.things) do
		-- (what to buy for them: see Auction.lua)
		if (thing.bring and thing.points and (thing.status == "item" or thing.status == "ready" or thing.status == "blocked") or thing.wants and thing.status == "active") and not thing.leave and ns.db.kinds[thing.kind] ~= false and not E.Hidden(thing) and not LeftOut(thing, report.place) then
			report.handIns[#report.handIns + 1] = thing
		end
		local inDungeon = report.place.instance and thing.status == "dungeon"
		local usable = (E.STATUS[thing.status].doable and (thing.points or thing.status == "active" or thing.status == "turnin")) or inDungeon
		usable = usable and not thing.leave and ns.db.kinds[thing.kind] ~= false and not E.Hidden(thing)
		-- (you have it with you already, or you are going to buy it: see Bags.lua and Auction.lua)
		usable = usable and not ns.Auction.Away(thing) and not thing.waits
		local out = usable and LeftOut(thing, report.place)
		if out then report.leftOut[out] = (report.leftOut[out] or 0) + 1
		elseif usable and full and E.Now.TakesPlace(thing) then report.full = report.full + 1
		elseif usable then
			local key = thing.whoKey
			if not key then
				local point = thing.points and thing.points[1]
				key = thing.kind == "explore" and thing.key or point and ("p%d:%.1f:%.1f"):format(point[1], point[2], point[3]) or thing.key
			end
			if thing.status == "active" then key = "active:" .. key end
			if thing.run then key = "run:" .. thing.run.id end
			local stop = byKey[key]
			if not stop then
				stop = { key = key, things = {}, unlocks = 0, who = thing.who, lead = thing, points = thing.points, run = thing.run }
				byKey[key] = stop
				if stop.run then stop.who, stop.points = nil, stop.run.points or stop.points end
				stops[#stops + 1] = stop
			end
			stop.things[#stop.things + 1] = thing
			stop.points = stop.points or thing.points
			local new, old = E.STATUS[thing.status].order, E.STATUS[stop.lead.status].order
			if new < old or (new == old and thing.kind == "quest" and stop.lead.kind ~= "quest") then stop.lead = thing end
			if thing.o.key == "questID" then stop.unlocks = stop.unlocks + (unlocks[thing.o.questID] or 0) end
		end
	end
	E.Now.Afford(stops)
	local sides = {}
	for _, stop in ipairs(stops) do
		local lead = stop.lead
		local quest = lead.status == "active" and not stop.run and not lead.failed and (lead.viaQuest or lead.o.key == "questID" and lead.o)
		if quest then
			local points = OnTheSide(report.place, quest, true)
			stop.fields = Fields(report.place, quest)
			if points then
				stop.side, stop.points, lead.several = true, points, true
				sides[#sides + 1] = stop
			end
		end
	end
	for _, stop in ipairs(not report.place.instance and stops or {}) do
		ns.Breathe()
		stop.drop = E.Now.IsDrop(stop)
		if stop.drop then stop.points = E.Now.AllOver(stop, report.place) end
	end
	local here = not report.place.instance and E.AreaOf(report.place, from)
	for index, stop in ipairs(stops) do
		ns.Breathe()
		-- (a dungeon only has a position for its entrance: no use once inside)
		if report.place.instance then stop.points = nil end
		stop.point, stop.distance = E.Nearest(stop.points, from)
		-- some quests of a zone start somewhere else, and a finished one can belong anywhere. What counts is where you have to
		-- go: a quest from Orgrimmar that you hand in here is part of the way here, not an errand that goes before it
		stop.away = false
		if not report.place.instance then
			if stop.point then stop.away = PlaceOf(stop.point[1]) ~= report.place.id else stop.away = stop.lead.elsewhere and true or false end
		end
		stop.place = report.place
		for _, thing in ipairs(not report.place.instance and stop.points and stop.things or {}) do
			for _, quest in ipairs({ thing.helps or false, thing.viaQuest or false, thing.o.key == "questID" and thing.o or false }) do
				local left = quest and OnQuest(quest.questID) and E.TimeLeft(quest.questID)
				if left and left < (stop.timed or math.huge) then stop.timed, stop.timedQuest = left, quest end
			end
		end
	end
	for _, stop in ipairs(sides) do
		ns.Breathe()
		local ground = Ground(stop.points)
		for _, other in ipairs(stops) do
			local world = not other.side and not other.drop and not other.away and not other.lead.around and not ns.session.skipped[other.key] and other.point and E.World(other.point)
			if world and OnGround(ground, world) then stop.held = true break end
		end
	end
	for index, stop in ipairs(stops) do
		-- first what is in the area you are in
		stop.score = (report.place.instance and index or Score(stop)) + Elsewhere(report, stop, here)
	end
	table.sort(stops, ByScore)
	return stops
end

-- 1, 2, 3 for what is still to walk to
local function Number(route)
	local number = 0
	for _, stop in ipairs(route or {}) do
		local counts = stop.routed and not ns.session.skipped[stop.key]
		if counts then number = number + 1 end
		stop.order = counts and number or nil
	end
end
---------------------------------------------------------------------------
-- The route: a short walk through everything there is to do in this zone. It looks ahead: taking a quest brings its
-- objectives and handing it in, and that can open the next quest. All of those are in the walk, each after what it
-- needs, so a town is emptied before leaving it. Only the steps that can be done now are shown, in that order.
---------------------------------------------------------------------------
local MAX_NODES, MAX_SPOTS, DEEP = 220, 8, 3
local planRank = {} -- where every step was in the last plan: the next one starts from there, so it stays steady
local function Gap(a, b) return math.sqrt((a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2) end
-- The same on foot: around mountains and walls. For what nobody measured yet, as much longer as the rest is on average, so
-- it never looks closer than it is
local walked, detour = nil, 1
-- Looking past the border of the zone: { board, fly }, what a flight costs in yards of riding. nil: this zone only
Q.wide = nil
Q.ROAD = 1.4 -- how much longer than a straight line the way to another zone is
local function Cost(a, b)
	local gap = Gap(a, b)
	-- (to another zone: over the road, or by air when you know the way)
	if Q.wide and a.zone ~= b.zone then return math.min(gap * Q.ROAD, Q.wide.board + gap * Q.wide.fly) end
	if not walked or a.cell == b.cell and a.cell then return gap end
	local row = walked[a.cell or 0]
	local more = row and row[b.cell or 0]
	return more and gap + more or gap * detour
end

local function PlanNodes(report, stops, from)
	local nodes, opens = {}, {}
	-- the places in this zone (or in all of them) where it can be done, spread over all there are
	local function Spots(points)
		local all = {}
		for _, point in ipairs(points or {}) do
			local zone = PlaceOf(point[1])
			local world = (Q.wide or zone == report.place.id) and E.World(point)
			if world and world[1] == from[1] then
				world.zone = zone
				all[#all + 1] = world
			end
		end
		if #all <= MAX_SPOTS then return all end
		local some = {}
		for i = 1, MAX_SPOTS do some[i] = all[math.floor((i - 1) * #all / MAX_SPOTS) + 1] end
		return some
	end
	local function Node(tags, spots, after)
		if #spots == 0 or #nodes >= MAX_NODES then return nil end
		local node = { tags = tags, spots = spots, spot = spots[1], after = after or {} }
		nodes[#nodes + 1] = node
		return node
	end
	-- what a quest brings after taking it
	local function Ahead(quest, node, started)
		local id, last = quest.questID, node
		-- (what is done in a dungeon waits for the rest of it: only taking it is part of the way)
		if not started and E.Dungeons.Where(quest) then return end
		if not started then
			local side = OnTheSide(report.place, quest)
			local place = not side and ObjectivePlace(quest, {})
			local points = side or place and place.points or Q.Objective(id)
			local node = Node({ "o" .. id }, Spots(points), { last })
			if node and side then node.side = side end
			last = node or last
		end
		local finish, kind, target = {}, Q.TurnIn(id)
		if kind then UsePlace(finish, kind, target)
		else
			-- most quests end where they began
			finish.points = CoordPoints(quest.coords)
			for _, npc in IDs(quest.qg, quest.qgs) do
				if not finish.points then UsePlace(finish, "n", npc) end
				break
			end
		end
		local node = Node({ "t" .. id }, Spots(finish.points), { last })
		-- (a quest you are on: where it is handed in is already part of the way)
		if node and started then node.comes = { quest = quest, who = finish.who, whoID = finish.whoID, points = finish.points } end
		opens[id] = node or (not finish.points and last) or nil
	end
	local taken, helped = {}, {}
	for _, stop in ipairs(stops) do
		local node = Node({}, Spots(stop.points))
		if node then
			node.stop = stop
			if stop.side then node.side = stop.points end
			for _, thing in ipairs(stop.things) do
				local quest = thing.viaQuest or thing.o.key == "questID" and thing.o
				local id = quest and quest.questID
				if thing.helps then helped[#helped + 1] = { thing.helps, id } end
				if id then
					local letter = thing.status == "turnin" and "t" or thing.status == "active" and "o" or "a"
					node.tags[#node.tags + 1] = letter .. id
					if not taken[id] then taken[id] = { quest, node, letter } end
				else
					node.tags[#node.tags + 1] = thing.key
				end
			end
		end
	end
	for id, info in pairs(taken) do
		ns.Breathe()
		if info[3] == "t" then opens[id] = info[2] else Ahead(info[1], info[2], info[3] == "o") end
	end
	-- a quest that waited for another one can be handed in after it
	for _, info in ipairs(helped) do
		local quest, node = info[1], opens[info[2]]
		if node and not taken[quest.questID] then
			taken[quest.questID] = { quest, node, "o" }
			Ahead(quest, node, true)
		end
	end
	-- the quests that open on the way
	local level = ns.Num(UnitLevel("player")) or 1
	for _ = 1, DEEP do
		local found = {}
		for _, thing in ipairs(report.things) do
			local quest = thing.status == "blocked" and thing.o.key == "questID" and thing.o
			if quest and not taken[quest.questID] and not thing.leave and Wanted("quest") and not E.Hidden(thing) and not LeftOut(thing, report.place) and LevelNeeded(quest) <= level and not ReputationNeeded(quest) then
				ns.Breathe()
				local after, ready = {}, true
				for _, source in ipairs(E.Missing(quest)) do
					if opens[source.questID] then after[#after + 1] = opens[source.questID] else ready = false end
				end
				if ready and #after > 0 then found[#found + 1] = { quest, thing.points, after } end
			end
		end
		for _, info in ipairs(found) do
			local quest = info[1]
			taken[quest.questID] = info
			local node = Node({ "a" .. quest.questID }, Spots(info[2]), info[3])
			if node then Ahead(quest, node) end
		end
		if #found == 0 then break end
	end
	return nodes
end

-- The nodes in walking order. 'fixed' stays first. It begins with the last plan ("last"), by always taking the
-- closest one ("near"), or by fitting them in one by one ("fit").
local function Walk1(nodes, from, fixed, begin)
	local seq, at = {}, {}
	local function Index() for i, node in ipairs(seq) do at[node] = i end end
	-- between which places a node may go: after what it needs, before what needs it
	local function Room(node)
		local low, high = fixed and seq[1] == fixed and 2 or 1, #seq + 1
		for _, need in ipairs(node.after) do if at[need] and at[need] >= low then low = at[need] + 1 end end
		for _, other in ipairs(node.before) do if at[other] and at[other] < high then high = at[other] end end
		return low, high
	end
	local function Best(node)
		local low, high = Room(node)
		local best, where, spot
		for i = low, high do
			local a, b = i == 1 and from or seq[i - 1].spot, seq[i] and seq[i].spot
			local direct = b and Cost(a, b) or 0
			for _, world in ipairs(node.spots) do
				local extra = Cost(a, world) + (b and Cost(world, b) or 0) - direct
				if not best or extra < best - 0.01 then best, where, spot = extra, i, world end
			end
		end
		return where, spot, best
	end
	for _, node in ipairs(nodes) do node.before = {} end
	for _, node in ipairs(nodes) do for _, need in ipairs(node.after) do need.before[#need.before + 1] = node end end
	-- begin with the last plan
	local known, new = {}, {}
	for index, node in ipairs(nodes) do
		node.index, node.rank = index, nil
		for _, tag in ipairs(node.tags) do
			local rank = begin == "last" and planRank[tag]
			if rank and (not node.rank or rank < node.rank) then node.rank = rank end
		end
		if node == fixed then node.rank = 0 end
	end
	if begin == "near" then
		local here, count, placed = from, 0, {}
		if fixed then
			placed[fixed] = true
			here = fixed.spot
		end
		while true do
			local best, closest, spot
			ns.Breathe()
			for _, node in ipairs(nodes) do
				local free = not placed[node]
				for _, need in ipairs(free and node.after or {}) do free = free and placed[need] end
				for _, world in ipairs(free and node.spots or {}) do
					local distance = Cost(here, world)
					if not closest or distance < closest then best, closest, spot = node, distance, world end
				end
			end
			if not best then break end
			count = count + 1
			placed[best], best.rank, here = true, count, spot
		end
	end
	for _, node in ipairs(nodes) do
		if node.rank then known[#known + 1] = node else new[#new + 1] = node end
	end
	table.sort(known, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.index < b.index end)
	for _, node in ipairs(known) do
		local fits = true
		for _, need in ipairs(node.after) do fits = fits and at[need] end
		if fits then
			seq[#seq + 1] = node
			at[node] = #seq
			local before = seq[#seq - 1] and seq[#seq - 1].spot or from
			for _, world in ipairs(node.spots) do if Cost(before, world) < Cost(before, node.spot) then node.spot = world end end
		else
			new[#new + 1] = node
		end
	end
	table.sort(new, function(a, b) return a.index < b.index end) -- (what a node needs was made before it)
	for _, node in ipairs(new) do
		ns.Breathe()
		local where, spot = Best(node)
		node.spot = spot
		table.insert(seq, where, node)
		Index()
	end
	-- then better it until nothing helps
	for _ = 1, 12 do
		local better = false
		-- one step to a better moment
		for _, node in ipairs(nodes) do
			if node ~= fixed then
				ns.Breathe()
				local i = at[node]
				local a, b = i == 1 and from or seq[i - 1].spot, seq[i + 1] and seq[i + 1].spot
				local now = Cost(a, node.spot) + (b and Cost(node.spot, b) - Cost(a, b) or 0)
				table.remove(seq, i)
				at[node] = nil
				Index()
				local where, spot, cost = Best(node)
				if cost < now - 1 then
					better, node.spot = true, spot
					table.insert(seq, where, node)
				else
					table.insert(seq, i, node)
				end
				Index()
			end
		end
		-- a few steps together: a place with several things to do
		for size = 2, 5 do
			local i = fixed and seq[1] == fixed and 2 or 1
			while i + size - 1 <= #seq do
				ns.Breathe()
				local last = i + size - 1
				local a, b = i == 1 and from or seq[i - 1].spot, seq[last + 1] and seq[last + 1].spot
				local head, tail = seq[i].spot, seq[last].spot
				local now = Cost(a, head) + (b and Cost(tail, b) - Cost(a, b) or 0)
				local low, high = fixed and seq[1] == fixed and 2 or 1, #seq + 1
				for k = i, last do
					for _, need in ipairs(seq[k].after) do if at[need] and at[need] < i and at[need] >= low then low = at[need] + 1 end end
					for _, other in ipairs(seq[k].before) do if at[other] and at[other] > last and at[other] < high then high = at[other] end end
				end
				local best, where
				for k = low, high do
					if k < i or k > last + 1 then
						local p, q = k == 1 and from or seq[k - 1].spot, seq[k] and seq[k].spot
						local cost = Cost(p, head) + (q and Cost(tail, q) - Cost(p, q) or 0)
						if not best or cost < best then best, where = cost, k end
					end
				end
				if best and best < now - 1 then
					better = true
					local block = {}
					for k = 1, size do block[k] = table.remove(seq, i) end
					if where > last then where = where - size end
					for k = 1, size do table.insert(seq, where + k - 1, block[k]) end
					Index()
				end
				i = i + 1
			end
		end
		-- a stretch the other way round, when nothing in it depends on the rest of it
		for i = fixed and seq[1] == fixed and 2 or 1, #seq - 1 do
			ns.Breathe()
			local a = i == 1 and from or seq[i - 1].spot
			for j = i + 1, #seq do
				local free = true
				for _, need in ipairs(seq[j].after) do if at[need] and at[need] >= i then free = false break end end
				if not free then break end
				local b = seq[j + 1] and seq[j + 1].spot
				local saved = Cost(a, seq[i].spot) + (b and Cost(seq[j].spot, b) or 0) - Cost(a, seq[j].spot) - (b and Cost(seq[i].spot, b) or 0)
				if saved > 1 then
					local low, high = i, j
					while low < high do
						seq[low], seq[high] = seq[high], seq[low]
						low, high = low + 1, high - 1
					end
					Index()
					better = true
					break
				end
			end
		end
		if not better then break end
	end
	local yards, here = 0, from
	for _, node in ipairs(seq) do yards, here = yards + Cost(here, node.spot), node.spot end
	return seq, yards
end
-- The shortest of a few. The last plan stays unless another one is clearly shorter: the route shouldn't jump around.
local STEADY = 0.97
local function BestWalk(nodes, from, fixed)
	local best, shortest = nil, nil
	if next(planRank) then best, shortest = Walk1(nodes, from, fixed, "last") end
	for _, begin in ipairs({ "near", "fit" }) do
		local seq, yards = Walk1(nodes, from, fixed, begin)
		if not best or yards < shortest * (next(planRank) and STEADY or 1) then best, shortest = seq, yards end
	end
	return best
end

-- Nobody walks back for what they left behind, so an area is cleared before going to the next: everything that can be
-- done there, also what opens on the way, and handing it in. "nodes" is the shortest walk through the whole zone: it
-- says where to go next when an area is empty.
local ERRAND, BESIDE, NEARER = 700, 200, 250 -- yards
local TRIPS = { 700, 400, 1000 } -- how far a side trip may go. Which is best differs per zone, so a route is made with each
local SHORTER = 0.95 -- and another one than last time has to be clearly shorter
local trip -- which one it was, and whether it was planned on foot
local clearing, before -- the area we are in the middle of, and the one before it
function E.ForgetPlan() planRank, clearing, before, trip = {}, nil, nil, nil end
local function AreaByArea(report, nodes, from, fixed)
	local placed, seq, here = {}, {}, from
	for _, node in ipairs(nodes) do
		-- (where most of it is: one enemy across the line doesn't make it something of that area)
		local count, most = {}, 0
		for _, world in ipairs(node.spots) do
			local area = Q.Area(report.place, world)
			count[area] = (count[area] or 0) + 1
			most = math.max(most, count[area])
		end
		node.areas, node.leads = {}, nil
		for area, number in pairs(count) do if number * 2 >= most then node.areas[area] = true end end
	end
	-- what waits for something on the side can't be what that waits for
	local follows, changed = {}, true
	while changed do
		changed = false
		for _, node in ipairs(nodes) do
			for _, need in ipairs(not follows[node] and node.after or {}) do
				if need.side or follows[need] then follows[node], changed = true, true break end
			end
		end
	end
	for _, node in ipairs(nodes) do
		if node.side then
			ns.Breathe()
			local ground, count, total = Ground(node.side), {}, 0
			node.field, node.waits = {}, {}
			for _, point in ipairs(node.side) do
				local world = PlaceOf(point[1]) == report.place.id and E.World(point)
				if world and world[1] == from[1] then
					local area = Q.Area(report.place, world)
					node.field[#node.field + 1] = world
					count[area], total = (count[area] or 0) + 1, total + 1
				end
			end
			for area, number in pairs(count) do if number >= total * 0.05 then node.areas[area] = true end end
			for _, other in ipairs(nodes) do
				local near = not other.side and not follows[other] and not (other.stop and other.stop.lead.around)
				if near then
					near = false
					for _, world in ipairs(other.spots) do near = near or OnGround(ground, world) end
				end
				if near then node.waits[#node.waits + 1] = other end
			end
		end
	end
	local function Held(node, inside)
		for _, other in ipairs(node.waits or {}) do if not placed[other] and not (inside and inside[other]) then return true end end
		return false
	end
	-- objectives of a quest that is handed in elsewhere: where to
	for _, node in ipairs(nodes) do
		for _, need in ipairs(node.after) do
			if (need.tags[1] or ""):sub(1, 1) == "o" then
				need.leads = need.leads or {}
				for area in pairs(node.areas) do need.leads[area] = true end
			end
		end
	end
	-- what can be done in an area without leaving it. First what belongs to it; quests of another place, or that nobody
	-- has a spot for, and what they lead to, come last
	local function Doable(area)
		local list, inside, late = {}, {}, {}
		local more = true
		while more do
			more = false
			for _, node in ipairs(nodes) do
				if not placed[node] and not inside[node] and node.areas[area] then
					local free, after = not Held(node, inside), node.side and true or node.stop and node.stop.lead.around or node.leads and not node.leads[area] or false
					for _, need in ipairs(node.after) do
						free = free and (placed[need] or inside[need])
						after = after or late[need]
					end
					if free then
						inside[node], late[node], more = true, after, true
						list[#list + 1] = node
					end
				end
			end
		end
		return list, late
	end
	local function Clear(area)
		local list, late = Doable(area)
		for _, wanted in ipairs({ false, true }) do
			ns.Breathe()
			local part, copyOf, first = {}, {}, nil
			for _, node in ipairs(list) do
				if (late[node] or false) == wanted then
					local copy = { tags = node.tags, stop = node.stop, comes = node.comes, spots = {}, after = {} }
					for _, world in ipairs(node.field or node.spots) do
						if #copy.spots < MAX_SPOTS and Q.Area(report.place, world) == area then copy.spots[#copy.spots + 1] = world end
					end
					copy.spot = copy.spots[1]
					for _, need in ipairs(node.after) do copy.after[#copy.after + 1] = copyOf[need] end
					copyOf[node] = copy
					part[#part + 1] = copy
					if node == fixed then first = copy end
				end
			end
			if #part > 0 then
				for _, copy in ipairs(BestWalk(part, here, first)) do
					seq[#seq + 1] = copy
					here = copy.spot
				end
			end
		end
		for _, node in ipairs(list) do placed[node] = true end
		return #list > 0
	end
	-- a quest that sends you a little way out and back here still belongs to this area
	local function Errands(area)
		local needed, list = {}, {}
		local function Need(node)
			for _, need in ipairs(node.after) do
				if not placed[need] and not needed[need] then
					needed[need] = true
					Need(need)
				end
			end
		end
		for _, node in ipairs(nodes) do if not placed[node] and node.areas[area] then Need(node) end end
		-- (one trip for all there is to do for it in the same direction)
		local trips = {}
		for _, node in ipairs(nodes) do
			local free = needed[node] and not node.areas[area] and not Held(node)
			for _, need in ipairs(free and node.after or {}) do free = free and placed[need] end
			if free then
				list[#list + 1] = node
				for _, center in ipairs(Areas(report.place)) do
					for _, world in ipairs(center.id == area and node.spots or {}) do
						if Gap(center.world, world) <= ERRAND then trips[Q.Area(report.place, world)] = true end
					end
				end
			end
		end
		for i = #list, 1, -1 do
			local along = false
			for there in pairs(list[i].areas) do along = along or trips[there] end
			if not along then table.remove(list, i) end
		end
		-- and on such a trip what lies next to the way: a rare, a spot to explore, a quest you have. (no new quests: they
		-- belong to the next area)
		for i = 1, #list do
			for _, node in ipairs(nodes) do
				local lead = node.stop and node.stop.lead
				local free = lead and not node.side and not placed[node] and not needed[node] and not node.areas[area] and not lead.around
					and (lead.status == "active" or lead.status == "turnin" or lead.kind ~= "quest" and not lead.viaQuest)
				for _, need in ipairs(free and node.after or {}) do free = free and placed[need] end
				for _, world in ipairs(free and node.spots or {}) do
					if not needed[node] and Gap(world, list[i].spot) <= BESIDE then
						needed[node] = true
						list[#list + 1] = node
					end
				end
			end
		end
		return list
	end
	local function Run(list)
		local part, first = {}, nil
		for _, node in ipairs(list) do
			local copy = { tags = node.tags, stop = node.stop, comes = node.comes, spots = node.spots, spot = node.spot, after = {} }
			part[#part + 1] = copy
			placed[node] = true
			if node == fixed then first = copy end
		end
		for _, copy in ipairs(BestWalk(part, here, first)) do
			seq[#seq + 1] = copy
			here = copy.spot
		end
	end
	local function Closest(list)
		local closest = math.huge
		for _, node in ipairs(list) do for _, world in ipairs(node.spots) do closest = math.min(closest, Cost(from, world)) end end
		return closest
	end
	-- where to begin: where we were busy. An area we just emptied and are still in goes first when something opened there
	-- (across the border you are in none of them)
	local map = ns.Num(C_Map.GetBestMapForUnit("player"))
	local at = (not map or PlaceOf(map) == report.place.id) and Q.Area(report.place, from) or -1
	-- how much an area calls: something to hand in, a quest you are on, anything else; and how far its closest one is
	local function Call(area)
		if not area then return 0, math.huge end
		local list, call = Doable(area), 0
		for _, node in ipairs(list) do
			for _, thing in ipairs(node.stop and node.stop.things or {}) do
				call = math.max(call, thing.status == "turnin" and 3 or thing.status == "active" and 2 or 1)
			end
		end
		return call, Closest(list)
	end
	local start
	local call, distance = Call(at)
	local errands = clearing and #Errands(clearing) > 0
	local old, far = Call(clearing)
	if errands then old = math.max(old, 2) end
	if clearing == at or (call == 0 and not errands and old == 0) then start = (call > 0 or errands) and at or nil
	elseif call == 0 then start = clearing
	elseif old == 0 or at == before then start = at
	-- out on a trip for the area we were busy with: only something to hand in here comes first
	elseif errands then start = call == 3 and old < 3 and at or clearing
	-- where you are goes first: no walking away from what is right here
	else start = (call > old or call == old and distance < far - NEARER) and at or clearing end
	ns.char.lastRoute = { areas = #Areas(report.place), at = at, was = clearing, start = start, call = call, old = old, errands = errands or nil, x = math.floor(from[3]), y = math.floor(from[2]) }
	local begun, length
	while #seq < #nodes do
		if start then
			begun = begun or start
			local errands = Errands(start)
			-- already on the way for one: the others out there first, then back with all of them
			if #seq == 0 and #errands > 0 and at ~= start and Closest(errands) < Closest((Doable(start))) then Run(errands) end
			Clear(start)
			errands = Errands(start)
			while #errands > 0 do
				Run(errands)
				Clear(start)
				errands = Errands(start)
			end
		end
		-- then where the walk through the whole zone goes next
		start = nil
		for _, node in ipairs(nodes) do
			local free = not placed[node] and not Held(node)
			for _, need in ipairs(free and node.after or {}) do free = free and placed[need] end
			if free then
				-- (the area it belongs to, which needn't be where its closest spot is)
				start = Q.Area(report.place, node.spot)
				local least
				for _, world in ipairs(node.field or {}) do
					local area, distance = Q.Area(report.place, world), Gap(here, world)
					if node.areas[area] and (not least or distance < least) then start, least = area, distance end
				end
				if not node.areas[start] then start = next(node.areas) end
				break
			end
		end
		-- nothing left, or no way on: never go round in circles
		if not start or #seq == length then break end
		length = #seq
	end
	for i = 1, math.min(6, #seq) do ns.char.lastRoute[i] = seq[i].tags[1] end
	if begun and begun ~= clearing then clearing, before = begun, clearing end
	return seq
end

-- Looking ahead is never perfect: with the real distances a plan is usually shorter, but not always. So it is made with
-- them and in straight lines, with each length of trip, and the one that is the least walking wins
-- (quick: only the kind it was last time, so the arrow never waits for this)
-- The last plan without what is done, and with what is new fitted in. What was shown as next stays next
local function KeptOrder(report, nodes, from, fixed, home, early, here)
	if not next(planRank) then return nil end
	local known, new, seq, placed, front = {}, {}, {}, {}, 0
	for index, node in ipairs(nodes) do
		node.index, node.rank = index, nil
		for _, tag in ipairs(node.tags) do
			local rank = planRank[tag]
			if rank and (not node.rank or rank < node.rank) then node.rank = rank end
		end
		if node == fixed then node.rank = 0 end
		if node.rank and not (early and early[node.tags]) then known[#known + 1] = node else new[#new + 1] = node end
	end
	if #known == 0 then return nil end
	-- (what is left to do here comes before all the rest)
	for _, node in ipairs(known) do
		if here and here[node.tags] then front = front + 1 elseif here and node ~= fixed then node.rank = node.rank + #nodes * 10 end
	end
	table.sort(known, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.index < b.index end)
	local isNew = {}
	for _, node in ipairs(new) do isNew[node] = true end
	local function Copy(node) return { tags = node.tags, stop = node.stop, comes = node.comes, spots = node.spots, spot = node.spot, node = node } end
	-- (nothing goes before what it needs)
	local waiting = known
	while #waiting > 0 do
		ns.Breathe()
		local later = {}
		for _, node in ipairs(waiting) do
			local free = true
			for _, need in ipairs(node.after) do free = free and (placed[need] or isNew[need]) end
			if free or node == fixed then
				placed[node] = true
				seq[#seq + 1] = Copy(node)
			else later[#later + 1] = node end
		end
		if #later == #waiting then return nil end
		waiting = later
	end
	-- each at the spot that lies best on the way
	local function Settle()
		for _ = 1, 2 do
			local here = from
			for index, copy in ipairs(seq) do
				local following, best, least = seq[index + 1], nil, nil
				for _, world in ipairs(copy.spots) do
					local yards = Cost(here, world) + (following and Cost(world, following.spot) or 0)
					if not least or yards < least then best, least = world, yards end
				end
				copy.spot = best
				here = best
			end
		end
	end
	Settle()
	-- what is new: while you are in its area, otherwise where it is the smallest detour. What is right here goes first
	for _, node in ipairs(new) do
		node.near = false
		for _, world in ipairs(node.spots) do node.near = node.near or Q.Area(report.place, world) == home end
	end
	table.sort(new, function(a, b) if a.near ~= b.near then return a.near end return a.index < b.index end)
	while #new > 0 do
		local later = {}
		for _, node in ipairs(new) do
			ns.Breathe()
			local free, low, high, at = true, fixed and 2 or 1, #seq + 1, {}
			for index, copy in ipairs(seq) do at[copy.node] = index end
			for _, need in ipairs(node.after) do
				if at[need] then low = math.max(low, at[need] + 1) else free = false end
			end
			for index, copy in ipairs(seq) do
				for _, need in ipairs(copy.node.after) do if need == node then high = math.min(high, index) end end
			end
			if free then
				local best, where, spot
				local now = early and early[node.tags] and home
				if now then
					front = front + 1
					high = math.max(low, math.min(high, front))
				end
				local function Try(inside)
					local busy = false
					for index = math.min(low, high), high do
						local a, b = index == 1 and from or seq[index - 1].spot, seq[index] and seq[index].spot
						local area = inside and Q.Area(report.place, a)
						local any = false
						for _, world in ipairs(not (inside and now and area ~= now) and node.spots or {}) do
							if not inside or Q.Area(report.place, world) == area then
								any = true
								local extra = Cost(a, world) + (b and Cost(world, b) - Cost(a, b) or 0)
								if not best or extra < best then best, where, spot = extra, index, world end
							end
						end
						if any then busy = true elseif busy then return end
					end
				end
				Try(true)
				if not best then
					-- (elsewhere: not before what is left to do here)
					local first = low
					while seq[first] and first < high and Q.Area(report.place, seq[first].spot) == home do first = first + 1 end
					low = first
					Try(false)
				end
				local copy = Copy(node)
				copy.spot = spot
				table.insert(seq, where, copy)
			else later[#later + 1] = node end
		end
		if #later == #new then return nil end
		new = later
	end
	Settle()
	return seq
end
local function ShortestOf(report, nodes, from, fixed, quick)
	local was, last, real, longer = clearing, before, walked, detour
	local best, least, at, old, chosen, told
	local plans = {}
	for _, foot in ipairs(real and { true, false } or { false }) do
		for _, length in ipairs(TRIPS) do
			local plan = { foot = foot, length = length }
			-- (the kind it was last time comes first)
			if trip and trip.foot == foot and trip.length == length then table.insert(plans, 1, plan) else plans[#plans + 1] = plan end
		end
	end
	local enough = trip and SHORTER or 1
	local whole = {}
	for index, plan in ipairs(plans) do
		-- (something happened: that goes first, comparing can be done again later)
		if index > 1 and (quick or E.hurry) then break end
		clearing, before, ERRAND = was, last, plan.length
		if plan.foot then walked, detour = real, longer else walked, detour = nil, 1 end
		whole[plan.foot] = whole[plan.foot] or BestWalk(nodes, from, fixed)
		local seq = AreaByArea(report, whole[plan.foot], from, fixed)
		walked, detour = real, longer
		local yards, here = 0, from
		for _, node in ipairs(seq) do yards, here = yards + Cost(here, node.spot), node.spot end
		if not best or #seq > #best or #seq == #best and yards < least * (chosen == plans[1] and enough or 1) then
			best, least, at, old, chosen, told = seq, yards, clearing, before, plan, ns.char.lastRoute
		end
	end
	-- the order you were shown stays, unless the new one is really shorter
	-- (in another area than you were sent to: then what is right there may go first)
	local kept = trip and KeptOrder(report, nodes, from, fixed, told.at)
	-- an area is cleared before you leave it: what can be done here now, but was meant for later, comes forward
	local early, left, here = nil, {}, {}
	for index, node in ipairs(kept or {}) do
		if Q.Area(report.place, node.spot) ~= told.at then
			for later = index, #kept do left[kept[later].tags] = true end
			break
		end
	end
	for _, node in ipairs(kept and best or {}) do
		if Q.Area(report.place, node.spot) ~= told.at then break end
		here[node.tags] = true
		if left[node.tags] then
			early = early or {}
			early[node.tags] = true
		end
	end
	if early then kept = KeptOrder(report, nodes, from, fixed, told.at, early, here) end
	if kept and #kept == #nodes and #kept > 0 then
		local yards, here = 0, from
		for _, node in ipairs(kept) do yards, here = yards + Cost(here, node.spot), node.spot end
		local function Begin(seq) return seq[1] and Q.Area(report.place, seq[1].spot) end
		local strayed = told.at ~= was and told.at ~= Begin(kept) and Begin(best) == told.at
		if not strayed and least >= yards then
			best, least = kept, yards
			local area = Begin(kept)
			if area ~= was then at, old = area, was else at, old = was, last end
			told.kept = true
		end
	end
	clearing, before, trip, ns.char.lastRoute = at, old, chosen, told
	told.trip, told.yards, told.foot = chosen.length, math.floor(least), real and chosen.foot or nil
	return best
end

-- A moment after a step is done: look whether another route has become shorter
local QUIET = 4 -- seconds
function E.CompareSoon()
	ns.Debounce("compare", QUIET, function()
		if not (E.OnTour() or E.Tour()) then return end
		E.compare = true
		ns.Changed(0)
	end)
end
function E.Route(report, stops, from, first)
	local open, route, rest = {}, {}, {}
	for _, stop in ipairs(stops) do
		stop.routed = nil
		if stop.distance and (Q.wide or not stop.away) and not ns.session.skipped[stop.key] then open[#open + 1] = stop else rest[#rest + 1] = stop end
	end
	-- a quest against the clock goes first, whatever the shortest walk is
	local hurry = {}
	for _, stop in ipairs(stops) do if stop.timed and stop.distance and not ns.session.skipped[stop.key] then hurry[#hurry + 1] = stop end end
	table.sort(hurry, function(a, b) if a.timed ~= b.timed then return a.timed < b.timed end return a.key < b.key end)
	if hurry[1] then first = hurry[1].key end
	local nodes, fixed = PlanNodes(report, open, from), nil
	for _, node in ipairs(nodes) do if first and node.stop and node.stop.key == first then fixed = node end end
	-- how far it really is on foot, as far as that is known
	walked, detour = nil, 1
	if ns.Path then walked, detour = ns.Path.Known(from) end
	local quick = trip ~= nil and not E.compare
	local seq = ShortestOf(report, nodes, from, fixed, quick)
	if quick or E.hurry then E.CompareSoon() else E.compare = false end
	if ns.Path then
		local spots = {}
		for _, node in ipairs(seq) do spots[#spots + 1] = node.spot end
		for _, node in ipairs(nodes) do for _, world in ipairs(node.spots) do spots[#spots + 1] = world end end
		-- (only around here: the way between zones is too long to measure)
		if Q.wide then
			local near = {}
			for _, world in ipairs(spots) do if world.zone == from.zone then near[#near + 1] = world end end
			spots = near
		end
		ns.Path.Learn(spots)
	end
	planRank = {}
	local coming, at = {}, ""
	for index, node in ipairs(seq) do
		for _, tag in ipairs(node.tags) do planRank[tag] = planRank[tag] or index end
		if node.stop then
			node.stop.routed = true
			route[#route + 1] = node.stop
			at = node.stop.key
		elseif node.comes then
			coming[at] = coming[at] or {}
			table.insert(coming[at], node.comes)
		end
	end
	E.coming = coming
	-- (a step whose position belongs to another map of this zone still counts)
	for _, stop in ipairs(open) do if not stop.routed then stop.routed = true route[#route + 1] = stop end end
	for _, stop in ipairs(rest) do route[#route + 1] = stop end
	for i = #hurry, 1, -1 do
		for index, stop in ipairs(route) do if stop == hurry[i] then table.remove(route, index) break end end
		hurry[i].routed = true
		table.insert(route, 1, hurry[i])
	end
	Number(route)
	return route
end

-- Whether the quest log has no room for another one, by the game's own limit
function E.Now.LogFull()
	local ok, most = pcall(function() return C_QuestLog.GetMaxNumQuestsCanAccept() end)
	local read, _, quests = pcall(function() return C_QuestLog.GetNumQuestLogEntries() end)
	most, quests = ok and ns.Num(most), read and ns.Num(quests)
	return most and quests and most > 0 and quests >= most or false
end
-- Whether a step takes up a place in the quest log
function E.Now.TakesPlace(thing)
	local quest = thing.viaQuest or thing.o.key == "questID" and thing.o
	return quest and thing.status == "ready" and not OnQuest(quest.questID) and not (thing.fetch or thing.bring or thing.visit or thing.run) or false
end
-- The quest log in short: which quests and what is finished, and how far each objective is
function E.QuestLog()
	local quests, counts = {}, {}
	if not (C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo) then return "", "" end
	for index = 1, (C_QuestLog.GetNumQuestLogEntries()) or 0 do
		local info = C_QuestLog.GetInfo(index)
		local id = info and not info.isHeader and ns.Num(info.questID)
		if id and id > 0 then
			quests[#quests + 1] = id .. (ReadyToTurnIn(id) and "!" or Failed(id) and "x" or "") .. (E.TimeLeft(id) and "@" or "")
			local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, id)
			for number, objective in ipairs(ok and type(objectives) == "table" and objectives or {}) do
				if objective.finished then quests[#quests + 1] = "+" .. number end
				counts[#counts + 1] = id .. ":" .. (ns.Num(objective.numFulfilled) or ns.Text(objective.text) or "")
			end
		end
	end
	return table.concat(quests, " "), table.concat(counts, " ")
end

-- Finished quests in the log which belong to other zones still deserve a stop, and so does one against the clock
local function AddFinishedQuests(report, timedOnly)
	if not (C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo) then return end
	local listed = {}
	for _, thing in ipairs(report.things) do listed[thing.key] = true end
	for index = 1, (C_QuestLog.GetNumQuestLogEntries()) or 0 do
		local info = C_QuestLog.GetInfo(index)
		local id = info and not info.isHeader and ns.Num(info.questID)
		if id and id > 0 and not listed["questID:" .. id] and (not timedOnly and ReadyToTurnIn(id) or not report.place.instance and E.TimeLeft(id)) then
			local quest = FindQuest(id)
			if quest and quest.key == "questID" then
				local ok, thing = pcall(E.Describe, quest)
				if ok then thing.elsewhere = true report.things[#report.things + 1] = thing end
			end
		end
	end
end

---------------------------------------------------------------------------
-- State the UI shows
---------------------------------------------------------------------------
E.reports = {}  -- [place id] = scan, for places that were opened
E.counts = nil  -- list of E.Count results
E.countsStale = true
E.overall = nil -- E.Count of everything in ATT, wherever it comes from; each Thing once

-- "31.4%" of what this character can get
function E.Percent(count, goal)
	local have, total = E.Progress(count, goal)
	if total <= 0 or have >= total then return "100%" end
	return ("%.1f%%"):format(math.floor(have / total * 1000) / 10) -- never rounded up to 100
end
function E.Forget()
	E.ForgetChosen()
	E.countsStale = true
	E.reports = {}
	E.ForgetHidden()
end

-- Everything hidden on this character, from any zone, latest first. Only the keys are saved, so ATT is asked again.
local hiddenCache = {}
function E.ForgetHidden() hiddenCache = {} end
function E.HiddenCount()
	local count = 0
	for _ in pairs(ns.char.hidden or {}) do count = count + 1 end
	return count
end
local function FindHidden(key)
	local field, id = key:match("^(%a+):(.+)$")
	id = tonumber(id) or id
	local best
	local found = field and (ns.att.SearchForObject(field, id, field == "sourceID" and "field" or "key", true)) or {}
	for index, o in ipairs(found) do
		if index > 10 then break end
		local ok, thing = pcall(E.Describe, o)
		if ok and (not best or E.STATUS[thing.status].order < E.STATUS[best.status].order) then best = thing end
	end
	if best then best.key = key end
	return best
end
function E.HiddenThings()
	local things = {}
	for key in pairs(ns.char.hidden or {}) do
		if hiddenCache[key] == nil then
			local ok, thing = pcall(FindHidden, key)
			hiddenCache[key] = ok and thing or false
		end
		-- one that ATT no longer knows can still be brought back
		things[#things + 1] = hiddenCache[key]
			or { key = key, kind = "other", status = "unknown", o = { key = "none", name = "No longer in ATT (" .. key .. ")" } }
	end
	-- (older versions saved "true" instead of the time)
	local function When(thing) return tonumber(ns.char.hidden[thing.key]) or 0 end
	table.sort(things, function(a, b)
		if When(a) ~= When(b) then return When(a) > When(b) end
		return a.key < b.key
	end)
	return things
end

local function Skipped(stop) return ns.session.skipped[stop.key] end
---------------------------------------------------------------------------
-- The route through one zone. It belongs to that zone until it is done or stopped, also while crossing a border.
---------------------------------------------------------------------------
E.tourStops = nil -- the steps of that zone, in walking order
-- The zone, unless we are in a dungeon: then its steps come first
function E.Tour() return not (E.here and E.here.place.instance) and ns.char.tour or nil end
-- Whether what we look at here is in walking order
function E.OnTour() return E.here and ns.char.tour and ns.char.tour.id == E.here.place.id or false end
-- Only what has a place: the rest stays in the list
local function TourSteps(skippedToo)
	local steps = {}
	for _, stop in ipairs(E.tourStops or {}) do
		if (stop.points or stop.shop) and (skippedToo or not Skipped(stop)) then steps[#steps + 1] = stop end
	end
	return steps
end
local errand = { out = {} } -- steps of one zone while you are in another, see below
function E.TourLeft() return #TourSteps() end
function E.StartTour(place)
	ns.char.tour = { id = place.id, map = place.map, name = place.name }
	errand.begun = E.here and E.here.place.id or nil
	E.tourStops, E.tourEmpty = nil, nil
	E.ForgetPlan()
	E.target, E.pinned = nil, false
	ns.db.arrow = true
	ns.Changed(0)
end
function E.StopTour()
	ns.char.tour, E.tourStops = nil, nil
	if not E.pinned then E.target = nil end
	ns.Changed(0)
end
---------------------------------------------------------------------------
-- An errand: without a route the steps are those of the zone you are in. But when one of them leads you to another
-- zone, they stay those of the first zone, until you are back there, choose this zone instead, or go somewhere else.
---------------------------------------------------------------------------
-- (one table: the game allows a file only so many names)
-- stops, report: of the zone you came from. known: whether your step was looked up again after a /reload.
-- last = { place, stops }: the zone before this one. out: how far your step was when it became your step
E.riding = nil -- the step you were last led to by a flight, a boat or your Hearthstone
function E.Home()
	local home = ns.char.home
	return home and not ns.char.tour and E.here and not E.here.place.instance and E.here.place.id ~= home.id and home or nil
end
function E.HomeReport() return E.Home() and errand.report or nil end
function errand.Steps()
	local steps = {}
	for _, stop in ipairs(errand.stops or {}) do if not Skipped(stop) then steps[#steps + 1] = stop end end
	return steps
end
function errand.Drop()
	ns.char.home, errand.stops, errand.report, errand.empty = nil, nil, nil, nil
end
function errand.SetOut()
	local target = E.target
	if (target and target.key) ~= errand.out.key then errand.out = { key = target and target.key, distance = target and target.distance } end
end
-- Whether you went somewhere else than where your step leads. Not every way there is straight
function errand.Strayed(place, me)
	local target = E.target
	-- (what was only close by where you were: leaving it behind is on the way home)
	if target and target.joined then return false end
	if not (target and target.point) or PlaceOf(target.point[1]) == place.id then return false end
	local distance = E.Distance(me, target.point)
	local was = errand.out.key == target.key and errand.out.distance or target.distance
	if not was then return false end
	return not distance or distance > was * 1.5 + 300
end
-- The zone the steps are of while you are in this one, if that is another one. The second: whether you just came back
function errand.For(place, me)
	local home = ns.char.home
	if home then
		if home.id == place.id then errand.Drop() return nil, true end
		if errand.last and errand.last.place.id ~= place.id and errand.Strayed(place, me) then errand.Drop() return nil end
		return home
	end
	if not (errand.last and errand.last.place.id ~= place.id and E.target and ns.db.arrow) then return nil end
	for _, stop in ipairs(errand.last.stops) do
		if stop.key == E.target.key then
			-- (or it is in that zone after all, but the flight or boat to it goes by here)
			if not (stop.away or E.riding == stop.key) or errand.Strayed(place, me) then return nil end
			local from = errand.last.place
			ns.char.home = { id = from.id, map = from.map, name = from.name, key = stop.key }
			return ns.char.home
		end
	end
end
-- What is in the zone you are in goes first here too, then what is closest
function errand.Sort(id)
	for _, stop in ipairs(errand.stops) do
		stop.score = Score(stop) - (stop.away and stop.point and PlaceOf(stop.point[1]) == id and 100000 or 0)
		-- (what you came for stays on top)
		if ns.char.home and stop.key == ns.char.home.key and not stop.timed then stop.score = -AGAINST_CLOCK / 2 end
	end
	table.sort(errand.stops, ByScore)
end
-- You are in another zone than the one your steps are of. What there is to do right where you are goes first: you are here
-- now, and would have to come back for it. It is what the boxes show, so those and the order of your steps say the same.
-- Only a zone you ride through without stopping doesn't hold you up: you are "here" with a step to do here, when you log in
-- here, or as soon as you stand still or land. What counts as right there is the whole place you stopped at, like a camp or
-- a village: somebody on the other side of it is no further away than that.
errand.STOPPED = 4 -- seconds: longer than looking around for a moment
errand.areas = {} -- the places in this zone where you stopped
function errand.Area() return E.here and E.AreaOf(E.here.place, E.PlayerWorld()) end
function errand.Watch(id)
	if errand.watching then return end
	errand.watching = true
	local still, flew = 0, false
	local function Look()
		if not (E.here and E.here.place.id == id and (E.Tour() or E.Home())) then errand.watching = nil return end
		local ok, speed = pcall(function() return GetUnitSpeed("player") end)
		local flies = UnitOnTaxi and UnitOnTaxi("player")
		still = ok and ns.Num(speed) == 0 and not flies and still + 1 or 0
		if still >= errand.STOPPED or flew and not flies then
			local area = errand.Area()
			if errand.begun ~= id or area and not errand.areas[area] then
				errand.begun = id
				if area then errand.areas[area] = true end
				ns.Changed(0)
			end
		end
		flew = flies
		C_Timer.After(1, Look)
	end
	C_Timer.After(1, Look)
end
-- While your steps are those of one zone and you are in another, you are not there to do that other zone. Which steps are
-- your own, or nil when you are where your steps are.
function errand.Only()
	local tour, here = E.Tour(), E.here and E.here.place
	local own, list = tour or E.Home(), tour and E.tourStops or not tour and errand.stops
	if not (own and list and here) or here.instance or here.id == own.id then return nil end
	if errand.only and errand.only.of == list then return errand.only.keys end
	local keys = {}
	for _, stop in ipairs(list) do if not stop.joined then keys[stop.key] = true end end
	errand.only = { of = list, keys = keys }
	return keys
end
-- What you can take along there: done as soon as you are at it, like a recipe, an appearance to buy or a flight path. A
-- quest is the start of more, and so is something to fight for: those wait until it is the turn of that zone. (Handing
-- over what you have with you is done on the spot too.)
local function OnTheWay(thing)
	if thing.bring then return true end
	return not (thing.kind == "quest" or thing.viaQuest or thing.o.key == "questID" or thing.verb == "Defeat")
end
-- The step with only that, or nil. Somebody can have a recipe for you and a quest.
function errand.Grab(stop)
	if stop.shop then return stop end
	local things, lead = {}, nil
	for _, thing in ipairs(stop.things) do
		if OnTheWay(thing) then
			things[#things + 1] = thing
			if thing == stop.lead or not lead then lead = thing end
		end
	end
	if #things == #stop.things then return stop end
	if not lead then return nil end
	local grab = stop.grab
	if not grab then
		grab = setmetatable({}, { __index = stop })
		stop.grab = grab
	end
	grab.things, grab.lead, grab.unlocks = things, lead, 0
	grab.point, grab.distance = stop.point, stop.distance
	return grab
end
function errand.Join()
	local tour, here = E.Tour(), E.here and E.here.place
	local own, list = tour or E.Home(), tour and E.tourStops or not tour and errand.stops
	if not (own and list and here) or here.instance or here.id == own.id then
		errand.came, errand.near, errand.areas = nil, nil, {}
		if here and (list or not own) then errand.loaded = true end
		if not (own and here and here.id ~= own.id) then errand.begun = nil end
		return
	end
	if errand.came ~= here.id then errand.came, errand.near = nil, nil end
	if errand.of ~= here.id then errand.of, errand.areas = here.id, {} end
	if errand.begun ~= here.id then errand.begun = nil end
	errand.Watch(here.id)
	local front, rest, timed, known = {}, {}, {}, {}
	for _, stop in ipairs(list) do
		if stop.joined then stop.joined, stop.routed = nil, nil
		else
			known[stop.key] = true
			local local_ = stop.away and stop.points and stop.point and not Skipped(stop) and PlaceOf(stop.point[1]) == here.id
			table.insert(stop.timed and timed or local_ and front or rest, stop)
		end
	end
	if #front > 0 or errand.begun == here.id or not errand.loaded then errand.came = here.id end
	-- (you logged in here, or your steps begin here)
	if not next(errand.areas) and (errand.begun == here.id or not errand.loaded) then errand.areas[errand.Area() or 0] = true end
	errand.loaded = true
	if not errand.came then return end
	errand.near = errand.near or {}
	for _, stop in ipairs(E.Nearby()) do errand.near[stop.key] = true end
	for _, whole in ipairs(E.stops or {}) do
		if not errand.near[whole.key] and next(errand.areas) and whole.point and not known[whole.key] then
			errand.near[whole.key] = errand.areas[E.AreaOf(here, E.World(whole.point)) or -1]
		end
		local stop = (errand.near[whole.key] or whole.shop) and not known[whole.key] and errand.Grab(whole)
		if stop and not stop.away and (stop.points and stop.point or stop.shop) and not Skipped(stop) then
			stop.joined, stop.routed, stop.foreign = true, true, true
			front[#front + 1] = stop
		end
	end
	if #front == 0 and #rest == #list then return end
	-- from one to the next, beginning with the one you are going to
	local route, at, target = timed, E.PlayerWorld(), E.target and E.target.key
	while #front > 0 do
		local best, least
		for index, stop in ipairs(front) do
			local distance = stop.key == target and -1 or stop.point and E.Distance(at, stop.point) or 1e9
			if not least or distance < least or distance == least and stop.key < front[best].key then best, least = index, distance end
		end
		local stop = table.remove(front, best)
		if not stop.timed then stop.score = -AGAINST_CLOCK / 2 + #route end
		route[#route + 1] = stop
		at = stop.point and E.World(stop.point) or at
	end
	for _, stop in ipairs(rest) do route[#route + 1] = stop end
	if tour then
		E.tourStops = route
		Number(route)
	else errand.stops = route end
end
-- Auctioneers, bankers and mailboxes of a place, from Questie, or where you used one yourself: { { map, x, y, who } }
function Q.Folk(kind, place)
	local folk, ids = QuestieModule("Townsfolk"), nil
	if folk then
		local own = type(folk.factionSpecificTownsfolk) == "table" and folk.factionSpecificTownsfolk[MySide()]
		ids = kind == "Mailbox" and own and own.Mailbox or kind ~= "Mailbox" and type(folk.townsfolk) == "table" and folk.townsfolk[kind]
	end
	local points = {}
	for _, id in ipairs(type(ids) == "table" and ids or {}) do
		if kind == "Mailbox" or not OtherSide(id) then
			for _, point in ipairs(SpawnPoints(kind == "Mailbox" and "o" or "n", id) or {}) do
				if PlaceOf(point[1]) == place.id then points[#points + 1] = { point[1], point[2], point[3], who = kind ~= "Mailbox" and id or nil } end
			end
		end
	end
	if #points == 0 then
		for _, point in pairs(ns.db.usedAt[kind] or {}) do if PlaceOf(point[1]) == place.id then points[#points + 1] = point end end
	end
	return points
end
-- In a city with an auction house: the zone you were in before is looked at again when what was known of it is gone. That
-- happens with every look you collect, and after a reload.
-- The zone you were in before this one: the same just after you arrive and later on
function errand.From(place)
	local last = errand.last and errand.last.place
	if last and last.id ~= place.id then return last end
	return ns.char.before
end
function errand.Before(place)
	local before = place and errand.From(place)
	if not (before and place and not place.instance and ns.db.auction and ns.Auction.City and ns.Auction.City(place.map)) then return end
	if before.id == place.id or E.reports[before.id] and E.reports[before.id].handIns then return end
	local other = E.PlaceForMap(before.map)
	local scan = other and other.id == before.id and not other.instance and E.Scan(other)
	if not scan then return end
	scan.stops = E.Stops(scan, E.PlayerWorld())
	E.reports[before.id] = scan
end
-- Buying, the bank and the mailbox come before handing something over. They are made for the place you are in, for the
-- hand-ins of your route or the zone you came from, and of this place.
function errand.Shop(result)
	local report = result.here
	if not (report and ns.Auction.Steps) or report.place.instance then return end
	local before, reports, seen = errand.From(report.place), {}, {}
	for _, one in ipairs({ report, result.scan or false, result.homeReport or false, before and E.reports[before.id] or false }) do
		if one and not seen[one.place.id] then
			seen[one.place.id] = true
			reports[#reports + 1] = one
		end
	end
	local me, stops = E.PlayerWorld(), report.stops
	local steps, buys = ns.Auction.Steps(reports, report.place, me), {}
	-- (a quest in your log that only wants what you are going to buy: that is the step)
	for _, stop in ipairs(steps) do for _, thing in ipairs(not Skipped(stop) and stop.things or {}) do buys[thing.key] = true end end
	for index = #stops, 1, -1 do
		local lead = stops[index].lead
		if lead.wants and buys[lead.key] then table.remove(stops, index) end
	end
	for _, stop in ipairs(steps) do
		stop.point, stop.distance = E.Nearest(stop.points, me)
		stop.score = Score(stop)
		local at
		if result.tour and result.steps == stops then
			-- on a route: where it is the least extra walking, but never before the step you are already on your way to
			stop.routed = true
			local start, best, where = 1, nil, stop.point and E.World(stop.point)
			while stops[start] and (stops[start].timed or E.target and stops[start].key == E.target.key and stop.key ~= E.target.key) do start = start + 1 end
			local function Far(a, b) return a and b and a[1] == b[1] and math.sqrt((a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2) or 1e5 end
			local last = me
			if start > 1 and stops[start - 1].point then last = E.World(stops[start - 1].point) end
			at = start
			for i = start, #stops + 1 do
				local following = stops[i]
				if stop.key == (E.target and E.target.key) or not where or following and (following.away or not following.point) then break end
				local to = following and E.World(following.point)
				local more = Far(last, where) + (to and Far(where, to) - Far(last, to) or 0)
				if not best or more < best then best, at = more, i end
				last = to or last
			end
		end
		table.insert(stops, at or #stops + 1, stop)
	end
	if result.tour and result.steps == stops then Number(stops) else table.sort(stops, ByScore) end
end
-- Which zones to shop for: the one your steps are of, else the one you came from, and the one you are in
function E.ShopFor()
	local places, own = {}, E.Tour() or E.Home() or ns.char.before
	if own and not (E.here and E.here.place.id == own.id) then places[1] = own end
	if E.here then places[#places + 1] = E.here.place end
	return places
end
function E.ReportOf(place)
	if E.here and E.here.place.id == place.id then return E.here end
	local home = E.Home()
	return home and home.id == place.id and errand.report or E.reports[place.id]
end
-- How much there is to do in this zone itself
function E.AlsoHere()
	local own, count = {}, 0
	for _, stop in ipairs(errand.stops or {}) do own[stop.key] = true end
	for _, stop in ipairs(E.stops or {}) do if not (stop.away or own[stop.key] or Skipped(stop)) then count = count + 1 end end
	return count
end
local function FirstStop()
	if E.Tour() then return TourSteps()[1] end
	if E.Home() then return errand.Steps()[1] end
	for _, stop in ipairs(E.stops or {}) do
		if not Skipped(stop) then return stop end
	end
end
-- Things that could be done here, but are of a kind that is switched off
function E.SwitchedOff(report)
	local count = 0
	for _, thing in ipairs(report.things) do
		if not Wanted(thing.kind) and E.STATUS[thing.status].doable and not E.Hidden(thing) then count = count + 1 end
	end
	return count
end
-- Picks what the arrow points at. A step someone chose stays until it's done. Otherwise it's the best one,
-- and it only changes for something clearly better, so it doesn't jump around while walking.
local CLEARLY_BETTER = 400
local ChooseTarget
function ChooseTarget(samePlace)
	local old, first = E.target, FirstStop()
	local tour, home = E.Tour(), E.Home()
	-- (after a /reload on the way)
	if not old and home and home.key and not errand.known then
		for _, stop in ipairs(errand.Steps()) do if stop.key == home.key then E.target, E.pinned, errand.known = stop, false, true return end end
	end
	errand.known = home ~= nil
	if old then
		local list = E.stops or {}
		if tour or home then
			list = tour and TourSteps() or errand.Steps()
			if E.pinned then for _, stop in ipairs(E.stops or {}) do list[#list + 1] = stop end end
		end
		for _, stop in ipairs(list) do
			if stop.key == old.key and not Skipped(stop) and (E.pinned or samePlace or tour or home) then
				if not E.pinned and first and tour then stop = first
				elseif home and stop.key == home.key and not (first and first.timed) then -- (what you came for)
				elseif not E.pinned and first then
					local handIn = first.lead.status == "turnin" and stop.lead.status ~= "turnin"
					if handIn or first.score < stop.score - CLEARLY_BETTER then stop = first end
				end
				E.target = stop
				return
			end
		end
		if E.pinned then
			-- picked by hand: stays, whatever zone we walk through on the way
			if not E.TargetDone(old) then return end
			if old.seen and E.BeforeRare() then return ChooseTarget(samePlace) end
			-- this step is done: move on to the next one towards what was asked for
			local goal = old.goal
			if goal and not E.Collected(goal.o) and not ns.Auction.Away(goal) and not (goal.o.key == "questID" and Done(goal.o.questID)) then
				local ok, thing = pcall(E.Describe, goal.o)
				if ok and (thing.status == "blocked" or thing.status == "active" or thing.status == "turnin" or thing.points) then
					E.target = E.StopFor(thing)
					return
				end
			end
		end
	end
	E.pinned = false
	E.target = first
	if home then home.key = first and first.away and first.key or nil end
end
-- A rare that was there for a moment: afterwards you go on with what you were doing. True when there was something
local beforeRare
function E.BeforeRare()
	local before = beforeRare
	beforeRare = nil
	E.target, E.pinned = before and before.target, before and before.target and before.pinned or false
	if before and not before.arrow then ns.db.arrow = false end
	return E.target ~= nil
end
function E.BackFromRare()
	E.BeforeRare()
	ChooseTarget(true)
	ns.Fire("TARGET")
end
-- Whether a step picked by hand is over: the Thing is collected, its quest moved on (accepted, finished, handed in), or
-- the item it was about is in your bags now
function E.TargetDone(stop)
	if stop.shop then return true end -- (it is made anew each time: not there any more is done)
	local thing = stop.lead
	local quest = thing.viaQuest or (thing.o.key == "questID" and thing.o) or nil
	if E.Collected(thing.o) then return true end
	if not quest then return ns.Auction.Away(thing) end
	if Done(quest.questID) and not thing.helps or E.QuestStatus(quest) ~= thing.status and not thing.fetch then return true end
	if not (thing.startItem or thing.fetch or thing.bring or thing.use or thing.visit) then return false end
	local now = E.Describe(thing.o)
	return now.startItem ~= thing.startItem or now.use ~= thing.use or now.visit ~= thing.visit or (now.fetch and now.fetch.id) ~= (thing.fetch and thing.fetch.id)
end

-- What was collected since the last look at this zone
local function Finished(old, report)
	local done, account = {}, E.Goal() == "account"
	for _, thing in ipairs(old.things) do
		-- (for the whole account, what another character already had is nothing new)
		if Wanted(thing.kind) and E.Collected(thing.o) and not (account and thing.shared) then done[#done + 1] = thing end
	end
	if #done > 0 then ns.Fire("DONE", done, report) end
end
-- The way past steps outside the zone of the route: one zone at a time, and as short as it gets. first: the step you are
-- going to, it stays the first. The way it was before stays too, unless there is a shorter one.
errand.kept = {} -- { [which] = keys in order }
function errand.Around(stops, start, first, which)
	local seq, lost, ids, world = {}, {}, {}, {}
	for _, stop in ipairs(stops) do
		local spot = stop.point and E.World(stop.point)
		if spot then
			ids[stop], world[stop] = PlaceOf(stop.point[1]), spot
			seq[#seq + 1] = stop
		else lost[#lost + 1] = stop end
	end
	table.sort(seq, function(a, b) return a.key < b.key end)
	table.sort(lost, function(a, b) return a.key < b.key end)
	if start then world[0] = start end
	-- (another continent is further than anything, and so is leaving a zone and coming back to it)
	local function Cost(a, b)
		local one, two = world[a], world[b]
		if not (one and two) then return 0 end
		local far = one[1] ~= two[1] and 1e7 or math.sqrt((one[2] - two[2]) ^ 2 + (one[3] - two[3]) ^ 2)
		return far + (a ~= 0 and ids[a] ~= ids[b] and 1e6 or 0)
	end
	local function Length(list)
		local sum, at = 0, 0
		for _, stop in ipairs(list) do sum, at = sum + Cost(at, stop), stop end
		return sum
	end
	local fixed = 0
	for index, stop in ipairs(seq) do
		if stop.key == first then
			table.remove(seq, index)
			table.insert(seq, 1, stop)
			fixed = 1
			break
		end
	end
	local rank, old = {}, {}
	for index, key in ipairs(errand.kept[which] or {}) do rank[key] = index end
	for index, stop in ipairs(seq) do old[index] = stop end
	table.sort(old, function(a, b)
		if fixed == 1 and (a.key == first) ~= (b.key == first) then return a.key == first end
		if (rank[a.key] or 1e9) ~= (rank[b.key] or 1e9) then return (rank[a.key] or 1e9) < (rank[b.key] or 1e9) end
		return a.key < b.key
	end)
	-- always the closest one, then turn parts around and move them for as long as that makes it shorter
	for index = fixed + 1, #seq do
		local at, best = seq[index - 1] or 0, index
		for other = index + 1, #seq do if Cost(at, seq[other]) < Cost(at, seq[best]) then best = other end end
		seq[index], seq[best] = seq[best], seq[index]
	end
	local function Better(list)
		local better, rounds = true, 0
		while better and rounds < 40 do
			better, rounds = false, rounds + 1
			for i = fixed + 1, #list do
				ns.Breathe()
				for j = i, #list do
					local before, after = list[i - 1] or 0, list[j + 1]
					local cut = Cost(before, list[i]) + (after and Cost(list[j], after) or 0)
					if j > i and Cost(before, list[j]) + (after and Cost(list[i], after) or 0) < cut - 0.5 then
						local a, b = i, j
						while a < b do list[a], list[b], a, b = list[b], list[a], a + 1, b - 1 end
						better = true
					else
						-- (the part from i to j to between k and k + 1)
						local saved = cut - (after and Cost(before, after) or 0)
						for k = fixed, #list do
							if k < i - 1 or k > j then
								local left, right = list[k] or 0, list[k + 1]
								local added = Cost(left, list[i]) + (right and Cost(list[j], right) - Cost(left, right) or 0)
								if added < saved - 0.5 then
									local part = {}
									for _ = i, j do part[#part + 1] = table.remove(list, i) end
									local to = k < i and k or k - #part
									for index, stop in ipairs(part) do table.insert(list, to + index, stop) end
									better = true
									break
								end
							end
						end
					end
				end
			end
		end
		return list
	end
	Better(seq)
	-- (one that is new has no place of its own yet)
	for _, stop in ipairs(old) do if not rank[stop.key] then old = Better(old) break end end
	if #old > 0 and Length(old) <= Length(seq) + 1 then seq = old end
	local keys = {}
	for index, stop in ipairs(seq) do keys[index] = stop.key end
	errand.kept[which] = keys
	for _, stop in ipairs(lost) do seq[#seq + 1] = stop end
	return seq
end
-- From here on the planner looks past the border of the zone, until Q.wide is nil again. (No pcall around the planning: it
-- pauses in between, and Lua cannot pause inside one. Ordered clears what a broken run left behind.)
function errand.Widen(from, zone)
	local speed, flights = Q.Flights(from)
	Q.wide = flights and { board = 150 + 20 * speed, fly = 0.04 * speed } or { board = math.huge, fly = 0 }
	return { from[1], from[2], from[3], zone = zone }
end
-- What waits outside the zone while there is still something to do in it: in the order it will be done, as far as it is known
errand.ranks, errand.drops = {}, {}
function errand.Trip(report, stops, from, here, which)
	which = which or "ranks"
	if #stops == 0 then return stops end
	local route, had, now = {}, {}, {}
	local ranks, on, more = planRank, walked, detour
	planRank, walked, detour = errand[which], nil, 1
	local start = errand.Widen(from, here)
	local seq = BestWalk(PlanNodes(report, stops, start), start)
	Q.wide, planRank, walked, detour = nil, ranks, on, more
	for index, node in ipairs(seq) do
		for _, tag in ipairs(node.tags) do now[tag] = now[tag] or index end
		if node.stop and not had[node.stop] then
			route[#route + 1], had[node.stop], node.stop.routed = node.stop, true, true
		end
	end
	errand[which] = now
	for _, stop in ipairs(stops) do
		if not had[stop] then
			stop.routed = nil
			route[#route + 1] = stop
		end
	end
	return route
end
-- A finished quest that has nothing to do with the zone of the route is no reason to travel to another zone. It comes along
-- when you are in the zone where you hand it in, and against the clock. (Picked by hand it stays, of course.)
function errand.Mine(stops, here)
	local mine = {}
	for _, stop in ipairs(stops) do
		local other = stop.away and not stop.timed and not (E.pinned and E.target and E.target.key == stop.key)
		for _, thing in ipairs(stop.things) do other = other and thing.elsewhere end
		if not other or stop.point and PlaceOf(stop.point[1]) == here then mine[#mine + 1] = stop end
	end
	return mine
end
-- 'here': the zone you are in. What this route has to do in another zone comes after all there is in the zone itself, but
-- first of all while you are in that other zone: then you don't have to come back for it.
local function Ordered(report, stops, from, here)
	Q.wide = nil
	stops = errand.Mine(stops, here)
	if not from then return stops end
	local target = not E.pinned and E.target and E.target.key or nil
	-- first everything in the zone itself. Then the rest in one plan, over all zones and with what it opens on the way: you
	-- don't want to come back for what you could have known
	local own = false
	if here == report.place.id then
		for _, stop in ipairs(stops) do own = own or not stop.away and stop.point and stop.distance and not Skipped(stop) end
	end
	local route
	if own then
		local mine, others, drops, main = {}, {}, {}, false
		for _, stop in ipairs(stops) do main = main or not stop.drop and not stop.away and stop.point and stop.distance and not Skipped(stop) end
		for _, stop in ipairs(stops) do table.insert(stop.away and not stop.timed and others or main and stop.drop and drops or mine, stop) end
		route = E.Route(report, mine, from, target)
		-- (from where the route through the zone itself ends)
		local last = from
		for _, stop in ipairs(route) do if stop.routed and stop.point and not Skipped(stop) then last = E.World(stop.point) or last end end
		-- what mobs drop: you meet many of them on the way, and what didn't drop by then comes before you leave the zone
		for _, stop in ipairs(errand.Trip(report, drops, last, here, "drops")) do
			route[#route + 1] = stop
			if stop.routed and stop.point and not Skipped(stop) then last = E.World(stop.point) or last end
		end
		for _, stop in ipairs(errand.Trip(report, others, last, here)) do route[#route + 1] = stop end
	else
		route = E.Route(report, stops, errand.Widen(from, here), target)
		Q.wide = nil
	end
	-- (on another continent: nothing to plan, but still to do)
	local list, far = {}, {}
	for _, stop in ipairs(route) do
		if stop.away and not stop.routed and stop.points and not Skipped(stop) then
			stop.routed = true
			far[#far + 1] = stop
		else list[#list + 1] = stop end
	end
	for _, stop in ipairs(errand.Around(far, from, target, "far")) do list[#list + 1] = stop end
	route = list
	Number(route)
	return route
end
local scanning, again
function E.Refresh()
	if not ns.ready then return end
	-- let a running look at this zone finish: starting over each time could go on forever
	if ns.JobRunning("here") and scanning == ns.att.CurrentMapID then again, E.hurry = true, true return end
	scanning, again, E.hurry = ns.att.CurrentMapID, false, false
	ns.Job("here", function()
		local place, tour, report = E.PlaceForMap(ns.att.CurrentMapID), ns.char.tour, nil
		local me = E.PlayerWorld()
		local home, back = nil, nil
		if tour then errand.Drop() elseif place and not place.instance then home, back = errand.For(place, me) end
		errand.Before(place)
		if place then
			report = E.Scan(place)
			AddFinishedQuests(report)
			report.stops = E.Stops(report, me)
			if tour and tour.id == place.id then
				report.stops = Ordered(report, report.stops, me, place.id)
				return { here = report, tour = tour, steps = report.stops }
			end
		end
		-- the route goes on in another zone
		if tour and not (place and place.instance) then
			local other = E.PlaceForMap(tour.map)
			local scan = other and E.Scan(other)
			if scan then AddFinishedQuests(scan) end
			return { here = report, tour = tour, scan = scan, steps = scan and Ordered(scan, E.Stops(scan, me), me, place and place.id) or {} }
		end
		-- the steps are still those of the zone you came from
		if home then
			local other = E.PlaceForMap(home.map)
			local scan = other and E.Scan(other)
			if scan then
				AddFinishedQuests(scan)
				return { here = report, home = home, homeReport = scan, homeStops = E.Stops(scan, me) }
			end
		end
		return { here = report, back = back }
	end, function(result)
		local report, tourDone = result.here, nil
		errand.Shop(result)
		if result.tour and result.tour == ns.char.tour then
			E.tourStops = result.steps
			-- (how far that zone is, also while you are somewhere else)
			if result.scan then
				result.scan.stops = result.steps
				E.reports[result.scan.place.id] = result.scan
			end
			-- (looks twice before saying it's over: just after a quest the game can be behind)
			if #TourSteps() > 0 then E.tourEmpty = nil
			elseif not E.tourEmpty then
				E.tourEmpty = true
				ns.Changed(2)
			else
				tourDone = result.tour
				tourDone.skipped = #TourSteps(true)
				ns.char.tour, E.tourStops, E.tourEmpty = nil, nil, nil
			end
		end
		local old = E.here
		local same = old and report and old.place.id == report.place.id or false
		E.here = report or nil
		E.stops = report and report.stops or {}
		if result.home and result.home == ns.char.home then
			errand.stops, errand.report = result.homeStops, result.homeReport
			errand.Sort(report.place.id)
			-- (looks twice, like a route does)
			if #errand.stops > 0 then errand.empty = nil
			elseif errand.empty then errand.Drop()
			else errand.empty = true ns.Changed(2) end
		end
		if report and not report.place.instance and errand.last and errand.last.place.id ~= report.place.id then
			local from = errand.last.place
			ns.char.before = { id = from.id, map = from.map, name = from.name }
		end
		if report and not report.place.instance then errand.last = { place = report.place, stops = E.stops } end
		if report then E.reports[report.place.id] = report end
		if same and not old.stale then Finished(old, report) end
		if tourDone then ns.Fire("TOURDONE", tourDone) end
		errand.Join()
		ChooseTarget(same or result.back)
		errand.SetOut()
		ns.Fire("UPDATED")
		ns.Fire("TARGET")
		if again then ns.Changed(0.1) end
	end, true)
end
-- Never leave the last zone on screen as if it were this one
ns.On("FAILED", function(name)
	if name == "here" then
		E.here, E.stops = nil, {}
		if not E.pinned then E.target = nil end
		ns.Fire("UPDATED")
		ns.Fire("TARGET")
	elseif name == "count" then
		E.countsStale = true
	elseif name == "search" then
		E.searching = nil
	end
end)
-- Keeps distances and order right while walking, without looking through ATT again
local lastFollowed
local lastArea
function E.Follow()
	local report = E.here
	if not report or report.place.instance or ns.JobRunning("here") then return end
	local me = E.PlayerWorld()
	if not me then return end
	if lastFollowed and lastFollowed[1] == me[1] and (lastFollowed[2] - me[2]) ^ 2 + (lastFollowed[3] - me[3]) ^ 2 < 225 then return end
	lastFollowed = me
	local here = E.AreaOf(report.place, me)
	-- another area: the route looks again at what goes first
	if E.OnTour() and lastArea and here ~= lastArea then ns.Changed(0.5) end
	lastArea = here
	for _, stop in ipairs(E.stops) do
		stop.point, stop.distance = E.Nearest(stop.points, me)
		stop.score = Score(stop) + Elsewhere(report, stop, here)
	end
	for _, stop in ipairs(not E.OnTour() and E.tourStops or {}) do stop.point, stop.distance = E.Nearest(stop.points, me) end
	-- (a route keeps its order until a step is done)
	if not E.OnTour() then table.sort(E.stops, ByScore) end
	if E.Home() and errand.stops then
		for _, stop in ipairs(errand.stops) do stop.point, stop.distance = E.Nearest(stop.points, me) end
		errand.Sort(report.place.id)
		errand.Join()
	end
	local before = E.target
	ChooseTarget(true)
	errand.SetOut()
	if E.target ~= before then ns.Fire("TARGET") end
	ns.Fire("MOVED")
end
ns.On("READY", function()
	local clock
	local function Again()
		E.Follow()
		-- (the time that is left also changes while you stand still)
		local left = E.Clock(E.target)
		if left ~= clock then
			clock = left
			ns.Fire("MOVED")
		end
		C_Timer.After(2, Again)
	end
	Again()
end)
function E.Open(place)
	ns.Job("open", function()
		local report = E.Scan(place)
		report.stops = E.Stops(report, E.PlayerWorld())
		return report
	end, function(report)
		E.reports[place.id] = report
		ns.Fire("UPDATED")
	end)
end
function E.CountAll()
	if ns.JobRunning("count") or not (ns.ready and E.countsStale) then return end
	E.countsStale = false
	ns.Job("count", function()
		local list = {}
		for _, place in ipairs(E.AllPlaces()) do
			local count = E.Count(place)
			if count.total > 0 then list[#list + 1] = count end
		end
		table.sort(list, function(a, b)
			if a.ready ~= b.ready then return a.ready > b.ready end
			return a.place.name < b.place.name
		end)
		return list
	end, function(list)
		E.counts = list
		ns.Fire("UPDATED")
	end)
	local root = ns.att.GetDatabaseRoot and ns.att:GetDatabaseRoot()
	if not root then return end
	ns.Job("overall", function()
		return E.Count({ id = "all", everything = true, root = root, name = "Everything in the game" })
	end, function(count)
		E.overall = count.total > 0 and count or nil
		ns.Fire("UPDATED")
	end)
end
-- Zones worth going to next: much to do, and not at the other end of the world
function E.NextZones(limit)
	local zones, me = {}, E.PlayerWorld()
	for _, count in ipairs(E.counts or {}) do
		local ready = E.Ready(count)
		if ready > 0 and not count.place.instance and not (E.here and E.here.place.id == count.place.id) then
			local distance = E.Distance(me, { count.place.map, 50, 50 })
			local worth = math.min(ready, 40) * (distance and 1 / (1 + distance / 3000) or 0.12)
			zones[#zones + 1] = { count = count, distance = distance, worth = worth }
		end
	end
	table.sort(zones, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		return a.count.place.name < b.count.place.name
	end)
	for index = #zones, limit + 1, -1 do zones[index] = nil end
	return zones
end

-- A stop for any single Thing. For a blocked quest: its first open step.
-- It remembers the goal, so the arrow keeps going until the Thing itself is done.
function E.StopFor(thing)
	local lead = thing
	if thing.status == "blocked" then lead = E.Describe(E.Chain(thing.viaQuest or thing.o)[1]) end
	local things = { lead }
	for _, stop in ipairs(E.stops or {}) do
		for _, other in ipairs(stop.things) do
			if other.key == lead.key then things = stop.things end
		end
	end
	return {
		key = "step:" .. lead.key, things = things, unlocks = lead ~= thing and 1 or 0, lead = lead, who = lead.who,
		points = lead.points, foreign = true, goal = thing,
		place = thing.place or E.here and E.here.place or nil,
	}
end
-- Whether the arrow points at this stop. A step picked elsewhere in the window can be part of it.
function E.IsTarget(stop)
	local target = E.target
	if not (target and ns.db.arrow) then return false end
	if target.key == stop.key then return true end
	if target.shop or stop.shop then return false end -- (these are not where the Things themselves are)
	for _, thing in ipairs(stop.things) do if thing.key == target.lead.key then return true end end
	return false
end
E.First = FirstStop
-- The steps the arrow goes through, in order, and which of them it is at (0: one picked by hand that is not among them)
-- What comes after a step without being one yet: quests you are on, where they are handed in once they are finished
function E.ComingAfter(stop, following)
	local list = {}
	for _, one in ipairs(E.OnTour() and E.coming and E.coming[stop.key] or {}) do
		-- (you are there anyway for the step before or after it: then that one says it)
		local id = one.whoID
		if not (id and (stop.lead.whoID == id or following and following.lead.whoID == id)) and not Done(one.quest.questID) then
			local last = list[#list]
			if last and last.whoID == id then last.quests[#last.quests + 1] = one.quest
			else list[#list + 1] = { who = one.who, whoID = id, points = one.points, quests = { one.quest } } end
		end
	end
	return list
end
function E.Upcoming()
	local steps, at = {}, 0
	if E.Tour() then steps = TourSteps()
	elseif E.Home() then steps = errand.Steps()
	else for _, stop in ipairs(E.stops or {}) do if not Skipped(stop) then steps[#steps + 1] = stop end end end
	for index, stop in ipairs(steps) do
		if at == 0 and E.IsTarget(stop) then at = index end
	end
	return steps, at
end
-- What else can be done where you are: what you are already doing first, then in the order you came across it.
-- It appears when you come close, and then belongs to your step: while you run around there it stays, also when you are a bit
-- further from it for a moment. It goes when it is far from your step and from you, or when you really leave.
local NEARBY, STILL_NEARBY, SAME_PLACE = 100, 130, 300 -- yards
local FITS = 4 -- how many there is room for
local found, count = {}, 0 -- [key] = when you came across it
local function AtYourStep(stop)
	local target = E.target
	if not target then return false end
	if stop.atStep ~= target.key then
		stop.atStep, stop.isAtStep = target.key, false
		for _, point in ipairs(target.points or {}) do
			local _, distance = E.Nearest(stop.points, E.World(point))
			if distance and distance <= SAME_PLACE then stop.isAtStep = true break end
		end
	end
	return stop.isAtStep
end
function E.Nearby()
	local near, new, now, only = {}, {}, {}, errand.Only()
	for _, stop in ipairs(E.stops or {}) do
		if only and not only[stop.key] and stop.distance and stop.distance <= SAME_PLACE then stop = errand.Grab(stop) end
		local distance = stop and stop.distance
		if distance and stop.drop and E.Now.Met(stop) then distance = math.min(distance, NEARBY) end
		if distance and distance <= SAME_PLACE and (not Skipped(stop) or stop.lead.status == "active") and not E.IsTarget(stop) then
			if found[stop.key] then
				if distance <= STILL_NEARBY or AtYourStep(stop) then
					near[#near + 1] = stop
					now[stop.key] = found[stop.key]
				end
			elseif distance <= NEARBY then
				near[#near + 1] = stop
				new[#new + 1] = stop
			end
		end
	end
	table.sort(new, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		return a.key < b.key
	end)
	for _, stop in ipairs(new) do
		count = count + 1
		now[stop.key] = count
	end
	found = now
	-- (what just came close has to get its place in the order too)
	for _, stop in ipairs(errand.came and errand.near and near or {}) do
		if not errand.near[stop.key] then
			errand.near[stop.key] = true
			ns.Changed(0.5)
		end
	end
	-- (when not all of it fits, what is close goes before what only stayed)
	local full = #near > FITS
	local function Rank(stop)
		return (full and stop.distance > STILL_NEARBY and 10 or 0) + (stop.side and 0 or stop.drop and 4 or stop.lead.status == "turnin" and 1 or stop.lead.status == "active" and 2 or 3)
	end
	table.sort(near, function(a, b)
		local left, right = Rank(a), Rank(b)
		if left ~= right then return left < right end
		return found[a.key] < found[b.key]
	end)
	return near
end
-- What a step needs that nobody would guess, as lines: a disguise, a key, money, which dungeon, what to use where
function E.Now.Needs(stop, all)
	local lines, lead = {}, stop.lead
	if stop.run then return lines end
	if stop.shop or lead.visit or lead.use then return lines end
	local function Say(label, text) lines[#lines + 1] = { label = label, text = text } end
	if lead.prepares then Say("For the dungeon: ", lead.prepares) end
	if lead.back then
		local names = {}
		for index, quest in ipairs(lead.back) do names[index] = (E.Name(quest)) end
		Say("Before you leave: ", "step out for this, then come back in. It opens " .. table.concat(names, ", ") .. ", which is in here too.")
	end
	if lead.need then Say("First: ", lead.need .. (lead.needItem and " Not in your bags: " .. (Q.ItemName(lead.needItem) or "the item for it") .. "." or "")) end
	if lead.inside then Say("Inside: ", lead.inside .. (lead.around and "." or ". The arrow leads to the entrance.")) end
	local quest = lead.viaQuest or lead.kind == "quest" and lead.o or nil
	if not quest or lead.failed then return lines end
	local any = {}
	for _, want in ipairs(lead.side or {}) do
		if Q.EITHER[quest.questID] then any[#any + 1] = Q.ItemName(want.id)
		elseif not (lead.fetch and lead.fetch.id == want.id) then Say("Also needed: ", Q.SideText(want)) end
	end
	if #any > 0 then Say("Used for it: ", table.concat(any, ", ")) end
	if lead.fetch then return lines end
	local fee = lead.status ~= "blocked" and #stop.things == 1 and Q.Fee(quest.questID)
	if fee then Say("Costs: ", fee) end
	if lead.status == "active" then
		if lead.sold and lead.who then Say("Sold by: ", lead.who) end
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, quest.questID)
		-- (nobody knows where: then the quest's own words are the best there is)
		local task = (lead.around or lead.straight) and ns.Text(Q.Task(quest.questID))
		if task and task ~= "" then Say("The quest: ", E.Now.Clip(task, all and 600 or 200)) end
		for index, text in ipairs(Q.HowTo(quest.questID, ok and type(objectives) == "table" and objectives or nil)) do
			if all or index <= 2 then Say("To do: ", text) end
		end
	end
	return lines
end
-- What there is to do for it where you are, in a few lines: { text = "3/4 Intact Makrura Eye", from = "Makrura Clacker" }
-- all: also what is somewhere else
local HERE_LINES = 2
function E.HereLines(stop, all)
	local lead, lines, late = stop.lead, {}, {}
	if stop.shop then
		-- (all of it: this is your list)
		for index, item in ipairs(stop.items) do lines[index] = { text = ns.Auction.Named(item) } end
		lines[#lines + 1] = { label = "For: ", text = table.concat(stop.whom, ", ") }
		return lines
	end
	if stop.run then return E.Dungeons.Lines(stop.run, all) end
	if lead.failed or lead.choice then lines[1] = { text = lead.note }
	elseif lead.visit then
		lines[1] = { text = lead.need }
		lines[2] = { label = "Needed for: ", text = (E.Name(lead.viaQuest or lead.o)) }
	elseif lead.make then
		-- (what it does, in the game's own words)
		lines[1] = { text = Q.UseText(lead.use) or E.Now.Clip(ns.Text(Q.Task((lead.viaQuest or lead.o).questID)) or "", 200) }
		lines[2] = { label = "You have: ", text = Q.Held(lead.make.id) .. " " .. (Q.ItemName(lead.make.id) or "of what it takes") }
	elseif lead.use then
		lines[1] = { text = "In your bags. It starts a quest." }
		if lead.taker then lines[2] = { label = "Take it to: ", text = lead.taker } end
	elseif lead.status == "active" then
		local quest, me = lead.viaQuest or lead.o, E.PlayerWorld()
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, quest.questID)
		objectives = ok and type(objectives) == "table" and objectives or {}
		for index, objective in ipairs(objectives) do
			local text = not objective.finished and ns.Text(objective.text)
			if text and text ~= "" then
				local field, whose, least
				for _, one in ipairs(stop.fields or {}) do if one.index == index then field = one end end
				-- (one that stayed while you are a bit further away keeps saying the same)
				local reach = (stop.distance or 0) > STILL_NEARBY and SAME_PLACE or STILL_NEARBY
				for at, point in ipairs(field and field.points or {}) do
					local distance = E.Distance(me, point)
					if distance and distance <= reach and (not least or distance < least) then whose, least = field.whose[at], distance end
				end
				local kind, id = (whose or ""):match("^(%a)(%d+)$")
				local who = kind and ns.Text((kind == "n" and E.NPCName or E.ObjectName)(tonumber(id)))
				-- ("Taillasher Egg" from "Taillasher Eggs" says nothing new)
				if who and text:lower():find((who:lower():gsub("s$", "")), 1, true) then who = nil end
				-- (what is somewhere else is only told when nothing is known to be here)
				local list = (all or least or not field or #field.points == 0) and lines or late
				list[#list + 1] = { text = text, from = who }
			end
		end
		if #lines == 0 then lines = late end
	else
		local title, names, turnins = E.Instruction(stop):lower(), {}, 0
		for _, thing in ipairs(stop.things) do if thing.status == "turnin" then turnins = turnins + 1 end end
		local bring, only = {}, E.OnlyBring(stop)
		for _, good in ipairs(E.Goods(stop)) do
			if good.bring then bring[#bring + 1] = good.name
			elseif not title:find(good.name:lower(), 1, true) then names[#names + 1] = good.name end
		end
		if only then names, bring = bring, {} end
		local label = only and "Hand over" or turnins == #stop.things and "Hand in" or turnins > 0 and "Hand in and pick up" or lead.taker and "Needed for" or lead.startItem and "Starts" or lead.fetch and "Needed for"
			or (lead.kind == "quest" or lead.viaQuest) and "Pick up" or lead.verb == "Buy from" and "Buy" or lead.verb == "Learn from" and "Learn"
			or lead.verb == "Open" and "Can hold" or lead.verb == "Defeat" and (lead.rare and "Rare, can drop" or "Can drop") or nil
		if #names > 0 then
			-- never "and 1 more": then there is room for that one too
			local count = #names <= 3 and #names or 2
			lines[1] = { label = label and label .. ": " or nil, text = table.concat(names, ", ", 1, count) .. (#names > count and " and " .. (#names - count) .. " more" or "") }
		end
		if #bring > 0 then
			local count = #bring <= 3 and #bring or 2
			lines[#lines + 1] = { label = "Hand over: ", text = table.concat(bring, ", ", 1, count) .. (#bring > count and " and " .. (#bring - count) .. " more" or "") }
		end
	end
	-- (what you need first goes before what it is for)
	for index, text in ipairs(E.Now.Needs(stop, all)) do table.insert(lines, index, text) end
	local have = lead.fetch and Q.Fetched(stop)
	if have then table.insert(lines, 1, { label = "You have: ", text = have }) end
	local open = E.OpenFirst(lead)
	if open then table.insert(lines, 1, { label = "Open first: ", text = open.name .. ", in your bags" }) end
	if not all and #lines > HERE_LINES + 1 then
		local left = #lines - HERE_LINES
		for i = #lines, HERE_LINES + 1, -1 do lines[i] = nil end
		lines[HERE_LINES + 1] = { label = "and " .. left .. " more", text = "" }
	end
	return lines
end
local function LogIndex(id)
	if C_QuestLog.GetLogIndexForQuestID then return ns.Num(C_QuestLog.GetLogIndexForQuestID(id)) end
	for index = 1, C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or 0 do
		local info = C_QuestLog.GetInfo(index)
		if info and not info.isHeader and ns.Num(info.questID) == id then return index end
	end
end
E.LogIndex = LogIndex
-- The item the game lets you use for a quest of this step: id, picture, charges and the quest
function E.QuestItem(stop)
	local open = E.OpenFirst(stop.lead)
	if open and open.icon then return { id = open.id, icon = open.icon } end
	if stop.lead.use then
		local item = Q.UseItem(stop.lead.use)
		return item.icon and { id = item.id, icon = item.icon } or nil
	end
	if not GetQuestLogSpecialItemInfo then return nil end
	for _, thing in ipairs({ stop.lead, unpack(stop.things) }) do
		local quest = thing.viaQuest or thing.kind == "quest" and thing.o
		local id = quest and (thing.status == "active" or thing.status == "turnin") and quest.questID
		local index = id and LogIndex(id)
		if index and index > 0 then
			local ok, link, icon, charges, whenDone = pcall(GetQuestLogSpecialItemInfo, index)
			link = ok and ns.Text(link)
			local item = link and tonumber(link:match("item:(%d+)"))
			if item and (thing.status == "active" or whenDone) then return { id = item, icon = icon, charges = ns.Num(charges), quest = id } end
		end
	end
end
function E.SetTarget(stop)
	if not (stop and stop.seen) then beforeRare = nil
	elseif not (E.target and E.target.seen) then beforeRare = { target = E.target, pinned = E.pinned, arrow = ns.db.arrow } end
	E.target, E.pinned = stop, stop ~= nil
	if stop then
		ns.session.skipped[stop.key] = nil
		Number(E.tourStops)
		stop.point, stop.distance = E.Nearest(stop.points, E.PlayerWorld())
		ns.db.arrow = true
	end
	ns.Fire("TARGET")
end
-- The last step that was skipped and could still be done
function E.LastSkipped()
	local order = ns.session.skipOrder or {}
	for i = #order, 1, -1 do
		if ns.session.skipped[order[i]] then
			for _, list in ipairs({ E.tourStops or {}, E.Home() and errand.stops or {}, E.stops or {} }) do
				for _, stop in ipairs(list) do if stop.key == order[i] then return stop end end
			end
		end
	end
end
function E.UndoSkip()
	local stop = E.LastSkipped()
	if not stop then return end
	E.SetTarget(stop)
	ns.Fire("UPDATED")
end
-- Any step: the one the arrow is on, or one further on
function E.Skip(stop)
	if E.here and E.here.waiting and #E.here.waiting > 0 then ns.Changed(0) end -- (a dungeon doesn't wait for what you skip)
	if stop.shop then ns.Changed(0) end -- (what it was for can be a step again)
	if E.IsTarget(stop) then return E.SkipTarget() end
	ns.session.skipped[stop.key] = true
	ns.session.skipOrder = ns.session.skipOrder or {}
	table.insert(ns.session.skipOrder, stop.key)
	Number(E.tourStops)
	ns.Fire("TARGET")
	ns.Fire("UPDATED")
end
function E.SkipTarget()
	if E.here and E.here.waiting and #E.here.waiting > 0 then ns.Changed(0) end
	if E.target then
		if E.target.shop then ns.Changed(0) end
		ns.session.skipped[E.target.key] = true
		ns.session.skipOrder = ns.session.skipOrder or {}
		table.insert(ns.session.skipOrder, E.target.key)
	end
	E.target, E.pinned = nil, false
	local nextUp = FirstStop()
	if not nextUp and next(ns.session.skipped) then
		ns.Print("You skipped every step here, so it starts again with the first one.")
		ns.session.skipped = {}
		nextUp = FirstStop()
	end
	Number(E.tourStops)
	E.target = nextUp
	ns.Fire("TARGET")
	ns.Fire("UPDATED")
end
function E.Hide(stop)
	local keys = {}
	for _, thing in ipairs(stop.things) do
		ns.char.hidden[thing.key] = time()
		keys[#keys + 1] = thing.key
	end
	E.lastHidden = keys -- for "Undo hide"
	-- never keep guiding to something that was just hidden
	local target = E.target
	if target and (target.key == stop.key or E.Hidden(target.lead) or (target.goal and E.Hidden(target.goal))) then
		E.target, E.pinned = nil, false
		ns.Fire("TARGET")
	end
	ns.Changed(0)
end
-- Brings back hidden Things: a list of keys, or everything
function E.Unhide(keys)
	if keys then
		for _, key in ipairs(keys) do ns.char.hidden[key] = nil end
	else
		ns.char.hidden = {}
	end
	local left
	for _, key in ipairs(E.lastHidden or {}) do left = left or ns.char.hidden[key] end
	if not left then E.lastHidden = nil end
	ns.Changed(0)
end
-- From the zone you came from to the one you are in
function E.SwitchHere()
	errand.Drop()
	E.target, E.pinned = FirstStop(), false
	ns.Fire("TARGET")
	ns.Fire("UPDATED")
	ns.Changed(0)
end
-- Back from a step picked by hand to what the arrow did before
function E.Unpin()
	if not (E.Tour() or E.Home()) then return E.StopGuiding() end
	E.target, E.pinned = FirstStop(), false
	ns.Fire("TARGET")
	ns.Changed(0)
end
-- Puts the arrow away and drops whatever it was pointing to
function E.StopGuiding()
	errand.Drop()
	ns.char.tour, E.tourStops = nil, nil
	E.target, E.pinned = nil, false
	ns.db.arrow = false
	ns.Fire("TARGET")
	ns.Changed(0)
end

-- What to do at a stop, in one sentence
function E.Instruction(stop)
	local lead, count = stop.lead, #stop.things
	if stop.shop then return ns.Auction.WHAT[stop.shop] .. " " .. ns.Auction.WHERE[stop.shop] end
	if stop.run then return "Go into " .. stop.run.name end
	local who = stop.who or lead.who
	if lead.kind == "explore" then return "Explore " .. (E.Name(lead.o)) end
	if lead.visit then return "Talk to " .. (lead.who or "an NPC") end
	if lead.use then return "Use " .. (Q.ItemName(lead.use) or "the item that starts the quest") end
	if lead.status == "turnin" then return "Turn in to " .. (who or "the quest giver") end
	if lead.failed then return "Take " .. (E.Name(lead.viaQuest or lead.o)) .. " again" end
	if lead.status == "active" then return "Finish " .. (E.Name(lead.viaQuest or lead.o)) end
	if lead.instance then return "Defeat " .. (who or "enemies") end
	if lead.fetch then
		local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(lead.fetch.id))
		if not name then E.waiting = true end
		return (lead.fetch.sold and "Get " or "Find ") .. (name or "what the quest needs")
	end
	if lead.startItem then
		local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(lead.startItem))
		return "Find " .. (name or "the item that starts the quest")
	end
	if lead.kind == "quest" or lead.viaQuest then
		if E.OnlyBring(stop) then return "Bring items to " .. (who or "the quest giver") end
		if not who then return "Pick up " .. (E.Name(lead.viaQuest or lead.o)) end
		if lead.whoKind == "o" then return "Pick up a quest at " .. who end
		return "Talk to " .. who
	end
	if not who then
		if lead.kind == "flight" then return "Learn the flight path" end
		return "Get " .. (E.Name(lead.o))
	end
	return lead.verb .. " " .. who .. (lead.several and count >= 1 and " (or similar)" or "")
end
-- The same in two parts, for the steps on screen: what kind of thing to do, and with whom or what
function E.Task(stop)
	local lead = stop.lead
	if stop.shop then return stop.shop, ns.Auction.WHERE[stop.shop] end
	if stop.run then return "run", stop.run.name end
	local who = stop.who or lead.who
	local quest = lead.kind == "quest" or lead.viaQuest
	if lead.kind == "explore" then return "explore", (E.Name(lead.o)) end
	if lead.visit then return "choose", lead.who or "an NPC" end
	if lead.use then return "use", Q.ItemName(lead.use) or "the item that starts the quest" end
	if lead.status == "turnin" then return "turnin", who or "the quest giver" end
	if lead.failed then return "failed", (E.Name(lead.viaQuest or lead.o)) end
	if lead.status == "active" then return "active", (E.Name(lead.viaQuest or lead.o)) end
	if lead.instance then return "kill", who or "enemies" end
	if lead.fetch then
		local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(lead.fetch.id))
		if not name then E.waiting = true end
		return lead.fetch.sold and "get" or "find", name or "what the quest needs"
	end
	if lead.startItem then
		local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(lead.startItem))
		return "find", name or "the item that starts the quest"
	end
	if lead.choice then return "choose", who end
	if quest and E.OnlyBring(stop) then return "bring", who or (E.Name(lead.viaQuest or lead.o)) end
	if quest then return "quest", who or (E.Name(lead.viaQuest or lead.o)) end
	if lead.kind == "flight" then return "flight", who or (E.Name(lead.o)) end
	if not who then return "find", (E.Name(lead.o)) end
	if lead.verb == "Buy from" then return "buy", who end
	if lead.verb == "Learn from" then return "learn", who end
	if lead.verb == "Open" then return "open", who end
	if lead.verb == "Defeat" then return lead.rare and "rare" or "kill", who .. (lead.several and " (or similar)" or "") end
	return "other", E.Instruction(stop)
end
-- What it gets you, the most special first, and in words: "Appearance", "3 recipes", "Mount and more". Nil when the step itself is what counts: a
-- quest, a place to discover, a flight path.
local REWARDS = { special = 1, title = 2, achievement = 3, reputation = 4, recipe = 5, look = 6, other = 7 }
function E.Rewards(stop)
	local rewards = {}
	for index, thing in ipairs(stop.things) do if REWARDS[thing.kind] then rewards[#rewards + 1] = { thing = thing, at = REWARDS[thing.kind] * 1000 + index } end end
	table.sort(rewards, function(a, b) return a.at < b.at end)
	for index, reward in ipairs(rewards) do rewards[index] = reward.thing end
	return rewards
end
function E.Reward(stop)
	local best, kinds, count = nil, 0, {}
	for _, thing in ipairs(stop.things) do
		local kind = thing.kind
		if REWARDS[kind] then
			if not count[kind] then kinds = kinds + 1 end
			count[kind] = (count[kind] or 0) + 1
			if not best or REWARDS[kind] < REWARDS[best.kind] then best = thing end
		end
	end
	if not best then return nil end
	local kind, o = best.kind, best.o
	local text = kind == "special" and (o.mountID and "Mount" or o.speciesID and "Pet" or o.toyID and "Toy") or kind == "other" and "Something else" or KIND_LABEL[kind]
	if kinds > 1 then return text .. " and more" end
	if count[kind] == 1 then return text end
	return count[kind] .. " " .. E.KIND_PLURAL[kind]:lower():gsub("pvp", "PvP"):gsub("everything else", "other things")
end
-- Where an item that starts a quest comes from
function E.Source(thing)
	return thing.who and (thing.itemSold and "Sold by " or thing.whoKind == "o" and "Found in " or "Dropped by ") .. thing.who .. (thing.several and " and others like it" or "") or nil
end
-- The creature to look for, when it is one
function E.Creature(stop)
	local lead = stop.lead
	if lead.kind == "explore" or stop.run then return nil end
	return lead.whoKind == "n" and lead.whoID or nil
end
-- Short enough to read while walking
local function Clip(text, most)
	text = strtrim((text:gsub("%s*\n%s*", " ")))
	if #text <= (most or 150) then return text end
	-- up to the end of a word; the window has all of it
	return (text:sub(1, (most or 150) - 10):gsub("%s+%S*$", "")) .. "..."
end
E.Now.Clip = Clip
-- Where the objectives of a quest are, when none of what is known about them is in this place: "Ashenvale"
local function DoneElsewhere(quest, place)
	if not place or place.instance then return nil end
	local maps = {}
	local function Add(points) for _, point in ipairs(points or {}) do maps[point[1]] = true end end
	for _, child in ipairs(quest.g or {}) do
		if child.key == "objectiveID" then
			local spot = { points = CoordPoints(child.coords) }
			if not UseCreatures(spot, child) then UseProviders(spot, child) end
			Add(spot.points)
		elseif child.key == "questID" then Add(CoordPoints(child.coords)) end -- (what it needs comes from there)
	end
	Add((Q.Objective(quest.questID)))
	local name
	for map in pairs(maps) do
		local other = E.PlaceForMap(map)
		if not other or other.id == place.id then return nil end
		if name and name ~= other.name then name = "other zones" else name = name or other.name end
	end
	return name
end
-- Exactly what to get or do there: { name, cost } each, for the arrow
function E.Goods(stop)
	local goods, seen = {}, {}
	if stop.shop then
		for index, item in ipairs(stop.items) do goods[index] = { name = ns.Auction.Named(item) } end
		return goods
	end
	local function Add(name, cost, bring)
		if seen[name] then return end
		seen[name] = true
		goods[#goods + 1] = { name = name, cost = cost, bring = bring }
	end
	-- a quest in progress: what is still missing for it
	local lead = stop.lead
	if lead.failed then return goods end
	if lead.status == "active" then
		local quest = lead.viaQuest or lead.o
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, quest.questID)
		for _, objective in ipairs(ok and type(objectives) == "table" and objectives or {}) do
			local text = not objective.finished and ns.Text(objective.text)
			if text and text ~= "" then Add(text) end
		end
		return goods
	end
	for _, thing in ipairs(stop.things) do
		local quest = thing.viaQuest or thing.kind == "quest" and thing.o
		if quest and thing.bring and #thing.bring > 0 then Add(E.BringText(thing.bring), nil, true)
		elseif quest then Add((E.Name(quest)), nil, thing.bring and true)
		elseif thing.kind ~= "explore" and thing.kind ~= "flight" then
			local cost = thing.verb == "Buy from" and ns.Num(thing.o.cost)
			Add((E.Name(thing.o)), cost and cost > 0 and cost or nil)
		end
	end
	return goods
end
-- "42 minutes" for a step against the clock
function E.Clock(stop)
	local left = stop and stop.timedQuest and E.TimeLeft(stop.timedQuest.questID)
	if not left then return nil end
	local minutes = math.floor(left / 60)
	return minutes < 1 and "less than a minute" or minutes == 1 and "1 minute" or minutes .. " minutes"
end
-- What the title of a step leaves unsaid, as { label, text, cost, dim }. Never the same words twice.
-- brief: without the names and ATT's hint, for where those are shown anyway.
local MAX_NAMES = 3
function E.Lines(stop, brief)
	if stop.shop or stop.run then
		local lines = {}
		for index, line in ipairs(E.HereLines(stop, true)) do lines[index] = { text = line.text, label = line.label or "" } end
		return lines
	end
	local lead, title, lines = stop.lead, E.Instruction(stop):lower(), {}
	local names, quests, things, mixed = {}, 0, 0, false
	for _, thing in ipairs(stop.things) do
		if thing.kind == "quest" or thing.viaQuest then quests = quests + 1 elseif thing.kind ~= "explore" and thing.kind ~= "flight" then things = things + 1 end
		mixed = mixed or thing.status ~= "turnin"
	end
	local function Say(text, label, cost) lines[#lines + 1] = { text = text, label = label, cost = cost, dim = not label } end
	local bring, only = {}, E.OnlyBring(stop)
	for _, good in ipairs(E.Goods(stop)) do
		if good.bring and not only then bring[#bring + 1] = good.name
		elseif good.cost or not title:find(good.name:lower(), 1, true) then names[#names + 1] = good end
	end
	local quest = lead.viaQuest or lead.kind == "quest" and lead.o or nil
	local more = lead.several and " and others like it" or ""
	local left = E.Clock(stop)
	if left then Say(left, "Time left: ") end
	if lead.helps then Say((E.Name(lead.helps)), "Needed for: ") end
	local open = E.OpenFirst(lead)
	if open then Say(open.name .. ", in your bags", "Open first: ") end
	if lead.choice then
		Say(lead.note)
		return lines
	end
	if lead.visit or lead.use then
		for _, line in ipairs(E.HereLines(stop, true)) do Say(line.text, line.label) end
		if lead.use and quest then Say((E.Name(quest)), lead.make and "Needed for: " or "Starts the quest: ") end
		return lines
	end
	for _, line in ipairs(E.Now.Needs(stop, true)) do Say(line.text, line.label) end
	-- (the window shows this by itself)
	if not brief and (lead.failed or lead.around and not lead.inside or lead.wants or lead.told) and lead.note then Say(lead.note) end
	if lead.parts then Q.PartLines(lead.parts, Say) end
	local label
	if lead.status == "active" then label = nil
	elseif lead.status == "turnin" then label = mixed and "Hand in and pick up" or "Hand in"
	elseif lead.startItem then
		if lead.who then Say(E.Source(lead) .. ".") end
		label = "Starts the quest"
		if not lead.whoID then Say("Nobody has recorded what has it. Look around this spot.") end
		if lead.taker then
			label = "Needed for"
			Say(lead.taker, "Take it to: ")
		elseif #names == 0 then Say("Use it to start the quest.") end
	elseif lead.fetch then
		label = "Needed for"
		local have = Q.Fetched(stop)
		if have then Say(have, "You have: ") end
		if lead.who and not title:find((lead.who:lower():gsub("s$", "")), 1, true) then Say(lead.who .. more, (lead.fetch.sold or lead.whoKind == "o") and "From: " or "Dropped by: ") end
	elseif only then label = "Hand over"
	elseif quest then label = "Pick up"
	elseif lead.verb == "Buy from" then label = "Buy"
	elseif lead.verb == "Learn from" then label = "Learn"
	elseif lead.verb == "Open" then label = "Can hold"
	elseif lead.verb == "Defeat" then label = "Can drop" end
	if not brief and #names > 0 then
		-- never "and 1 more": then there is room for that one too
		local count = #names <= MAX_NAMES + 1 and #names or MAX_NAMES
		if label and #names > 1 then Say(label .. (quests > 1 and things == 0 and not only and #bring == 0 and " " .. #names .. " quests:" or ":")) end
		for i = 1, count do Say(names[i].name, label and #names == 1 and label .. ": " or "", names[i].cost) end
		if #names > count then Say("and " .. (#names - count) .. " more") end
	end
	if brief and only then for _, good in ipairs(names) do Say(good.name, "Hand over: ") end end
	for _, text in ipairs(bring) do Say(text, "Hand over: ") end
	if lead.status == "active" and lead.who and not lead.parts and not lead.sold and not title:find(lead.who:lower(), 1, true) then
		local said = false
		for _, good in ipairs(names) do said = said or good.name:lower():find(lead.who:lower(), 1, true) end
		if not lead.failed and (brief or not said) then Say("Look for " .. lead.who .. more .. ".") end
	end
	if lead.rare and lead.verb == "Defeat" then Say("Rare, so it may not be there right now.") end
	if lead.instance and not (stop.place and stop.place.instance) then Say("Inside " .. (E.Name(lead.instance)) .. ".") end
	-- one quest to pick up: what it is going to ask
	local task = quest and quests == 1 and not lead.taker and lead.status ~= "active" and lead.status ~= "turnin" and ns.Text(Q.Task(quest.questID))
	-- (not "then": the route goes on with what is close by, and comes to this in its turn)
	if task and task ~= "" and (brief or ns.db.task) then Say(Clip(task), "The quest: ") end
	if quest and quests == 1 and lead.status == "ready" and not lead.fetch then
		if lead.doneIn == nil then
			local read, zone = pcall(DoneElsewhere, quest, stop.place or E.here and E.here.place)
			lead.doneIn = read and zone or false
		end
		if lead.doneIn then Say("You do this one in " .. lead.doneIn .. ", so only pick it up for now.") end
	end
	if (stop.unlocks or 0) > 0 then Say("Opens " .. stop.unlocks .. (stop.unlocks == 1 and " more quest." or " more quests.")) end
	if stop.held and not E.IsTarget(stop) then Say("What it needs is all over this zone, so it can wait.") end
	if lead.needed then Say("Needed for " .. (E.Name(lead.needed)) .. ", which is new for your account.") end
	local hint = not brief and ns.db.hints and (ns.Text(Read(lead.o, "description")) or lead.viaQuest and ns.Text(Read(lead.viaQuest, "description")))
	-- (a note says how it works: cut off it is no use)
	if hint and hint ~= "" then Say(Clip(hint, 600)) end
	return lines
end
function E.Summary(stop)
	if stop.shop then
		local names = {}
		for index, item in ipairs(stop.items) do names[index] = ns.Auction.Named(item) end
		return table.concat(names, ", ")
	end
	local quests, other, rewards, kinds = 0, 0, 0, nil
	for _, thing in ipairs(stop.things) do
		if thing.kind == "quest" then quests = quests + 1 
		elseif thing.viaQuest then rewards = rewards + 1
		else other, kinds = other + 1, kinds or thing.kind == "explore" and KIND_LABEL.explore or (E.Name(thing.o)) end
	end
	local parts = {}
	if quests > 0 then parts[#parts + 1] = quests == 1 and (E.Name(stop.lead.o)) or quests .. " quests" end
	if rewards > 0 then parts[#parts + 1] = rewards == 1 and "1 reward" or rewards .. " rewards" end
	if other > 0 then parts[#parts + 1] = other == 1 and kinds or other .. " things to collect" end
	if stop.unlocks > 0 then parts[#parts + 1] = "opens " .. stop.unlocks .. " more" end
	local text = table.concat(parts, ", ")
	if stop.lead.needed then return "Needed for " .. (E.Name(stop.lead.needed)) end
	return text:sub(1, 1):upper() .. text:sub(2)
end

---------------------------------------------------------------------------
-- Getting there: flight masters you know, boats and zeppelins
---------------------------------------------------------------------------
-- Both ends of every line: name, continent, north, west. Only offered to the side whose towns it runs between.
local LINES = {
	{ "boat", nil, { "Ratchet", 1, -1005.6, -3841.6 }, { "Booty Bay", 0, -14277.7, 582.9 } },
	{ "boat", nil, { "Steamwheedle Port", 1, -6932.6, -4950.8 }, { "Powderfuse Port", 0, -8232.3, -5800.8 } },
	{ "zeppelin", "Horde", { "Grom'gol", 0, -12464.0, 231.6 }, { "Orgrimmar", 1, 1360.9, -4631.3 } },
	{ "zeppelin", "Horde", { "Grom'gol", 0, -12406.9, 211.8 }, { "Undercity", 0, 2062.6, 235.3 } },
	{ "zeppelin", "Horde", { "Orgrimmar", 1, 1318.1, -4658.0 }, { "Undercity", 0, 2062.4, 293.0 } },
	{ "airship", "Horde", { "Mulgore", 1, -802.0, 366.5 }, { "Zephras Isle", 2991, 1952.5, 1019.1 } },
	{ "airship", "Alliance", { "Alterac Mountains", 0, 544.8, 424.2 }, { "Zephras Isle", 2991, 1848.3, 569.1 } },
	{ "boat", "Alliance", { "Menethil Harbor", 0, -3905.2, -585.8 }, { "Theramore", 1, -4016.4, -4740.6 } },
	{ "boat", "Alliance", { "Menethil Harbor", 0, -3709.5, -575.1 }, { "Auberdine", 1, 6406.2, 823.1 } },
	{ "boat", "Alliance", { "Stormwind", 0, -8654.5, 1344.4 }, { "Auberdine", 1, 6548.3, 942.2 } },
	{ "boat", "Alliance", { "Rut'theran Village", 1, 8532.0, 1023.7 }, { "Auberdine", 1, 6594.4, 759.8 } },
	{ "boat", "Alliance", { "Feathermoon", 1, -4197.3, 3286.6 }, { "the Forgotten Coast", 1, -4347.8, 2444.4 } },
}
-- Rough times in seconds: only good enough to compare ways with each other
-- (a flight also costs the time to talk to the flight master and to mount up again. While you are in the air you can sit
-- back, so that time weighs less than riding: a long flight wins a tie, a short one after a long ride doesn't)
local FLY, BOARD_FLIGHT, BOARD_LINE, HEARTH = 1 / 26 * 0.75, 20, 200, 25
-- nobody rides in a straight line, and between two zones there are mostly mountains (measured on real ways)
local AROUND, BORDER = 1.15, 2
-- How many yards it is from one place to another, each with its zone when that is known
local function Yards(a, b, distance)
	return ns.Path and ns.Path.Between and ns.Path.Between(a.world, b.world) or distance * (a.zone and b.zone and a.zone ~= b.zone and BORDER or AROUND)
end
-- What a ride has to save. A boat may keep you waiting for longer than a flight master does
local FAR, WORTH_IT, WORTH_FLIGHT = 110, 60, 15
local HEARTH_WORTH = 120 -- it is only ready now and then: not for a short walk
local ON_FOOT, MOUNTED, RIDES_FROM = 7, 11, 40 -- yards a second, and the level most have a mount from
-- How fast you get around: on foot, or on the mount you were last seen on
local function Speed()
	local ok, _, run = pcall(function() return GetUnitSpeed("player") end)
	run = ok and ns.Num(run)
	if run and run > ON_FOOT + 1 and IsMounted and IsMounted() then ns.char.mounted = run end
	return ns.char.mounted or (ns.Num(UnitLevel("player")) or 1) >= RIDES_FROM and MOUNTED or ON_FOOT
end
local HEARTHSTONE = 6948
E.HEARTHSTONE = HEARTHSTONE
-- Your inn: name and place in the world. Exactly where you stood when you made it your home, else the town of that name
local inns = {}
function E.Inn()
	local name = GetBindLocation and ns.Text(GetBindLocation())
	if not name or name == "" then return nil end
	local saved = ns.char.inn
	if saved and saved.name == name then return name, saved.world end
	if inns[name] == nil then
		inns[name] = false
		local known = ns.att.ExplorationAreaPositionDB
		for id, coords in pairs(C_Map.GetAreaInfo and type(known) == "table" and known or {}) do
			if ns.Text(C_Map.GetAreaInfo(id)) == name then
				local points = CoordPoints(coords)
				inns[name] = points and E.World(points[1]) or false
				if inns[name] then break end
			end
		end
	end
	return name, inns[name] or nil
end
local bound = CreateFrame("Frame")
pcall(bound.RegisterEvent, bound, "HEARTHSTONE_BOUND")
bound:SetScript("OnEvent", function()
	-- (the new name can come a moment later)
	local world = E.PlayerWorld()
	C_Timer.After(1, function()
		local name = GetBindLocation and ns.Text(GetBindLocation())
		if name and world and ns.char then ns.char.inn = { name = name, world = world } end
	end)
end)
local function HearthReady()
	local count = C_Item and C_Item.GetItemCount or GetItemCount
	local ok, number = pcall(function() return count(HEARTHSTONE) end)
	if not ok or (ns.Num(number) or 0) < 1 then return false end
	local cooldown = C_Container and C_Container.GetItemCooldown or C_Item and C_Item.GetItemCooldown
	local fine, start, duration = pcall(function() return cooldown(HEARTHSTONE) end)
	start, duration = fine and ns.Num(start), fine and ns.Num(duration)
	-- (a second or two is only the pause after any spell)
	return start ~= nil and duration ~= nil and (start == 0 or duration <= 2)
end
-- Not when what comes after this step is on this side again
local function StaysThere(me, inn, goal)
	local steps, at = E.Upcoming()
	local after = at > 0 and steps[at + 1]
	local spot = after and after.points and E.Nearest(after.points, { goal[1], goal[2], goal[3] })
	local world = spot and E.World(spot)
	if not world or world[1] ~= me[1] or inn[1] ~= me[1] then return true end
	return (world[2] - inn[2]) ^ 2 + (world[3] - inn[3]) ^ 2 < (world[2] - me[2]) ^ 2 + (world[3] - me[3]) ^ 2
end

local masters
local function FlightMasters()
	if not masters then
		masters = {}
		for id, list in pairs(ns.att.GetRawFieldContainer and ns.att.GetRawFieldContainer("flightpathID") or {}) do
			for _, o in ipairs(list) do
				if o.key == "flightpathID" and ns.att.GroupFilter(o) then
					local ok, thing = pcall(E.Describe, o)
					local world = ok and thing.points and E.World(thing.points[1])
					if world then
						masters[#masters + 1] = { o = o, world = world, point = thing.points[1] }
						break
					end
				end
			end
		end
	end
	local known = {}
	for _, master in ipairs(masters) do
		-- "saved" is this character: another one's flight paths are no use
		if master.o.saved then known[#known + 1] = { zone = PlaceOf(master.point[1]), world = master.world, flight = true, id = master.o.flightpathID, name = (E.Name(master.o)), point = master.point } end
	end
	return known
end
-- How fast you are, and whether you know enough flights on this continent to go by air
function Q.Flights(from)
	local count = 0
	for _, master in ipairs(ns.db.travel and FlightMasters() or {}) do if master.world[1] == from[1] then count = count + 1 end end
	return Speed(), count > 1
end
-- The quickest way from one place in the world to a point: a list of rides, or nil when it's best to just walk there.
-- Every ride has kind, from and to; from.world is where to board.
local function Quickest(from, to, pace, inn, innName)
	local nodes = FlightMasters()
	local faction = UnitFactionGroup and UnitFactionGroup("player")
	for _, line in ipairs(LINES) do
		if not line[2] or line[2] == faction then
			local a = { name = line[3][1], world = { line[3][2], line[3][3], line[3][4] }, line = line[1] }
			local b = { name = line[4][1], world = { line[4][2], line[4][3], line[4][4] }, line = line[1] }
			a.over, b.over = b, a
			nodes[#nodes + 1], nodes[#nodes + 2] = a, b
		end
	end
	local start, finish = { world = from.world, zone = from.zone, time = 0 }, { world = to.world, zone = to.zone }
	if inn then
		start.over = { name = innName, world = inn }
		start.line, start.wait = "hearth", HEARTH
		nodes[#nodes + 1] = start.over
	end
	nodes[#nodes + 1], nodes[#nodes + 2] = start, finish
	-- the usual search for the shortest path: settle the closest place, then see what is reached from it
	while true do
		local here
		for _, node in ipairs(nodes) do
			if not node.settled and node.time and (not here or node.time < here.time) then here = node end
		end
		if not here or here == finish then break end
		here.settled = true
		for _, node in ipairs(nodes) do
			if not node.settled then
				local time, ride
				if node.world[1] == here.world[1] then
					local distance = math.sqrt((node.world[2] - here.world[2]) ^ 2 + (node.world[3] - here.world[3]) ^ 2)
					time = Yards(here, node, distance) * pace
					if here.flight and node.flight and distance * FLY + BOARD_FLIGHT < time then time, ride = distance * FLY + BOARD_FLIGHT, "flight" end
				end
				local wait = here.wait or BOARD_LINE
				if here.over == node and (not time or wait < time) then time, ride = wait, here.line end
				if time and (not node.time or here.time + time < node.time) then
					node.time, node.from, node.ride = here.time + time, here, ride
				end
			end
		end
	end
	if not finish.time then return nil end
	local rides, node = {}, finish
	while node.from do
		if node.ride then table.insert(rides, 1, { kind = node.ride, from = node.from, to = node })
		elseif ns.Path and ns.Path.Between then ns.Path.Between(node.from.world, node.world, true) end
		node = node.from
	end
	return finish.time, rides
end
-- 'going': you are being led to a ride already. Then it stays, as long as it is quicker at all
function E.Journey(me, point, going)
	local goal = me and point and E.World(point)
	if not goal then return nil end
	local pace, distance = 1 / Speed(), E.Distance(me, point)
	local from, to = { world = me, zone = E.here and not E.here.place.instance and E.here.place.id or nil }, { world = goal, zone = PlaceOf(point[1]) or nil }
	-- how long it takes without any ride
	local straight = distance and Yards(from, to, distance) * pace
	if straight and straight < FAR then return nil end
	if straight and ns.Path and ns.Path.Between then ns.Path.Between(me, goal, true) end
	local time, rides = Quickest(from, to, pace)
	local worth = going and 0 or WORTH_FLIGHT
	for _, ride in ipairs(not going and rides or {}) do if ride.kind ~= "flight" then worth = WORTH_IT end end
	if time and straight and straight - time < worth then time, rides = straight, {} end
	local name, inn = nil, nil
	if ns.db.hearth and HearthReady() then name, inn = E.Inn() end
	if inn and StaysThere(me, inn, goal) then
		local quick, way = Quickest(from, to, pace, inn, name)
		if quick and way[1] and way[1].kind == "hearth" and (not time or time - quick >= HEARTH_WORTH) then rides = way end
	end
	return rides and rides[1] and rides or nil
end
-- "Fly from Kargath to Hammerfall"
function E.RideText(ride)
	if ride.kind == "hearth" then return "Use your Hearthstone to " .. ride.to.name end
	-- (flight paths are called "Town, Zone")
	local from, to = ride.from.name:match("^[^,]+"), ride.to.name:match("^[^,]+")
	if ride.kind == "flight" then return "Fly from " .. from .. " to " .. to end
	return "Take the " .. ride.kind .. " from " .. from .. " to " .. to
end

---------------------------------------------------------------------------
-- Search through every zone and dungeon
---------------------------------------------------------------------------
E.SEARCH_FROM = 3 -- letters
local MAX_FOUND = 80
local index, asked, askedAll -- index: list of { o, place }
function E.ForgetIndex()
	index, asked, askedAll, masters = nil, nil, nil, nil
end
local function QuestName(id)
	local saved = _G.AllTheThingsAD and _G.AllTheThingsAD.QuestNames
	return ns.Text(C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) or ns.Text(saved and saved[id])
end
-- A name only when it's there already. E.Name would ask the server, and this goes through thousands
local function KnownName(o)
	if o.key == "questID" then return QuestName(o.questID) end
	if o.itemID then return ns.Text(C_Item.GetItemNameByID(math.floor(o.itemID))) end
	local ok, name = pcall(function() return o.name end)
	return ok and Loaded(name) or nil
end
-- Everyone who has something to do with it: quest givers, enemies, vendors
local function People(o)
	local list, known = {}, ns.att.GetKnownNPCName
	if not known then return "" end
	local function Add(id)
		local name = type(id) == "number" and id > 0 and #list < 6 and ns.Text(known(id))
		if name then list[#list + 1] = name end
	end
	for _, id in IDs(o.qg, o.qgs) do Add(id) end
	for _, id in IDs(o.cr, o.crs) do Add(id) end
	for _, provider in ipairs(o.providers or {}) do if provider[1] == "n" then Add(provider[2]) end end
	local parent = o.parent
	for _ = 1, 3 do
		if not parent then break end
		if parent.key == "npcID" then Add(parent.npcID) end
		for _, id in IDs(parent.cr, parent.crs) do Add(id) end
		parent = parent.parent
	end
	return table.concat(list, "\n")
end
local function BuildIndex()
	local list, seen = {}, {}
	for _, place in ipairs(E.AllPlaces()) do
		E.Visit(place, function(o)
			local key = o.sourceID and ("sourceID:" .. o.sourceID) or E.Key(o)
			if seen[key] or E.Collected(o) then return end
			local ok, gone = pcall(Gone, o)
			if ok and gone then return end
			seen[key] = true
			list[#list + 1] = { o = o, place = place, key = key }
		end)
	end
	return list
end
-- Item and quest names come from the server. Ask for the missing ones a few at a time, once per session.
local function AskNames()
	if asked then return end
	asked = 0
	local mine = index
	local function Some()
		if index ~= mine then return end -- there is a new list by now
		local sent = 0
		while asked < #index and sent < 20 do
			asked = asked + 1
			local o = index[asked].o
			if not KnownName(o) then
				if o.itemID and C_Item.RequestLoadItemDataByID then
					C_Item.RequestLoadItemDataByID(math.floor(o.itemID))
					sent = sent + 1
				elseif o.key == "questID" and C_QuestLog.RequestLoadQuestByID then
					C_QuestLog.RequestLoadQuestByID(o.questID)
					sent = sent + 1
				end
			end
		end
		if asked < #index then C_Timer.After(0.1, Some) else askedAll = true end
	end
	Some()
end
-- nil when all names are known, else how far it is: 0 to 1
function E.NamesProgress() return index and not askedAll and #index > 0 and (asked or 0) / #index or nil end
E.found = nil -- { text, things, more }
function E.Search(text)
	if #text < E.SEARCH_FROM then
		E.found, E.searching = nil, nil
		return
	end
	E.searching = text
	ns.Job("search", function()
		index = index or BuildIndex()
		local hits, more = {}, 0
		for _, entry in ipairs(index) do
			ns.Breathe()
			if not entry.name then
				local name = KnownName(entry.o)
				entry.name = name and name:lower()
			end
			if not entry.people or not entry.name then entry.people = People(entry.o):lower() end
			local named = entry.name and entry.name:find(text, 1, true)
			if (named or entry.people:find(text, 1, true)) and not E.Collected(entry.o) then
				if #hits < MAX_FOUND * 4 then hits[#hits + 1] = { entry = entry, named = named and true or false } else more = more + 1 end
			end
		end
		local things = {}
		for _, hit in ipairs(hits) do
			ns.Breathe()
			local ok, thing = pcall(E.Describe, hit.entry.o)
			if ok then
				thing.key, thing.place, thing.named = hit.entry.key, hit.entry.place, hit.named
				things[#things + 1] = thing
			end
		end
		-- what is called that comes before what comes from someone called that, and what can be done now before the rest
		table.sort(things, function(a, b)
			if a.named ~= b.named then return a.named end
			local left, right = E.STATUS[a.status].order, E.STATUS[b.status].order
			if left ~= right then return left < right end
			return a.key < b.key
		end)
		while #things > MAX_FOUND do
			table.remove(things)
			more = more + 1
		end
		return { text = text, things = things, more = more }
	end, function(result)
		E.found, E.searching = result, nil
		AskNames()
		ns.Fire("FOUND")
		-- names keep coming in: look again until all have been asked for
		if E.NamesProgress() then
			ns.Debounce("searchagain", 2, function()
				if E.found and E.found.text == text and not E.searching then E.Search(text) end
			end)
		end
	end)
end
