-- What a step wants you to hand over is bought first, taken out of the mailbox, and only then handed in: steps of their own.
-- For the rest your step says that you could also buy it: everything you still need that players can trade. At the auction
-- house there is a list for the zone you are doing. Compass only looks it up: buying is always up to you.
-- Say you will buy something, and its step goes away until you have it.
local _, ns = ...
local E = ns.Engine
local A = {}
ns.Auction = A

local BOUND = 1 -- how an item binds: this never gets to the auction house
local FREE = { [0] = true, [2] = true, [3] = true } -- and these can
local WIDE, ROW, MOST, HEAD = 330, 24, 12, 56

local function Info(id)
	local ok, name, link, quality, _, _, _, _, _, _, _, _, _, _, bind = pcall(C_Item and C_Item.GetItemInfo or GetItemInfo, id)
	if not ok then return nil end
	return ns.Text(name), ns.Text(link), ns.Num(quality), ns.Num(bind)
end
-- Whether players can trade it. The game only knows an item a moment after it is asked about: nil until then
local function Tradable(id, o)
	if o and o.b == BOUND then return false end
	local name, _, _, bind = Info(id)
	if not name then A.waiting = true return nil end
	return FREE[bind or 0] or false
end

A.Tradable = Tradable
local function InBags(id)
	local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(id) end)
	return ok and ns.Num(count) or 0
end
---------------------------------------------------------------------------
-- Buy it, take it out of the mailbox or the bank: the steps before handing something over
---------------------------------------------------------------------------
A.WHAT = { shop = "Buy at", mail = "Collect from", bank = "Take from" }
A.WHERE = { shop = "the auction house", mail = "the mailbox", bank = "your bank" }
A.ICON = { shop = "Interface\\Minimap\\Tracking\\Auctioneer", mail = "Interface\\Minimap\\Tracking\\Mailbox", bank = "Interface\\Minimap\\Tracking\\Banker" }
local FOLK = { shop = "Auctioneer", mail = "Mailbox", bank = "Banker" }
-- (these have one, also when nobody knows the spot)
local CITIES = { [1453] = true, [1454] = true, [1455] = true, [1456] = true, [1457] = true, [1458] = true }
function A.City(map) return CITIES[map] or false end
local forStep = {} -- { [item] = { id, count, need, place } }: what the step at the auction house is for
local counted = {} -- the items any of these steps is about
function A.Counts(id) return counted[id] or false end
function A.Named(item) return (item.count > 1 and item.count .. "x " or "") .. (item.name or Info(item.id) or "an item") end

local function Total(id)
	local ok, count = pcall(function() return (C_Item and C_Item.GetItemCount or GetItemCount)(id, true) end)
	return math.max(ok and ns.Num(count) or 0, InBags(id))
end
-- How much of it is still in the mailbox
local function Mailed(id)
	local mail = ns.char.mailed and ns.char.mailed[id]
	return mail and math.max(0, mail.count - math.max(0, Total(id) - mail.base)) or 0
end
local function Mail(id, count)
	ns.char.mailed[id] = count > 0 and { count = count, base = Total(id) } or nil
	ns.Changed(0.5)
	ns.Fire("AUCTION")
end
function A.Paid(stop) for _, item in ipairs(stop.items) do Mail(item.id, Mailed(item.id) + item.count) end end

-- The steps in this place for the hand-ins of these zones
function A.Steps(reports, place, me)
	local needs, order, whom, seen = {}, {}, {}, {}
	forStep, counted = {}, {}
	local function Look(report, thing, ahead)
			local quest = thing.viaQuest or thing.o
			local one = seen[quest.questID]
			if A.Rewarded(thing) then one = false -- (another reward of it can still be wanted)
			elseif one == nil then
				-- (that zone was looked at a while ago)
				local status = E.QuestStatus(quest, ahead)
				if ns.att.IsQuestFlaggedCompleted(quest.questID) then status = "done" end
				one = (status == "item" or status == "ready" or status == "active" and thing.wants) and not E.Hidden(thing) and { things = {}, items = {}, place = report.place, who = status == "active" and (E.Name(quest)) or thing.who } or false
				-- all of it has to be possible, or the rest is no use
				for _, item in ipairs(one and (thing.wants or thing.bring) or {}) do
					if one and Total(item.id) + Mailed(item.id) < item.need and not (ns.db.auction and Tradable(item.id, ns.att.SearchForObject("itemID", item.id, "field"))) then one = false end
				end
				seen[quest.questID] = one
				for _, item in ipairs(one and (thing.wants or thing.bring) or {}) do
					local need = needs[item.id]
					if not need then
						need = { id = item.id, need = 0, users = {}, place = report.place }
						needs[item.id], order[#order + 1] = need, need
					end
					need.need = need.need + item.need
					need.users[#need.users + 1] = one
				end
			end
			if one and not E.Collected(thing.o) then one.things[#one.things + 1] = thing end
	end
	local later = {}
	for _, report in ipairs(reports) do
		for _, thing in ipairs(report.handIns or {}) do
			local quest = thing.viaQuest or thing.o
			if not ns.att.IsQuestFlaggedCompleted(quest.questID) and E.QuestStatus(quest) == "blocked" then later[#later + 1] = { report, thing, quest }
			else Look(report, thing) end
		end
	end
	-- what opens once you have handed over the rest of this list: you want that with you on the same trip (Runecloth comes
	-- after Wool, Silk and Mageweave)
	local more = true
	while more do
		more = false
		for index = #later, 1, -1 do
			local report, thing, quest = unpack(later[index])
			local open = true
			for _, before in ipairs(E.Missing(quest)) do open = open and seen[before.questID] end
			if open then
				table.remove(later, index)
				Look(report, thing, true)
				more = true
			end
		end
	end
	local lists = { mail = {}, bank = {}, shop = {} }
	for _, need in ipairs(order) do
		local bags, id = InBags(need.id), need.id
		-- (looks again when you get some)
		E.Now.watched[id] = E.Now.watched[id] or { have = bags, needs = {} }
		local left = need.need - bags
		local function Take(kind, there)
			local count = math.min(left, there)
			if count <= 0 then return end
			left = left - count
			counted[id] = true
			table.insert(lists[kind], { id = id, count = count, need = need.need, name = (Info(id)), users = need.users, place = need.place })
		end
		Take("mail", Mailed(id))
		Take("bank", Total(id) - bags)
		Take("shop", math.huge)
	end
	local stops = {}
	local function Step(kind, items, key)
		local points = #items > 0 and ns.Engine.Questie.Folk(FOLK[kind], place) or {}
		if #items == 0 or #points == 0 and not (kind ~= "bank" and CITIES[place.map]) then return end
		local ids, names, things, had = {}, {}, {}, {}
		for index, item in ipairs(items) do
			ids[index] = item.id
			for _, user in ipairs(item.users) do
				if not had[user] then
					had[user] = true
					local name = user.who or "a quest giver"
					if not had[name] then names[#names + 1] = name end
					had[name] = true
					for _, thing in ipairs(user.things) do things[#things + 1] = thing end
				end
			end
		end
		if #things == 0 then return end
		table.sort(ids)
		local near = E.Nearest(points, me) or points[1]
		local npc = near and near.who
		local who = npc and E.NPCName(npc) or nil
		key = key or "shop:" .. kind .. ":" .. table.concat(ids, ",")
		points = #points > 0 and points or nil
		stops[#stops + 1] = {
			key = key, shop = kind, items = items, whom = names, things = things, unlocks = 0, who = who, place = place, points = points, away = false,
			lead = { key = key, kind = "shop", shop = kind, o = things[1].o, status = "ready", verb = A.WHAT[kind], who = who, whoKind = npc and "n" or nil, whoID = npc, points = points },
		}
	end
	for _, kind in ipairs({ "mail", "bank", "shop" }) do
		-- what you skipped stays skipped, also when something else is needed as well later
		local skipped, open = {}, {}
		for key in pairs(ns.session.skipped) do
			local list = type(key) == "string" and key:match("^shop:" .. kind .. ":(.+)$")
			local items = {}
			for id in (list or ""):gmatch("%d+") do
				for _, item in ipairs(lists[kind]) do
					if item.id == tonumber(id) and not skipped[item.id] then
						skipped[item.id] = true
						items[#items + 1] = item
					end
				end
			end
			Step(kind, items, key)
		end
		for _, item in ipairs(lists[kind]) do if not skipped[item.id] then open[#open + 1] = item end end
		Step(kind, open)
		if kind == "shop" then for _, item in ipairs(open) do forStep[item.id] = item end end
	end
	return stops
end

-- Calls Add(item id, how many you still miss, o, how many in all) for everything of this Thing that can be bought instead
local function Parts(thing, Add)
	local quest = thing.viaQuest or thing.kind == "quest" and thing.o or nil
	if thing.bring then
		for _, item in ipairs(thing.bring) do Add(item.id, item.need - InBags(item.id), nil, item.need) end
	elseif thing.startItem and (thing.status == "ready" or thing.status == "roam" or thing.status == "unknown") then
		-- (it can be bound without the quest knowing)
		local item = ns.att.SearchForObject("itemID", thing.startItem, "field")
		Add(thing.startItem, 1 - InBags(thing.startItem), item, 1)
	elseif quest and thing.status == "active" then
		for _, child in ipairs(quest.g or {}) do
			for _, cost in ipairs(child.key == "objectiveID" and type(child.cost) == "table" and child.cost or {}) do
				if type(cost) == "table" and cost[1] == "i" and cost[2] then Add(cost[2], (cost[3] or 1) - InBags(cost[2]), nil, cost[3] or 1) end
			end
		end
	elseif not quest and thing.o.itemID and thing.verb ~= "Buy from" and thing.verb ~= "Learn from" and not ns.Bags.Has(thing.o) then
		local id = math.floor(thing.o.itemID)
		Add(id, 1 - InBags(id), thing.o, 1)
	end
end

---------------------------------------------------------------------------
-- "I'll buy this one"
---------------------------------------------------------------------------
-- What is still missing of a Thing: { id, need, o }. nil when buying does not finish it
local function Missing(thing)
	local quest = thing.viaQuest or thing.kind == "quest" and thing.o or nil
	if thing.helps or thing.failed or thing.status == "turnin" then return nil end
	local items = {}
	Parts(thing, function(id, count, o, need) if count > 0 then items[#items + 1] = { id = id, need = need, o = o } end end)
	if #items == 0 then return nil end
	if quest and thing.status == "active" and not thing.bring then
		-- (something to kill or to find as well: then you have to go there anyway)
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, quest.questID)
		local open = 0
		for _, objective in ipairs(ok and type(objectives) == "table" and objectives or {}) do
			if not objective.finished then
				if objective.type ~= "item" then return nil end
				open = open + 1
			end
		end
		if open ~= #items then return nil end
	end
	return items
end
function A.IsBought(id) return ns.char.buying ~= nil and ns.char.buying[id] ~= nil end
-- The reward of a quest you can do over and over, already in your bags or bank: doing it again gives you nothing new
function A.Rewarded(thing)
	local quest = thing.viaQuest
	return quest and quest.repeatable and thing.status ~= "active" and thing.status ~= "turnin" and ns.Bags.Has(thing.o) or false
end
-- Whether a Thing is no step now: you have it with you, or you said you will buy it
function A.Away(thing)
	if A.Rewarded(thing) then return true end
	local o = thing.o
	if not thing.viaQuest then
		if ns.Bags.Has(o) then return true end
		-- (a recipe you still have to learn, for example)
		if thing.kind ~= "quest" and o.itemID and not o.sourceID and InBags(math.floor(o.itemID)) > 0 then return true end
	end
	if not next(ns.char.buying or {}) then return false end
	local items = Missing(thing)
	if not items then return false end
	for _, item in ipairs(items) do if not A.IsBought(item.id) then return false end end
	return true
end
-- What of this step you could buy instead: { name, items }
function A.Offer(stop)
	local offer = {}
	if not ns.db.auction then return offer end
	for _, thing in ipairs(stop.things) do
		local items = not A.Away(thing) and Missing(thing) or nil
		for _, item in ipairs(items or {}) do
			item.name = Info(item.id)
			if not Tradable(item.id, item.o) then items = nil break end
		end
		local names = {}
		for index, item in ipairs(items or {}) do names[index] = (item.need > 1 and item.need .. "x " or "") .. item.name end
		if items then offer[#offer + 1] = { name = table.concat(names, ", "), items = items, stop = stop, place = stop.place or E.here and E.here.place } end
	end
	return offer
end
function A.Mark(item, on)
	local place = item.place
	ns.char.buying[item.id] = on and { id = item.id, name = item.name, need = item.need, place = place and { id = place.id, map = place.map, name = place.name } or nil } or nil
	ns.Changed(0)
	ns.Fire("AUCTION")
end
function A.Buy(one)
	for _, item in ipairs(one.items) do
		item.place = one.place
		A.Mark(item, true)
	end
	-- never keep guiding to it
	local target = E.target
	if target and target.key == one.stop.key and A.Away(target.lead) then
		E.target, E.pinned = nil, false
		ns.Fire("TARGET")
	end
	ns.Print("You'll buy " .. one.name .. ", so its step is gone. Changed your mind? Right-click the steps and look under \"What you'll buy\".")
end
function A.Bought()
	local items = {}
	for _, item in pairs(ns.char.buying or {}) do items[#items + 1] = item end
	table.sort(items, function(a, b) return a.name < b.name end)
	return items
end
-- What has arrived in your bags needs no reminder any more
local function Arrived()
	local some = false
	-- (out of the mailbox: what you use up later doesn't go back in)
	for id, mail in pairs(ns.char.mailed) do
		local left = Mailed(id)
		ns.char.mailed[id] = left > 0 and { count = left, base = Total(id) } or nil
	end
	for id, item in pairs(ns.char.buying or {}) do
		if InBags(id) >= item.need then
			ns.char.buying[id] = nil
			some = true
		end
	end
	if some then
		ns.Changed(0)
		ns.Fire("AUCTION")
	end
end
-- What can be bought of these Things: { id, name, count, need, thing, place }
local NOW = { ready = true, active = true, unknown = true, roam = true, dungeon = true }
local function Collect(things, place, items, seen)
	for _, thing in ipairs(things) do
		if NOW[thing.status] and not thing.leave and not E.Hidden(thing) and not E.Collected(thing.o) then
			Parts(thing, function(id, count, o, need)
				if count <= 0 or seen[id] then return end
				seen[id] = true
				if Tradable(id, o) then items[#items + 1] = { id = id, name = (Info(id)), count = count, need = need, thing = thing, place = place } end
			end)
		end
	end
end
local function Named(item) return (item.count > 1 and item.count .. "x " or "") .. item.name end

-- For your step, after "Also at the auction house": "", or which of it, or nil when nothing is
function A.Line(stop)
	if not (ns.db.auction and stop) then return nil end
	local items = {}
	Collect(stop.things, stop.place, items, {})
	if #items == 0 then return nil end
	-- (a name only when it isn't clear already what it is about)
	if #items == 1 and #stop.things == 1 and items[1].count == 1 then return "" end
	-- never "and 1 more": then there is room for that one too
	local count, texts = #items <= 3 and #items or 2, {}
	for i = 1, count do texts[i] = Named(items[i]) end
	return ": " .. table.concat(texts, ", ") .. (#items > count and " and " .. #items - count .. " more" or "")
end

---------------------------------------------------------------------------
-- At the auction house
---------------------------------------------------------------------------
local open, sheet
local first = {} -- what was ticked when the list was opened: on top. (nothing jumps while you tick)
local function House()
	for _, name in ipairs({ "AuctionHouseFrame", "AuctionFrame" }) do
		local frame = _G[name]
		if frame and frame.IsShown and frame:IsShown() then return frame end
	end
end
-- What the zones you are busy with still need
function A.List()
	local items, seen, wanted = {}, {}, {}
	for _, place in ipairs(E.ShopFor()) do
		local report = E.ReportOf(place)
		if report then
			local things = {}
			for _, thing in ipairs(report.things) do if ns.db.kinds[thing.kind] ~= false then things[#things + 1] = thing end end
			Collect(things, report.place, items, seen)
		else wanted[#wanted + 1] = place end
	end
	-- (looked up for the next time, one at a time)
	local place = wanted[1] and not ns.JobRunning("open") and E.PlaceForMap(wanted[1].map)
	if place then E.Open(place) end
	-- what your step here is for
	for id, item in pairs(forStep) do
		for index = #items, 1, -1 do if items[index].id == id then table.remove(items, index) end end
		seen[id] = true
		items[#items + 1] = { id = id, name = A.Named({ id = id, count = 1 }), count = item.count, need = item.need, place = item.place, thing = item.users[1].things[1], step = true }
	end
	-- what you said you'll buy is always there, also from another zone
	for id, item in pairs(ns.char.buying or {}) do
		local count = item.need - InBags(id)
		if not seen[id] and count > 0 then
			seen[id] = true
			items[#items + 1] = { id = id, name = item.name, count = count, need = item.need, place = item.place }
		end
	end
	for _, item in ipairs(items) do item.first = item.step or first[item.id] or false end
	table.sort(items, function(a, b)
		if a.first ~= b.first then return a.first end
		if a.name ~= b.name then return a.name < b.name end
		return a.id < b.id
	end)
	return items
end
-- The game's own search, as if you typed it
local function Search(item)
	local house = House()
	local bar = house and house.SearchBar
	local fine = bar and pcall(function()
		-- (another addon's tab can be open)
		if not bar:IsVisible() and AuctionHouseFrameDisplayMode then house:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy) end
		if house.SetSearchText then house:SetSearchText(item.name) else bar.SearchBox:SetText(item.name) end
		bar:StartSearch()
	end)
	if not fine then ns.Print("The search did not start. Look for " .. item.name .. " yourself.") end
end
local Paint
local function Make(house)
	local T = ns.Theme
	open = T.Button(house, "", function()
		first = {}
		for id in pairs(ns.char.buying or {}) do first[id] = true end
		sheet:SetShown(not sheet:IsShown())
		Paint()
	end)
	open:SetPoint("TOPLEFT", house, "TOPRIGHT", 4, -28)
	open.tip = "What you still need and can look for here. Click for the list. You buy it yourself."
	sheet = CreateFrame("Frame", nil, house)
	sheet:SetWidth(WIDE)
	sheet:SetPoint("TOPLEFT", open, "BOTTOMLEFT", 0, -4)
	sheet:SetFrameStrata("HIGH")
	sheet:EnableMouse(true)
	T.Box(sheet)
	sheet.text = T.Text(sheet, "GameFontHighlightSmall", T.color.dim)
	sheet.text:SetPoint("TOPLEFT", 10, -10)
	sheet.text:SetWidth(WIDE - 20)
	sheet.text:SetWordWrap(true)
	sheet.items = T.List(sheet, ROW, function(row)
		row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
		row.check:SetSize(22, 22)
		row.check:SetPoint("LEFT", 0, 0)
		row.check:SetScript("OnClick", function(self) A.Mark(row.entry.item, self:GetChecked() and true or false) end)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(18, 18)
		row.icon:SetPoint("LEFT", 26, 0)
		row.name = T.Text(row, "GameFontHighlightSmall")
		row.name:SetPoint("LEFT", 50, 0)
		row.name:SetPoint("RIGHT", -4, 0)
		row:SetScript("OnEnter", function(self)
			local item = self.entry.item
			local quest = item.thing and (item.thing.viaQuest or item.thing.kind == "quest" and item.thing.o)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetHyperlink("item:" .. item.id)
			if quest then GameTooltip:AddLine("For the quest " .. (E.Name(quest)), 1, 0.82, 0, true) end
			if item.place then GameTooltip:AddLine("Needed in " .. item.place.name, 0.62, 0.65, 0.71, true) end
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row:SetScript("OnClick", function(self) Search(self.entry.item) end)
	end, function(row, entry)
		local item = entry.item
		local _, _, quality = Info(item.id)
		local colors = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
		local ok, icon = pcall(function() return C_Item.GetItemIconByID(item.id) end)
		row.icon:SetTexture(ok and icon or item.thing and E.Icon(item.thing.o) or nil)
		row.check:SetChecked(A.IsBought(item.id))
		row.name:SetText((item.count > 1 and item.count .. "x " or "") .. (colors and colors.hex or "") .. item.name .. (colors and colors.hex and "|r" or ""))
	end)
	sheet.items:SetPoint("TOPLEFT", 8, -HEAD)
	sheet.items:SetWidth(WIDE - 34)
	sheet.off = T.Button(sheet, "Don't show this", function()
		ns.db.auction = false
		ns.Print("No more auction house list. You can bring them back in the options.")
		ns.Fire("AUCTION")
	end)
	sheet.off:SetPoint("BOTTOMRIGHT", -10, 8)
	sheet:Hide()
	house:HookScript("OnHide", function() sheet:Hide() end)
	A.open, A.sheet = open, sheet
end
function Paint()
	local house = ns.db.auction and House()
	local items = house and A.List() or {}
	if not open then
		if #items == 0 then return end
		Make(house)
	end
	open:SetShown(#items > 0)
	if #items == 0 then sheet:Hide() return end
	open:SetText(#items == 1 and "1 thing you need" or #items .. " things you need")
	open:Fit()
	if not sheet:IsShown() then return end
	local data = {}
	for index, item in ipairs(items) do data[index] = { item = item } end
	local rows = math.min(#data, MOST)
	sheet.items:SetHeight(rows * ROW)
	sheet:SetHeight(HEAD + rows * ROW + 42)
	sheet.text:SetText("Tick what you'll buy, then its step goes away. Click a name to search for it. It may not be for sale right now.")
	sheet.items:Set(data, true)
end
local function Soon() ns.Debounce("auction", 0.5, function() if House() or open then Paint() end end) end

ns.On("UPDATED", function() if House() then Soon() end end)
ns.On("AUCTION", function()
	Paint()
	if ns.Arrow and ns.Arrow.PaintBoxes then ns.Arrow.PaintBoxes() end
end)
---------------------------------------------------------------------------
-- What was bought goes to the mailbox
---------------------------------------------------------------------------
-- (only what a step is about: the rest is yours)
local function Bought(id, count) if id and counted[id] then Mail(id, Mailed(id) + (count or 1)) end end
local paying, bids, shownKey, openedAt = nil, {}, nil, nil
local function Hook()
	local house = C_AuctionHouse
	if not (house and hooksecurefunc) or A.hooked then return end
	A.hooked = true
	if house.ConfirmCommoditiesPurchase then pcall(hooksecurefunc, house, "ConfirmCommoditiesPurchase", function(id, count) paying = { ns.Num(id), ns.Num(count) } end) end
	if house.PlaceBid then
		pcall(hooksecurefunc, house, "PlaceBid", function(auction)
			local ok, info = pcall(function() return house.GetAuctionInfoByID and house.GetAuctionInfoByID(auction) end)
			local key = ok and type(info) == "table" and info.itemKey or shownKey
			if ns.Num(auction) and key then bids[auction] = { ns.Num(key.itemID), ok and type(info) == "table" and ns.Num(info.quantity) or 1 } end
		end)
	end
end
-- What is really in there, once it is open
local function ReadMail()
	if not openedAt then return end
	-- (the game needs a moment to fill it: an empty one is no news yet)
	if GetTime() - openedAt < 2 then ns.Debounce("mailbox", 1, ReadMail) return end
	local ok, found, all = pcall(function()
		local sums, shown, total = {}, GetInboxNumItems()
		for mail = 1, shown do
			-- (somebody wants money for it: that is not yours yet)
			local due = select(6, GetInboxHeaderInfo(mail))
			for slot = 1, (ns.Num(due) or 0) == 0 and (ATTACHMENTS_MAX_RECEIVE or 16) or 0 do
				local _, id, _, count = GetInboxItem(mail, slot)
				id = ns.Num(id)
				if id then sums[id] = (sums[id] or 0) + (ns.Num(count) or 1) end
			end
		end
		return sums, not total or shown >= total
	end)
	if not ok then return end
	local ids = {}
	for id in pairs(counted) do ids[id] = true end
	for id in pairs(ns.char.mailed) do ids[id] = true end
	for id in pairs(ids) do
		local count = found[id] or 0
		if count ~= Mailed(id) and (all or count > 0) then Mail(id, count) end
	end
end
-- Where you used one, for who has no Questie
local function Remember(kind)
	pcall(function()
		local map = C_Map.GetBestMapForUnit("player")
		local x, y = C_Map.GetPlayerMapPosition(map, "player"):GetXY()
		x, y = ns.Num(x), ns.Num(y)
		if ns.Num(map) and x and y then
			ns.db.usedAt[kind] = ns.db.usedAt[kind] or {}
			ns.db.usedAt[kind][map] = { map, x * 100, y * 100 }
		end
	end)
end
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_PURCHASE_COMPLETED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_SHOW", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE", "BANKFRAME_OPENED" }) do
		pcall(eyes.RegisterEvent, eyes, event)
	end
	eyes:SetScript("OnEvent", function(_, event, what)
		if event == "COMMODITY_PURCHASE_SUCCEEDED" then
			if paying then Bought(paying[1], paying[2]) end
			paying = nil
		elseif event == "COMMODITY_PURCHASE_FAILED" then paying = nil
		elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
			local bid = ns.Num(what) and bids[what]
			if bid then
				bids[what] = nil
				Bought(bid[1], bid[2])
			end
		elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then shownKey = type(what) == "table" and what or nil
		elseif event == "AUCTION_HOUSE_SHOW" then
			Hook()
			Remember("Auctioneer")
		elseif event == "BANKFRAME_OPENED" then Remember("Banker")
		elseif event == "MAIL_SHOW" then
			openedAt = GetTime()
			Remember("Mailbox")
			ns.Debounce("mailbox", 2, ReadMail)
		elseif event == "MAIL_CLOSED" then openedAt = nil
		elseif event == "MAIL_INBOX_UPDATE" then ns.Debounce("mailbox", 0.5, ReadMail) end
	end)
end)
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "BAG_UPDATE_DELAYED", "GET_ITEM_INFO_RECEIVED" }) do pcall(eyes.RegisterEvent, eyes, event) end
	eyes:SetScript("OnEvent", function(_, event)
		if event == "BAG_UPDATE_DELAYED" then ns.Debounce("arrived", 0.4, Arrived) end
		if event == "AUCTION_HOUSE_SHOW" or House() then Soon() end
		-- (only now the game knows whether what your step is about can be traded)
		if event == "GET_ITEM_INFO_RECEIVED" and A.waiting then ns.Debounce("auctionline", 0.5, function()
			A.waiting = false
			ns.Changed(0.5)
			if ns.Arrow and ns.Arrow.PaintBoxes then ns.Arrow.PaintBoxes() end
		end) end
	end)
end)
