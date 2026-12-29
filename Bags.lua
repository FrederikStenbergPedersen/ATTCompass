-- What you carry whose look you don't have yet. It dropped, so the enemy is no longer a step. The look itself comes when
-- you equip it, or sell it to a vendor: Compass keeps it in mind, and can sell it for you when you say so.
local _, ns = ...
local E = ns.Engine
local B = {}
ns.Bags = B

local WAIT = 5            -- seconds for the look to come in after selling something
local RARE = 3            -- from this quality on nothing is ticked beforehand: it can be worth a lot more to somebody else
local carried, stored = {}, {} -- [sourceID] = the item: in your bags; true: in your bank, as last seen
local list = {}
local again = 0

local function Known(value)
	if issecretvalue and issecretvalue(value) then return nil end
	return value
end
local function Has(source)
	local ok, has = pcall(function() return C_TransmogCollection.PlayerHasTransmogItemModifiedAppearance(source) end)
	return ok and Known(has) and true or false
end
-- The look of an item as ATT knows it, when you still need it
local function Needed(source)
	if not source or Has(source) then return nil end
	for _, o in ipairs(ns.att.SearchForObject("sourceID", source, "field", true) or {}) do
		if o.sourceID == source then return not E.Collected(o) and o or nil end
	end
end
local function Slot(bag, slot)
	local ok, info = pcall(function() return C_Container.GetContainerItemInfo(bag, slot) end)
	return ok and type(info) == "table" and info or nil
end
local function Source(link)
	local ok, _, source = pcall(function() return C_TransmogCollection.GetItemInfo(link) end)
	return ok and ns.Num(source) or nil
end
local function Info(link)
	local get = C_Item and C_Item.GetItemInfo or GetItemInfo
	local ok, name, _, quality, _, level, _, _, _, _, _, price = pcall(get, link)
	if not ok then return nil end
	return ns.Text(name), ns.Num(quality), ns.Num(level), ns.Num(price)
end
-- Whether you can put it on now. Also returns the level it asks for when that is all that is in the way
local function Wearable(id, level, o)
	if level and level > (ns.Num(UnitLevel("player")) or 1) then return false, level end
	local can = C_PlayerInfo and C_PlayerInfo.CanUseItem
	if can then
		local ok, yes = pcall(can, id)
		yes = ok and Known(yes)
		if type(yes) == "boolean" then return yes end
	end
	local presets = ns.att.Presets and ns.att.Presets[ns.att.Class]
	return not (presets and o.f and not presets[o.f])
end

-- 'found' gets what is in these bags. (what is bound to you already gave its look, or never will)
local function Look(first, last, found)
	local missed = false
	for bag = first, last do
		local ok, count = pcall(function() return C_Container.GetContainerNumSlots(bag) end)
		for slot = 1, ok and ns.Num(count) or 0 do
			local info = Slot(bag, slot)
			local link = info and ns.Text(info.hyperlink)
			if link and Known(info.isBound) == false then
				local source = Source(link)
				if source and not found[source] then
					local o = Needed(source)
					if o then
						local name, quality, level, price = Info(link)
						if not name then missed = true end
						local id = ns.Num(info.itemID) or o.itemID
						local fits, from = Wearable(id, level, o)
						found[source] = { source = source, o = o, bag = bag, slot = slot, link = link, id = id, name = name or E.Name(o), quality = quality or ns.Num(info.quality) or 1,
							price = price or 0, fits = fits, level = from, sells = not Known(info.hasNoValue) and (price == nil or price > 0) }
					end
				end
			end
		end
	end
	return missed
end
local function Same(a, b)
	for key in pairs(a) do if not b[key] then return false end end
	for key in pairs(b) do if not a[key] then return false end end
	return true
end
local function Scan(bank)
	if not (ns.ready and C_Container and C_TransmogCollection) then return end
	local found, before = {}, carried
	local missed = Look(0, ns.Num(NUM_BAG_SLOTS) or 4, found)
	carried = found
	local changed = not Same(before, found)
	if bank then
		local inBank, size = {}, ns.Num(NUM_BAG_SLOTS) or 4
		Look(-1, -1, inBank)
		Look(size + 1, size + (ns.Num(NUM_BANKBAGSLOTS) or 7), inBank)
		local keep = {}
		for source in pairs(inBank) do keep[source] = true end
		if not Same(ns.char.bankLooks or {}, keep) then changed = true end
		ns.char.bankLooks = keep
	end
	stored = ns.char.bankLooks or {}
	list = {}
	for _, item in pairs(found) do list[#list + 1] = item end
	table.sort(list, function(a, b)
		if a.fits ~= b.fits then return a.fits end
		if a.name ~= b.name then return a.name < b.name end
		return a.source < b.source
	end)
	-- (a name the game still has to look up)
	again = missed and again + 1 or 0
	if missed and again <= 3 then C_Timer.After(2, function() Scan(false) end) end
	if changed then ns.Changed(0) end
	ns.Fire("BAGS")
end

-- Whether you carry it: then there is nothing more to get for it
function B.Has(o)
	local source = o and o.sourceID
	return source ~= nil and (carried[source] or stored[source]) and true or false
end
function B.List() return list end
function B.Stored()
	local names = {}
	for source in pairs(stored) do
		local o = not carried[source] and Needed(source)
		if o then names[#names + 1] = E.Name(o) end
	end
	table.sort(names)
	return names
end
function B.Equip(item)
	if InCombatLockdown() then ns.Print("You can equip " .. item.name .. " after the fight.") return end
	local equip = C_Item and C_Item.EquipItemByName or EquipItemByName
	if not equip or not pcall(equip, item.link) then ns.Print("Equip " .. item.name .. " from your bags to get its look.") end
end

---------------------------------------------------------------------------
-- At a vendor: a button that shows what could be sold for its look. Nothing is sold before you say so.
---------------------------------------------------------------------------
local ROW, MOST, WIDE = 24, 10, 330
local open, sheet
local chosen = {} -- [sourceID] = what you ticked or unticked yourself
local selling     -- { left = the items to go, count = looks that came in }
local function Ticked(item)
	if chosen[item.source] ~= nil then return chosen[item.source] end
	return item.quality < RARE
end
local function ForSale()
	local items = {}
	for _, item in ipairs(list) do if item.sells then items[#items + 1] = item end end
	return items
end
local function AtVendor() return MerchantFrame and MerchantFrame:IsShown() and true or false end
local function Money(copper)
	local text = C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString or GetCoinTextureString
	local ok, coins = pcall(text, copper)
	return ok and coins or ("%d silver"):format(copper / 100)
end
-- What it last went for at the auction house, when Auctionator knows
local function Auction(link)
	local ok, price = pcall(function() return Auctionator.API.v1.GetAuctionPriceByItemLink("ATT Compass", link) end)
	return ok and ns.Num(price) or nil
end
local Paint
local function Stop(message)
	local count = selling and selling.count or 0
	selling = nil
	if count > 0 then ns.Print(count == 1 and "1 look collected by selling." or count .. " looks collected by selling.") end
	if message then ns.Print(message) end
	Scan(false)
	Paint()
end
local function SellNext()
	if not selling then return end
	local item = table.remove(selling.left, 1)
	if not item then return Stop() end
	if not AtVendor() then return Stop("The vendor window closed, so the rest was not sold.") end
	-- (still the same thing, in the same slot, and still worth selling)
	local info = Slot(item.bag, item.slot)
	if not (info and ns.Text(info.hyperlink) == item.link and Known(info.isBound) == false and not Known(info.isLocked)) then return Stop("Your bags changed, so the rest was not sold.") end
	if not Needed(item.source) then return SellNext() end
	if not pcall(C_Container.UseContainerItem, item.bag, item.slot) then return Stop(item.name .. " could not be sold.") end
	local since = GetTime()
	local function Check()
		if not selling then return end
		if not Needed(item.source) then
			selling.count = selling.count + 1
			return SellNext()
		end
		if GetTime() - since < WAIT then C_Timer.After(0.2, Check) return end
		local now = Slot(item.bag, item.slot)
		if now and ns.Text(now.hyperlink) == item.link then return Stop("This vendor did not take " .. item.name .. ". Nothing else was sold.") end
		Stop("Sold " .. item.name .. ", but its look did not come in. Nothing else was sold. You can buy it back from this vendor.")
	end
	C_Timer.After(0.2, Check)
end
local function Sell()
	if selling or not AtVendor() then return end
	local left = {}
	for _, item in ipairs(ForSale()) do if Ticked(item) then left[#left + 1] = item end end
	if #left == 0 then return end
	selling = { left = left, count = 0 }
	Paint()
	SellNext()
end
local function Label(count) return count == 1 and "Sell 1 for its look" or "Sell " .. count .. " for their look" end
local function Make()
	local T = ns.Theme
	open = T.Button(MerchantFrame, "", function()
		sheet:SetShown(not sheet:IsShown())
		Paint()
	end)
	open:SetPoint("TOPLEFT", MerchantFrame, "TOPRIGHT", 4, -28)
	open.tip = "What you carry whose look you don't have yet. You see the list first."
	sheet = CreateFrame("Frame", nil, MerchantFrame)
	sheet:SetWidth(WIDE)
	sheet:SetPoint("TOPLEFT", open, "BOTTOMLEFT", 0, -4)
	sheet:SetFrameStrata("HIGH")
	sheet:EnableMouse(true)
	T.Box(sheet)
	sheet.text = T.Text(sheet, "GameFontHighlightSmall", T.color.dim)
	sheet.text:SetPoint("TOPLEFT", 10, -10)
	sheet.text:SetWidth(WIDE - 20)
	sheet.text:SetWordWrap(true)
	sheet.text:SetText("Selling an item to a vendor also gives you its look. Untick what you would rather keep, or sell to other players.")
	sheet.items = T.List(sheet, ROW, function(row)
		row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
		row.check:SetSize(22, 22)
		row.check:SetPoint("LEFT", 0, 0)
		row.check:SetScript("OnClick", function(self)
			chosen[row.entry.item.source] = self:GetChecked() and true or false
			Paint()
		end)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(18, 18)
		row.icon:SetPoint("LEFT", 26, 0)
		row.price = T.Text(row, "GameFontHighlightSmall", T.color.dim, "RIGHT")
		row.price:SetPoint("RIGHT", -4, 0)
		row.name = T.Text(row, "GameFontHighlightSmall")
		row.name:SetPoint("LEFT", 50, 0)
		row.name:SetPoint("RIGHT", row.price, "LEFT", -6, 0)
		row:SetScript("OnEnter", function(self)
			local item = self.entry.item
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetHyperlink(item.link)
			GameTooltip:AddLine("Vendor: " .. Money(item.price), 1, 1, 1)
			local auction = Auction(item.link)
			if auction then GameTooltip:AddLine("Auction house: " .. Money(auction), 1, 1, 1) end
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row:SetScript("OnClick", function(self) if not selling then self.check:Click() end end)
	end, function(row, entry)
		local item = entry.item
		row.check:SetChecked(Ticked(item))
		row.check:SetEnabled(not selling)
		row.icon:SetTexture(E.Icon(item.o))
		local colors = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[item.quality]
		row.name:SetText((colors and colors.hex or "") .. item.name .. (colors and colors.hex and "|r" or ""))
		local auction = Auction(item.link)
		row.price:SetText(auction and "auction " .. Money(auction) or Money(item.price))
	end)
	sheet.items:SetPoint("TOPLEFT", 8, -46)
	sheet.items:SetWidth(WIDE - 34)
	sheet.sell = T.Button(sheet, "", Sell)
	sheet.sell:SetPoint("BOTTOMRIGHT", -10, 8)
	sheet:Hide()
	-- (closed again at the next vendor)
	MerchantFrame:HookScript("OnHide", function() sheet:Hide() end)
	B.open, B.sheet = open, sheet
end
function Paint()
	local items = ns.db.bagLooks and AtVendor() and ForSale() or {}
	if not open then
		if #items == 0 then return end
		Make()
	end
	open:SetShown(#items > 0 or selling ~= nil)
	if #items == 0 and not selling then sheet:Hide() return end
	local count = 0
	for _, item in ipairs(items) do if Ticked(item) then count = count + 1 end end
	open:SetText(#items == 1 and "1 look to collect" or #items .. " looks to collect")
	open:Fit()
	if not sheet:IsShown() then return end
	local data = {}
	for index, item in ipairs(items) do data[index] = { item = item } end
	local rows = math.min(#data, MOST)
	sheet.items:SetHeight(math.max(1, rows) * ROW)
	sheet:SetHeight(46 + rows * ROW + 42)
	sheet.items:Set(data, true)
	sheet.sell:SetText(selling and "Selling..." or count == 0 and "Nothing ticked" or Label(count))
	sheet.sell:Fit()
	sheet.sell:SetEnabled(count > 0 and not selling)
end

ns.On("BAGS", function() Paint() end)
ns.On("READY", function()
	local eyes = CreateFrame("Frame")
	for _, event in ipairs({ "BAG_UPDATE_DELAYED", "TRANSMOG_COLLECTION_SOURCE_ADDED", "PLAYER_LEVEL_UP", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "MERCHANT_SHOW" }) do pcall(eyes.RegisterEvent, eyes, event) end
	local bank = false
	eyes:SetScript("OnEvent", function(_, event)
		if event == "BANKFRAME_OPENED" then bank = true elseif event == "BANKFRAME_CLOSED" then bank = false end
		-- (several of these come at once)
		ns.Debounce("bags", 0.4, function() if not selling then Scan(bank) end end)
	end)
	ns.Debounce("bags", 1, function() Scan(false) end)
end)
