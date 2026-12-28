-- The welcome: what Compass is, which other addons make it better, and whether you have them. Everyone sees it once, and
-- again when there is a new addon in the list. After that only when you ask for it.
local _, ns = ...
local T = ns.Theme
local C = T.color

-- An example of what an addon does, on the game's own map of a city: those are complete for everybody, also where you have
-- never been. map, left and top of the piece to show and its width (all from 0 to 100), and what to draw on it
local SPOTS = { map = 1453, 36, 38, 46, marks = {
	{ "QuestNormal", 53.2, 58 }, { "QuestNormal", 65.6, 63.2 }, { "QuestTurnin", 56.7, 68 }, { "QuestNormal", 43.5, 66 }, { "QuestTurnin", 73.5, 55 }, { "QuestNormal", 61, 49 },
} }
local WALK = { map = 1454, 11, 32, 58, way = {
	{ 17.5, 60.5 }, { 20.5, 58.5 }, { 24.5, 56.7 }, { 27.5, 58 }, { 29, 62 }, { 30.3, 67.5 }, { 31.5, 71.5 }, { 34.6, 74 }, { 37.6, 74 }, { 40.5, 71 },
	{ 42.3, 68 }, { 42.2, 64.5 }, { 43.8, 60.2 }, { 43, 57.3 }, { 40, 53.6 }, { 39.4, 49.4 }, { 40, 46.6 }, { 41.3, 43.3 }, { 38.5, 40 },
} }
-- folder, name, page to get it from, what it adds, and the example
local ADDONS = {
	{ "Questie", "Questie", "https://www.curseforge.com/wow/addons/questie",
		"Exact spots for more quests, what a quest will ask of you, and the arrow follows NPCs that walk around.", SPOTS },
	{ "ShortestPathForever", "Shortest Path Forever", "https://www.curseforge.com/wow/addons/shortest-path-forever",
		"The arrow leads you around mountains, water and walls (gold) instead of straight through them (red).", WALK },
}
-- What you see for each state: the sign, its older texture, the words and their color
local SIGN = {
	on = { "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready", "Installed", C.green },
	off = { nil, "Interface\\RaidFrame\\ReadyCheck-Waiting", "Turned off", C.accent },
	none = { "common-icon-redx", "Interface\\RaidFrame\\ReadyCheck-NotReady", "Not installed", C.red },
}
local WIDE, EDGE, INDENT, GAP = 560, 20, 26, 24
local COLUMN = (WIDE - 2 * EDGE - GAP) / 2
local PICTURE = COLUMN / 2 -- its height
local frame

-- "on", "off" when it is there but switched off, or "none"
local function State(folder)
	local api = C_AddOns or {}
	local loaded = api.IsAddOnLoaded or _G.IsAddOnLoaded
	if loaded and loaded(folder) then return "on" end
	if api.DoesAddOnExist and api.DoesAddOnExist(folder) then return "off" end
	return "none"
end
local function Heard()
	ns.db.welcomed = ns.db.welcomed or {}
	for _, addon in ipairs(ADDONS) do ns.db.welcomed[addon[1]] = true end
end

-- The piece of map with the example on it, or nothing when the game doesn't give the map
local MARK = { QuestNormal = "AvailableQuestIcon", QuestTurnin = "ActiveQuestIcon" }
local function Example(parent, what)
	if not (C_Map.GetMapArtLayers and C_Map.GetMapArtLayerTextures) then return nil end
	local fine, layers = pcall(C_Map.GetMapArtLayers, what.map)
	local ok, tiles = pcall(C_Map.GetMapArtLayerTextures, what.map, 1)
	local layer = fine and type(layers) == "table" and layers[1]
	if not (layer and ok and type(tiles) == "table" and tiles[1]) then return nil end
	local wide, high, tileWide, tileHigh = layer.layerWidth, layer.layerHeight, layer.tileWidth, layer.tileHeight
	if not (wide and high and tileWide and tileHigh and wide > 0 and high > 0 and tileWide > 0 and tileHigh > 0) then return nil end

	local view = CreateFrame("Frame", nil, parent)
	view:SetSize(COLUMN, PICTURE)
	view:SetPoint("TOPLEFT")
	view:SetClipsChildren(true)
	local scale = COLUMN / (wide * what[3] / 100)
	local function Spot(x, y) return (x - what[1]) / 100 * wide * scale, -(y - what[2]) / 100 * high * scale end
	local ground = CreateFrame("Frame", nil, view)
	ground:SetAllPoints()
	local left, top = Spot(0, 0)
	local columns = math.ceil(wide / tileWide)
	for index, file in ipairs(tiles) do
		local tile = ground:CreateTexture(nil, "BACKGROUND")
		tile:SetTexture(file)
		tile:SetSize(tileWide * scale, tileHigh * scale)
		tile:SetPoint("TOPLEFT", left + (index - 1) % columns * tileWide * scale, top - math.floor((index - 1) / columns) * tileHigh * scale)
	end
	local over = CreateFrame("Frame", nil, view)
	over:SetAllPoints()
	over:SetFrameLevel(ground:GetFrameLevel() + 2)
	local function Line(from, to, color, thick, layer)
		local line = over:CreateLine(nil, layer)
		line:SetColorTexture(color[1], color[2], color[3], 1)
		line:SetThickness(thick)
		line:SetStartPoint("TOPLEFT", over, Spot(from[1], from[2]))
		line:SetEndPoint("TOPLEFT", over, Spot(to[1], to[2]))
	end
	local function Sign(size, atlas, fallback, x, y, point)
		local sign = T.Picture(over, size, atlas, fallback, "OVERLAY")
		sign:SetPoint(point or "CENTER", over, "TOPLEFT", Spot(x, y))
	end
	local way = what.way
	if way then
		local first, last = way[1], way[#way]
		Line(first, last, C.red, 2, "BORDER")
		for index = 2, #way do
			-- (a dark edge: gold alone is lost on this map)
			Line(way[index - 1], way[index], { 0, 0, 0 }, 5, "BACKGROUND")
			Line(way[index - 1], way[index], C.accent, 2.5, "ARTWORK")
		end
		Sign(24, nil, "Interface\\Minimap\\MinimapArrow", first[1], first[2])
		Sign(22, "Waypoint-MapPin-Tracked", "Interface\\Minimap\\Ping\\ping5", last[1], last[2], "BOTTOM")
	end
	for _, mark in ipairs(what.marks or {}) do Sign(20, mark[1], "Interface\\GossipFrame\\" .. MARK[mark[1]], mark[2], mark[3]) end
	return view
end

local function Build()
	frame = CreateFrame("Frame", "ATTCompassAddonsFrame", UIParent)
	frame:Hide()
	frame:SetWidth(WIDE)
	frame:SetPoint("CENTER", 0, 80)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	T.Panel(frame)
	table.insert(UISpecialFrames, "ATTCompassAddonsFrame") -- Escape closes it
	-- (it also goes away for a moment with the whole interface: then you may not have seen it yet)
	frame:SetScript("OnHide", function(self) if not self:IsShown() then Heard() end end)

	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)
	close:SetScript("OnClick", function() frame:Hide() end)
	local title = T.Text(frame, "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", EDGE, -16)
	title:SetText("Welcome to ATT Compass")
	local function Words(parent, font, wide, color)
		local text = T.Text(parent, font, color)
		text:SetWidth(wide)
		text:SetWordWrap(true)
		return text
	end
	frame.intro = Words(frame, "GameFontHighlight", WIDE - 2 * EDGE)
	frame.intro:SetPoint("TOPLEFT", EDGE, -42)
	frame.intro:SetText("Compass shows you what to do next for everything ALL THE THINGS says you're missing.")

	-- the button to look for, as it is on the minimap. This one works too
	local button = CreateFrame("Button", nil, frame)
	frame.button = button
	button:SetSize(46, 46)
	button.icon = button:CreateTexture(nil, "BACKGROUND", nil, 5)
	button.icon:SetTexture(ns.Map.ICON)
	button.icon:SetSize(30, 30)
	button.icon:SetPoint("TOPLEFT", 10, -7)
	button.ring = button:CreateTexture(nil, "OVERLAY")
	button.ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	button.ring:SetSize(78, 78)
	button.ring:SetPoint("TOPLEFT")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	button:SetScript("OnClick", function() ns.Window.Show("next") end)
	button.tip = "Open Compass"
	T.Tip(button)
	frame.how = Words(frame, "GameFontHighlight", WIDE - 2 * EDGE - 62)
	frame.how:SetPoint("LEFT", button, "RIGHT", 16, 0)

	frame.rule = T.Rule(frame)
	frame.rule:SetHeight(1)
	frame.better = T.Text(frame, "GameFontNormal")
	frame.better:SetText("It works on its own, and gets better with these free addons:")

	-- the addons next to each other
	frame.rows = {}
	for index, addon in ipairs(ADDONS) do
		local row = CreateFrame("Frame", nil, frame)
		frame.rows[index] = row
		row:SetWidth(COLUMN)
		row.top = 0
		row.picture = Example(row, addon[5])
		if row.picture then
			row.top = PICTURE + 10
			row.edge = row:CreateTexture(nil, "BACKGROUND", nil, 5)
			row.edge:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 1)
			row.edge:SetPoint("TOPLEFT", -1, 1)
			row.edge:SetPoint("BOTTOMRIGHT", row, "TOPLEFT", COLUMN + 1, -PICTURE - 1)
		end
		row.sign = T.Picture(row, 20)
		row.sign:SetPoint("TOPLEFT", 0, -row.top)
		row.name = T.Text(row, "GameFontNormal")
		row.name:SetPoint("TOPLEFT", INDENT, -row.top - 3)
		row.name:SetText(addon[2])
		row.state = T.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
		row.state:SetPoint("TOPRIGHT", 0, -row.top - 4)
		row.what = Words(row, "GameFontHighlightSmall", COLUMN, C.dim)
		row.what:SetPoint("TOPLEFT", 0, -row.top - 28)
		row.what:SetText(addon[4])
		row.copy = T.Button(row, "Copy link", function()
			for _, other in ipairs(frame.rows) do other.open = other == row end
			frame.Lay()
			row.link:SetFocus()
			row.link:HighlightText()
		end)
		row.copy:SetPoint("BOTTOMLEFT")
		-- an addon can't open a page: it can only give you the address, in place of the button
		row.link = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
		row.link:SetSize(COLUMN - 6, 22)
		row.link:SetPoint("BOTTOMLEFT", 6, 0)
		row.link:SetAutoFocus(false)
		row.link:SetText(addon[3])
		row.link:SetScript("OnTextChanged", function(self, typed)
			if typed then
				self:SetText(addon[3])
				self:HighlightText()
			end
		end)
		row.link:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
		row.link:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
		row.link:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	end
	frame.note = T.Text(frame, "GameFontHighlightSmall", C.faint)
	frame.note:SetPoint("BOTTOMLEFT", EDGE, 22)
	frame.done = T.Button(frame, "Got it", function() frame:Hide() end)
	frame.done:SetWidth(100)
	frame.done:SetPoint("BOTTOMRIGHT", -EDGE, 16)

	function frame.Lay()
		local function Put(what, x, y)
			what:ClearAllPoints()
			what:SetPoint("TOPLEFT", x, -y)
		end
		frame.how:SetText(ns.db.minimap.hide and "Type /compass to open it. This button is hidden from your minimap; you can bring it back in the options."
			or "Click this button on your minimap to open it, or type /compass.")
		local top = 42 + frame.intro:GetStringHeight() + 10
		Put(frame.button, EDGE, top)
		top = top + 46 + 14
		Put(frame.rule, EDGE, top)
		frame.rule:SetWidth(WIDE - 2 * EDGE)
		Put(frame.better, EDGE, top + 14)
		top = top + 40
		local tall, copying = 0, false
		for index, row in ipairs(frame.rows) do
			local state = State(ADDONS[index][1])
			local sign, missing = SIGN[state], state == "none"
			T.Art(row.sign, sign[1], sign[2])
			row.state:SetText(sign[3])
			T.Paint(row.state, sign[4])
			local open = row.open and missing or false
			copying = copying or open
			row.copy:SetShown(missing and not open)
			row.link:SetShown(open)
			tall = math.max(tall, row.top + 28 + row.what:GetStringHeight() + (missing and 34 or 0))
		end
		-- (two next to each other, a third one below them)
		for index, row in ipairs(frame.rows) do
			row:SetHeight(tall)
			Put(row, EDGE + (index - 1) % 2 * (COLUMN + GAP), top + math.floor((index - 1) / 2) * (tall + 20))
		end
		top = top + math.ceil(#frame.rows / 2) * (tall + 20)
		frame.note:SetText(copying and "Press Ctrl+C, then paste it in your browser" or "Find this again with /compass addons")
		frame:SetHeight(top + 44)
	end
end
function ns.ShowAddons()
	if not frame then Build() end
	for _, row in ipairs(frame.rows) do row.open = false end
	frame:Show()
	frame.Lay()
	frame:Raise()
end

ns.On("LOGIN", function()
	local seen, new = ns.db.welcomed or {}, false
	ns.db.heardOf = nil -- (from a test version)
	for _, addon in ipairs(ADDONS) do new = new or not seen[addon[1]] end
	if not new then return end
	local wait = CreateFrame("Frame")
	local function Try()
		if InCombatLockdown() then wait:RegisterEvent("PLAYER_REGEN_ENABLED") return end
		wait:UnregisterAllEvents()
		ns.ShowAddons()
	end
	wait:SetScript("OnEvent", Try)
	C_Timer.After(6, Try)
end)
