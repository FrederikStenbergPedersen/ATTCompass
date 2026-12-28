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
	points  = { order = 5.5, label = "Needs more Legacy points" },
	rep     = { order = 6, label = "Needs reputation" },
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
			world = { continent, north, west }
		end
		worldCache[key] = world
	end
	return world or nil
end
function E.PlayerWorld()
	if UnitPosition then
		local north, west, _, continent = UnitPosition("player")
		north, west, continent = ns.Num(north), ns.Num(west), ns.Num(continent)
		if north and west and continent then return { continent, north, west } end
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
				return { continent, north, west }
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
-- Who takes the finished quest: "n" or "o", id
function Q.TurnIn(questID)
	local db = QuestieModule("QuestieDB")
	if not db then return nil end
	local ok, finishers = pcall(db.QueryQuestSingle, questID, "finishedBy")
	if not ok or type(finishers) ~= "table" then return nil end
	if finishers[1] and finishers[1][1] then return "n", finishers[1][1] end
	if finishers[2] and finishers[2][1] then return "o", finishers[2][1] end
end

-- Where an unfinished quest takes you
function Q.Objective(questID)
	local db = QuestieModule("QuestieDB")
	if not db then return nil end
	local ok, objectives = pcall(db.QueryQuestSingle, questID, "objectives")
	if not ok or type(objectives) ~= "table" then return nil end
	for index, kind in ipairs({ "n", "o" }) do
		for _, target in ipairs(type(objectives[index]) == "table" and objectives[index] or {}) do
			local points = type(target) == "table" and target[1] and SpawnPoints(kind, target[1])
			if points then return points end
		end
	end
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
local function ReadyToTurnIn(id)
	local check = ns.att.IsQuestReadyForTurnIn or C_QuestLog.ReadyForTurnIn
	return check and check(id) and true or false
end
local function Done(id) return ns.att.IsQuestFlaggedCompleted(id) and true or false end
local function FindQuest(id)
	return ns.att.SearchForObject("questID", id, "key") or ns.att.SearchForObject("questID", id, "field")
end

-- Quests which still have to be done before this one is offered
function E.Missing(quest)
	local missing, count = {}, 0
	for _, id in IDs(quest.sourceQuest, quest.sourceQuests) do
		count = count + 1
		if not Done(id) then
			local source = FindQuest(id)
			-- breadcrumbs are optional, and one this character can never take isn't in the way
			if source and not source.isBreadcrumb and not source.locked and not source.altcollected
				and ns.att.CurrentCharacterFilters(source) then
				missing[#missing + 1] = source
			end
		end
	end
	if count - #missing >= (quest.sqreq or count) then return {} end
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
local function ReputationNeeded(o)
	local need = o.minReputation
	if type(need) ~= "table" or not need[1] then return nil end
	if need[2] and (Reputation(need[1]) or 0) >= need[2] then return nil end
	return FactionName(need[1])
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
local STANDING_FROM = { -42000, -6000, -3000, 0, 3000, 9000, 21000, 42000 }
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
local function OtherSide(npc)
	local side = type(npc) == "number" and SideOf(npc)
	return side and side ~= MySide() and side or nil
end
-- The other side's NPC, when that is the only one to get this from. Enemies are fine: those you can defeat.
local function WrongSide(o)
	local function All(one, many)
		local first
		for _, npc in IDs(one, many) do
			if not OtherSide(npc) then return nil end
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
	return sold and npc and OtherSide(npc) and npc or nil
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
function E.QuestStatus(quest)
	local id = quest.questID
	if OnQuest(id) then return ReadyToTurnIn(id) and "turnin" or "active" end
	if quest.locked then return "locked", "You made a choice that closed this quest off." end
	if #E.Missing(quest) > 0 then return "blocked" end
	local level = LevelNeeded(quest)
	if level > (ns.Num(UnitLevel("player")) or 1) then return "level", "Come back at level " .. level .. "." end
	local points = LegacyNeeded(quest)
	if points then
		local have = E.LegacyPoints()
		if not have then return "points", "This needs " .. points .. " Legacy points." end
		if have < points then return "points", "This needs " .. points .. " Legacy points. You have " .. have .. "." end
	end
	local faction = ReputationNeeded(quest)
	if faction then return "rep", "You need a better standing with " .. faction .. "." end
	return "ready"
end

---------------------------------------------------------------------------
-- Where to go for a Thing. Fills in: points, who, whoKey, verb
---------------------------------------------------------------------------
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
	return thing.points ~= nil
end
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

-- Where the current step of a quest is
PlaceQuest = function(thing, quest)
	thing.status, thing.reason = E.QuestStatus(quest)
	local id = quest.questID
	if thing.status == "turnin" then
		thing.verb = "Turn in to"
		local kind, target = Q.TurnIn(id)
		if kind and UsePlace(thing, kind, target) then return end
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
		for _, child in ipairs(quest.g or {}) do
			if child.key == "objectiveID" and not finished[child.objectiveID] then
				local place = {}
				place.points = CoordPoints(child.coords)
				if not place.points then
					if not UseCreatures(place, child) then UseProviders(place, child) end
				end
				if place.points then
					thing.points, thing.who, thing.whoKey, thing.several = place.points, place.who, place.whoKey, place.several
					thing.whoKey = "q" .. id
					return
				end
			end
		end
		thing.points = GamePoints(id) or Q.Objective(id)
		thing.note = "Follow your quest log for the exact objectives."
		thing.whoKey = "q" .. id
		return
	end
	thing.verb = thing.verb or "Pick up from"
	for _, npc in IDs(quest.qg, quest.qgs) do
		thing.whoKey, thing.whoKind, thing.whoID, thing.who = "n" .. npc, "n", npc, E.NPCName(npc)
		break
	end
	thing.points = CoordPoints(quest.coords)
	if thing.points and thing.whoKey then return end
	if thing.whoKey then UsePlace(thing, "n", thing.whoID) return end
	if UseProviders(thing, quest) then return end
	-- started by an item: go where the item is
	for _, item in IDs(quest.qs, quest.qss) do
		thing.verb, thing.startItem = "Starts from an item:", item
		for _, source in ipairs(ns.att.SearchForObject("itemID", item, "field", true) or {}) do
			-- (the quest itself is listed under its starting item too)
			if source.key ~= "questID" then
				thing.points = CoordPoints(source.coords)
				if not thing.points then UseCreatures(thing, source) end
				if not thing.points then UseProviders(thing, source) end
				local parent = source.parent
				if not thing.points and parent and parent.key ~= "questID" and parent.key ~= "mapID" then
					thing.points = CoordPoints(parent.coords)
				end
				if thing.points then return end
			end
		end
	end
end

-- Everything there is to know about one uncollected Thing
function E.Describe(o)
	local thing = { key = E.Key(o), o = o, kind = Kind(o) }
	if o.key == "questID" then
		PlaceQuest(thing, o)
		-- no position of its own: the dungeon it is listed under has an entrance
		local parent = not thing.points and thing.status ~= "active" and o.parent
		while parent do
			if parent.key == "instanceID" then
				thing.points = CoordPoints(parent.coords)
				thing.note = "This one is inside " .. (E.Name(parent)) .. ". The position is its entrance."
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
			if thing.verb == "Buy from" and faction then
				thing.status, thing.reason = "rep", "You need a better standing with " .. faction .. "."
			elseif thing.kind ~= "look" and level > (ns.Num(UnitLevel("player")) or 1) then
				thing.status, thing.reason = "level", "Come back at level " .. level .. "."
			elseif thing.roam and not thing.points then
				thing.status, thing.reason = "roam", "Can drop from many enemies here. Not worth hunting on its own."
			else
				thing.status = "ready"
			end
		end
	end
	-- something for another character? (not what is already in this one's quest log)
	if thing.status ~= "active" and thing.status ~= "turnin" and (thing.status ~= "locked" or AccountMode()) then
		local lacks = Lacking(o)
		if not lacks and thing.status == "locked" and AccountMode() then lacks = { missed = true } end
		if lacks then
			local quest = thing.viaQuest or o.key == "questID" and o or nil
			thing.status, thing.reason = "other", OtherReason(lacks, quest and quest.questID)
			return thing
		end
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
	if o.key == "questID" then return o.locked and not OnQuest(o.questID) and true or false end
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
	local report = { place = place, total = 0, have = 0, other = 0, gone = 0, errors = 0, things = {}, kinds = {} }
	local seen, index = {}, {}
	E.Visit(place, function(o)
		local key = E.Key(o)
		if o.sourceID then key = "sourceID:" .. o.sourceID end
		local known = seen[key]
		if known == nil then
			known = o.collected and true or false
			seen[key] = known
			-- (the numbers only cover the kinds you chose to see)
			if Wanted(Kind(o)) then
				local kind = Kind(o)
				local part = report.kinds[kind] or { have = 0, total = 0, other = 0 }
				report.kinds[kind] = part
				report.total, part.total = report.total + 1, part.total + 1
				if known then report.have, part.have = report.have + 1, part.have + 1 end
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
	-- a slip here and there is one odd entry in ATT; when nothing can be read, something is really wrong
	if report.errors > 0 and #report.things == 0 then error(ns.lastError, 0) end
	-- what can never be had any more doesn't count, or no zone could ever be finished
	for _, thing in ipairs(report.things) do
		if thing.status == "locked" and Wanted(thing.kind) then
			report.gone = report.gone + 1
			report.total = report.total - 1
			report.kinds[thing.kind].total = report.kinds[thing.kind].total - 1
		elseif thing.status == "other" and Wanted(thing.kind) then
			-- part of the zone, but not of what this character can finish
			report.other = report.other + 1
			report.kinds[thing.kind].other = report.kinds[thing.kind].other + 1
		end
	end
	return report
end
-- Just the counts, for the list of all zones
function E.Count(place)
	local result = { place = place, total = 0, have = 0, other = 0, ready = 0, kinds = {} }
	local seen = {}
	E.Visit(place, function(o)
		local key = o.sourceID and ("sourceID:" .. o.sourceID) or E.Key(o)
		local kind = Kind(o)
		-- (one source being closed off doesn't matter when there is another)
		if seen[key] == true or not Wanted(kind) then return end
		local new, other = seen[key] == nil, false
		if not o.collected then
			local ok, gone = pcall(Gone, o)
			if ok and gone then return end
			ok, other = pcall(ForOther, o)
			other = ok and other
		end
		local part = result.kinds[kind] or { have = 0, total = 0, other = 0 }
		result.kinds[kind] = part
		if new then
			result.total, part.total = result.total + 1, part.total + 1
			if other then result.other, part.other = result.other + 1, part.other + 1 end
		elseif not other then
			-- there is a source for this character after all
			result.other, part.other = result.other - 1, part.other - 1
		end
		seen[key] = other and "other" or true
		if other then return end
		if o.collected then
			result.have, part.have = result.have + 1, part.have + 1
		else
			if kind == "explore" or kind == "flight" then
				if o.coords and not Lacking(o) then result.ready = result.ready + 1 end
			elseif kind == "quest" then
				local ok, status = pcall(E.QuestStatus, o)
				if ok and E.STATUS[status].doable and not (status == "ready" and Lacking(o)) then result.ready = result.ready + 1 end
			end
		end
	end)
	return result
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

-- Lower is better, in "yards worth walking"
local EFFORT = { quest = 0, explore = 0, flight = -150, special = 250, recipe = 350, look = 450, other = 350 }
local function Score(stop)
	-- what the arrow can lead to comes before what it can't
	local score = stop.distance or stop.point and 500000 or 1000000
	if stop.away then score = score + 100000 end -- first what is in this zone
	local best = math.huge
	for _, thing in ipairs(stop.things) do
		local effort = EFFORT[thing.kind] or 300
		if thing.viaQuest then effort = 0 end
		if thing.status == "turnin" then effort = -900
		elseif thing.status == "active" then effort = 150
		elseif thing.rare then effort = effort + 500 end
		best = math.min(best, effort)
	end
	score = score + best
	score = score - math.min(#stop.things - 1, 6) * 90
	score = score - math.min(stop.unlocks, 6) * 70
	return score
end

function E.Hidden(thing) return ns.char.hidden and ns.char.hidden[thing.key] end

local function ByScore(a, b)
	if a.score ~= b.score then return a.score < b.score end
	return a.key < b.key
end
-- Groups what can be done now by where it is: one NPC with three quests is one stop
function E.Stops(report, from)
	local stops, byKey = {}, {}
	local unlocks = {}
	for _, thing in ipairs(report.things) do
		ns.Breathe()
		if thing.status == "blocked" then
			local quest = thing.viaQuest or thing.o
			local ok, chain = pcall(E.Chain, quest)
			local first = ok and chain[1]
			if first and first ~= quest and not thing.viaQuest then unlocks[first.questID] = (unlocks[first.questID] or 0) + 1 end
		end
	end
	for _, thing in ipairs(report.things) do
		local inDungeon = report.place.instance and thing.status == "dungeon"
		local usable = (E.STATUS[thing.status].doable and (thing.points or thing.status == "active" or thing.status == "turnin")) or inDungeon
		if usable and ns.db.kinds[thing.kind] ~= false and not E.Hidden(thing) then
			local key = thing.whoKey
			if not key then
				local point = thing.points and thing.points[1]
				key = thing.kind == "explore" and thing.key or point and ("p%d:%.1f:%.1f"):format(point[1], point[2], point[3]) or thing.key
			end
			if thing.status == "active" then key = "active:" .. key end
			local stop = byKey[key]
			if not stop then
				stop = { key = key, things = {}, unlocks = 0, who = thing.who, lead = thing, points = thing.points }
				byKey[key] = stop
				stops[#stops + 1] = stop
			end
			stop.things[#stop.things + 1] = thing
			stop.points = stop.points or thing.points
			local new, old = E.STATUS[thing.status].order, E.STATUS[stop.lead.status].order
			if new < old or (new == old and thing.kind == "quest" and stop.lead.kind ~= "quest") then stop.lead = thing end
			if thing.o.key == "questID" then stop.unlocks = stop.unlocks + (unlocks[thing.o.questID] or 0) end
		end
	end
	for index, stop in ipairs(stops) do
		ns.Breathe()
		-- (a dungeon only has a position for its entrance: no use once inside)
		if report.place.instance then stop.points = nil end
		stop.point, stop.distance = E.Nearest(stop.points, from)
		-- some quests of a zone start somewhere else, and a finished one can belong anywhere
		stop.away = not report.place.instance and (stop.lead.elsewhere or stop.point and PlaceOf(stop.point[1]) ~= report.place.id) and true or false
		stop.score = report.place.instance and index or Score(stop)
		stop.place = report.place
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
-- Puts the steps of this zone in the order of a short walk through all of them; the others follow.
-- Always to the nearest one first, then undoing detours until there are none left.
function E.Route(stops, from, first)
	local open, route, rest = {}, {}, {}
	for _, stop in ipairs(stops) do
		if stop.distance and not stop.away then open[#open + 1] = stop else rest[#rest + 1] = stop end
	end
	local spot = {} -- of the spots a step can be done at: the one closest to the step before
	local at = from
	while #open > 0 do
		local best, bestDistance, bestPoint
		for index, stop in ipairs(open) do
			local point, distance = E.Nearest(stop.points, at)
			if distance and first and stop.key == first and #route == 0 then best, bestPoint = index, point break end
			if distance and (not bestDistance or distance < bestDistance) then best, bestDistance, bestPoint = index, distance, point end
		end
		if not best then break end
		local stop = table.remove(open, best)
		route[#route + 1] = stop
		spot[stop] = E.World(bestPoint)
		at = spot[stop]
		ns.Breathe()
	end
	for _, stop in ipairs(open) do rest[#rest + 1] = stop end
	local function Leg(i, j)
		local a, b = i == 0 and from or spot[route[i]], route[j] and spot[route[j]]
		if not b then return 0 end
		return math.sqrt((a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
	end
	local fixed = first and route[1] and route[1].key == first and 2 or 1
	for _ = 1, 20 do
		local better = false
		for i = fixed, #route - 1 do
			ns.Breathe()
			for j = i + 1, #route do
				-- walk the part from i to j the other way round
				local saved = Leg(i - 1, i) + Leg(j, j + 1) - Leg(i - 1, j)
				if route[j + 1] then
					local a, b = spot[route[i]], spot[route[j + 1]]
					saved = saved - math.sqrt((a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
				end
				if saved > 1 then
					local low, high = i, j
					while low < high do
						route[low], route[high] = route[high], route[low]
						low, high = low + 1, high - 1
					end
					better = true
				end
			end
		end
		if not better then break end
	end
	for _, stop in ipairs(route) do stop.routed = true end
	for _, stop in ipairs(rest) do
		stop.routed = nil
		route[#route + 1] = stop
	end
	Number(route)
	return route
end

-- Finished quests in the log which belong to other zones still deserve a stop
local function AddFinishedQuests(report)
	if not (C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo) then return end
	local listed = {}
	for _, thing in ipairs(report.things) do listed[thing.key] = true end
	for index = 1, (C_QuestLog.GetNumQuestLogEntries()) or 0 do
		local info = C_QuestLog.GetInfo(index)
		local id = info and not info.isHeader and ns.Num(info.questID)
		if id and id > 0 and not listed["questID:" .. id] and ReadyToTurnIn(id) then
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
function E.Percent(count)
	local mine = count.total - count.other
	if mine <= 0 or count.have >= mine then return "100%" end
	return ("%.1f%%"):format(math.floor(count.have / mine * 1000) / 10) -- never rounded up to 100
end
function E.Forget()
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
-- Only what can be walked to: the rest stays in the list
local function TourSteps(skippedToo)
	local steps = {}
	for _, stop in ipairs(E.tourStops or {}) do
		if stop.points and not stop.away and (skippedToo or not Skipped(stop)) then steps[#steps + 1] = stop end
	end
	return steps
end
function E.TourLeft() return #TourSteps() end
function E.StartTour(place)
	ns.char.tour = { id = place.id, map = place.map, name = place.name }
	E.tourStops, E.tourEmpty = nil, nil
	E.target, E.pinned = nil, false
	ns.db.arrow = true
	ns.Changed(0)
end
function E.StopTour()
	ns.char.tour, E.tourStops = nil, nil
	if not E.pinned then E.target = nil end
	ns.Changed(0)
end
local function FirstStop()
	if E.Tour() then return TourSteps()[1] end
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
local function ChooseTarget(samePlace)
	local old, first = E.target, FirstStop()
	local tour = E.Tour()
	if old then
		local list = E.stops or {}
		if tour then
			list = TourSteps()
			if E.pinned then for _, stop in ipairs(E.stops or {}) do list[#list + 1] = stop end end
		end
		for _, stop in ipairs(list) do
			if stop.key == old.key and not Skipped(stop) and (E.pinned or samePlace or tour) then
				if not E.pinned and first and not tour then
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
			-- this step is done: move on to the next one towards what was asked for
			local goal = old.goal
			if goal and not goal.o.collected and not (goal.o.key == "questID" and Done(goal.o.questID)) then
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
end
-- Whether a step picked by hand is over: the Thing is collected, or its quest moved on (accepted, finished, handed in)
function E.TargetDone(stop)
	local thing = stop.lead
	local quest = thing.viaQuest or (thing.o.key == "questID" and thing.o) or nil
	if thing.o.collected then return true end
	if not quest then return false end
	return Done(quest.questID) or E.QuestStatus(quest) ~= thing.status
end

-- What was collected since the last look at this zone
local function Finished(old, report)
	local done = {}
	for _, thing in ipairs(old.things) do
		if Wanted(thing.kind) and thing.o.collected then done[#done + 1] = thing end
	end
	if #done > 0 then ns.Fire("DONE", done, report) end
end
local function Ordered(stops, from)
	if not from then return stops end
	return E.Route(stops, from, not E.pinned and E.target and E.target.key or nil)
end
local scanning, again
function E.Refresh()
	if not ns.ready then return end
	-- let a running look at this zone finish: starting over each time could go on forever
	if ns.JobRunning("here") and scanning == ns.att.CurrentMapID then again = true return end
	scanning, again = ns.att.CurrentMapID, false
	ns.Job("here", function()
		local place, tour, report = E.PlaceForMap(ns.att.CurrentMapID), ns.char.tour, nil
		local me = E.PlayerWorld()
		if place then
			report = E.Scan(place)
			AddFinishedQuests(report)
			report.stops = E.Stops(report, me)
			if tour and tour.id == place.id then
				report.stops = Ordered(report.stops, me)
				return { here = report, tour = tour, steps = report.stops }
			end
		end
		-- the route goes on in another zone
		if tour and not (place and place.instance) then
			local other = E.PlaceForMap(tour.map)
			return { here = report, tour = tour, steps = other and Ordered(E.Stops(E.Scan(other), me), me) or {} }
		end
		return { here = report }
	end, function(result)
		local report, tourDone = result.here, nil
		if result.tour and result.tour == ns.char.tour then
			E.tourStops = result.steps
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
		if report then E.reports[report.place.id] = report end
		if same then Finished(old, report) end
		if tourDone then ns.Fire("TOURDONE", tourDone) end
		ChooseTarget(same)
		ns.Fire("UPDATED")
		ns.Fire("TARGET")
		if again then ns.Changed(1) end
	end)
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
function E.Follow()
	local report = E.here
	if not report or report.place.instance or ns.JobRunning("here") then return end
	local me = E.PlayerWorld()
	if not me then return end
	if lastFollowed and lastFollowed[1] == me[1] and (lastFollowed[2] - me[2]) ^ 2 + (lastFollowed[3] - me[3]) ^ 2 < 225 then return end
	lastFollowed = me
	for _, stop in ipairs(E.stops) do
		stop.point, stop.distance = E.Nearest(stop.points, me)
		stop.score = Score(stop)
	end
	for _, stop in ipairs(not E.OnTour() and E.tourStops or {}) do stop.point, stop.distance = E.Nearest(stop.points, me) end
	-- (a route keeps its order until a step is done)
	if not E.OnTour() then table.sort(E.stops, ByScore) end
	local before = E.target
	ChooseTarget(true)
	if E.target ~= before then ns.Fire("TARGET") end
	ns.Fire("MOVED")
end
ns.On("READY", function()
	local function Again()
		E.Follow()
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
		if count.ready > 0 and not count.place.instance and not (E.here and E.here.place.id == count.place.id) then
			local distance = E.Distance(me, { count.place.map, 50, 50 })
			local worth = math.min(count.ready, 40) * (distance and 1 / (1 + distance / 3000) or 0.12)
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
	}
end
-- Whether the arrow points at this stop. A step picked elsewhere in the window can be part of it.
function E.IsTarget(stop)
	local target = E.target
	if not (target and ns.db.arrow) then return false end
	if target.key == stop.key then return true end
	for _, thing in ipairs(stop.things) do if thing.key == target.lead.key then return true end end
	return false
end
E.First = FirstStop
function E.SetTarget(stop)
	E.target, E.pinned = stop, stop ~= nil
	if stop then
		ns.session.skipped[stop.key] = nil
		Number(E.tourStops)
		stop.point, stop.distance = E.Nearest(stop.points, E.PlayerWorld())
		ns.db.arrow = true
	end
	ns.Fire("TARGET")
end
function E.SkipTarget()
	if E.target then ns.session.skipped[E.target.key] = true end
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
-- Back from a step picked by hand to what the arrow did before
function E.Unpin()
	if not E.Tour() then return E.StopGuiding() end
	E.target, E.pinned = FirstStop(), false
	ns.Fire("TARGET")
	ns.Changed(0)
end
-- Puts the arrow away and drops whatever it was pointing to
function E.StopGuiding()
	ns.char.tour, E.tourStops = nil, nil
	E.target, E.pinned = nil, false
	ns.db.arrow = false
	ns.Fire("TARGET")
	ns.Changed(0)
end

-- What to do at a stop, in one sentence
function E.Instruction(stop)
	local lead, count = stop.lead, #stop.things
	local who = stop.who or lead.who
	if lead.kind == "explore" then return "Explore " .. (E.Name(lead.o)) end
	if lead.status == "turnin" then return "Turn in to " .. (who or "the quest giver") end
	if lead.status == "active" then return "Finish " .. (E.Name(lead.viaQuest or lead.o)) end
	if lead.instance then return "Defeat " .. (who or "enemies") end
	if lead.startItem then
		local name = C_Item and C_Item.GetItemNameByID and ns.Text(C_Item.GetItemNameByID(lead.startItem))
		return "Find " .. (name or "the item that starts the quest")
	end
	if lead.kind == "quest" or lead.viaQuest then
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
-- Exactly what to get or do there: { name, cost } each, for the arrow
function E.Goods(stop)
	local goods, seen = {}, {}
	local function Add(name, cost)
		if seen[name] then return end
		seen[name] = true
		goods[#goods + 1] = { name = name, cost = cost }
	end
	-- a quest in progress: what is still missing for it
	local lead = stop.lead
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
		if quest then Add((E.Name(quest)))
		elseif thing.kind ~= "explore" and thing.kind ~= "flight" then
			local cost = thing.verb == "Buy from" and ns.Num(thing.o.cost)
			Add((E.Name(thing.o)), cost and cost > 0 and cost or nil)
		end
	end
	-- (the title already says it)
	if #goods == 1 and E.Instruction(stop):find(goods[1].name, 1, true) and not goods[1].cost then return {} end
	return goods
end
function E.Summary(stop)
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
local WALK, FLY, BOARD_FLIGHT, BOARD_LINE = 1 / 11, 1 / 28, 20, 200
local FAR, WORTH_IT = 1200, 60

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
		if master.o.saved then known[#known + 1] = { world = master.world, flight = true, name = (E.Name(master.o)), point = master.point } end
	end
	return known
end
-- The quickest way from one place in the world to a point: a list of rides, or nil when it's best to just walk there.
-- Every ride has kind, from and to; from.world is where to board.
function E.Journey(me, point)
	local goal = me and point and E.World(point)
	if not goal then return nil end
	local straight = E.Distance(me, point)
	if straight and straight < FAR then return nil end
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
	local start, finish = { world = me, time = 0 }, { world = goal }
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
					time = distance * WALK
					if here.flight and node.flight and distance * FLY + BOARD_FLIGHT < time then time, ride = distance * FLY + BOARD_FLIGHT, "flight" end
				end
				if here.over == node and (not time or BOARD_LINE < time) then time, ride = BOARD_LINE, here.line end
				if time and (not node.time or here.time + time < node.time) then
					node.time, node.from, node.ride = here.time + time, here, ride
				end
			end
		end
	end
	if not finish.time or straight and straight * WALK - finish.time < WORTH_IT then return nil end
	local rides, node = {}, finish
	while node.from do
		if node.ride then table.insert(rides, 1, { kind = node.ride, from = node.from, to = node }) end
		node = node.from
	end
	return rides[1] and rides or nil
end
-- "Fly from Kargath to Hammerfall"
function E.RideText(ride)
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
			if seen[key] or o.collected then return end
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
			if (named or entry.people:find(text, 1, true)) and not entry.o.collected then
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
