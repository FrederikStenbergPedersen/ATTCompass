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
	local ride = me and to and Ride(me)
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

-- "Recipe: Elixir of Wisdom, 12s" or "Bear Paw: 3/10"
local MAX_GOODS = 3
local function GoodsText(stop)
	local goods, lines = E.Goods(stop), {}
	-- never "and 1 more": then there is room for that one too
	local count = #goods <= MAX_GOODS + 1 and #goods or MAX_GOODS
	for i = 1, count do
		local cost = goods[i].cost and GetCoinTextureString and ns.Text(GetCoinTextureString(goods[i].cost))
		lines[i] = goods[i].name .. (cost and "  " .. cost or "")
	end
	if #goods > count then lines[#lines + 1] = T.Hex(C.dim) .. "and " .. (#goods - count) .. " more|r" end
	return table.concat(lines, "\n")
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
	hud.close = T.IconButton(hud, 14, "common-icon-redx", "Interface\\RaidFrame\\ReadyCheck-NotReady",
		"Stop guiding and hide this. It comes back when you pick \"Guide me through this zone\" or \"Guide me there\", or tick \"Show the arrow\" in the window.", function()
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
	T.Place(hud, "arrowPoint", "TOP", 0, -150)
	hud:SetScale(ns.db.scale)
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
	hud:SetScale(ns.db.scale)
	T.Place(hud, "arrowPoint", "TOP", 0, -150)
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
		if report.have >= report.total then toast.sub:SetText(report.place.name .. (E.AccountMode() and " is fully complete!" or " is finished!"))
		elseif report.have >= mine then toast.sub:SetText("This character is done in " .. report.place.name .. ". " .. report.other .. " left for others")
		else toast.sub:SetText(report.have .. " of " .. mine .. " in " .. report.place.name) end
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
	panel.title:SetText(report.place.name)
	panel.bar:Set(report, E.AccountMode() and " on this character" or nil)
	panel.others:SetText(report.other > 0 and report.other .. " more for other characters" or "")
	panel.stretch(report.other > 0 and 14 or 0)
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
	panel:SetSize(250, 60)
	panel:SetFrameStrata("MEDIUM")
	panel:Hide()
	panel.stretch = T.Shade(panel, 0)
	panel.title = T.WorldText(panel, "GameFontNormal", nil, "CENTER")
	panel.title:SetPoint("TOPLEFT", 24, -5)
	panel.title:SetPoint("TOPRIGHT", -24, -5)
	panel.bar = T.Bar(panel, 13)
	panel.bar:SetPoint("TOPLEFT", 25, -23)
	panel.bar:SetPoint("TOPRIGHT", -25, -23)
	panel.sub = T.WorldText(panel, "GameFontHighlightSmall", nil, "CENTER")
	panel.sub:SetPoint("TOPLEFT", 4, -42)
	panel.sub:SetPoint("TOPRIGHT", -4, -42)
	panel.others = T.WorldText(panel, "GameFontHighlightSmall", C.dim, "CENTER")
	panel.others:SetPoint("TOPLEFT", 4, -57)
	panel.others:SetPoint("TOPRIGHT", -4, -57)
	panel.close = T.IconButton(panel, 10, "common-icon-redx", "Interface\\RaidFrame\\ReadyCheck-NotReady",
		"Hide this. To bring it back, tick \"Progress bar\" in the window.", function()
			GameTooltip:Hide()
			ns.db.progress = false
			ns.Fire("TARGET")
		end)
	panel.close:SetPoint("TOPRIGHT", -4, -2)
	panel:RegisterForClicks("LeftButtonUp")
	panel:SetScript("OnClick", function() ns.Window.Toggle() end)
	panel:SetScript("OnEnter", function(self)
		local report = E.here
		if not report then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(report.place.name)
		if E.AccountMode() then GameTooltip:AddLine("What this character can get" .. (report.other > 0 and ", and what is left for others" or ""), 0.75, 0.75, 0.75, true) end
		for _, kind in ipairs(E.KINDS) do
			local part = report.kinds[kind]
			if part and part.total > 0 then
				local mine = part.total - part.other
				local color = part.have >= mine and C.green or C.text
				GameTooltip:AddDoubleLine(E.KIND_PLURAL[kind], part.have .. " of " .. mine .. (part.other > 0 and "  " .. T.Hex(C.faint) .. "+" .. part.other .. " others|r" or ""), 1, 1, 1, color[1], color[2], color[3])
			end
		end
		if E.overall then
			GameTooltip:AddLine(" ")
			GameTooltip:AddDoubleLine("Everything in the game", E.Percent(E.overall), 1, 0.82, 0, 1, 1, 1)
		end
		GameTooltip:AddLine("Click to open the window, drag to move", 0.43, 0.46, 0.52, true)
		GameTooltip:Show()
	end)
	panel:SetScript("OnLeave", function() GameTooltip:Hide() end)
	T.Movable(panel, panel, "progressPoint")
	T.Place(panel, "progressPoint", "TOP", 0, -30)
	panel:SetScale(ns.db.scale)
	A.progress = panel
end)
ns.On("SCALE", function()
	panel:SetScale(ns.db.scale)
	T.Place(panel, "progressPoint", "TOP", 0, -30)
end)
for _, event in ipairs({ "UPDATED", "TARGET", "MOVED" }) do ns.On(event, function() PaintProgress() end) end
