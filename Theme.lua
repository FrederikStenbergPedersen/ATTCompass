-- Building blocks. Everything you see but the arrow is the game's own: its fonts, tabs, buttons, lists and artwork.
-- This file only puts them together, so the addon looks (and is skinned) like the rest of the interface.
local _, ns = ...
local T = {}
ns.Theme = T

T.color = {
	text = { 1, 1, 1 }, dim = { 0.75, 0.75, 0.75 }, faint = { 0.55, 0.55, 0.55 }, accent = { 1, 0.82, 0 },
	green = { 0.35, 0.9, 0.35 }, orange = { 1, 0.55, 0.25 }, red = { 1, 0.3, 0.25 }, bronze = { 0.66, 0.49, 0.28 }, blue = { 0.5, 0.78, 1 },
}
local C = T.color
function T.Hex(color) return ("|cff%02x%02x%02x"):format(color[1] * 255, color[2] * 255, color[3] * 255) end
function T.Paint(text, color) text:SetTextColor(color[1], color[2], color[3]) end

-- font: one of the game's font objects, so a font chosen for the whole interface counts here too
function T.Text(parent, font, color, align)
	local text = parent:CreateFontString(nil, "OVERLAY", font)
	if color then T.Paint(text, color) end
	text:SetJustifyH(align or "LEFT")
	text:SetWordWrap(false)
	return text
end

-- An icon in the middle of a text, without its grey border
function T.Inline(icon, size) return ("|T%s:%d:%d:0:0:64:64:5:59:5:59|t"):format(tostring(icon), size, size) end

-- A piece of the game's artwork, or the older texture when this client doesn't have it
function T.Art(texture, atlas, fallback)
	if atlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
		texture:SetAtlas(atlas)
		return true
	end
	texture:SetTexture(fallback)
	return false
end
function T.Picture(parent, size, atlas, fallback, layer)
	local texture = parent:CreateTexture(nil, layer or "ARTWORK")
	texture:SetSize(size, size)
	T.Art(texture, atlas, fallback)
	return texture
end
-- A thin bronze line, as under the headers of the quest tracker
function T.Rule(parent)
	local rule = parent:CreateTexture(nil, "ARTWORK")
	rule:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.5)
	return rule
end
local function Edges(frame, alpha, color)
	for i, spec in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local edge = T.Rule(frame)
		if color then edge:SetColorTexture(color[1], color[2], color[3], 0.8) end
		edge:SetAlpha(alpha)
		edge:SetPoint(spec[1])
		edge:SetPoint(spec[2])
		if i <= 2 then edge:SetHeight(1) else edge:SetWidth(1) end
	end
end
T.Edges = Edges
-- The game's own stone, warmed up a little, light from above, with a thin bronze edge
function T.Panel(frame)
	local stone = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
	stone:SetTexture("Interface\\FrameGeneral\\UI-Background-Rock", "REPEAT", "REPEAT")
	stone:SetHorizTile(true)
	stone:SetVertTile(true)
	stone:SetAllPoints()
	local function Light(from, to, height, low, high)
		local light = frame:CreateTexture(nil, "BACKGROUND", nil, 3)
		light:SetPoint(from)
		light:SetPoint(to)
		light:SetHeight(height)
		light:SetColorTexture(1, 1, 1)
		light:SetGradient("VERTICAL", low, high)
	end
	Light("TOPLEFT", "TOPRIGHT", 220, CreateColor(0.55, 0.41, 0.22, 0), CreateColor(0.55, 0.41, 0.22, 0.2))
	Light("BOTTOMLEFT", "BOTTOMRIGHT", 200, CreateColor(0, 0, 0, 0.4), CreateColor(0, 0, 0, 0))
	Edges(frame, 1)
end
-- A small piece of the same stone, a little darker so text stands out on it. gold: the edge of the one that matters most
function T.Box(frame, gold)
	local stone = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
	stone:SetTexture("Interface\\FrameGeneral\\UI-Background-Rock", "REPEAT", "REPEAT")
	stone:SetHorizTile(true)
	stone:SetVertTile(true)
	stone:SetAllPoints()
	local shade = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
	shade:SetColorTexture(0.12, 0.08, 0.04, 0.45)
	shade:SetAllPoints()
	Edges(frame, 1, gold)
end
-- A slightly darker area in the panel that holds something
function T.Inset(parent, inside, left, top, right, bottom)
	local inset = CreateFrame("Frame", nil, parent)
	inset:SetPoint("TOPLEFT", inside, "TOPLEFT", -left, top)
	inset:SetPoint("BOTTOMRIGHT", inside, "BOTTOMRIGHT", right, -bottom)
	inset:SetFrameLevel(parent:GetFrameLevel())
	local shade = inset:CreateTexture(nil, "BACKGROUND", nil, 4)
	shade:SetColorTexture(0, 0, 0, 0.45)
	shade:SetAllPoints()
	Edges(inset, 0.6)
	return inset
end

local function Tip(frame)
	frame:HookScript("OnEnter", function(self)
		if not self.tip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(self.tip, 1, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end
T.Tip = Tip
-- Text that stands over the world: outlined, so it can be read on snow as well as in the dark
function T.WorldText(parent, font, color, align)
	local text = T.Text(parent, font, color, align)
	local face, size = text:GetFont()
	if face and size then text:SetFont(face, size, "OUTLINE") end
	return text
end
-- The soft shade behind it, fading out to both sides
function T.Shade(frame, top)
	local sides = {}
	local dark, clear = CreateColor(0, 0, 0, 0.6), CreateColor(0, 0, 0, 0)
	for _, side in ipairs({ "LEFT", "RIGHT" }) do
		local shade = frame:CreateTexture(nil, "BACKGROUND")
		sides[side] = shade
		shade:SetColorTexture(1, 1, 1)
		shade:SetPoint("TOP" .. side, 0, -top)
		shade:SetPoint("BOTTOM" .. (side == "LEFT" and "RIGHT" or "LEFT"), frame, "BOTTOM", 0, 0)
		if side == "LEFT" then shade:SetGradient("HORIZONTAL", clear, dark) else shade:SetGradient("HORIZONTAL", dark, clear) end
	end
	-- lets it reach further down than the frame
	return function(extra)
		sides.LEFT:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", 0, -extra)
		sides.RIGHT:SetPoint("BOTTOMLEFT", frame, "BOTTOM", 0, -extra)
	end
end
function T.Button(parent, label, onClick)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetHeight(22)
	button:SetText(label)
	button.label = button:GetFontString()
	button:SetScript("OnClick", onClick)
	Tip(button)
	-- as wide as its words
	function button:Fit() self:SetWidth(self.label:GetStringWidth() + 26) end
	button:Fit()
	return button
end
-- A small picture to click on
function T.IconButton(parent, size, atlas, fallback, tip, onClick)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(size + 6, size + 6)
	button.icon = T.Picture(button, size, atlas, fallback)
	button.icon:SetPoint("CENTER")
	button.icon:SetAlpha(0.7)
	button.tip = tip
	button:SetScript("OnEnter", function(self) self.icon:SetAlpha(1) end)
	button:SetScript("OnLeave", function(self) self.icon:SetAlpha(0.7) end)
	button:SetScript("OnClick", onClick)
	Tip(button)
	return button
end
function T.Tab(parent, label, onClick)
	local tab = CreateFrame("Button", nil, parent, "MinimalTabTemplate")
	tab.label = tab.Text
	function tab:Label(text)
		self.label:SetText(text)
		self:SetWidth(math.max(62, self.label:GetStringWidth() + 26))
	end
	tab:Label(label)
	tab:SetScript("OnClick", function()
		PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
		onClick()
	end)
	return tab
end

function T.Bar(parent, height)
	local bar = CreateFrame("StatusBar", nil, parent)
	bar:SetHeight(height)
	bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	local edge = bar:CreateTexture(nil, "BACKGROUND", nil, 1)
	edge:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.8)
	edge:SetPoint("TOPLEFT", -1, 1)
	edge:SetPoint("BOTTOMRIGHT", 1, -1)
	local back = bar:CreateTexture(nil, "BACKGROUND", nil, 2)
	back:SetColorTexture(0.05, 0.05, 0.05, 1)
	back:SetAllPoints()
	bar.text = T.Text(bar, "GameFontHighlightSmall", nil, "CENTER")
	bar.text:SetPoint("CENTER")
	bar.check = T.Picture(bar, height + 5, "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready", "OVERLAY")
	bar.check:SetPoint("CENTER", bar, "RIGHT", -height / 2 - 2, 0)
	-- Gold while there is more to do for the goal, green with a check when there isn't. goal: the one you are working on,
	-- unless another one is given
	function bar:Set(count, what, goal)
		local have, total = ns.Engine.Progress(count, goal)
		local done, complete = have >= total, (count.any or count.have) >= count.total
		self:SetMinMaxValues(0, math.max(1, total))
		self:SetValue(done and math.max(1, total) or have)
		if done then self:SetStatusBarColor(0.2, 0.65, 0.2) else self:SetStatusBarColor(0.72, 0.5, 0.12) end
		self.check:SetShown(done and total > 0)
		if not done then self.text:SetText(have .. " of " .. total .. (what or ""))
		elseif complete then self.text:SetText(count.total > 0 and "Fully complete" or have .. " of " .. total)
		else self.text:SetText(total == 0 and "Nothing for " .. ns.Engine.Me() or "Done on " .. ns.Engine.Me()) end
	end
	return bar
end

-- The game's scrolling list. build(row) once per row, paint(row, entry) whenever it shows something else.
function T.List(parent, rowHeight, build, paint)
	local list = CreateFrame("Frame", nil, parent, "WowScrollBoxList")
	local bar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
	bar:SetPoint("TOPLEFT", list, "TOPRIGHT", 6, 0)
	bar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 6, 0)
	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(rowHeight)
	view:SetElementInitializer("Button", function(row, entry)
		if not row.built then
			row.built = true
			build(row)
		end
		row.entry = entry
		paint(row, entry)
	end)
	ScrollUtil.InitScrollBoxListWithScrollBar(list, bar, view)
	ScrollUtil.AddManagedScrollBarVisibilityBehavior(list, bar)
	list.data = {}
	function list:Set(data, keepPlace)
		self.data = data
		self:SetDataProvider(CreateDataProvider(data), keepPlace and ScrollBoxConstants.RetainScrollPosition or ScrollBoxConstants.DiscardScrollPosition)
	end
	return list
end

function T.Movable(frame, handle, key)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	handle:EnableMouse(true)
	handle:RegisterForDrag("LeftButton")
	handle:SetScript("OnDragStart", function() frame:StartMoving() end)
	handle:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
		local point, _, relative, x, y = frame:GetPoint()
		ns.db[key] = { point, relative, x, y }
	end)
end
function T.Place(frame, key, point, x, y)
	local saved = ns.db[key]
	frame:ClearAllPoints()
	if saved then frame:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4]) else frame:SetPoint(point, UIParent, point, x, y) end
end

-- Another size, at the same spot of the screen: positions are measured in the size of the frame itself
function T.Scale(frame, key, scale, point, x, y)
	local saved = ns.db[key]
	if saved and frame.scaledTo and frame.scaledTo ~= scale then
		saved[3], saved[4] = saved[3] * frame.scaledTo / scale, saved[4] * frame.scaledTo / scale
	end
	frame.scaledTo = scale
	frame:SetScale(scale)
	T.Place(frame, key, point, x / scale, y / scale)
end

function T.Yards(distance)
	if not distance then return "" end
	if distance >= 1000 then return ("%.1fk yd"):format(distance / 1000) end
	return math.floor(distance + 0.5) .. " yd"
end
-- "Elwynn Forest 48.9, 41.6"
function T.Where(point)
	return ("%s  %.1f, %.1f"):format(ns.Engine.MapName(point[1]), point[2], point[3])
end

-- Both goals in words, the one you are working on in gold
function T.Goals(count)
	local E, lines = ns.Engine, {}
	for i, goal in ipairs({ "own", "account" }) do
		local have, total = E.Progress(count, goal)
		lines[i] = T.Hex(goal == E.Goal() and C.accent or C.dim) .. (goal == "own" and E.Me() or "Your account") .. " has " .. have .. " of " .. total .. "|r"
	end
	return lines
end
-- The game's own tooltip for a Thing
function T.ThingTooltip(owner, thing)
	local o = thing.o
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	local shown
	if o.itemID and GameTooltip.SetItemByID then shown = pcall(GameTooltip.SetItemByID, GameTooltip, math.floor(o.itemID))
	elseif (o.key == "spellID" or o.key == "mountID") and GameTooltip.SetSpellByID then shown = pcall(GameTooltip.SetSpellByID, GameTooltip, o[o.key]) end
	if not shown then
		GameTooltip:SetText((ns.Engine.Name(o)), 1, 1, 1, 1, true)
		GameTooltip:AddLine(ns.Engine.KIND_LABEL[thing.kind], 0.62, 0.65, 0.71)
	end
	GameTooltip:Show()
end
