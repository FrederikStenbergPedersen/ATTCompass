-- The main window: tabs on top, the list on the left, "what do I do" on the right.
local _, ns = ...
local T, E = ns.Theme, ns.Engine
local C = T.color
local W = { view = "next", search = "" }
ns.Window = W

-- STRIP: the line with your goal, above everything it decides about
local WIDTH, HEIGHT, LEFT, LIST, DETAIL, ROW, STRIP = 820, 580, 14, 456, 296, 42, 40
local frame, list, detail, header
local HELP = {
	turnin = "You finished this quest. Hand it in.", active = "This quest is in your log.",
}

---------------------------------------------------------------------------
-- What the list shows
---------------------------------------------------------------------------
local function Report()
	if W.view == "zone" and W.place then return E.reports[W.place.id] end
	return E.here
end
local function Matches(...)
	if W.search == "" then return true end
	for i = 1, select("#", ...) do
		local text = select(i, ...)
		if text and text:lower():find(W.search, 1, true) then return true end
	end
	return false
end

local function NextEntries()
	local entries, away, later = {}, {}, {}
	local best, guided = E.First(), (E.pinned or E.Tour() or E.Home()) and ns.db.arrow and E.target or nil
	for _, stop in ipairs(E.stops or {}) do
		if guided and E.IsTarget(stop) then guided = nil end
		local match = Matches(E.Instruction(stop), E.Summary(stop))
		if not match then
			for _, thing in ipairs(stop.things) do match = match or Matches((E.Name(thing.o))) end
		end
		if match then
			local group = ns.session.skipped[stop.key] and later or stop.away and away or entries
			group[#group + 1] = { type = "stop", stop = stop, best = stop == best and W.search == "" and not (E.Tour() or E.Home()) }
		end
	end
	local here = #entries
	local function Add(title, group)
		if #group == 0 then return end
		entries[#entries + 1] = { type = "head", text = title }
		for _, entry in ipairs(group) do entries[#entries + 1] = entry end
	end
	-- another zone is only worth mentioning when this one has nothing more
	if here == 0 and #later == 0 and W.search == "" and E.here then
		local zones = {}
		for _, zone in ipairs(E.NextZones(3)) do zones[#zones + 1] = { type = "zone", count = zone.count, suggested = true, distance = zone.distance } end
		Add("Where to next?", zones)
	end
	Add("Elsewhere", away)
	Add("Skipped for now", later)
	-- what the arrow leads to is always in the list, also when it has nothing to do with this zone
	if guided and W.search == "" then
		table.insert(entries, 1, { type = "head", text = E.pinned and "You picked" or E.Tour() and "Your route through " .. E.Tour().name or "Your step for " .. E.Home().name })
		table.insert(entries, 2, { type = "stop", stop = guided })
		if here > 0 then table.insert(entries, 3, { type = "head", text = "In this zone" }) end
	end
	return entries
end

-- For the account goal: which of your characters can do what this one can't
local function AddWho(entries, report)
	if E.Goal() ~= "account" or report.other == 0 or W.search ~= "" then return end
	local team = E.Team(report)
	if not team then
		entries[#entries + 1] = { type = "head", text = ns.failed.team and "Your other characters could not be read" or "Looking at your other characters..." }
		return
	end
	local able = {}
	for _, member in ipairs(team.members) do
		if member.help > 0 then able[#able + 1] = { type = "who", id = member.id, title = member.name, sub = "Level " .. (member.level or "?"), can = member.help, open = member.helpOpen } end
	end
	table.sort(able, function(a, b)
		if a.can ~= b.can then return a.can > b.can end
		return a.title < b.title
	end)
	if #team.none > 0 then able[#able + 1] = { type = "who", id = "none", title = "None of your characters", sub = "Another class, race or side", can = #team.none, open = 0 } end
	if #able == 0 then return end
	entries[#entries + 1] = { type = "head", text = "Who can do the rest" }
	for _, entry in ipairs(able) do entries[#entries + 1] = entry end
end

local KIND_ORDER = {}
for index, kind in ipairs(E.KINDS) do KIND_ORDER[kind] = index end
local GROUPS = { { "left", "Left for this character" }, { "other", "Needs another character" },
	{ "locked", E.STATUS.locked.label }, { "hidden", "Hidden by you" } }
local function ZoneEntries(report)
	local groups = {}
	for _, thing in ipairs(report.things) do
		if not thing.elsewhere and ns.db.kinds[thing.kind] ~= false and Matches((E.Name(thing.o)), thing.who) then
			local group = E.Hidden(thing) and "hidden" or thing.status == "locked" and "locked"
				or thing.status == "other" and (E.Shared(thing) and "had" or "other") or thing.leave and "had" or "left"
			groups[group] = groups[group] or {}
			table.insert(groups[group], thing)
		end
	end
	local entries = {}
	for _, info in ipairs(GROUPS) do
		local group = groups[info[1]]
		if group then
			entries[#entries + 1] = { type = "head", text = info[1] == "left" and (E.Goal() == "account" and "New for your account" or "Left for " .. E.Me()) or info[2], amount = #group }
			-- what can be done now first
			table.sort(group, function(a, b)
				local left, right = E.STATUS[a.status].order, E.STATUS[b.status].order
				if left ~= right then return left < right end
				if a.kind ~= b.kind then return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end
				if (a.who or "") ~= (b.who or "") then return (a.who or "") < (b.who or "") end
				return a.key < b.key
			end)
			for _, thing in ipairs(group) do entries[#entries + 1] = { type = "thing", thing = thing } end
		end
	end
	AddWho(entries, report)
	-- everything behind you, also from before this addon. (names are only asked for when they are needed)
	local done = {}
	for _, thing in ipairs(report.finished) do
		if W.search == "" or Matches((E.Name(thing.o))) then done[#done + 1] = { type = "done", thing = thing } end
	end
	if E.Goal() == "account" then
		for _, thing in ipairs(groups.had or {}) do if E.Shared(thing) then done[#done + 1] = { type = "done", thing = thing, shared = true } end end
	end
	for index, entry in ipairs(done) do entry.index = index end
	table.sort(done, function(a, b)
		if a.thing.kind ~= b.thing.kind then return KIND_ORDER[a.thing.kind] < KIND_ORDER[b.thing.kind] end
		return a.index < b.index
	end)
	if #done > 0 then entries[#entries + 1] = { type = "head", text = "Done", amount = #done } end
	for _, entry in ipairs(done) do entries[#entries + 1] = entry end
	return entries
end

-- What the search found in all other places, below what the list itself had
local function AddFound(entries)
	local found = E.found and E.found.text == W.search and E.found or nil
	if not found then
		if ns.failed.search then entries[#entries + 1] = { type = "head", text = "The search went wrong. Try /reload" }
		elseif E.searching then entries[#entries + 1] = { type = "head", text = "Searching everywhere..." } end
		return
	end
	local listed, things = {}, {}
	for _, entry in ipairs(entries) do
		if entry.thing then listed[entry.thing.key] = true end
		for _, thing in ipairs(entry.stop and entry.stop.things or {}) do listed[thing.key] = true end
	end
	for _, thing in ipairs(found.things) do
		if not listed[thing.key] and not E.Collected(thing.o) then things[#things + 1] = { type = "thing", thing = thing, found = true } end
	end
	if #things == 0 then return end
	entries[#entries + 1] = { type = "head", text = "Everywhere", amount = found.more > 0 and #things .. " of " .. (#things + found.more) or #things }
	for _, entry in ipairs(things) do entries[#entries + 1] = entry end
end

local function HiddenEntries()
	local entries = {}
	for _, thing in ipairs(E.HiddenThings()) do
		if Matches((E.Name(thing.o)), thing.who) then entries[#entries + 1] = { type = "thing", thing = thing } end
	end
	return entries
end

-- What another character still has to do. First what your account needs it for. "none": what no character of yours can do.
local function TeamEntries(report)
	local team, entries = E.Team(report), {}
	if not team then return entries end
	local function Add(title, group)
		table.sort(group, function(a, b)
			if a.open ~= b.open then return a.open or false end
			a, b = a.thing, b.thing
			if a.kind ~= b.kind then return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end
			if (a.who or "") ~= (b.who or "") then return (a.who or "") < (b.who or "") end
			return a.key < b.key
		end)
		if #group > 0 and title then entries[#entries + 1] = { type = "head", text = title, amount = #group } end
		for _, entry in ipairs(group) do entries[#entries + 1] = entry end
	end
	if W.member == "none" then
		local things = {}
		for _, thing in ipairs(team.none) do if Matches((E.Name(thing.o)), thing.who) then things[#things + 1] = { type = "thing", thing = thing, open = false } end end
		Add(nil, things)
	end
	for _, member in ipairs(team.members) do
		if member.id == W.member then
			local help, rest = {}, {}
			for _, left in ipairs(member.left) do
				local thing = left.thing
				if Matches((E.Name(thing.o)), thing.who) then table.insert(left.help and help or rest, { type = "thing", thing = thing, member = member, shared = left.shared, open = left.open }) end
			end
			Add("New for your account, and " .. E.Me() .. " can't do it", help)
			Add("Everything else left for " .. member.name, rest)
		end
	end
	return entries
end

local function ZonesEntries()
	local zones, dungeons = {}, {}
	for _, count in ipairs(E.counts or {}) do
		if Matches(count.place.name) then table.insert(count.place.instance and dungeons or zones, { type = "zone", count = count }) end
	end
	table.sort(zones, function(a, b)
		local left, right = E.Ready(a.count), E.Ready(b.count)
		if left ~= right then return left > right end
		return a.count.place.name < b.count.place.name
	end)
	table.sort(dungeons, function(a, b)
		local aHave, aTotal = E.Progress(a.count)
		local bHave, bTotal = E.Progress(b.count)
		local left, right = aTotal - aHave, bTotal - bHave
		if left ~= right then return left > right end
		return a.count.place.name < b.count.place.name
	end)
	local entries = {}
	if E.overall and W.search == "" then entries[1] = { type = "zone", count = E.overall, overall = true } end
	local legacy = W.search == "" and E.Legacy()
	if legacy then
		local last = legacy.rewards[#legacy.rewards].at
		entries[#entries + 1] = { type = "zone", legacy = legacy,
			count = { place = { id = "legacy", name = "Legacy points" }, have = math.min(legacy.points, last), total = last, other = 0, ready = 0, kinds = {} } }
	end
	if #zones > 0 then entries[#entries + 1] = { type = "head", text = "Zones, most to do first", amount = #zones } end
	for _, entry in ipairs(zones) do entries[#entries + 1] = entry end
	if #dungeons > 0 then entries[#entries + 1] = { type = "head", text = "Dungeons and raids", amount = #dungeons } end
	for _, entry in ipairs(dungeons) do entries[#entries + 1] = entry end
	return entries
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function KeyOf(entry)
	if not entry then return nil end
	if entry.type == "stop" then return entry.stop.key end
	if entry.type == "thing" then return entry.thing.key end
	if entry.type == "zone" then return entry.count.place.id end
	if entry.type == "who" then return "who:" .. entry.id end
end
local function Guide(entry)
	if not entry then return end
	if entry.member then return end -- not for the character you are on
	if entry.type == "stop" then E.SetTarget(entry.stop)
	elseif entry.type == "thing" then E.SetTarget(E.StopFor(entry.thing))
	elseif entry.overall or entry.legacy then return
	elseif entry.type == "zone" then W.ShowPlace(entry.count.place) return end
	W.Refresh(true)
end

-- A picture for a Thing: the item's own icon, and the game's "!" and "?" for quests
local function Icon(texture, thing)
	if thing.shop then return T.Art(texture, nil, ns.Auction.ICON[thing.shop]) end
	local quest = thing.kind == "quest" or thing.viaQuest and thing.status == "turnin"
	if quest and (thing.status == "turnin" or thing.bring) then T.Art(texture, "QuestTurnin", "Interface\\GossipFrame\\ActiveQuestIcon")
	elseif quest then T.Art(texture, "QuestNormal", "Interface\\GossipFrame\\AvailableQuestIcon")
	else texture:SetTexture(E.Icon(thing.o)) end
end

W.Icon = Icon
local function BuildRow(row)
	row.fill = row:CreateTexture(nil, "BACKGROUND")
	row.fill:SetAllPoints()
	if not T.Art(row.fill, "Options_List_Active") then row.fill:SetColorTexture(1, 0.82, 0, 0.15) end
	row.hover = row:CreateTexture(nil, "HIGHLIGHT")
	row.hover:SetAllPoints()
	if not T.Art(row.hover, "Options_List_Hover") then row.hover:SetColorTexture(1, 1, 1, 0.07) end
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(28, 28)
	row.icon:SetPoint("LEFT", 8, 0)
	-- on the step the arrow points to
	row.mark = T.Picture(row, 18, "Waypoint-MapPin-Tracked", "Interface\\Minimap\\Ping\\ping5", "OVERLAY")
	row.mark:SetPoint("BOTTOMRIGHT", row.icon, "BOTTOMRIGHT", 6, -4)
	row.right = T.Text(row, "GameFontHighlightSmall", C.dim, "RIGHT")
	row.right:SetPoint("RIGHT", -10, 0)
	row.right:SetWordWrap(true) -- the distance, and below it the zone
	row.title = T.Text(row, "GameFontNormal")
	row.sub = T.Text(row, "GameFontHighlightSmall", C.dim)
	row.head = T.Text(row, "GameFontNormalLarge")
	row.head:SetPoint("BOTTOMLEFT", 4, 9)
	row.rule = T.Rule(row)
	row.rule:SetHeight(1)
	row.rule:SetPoint("BOTTOMLEFT", 0, 3)
	row.rule:SetPoint("BOTTOMRIGHT", 0, 3)
	row.bar = T.Bar(row, 12)
	row.bar:SetPoint("BOTTOMLEFT", 10, 6)
	row.bar:SetWidth(230)
	row.back = T.Button(row, "Bring back", function()
		local thing = row.entry and row.entry.thing
		if not thing then return end
		E.Unhide({ thing.key })
		W.Refresh(true)
	end)
	row.back:SetPoint("RIGHT", -8, 0)
	row:RegisterForClicks("LeftButtonUp")
	row:SetScript("OnEnter", function(self)
		local entry = self.entry
		if not entry or entry.type == "head" then return end
		if entry.type ~= "thing" and entry.type ~= "done" then return end
		local thing = entry.thing
		T.ThingTooltip(self, thing)
		if entry.shared or not entry.member and E.Shared(thing) then
			GameTooltip:AddLine(E.DoneBy(thing.o), C.dim[1], C.dim[2], C.dim[3])
			GameTooltip:Show()
		end
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row:SetScript("OnClick", function(self)
		if not self.entry or self.entry.type == "head" or self.entry.type == "done" then return end
		if self.entry.type == "who" then W.ShowMember(self.entry.id) return end
		local entry, key, now = self.entry, KeyOf(self.entry), GetTime()
		-- (the list hands out its rows anew on a refresh, so a double click has to be noticed here)
		local double = W.clicked == key and now - (W.clickedAt or 0) < 0.4
		W.clicked, W.clickedAt = not double and key or nil, now
		W.selected, W.entry = key, entry
		if double then Guide(entry) else W.Refresh(true) end
	end)
end

local function PaintRow(row, entry)
	local head = entry.type == "head"
	for _, part in ipairs({ row.icon, row.title, row.sub, row.right }) do part:SetShown(not head) end
	row.head:SetShown(head)
	row.rule:SetShown(head)
	row.hover:SetAlpha(head and 0 or 1)
	row.fill:SetShown(not head and KeyOf(entry) == W.selected)
	row.bar:Hide()
	row.mark:Hide()
	local hidden = entry.type == "thing" and not entry.member and E.Hidden(entry.thing) and true or false
	row.back:SetShown(hidden)
	if head then
		row.head:SetText(entry.text .. (entry.amount and ("  " .. T.Hex(C.faint) .. entry.amount .. "|r") or ""))
		return
	end
	T.Paint(row.right, C.dim)
	local text = (entry.type == "zone" or entry.type == "who") and 9 or 46
	if entry.type == "stop" then
		local stop = entry.stop
		Icon(row.icon, stop.lead)
		row.title:SetText((E.OnTour() and stop.order and (stop.order .. ".  ") or "") .. E.Instruction(stop))
		row.sub:SetText((entry.best and (T.Hex(C.accent) .. "Best next step.|r  ") or "") .. E.Summary(stop))
		-- (a finished quest can belong somewhere else)
		local away = (stop.away or stop.foreign) and stop.point and E.MapName(stop.point[1])
		row.right:SetText(stop.distance and (T.Yards(stop.distance) .. (away and ("\n" .. away) or "")) or away or stop.point and "" or "No position")
		row.mark:SetShown(E.IsTarget(stop))
	elseif entry.type == "thing" then
		local thing = entry.thing
		Icon(row.icon, thing)
		row.title:SetText((E.Name(thing.o)))
		local sub
		-- (for another character only what holds for anyone)
		if thing.startItem and (entry.member or not thing.reason and thing.status ~= "blocked") then sub = (thing.taker and "First find what " .. thing.taker .. " wants" or "Starts from an item") .. (thing.who and ". " .. E.Source(thing) or "")
		elseif entry.member and thing.kind == "quest" then sub = thing.who and "Pick up from " .. thing.who or thing.points and T.Where(thing.points[1]) or "Quest"
		elseif entry.member then sub = thing.viaQuest and not thing.helps and "Reward from " .. (E.Name(thing.viaQuest)) or thing.who and thing.verb and thing.verb .. " " .. thing.who or E.KIND_LABEL[thing.kind]
		elseif thing.status == "blocked" then
			sub = "First: " .. (E.Name(E.Chain(thing.viaQuest or thing.o)[1]))
		elseif thing.reason then sub = thing.reason
		elseif thing.helps then sub = "First: " .. (E.Name(thing.viaQuest))
		elseif thing.viaQuest then sub = "Reward from " .. (E.Name(thing.viaQuest))
		elseif thing.kind == "explore" then sub = "Walk there to discover it"
		elseif thing.who then sub = thing.verb .. " " .. thing.who
		elseif thing.points then sub = T.Where(thing.points[1])
		else sub = E.KIND_LABEL[thing.kind] end
		row.sub:SetText(sub)
		local info = E.STATUS[thing.status]
		local own = not entry.found and not entry.member and thing.status ~= "other" and thing.status ~= "locked"
		row.right:SetText(entry.found and thing.place.name or thing.kind ~= "quest" and E.KIND_LABEL[thing.kind] or own and info.label or entry.open and "Can pick up now" or "")
		T.Paint(row.right, (own and thing.kind == "quest" and info.doable or entry.open) and C.green or C.faint)
	elseif entry.type == "done" then
		local thing = entry.thing
			T.Art(row.icon, "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready")
		row.title:SetText((E.Name(thing.o)))
		row.sub:SetText(entry.shared and E.DoneBy(thing.o) or E.KIND_LABEL[thing.kind])
		row.right:SetText("")
	elseif entry.type == "who" then
		row.icon:Hide()
		row.title:SetText(entry.title)
		row.sub:SetText(entry.sub)
		row.right:SetText((entry.id == "none" and "Can't do " or "Can do ") .. entry.can .. (entry.open > 0 and ", " .. entry.open .. " right now" or ""))
	else
		local count = entry.count
		row.icon:Hide()
		row.title:SetText(entry.suggested and "Travel to " .. count.place.name or count.place.name)
		row.sub:SetText(entry.suggested and (entry.distance and T.Yards(entry.distance) .. " away" or "On another continent") or "")
		row.bar:SetShown(not entry.suggested)
		row.bar:Set(count)
		if entry.legacy then
			row.bar.text:SetText(entry.legacy.points .. (entry.legacy.points == 1 and " point" or " points"))
			row.bar.check:Hide()
			row.right:SetText(entry.legacy.next and "Next reward at " .. entry.legacy.next.at or "Every reward reached")
			T.Paint(row.right, C.accent)
		elseif entry.overall then
			row.right:SetText(E.Percent(count))
			T.Paint(row.right, C.accent)
		elseif E.Ready(count) > 0 and not count.place.instance then
			row.right:SetText(E.Ready(count) .. " to do now")
			T.Paint(row.right, C.accent)
		else
			row.right:SetText(E.Goal() == "account" and count.other > 0 and not entry.suggested and count.other .. " for others" or "")
			T.Paint(row.right, C.faint)
		end
	end
	-- the text on the left gets whatever the text on the right leaves free
	if hidden then row.right:SetText("") end
	local room = -(hidden and row.back:GetWidth() + 18 or row.right:GetStringWidth() + 20)
	row.title:SetPoint("TOPLEFT", text, -6)
	row.title:SetPoint("TOPRIGHT", room, -6)
	row.sub:SetPoint("BOTTOMLEFT", text, 7)
	row.sub:SetPoint("BOTTOMRIGHT", room, 7)
end

---------------------------------------------------------------------------
-- Detail pane
---------------------------------------------------------------------------
local LINES = 6
local function BuildDetail(parent)
	detail = CreateFrame("Frame", nil, parent)
	detail:SetWidth(DETAIL)
	detail:SetPoint("TOPRIGHT", -20, -100 - STRIP)
	detail:SetPoint("BOTTOMRIGHT", -20, 48)
	detail.empty = T.Text(detail, "GameFontDisable", nil, "CENTER")
	detail.empty:SetPoint("LEFT", 20, 0)
	detail.empty:SetPoint("RIGHT", -20, 0)
	detail.empty:SetWordWrap(true)
	detail.empty:SetText("Pick something from the list to see exactly what to do and where to go.")
	local body = CreateFrame("Frame", nil, detail)
	body:SetAllPoints()
	detail.body = body
	local function Block(font, gap, color)
		local text = T.Text(body, font, color)
		text:SetWordWrap(true)
		text:SetSpacing(2)
		text.gap = gap
		return text
	end
	detail.title = Block("GameFontNormalLarge", 0)
	detail.status = Block("GameFontHighlightSmall", 5)
	detail.what = Block("GameFontHighlight", 12)
	detail.whereHead = Block("GameFontNormal", 16)
	detail.whereHead:SetText("Where")
	detail.where = Block("GameFontHighlight", 5)
	detail.note = Block("GameFontHighlightSmall", 10, C.dim)
	detail.listHead = Block("GameFontNormal", 16)
	detail.lines = {}
	for i = 1, LINES do
		local line = CreateFrame("Button", nil, body)
		line:SetHeight(24)
		line.gap = i == 1 and 6 or 2
		line.icon = line:CreateTexture(nil, "ARTWORK")
		line.icon:SetSize(18, 18)
		line.icon:SetPoint("LEFT")
		line.text = T.Text(line, "GameFontHighlight")
		line.text:SetPoint("LEFT", 26, 0)
		line.text:SetPoint("RIGHT")
		line:SetScript("OnEnter", function(self) if self.thing then T.ThingTooltip(self, self.thing) end end)
		line:SetScript("OnLeave", function() GameTooltip:Hide() end)
		detail.lines[i] = line
	end
	detail.guide = T.Button(body, "Guide me there", function()
		if detail.guiding then
			E.Unpin()
			W.Refresh(true)
		else
			Guide(W.entry)
		end
	end)
	detail.guide:SetHeight(28)
	detail.guide:SetPoint("BOTTOMLEFT", 0, 28)
	detail.guide:SetPoint("BOTTOMRIGHT", 0, 28)
	detail.map = T.Button(body, "Show on map", function()
		if detail.point then ns.Map.Open(detail.point, detail.title:GetText(), detail.what:GetText()) end
	end)
	detail.hide = T.Button(body, "Hide", function()
		local entry = W.entry
		if not entry then return end
		if entry.type == "thing" and E.Hidden(entry.thing) then
			E.Unhide({ entry.thing.key })
		else
			E.Hide(entry.type == "stop" and entry.stop or { things = { entry.thing } })
		end
		W.entry, W.selected = nil, nil
		W.Refresh(true)
	end)
	detail.hide.tip = "Never suggest this again on this character. You can bring it back on the \"Hidden\" tab."
	detail.att = T.Button(body, "Open in ATT", function()
		local thing = W.entry and (W.entry.thing or (W.entry.stop and W.entry.stop.lead))
		if not thing then return end
		local o = thing.o
		local field = o.itemID and "itemID" or o.key
		local ok = pcall(ns.att.CreatePopoutForSearch, field .. ":" .. tostring(o[field]))
		if not ok then ns.Print("ATT couldn't open that one.") end
	end)
end

local function PaintDetail()
	local entry = W.entry
	detail.body:SetShown(entry ~= nil)
	for _, part in ipairs({ detail.empty }) do part:SetShown(entry == nil) end
	if not entry then return end
	local title, status, color, what, where, note, listHead = "", "", C.accent, "", nil, nil, nil
	local lines = {}
	detail.point, detail.guiding = nil, false
	if entry.legacy then
		local legacy = entry.legacy
		title, status = "Legacy points", "Shared by all your characters"
		what = "You have " .. legacy.points .. "."
		if legacy.next then what = what .. " " .. (legacy.next.at - legacy.points) .. " more for " .. legacy.next.name .. "." end
		what = what .. "\n"
		for _, reward in ipairs(legacy.rewards) do
			what = what .. "\n" .. (legacy.points >= reward.at and T.Hex(C.green) or T.Hex(C.dim)) .. reward.at .. ":  " .. reward.name .. "|r"
		end
		local left = E.LegacyLeft()
		if #left > 0 then
			listHead = "What still gives a point (" .. #left .. ")"
			for _, challenge in ipairs(left) do
				lines[#lines + 1] = { thing = { o = challenge.o, kind = "achievement", key = E.Key(challenge.o) },
					text = (E.Name(challenge.o)) .. (challenge.text and "  " .. T.Hex(C.dim) .. challenge.text .. "|r" or "") }
			end
		end
	elseif entry.type == "zone" then
		local count = entry.count
		title = count.place.name
		status = count.place.instance and "Dungeon or raid" or "Another zone, you are not there now"
		if E.here and E.here.place.id == count.place.id then status = "You are here" end
		what = table.concat(T.Goals(count), "\n")
		local ready = E.Ready(count)
		if ready > 0 and not entry.overall then what = what .. "\n\n" .. (ready == 1 and "1 thing can be done right now." or ready .. " things can be done right now.") end
		detail.guide.label:SetText("See what's left here")
		if entry.overall then
			status = E.Percent(count) .. " done, " .. E.GoalName()
			local lines = {}
			for _, kind in ipairs(E.KINDS) do
				local part = count.kinds[kind]
				local have, total = 0, 0
				if part then have, total = E.Progress(part) end
				if total > 0 then lines[#lines + 1] = E.KIND_PLURAL[kind] .. ": " .. have .. " of " .. total end
			end
			what = what .. "\n\n" .. table.concat(lines, "\n")
			note = "Everything ATT lists, also what isn't tied to a zone, such as crafting and world drops. Each thing counts once."
		end
	else
		local thing = entry.thing or entry.stop.lead
		local stop = entry.stop
		local info = E.STATUS[thing.status]
		status = info.label
		color = info.doable and C.green or thing.status == "progress" and C.accent or thing.status == "locked" and C.red or C.orange
		local points, who = thing.points, thing.who
		if stop then
			title = E.Instruction(stop)
			points, who = stop.points, stop.who
			listHead = stop.shop and "What it is for" or #stop.things == 1 and "What you get" or ("What you get (" .. #stop.things .. ")")
			for _, other in ipairs(stop.things) do lines[#lines + 1] = { thing = other, text = (E.Name(other.o)) } end
			local said = { HELP[thing.status] }
			for _, line in ipairs(E.Lines(stop, true)) do said[#said + 1] = (line.label or "") .. line.text end
			what = table.concat(said, "\n")
		else
			title = E.Name(thing.o)
			if entry.member then
				status, color = entry.open and entry.member.name .. " can pick this up now" or "Left for " .. entry.member.name, entry.open and C.green or C.accent
				if thing.viaQuest then what = "Reward from the quest " .. (E.Name(thing.viaQuest)) .. "." end
				if entry.shared then what = (what ~= "" and what .. "\n" or "") .. E.DoneBy(thing.o) .. "." end
			elseif thing.status == "blocked" then
				local quest = thing.viaQuest or thing.o
				local chain = E.Chain(quest)
				local first = E.Describe(chain[1])
				points, who = first.points, first.who
				what = #chain == 2 and "There is one quest to do before this one." or ("There are " .. (#chain - 1) .. " quests to do before this one.")
				what = what .. " Start with " .. (E.Name(chain[1])) .. "."
				listHead = "The way there"
				for i, step in ipairs(chain) do
					lines[#lines + 1] = { text = i .. ".  " .. (E.Name(step)), icon = E.Icon(step), color = i == 1 and C.accent or C.dim }
				end
			elseif thing.reason then what = thing.reason
			elseif HELP[thing.status] then what = HELP[thing.status]
			elseif thing.helps then what = "For " .. (E.Name(thing.helps)) .. " you need something from another quest: " .. (E.Name(thing.viaQuest)) .. "."
			elseif thing.viaQuest then what = "Reward from the quest " .. (E.Name(thing.viaQuest)) .. "."
			elseif thing.kind == "explore" then what = "Walk into this area to discover it."
			else what = E.Instruction({ lead = thing, things = { thing }, who = who }) .. "." end
		end
		if entry.thing and not entry.member and thing.status ~= "other" and thing.status ~= "locked" and E.Shared(thing) then what = what .. (what ~= "" and "\n" or "") .. E.DoneBy(thing.o) .. "." end
		local cost = thing.o.cost
		if type(cost) == "number" and GetCoinTextureString then note = "Costs " .. GetCoinTextureString(cost) .. (note and ("\n" .. note) or "") end
		note = note or thing.note
		if thing.kind == "reputation" and thing.status == "progress" then note = E.ReputationNote(thing.o) end
		local hint = ns.Text(thing.o.description)
		if hint then note = (note and (note .. "\n") or "") .. hint end
		local point, distance = E.Nearest(points, E.PlayerWorld())
		detail.point = point
		if point then
			where = (who and (who .. "\n") or "") .. T.Where(point)
			if distance then where = where .. "\n" .. T.Hex(C.dim) .. T.Yards(distance) .. " away|r" end
			-- far away: how to get there
			local rides = E.Journey(E.PlayerWorld(), point)
			if rides then
				local way = {}
				for i, ride in ipairs(rides) do way[i] = i .. ". " .. E.RideText(ride) end
				where = where .. "\n" .. table.concat(way, "\n")
			end
			if #points > 1 then where = where .. "\n" .. T.Hex(C.dim) .. "Closest of " .. #points .. " spots|r" end
		elseif thing.status == "roam" then where = "Anywhere in this zone"
		elseif who then where = who .. "\n" .. T.Hex(C.dim) .. "Exact position unknown|r" end
		local target = E.target
		local guiding = ns.db.arrow and E.pinned and target and ((stop and target.key == stop.key) or (not stop and target.goal and target.goal.key == thing.key))
		detail.guiding = guiding and true or false
		detail.guide.label:SetText(guiding and "Stop guiding me" or thing.status == "blocked" and "Guide me to the first step" or "Guide me there")
		detail.hide.label:SetText(entry.thing and E.Hidden(entry.thing) and "Bring back" or "Hide")
	end
	detail.status:SetText(status)
	T.Paint(detail.status, color)
	detail.title:SetText(title)
	detail.what:SetText(what)
	detail.where:SetText(where or "")
	detail.note:SetText(note or "")
	detail.listHead:SetText(listHead or "")
	local isZone = entry.type == "zone"
	local forOther = entry.member or not isZone and (entry.thing or entry.stop.lead).status == "other"
	detail.guide:SetShown(isZone and not entry.overall and not entry.legacy or not isZone and detail.point ~= nil and not forOther)
	detail.map:SetShown(not isZone and detail.point ~= nil)
	detail.hide:SetShown(not isZone and not entry.member)
	detail.att:SetShown(not isZone)
	-- the small buttons share the width
	local shown, x = {}, 0
	for _, button in ipairs({ detail.map, detail.hide, detail.att }) do
		if button:IsShown() then shown[#shown + 1] = button end
	end
	for _, button in ipairs(shown) do
		button:SetWidth((DETAIL - 4 * (#shown - 1)) / #shown)
		button:ClearAllPoints()
		button:SetPoint("BOTTOMLEFT", x, 0)
		x = x + button:GetWidth() + 4
	end

	-- stack everything from the top; stop before the buttons
	local y, limit = 4, HEIGHT - 114 - 68
	local function Put(part, shown, height)
		if shown and y + part.gap + (height or 0) > limit then shown = false end
		part:SetShown(shown)
		if not shown then return end
		y = y + part.gap
		part:ClearAllPoints()
		part:SetPoint("TOPLEFT", 2, -y)
		part:SetPoint("TOPRIGHT", -2, -y)
		y = y + (height or part:GetStringHeight())
	end
	for _, line in ipairs(detail.lines) do line:Hide() end
	Put(detail.title, true)
	Put(detail.status, true)
	Put(detail.what, what ~= "")
	Put(detail.whereHead, where ~= nil)
	Put(detail.where, where ~= nil)
	Put(detail.note, note ~= nil)
	Put(detail.listHead, listHead ~= nil)
	for i, line in ipairs(detail.lines) do
		local data = lines[i]
		if data then
			local overflow = #lines - LINES
			line.thing = data.thing
			line.icon:SetTexture(data.icon or data.thing and E.Icon(data.thing.o))
			line.text:SetText(data.text)
			T.Paint(line.text, data.color or C.text)
			if i == LINES and overflow > 0 then
				line.thing = nil
				line.icon:SetTexture(nil)
				line.text:SetText("and " .. (overflow + 1) .. " more")
				T.Paint(line.text, C.dim)
			end
			Put(line, true, 24)
		end
	end
end

---------------------------------------------------------------------------
-- The goal: a line above the tabs, and the choice behind its button
---------------------------------------------------------------------------
local goals, strip
local GOALS = {
	own = { "The arrow leads you to everything %s hasn't done yet, also what another character already did.", "Another character never moves this bar." },
	account = { "The arrow skips what any of your characters already did.", "What %s can't do is under \"Everything here\", with who can." },
}
local function GoalTitle(goal) return goal == "account" and "Everything on your account" or "Everything on " .. E.Me() end
-- How far the whole game is
local function PaintGame(bar, goal)
	if E.overall then
		bar:Set(E.overall, nil, goal)
		bar.text:SetText("Whole game: " .. E.Percent(E.overall, goal))
	else
		bar:SetValue(0)
		bar.check:Hide()
		bar.text:SetText("Counting the whole game...")
	end
end
local function BuildStrip(parent)
	strip = CreateFrame("Frame", nil, parent)
	strip:SetPoint("TOPLEFT")
	strip:SetPoint("TOPRIGHT")
	strip:SetHeight(STRIP)
	-- one row, on the lines of what is below it: the text above the titles, the bar above the details
	strip.label = T.Text(strip, "GameFontHighlight", C.dim)
	strip.label:SetPoint("LEFT", LEFT + 4, 0)
	strip.label:SetText("Your goal:")
	strip.title = T.Text(strip, "GameFontNormal")
	strip.title:SetPoint("LEFT", strip.label, "RIGHT", 6, 0)
	strip.change = T.Button(strip, "Change", function() W.Choose() end)
	strip.change:SetPoint("RIGHT", -66, 0)
	strip.change.tip = "Finish everything on this character, or everything on your account. Each character remembers its own goal."
	strip.bar = T.Bar(strip, 16)
	strip.bar:SetPoint("LEFT", WIDTH - 20 - DETAIL, 0)
	strip.bar:SetPoint("RIGHT", strip.change, "LEFT", -12, 0)
	strip.title:SetPoint("RIGHT", strip.bar, "LEFT", -12, 0)
	local rule = T.Rule(strip)
	rule:SetHeight(1)
	rule:SetPoint("BOTTOMLEFT", LEFT, 0)
	rule:SetPoint("BOTTOMRIGHT", -LEFT, 0)
end
local function BuildGoals(parent)
	goals = CreateFrame("Frame", nil, parent)
	goals:SetPoint("TOPLEFT", LEFT, -66)
	goals:SetPoint("BOTTOMRIGHT", -20, 44)
	goals.cards = {}
	local width = (WIDTH - LEFT - 20 - 14) / 2
	for i, goal in ipairs({ "own", "account" }) do
		local card = CreateFrame("Button", nil, goals)
		card:SetSize(width, 250)
		card:SetPoint("TOPLEFT", (i - 1) * (width + 14), 0)
		T.Inset(goals, card, 0, 0, 0, 0)
		-- the one you work on has a gold edge, like your step on screen (the game's art for a list row is too low for this)
		card.gold = CreateFrame("Frame", nil, card)
		card.gold:SetAllPoints()
		T.Edges(card.gold, 1, C.accent)
		card.hover = card:CreateTexture(nil, "HIGHLIGHT")
		card.hover:SetAllPoints()
		card.hover:SetColorTexture(1, 1, 1, 0.04)
		local function Line(font, y, color)
			local text = T.Text(card, font, color)
			text:SetPoint("TOPLEFT", 14, y)
			text:SetPoint("TOPRIGHT", -14, y)
			return text
		end
		card.title = Line("GameFontNormalLarge", -13)
		card.bar = T.Bar(card, 16)
		card.bar:SetPoint("TOPLEFT", 14, -39)
		card.bar:SetPoint("TOPRIGHT", -14, -39)
		card.zone = Line("GameFontHighlight", -68)
		card.what = Line("GameFontHighlight", -100)
		card.what:SetWordWrap(true)
		card.what:SetSpacing(2)
		card.note = T.Text(card, "GameFontHighlightSmall", C.dim)
		card.note:SetPoint("TOPLEFT", card.what, "BOTTOMLEFT", 0, -10)
		card.note:SetPoint("RIGHT", -14, 0)
		card.note:SetWordWrap(true)
		local function Choose()
			PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
			W.asking = nil
			if goal ~= E.Goal() then
				E.SetGoal(goal)
				if W.view == "zone" and W.place then E.Open(W.place) end
			end
			W.Refresh()
		end
		card:SetScript("OnClick", Choose)
		card.pick = T.Button(card, "Work on this", Choose)
		card.pick:SetPoint("BOTTOMLEFT", 14, 13)
		card.check = T.Picture(card, 18, "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready")
		card.check:SetPoint("BOTTOMLEFT", 14, 15)
		card.on = T.Text(card, "GameFontNormal", C.green)
		card.on:SetPoint("LEFT", card.check, "RIGHT", 6, 0)
		card.on:SetText("You are working on this")
		goals.cards[goal] = card
	end
end
local function PaintGoals(report)
	for goal, card in pairs(goals.cards) do
		local on = goal == E.Goal()
		card.gold:SetShown(on)
		card.pick:SetShown(not on)
		card.check:SetShown(on)
		card.on:SetShown(on)
		card.title:SetText(GoalTitle(goal))
		PaintGame(card.bar, goal)
		local have, total = 0, 0
		if report then have, total = E.Progress(report, goal) end
		card.zone:SetText(report and report.place.name .. ": " .. have .. " of " .. total or "")
		card.what:SetText((GOALS[goal][1]:format(E.Me())))
		card.note:SetText((GOALS[goal][2]:format(E.Me())))
	end
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local board -- the list and the details, all but the choice of a goal use it
local function Build()
	frame = CreateFrame("Frame", "ATTCompassFrame", UIParent)
	frame:Hide()
	frame:SetSize(WIDTH, HEIGHT)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:EnableMouse(true)
	T.Panel(frame)

	table.insert(UISpecialFrames, "ATTCompassFrame") -- Escape closes it

	header = CreateFrame("Frame", nil, frame)
	header:SetPoint("TOPLEFT", 0, -STRIP)
	header:SetPoint("TOPRIGHT", 0, -STRIP)
	header:SetHeight(94)
	header.title = T.Text(header, "GameFontNormalLarge")
	header.title:SetPoint("TOPLEFT", LEFT + 4, -14)
	header.title:SetPoint("TOPRIGHT", -322, -14)
	header.sub = T.Text(header, "GameFontHighlightSmall", C.dim)
	header.sub:SetPoint("TOPLEFT", LEFT + 4, -34)
	header.sub:SetPoint("TOPRIGHT", -322, -34)
	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("CENTER", frame, "TOPRIGHT", -26, -STRIP / 2)
	close:SetScript("OnClick", function() frame:Hide() end)

	local box = CreateFrame("EditBox", nil, header, "SearchBoxTemplate")
	box:SetSize(170, 20)
	box:SetPoint("TOPRIGHT", -20, -14)
	header.options = T.IconButton(frame, 16, nil, "Interface\\Buttons\\UI-OptionsButton", "Options", ns.OpenOptions)
	header.options:SetPoint("RIGHT", close, "LEFT", -2, 0)
	box:SetAutoFocus(false)
	box:HookScript("OnTextChanged", function(self)
		W.search = strtrim((self:GetText() or ""):lower())
		E.found = nil
		W.Refresh()
		ns.Debounce("search", 0.3, function()
			E.Search(W.search)
			W.Refresh(true)
		end)
	end)
	W.box = box

	-- which kinds of things to show
	local names = E.KIND_PLURAL
	local filter = CreateFrame("DropdownButton", nil, header, "WowStyle1DropdownTemplate")
	filter:SetWidth(150)
	filter:SetPoint("RIGHT", box, "LEFT", -14, 0)
	if filter.SetSelectionText then filter:SetSelectionText(function()
		local on = {}
		for _, kind in ipairs(E.KINDS) do if ns.db.kinds[kind] ~= false then on[#on + 1] = kind end end
		local out = {}
		for _, group in ipairs(E.GROUPS) do if E.IsLeftOut(group[1]) then out[#out + 1] = group[2] end end
		if #on == #E.KINDS then return #out == 0 and "Show: everything" or "Show: all but " .. (#out == 1 and out[1] or #out .. " groups") end
		return "Show: " .. (#on == 1 and names[on[1]]:lower() or #on .. " kinds")
	end) end
	filter:SetupMenu(function(_, menu)
		menu:CreateTitle("Show")
		for _, kind in ipairs(E.KINDS) do
			menu:CreateCheckbox(names[kind], function(which) return ns.db.kinds[which] ~= false end, function(which)
				ns.db.kinds[which] = ns.db.kinds[which] == false
				E.Forget() -- all numbers only cover what is ticked
				ns.Changed(0)
				if MenuResponse then return MenuResponse.Refresh end
			end, kind)
		end
		-- parts of those that only leave your steps and the route: they still count, and stay in the lists
		menu:CreateTitle("In your steps")
		ns.Arrow.Groups(menu)
		if ns.HasOptions() then
			menu:CreateButton("All options...", ns.OpenOptions)
			return
		end
		-- (only when the game's options page could not be made)
		menu:CreateTitle("Also")
		for _, option in ipairs({ { "model", "Who to look for, next to the arrow" }, { "mapPins", "Steps on the world map" }, { "sayDone", "A message when something is done" } }) do
			menu:CreateCheckbox(option[2], function(key) return ns.db[key] end, function(key)
				ns.db[key] = not ns.db[key]
				ns.Map.Update()
				ns.Fire("TARGET")
				if MenuResponse then return MenuResponse.Refresh end
			end, option[1])
		end
	end)
	W.filter = filter

	W.tabs = {}
	local x = LEFT
	for i, view in ipairs({ { "next", "What's next" }, { "zone", "Everything here" }, { "zones", "All zones" }, { "hidden", "Hidden" } }) do
		local tab = T.Tab(header, view[2], function() W.Show(view[1]) end)
		tab:SetPoint("BOTTOMLEFT", x, 0)
		tab.view = view[1]
		x = x + tab:GetWidth() + 2
		W.tabs[i] = tab
	end
	-- what the choice of a goal has no use for
	header.parts = { box, filter, unpack(W.tabs) }
	local rule = T.Rule(header)
	table.insert(header.parts, rule)
	rule:SetHeight(1)
	rule:SetPoint("BOTTOMLEFT", LEFT, 0)
	rule:SetPoint("BOTTOMRIGHT", -LEFT, 0)
	header.bar = T.Bar(header, 16)
	header.bar:SetWidth(DETAIL)
	header.bar:SetPoint("BOTTOMRIGHT", -20, 12)
	-- both goals, and a click further to choose
	header.who = CreateFrame("Button", nil, header)
	header.who:SetAllPoints(header.bar)
	header.who:SetScript("OnEnter", function(self)
		local report = Report()
		if not report then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(report.place.name, 1, 0.82, 0)
		for _, line in ipairs(T.Goals(report)) do GameTooltip:AddLine(line) end
		local without = E.NotCounted(report)
		if without then GameTooltip:AddLine(without, C.dim[1], C.dim[2], C.dim[3], true) end
		GameTooltip:AddLine("Click to choose what to work on", 0.43, 0.46, 0.52)
		GameTooltip:Show()
	end)
	header.who:SetScript("OnLeave", function() GameTooltip:Hide() end)
	header.who:SetScript("OnClick", function()
		GameTooltip:Hide()
		W.Choose()
	end)

	board = CreateFrame("Frame", nil, frame)
	board:SetAllPoints()
	BuildStrip(frame)
	BuildGoals(frame)
	list = T.List(board, ROW, BuildRow, PaintRow)
	list:SetPoint("TOPLEFT", LEFT, -100 - STRIP)
	list:SetPoint("BOTTOMRIGHT", LEFT + LIST - WIDTH, 44)
	W.empty = T.Text(board, "GameFontDisable", nil, "CENTER")
	W.empty:SetPoint("LEFT", list, "LEFT", 30, 0)
	W.empty:SetPoint("RIGHT", list, "RIGHT", -30, 0)
	W.empty:SetWordWrap(true)
	BuildDetail(board)
	T.Inset(board, list, 0, 0, 20, 0)
	T.Inset(board, detail, 8, 0, 8, 4)

	-- under the list
	local function Check(x, tip, onClick)
		local check = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
		check:SetSize(26, 26)
		check:SetPoint("BOTTOMLEFT", x, 12)
		check.label = T.Text(check, "GameFontHighlightSmall")
		check.label:SetPoint("LEFT", check, "RIGHT", 2, 0)
		check:SetScript("OnClick", onClick)
		check.tip = tip
		T.Tip(check)
		return check
	end
	W.arrowButton = Check(LEFT, "An arrow on your screen that leads you to the next step.", function()
		ns.db.arrow = not ns.db.arrow
		ns.Fire("TARGET")
	end)
	W.stepsButton = Check(LEFT + 134, "Your steps on screen, with how far the zone is and what you can do right now.", function()
		ns.db.nearby = not ns.db.nearby
		ns.Fire("TARGET")
	end)
	W.stepsButton.label:SetText("Show the steps")
	W.routeButton = T.Button(frame, "Guide me through this zone", function()
		local place = W.place or E.here and E.here.place
		if W.routeStops then E.StopTour() elseif place then E.StartTour(place) end
		W.Refresh(true)
	end)
	W.routeButton:SetHeight(26)
	W.routeButton:SetWidth(DETAIL + 8)
	W.routeButton:SetPoint("BOTTOMRIGHT", -16, 12)
	W.routeButton.tip = "The arrow leads you from step to step along a short walk through the whole zone. After each step it moves on by itself."
	W.restoreAll = T.Button(frame, "Bring everything back", function()
		E.Unhide()
		W.Refresh()
	end)
	W.undo = T.Button(frame, "Undo hide", function()
		E.Unhide(E.lastHidden or {})
		W.Refresh(true)
	end)
	W.undo.tip = "Brings back what you hid last."
	W.back = T.Button(frame, "Back", function()
		if W.asking then W.asking = nil W.Refresh()
		elseif W.member then W.ShowMember(nil)
		else W.Show("next") end
	end)
	T.Movable(frame, frame, "windowPoint")
	frame:SetScript("OnShow", function()
		E.CountAll()
		W.Refresh()
	end)
	frame:HookScript("OnHide", function() W.asking = nil end)
	W.frame, W.list, W.detail, W.header, W.goals, W.board, W.strip = frame, list, detail, header, goals, board, strip
end

---------------------------------------------------------------------------
-- Painting
---------------------------------------------------------------------------
local nameTries = 0
local BROKEN = "Something went wrong while reading ATT's data. This does not mean you are finished here.\n\nIt can happen after an ATT update. Type /reload first. If it comes back, type /compass debug and pass on what it prints."
function W.Refresh(keepPlace)
	-- (what is left out can also change on the steps panel)
	if W.filter and W.filter.UpdateText then pcall(W.filter.UpdateText, W.filter) end
	if not (frame and frame:IsShown()) then return end
	local report, entries, title, sub, empty = Report(), {}, "", "", nil
	header.bar:Hide()
	header.who:Hide()
	local asking = W.asking and ns.ready and not ns.failed.att or false
	local broken = ns.failed.att or (W.view == "zones" and ns.failed.count or W.member and ns.failed.team or W.view ~= "zones" and W.view ~= "hidden" and not report and ns.failed[W.place and "open" or "here"])
	if asking then
		title, sub = "What do you want to finish?", "Counts for every zone. The arrow, the route, the lists and the bars follow your choice."
	elseif broken then
		title, empty = "Something went wrong", BROKEN
	elseif not ns.ready then
		title, empty = "One moment", "ALL THE THINGS is still loading its data."
	elseif W.view == "zones" then
		title, sub = "All zones", "Click a zone to see what's left, double-click to open it"
		entries = ZonesEntries()
		AddFound(entries)
		if not E.counts then empty = "Counting everything in Azeroth..." end
	elseif W.view == "hidden" then
		title, sub = "Hidden", "Things you chose not to see, latest first"
		entries = HiddenEntries()
		if E.HiddenCount() == 0 then empty = "You haven't hidden anything on this character." end
	elseif not report then
		title = W.place and W.place.name or "This zone"
		empty = (ns.JobRunning("here") or ns.JobRunning("open")) and "Looking around..." or "ATT has nothing listed for where you are right now."
	else
		local name, stops, off = report.place.name, #(report.stops or {}), E.SwitchedOff(report)
		if W.view == "next" then
			title = "What's next in " .. name
			entries = NextEntries()
			AddFound(entries)
			local away, skipped = 0, 0
			for _, stop in ipairs(report.stops or {}) do
				if ns.session.skipped[stop.key] then skipped = skipped + 1
				elseif stop.away then away = away + 1 end
			end
			stops = stops - away - skipped
			local account = E.Goal() == "account"
			sub = stops == 0 and (account and "Nothing new for your account here right now." or "Nothing to do here right now.") or stops == 1 and "One step you can do now." or stops .. " steps you can do now, " .. (E.OnTour() and "in walking order." or "best first.")
			if away > 0 then sub = sub .. " " .. away .. " more elsewhere." end
			if skipped > 0 then sub = sub .. " " .. skipped .. " skipped." end
			if off > 0 then sub = sub .. " " .. off .. " more switched off under \"Show\"." end
			if (report.full or 0) > 0 then sub = sub .. " Your quest log is full: hand in or abandon a quest to take " .. report.full .. " more." end
		elseif W.member then
			entries = TeamEntries(report)
			title, sub = "Not for your characters in " .. name, "Nobody did these yet, and none of your characters can."
			for _, member in ipairs((E.teams[report.place.id] or { members = {} }).members) do
				if member.id == W.member then title, sub = "Left for " .. member.name .. " in " .. name, "Log in on " .. member.name .. " to be guided through this." end
			end
			if #entries == 0 and not E.teams[report.place.id] then empty = "Looking at your characters..." end
		else
			title = W.place and name or "Everything in " .. name
			entries = ZoneEntries(report)
			AddFound(entries)
			sub = W.place and E.here and "You opened this zone. You are in " .. E.here.place.name .. "." or (E.Goal() == "account" and report.fresh .. " things " .. E.Me() .. " can add to your account." .. (report.other > 0 and " Who can do the rest is at the bottom." or "") or (report.total - report.other - report.have) .. " things left for " .. E.Me() .. ".") .. (report.gone > 0 and " Not counted: " .. report.gone .. " that you can no longer get." or "")
		end
		if report.errors > 0 then sub = sub .. " " .. report.errors .. " could not be read." end
		header.bar:Show()
		header.who:Show()
		local quests = 0
		for _, kind in ipairs(E.KINDS) do if kind ~= "quest" and ns.db.kinds[kind] ~= false then quests = quests + 1 end end
		header.bar:Set(report, quests == 0 and " quests" or "")
		header.bar.text:SetText(name .. ": " .. header.bar.text:GetText())
	end
	-- the search reaches further than this list
	local wide = W.search ~= "" and W.view ~= "hidden" and not W.member and not asking
	local progress = wide and E.NamesProgress()
	if ns.ready and wide then
		if #W.search < E.SEARCH_FROM then sub = "Type at least " .. E.SEARCH_FROM .. " letters to search every zone."
		elseif progress then sub = ("Still learning names from the server, %d%% done. More may turn up."):format(progress * 100)
		else sub = "Searching everything you are missing, in every zone and dungeon." end
	end
	if #entries == 0 and not empty then
		empty = W.search ~= "" and (not wide and "Nothing matches your search." or "Nothing you are missing matches. You may have it already.") or "Nothing left here. Have a look at All zones."
	end
	board:SetShown(not asking)
	goals:SetShown(asking)
	strip:SetShown(not asking)
	strip.title:SetText(GoalTitle(E.Goal()))
	PaintGame(strip.bar)
	for _, part in ipairs(header.parts) do part:SetShown(not asking) end
	header:SetPoint("TOPLEFT", 0, asking and 0 or -STRIP)
	header:SetPoint("TOPRIGHT", 0, asking and 0 or -STRIP)
	header.title:SetText(title)
	header.sub:SetText(sub)
	W.empty:SetShown(empty ~= nil)
	W.empty:SetText(empty or "")
	for _, tab in ipairs(W.tabs) do
		local on = tab.view == (W.place and W.view == "zone" and "zones" or W.view)
		tab:SetSelected(on)
	end
	local hiddenCount = E.HiddenCount()
	W.tabs[#W.tabs]:Label(hiddenCount > 0 and ("Hidden (%d)"):format(hiddenCount) or "Hidden")
	W.restoreAll:SetShown(not asking and ns.ready and W.view == "hidden" and hiddenCount > 0 or false)
	W.undo:SetShown(not asking and E.lastHidden ~= nil)
	W.arrowButton:SetShown(not asking)
	W.arrowButton:SetChecked(ns.db.arrow and true or false)
	W.arrowButton.label:SetText(ns.ready and E.here and not E.target and ns.db.arrow and "Nothing to point at" or "Show the arrow")
	W.stepsButton:SetShown(not asking and W.view == "next")
	W.stepsButton:SetChecked(ns.db.nearby and true or false)
	-- one button: start with the zone on screen, or stop the one that is on
	local zone = (W.view == "next" or W.view == "zone") and (W.view == "zone" and W.place or E.here and E.here.place) or nil
	local tour = ns.char.tour
	W.routeStops = tour and (W.view == "next" or not zone or zone.instance or zone.id == tour.id) and true or false
	W.routeButton:SetShown(not asking and ns.ready and (W.routeStops or zone and not zone.instance) or false)
	W.routeButton.label:SetText(W.routeStops and "Stop the route through " .. tour.name or "Guide me through this zone")
	W.back:SetShown(asking or W.place ~= nil or W.member ~= nil)
	local x = asking and 20 or WIDTH - LEFT - LIST
	for _, button in ipairs({ W.back, W.restoreAll, W.undo }) do
		if button:IsShown() then
			button:ClearAllPoints()
			button:SetPoint("BOTTOMRIGHT", -x, 14)
			x = x + button:GetWidth() + 4
		end
	end

	-- keep the selection if it's still there; "What's next" always starts with the best step selected
	local chosen
	for _, entry in ipairs(entries) do
		if W.selected and KeyOf(entry) == W.selected then chosen = entry break end
	end
	if not chosen and W.view == "next" then
		for _, entry in ipairs(entries) do if entry.type ~= "head" and entry.type ~= "done" then chosen = entry break end end
	end
	W.entry, W.selected = chosen, KeyOf(chosen)

	E.waiting = false
	list:Set(entries, keepPlace)
	if asking then PaintGoals(Report() or E.here) end
	PaintDetail()
	-- names still on their way from the server: look again in a moment
	if E.waiting and nameTries < 25 then
		nameTries = nameTries + 1
		ns.Debounce("names", 0.5, function() W.Refresh(true) end)
	elseif not E.waiting then
		nameTries = 0
	end
end

function W.Show(view)
	if not frame then return end
	W.view = view or W.view
	if view then
		W.place, W.member, W.selected, W.entry, W.asking = nil, nil, nil, nil, nil
		nameTries = 0
		if W.box:GetText() ~= "" then W.box:SetText("") end
	end
	if frame:IsShown() then E.CountAll() W.Refresh() else frame:Show() end
end
function W.ShowPlace(place)
	W.view, W.place, W.member, W.selected, W.entry, W.asking = "zone", place, nil, nil, nil, nil
	nameTries = 0
	if W.box:GetText() ~= "" then W.box:SetText("") end
	if not E.reports[place.id] then E.Open(place) end
	W.Refresh()
end
-- What one of your other characters still has to do in the zone on screen, nil: back to the zone itself
function W.ShowMember(id)
	if W.view ~= "zone" then W.place = nil end
	W.view, W.member, W.selected, W.entry, W.asking = "zone", id, nil, nil, nil
	nameTries = 0
	if W.box:GetText() ~= "" then W.box:SetText("") end
	W.Refresh()
end
-- Choose a goal, and then go on where you were
function W.Choose()
	W.asking = true
	W.Refresh()
end
-- From the bar on screen. A second click closes it again.
function W.ShowGoals()
	if not frame then return end
	if frame:IsShown() and W.asking then frame:Hide() return end
	if not frame:IsShown() then W.Show("next") end
	W.Choose()
end
function W.Toggle()
	if not frame then return end
	-- always opens on where you are, not on a zone looked at an hour ago
	if frame:IsShown() then frame:Hide() else W.Show("next") end
end

ns.On("LOADED", function()
	Build()
	T.Scale(frame, "windowPoint", ns.db.scale, "CENTER", 0, 20)
end)
ns.On("SCALE", function()
	T.Scale(frame, "windowPoint", ns.db.scale, "CENTER", 0, 20)
end)
ns.On("UPDATED", function()
	if not frame:IsShown() then return end
	E.CountAll()
	-- the scan of an opened zone is thrown away when something was collected: get a new one
	if W.view == "zone" and W.place and not E.reports[W.place.id] and not ns.JobRunning("open") then E.Open(W.place) end
	W.Refresh(true)
end)
ns.On("READY", function() W.Refresh() end)
ns.On("TARGET", function() W.Refresh(true) end)
ns.On("FOUND", function() W.Refresh(true) end)
ns.On("TEAM", function() W.Refresh(true) end)
ns.On("FAILED", function() W.Refresh(true) end)
-- (never move the rows under the mouse)
ns.On("MOVED", function()
	if frame:IsShown() and W.view == "next" and W.search == "" and not list:IsMouseOver() then W.Refresh(true) end
end)
-- Selects what the arrow leads to
function W.SelectTarget()
	for _, stop in ipairs(E.stops or {}) do if E.IsTarget(stop) then return W.Select(stop.key) end end
	if E.target then W.Select(E.target.key) end
end
function W.Select(key)
	W.selected = key
	W.Refresh()
end
