-- The small arrow on screen: one step at a time, always telling you what to do when you get there.
local _, ns = ...
local T, E = ns.Theme, ns.Engine
local C = T.color
local A = {}
ns.Arrow = A

local ARRIVED, AROUND, DETOUR = 12, 80, 60 -- yards
local hud, point, nextLook
local atan2 = math.atan2

-- Our own arrow, the one picture that isn't the game's, or a sign when there is no direction to give
local ART = {
	Arrow = { nil, "Interface\\AddOns\\ATTCompass\\arrow.tga", 64 },
	Pin = { "Waypoint-MapPin-Untracked", "Interface\\Minimap\\Ping\\ping5", 54 },
	-- (a place, not a tick: being there is not the same as being done)
	Here = { "Waypoint-MapPin-Tracked", "Interface\\Minimap\\Ping\\ping5", 58 },
}
local shown
local function Show(name, turn)
	if shown ~= name then
		shown = name
		-- (a map sign is cut from a larger picture: back to the whole of it first)
		hud.icon:SetTexCoord(0, 1, 0, 1)
		T.Art(hud.icon, ART[name][1], ART[name][2])
		hud.icon:SetSize(ART[name][3], ART[name][3])
	end
	hud.icon:SetRotation(turn or 0)
end

-- Which way we face. Some places keep it secret: then it's the way we last walked.
local last, heading
local function Facing(me)
	local facing = ns.Num(GetPlayerFacing and GetPlayerFacing())
	if last and me and last[1] == me[1] then
		local north, west = me[2] - last[2], me[3] - last[3]
		if north * north + west * west > 4 then
			heading = atan2(west, north)
			last = me
		end
	else
		last, heading = me, nil
	end
	return facing or heading
end
-- The ride to take when the step is far away. Looked up now and then: it rarely changes
local rides, nextPlan, ridesTo
local function Ride(me)
	if UnitOnTaxi and UnitOnTaxi("player") then return nil end
	if GetTime() >= (nextPlan or 0) then
		nextPlan = GetTime() + 3
		local ok, way = pcall(E.Journey, me, point, rides ~= nil and ridesTo == E.target.key)
		rides = ok and way or nil
		ridesTo = E.target.key
		if not ok then ns.lastError = tostring(way) end
	end
	return rides and rides[1]
end
-- The ride for this step, unless you said you would rather walk
local function Wanted(stop, me) return ns.db.travel and ns.session.walk ~= stop.key and Ride(me) or nil end
local SIDES = { "north", "north-west", "west", "south-west", "south", "south-east", "east", "north-east" }

-- Somebody who walks around: first to the closest part of the way they walk, then along it, to the end and back, until
-- you have found them. Returns where to go, and whether you are on their way.
local SMALL, AHEAD, LOST, SEEN = 40, 25, 55, 20 -- yards, yards, yards, seconds
local AMBLES = "Walks around here"
local walk
local function Away(spot, me) return math.sqrt((spot[2] - me[2]) ^ 2 + (spot[3] - me[3]) ^ 2) end
local function Closest(paths, me)
	local best, least, at
	for _, path in ipairs(paths) do
		for index, spot in ipairs(path) do
			local distance = spot[1] == me[1] and Away(spot, me)
			if distance and (not least or distance < least) then best, least, at = path, distance, index end
		end
	end
	return best, at, least
end
function A.Follow(stop, me)
	local paths = me and E.Walks(stop)
	if not paths then walk = nil return nil end
	local id = stop.lead.whoID
	if not walk or walk.id ~= id then walk = { id = id } end
	if E.Sees(id) then walk.seen = GetTime() end
	if walk.seen and GetTime() - walk.seen < SEEN then return nil, true, true end
	local path = walk.path
	if not path or path[walk.goal][1] ~= me[1] or Away(path[walk.goal], me) > LOST then
		local best, at, distance = Closest(paths, me)
		if not best then return nil end
		if distance > ARRIVED then return best[at], false end
		-- the short end first. Walking away from where the arrow points? Then that way it is
		if path == best then walk.way = -walk.way
		else walk.way = not best.loop and at <= #best / 2 and -1 or 1 end
		walk.path, walk.goal, path = best, at, best
	end
	if path.length < SMALL then return nil, true end
	-- a spot a little ahead, and the next one as soon as you are close: a way that doubles back can't confuse it
	for _ = 1, #path do
		if Away(path[walk.goal], me) >= AHEAD then break end
		local following = walk.goal + walk.way
		if path.loop then following = (following - 1) % #path + 1
		elseif not path[following] then
			walk.way = -walk.way
			following = walk.goal + walk.way
		end
		walk.goal = following
	end
	return path[walk.goal], true
end

-- The closest spot of a step. On your way to one you keep it: the way around a mountain first brings you closer to others,
-- and the arrow would send you back and forth. Unless one is right next to you
local BESIDE = 30
local held
local function Choose(stop, me)
	local best, distance = E.Nearest(stop.points, me)
	if held and held.key == stop.key and held.spot ~= best and me and not (distance and distance <= BESIDE) then
		for _, spot in ipairs(stop.points or {}) do
			if spot[1] == held.spot[1] and spot[2] == held.spot[2] and spot[3] == held.spot[3] then
				local world = E.World(spot)
				if world and ns.Path.Lead(me, world) and (E.Distance(me, spot) or 0) > ARRIVED then return spot end
				break
			end
		end
	end
	held = best and { key = stop.key, spot = best } or nil
	return best
end
-- (for the map, which marks the same spot)
function A.Point() return point end

function A.Tick()
	local stop = E.target
	if not stop then return end
	local me = E.PlayerWorld()
	-- several spawns or a moving player: the closest one can change
	if not point or #(stop.points or {}) > 1 and GetTime() >= (nextLook or 0) then
		point = Choose(stop, me)
		nextLook = GetTime() + 1
	end
	local place = point and E.MapName(point[1])
	local distance = E.Distance(me, point)
	local facing = Facing(me)
	-- far away: first to the flight master, boat or zeppelin
	local to, words, near = point and E.World(point), place and T.Hex(C.faint) .. place .. "|r", ARRIVED
	-- (the list already says what and where)
	if ns.db.nearby and E.here and place == E.here.place.name then words = "" end
	local ride = me and to and Wanted(stop, me)
	-- your Hearthstone lies next to the arrow while it is the way to go
	local hearth = ride and ride.kind == "hearth" or false
	A.ride = ride
	if ride then E.riding = stop.key end
	-- the box of your step says it too
	local said = ride and E.RideText(ride) or nil
	if said ~= A.rideText then
		A.rideText = said
		if A.PaintBoxes then A.PaintBoxes() end
	end
	if hearth ~= A.hearth then
		A.hearth = hearth
		A.PlaceItem()
	end
	if hearth then
		Show("Here")
		hud.sub:SetText(E.RideText(ride))
		return
	end
	if ride then
		to, words, near = ride.from.world, E.RideText(ride), 25
		distance = math.sqrt((to[2] - me[2]) ^ 2 + (to[3] - me[3]) ^ 2)
		if distance <= near and not ns.Path.Detour(me, to, DETOUR) then
			Show("Here")
			hud.sub:SetText(T.Hex(C.green) .. "You're here|r  " .. words)
			return
		end
	end
	if not distance then
		Show("Pin")
		if place then hud.sub:SetText(me and ("In " .. place .. ", another continent") or place)
		elseif stop.lead.status == "active" or stop.lead.status == "turnin" then hud.sub:SetText("Exact spot unknown")
		else hud.sub:SetText("Position unknown") end
		return
	end
	-- (nobody recorded where: the place the quest came from)
	if stop.lead.around then
		if not ride then words = "to where you took the quest" end
		if not ride and distance <= AROUND then
			Show("Here")
			hud.sub:SetText("Exact spot unknown")
			return
		end
	end
	local spot, walking, found
	if not ride then spot, walking, found = A.Follow(stop, me) end
	if spot then
		to = spot
		distance = math.sqrt((to[2] - me[2]) ^ 2 + (to[3] - me[3]) ^ 2)
	elseif walking then distance = 0 end
	-- on foot: to the next bend, and the distance is the whole way
	local bend, left
	if not walking then bend, left = ns.Path.Lead(me, to) end
	-- (right there, but above you, below you or behind a wall: not yet. Unless you have them in sight)
	local apart = left and left > DETOUR and (ride or not E.Sees(E.Creature(stop)))
	if distance <= ARRIVED and not spot and not apart then
		Show("Here")
		hud.sub:SetText(walking and not found and AMBLES or T.Hex(C.green) .. "You're here|r")
		return
	end
	if bend then to, distance = bend, math.max(left, distance) end
	local away = T.Yards(distance)
	if words ~= "" then words = "  " .. words end
	hud.sub:SetText(walking and AMBLES or away .. words)
	local north, west = to[2] - me[2], to[3] - me[3]
	if not facing then
		Show("Pin")
		hud.sub:SetText((walking and AMBLES .. "," or away) .. " to the " .. SIDES[math.floor(atan2(west, north) / (math.pi / 4) + 0.5) % 8 + 1])
		return
	end
	-- both angles grow counter-clockwise from north, and so does a texture's rotation
	local turn = atan2(west, north) - facing
	local off = math.abs((turn + math.pi) % (2 * math.pi) - math.pi) / math.pi
	Show("Arrow", turn)
	-- the distance turns green when you're on course
	if off < 0.1 and not walking then hud.sub:SetText(T.Hex(C.green) .. away .. "|r" .. words) end
end

-- What the title leaves unsaid: "Pick up: Cutting Teeth", "Recipe: Elixir of Wisdom  12s", "Bear Paw: 3/10"
local function GoodsText(stop)
	if not ns.db.arrowText then return "" end
	local lines = {}
	for i, line in ipairs(E.Lines(stop)) do
		local cost = line.cost and GetCoinTextureString and ns.Text(GetCoinTextureString(line.cost))
		lines[i] = line.dim and T.Hex(C.dim) .. line.text .. "|r" or T.Hex(C.dim) .. line.label .. "|r" .. line.text .. (cost and "  " .. cost or "")
	end
	return table.concat(lines, "\n")
end
-- Who to look for, left of the arrow
local portrait
local function Portrait(stop)
	local creature = ns.db.model and E.Creature(stop)
	if not (creature and hud.model and hud.model.SetCreature) then
		if hud.model then hud.model:Hide() end
		portrait = nil
		return
	end
	hud.model:Show()
	if creature == portrait then return end
	portrait = creature
	hud.model:ClearModel()
	if not pcall(hud.model.SetCreature, hud.model, creature) then hud.model:Hide() end
end

-- The item a quest needs. The game protects such a button: in combat it can't be moved, changed or hidden, and neither
-- can anything it is attached to. So it only lies on the same spot as the arrow, and catches up after a fight.
local item, itemLate
local function Charges()
	if not (item and item:IsShown() and item.quest) then return end
	local index = E.LogIndex(item.quest)
	if not (index and index > 0) then return end
	local ok, _, _, charges = pcall(GetQuestLogSpecialItemInfo, index)
	charges = ok and ns.Num(charges)
	item.count:SetText(charges and charges > 1 and tostring(charges) or "")
	if not GetQuestLogSpecialItemCooldown then return end
	local fine, start, duration = pcall(GetQuestLogSpecialItemCooldown, index)
	start, duration = fine and ns.Num(start), fine and ns.Num(duration)
	if start and duration then item.cooldown:SetCooldown(start, duration) end
end
local function MakeItem()
	item = CreateFrame("Button", nil, UIParent, "SecureActionButtonTemplate")
	item:SetSize(36, 36)
	item:SetFrameStrata("MEDIUM")
	item:SetFrameLevel(50)
	item:RegisterForClicks("AnyUp", "AnyDown")
	item:SetAttribute("type", "item")
	item.edge = item:CreateTexture(nil, "BACKGROUND")
	item.edge:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 1)
	item.edge:SetPoint("TOPLEFT", -1, 1)
	item.edge:SetPoint("BOTTOMRIGHT", 1, -1)
	item.icon = item:CreateTexture(nil, "ARTWORK")
	item.icon:SetAllPoints()
	item.hover = item:CreateTexture(nil, "HIGHLIGHT")
	item.hover:SetAllPoints()
	item.hover:SetColorTexture(1, 1, 1, 0.2)
	item.cooldown = CreateFrame("Cooldown", nil, item, "CooldownFrameTemplate")
	item.cooldown:SetAllPoints()
	item.count = item:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	item.count:SetPoint("BOTTOMRIGHT", -2, 2)
	item:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if self.item then GameTooltip:SetHyperlink("item:" .. self.item) end
		GameTooltip:Show()
	end)
	item:SetScript("OnLeave", function() GameTooltip:Hide() end)
	item:Hide()
	A.item = item
end
function A.PlaceItem()
	if InCombatLockdown() then itemLate = true return end
	itemLate = false
	if A.PlaceWho then A.PlaceWho() end
	local stop = hud:IsShown() and not A.dragging and (A.hearth or ns.db.questItem) and E.target
	local what = stop and (A.hearth and { id = E.HEARTHSTONE, icon = "Interface\\Icons\\INV_Misc_Rune_01" } or E.QuestItem(stop))
	local x, top = hud:GetCenter(), hud:GetTop()
	if what and x and top then
		if not item then MakeItem() end
		if item.item ~= what.id then item:SetAttribute("item", "item:" .. what.id) end
		item.item, item.quest = what.id, what.quest
		item.icon:SetTexture(what.icon)
		-- (the same scale and parent as the arrow, so the same numbers)
		item:SetScale(ns.db.arrowScale)
		item:ClearAllPoints()
		item:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x + 66, top - 34)
		item:Show()
		if not what.quest then
			item.count:SetText("")
			item.cooldown:SetCooldown(0, 0)
		end
		Charges()
	elseif item then
		item:Hide()
	end
end
local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_REGEN_ENABLED", "BAG_UPDATE_COOLDOWN", "BAG_UPDATE_DELAYED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do pcall(events.RegisterEvent, events, event) end
events:SetScript("OnEvent", function(_, event)
	if not (hud and ns.ready) then return end
	if event == "BAG_UPDATE_COOLDOWN" then Charges()
	elseif event ~= "PLAYER_REGEN_ENABLED" or itemLate then A.PlaceItem() end
	-- ("Wool Cloth 12/60")
	if event == "BAG_UPDATE_DELAYED" and E.target and (E.target.lead.bring or E.target.lead.fetch or E.target.lead.startItem) and A.PaintBoxes then A.PaintBoxes() end
end)

---------------------------------------------------------------------------
-- The steps: a bar with the zone and how far it is, under it every step of the route to scroll through, and on top of it a box for each
-- thing you can do now: your step in full, then what you can take along where you are. The boxes grow upwards, so the
-- bar and the steps stay where you put them. The arrow is on its own and only points.
---------------------------------------------------------------------------
local NEAR = 3
local WIDE, EDGE, BAR, PROGRESS, ROW, GAP, OUT = 330, 8, 26, 22, 24, 3, 20
local list
local function Lines(parts)
	local text = {}
	for _, part in ipairs(parts) do
		text[#text + 1] = (part.label and T.Hex(C.dim) .. part.label .. "|r" or "") .. part.text .. (part.from and T.Hex(C.dim) .. " (" .. part.from .. ")|r" or "")
	end
	return table.concat(text, "\n")
end
-- Your step: a quest you are on objective by objective, then everything else there is to say about it
local function StepText(stop)
	if stop.run or stop.lead.status ~= "active" or not ns.db.arrowText then return GoodsText(stop) end
	local parts, said, known = E.HereLines(stop, true), {}, false
	for _, part in ipairs(parts) do said[part.text], known = true, known or part.from ~= nil end
	local text = { #parts > 0 and Lines(parts) or nil }
	for _, line in ipairs(E.Lines(stop)) do
		if not said[line.text] and not (known and line.text:find("^Look for ")) then
			text[#text + 1] = T.Hex(C.dim) .. (line.label or "") .. (line.dim and line.text .. "|r" or "|r" .. line.text)
		end
	end
	return table.concat(text, "\n")
end
-- Each kind of step has its own word, color and sign, so a rare to kill never looks like a quest or a shop.
-- word, color, the game's sign for it (and the older texture when this client doesn't have that), grey
local GOSSIP = "Interface\\GossipFrame\\"
local TASK = {
	shop = { "Buy at", C.blue, nil, "Interface\\Minimap\\Tracking\\Auctioneer" },
	mail = { "Collect from", C.blue, nil, "Interface\\Minimap\\Tracking\\Mailbox" },
	bank = { "Take from", C.blue, nil, "Interface\\Minimap\\Tracking\\Banker" },
	quest = { "New quest", C.accent, "QuestNormal", GOSSIP .. "AvailableQuestIcon" },
	choose = { "Talk to", C.accent, nil, GOSSIP .. "GossipGossipIcon" },
	failed = { "Failed", C.red, "QuestTurnin", GOSSIP .. "ActiveQuestIcon", true },
	active = { "In progress", C.dim, "QuestTurnin", GOSSIP .. "ActiveQuestIcon", true },
	turnin = { "Turn in", C.green, "QuestTurnin", GOSSIP .. "ActiveQuestIcon" },
	bring = { "Bring items to", C.green, "QuestTurnin", GOSSIP .. "ActiveQuestIcon" },
	rare = { "Kill rare", C.orange, "VignetteKill", GOSSIP .. "BattleMasterGossipIcon" },
	kill = { "Kill", C.red, nil, GOSSIP .. "BattleMasterGossipIcon" },
	buy = { "Buy from", C.blue, nil, GOSSIP .. "VendorGossipIcon" },
	learn = { "Learn from", C.blue, nil, GOSSIP .. "TrainerGossipIcon" },
	flight = { "Flight path", C.blue, nil, GOSSIP .. "TaxiGossipIcon" },
	explore = { "Explore", C.blue, nil, "Interface\\Icons\\INV_Misc_Map_01" },
	open = { "Open", C.blue, "VignetteLoot", "Interface\\Icons\\INV_Box_01" },
	find = { "Find", C.blue, nil, "Interface\\Icons\\INV_Misc_Bag_08" },
	get = { "Get", C.blue, nil, GOSSIP .. "VendorGossipIcon" },
	use = { "Use", C.blue, nil, "Interface\\Icons\\INV_Misc_Bag_08" },
	run = { "Go into", C.blue, "Dungeon", "Interface\\Icons\\INV_Misc_Key_03" },
}
local function PaintTask(icon, text, stop)
	local kind, name = E.Task(stop)
	local task = TASK[kind]
	icon:SetTexCoord(0, 1, 0, 1)
	icon:SetDesaturated(task and task[5] or false)
	if task then T.Art(icon, task[3], task[4]) else ns.Window.Icon(icon, stop.lead) end
	text:SetText((task and T.Hex(task[2]) .. task[1] .. "|r  " or "") .. name)
end
-- The rewards as their own icons, so you see at a glance what it is for
local ICONS = 3
local function RewardIcons(stop, size)
	local rewards, icons = E.Rewards(stop), {}
	-- never "+1": then there is room for that one too
	local count = #rewards <= ICONS and #rewards or ICONS - 1
	for i = 1, count do icons[i] = T.Inline(E.Icon(rewards[i].o), size) end
	return table.concat(icons, " ") .. (#rewards > count and " +" .. #rewards - count or "")
end
local function PaintStep(row, entry)
	local stop = entry.stop
	row.icon:SetAlpha(stop and 1 or 0.5)
	if not stop then
		local task = TASK.turnin
		row.fill:Hide()
		row.icon:SetTexCoord(0, 1, 0, 1)
		row.icon:SetDesaturated(true)
		T.Art(row.icon, task[3], task[4])
		row.title:SetText(task[1] .. "  " .. (entry.coming.who or "the quest giver"))
		T.Paint(row.title, C.dim)
		row.right:SetText("")
		row.reward:SetText("")
		return
	end
	local now = E.IsTarget(stop)
	row.fill:SetShown(now)
	PaintTask(row.icon, row.title, stop)
	T.Paint(row.title, now and C.accent or C.text)
	row.right:SetText(entry.number and tostring(entry.number) or T.Yards(stop.distance))
	row.reward:SetPoint("RIGHT", entry.number and -26 or -46, 0)
	row.reward:SetText(RewardIcons(stop, 16))
end
-- How far the zone is, in the bar
local function Report()
	local tour = E.Tour()
	-- (on a route through another zone: of that zone, if it is known)
	if E.Home() then return E.HomeReport() end
	return not tour and E.here or tour and (tour.id == E.here.place.id and E.here or E.reports[tour.id]) or nil
end
local function PaintProgress()
	local report = Report()
	list.progress:SetShown(ns.db.progress and report ~= nil)
	list.progress.report = report
	if not list.progress:IsShown() then return 0 end
	list.progress.bar:Set(report, ", " .. E.GoalName())
	if report.total == 0 then list.progress.bar.text:SetText("Nothing to collect here") end
	return PROGRESS
end
local function PaintSteps()
	local steps, at = E.Upcoming()
	local data, tour = {}, E.Tour()
	-- (without a route there is no order: then how far it is)
	local first = 1
	for i, stop in ipairs(steps) do
		data[#data + 1] = { stop = stop, number = tour and i or nil }
		if i == at then first = #data end
		-- (handing in a quest you are still busy with: it is on the way, but can't be done yet)
		for _, coming in ipairs(tour and E.ComingAfter(stop, steps[i + 1]) or {}) do data[#data + 1] = { coming = coming } end
	end
	local home = E.Home()
	list.name:SetText((tour or home or E.here.place).name)
	list.left:SetText(tour and not E.tourStops and "" or #steps == 0 and "Nothing to do now" or #steps == 1 and "1 step" or #steps .. " steps")
	local top = BAR + PaintProgress()
	local rows = ns.db.listFolded and 0 or math.min(#data, ns.db.listRows)
	list.steps:SetShown(rows > 0)
	list.fold:SetShown(#data > 0)
	list.fold.icon:SetTexture(ns.db.listFolded and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
	-- what you left out here, so it isn't forgotten
	local out = ns.db.listFolded and #data > 0 and {} or E.LeftOutOf(Report())
	-- (a rare you left out that spawns around here says more than that rares are left out)
	local rares, names = ns.Rares.Around(), {}
	for i, rare in ipairs(rares) do if i <= 2 or #rares == 3 then names[i] = T.Hex(C.text) .. rare.name .. "|r" end end
	list.out.rares = #rares > 0 and rares or nil
	list.out:SetShown(#out > 0 or #rares > 0)
	list.out.text:SetText(#rares > 0 and "Keep an eye out: " .. table.concat(names, ", ") .. (#rares > #names and " and " .. #rares - #names .. " more" or "") or "Left out: " .. table.concat(out, ", "))
	local bags = ns.db.bagLooks and not ns.db.listFolded and ns.Bags.List() or {}
	list.bags:SetShown(#bags > 0)
	list.bags:SetPoint("BOTTOMLEFT", 0, list.out:IsShown() and OUT or 0)
	list.bags.text:SetText("In your bags: " .. (#bags == 1 and "1 look" or #bags .. " looks") .. " to collect")
	-- you came here for one of the steps: this zone has its own
	local also = home and not ns.db.listFolded and E.AlsoHere() or 0
	list.there:SetShown(also > 0)
	list.there:SetPoint("BOTTOMLEFT", 0, (list.out:IsShown() and OUT or 0) + (#bags > 0 and OUT or 0))
	list.there.text:SetText("You're in " .. E.here.place.name .. ": " .. (also == 1 and "1 step here" or also .. " steps here"))
	-- quests that wait for room in the quest log
	local report = Report()
	local full = not ns.db.listFolded and report and report.full or 0
	local low = (list.out:IsShown() and OUT or 0) + (#bags > 0 and OUT or 0) + (also > 0 and OUT or 0)
	list.full:SetShown(full > 0)
	list.full:SetPoint("BOTTOMLEFT", 0, low)
	list.full.text:SetText("Quest log full: " .. (full == 1 and "1 quest waits" or full .. " quests wait") .. " for room")
	low = low + (full > 0 and OUT or 0)
	-- dungeons that wait until everything else for them is there
	local waiting = not ns.db.listFolded and report and report.waiting or {}
	list.later.plans = waiting
	list.later:SetShown(#waiting > 0)
	list.later:SetPoint("BOTTOMLEFT", 0, low)
	local dungeons = {}
	for index, plan in ipairs(waiting) do dungeons[index] = plan.name end
	list.later.text:SetText("Later: " .. table.concat(dungeons, ", ") .. (#waiting == 1 and " (" .. E.Dungeons.Count(waiting[1]) .. ")" or ""))
	list:SetHeight(top + (rows > 0 and rows * ROW + 8 or 0) + low + (#waiting > 0 and OUT or 0))
	local number = at > 0 and tour and at or nil
	if rows == 0 then list.at = nil return number end
	list.steps:SetPoint("TOPLEFT", 4, -top - 2)
	list.steps:SetHeight(rows * ROW)
	list.steps:Set(data, true)
	-- your step on top; but never away from under the mouse
	local spot = at > 0 and E.target.key or ""
	if list.at ~= spot and not list.steps:IsMouseOver() then
		list.at = spot
		-- (without it the list still works, it only stays where it was)
		pcall(list.steps.ScrollToElementDataIndex, list.steps, first, ScrollBoxConstants.AlignBegin, 0, ScrollBoxConstants.NoScrollInterpolation)
	end
	return number
end
local function WithReward(stop, text)
	local reward = ns.db.arrowText and E.Reward(stop)
	if not reward then return text end
	return RewardIcons(stop, 16) .. "  " .. T.Hex(C.text) .. reward .. "|r" .. (text ~= "" and "\n" .. text or "")
end
-- A rare that is really there looks like nothing else in the panel: its portrait, in the silver dragon the game puts around
-- rares, and a silver edge
local FACE, DRAGON = 40, "UI-HUD-UnitFrame-Target-PortraitOn-Boss-Rare-Silver"
-- (measured in this version of the game: where the middle of its coil is, from the top right corner of the art, and how large
-- a part of the art goes with this portrait. And how far it all reaches around the middle of the portrait)
local COIL_X, COIL_Y, PART = 54.2, 48.4, FACE * 1.1 / 58
local FACE_X, FACE_Y, FACE_RIGHT, FACE_TALL = 33, 35, 76, 58
local SILVER = { 0.78, 0.8, 0.84 }
local function MakeDress(box)
	local dress = CreateFrame("Frame", nil, box)
	dress:SetAllPoints()
	T.Edges(dress, 1, SILVER)
	local function Round(size, layer)
		local texture = dress:CreateTexture(nil, layer)
		texture:SetSize(size, size)
		pcall(function()
			local mask = dress:CreateMaskTexture()
			mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
			mask:SetAllPoints(texture)
			texture:AddMaskTexture(mask)
		end)
		return texture
	end
	dress.ring = Round(FACE + 4, "BORDER")
	dress.ring:SetColorTexture(SILVER[1], SILVER[2], SILVER[3], 1)
	dress.face = Round(FACE, "ARTWORK")
	dress.face:SetPoint("CENTER", dress, "TOPLEFT", FACE_X, -FACE_Y)
	dress.ring:SetPoint("CENTER", dress.face)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(DRAGON)
	if info and info.width and info.height then
		dress.dragon = dress:CreateTexture(nil, "OVERLAY")
		dress.dragon:SetAtlas(DRAGON)
		dress.dragon:SetSize(info.width * PART, info.height * PART)
		dress.dragon:SetPoint("TOPRIGHT", dress.face, "CENTER", COIL_X * PART, COIL_Y * PART)
	end
	-- (lights up twice when it shows up, so your eye goes there)
	dress.light = dress:CreateTexture(nil, "OVERLAY", nil, 7)
	dress.light:SetAllPoints()
	dress.light:SetColorTexture(SILVER[1], SILVER[2], SILVER[3], 1)
	dress.light:SetAlpha(0)
	pcall(function()
		dress.blink = dress.light:CreateAnimationGroup()
		for turn = 1, 4 do
			local fade = dress.blink:CreateAnimation("Alpha")
			local on = turn % 2 == 1
			fade:SetFromAlpha(on and 0 or 0.35)
			fade:SetToAlpha(on and 0.35 or 0)
			fade:SetDuration(on and 0.2 or 0.6)
			fade:SetOrder(turn)
		end
	end)
	box.dress = dress
end
-- Its portrait. false when the game can't draw it (yet: the first time it has to look it up)
local function Face(texture, id)
	if not (id and SetPortraitTextureFromCreatureDisplayID) then return false end
	local ok, display = pcall(function() return ns.att.NPCDisplayIDFromID[id] end)
	return ok and display and pcall(SetPortraitTextureFromCreatureDisplayID, texture, display) or false
end
local function Dress(box, stop)
	local rare = stop.seen or false
	if rare and not box.dress then MakeDress(box) end
	local dress = box.dress
	if not dress then return end
	if rare and (box.dressed ~= stop.lead.whoID or not dress.known) then
		box.dressed, dress.known = stop.lead.whoID, Face(dress.face, stop.lead.whoID)
	end
	dress:SetShown(rare)
	local face = rare and dress.known or false
	dress.face:SetShown(face)
	dress.ring:SetShown(face)
	if dress.dragon then dress.dragon:SetShown(face) end
	box.icon:SetShown(not face)
	box.inset = face and FACE_RIGHT or box.plain
	box.text:SetPoint("TOPLEFT", box.inset, -EDGE)
	box.lines:SetWidth(WIDE - box.inset - EDGE)
	if rare and stop.flash then
		stop.flash = nil
		if dress.blink then dress.blink:Stop() dress.blink:Play() end
	end
	return face
end
-- The quests of a step that are in your quest log: also the one a side quest is for
function A.Quests(stop)
	local quests, known = {}, {}
	for _, thing in ipairs(stop and stop.things or {}) do
		for _, quest in ipairs({ thing.helps or false, thing.viaQuest or false, thing.o.key == "questID" and thing.o or false }) do
			local index = quest and not known[quest.questID] and E.LogIndex(quest.questID)
			if index and index > 0 then
				known[quest.questID] = true
				quests[#quests + 1] = quest
			end
		end
	end
	return quests
end
-- The game's own window with the text, objectives and rewards of one quest. Not the quest log beside the world map: a map
-- that an addon opened that way blocks its own markers in later fights.
function A.OpenQuest(quest)
	GameTooltip:Hide()
	if InCombatLockdown() then return ns.Print("You can open the quest after the fight.") end
	if InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() then return ns.Print("With a controller, open your quest log yourself.") end
	local ok = QuestUtil and QuestUtil.OpenQuestDetails and QuestLogPopupDetailFrame and pcall(QuestUtil.OpenQuestDetails, quest.questID)
	if not ok and QuestLogPopupDetailFrame_Show then ok = pcall(QuestLogPopupDetailFrame_Show, E.LogIndex(quest.questID)) end
	if not ok and QuestMapFrame_OpenToQuestDetails then ok = pcall(QuestMapFrame_OpenToQuestDetails, quest.questID) end
	if not ok then ns.Print("This quest can't be opened from here. It is in your quest log.") end
end
local function QuestMenu(root, quests)
	if #quests == 1 then root:CreateButton("Open in quest log", function() A.OpenQuest(quests[1]) end)
	elseif #quests > 1 then
		local menu = root:CreateButton("Open in quest log")
		for _, quest in ipairs(quests) do menu:CreateButton((E.Name(quest)), function() A.OpenQuest(quest) end) end
	end
end
local function QuestClick(self)
	local quests = A.Quests(self:GetParent().stop)
	if #quests < 2 or not (MenuUtil and MenuUtil.CreateContextMenu) then return quests[1] and A.OpenQuest(quests[1]) end
	GameTooltip:Hide()
	MenuUtil.CreateContextMenu(self, function(_, root)
		root:CreateTitle("Open in quest log")
		for _, quest in ipairs(quests) do root:CreateButton((E.Name(quest)), function() A.OpenQuest(quest) end) end
	end)
end
local function Fill(box, stop, text, number, away)
	text = WithReward(stop, text)
	local face = Dress(box, stop)
	if stop.seen and ns.Rares.Macro(stop) then
		local hint = InCombatLockdown() and "You can target it here after the fight" or stop.far and "Too far away to target. Click again when you are closer" or "Click to target it and mark it with a skull"
		text = text .. (text ~= "" and "\n" or "") .. T.Hex(C.accent) .. hint .. "|r"
	end
	box.stop = stop
	PaintTask(box.icon, box.text, stop)
	if stop.seen then box.text:SetText(T.Hex(C.orange) .. "Rare nearby|r  " .. (stop.mob or stop.who or "")) end
	-- (in the corner below the number of the step)
	local open = box.quest and #A.Quests(stop) > 0
	if box.quest then box.quest:SetShown(open or false) end
	box.lines:SetWidth(WIDE - box.inset - EDGE - (open and 26 or 0))
	box.lines:SetText(text)
	box.lines:SetShown(text ~= "")
	box.number:SetText(away or number and "Step " .. number or "")
	box.text:SetWidth(WIDE - box.inset - ((box.main or away) and 60 or EDGE))
	local tall = math.max(14, box.text:GetStringHeight() or 0)
	box.lines:SetPoint("TOPLEFT", box.inset, -EDGE - tall - 3)
	if text ~= "" then tall = tall + 3 + (box.lines:GetStringHeight() or 0) end
	box:SetHeight(math.max(tall, face and FACE_TALL or box.icon:GetHeight(), open and 40 or 0) + 2 * EDGE)
	box:Show()
end
local number
local function PaintBoxes()
	local stop, near, there = E.target, {}, {}
	-- a rare that is really there goes before the rest: it won't be there for long
	for _, rare in ipairs(ns.Rares.Seen()) do
		there[rare.lead.whoID or 0] = true
		if not E.IsTarget(rare) then near[#near + 1] = rare end
	end
	if stop and ns.db.arrow then
		local text, ride = StepText(stop), A.rideText and A.ride
		if ride then
			local icon = ride.kind == "flight" and GOSSIP .. "TaxiGossipIcon" or ride.kind == "hearth" and "Interface\\Icons\\INV_Misc_Rune_01"
			text = (icon and T.Inline(icon, 16) .. "  " or "") .. T.Hex(C.blue) .. A.rideText .. "|r" .. (text ~= "" and "\n" .. text or "")
		end
		local shop = ns.db.arrowText and ns.Auction.Line(stop)
		if shop then text = text .. (text ~= "" and "\n" or "") .. T.Hex(C.dim) .. "Also at the auction house|r" .. shop end
		Fill(list.main, stop, text, number)
	else list.main.stop = nil list.main:Hide() end
	for _, other in ipairs(E.Nearby()) do
		-- (not a second time as the step it was before)
		local same = other.lead.rare and other.lead.verb == "Defeat" and there[other.lead.whoID or 0]
		if not same and (not stop or other.key ~= stop.key) then near[#near + 1] = other end
	end
	-- never "and 1 more": then there is room for that one too
	local count = #near <= NEAR + 1 and #near or NEAR
	for i, box in ipairs(list.near) do
		if i <= count then Fill(box, near[i], ns.db.arrowText and Lines(E.HereLines(near[i])) or "", nil, near[i].seen and near[i].distance and T.Yards(near[i].distance) or nil)
		else box.stop = nil box:Hide() end
	end
	list.more:SetShown(#near > count)
	list.more.text:SetText("and " .. (#near - count) .. " more here")
	-- from the bar up
	local y = GAP
	for i = #list.boxes, 1, -1 do
		local box = list.boxes[i]
		if box:IsShown() then
			box:SetPoint("BOTTOMLEFT", list, "TOPLEFT", 0, y)
			y = y + box:GetHeight() + GAP
		end
	end
	list:SetClampRectInsets(0, 0, y, 0)
end
-- Only a click on a button of the game's own kind may target something. Like the item, such a button can't be moved in
-- combat and can't be part of the panel: it lies on top of the box of a rare, and is away during a fight.
local marks, key = {}, nil
local function Clicked(stop)
	if not stop then return end
	if not E.IsTarget(stop) then E.SetTarget(stop) end
	C_Timer.After(0.3, function()
		local targeted = ns.Rares.IsTargeted(stop)
		local far = targeted == false or nil
		if far == stop.far then return end
		stop.far = far
		if list:IsShown() and not A.dragging then
			PaintBoxes()
			A.PlaceRares()
		end
	end)
end
local function MakeMark(name)
	local mark = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
	mark:RegisterForClicks("AnyUp", "AnyDown")
	mark:SetAttribute("type1", "macro")
	mark:Hide()
	return mark
end
local function Mark(index)
	local mark = marks[index]
	if mark then return mark end
	mark = MakeMark()
	marks[index] = mark
	mark:SetFrameStrata("MEDIUM")
	mark:SetFrameLevel(200)
	mark:RegisterForDrag("LeftButton")
	-- all the rest is up to the box below it
	for _, script in ipairs({ "OnEnter", "OnLeave", "OnDragStart", "OnDragStop" }) do
		mark:SetScript(script, function(self)
			if script == "OnEnter" then self.box:LockHighlight() elseif script == "OnLeave" then self.box:UnlockHighlight() end
			self.box:GetScript(script)(self.box)
		end)
	end
	mark:SetScript("PostClick", function(self, button, down)
		if down then return end
		GameTooltip:Hide()
		if button == "RightButton" then self.box:GetScript("OnClick")(self.box, button)
		elseif button == "LeftButton" then Clicked(self.stop) end
	end)
	return mark
end
-- Who the arrow points to: a click on their picture, or the key, targets them and marks them, so you can follow them while
-- they walk around. The mark is the skull for what you can attack and the star for the rest.
-- (not in a fight: it would take away what you are fighting)
local MARK = "\n/tm 0\n/tm [harm,nodead] 8; [nodead] 1"
local function Someone()
	local stop = ns.db.arrow and E.target
	local id = stop and not stop.seen and E.Creature(stop)
	local name = id and E.NPCName(id)
	name = name and name:gsub("[%c;%[%]]", "") or ""
	if name ~= "" then return stop, name end
end
local function TargetExists()
	local ok, there = pcall(UnitExists, "target")
	if not ok or issecretvalue and issecretvalue(there) then return nil end
	return there and true or false
end
local function Say(text)
	if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage(text, 1, 0.82, 0) else ns.Print(text) end
end
local function Asked(name)
	if InCombatLockdown() then
		local _, now = Someone()
		return Say("You can target " .. (now or name) .. " after the fight") end
	-- (the game needs a moment. Nobody there: the click took your old target away and found nobody)
	C_Timer.After(0.3, function()
		if TargetExists() == false then Say(name .. " is too far away to target. Try again when you are closer") end
	end)
end
local who
local function MakeWho()
	who = MakeMark()
	who:SetFrameStrata("MEDIUM")
	who:SetFrameLevel(50)
	who:SetSize(80, 80)
	who:RegisterForDrag("LeftButton")
	who:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText(self.name or "", 1, 1, 1)
		local bound = GetBindingKey and ns.Text(GetBindingKey("CLICK ATTCompassRareKey:LeftButton"))
		GameTooltip:AddLine("Click to target and mark them" .. (bound and ", or press " .. bound or ""), 1, 0.82, 0, true)
		if not bound then GameTooltip:AddLine("You can also set a key for this: Key Bindings, ATT Compass", 0.43, 0.46, 0.52, true) end
		GameTooltip:AddLine("Right-click for more, drag to move", 0.43, 0.46, 0.52, true)
		GameTooltip:Show()
	end)
	who:SetScript("OnLeave", function() GameTooltip:Hide() end)
	who:SetScript("OnDragStart", function(self)
		self.drags, A.dragging = true, true
		hud:GetScript("OnDragStart")(hud)
	end)
	local function Drop(self)
		if not self.drags then return end
		self.drags, A.dragging = nil, false
		hud:GetScript("OnDragStop")(hud)
		C_Timer.After(0, A.PlaceItem)
	end
	who:SetScript("OnDragStop", Drop)
	who:SetScript("OnHide", Drop)
	who:SetScript("PostClick", function(self, button, down)
		if down then return end
		GameTooltip:Hide()
		if button == "RightButton" then A.Menu()
		elseif button == "LeftButton" then
			if self.stop and self.stop.seen then Clicked(self.stop) else Asked(self.name) end
		end
	end)
	A.who = who
end
function A.PlaceWho()
	if InCombatLockdown() or A.dragging then return end
	local stop, name = Someone()
	local rare = ns.db.arrow and E.target and E.target.seen and E.target
	local macro = name and "/stopmacro [combat]\n/cleartarget\n/targetexact " .. name .. MARK or rare and ns.Rares.Macro(rare)
	local x, top = hud:GetCenter(), hud:GetTop()
	if macro and x and top and hud:IsShown() and hud.model and hud.model:IsShown() then
		if not who then MakeWho() end
		who.stop, who.name = stop or rare, name or rare.mob
		who:SetAttribute("macrotext1", macro)
		-- (the same scale and parent as the arrow, so the same numbers)
		who:SetScale(ns.db.arrowScale)
		who:ClearAllPoints()
		who:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x - 76, top - 28)
		who:Show()
	elseif who then who:Hide() end
end
function A.PlaceRares()
	if InCombatLockdown() or not list or A.dragging then return end
	local count = 0
	for _, box in ipairs(list:IsShown() and list.boxes or {}) do
		local macro = box.stop and box.stop.seen and box:IsShown() and ns.Rares.Macro(box.stop)
		local left, bottom = macro and box:GetLeft(), macro and box:GetBottom()
		if macro and left and bottom then
			count = count + 1
			local mark = Mark(count)
			if mark.box and mark.box ~= box then mark.box:UnlockHighlight() end
			mark.box, mark.stop = box, box.stop
			mark:SetAttribute("macrotext1", macro)
			mark:SetScale(list:GetScale())
			mark:SetSize(box:GetWidth(), box:GetHeight())
			mark:ClearAllPoints()
			mark:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
			mark:Show()
		end
	end
	for index = count + 1, #marks do
		if marks[index]:IsShown() then marks[index].box:UnlockHighlight() end
		marks[index]:Hide()
	end
	-- the key does the same for the first one, whether the panel is there or not
	local first
	for _, rare in ipairs(ns.Rares.Seen()) do if not first or E.IsTarget(rare) then first = rare end end
	-- and otherwise, or when the rare is out of reach, for who the arrow points to
	local _, name = Someone()
	local macro = first and ns.Rares.Macro(first)
	if macro and name then
		macro = "/cleartarget\n/targetexact " .. macro:match("/targetexact ([^\n]+)") .. "\n/targetexact [noexists,nocombat] " .. name .. MARK
	elseif name then macro = "/stopmacro [combat]\n/cleartarget\n/targetexact " .. name .. MARK end
	if not key and macro then
		key = MakeMark("ATTCompassRareKey")
		key:SetScript("PostClick", function(self, _, down)
			if down then return end
			if not self.name then return Clicked(self.stop) end
			if not self.stop then return Asked(self.name) end
			local rare, called = self.stop, self.name
			C_Timer.After(0.3, function()
				if ns.Rares.IsTargeted(rare) then Clicked(rare)
				elseif not InCombatLockdown() and TargetExists() == false then Say(called .. " is too far away to target. Try again when you are closer") end
			end)
		end)
	end
	if key then
		key.stop, key.name = first, name
		key:SetAttribute("macrotext1", macro or "")
	end
end
local fight = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do pcall(fight.RegisterEvent, fight, event) end
fight:SetScript("OnEvent", function(_, event)
	if not (list and ns.ready) then return end
	if event == "PLAYER_REGEN_DISABLED" then
		-- (the last moment it can still be hidden)
		for _, mark in ipairs(marks) do
			if mark:IsShown() then mark.box:UnlockHighlight() end
			mark:Hide()
		end
		-- (and back right after it)
		if who then
			who:GetScript("OnHide")(who)
			who:Hide()
		end
		itemLate = true
	else A.PlaceRares() end
end)
function A.PaintBoxes()
	if not list or not list:IsShown() or A.dragging then return end
	PaintBoxes()
	A.PlaceRares()
end
local function PaintList()
	list:SetShown(ns.db.nearby and ns.ready and E.here ~= nil)
	if list:IsShown() then
		number = PaintSteps()
		PaintBoxes()
	end
	A.PlaceRares()
end
local function ShowList(shown)
	ns.db.nearby = shown
	ns.Fire("TARGET")
end
-- It hangs from the top left corner of its bar
local function PlaceList()
	if ns.db.listPoint then return T.Scale(list, "listPoint", ns.db.listScale, "TOPLEFT", 0, 0) end
	list.scaledTo = ns.db.listScale
	list:SetScale(ns.db.listScale)
	list:ClearAllPoints()
	list:SetPoint("TOPLEFT", UIParent, "LEFT", 30, 0)
end
ns.On("SCALE", function()
	if not list then return end
	PlaceList()
	A.PlaceRares()
	if list:IsShown() then PaintList() end
end)

-- Whole groups you can leave out of the steps, in either menu
local function Groups(menu)
	for _, group in ipairs(E.GROUPS) do
		menu:CreateCheckbox(group[2], function(which) return not E.IsLeftOut(which) end, function(which)
			E.LeaveOut(which, not E.IsLeftOut(which))
			if MenuResponse then return MenuResponse.Refresh end
		end, group[1])
	end
end
A.Groups = Groups
local function GroupMenu(owner)
	GameTooltip:Hide()
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		for _, group in ipairs(E.GROUPS) do E.LeaveOut(group[1], false) end
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Show in the steps")
		Groups(root)
	end)
end
-- The dungeons that wait: what is still to get first, and a way to go anyway
local function RunMenu(owner)
	GameTooltip:Hide()
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		for _, plan in ipairs(owner.plans or {}) do
			root:CreateTitle(plan.name)
			root:CreateButton("Go now", function()
				local stop = E.Dungeons.Stop(plan)
				E.Dungeons.Go(plan.id, true)
				if stop then E.SetTarget(stop) end
				ns.Changed(0)
			end)
			for _, goal in ipairs(plan.first) do
				root:CreateButton("First: " .. E.Dungeons.Goal(goal), function() E.SetTarget(E.StopFor(goal.step)) end)
			end
		end
	end)
end
local function RunTip(owner)
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	GameTooltip:SetText("Dungeons for later")
	for index, plan in ipairs(owner.plans or {}) do
		if index > 1 then GameTooltip:AddLine(" ") end
		GameTooltip:AddLine(plan.name, 1, 0.82, 0)
		for _, thing in ipairs(plan.have) do GameTooltip:AddLine("Ready: " .. E.Name(thing.o), 1, 1, 1) end
		for _, goal in ipairs(plan.first) do GameTooltip:AddLine("First: " .. E.Dungeons.Goal(goal) .. " (" .. E.Instruction(E.StopFor(goal.step)) .. ")", 0.62, 0.65, 0.71, true) end
	end
	GameTooltip:AddLine("The dungeon becomes a step once you have everything for it, so you go in as few times as possible.", 0.62, 0.65, 0.71, true)
	GameTooltip:AddLine("Click to go now, or to go to what is missing", 0.43, 0.46, 0.52, true)
	GameTooltip:Show()
end
-- Everything you can do with a step: the game's own menu, nothing on screen until you ask for it
local function Menu(owner, stop, fromList)
	GameTooltip:Hide()
	local spot = stop and E.Nearest(stop.points, E.PlayerWorld())
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		if fromList then ShowList(false) elseif spot then ns.Map.Open(spot, E.Instruction(stop), E.Summary(stop)) end
		return
	end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(stop and E.Instruction(stop) or "Steps")
		if stop then
			if not E.IsTarget(stop) then root:CreateButton("Go here now", function() E.SetTarget(stop) end) end
			QuestMenu(root, A.Quests(stop))
			root:CreateButton("Skip this step", function() E.Skip(stop) end)
			if stop.run and #stop.run.first > 0 then
				root:CreateButton("Wait until I have everything for it", function()
					E.Dungeons.Go(stop.run.id, false)
					if E.IsTarget(stop) then E.SetTarget(nil) end
					ns.Changed(0)
				end)
			end
			-- (when Compass did not notice it)
			if stop.shop == "shop" then root:CreateButton("I've bought this", function() ns.Auction.Paid(stop) end) end
			local offer = ns.Auction.Offer(stop)
			if #offer == 1 then root:CreateButton("I'll buy this one", function() ns.Auction.Buy(offer[1]) end)
			elseif #offer > 1 then
				local menu = root:CreateButton("I'll buy...")
				for _, one in ipairs(offer) do menu:CreateButton(one.name, function() ns.Auction.Buy(one) end) end
			end
			root:CreateButton("Never show this step", function()
				ns.Print(E.Instruction(stop) .. " is hidden. You can bring it back on the \"Hidden\" tab of /compass.")
				E.Hide(stop)
			end)
			if A.ride and E.target and stop.key == E.target.key then
				root:CreateButton("Walk there instead", function()
					ns.session.walk = stop.key
					A.Update()
				end)
			end
		end
		local skipped = E.LastSkipped()
		if skipped then root:CreateButton("Back to skipped: " .. E.Instruction(skipped), E.UndoSkip) end
		local bought = ns.Auction.Bought()
		if #bought > 0 then
			local menu = root:CreateButton("What you'll buy")
			for _, item in ipairs(bought) do
				menu:CreateCheckbox(item.name, function(id) return ns.Auction.IsBought(id) end, function(id)
					ns.Auction.Mark(item, not ns.Auction.IsBought(id))
					if MenuResponse then return MenuResponse.Refresh end
				end, item.id)
			end
		end
		if spot then root:CreateButton("Show on the map", function() ns.Map.Open(spot, E.Instruction(stop), E.Summary(stop)) end) end
		root:CreateDivider()
		Groups(root:CreateButton("Show in the steps"))
		if fromList then
			root:CreateButton("Hide the steps", function() ShowList(false) end)
			if ns.HasOptions() then root:CreateButton("Options...", ns.OpenOptions) end
		else
			if not ns.db.nearby then root:CreateButton("Show the steps", function() ShowList(true) end) end
			root:CreateButton("Hide the arrow", function()
				E.StopGuiding()
				ns.Window.Refresh(true)
			end)
		end
	end)
end
function A.Menu() Menu(hud, E.target) end
local function Details()
	ns.Window.Show("next")
	ns.Window.SelectTarget()
end

function A.Update()
	if not hud then return end
	point, nextLook, nextPlan = nil, nil, nil
	E.waiting = false
	local stop = E.target
	-- (without a step there is nothing to point at: the window says so)
	if not (ns.db.arrow and ns.ready and E.here and stop) then 
		hud:Hide()
		PaintList()
		A.PlaceItem()
		if E.waiting then ns.Debounce("arrownames", 0.7, A.Update) end
		return
	end
	hud:Show()
	-- with the steps on screen the arrow only points. Without them it also says what to do
	local alone = ns.db.nearby
	hud.title:SetText(E.Instruction(stop))
	hud.title:SetShown(not alone)
	-- who the picture is of. (without the steps the line above says it)
	local name = alone and E.Creature(stop) and (stop.who or stop.lead.who) or nil
	hud.name:SetText(name or "")
	hud.name:SetShown(name ~= nil)
	local below = name and -89 or alone and -70 or -93
	hud.sub:SetPoint("TOPLEFT", 4, below)
	hud.sub:SetPoint("TOPRIGHT", -4, below)
	local goods = alone and "" or WithReward(stop, GoodsText(stop))
	hud.goods:SetText(goods)
	hud.stretch(name and -3 or alone and -22 or goods ~= "" and (hud.goods:GetStringHeight() or 0) + 8 or 0)
	-- (the frame keeps its size, so the arrow stays put; what is empty lets the mouse through and may leave the screen)
	local side, under = alone and 80 or 0, name and 3 or alone and 22 or 0
	hud:SetHitRectInsets(side, side, 0, under)
	hud:SetClampRectInsets(side, -side, 0, under)
	Portrait(stop)
	PaintList()
	A.Tick()
	A.PlaceItem()
	if E.waiting then ns.Debounce("arrownames", 0.7, A.Update) end
end
ns.On("UPDATED", function() if list then PaintList() end end)
-- Walking changes what is close. (never under the mouse)
local function Busy()
	if not (list and list:IsShown()) or A.dragging or list:IsMouseOver() then return true end
	for _, box in ipairs(list.boxes) do if box:IsShown() and box:IsMouseOver() then return true end end
	return false
end
ns.On("MOVED", function()
	if Busy() then return end
	-- (a route keeps its order while you walk)
	if not E.Tour() then number = PaintSteps() end
	PaintBoxes()
	A.PlaceRares()
end)
ns.On("RARES", function() if not Busy() then PaintList() end end)

-- What you carry whose look you don't have yet
local function BagLine(item)
	return T.Inline(E.Icon(item.o), 16) .. " " .. item.name .. (item.level and T.Hex(C.dim) .. " (level " .. item.level .. ")|r" or "")
end
local function BagMenu(owner)
	GameTooltip:Hide()
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		local wear, sell = {}, {}
		for _, item in ipairs(ns.Bags.List()) do table.insert(item.fits and wear or sell, item) end
		if #wear > 0 then root:CreateTitle("Click to equip") end
		for _, item in ipairs(wear) do root:CreateButton(BagLine(item), function() ns.Bags.Equip(item) end) end
		if #sell > 0 then root:CreateTitle("Sell these to a vendor") end
		for _, item in ipairs(sell) do
			local line = root:CreateButton(BagLine(item))
			if line and line.SetEnabled then line:SetEnabled(false) end
		end
		root:CreateDivider()
		root:CreateButton("Don't show this", function()
			ns.db.bagLooks = false
			ns.Print("No more reminders of looks in your bags. You can bring them back in the options.")
			PaintList()
			ns.Fire("BAGS")
		end)
	end)
end
local function BagTip(owner)
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	GameTooltip:SetText("Looks you carry, but don't have yet")
	local wear, sell = {}, {}
	for _, item in ipairs(ns.Bags.List()) do table.insert(item.fits and wear or sell, item) end
	for _, part in ipairs({ { "Equip them, or sell them to a vendor", wear }, { "You can't wear these now: sell them to a vendor", sell } }) do
		if #part[2] > 0 then GameTooltip:AddLine(part[1], 1, 0.82, 0, true) end
		for i, item in ipairs(part[2]) do if i <= 10 then GameTooltip:AddLine(BagLine(item), 1, 1, 1) end end
		if #part[2] > 10 then GameTooltip:AddLine("and " .. #part[2] - 10 .. " more", 0.62, 0.65, 0.71) end
	end
	local stored = ns.Bags.Stored()
	if #stored > 0 then GameTooltip:AddLine((#stored == 1 and "1 more is" or #stored .. " more are") .. " in your bank", 0.62, 0.65, 0.71) end
	GameTooltip:AddLine("They count as soon as you have the look. Until then you are not sent out for them again.", 0.62, 0.65, 0.71, true)
	GameTooltip:AddLine("Click to equip one", 0.43, 0.46, 0.52, true)
	GameTooltip:Show()
end
ns.On("BAGS", function() if list and not Busy() then PaintList() end end)

function A.MakeList()
	list = CreateFrame("Frame", nil, UIParent)
	list:SetSize(WIDE, BAR)
	list:SetFrameStrata("MEDIUM")
	list:Hide()
	T.Box(list)
	T.Movable(list, list, "listPoint")
	local function Drag() A.dragging = true list:StartMoving() end
	local function Drop()
		A.dragging = false
		list:StopMovingOrSizing()
		local left, top = list:GetLeft(), list:GetTop()
		if left and top then ns.db.listPoint = { "TOPLEFT", "BOTTOMLEFT", left, top } end
		PlaceList()
		A.PlaceRares()
	end
	list:SetScript("OnDragStart", Drag)
	list:SetScript("OnDragStop", Drop)
	list:SetScript("OnMouseUp", function(_, button) if button == "RightButton" then Menu(list, nil, true) end end)
	-- the parts you can click: left does it, right has the menu, and any of them drags the whole
	local function Clickable(button)
		button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		button:RegisterForDrag("LeftButton")
		button:SetScript("OnDragStart", Drag)
		button:SetScript("OnDragStop", Drop)
		button.hover = button:CreateTexture(nil, "HIGHLIGHT")
		button.hover:SetAllPoints()
		if not T.Art(button.hover, "Options_List_Hover") then button.hover:SetColorTexture(1, 1, 1, 0.07) end
		button:SetScript("OnEnter", function(self)
			local stop, coming = self.stop or self.entry and self.entry.stop, self.entry and self.entry.coming
			if coming then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText("Turn in to " .. (coming.who or "the quest giver"), 1, 1, 1)
				for _, quest in ipairs(coming.quests) do GameTooltip:AddLine(E.Name(quest), 1, 0.82, 0) end
				GameTooltip:AddLine("Becomes a step as soon as you have finished the quest. This is where it fits on your way.", 0.62, 0.65, 0.71, true)
				GameTooltip:Show()
			end
			if not stop then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(E.Instruction(stop), 1, 1, 1)
			GameTooltip:AddLine(E.Summary(stop), 0.62, 0.65, 0.71, true)
			-- what the icons are
			local rewards = E.Rewards(stop)
			for i = 1, math.min(#rewards, 8) do GameTooltip:AddLine(T.Inline(E.Icon(rewards[i].o), 16) .. " " .. E.Name(rewards[i].o) .. T.Hex(C.dim) .. "  " .. E.KIND_LABEL[rewards[i].kind] .. "|r", 1, 1, 1) end
			if #rewards > 8 then GameTooltip:AddLine("and " .. #rewards - 8 .. " more", 0.62, 0.65, 0.71) end
			if stop.distance then GameTooltip:AddLine(T.Yards(stop.distance) .. " away", 0.62, 0.65, 0.71) end
			GameTooltip:AddLine((stop.seen and "Click to be guided to it, target it and mark it with a skull" or E.IsTarget(stop) and "Click for details" or "Click to do this one now") .. ", right-click to skip and more, drag to move", 0.43, 0.46, 0.52, true)
			GameTooltip:Show()
		end)
		button:SetScript("OnLeave", function() GameTooltip:Hide() end)
		button:SetScript("OnClick", function(self, which)
			GameTooltip:Hide()
			local stop = self.stop or self.entry and self.entry.stop
			if self.entry and self.entry.coming then return end
			if which == "RightButton" then Menu(self, stop, true)
			elseif stop and stop.seen and E.IsTarget(stop) then return
			elseif stop and E.IsTarget(stop) then Details()
			elseif stop then E.SetTarget(stop) end
		end)
	end
	-- the bar
	list.fold = T.IconButton(list, 14, nil, "Interface\\Buttons\\UI-MinusButton-Up", "Show or hide the steps below", function()
		ns.db.listFolded = not ns.db.listFolded
		PaintList()
	end)
	list.fold:SetPoint("TOPRIGHT", -4, -3)
	list.left = T.Text(list, "GameFontHighlightSmall", C.dim, "RIGHT")
	list.left:SetPoint("RIGHT", list.fold, "LEFT", -4, 0)
	list.name = T.Text(list, "GameFontNormal")
	list.name:SetPoint("TOPLEFT", EDGE, -7)
	list.name:SetWidth(WIDE - 110)
	-- how far the zone is. It opens your goals
	local progress = CreateFrame("Button", nil, list)
	progress:SetPoint("TOPLEFT", 0, -BAR)
	progress:SetSize(WIDE, PROGRESS)
	progress.bar = T.Bar(progress, 13)
	progress.bar:SetPoint("TOPLEFT", EDGE, -2)
	progress.bar:SetPoint("TOPRIGHT", -EDGE, -2)
	progress:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	progress:RegisterForDrag("LeftButton")
	progress:SetScript("OnDragStart", Drag)
	progress:SetScript("OnDragStop", Drop)
	progress:SetScript("OnClick", function(_, which)
		GameTooltip:Hide()
		if which == "RightButton" then Menu(progress, nil, true) else ns.Window.ShowGoals() end
	end)
	progress:SetScript("OnEnter", function(self)
		local report = self.report
		if not report then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(report.place.name)
		for _, line in ipairs(T.Goals(report)) do GameTooltip:AddLine(line) end
		GameTooltip:AddLine(" ")
		for _, kind in ipairs(E.KINDS) do
			local part = report.kinds[kind]
			if part and part.total > 0 then
				local have, total = E.Progress(part)
				local color = have >= total and C.green or C.text
				if total > 0 then GameTooltip:AddDoubleLine(E.KIND_PLURAL[kind], have .. " of " .. total, 1, 1, 1, color[1], color[2], color[3]) end
			end
		end
		local without = E.NotCounted(report)
		if without then GameTooltip:AddLine(without, C.dim[1], C.dim[2], C.dim[3], true) end
		if E.overall then
			GameTooltip:AddLine(" ")
			GameTooltip:AddDoubleLine("Everything in the game", E.Percent(E.overall), 1, 0.82, 0, 1, 1, 1)
		end
		GameTooltip:AddLine("Click to choose what to work on, right-click to hide the steps, drag to move", 0.43, 0.46, 0.52, true)
		GameTooltip:Show()
	end)
	progress:SetScript("OnLeave", function() GameTooltip:Hide() end)
	list.progress = progress
	-- the steps
	list.steps = T.List(list, ROW, function(row)
		Clickable(row)
		row.fill = row:CreateTexture(nil, "BACKGROUND")
		row.fill:SetAllPoints()
		if not T.Art(row.fill, "Options_List_Active") then row.fill:SetColorTexture(1, 0.82, 0, 0.15) end
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(16, 16)
		row.icon:SetPoint("LEFT", 4, 0)
		row.right = T.Text(row, "GameFontHighlightSmall", C.dim, "RIGHT")
		row.right:SetPoint("RIGHT", -4, 0)
		-- (in line with each other, whatever the number next to them)
		row.reward = T.Text(row, "GameFontHighlightSmall", C.text, "RIGHT")
		row.title = T.Text(row, "GameFontHighlight")
		row.title:SetPoint("LEFT", 26, 0)
		row.title:SetPoint("RIGHT", row.reward, "LEFT", -6, 0)
	end, PaintStep)
	list.steps:SetWidth(WIDE - 26)
	-- what is left out, below them
	list.out = CreateFrame("Button", nil, list)
	list.out:SetSize(WIDE, OUT)
	list.out:SetPoint("BOTTOMLEFT")
	list.out.text = T.Text(list.out, "GameFontHighlightSmall", C.dim)
	list.out.text:SetPoint("LEFT", EDGE, 2)
	list.out.text:SetWidth(WIDE - 2 * EDGE)
	list.out:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	list.out:RegisterForDrag("LeftButton")
	list.out:SetScript("OnDragStart", Drag)
	list.out:SetScript("OnDragStop", Drop)
	list.out:SetScript("OnClick", GroupMenu)
	list.out:SetScript("OnEnter", function(self)
		T.Paint(self.text, C.text)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		if self.rares then
			GameTooltip:SetText("Rares that can be around here")
			for _, rare in ipairs(self.rares) do
				GameTooltip:AddLine(rare.name, 1, 0.82, 0)
				for i, thing in ipairs(rare.things) do if i <= 5 then GameTooltip:AddLine(T.Inline(E.Icon(thing.o), 16) .. " " .. E.Name(thing.o), 1, 1, 1) end end
			end
			GameTooltip:AddLine("You left rares out, so your steps don't go there. If one shows up, it is added on top. The map has the places where they can be.", 0.62, 0.65, 0.71, true)
			GameTooltip:AddLine("Click to choose what to show", 0.43, 0.46, 0.52, true)
			GameTooltip:Show()
			return
		end
		GameTooltip:SetText("Left out of the steps")
		GameTooltip:AddLine("There is some of this here. It still counts for the bar, and the window has it under \"Everything here\".", 1, 1, 1, true)
		GameTooltip:AddLine("Click to choose what to show", 0.43, 0.46, 0.52, true)
		GameTooltip:Show()
	end)
	list.out:SetScript("OnLeave", function(self)
		T.Paint(self.text, C.dim)
		GameTooltip:Hide()
	end)
	list.out:Hide()
	-- and what you still have to do with what you found
	list.bags = CreateFrame("Button", nil, list)
	list.bags:SetSize(WIDE, OUT)
	list.bags.text = T.Text(list.bags, "GameFontHighlightSmall", C.text)
	list.bags.text:SetPoint("LEFT", EDGE, 2)
	list.bags.text:SetWidth(WIDE - 2 * EDGE)
	list.bags:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	list.bags:RegisterForDrag("LeftButton")
	list.bags:SetScript("OnDragStart", Drag)
	list.bags:SetScript("OnDragStop", Drop)
	list.bags:SetScript("OnClick", BagMenu)
	list.bags:SetScript("OnEnter", function(self)
		T.Paint(self.text, C.accent)
		BagTip(self)
	end)
	list.bags:SetScript("OnLeave", function(self)
		T.Paint(self.text, C.text)
		GameTooltip:Hide()
	end)
	list.bags:Hide()
	-- and the dungeons that wait
	list.later = CreateFrame("Button", nil, list)
	list.later:SetSize(WIDE, OUT)
	list.later.text = T.Text(list.later, "GameFontHighlightSmall", C.dim)
	list.later.text:SetPoint("LEFT", EDGE, 2)
	list.later.text:SetWidth(WIDE - 2 * EDGE)
	list.later.text:SetWordWrap(false)
	list.later:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	list.later:RegisterForDrag("LeftButton")
	list.later:SetScript("OnDragStart", Drag)
	list.later:SetScript("OnDragStop", Drop)
	list.later:SetScript("OnClick", RunMenu)
	list.later:SetScript("OnEnter", function(self)
		T.Paint(self.text, C.text)
		RunTip(self)
	end)
	list.later:SetScript("OnLeave", function(self)
		T.Paint(self.text, C.dim)
		GameTooltip:Hide()
	end)
	list.later:Hide()
	-- and the zone you are in, while your steps are of another one
	list.full = CreateFrame("Button", nil, list)
	list.full:SetSize(WIDE, OUT)
	list.full.text = T.Text(list.full, "GameFontHighlightSmall", C.text)
	list.full.text:SetPoint("LEFT", EDGE, 2)
	list.full.text:SetWidth(WIDE - 2 * EDGE)
	list.full:RegisterForDrag("LeftButton")
	list.full:SetScript("OnDragStart", Drag)
	list.full:SetScript("OnDragStop", Drop)
	list.full:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
		GameTooltip:SetText("Your quest log is full")
		GameTooltip:AddLine("Hand in or abandon a quest. Then the quests you can pick up here are steps again.", 0.62, 0.65, 0.71, true)
		GameTooltip:Show()
	end)
	list.full:SetScript("OnLeave", function() GameTooltip:Hide() end)
	list.full:Hide()
	list.there = CreateFrame("Button", nil, list)
	list.there:SetSize(WIDE, OUT)
	list.there.text = T.Text(list.there, "GameFontHighlightSmall", C.text)
	list.there.text:SetPoint("LEFT", EDGE, 2)
	list.there.text:SetWidth(WIDE - 2 * EDGE)
	list.there:RegisterForClicks("LeftButtonUp")
	list.there:RegisterForDrag("LeftButton")
	list.there:SetScript("OnDragStart", Drag)
	list.there:SetScript("OnDragStop", Drop)
	list.there:SetScript("OnClick", function()
		GameTooltip:Hide()
		E.SwitchHere()
	end)
	list.there:SetScript("OnEnter", function(self)
		local home = E.Home()
		T.Paint(self.text, C.accent)
		if not home then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText("Your steps are still those of " .. home.name)
		GameTooltip:AddLine("One of them brought you here. After it you go on there.", 0.62, 0.65, 0.71, true)
		GameTooltip:AddLine("Click to do " .. E.here.place.name .. " instead", 0.43, 0.46, 0.52, true)
		GameTooltip:Show()
	end)
	list.there:SetScript("OnLeave", function(self)
		T.Paint(self.text, C.text)
		GameTooltip:Hide()
	end)
	list.there:Hide()
	-- the boxes: your step as large as a title, with a gold edge, the others smaller
	local function Box(main)
		local box = CreateFrame("Button", nil, list)
		local size = main and 24 or 18
		box.inset = EDGE + size + 8
		box.plain = box.inset
		box:SetWidth(WIDE)
		T.Box(box, main and C.accent)
		Clickable(box)
		box.icon = box:CreateTexture(nil, "ARTWORK")
		box.icon:SetSize(size, size)
		box.icon:SetPoint("TOPLEFT", EDGE, -EDGE)
		box.text = T.Text(box, main and "GameFontNormalLarge" or "GameFontHighlight")
		box.text:SetPoint("TOPLEFT", box.inset, -EDGE)
		box.text:SetWidth(WIDE - box.inset - (main and 60 or EDGE))
		box.text:SetWordWrap(true)
		box.lines = T.Text(box, "GameFontHighlight", main and C.text or C.dim)
		box.lines:SetWidth(WIDE - box.inset - EDGE)
		box.lines:SetWordWrap(true)
		box.lines:SetSpacing(3)
		box.main = main
		box.number = T.Text(box, "GameFontHighlightSmall", C.dim, "RIGHT")
		box.number:SetPoint("TOPRIGHT", -EDGE, -EDGE - 2)
		if main then
			box.quest = T.IconButton(box, 18, "questlog-tab-icon-quest", "Interface\\Icons\\INV_Misc_Note_01", "Open in quest log", QuestClick)
			box.quest:SetPoint("BOTTOMRIGHT", -EDGE + 3, EDGE - 3)
			box.quest:Hide()
		end
		box:Hide()
		return box
	end
	list.main, list.near = Box(true), {}
	list.boxes = { list.main }
	for i = 1, NEAR + 1 do
		list.near[i] = Box()
		list.boxes[i + 1] = list.near[i]
	end
	list.more = CreateFrame("Frame", nil, list)
	list.more:SetSize(WIDE, 22)
	T.Box(list.more)
	list.more.text = T.Text(list.more, "GameFontHighlightSmall", C.dim)
	list.more.text:SetPoint("LEFT", EDGE, 0)
	list.boxes[#list.boxes + 1] = list.more
	PlaceList()
	A.list = list
end

ns.On("LOADED", function()
	hud = CreateFrame("Button", nil, UIParent)
	-- the arrow on top, what to do centred below it
	hud:SetSize(360, 112)
	hud:SetFrameStrata("MEDIUM")
	hud:Hide()
	hud.icon = hud:CreateTexture(nil, "ARTWORK")
	hud.icon:SetPoint("CENTER", hud, "TOP", 0, -34)
	local function Line(font, y)
		local text = T.WorldText(hud, font, nil, "CENTER")
		text:SetPoint("TOPLEFT", 4, y)
		text:SetPoint("TOPRIGHT", -4, y)
		return text
	end
	hud.title = Line("GameFontNormalLarge", -71)
	hud.sub = Line("GameFontHighlight", -93)
	hud.name = Line("GameFontNormal", -71)
	-- what to get there, one per line, as far down as it needs
	hud.goods = T.WorldText(hud, "GameFontHighlight", nil, "CENTER")
	hud.goods:SetPoint("TOP", 0, -113)
	hud.goods:SetWidth(340)
	hud.goods:SetWordWrap(true)
	hud.goods:SetSpacing(3)
	hud.stretch = T.Shade(hud, 64)
	local ok, model = pcall(CreateFrame, "PlayerModel", nil, hud)
	if ok and model then
		hud.model = model
		model:SetSize(80, 80)
		model:SetPoint("BOTTOM", hud, "TOP", -76, -68)
		model:EnableMouse(false)
		-- head and shoulders; the model arrives a moment after asking for it
		local function Frame() if model.SetPortraitZoom then model:SetPortraitZoom(0.7) end end
		model:SetScript("OnModelLoaded", Frame)
		model:SetScript("OnShow", Frame)
		model:Hide()
	end
	hud:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	hud:SetScript("OnClick", function(_, button)
		if button == "RightButton" then Menu(hud, E.target) else Details() end
	end)
	hud:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		local stop = E.target
		GameTooltip:SetText(stop and E.Instruction(stop) or "ATT Compass", 1, 1, 1)
		for i, good in ipairs(stop and E.Goods(stop) or {}) do
			if i > 15 then break end
			GameTooltip:AddLine(good.name, 0.62, 0.65, 0.71, true)
		end
		if E.Tour() then GameTooltip:AddLine("On your route through " .. E.Tour().name .. ": " .. E.TourLeft() .. " to go", 1, 0.82, 0, true) end
		GameTooltip:AddLine("Click for details, right-click to skip, hide and more, drag to move", 0.43, 0.46, 0.52, true)
		GameTooltip:Show()
	end)
	hud:SetScript("OnLeave", function() GameTooltip:Hide() end)
	T.Movable(hud, hud, "arrowPoint")
	-- the item can't move along: it waits until the arrow is let go
	hud:HookScript("OnDragStart", function() A.dragging = true A.PlaceItem() end)
	hud:HookScript("OnDragStop", function() A.dragging = false A.PlaceItem() end)
	T.Scale(hud, "arrowPoint", ns.db.arrowScale, "TOP", 0, -150)
	A.MakeList()
	local since = 0
	hud:SetScript("OnUpdate", function(_, elapsed)
		since = since + elapsed
		if since < 0.04 then return end
		since = 0
		A.Tick()
	end)
	A.frame = hud
end)
ns.On("SCALE", function()
	T.Scale(hud, "arrowPoint", ns.db.arrowScale, "TOP", 0, -150)
	A.PlaceItem()
end)
ns.On("TARGET", A.Update)

---------------------------------------------------------------------------
-- A rare is near: as large as the name of a zone you enter, in the same letters, and it fades by itself
---------------------------------------------------------------------------
ns.On("LOADED", function()
	local call = CreateFrame("Frame", nil, UIParent)
	call:SetSize(760, 84)
	call:SetFrameStrata("HIGH")
	call:SetPoint("TOP", 0, -150)
	call:Hide()
	T.Shade(call, 0)
	call.title = T.WorldText(call, ZoneTextFont and "ZoneTextFont" or "GameFontNormalHuge", C.accent, "CENTER")
	call.title:SetPoint("TOPLEFT", 0, -10)
	call.title:SetPoint("TOPRIGHT", 0, -10)
	call.sub = T.WorldText(call, "GameFontNormalHuge", C.text, "CENTER")
	call.sub:SetPoint("BOTTOMLEFT", 0, 12)
	call.sub:SetPoint("BOTTOMRIGHT", 0, 12)
	local STAYS, age = 7, 0
	call:SetScript("OnUpdate", function(self, elapsed)
		age = age + elapsed
		if age > STAYS then self:Hide() else self:SetAlpha(math.max(0, math.min(1, age * 5, STAYS - age))) end
	end)
	A.call = call
	function A.Call(title, sub)
		call.title:SetText(title)
		call.sub:SetText(sub)
		age = 0
		call:SetAlpha(0)
		call:Show()
	end
end)

---------------------------------------------------------------------------
-- "Done": a line above the arrow that fades by itself
---------------------------------------------------------------------------
ns.On("LOADED", function()
	local toast = CreateFrame("Frame", nil, UIParent)
	toast:SetSize(420, 40)
	toast:SetFrameStrata("MEDIUM")
	toast:SetPoint("BOTTOM", hud, "TOP", 0, 8)
	toast:Hide()
	toast.title = T.Text(toast, "GameFontNormalLarge", nil, "CENTER")
	toast.title:SetPoint("TOPLEFT")
	toast.title:SetPoint("TOPRIGHT")
	toast.sub = T.Text(toast, "GameFontHighlight", nil, "CENTER")
	toast.sub:SetPoint("BOTTOMLEFT")
	toast.sub:SetPoint("BOTTOMRIGHT")
	local age = 0
	toast:SetScript("OnUpdate", function(self, elapsed)
		age = age + elapsed
		if age > 5 then self:Hide() else self:SetAlpha(math.min(1, 5 - age)) end
	end)
	A.toast = toast
	ns.On("TOURDONE", function(tour)
		toast.title:SetText("End of your route through " .. tour.name)
		toast.sub:SetText(tour.skipped > 0 and "Only what you skipped is left: " .. tour.skipped or "There is nothing more to walk to right now")
		age = 0
		toast:SetAlpha(1)
		toast:Show()
	end)
	ns.On("DONE", function(things, report)
		if not ns.db.sayDone then return end
		local name = E.Name(things[1].o)
		toast.title:SetText("Done: " .. name .. (#things > 1 and " and " .. (#things - 1) .. " more" or ""))
		local mine = report.total - report.other
		if report.any >= report.total and report.have >= mine then toast.sub:SetText(report.place.name .. " is fully complete!")
		elseif E.Goal() == "own" and report.have >= mine then toast.sub:SetText(E.Me() .. " is done in " .. report.place.name .. ". " .. (report.total - report.any) .. " left for your account")
		else
			local have, total = E.Progress(report)
			toast.sub:SetText(have .. " of " .. total .. " in " .. report.place.name .. ", " .. E.GoalName())
		end
		age = 0
		toast:SetAlpha(1)
		toast:Show()
	end)
end)
