-- A pin for the current step on the world map, and the minimap button.
local _, ns = ...
local T, E = ns.Theme, ns.Engine
local M = {}
ns.Map = M

local pin
local function MakePin()
	local map = _G.WorldMapFrame
	if pin or not (map and map.GetCanvas and map.GetMapID) then return pin end
	pin = CreateFrame("Button", nil, map:GetCanvas())
	pin:SetSize(30, 30)
	pin:SetFrameStrata("HIGH")
	pin:SetFrameLevel(3000)
	pin.icon = pin:CreateTexture(nil, "OVERLAY")
	T.Art(pin.icon, "Waypoint-MapPin-Tracked", "Interface\\Minimap\\Ping\\ping5")
	pin.icon:SetAllPoints()
	pin:SetScript("OnEnter", function(self)
		-- (it can show something else than what the arrow leads to)
		local title = M.shown and M.title or E.target and E.Instruction(E.target)
		local text = M.shown and M.text or not M.shown and E.target and E.Summary(E.target)
		if not title then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(title, 1, 1, 1)
		if text then GameTooltip:AddLine(text, 0.62, 0.65, 0.71, true) end
		GameTooltip:Show()
	end)
	pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
	if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", M.Update) end
	if map.OnCanvasScaleChanged then hooksecurefunc(map, "OnCanvasScaleChanged", M.Update) end
	map:HookScript("OnShow", M.Update)
	map:HookScript("OnHide", function() M.shown = nil end)
	return pin
end

-- Where a point is on the map being looked at, 0 to 1
local function OnMap(point, map)
	if point[1] == map then return point[2] / 100, point[3] / 100 end
	local world = E.World(point)
	if not (world and C_Map.GetMapPosFromWorldPos) then return nil end
	local ok, _, position = pcall(C_Map.GetMapPosFromWorldPos, world[1], CreateVector2D(world[2], world[3]), map)
	if not (ok and position) then return nil end
	local x, y = position:GetXY()
	if x and y and x > 0 and x < 1 and y > 0 and y < 1 then return x, y end
end

-- Every step of "What's next" on the map; with a walking route also the way between them
local steps, lines, layer = {}, {}, nil
local function Step(index)
	local step = steps[index]
	if step then return step end
	step = CreateFrame("Button", nil, layer)
	step:SetSize(20, 20)
	step:SetFrameStrata("HIGH")
	step:SetFrameLevel(2900)
	step.edge = step:CreateTexture(nil, "BACKGROUND")
	step.edge:SetColorTexture(0, 0, 0, 0.8)
	step.edge:SetPoint("TOPLEFT", -1, 1)
	step.edge:SetPoint("BOTTOMRIGHT", 1, -1)
	step.icon = step:CreateTexture(nil, "ARTWORK")
	step.icon:SetAllPoints()
	step.number = T.Text(step, "GameFontNormal")
	step.number:SetPoint("LEFT", step, "RIGHT", 3, 0)
	step:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(E.Instruction(self.stop), 1, 1, 1)
		GameTooltip:AddLine(E.Summary(self.stop), 0.62, 0.65, 0.71, true)
		GameTooltip:AddLine("Click to be guided there", 0.43, 0.46, 0.52)
		GameTooltip:Show()
	end)
	step:SetScript("OnLeave", function() GameTooltip:Hide() end)
	step:SetScript("OnClick", function(self) E.SetTarget(self.stop) end)
	steps[index] = step
	return step
end
-- Where the rares can be that you left out, when you are close
local places = {}
local function Place(index)
	local spot = places[index]
	if spot then return spot end
	spot = CreateFrame("Frame", nil, layer)
	spot:SetSize(18, 18)
	spot:SetFrameStrata("HIGH")
	spot:SetFrameLevel(2850)
	spot.icon = spot:CreateTexture(nil, "ARTWORK")
	spot.icon:SetAllPoints()
	T.Art(spot.icon, "VignetteKill", "Interface\\GossipFrame\\BattleMasterGossipIcon")
	spot:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.rare.name, 1, 1, 1)
		for i, thing in ipairs(self.rare.things) do if i <= 5 then GameTooltip:AddLine(T.Inline(E.Icon(thing.o), 16) .. " " .. E.Name(thing.o), 1, 1, 1) end end
		GameTooltip:AddLine("A rare that can be here", 0.62, 0.65, 0.71, true)
		GameTooltip:Show()
	end)
	spot:SetScript("OnLeave", function() GameTooltip:Hide() end)
	places[index] = spot
	return spot
end
local function UpdatePlaces(map, canvas, zoom)
	local count, width, height = 0, canvas:GetWidth(), canvas:GetHeight()
	for _, rare in ipairs(ns.db.mapPins and E.here and E.here.place.map == map and ns.Rares.Around() or {}) do
		for _, point in ipairs(rare.points or {}) do
			local x, y = OnMap(point, map)
			if x and count < 40 then
				count = count + 1
				local spot = Place(count)
				spot.rare = rare
				spot:SetScale(1 / zoom)
				spot:ClearAllPoints()
				spot:SetPoint("CENTER", canvas, "TOPLEFT", x * width * zoom, -y * height * zoom)
				spot:Show()
			end
		end
	end
	for index = count + 1, #places do places[index]:Hide() end
end
local function UpdateSteps(map, canvas, zoom)
	if not layer then
		layer = CreateFrame("Frame", nil, canvas)
		layer:SetAllPoints()
		-- above the picture of the map, which would cover the lines, and below the steps
		layer:SetFrameStrata("HIGH")
		layer:SetFrameLevel(2800)
	end
	local width, height = canvas:GetWidth(), canvas:GetHeight()
	local shown, drawn, last = 0, 0, nil
	-- (only on the map of a zone: on a whole continent they would be one heap)
	local all = {}
	for _, stop in ipairs(ns.db.mapPins and E.stops or {}) do all[#all + 1] = stop end
	for _, stop in ipairs(ns.db.mapPins and ns.Rares.Seen() or {}) do all[#all + 1] = stop end
	for _, stop in ipairs(all) do
		local x, y
		if stop.point and not ns.session.skipped[stop.key] and (stop.point[1] == map or E.here and E.here.place.map == map and not stop.away) then
			x, y = OnMap(stop.point, map)
		end
		if x then
			-- the big pin already marks what the arrow leads to
			if M.shown or not E.IsTarget(stop) then
				shown = shown + 1
				local step = Step(shown)
				step.stop = stop
				ns.Window.Icon(step.icon, stop.lead)
				step.edge:SetShown(stop.lead.kind ~= "quest" and not stop.lead.viaQuest)
				step.number:SetText(E.OnTour() and stop.order or "")
				step:SetScale(1 / zoom)
				step:ClearAllPoints()
				step:SetPoint("CENTER", canvas, "TOPLEFT", x * width * zoom, -y * height * zoom)
				step:Show()
			end
			if ns.db.routeLine and E.OnTour() and stop.order then
				if last then
					drawn = drawn + 1
					local line = lines[drawn]
					if not line then
						-- (with a dark edge: gold alone is lost on a sandy map)
						line = { layer:CreateLine(nil, "BACKGROUND"), layer:CreateLine(nil, "ARTWORK") }
						line[1]:SetColorTexture(0, 0, 0, 0.7)
						line[2]:SetColorTexture(1, 0.82, 0, 1)
						lines[drawn] = line
					end
					for part, stroke in ipairs(line) do
						stroke:SetThickness((part == 1 and 5 or 2.5) / zoom)
						stroke:SetStartPoint("TOPLEFT", canvas, last[1] * width, -last[2] * height)
						stroke:SetEndPoint("TOPLEFT", canvas, x * width, -y * height)
						stroke:Show()
					end
				end
				last = { x, y }
			end
		end
	end
	for index = shown + 1, #steps do steps[index]:Hide() end
	for index = drawn + 1, #lines do
		for _, stroke in ipairs(lines[index]) do stroke:Hide() end
	end
end

function M.Update()
	if not MakePin() then return end
	local map = _G.WorldMapFrame
	if not map:IsShown() then return end
	local canvas = map:GetCanvas()
	local zoom = map.GetCanvasScale and ns.Num(map:GetCanvasScale()) or 1
	if zoom <= 0 then zoom = 1 end
	UpdateSteps(map:GetMapID(), canvas, zoom)
	UpdatePlaces(map:GetMapID(), canvas, zoom)
	local point = M.shown or (ns.db.arrow and E.target and (ns.Arrow.Point() or E.Nearest(E.target.points, E.PlayerWorld())))
	local x, y
	if point then x, y = OnMap(point, map:GetMapID()) end
	if not x then pin:Hide() return end
	pin:SetScale(1 / zoom)
	pin:ClearAllPoints()
	-- the tip of the pin marks the spot
	pin:SetPoint("BOTTOM", canvas, "TOPLEFT", x * canvas:GetWidth() * zoom, -y * canvas:GetHeight() * zoom)
	pin:Show()
end

function M.Open(point, title, text)
	if InCombatLockdown() then
		ns.Print("The map can't be opened in combat. It's at " .. T.Where(point) .. ".")
		return
	end
	if not _G.WorldMapFrame then return end
	M.shown, M.title, M.text = point, title, text
	local ok = false
	if _G.OpenWorldMap then ok = pcall(_G.OpenWorldMap, point[1]) end
	if not ok then
		ok = pcall(function()
			if not WorldMapFrame:IsShown() then ToggleWorldMap() end
			WorldMapFrame:SetMapID(point[1])
		end)
	end
	if not ok then ns.Print("It's at " .. T.Where(point) .. ".") end
	M.Update()
end
ns.On("TARGET", function() M.Update() end)
ns.On("MOVED", function() M.Update() end)
ns.On("UPDATED", function() M.Update() end)
ns.On("RARES", function() M.Update() end)

---------------------------------------------------------------------------
-- Minimap button. MinimapButtonButton collects it too: either through LibDBIcon or by its name
---------------------------------------------------------------------------
local ICON = "Interface\\Icons\\INV_Misc_Spyglass_03"
M.ICON = ICON
local function Click(_, button)
	if button == "RightButton" then
		ns.db.arrow = not ns.db.arrow
		ns.Fire("TARGET")
		ns.Window.Refresh(true)
	else
		ATTCompass_Toggle()
	end
end
local function Tooltip(tooltip)
	tooltip:AddLine("ATT Compass")
	tooltip:AddLine("Click to open, right-click to show or hide the arrow", 0.62, 0.65, 0.71)
end

-- Used when no other addon brought LibDBIcon along
local function OwnButton()
	local button = CreateFrame("Button", "ATTCompassMinimapButton", Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	local icon = button:CreateTexture(nil, "BACKGROUND")
	icon:SetTexture(ICON)
	icon:SetSize(20, 20)
	icon:SetPoint("TOPLEFT", 7, -5)
	local ring = button:CreateTexture(nil, "OVERLAY")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	ring:SetSize(53, 53)
	ring:SetPoint("TOPLEFT")
	local function Place()
		local angle = math.rad(ns.db.minimap.minimapPos or 200)
		local radius = Minimap:GetWidth() / 2 + 8
		button:ClearAllPoints()
		button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
	end
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button:SetScript("OnClick", Click)
	button:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local x, y = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			local midX, midY = Minimap:GetCenter()
			ns.db.minimap.minimapPos = math.deg(math.atan2(y / scale - midY, x / scale - midX)) % 360
			Place()
		end)
	end)
	button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		Tooltip(GameTooltip)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	Place()
	return button
end
function M.ShowButton() end -- (replaced once there is one)

-- At login every addon is loaded. Any earlier, LibDBIcon may not be there yet: ours loads as one of the first.
ns.On("LOGIN", function()
	local stub = _G.LibStub
	local broker = stub and stub("LibDataBroker-1.1", true)
	local icons = stub and stub("LibDBIcon-1.0", true)
	local object = broker and icons and broker:NewDataObject("ATTCompass", {
		type = "launcher", text = "ATT Compass", icon = ICON,
		OnClick = Click, OnTooltipShow = Tooltip,
	})
	if object then
		icons:Register("ATTCompass", object, ns.db.minimap)
		function M.ShowButton(show) if show then icons:Show("ATTCompass") else icons:Hide("ATTCompass") end end
	else
		local button = OwnButton()
		function M.ShowButton(show) button:SetShown(show) end
		M.ShowButton(not ns.db.minimap.hide)
	end
end)
