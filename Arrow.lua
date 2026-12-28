-- The small arrow on screen: one step at a time, always telling you what to do when you get there.
local _, ns = ...
local T, E = ns.Theme, ns.Engine
local C = T.color
local A = {}
ns.Arrow = A

local ARRIVED = 12 -- yards
local hud, point, nextLook
local atan2 = math.atan2

-- The game's own map arrow, or a sign when there is no direction to give
local ART = {
	Arrow = { "UI-WorldMapArrow", "Interface\\Minimap\\MinimapArrow", 46 },
	Pin = { "Waypoint-MapPin-Tracked", "Interface\\Minimap\\Ping\\ping5", 40 },
	Here = { "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready", 34 },
}
local shown
local function Show(name, turn)
	if shown ~= name then
		shown = name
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
local rides, nextPlan
local function Ride(me)
	if UnitOnTaxi and UnitOnTaxi("player") then return nil end
	if GetTime() >= (nextPlan or 0) then
		nextPlan = GetTime() + 3
		local ok, way = pcall(E.Journey, me, point)
		rides = ok and way or nil
		if not ok then ns.lastError = tostring(way) end
	end
	return rides and rides[1]
end
local SIDES = { "north", "north-west", "west", "south-west", "south", "south-east", "east", "north-east" }

function A.Tick()
	local stop = E.target
	if not stop then return end
	local me = E.PlayerWorld()
	-- several spawns or a moving player: the closest one can change
	if not point or #(stop.points or {}) > 1 and GetTime() >= (nextLook or 0) then
		point = E.Nearest(stop.points, me)
		nextLook = GetTime() + 1
	end
	local place = point and E.MapName(point[1])
	local distance = E.Distance(me, point)
	local facing = Facing(me)
	-- far away: first to the flight master, boat or zeppelin
	local to, words, near = point and E.World(point), place and T.Hex(C.faint) .. place .. "|r", ARRIVED
	local ride = ns.db.travel and me and to and Ride(me)
	if ride then
		to, words, near = ride.from.world, E.RideText(ride), 25
		distance = math.sqrt((to[2] - me[2]) ^ 2 + (to[3] - me[3]) ^ 2)
		if distance <= near then
			Show("Here")
			hud.sub:SetText(T.Hex(C.green) .. "You're here|r  " .. words)
			return
		end
	end
	if not distance then
		Show("Pin")
		if place then hud.sub:SetText(me and ("In " .. place .. ", another continent") or place)
		elseif stop.lead.status == "active" or stop.lead.status == "turnin" then hud.sub:SetText("No position known, see your quest log")
		else hud.sub:SetText("Position unknown") end
		return
	end
	if distance <= ARRIVED then
		Show("Here")
		hud.sub:SetText(T.Hex(C.green) .. "You're here|r")
		return
	end
	local away = T.Yards(distance)
	hud.sub:SetText(away .. "  " .. words)
	local north, west = to[2] - me[2], to[3] - me[3]
	if not facing then
		Show("Pin")
		hud.sub:SetText(T.Yards(distance) .. " to the " .. SIDES[math.floor(atan2(west, north) / (math.pi / 4) + 0.5) % 8 + 1])
		return
	end
	-- both angles grow counter-clockwise from north, and so does a texture's rotation
	local turn = atan2(west, north) - facing
	local off = math.abs((turn + math.pi) % (2 * math.pi) - math.pi) / math.pi
	Show("Arrow", turn)
	-- the distance turns green when you're on course
	if off < 0.1 then hud.sub:SetText(T.Hex(C.green) .. away .. "|r  " .. words) end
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
function A.Update()
	if not hud then return end
	point, nextLook, nextPlan = nil, nil, nil
	local stop = E.target
	-- (without a step there is nothing to point at: the window says so)
	if not (ns.db.arrow and ns.ready and E.here and stop) then hud:Hide() return end
	hud:Show()
	E.waiting = false
	hud.title:SetText(E.Instruction(stop))
	Portrait(stop)
	local goods = GoodsText(stop)
	hud.goods:SetText(goods)
	hud.stretch(goods ~= "" and (hud.goods:GetStringHeight() or 0) + 4 or 0)
	A.Tick()
	if E.waiting then ns.Debounce("arrownames", 0.7, A.Update) end
end

ns.On("LOADED", function()
	hud = CreateFrame("Button", nil, UIParent)
	-- the arrow on top, what to do centred below it
	hud:SetSize(360, 96)
	hud:SetFrameStrata("MEDIUM")
	hud:Hide()
	hud.icon = hud:CreateTexture(nil, "ARTWORK")
	hud.icon:SetPoint("CENTER", hud, "TOP", 0, -25)
	local function Line(font, y)
		local text = T.WorldText(hud, font, nil, "CENTER")
		text:SetPoint("TOPLEFT", 4, y)
		text:SetPoint("TOPRIGHT", -4, y)
		return text
	end
	hud.title = Line("GameFontNormalLarge", -53)
	hud.sub = Line("GameFontHighlight", -75)
	-- what to get there, one per line, as far down as it needs
	hud.goods = T.WorldText(hud, "GameFontHighlight", nil, "CENTER")
	hud.goods:SetPoint("TOP", 0, -95)
	hud.goods:SetWidth(340)
	hud.goods:SetWordWrap(true)
	hud.goods:SetSpacing(3)
	hud.stretch = T.Shade(hud, 48)
	local ok, model = pcall(CreateFrame, "PlayerModel", nil, hud)
	if ok and model then
		hud.model = model
		model:SetSize(64, 64)
		model:SetPoint("BOTTOM", hud, "TOP", -64, -52)
		model:EnableMouse(false)
		-- head and shoulders; the model arrives a moment after asking for it
		local function Frame() if model.SetPortraitZoom then model:SetPortraitZoom(0.7) end end
		model:SetScript("OnModelLoaded", Frame)
		model:SetScript("OnShow", Frame)
		model:Hide()
	end
	hud.close = T.IconButton(hud, 14, "common-icon-redx", "Interface\\RaidFrame\\ReadyCheck-NotReady",
		"Stop guiding and hide this. It comes back when you pick \"Guide me through this zone\" or \"Guide me there\", or tick \"Show the arrow\" in the window or the options.", function()
			GameTooltip:Hide()
			E.StopGuiding()
			ns.Window.Refresh(true)
		end)
	hud.close:SetPoint("CENTER", hud, "TOP", 66, -25)
	hud.skip = T.IconButton(hud, 14, "common-icon-forwardarrow", "Interface\\ChatFrame\\ChatFrameExpandArrow", "Skip this step for now", function() E.SkipTarget() end)
	hud.skip:SetPoint("CENTER", hud, "TOP", 44, -25)
	hud:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	hud:SetScript("OnClick", function(_, button)
		if button == "RightButton" then
			if point then ns.Map.Open(point, hud.title:GetText(), E.target and E.Summary(E.target)) end
		else
			ns.Window.Show("next")
			ns.Window.SelectTarget()
		end
	end)
	hud:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(E.target and E.Instruction(E.target) or "ATT Compass", 1, 1, 1)
		for i, good in ipairs(E.target and E.Goods(E.target) or {}) do
			if i > 15 then break end
			GameTooltip:AddLine(good.name, 0.62, 0.65, 0.71, true)
		end
		if E.Tour() then GameTooltip:AddLine("On your route through " .. E.Tour().name .. ": " .. E.TourLeft() .. " to go", 1, 0.82, 0, true) end
		GameTooltip:AddLine("Click for details, right-click for the map, drag to move", 0.43, 0.46, 0.52, true)
		GameTooltip:Show()
	end)
	hud:SetScript("OnLeave", function() GameTooltip:Hide() end)
	T.Movable(hud, hud, "arrowPoint")
	T.Scale(hud, "arrowPoint", ns.db.arrowScale, "TOP", 0, -150)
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
end)
ns.On("TARGET", A.Update)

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

---------------------------------------------------------------------------
-- Progress: the zone you're in at a glance, always on screen
---------------------------------------------------------------------------
local panel
local function PaintProgress()
	local report = E.here
	if not (ns.db.progress and ns.ready and report) then panel:Hide() return end
	panel:Show()
	panel.title:SetText(report.place.name .. ", " .. E.GoalName())
	panel.bar:Set(report)
	if report.total == 0 then panel.bar.text:SetText("Nothing to collect here") end
	local count = 0
	for _, stop in ipairs(E.stops or {}) do if not stop.away and not ns.session.skipped[stop.key] then count = count + 1 end end
	local stop, tour = E.target or E.First(), E.Tour()
	if tour and E.tourStops then
		local left = E.TourLeft()
		panel.sub:SetText((E.OnTour() and "Route: " or "Route through " .. tour.name .. ": ") .. (left == 1 and "1 step to go" or left .. " steps to go"))
	elseif ns.db.arrow and E.target or not stop then
		-- the arrow already says what is next
		panel.sub:SetText(count == 0 and "Nothing more to do here right now" or count == 1 and "1 step you can do now" or count .. " steps you can do now")
	else
		local _, distance = E.Nearest(stop.points, E.PlayerWorld())
		E.waiting = false
		panel.sub:SetText("Next: " .. E.Instruction(stop) .. (distance and "  " .. T.Hex(C.dim) .. T.Yards(distance) .. "|r" or ""))
		if E.waiting then ns.Debounce("progressnames", 0.7, PaintProgress) end
	end
end
ns.On("LOADED", function()
	panel = CreateFrame("Button", nil, UIParent)
	panel:SetSize(280, 60)
	panel:SetFrameStrata("MEDIUM")
	panel:Hide()
	T.Shade(panel, 0)
	panel.title = T.WorldText(panel, "GameFontNormal", nil, "CENTER")
	panel.title:SetPoint("TOPLEFT", 24, -5)
	panel.title:SetPoint("TOPRIGHT", -24, -5)
	panel.bar = T.Bar(panel, 13)
	panel.bar:SetPoint("TOPLEFT", 25, -23)
	panel.bar:SetPoint("TOPRIGHT", -25, -23)
	panel.sub = T.WorldText(panel, "GameFontHighlightSmall", nil, "CENTER")
	panel.sub:SetPoint("TOPLEFT", 4, -42)
	panel.sub:SetPoint("TOPRIGHT", -4, -42)
	panel.close = T.IconButton(panel, 10, "common-icon-redx", "Interface\\RaidFrame\\ReadyCheck-NotReady",
		"Hide this. To bring it back, tick \"Progress bar\" in the window or the options.", function()
			GameTooltip:Hide()
			ns.db.progress = false
			ns.Fire("TARGET")
		end)
	panel.close:SetPoint("TOPRIGHT", -4, -2)
	panel:RegisterForClicks("LeftButtonUp")
	-- the bar opens your goals, the rest of it the window
	panel:SetScript("OnClick", function(self) if self.bar:IsMouseOver() then ns.Window.ShowGoals() else ns.Window.Toggle() end end)
	panel:SetScript("OnEnter", function(self)
		local report = E.here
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
		if E.overall then
			GameTooltip:AddLine(" ")
			GameTooltip:AddDoubleLine("Everything in the game", E.Percent(E.overall), 1, 0.82, 0, 1, 1, 1)
		end
		GameTooltip:AddLine("Click the bar to choose what to work on, the rest for the window. Drag to move", 0.43, 0.46, 0.52, true)
		GameTooltip:Show()
	end)
	panel:SetScript("OnLeave", function() GameTooltip:Hide() end)
	T.Movable(panel, panel, "progressPoint")
	T.Scale(panel, "progressPoint", ns.db.progressScale, "TOP", 0, -30)
	A.progress = panel
end)
ns.On("SCALE", function()
	T.Scale(panel, "progressPoint", ns.db.progressScale, "TOP", 0, -30)
end)
for _, event in ipairs({ "UPDATED", "TARGET", "MOVED" }) do ns.On(event, function() PaintProgress() end) end
