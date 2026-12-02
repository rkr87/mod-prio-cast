-- Presentation view for the main configuration window and its navigation.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)
local UIParent = WoWUIAPI.getRootFrame()

-- All addon scripts share this private namespace. It falls back to WoW's API globals,
-- while addon state and functions remain isolated from the global environment.
local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
if type(ns) ~= "table" then ns = {}; _G.PrioCastPrivate = ns end
if not ns._environmentReady then
    local mt = getmetatable(ns) or {}
    mt.__index = mt.__index or _G
    setmetatable(ns, mt)
    ns._environmentReady = true
end
setfenv(1, ns)

function CreateConfigFrame()
	if cfgFrame then return end
	cfgFrame = UI.CreateFrame("Frame", "PrioCastConfigFrame", UIParent)
	local initialW, initialH = ClampWindowSize(GetAccountPreference("windowWidth") or WINDOW_DEFAULT_WIDTH, GetAccountPreference("windowHeight") or WINDOW_DEFAULT_HEIGHT)
	cfgFrame:SetSize(initialW, initialH); cfgFrame:SetFrameStrata("DIALOG")
	cfgFrame:SetMovable(true); cfgFrame:EnableMouse(true)
	if cfgFrame.SetClampedToScreen then cfgFrame:SetClampedToScreen(true) end
	if tonumber(GetAccountPreference("windowLeft")) and tonumber(GetAccountPreference("windowBottom")) then
		cfgFrame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", tonumber(GetAccountPreference("windowLeft")), tonumber(GetAccountPreference("windowBottom")))
	else
		local screenW, screenH = ScreenSize()
		cfgFrame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", (screenW - initialW) / 2, (screenH - initialH) / 2)
	end
	ClampWindowPosition()

	UI.StylePanel(cfgFrame, 1)
	RegisterEscapeFrame("PrioCastConfigFrame")
	modalBlocker = UI.CreateButton(cfgFrame, "PrioCastModalBlocker", nil, false)
	if modalBlocker.SetAllPoints then modalBlocker:SetAllPoints(cfgFrame)
	else modalBlocker:SetPoint("TOPLEFT", cfgFrame, "TOPLEFT", 0, 0); modalBlocker:SetPoint("BOTTOMRIGHT", cfgFrame, "BOTTOMRIGHT", 0, 0) end
	modalBlocker:SetFrameStrata("DIALOG")
	if modalBlocker.SetFrameLevel then modalBlocker:SetFrameLevel((cfgFrame.GetFrameLevel and cfgFrame:GetFrameLevel() or 1) + 50) end
	modalBlocker:EnableMouse(true); modalBlocker:Hide()
	modalBlocker:SetScript("OnMouseDown", HideTopModalAction)
	globalModalBlocker = UI.CreateButton(UIParent, "PrioCastGlobalModalBlocker", nil, false)
	if globalModalBlocker.SetAllPoints then globalModalBlocker:SetAllPoints(UIParent) end
	globalModalBlocker:SetFrameStrata("DIALOG"); if globalModalBlocker.SetFrameLevel then globalModalBlocker:SetFrameLevel(1) end
	globalModalBlocker:EnableMouse(true); globalModalBlocker:Hide(); globalModalBlocker:SetScript("OnMouseDown", HideTopModalAction)

	local titleBar = UI.CreateFrame("Frame", "PrioCastTitleBar", cfgFrame)
	if titleBar.SetFrameLevel then titleBar:SetFrameLevel((cfgFrame.GetFrameLevel and cfgFrame:GetFrameLevel() or 1) + 1) end
	titleBar:SetHeight(30); titleBar:EnableMouse(true); titleBar:RegisterForDrag("LeftButton")
	titleBar:SetPoint("TOPLEFT", cfgFrame, "TOPLEFT", 1, -1); titleBar:SetPoint("TOPRIGHT", cfgFrame, "TOPRIGHT", -1, -1)
	titleBar:SetScript("OnDragStart", StartConfigWindowDragAction)
	titleBar:SetScript("OnDragStop", StopConfigWindowDragAction)
	if titleBar.SetBackdrop then
		titleBar:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8" })
		titleBar:SetBackdropColor(THEME.bg2[1], THEME.bg2[2], THEME.bg2[3], THEME.alpha.opaque)
	end
	local accentLine = titleBar:CreateTexture(nil, "OVERLAY")
	accentLine:SetTexture("Interface\\Buttons\\WHITE8x8"); accentLine:SetVertexColor(THEME.accent[1], THEME.accent[2], THEME.accent[3], THEME.alpha.opaque)
	accentLine:SetHeight(1); accentLine:SetPoint("BOTTOMLEFT", titleBar, "BOTTOMLEFT", 0, 0); accentLine:SetPoint("BOTTOMRIGHT", titleBar, "BOTTOMRIGHT", 0, 0)

	local title = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("LEFT", titleBar, "LEFT", 12, 0)
	title:SetText(ThemeColourMarkup("accent", ADDON_NAME) .. " " .. ThemeColourMarkup("white", "•") .. " " .. ThemeColourMarkup("white", L.UI_MAIN_WINDOW_TITLE))
	UI.ThemeFont(title, 18, true)
	local resetWindow = UI.CreateButton(titleBar, "PrioCastResetWindowButton")
	resetWindow:SetSize(90, 22); resetWindow:SetPoint("RIGHT", titleBar, "RIGHT", -40, 0); resetWindow:SetText(L.UI_RESET_WINDOW)
	if resetWindow.SetFrameLevel and cfgFrame.GetFrameLevel then resetWindow:SetFrameLevel(cfgFrame:GetFrameLevel() + 25) end
	resetWindow:SetScript("OnClick", ResetWindowGeometry)
	local close = UI.CreateFlatCloseButton(titleBar, "PrioCastCloseWindowButton")
	close:SetScript("OnClick", CreateConfigCloseAction(cfgFrame))

	local names = { "Rotation", "Lists", "Log", "Guide", "Debug" }
	local pages, tabs = {}, {}
	for i, name in ipairs(names) do
		local b = UI.CreateButton(cfgFrame, nil)
		b:SetSize(126, 26); b:SetPoint("TOPLEFT", 18 + (i - 1) * 130, -40)
		b:SetText(L.TAB_LABELS[name])
		tabs[i] = b
		local page = UI.CreateFrame("Frame", nil, cfgFrame)
		page:SetPoint("TOPLEFT", 12, -76); page:SetPoint("BOTTOMRIGHT", -12, 13); page:Hide()
		UI.StylePanel(page, 0.72); pages[name] = page
	end
	cfgPages = pages
	local serverVersionStatus = cfgFrame:CreateFontString("PrioCastServerVersionStatus", "OVERLAY", "GameFontNormalSmall")
	serverVersionStatus:SetPoint("BOTTOMLEFT", cfgFrame, "BOTTOMLEFT", 16, 0)
	serverVersionStatus:SetPoint("BOTTOMRIGHT", cfgFrame, "BOTTOMRIGHT", -16, 0)
	serverVersionStatus:SetHeight(16); serverVersionStatus:SetJustifyH("LEFT")
	if serverVersionStatus.SetWordWrap then serverVersionStatus:SetWordWrap(true) end
	UI.ThemeFont(serverVersionStatus, 10, false)
	local clientVersionStatus = cfgFrame:CreateFontString("PrioCastClientVersionStatus", "OVERLAY", "GameFontNormalSmall")
	clientVersionStatus:SetPoint("BOTTOMLEFT", cfgFrame, "BOTTOMLEFT", 16, 0)
	clientVersionStatus:SetPoint("BOTTOMRIGHT", cfgFrame, "BOTTOMRIGHT", -16, 0)
	clientVersionStatus:SetHeight(16); clientVersionStatus:SetJustifyH("RIGHT")
	if clientVersionStatus.SetWordWrap then clientVersionStatus:SetWordWrap(true) end
	UI.ThemeFont(clientVersionStatus, 10, false)
	local function GreenStatusText(text)
		local colour = string.format("|cff%02x%02x%02x",
			math.floor(THEME.success[1] * 255 + 0.5),
			math.floor(THEME.success[2] * 255 + 0.5),
			math.floor(THEME.success[3] * 255 + 0.5))
		return colour .. text .. "|r"
	end
	function RefreshVersionStatus()
		local status = GetServerStatusViewModel()
		local serverProtocol = status.protocolVersion and tostring(status.protocolVersion) or "?"
		local serverText = PrioCastLocalise("UI_SERVER_VERSION_STATUS", {
			module = status.moduleVersion or L.UI_UNKNOWN_VERSION, protocol = serverProtocol,
		})
		local clientText = PrioCastLocalise("UI_CLIENT_VERSION_STATUS", {
			client = tostring(ADDON_VERSION), protocol = tostring(GetApplicationProtocolVersion()),
		})
		serverVersionStatus:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
		clientVersionStatus:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
		if status.protocolCompatible == false then
			serverText = serverText .. " | " .. PrioCastLocalise("UI_PROTOCOL_STATUS_WARNING", {
				server_protocol = serverProtocol, github = GITHUB_URL,
			})
			serverVersionStatus:SetTextColor(THEME.error[1], THEME.error[2], THEME.error[3])
		end
		if ServerRecommendsNewerModule() then
			serverText = serverText .. " | " .. GreenStatusText(PrioCastLocalise(
				"UI_SERVER_MODULE_UPDATE_AVAILABLE_SHORT", { latest = GetLatestServerModuleVersion() }))
		end
		if ServerRecommendsNewerAddon(ADDON_VERSION) then
			clientText = clientText .. " | " .. GreenStatusText(PrioCastLocalise(
				"UI_ADDON_UPDATE_AVAILABLE_SHORT", { latest = status.maxAddonVersion }))
		end
		serverVersionStatus:SetText(serverText)
		clientVersionStatus:SetText(clientText)
	end
	RefreshVersionStatus()
	if testHooks then
		testHooks.pages = pages
		testHooks.versionStatus = serverVersionStatus
		testHooks.serverVersionStatus = serverVersionStatus
		testHooks.clientVersionStatus = clientVersionStatus
	end
	local navigation = CreateConfigNavigation(names, pages, tabs, UI.SetThemeButtonActive)
	local selectTabRaw = navigation.Select
	SelectConfigTab = function(name)
		if name == "Debug" and not ServerDebugToolsAvailable() then return false end
		return selectTabRaw(name)
	end
	function RefreshDebugToolsAccess()
		local allowed = ServerDebugToolsAvailable()
		local debugTab, debugPage = tabs[5], pages.Debug
		if debugTab then if allowed then debugTab:Show() else debugTab:Hide() end end
		if debugPage and not allowed then
			debugPage:Hide()
			if navigation.activeTab == "Debug" then selectTabRaw("Rotation") end
		end
	end
	RefreshDebugToolsAccess()
	if testHooks then testHooks.selectTab = SelectConfigTab; testHooks.refreshDebugToolsAccess = RefreshDebugToolsAccess; testHooks.debugTabButton = tabs[5] end
	for i, b in ipairs(tabs) do
		local tabName = names[i]
		b:SetScript("OnClick", CreateSelectConfigTabAction(tabName))
	end

	local RefreshNPO, RebuildRows, LayoutRotationFooter, ResizeRotationLayout, AddTrashCanIcon = BuildRotationPage(pages.Rotation)
	ns.AddTrashCanIcon = AddTrashCanIcon
	LoadRotationIntoForm = CreateLoadRotationIntoFormAction(RefreshNPO, RebuildRows)
	local listRowsContainer, listScroll = BuildListsPage(pages.Lists)
	local LayoutLogControls, logScroll = BuildLogPage(pages.Log)
	local ResizeGuideContent = BuildGuidePage(pages.Guide)
	BuildDebugPage(pages.Debug)

	local function RefreshAdaptiveLayout()
		if LayoutRotationFooter then LayoutRotationFooter() end
		if ResizeRotationLayout then ResizeRotationLayout() end
		if LayoutLogControls then LayoutLogControls() end
		if logBox and logScroll then
			logBox:SetWidth(math.max(280, logScroll:GetWidth() or 700))
			if navigation.activeTab == "Log" and RenderLog then RenderLog(true) end
		end
		ResizeGuideContent(false)
		if listRowsContainer and listScroll then
			listRowsContainer:SetWidth(math.max(560, listScroll:GetWidth() - 18))
			if navigation.activeTab == "Lists" and UpdateListPanel then UpdateListPanel() end
		end
	end
	cfgFrame._pcRefreshLayout = RefreshAdaptiveLayout
	local layoutState = { pending = false, elapsed = 0 }
	local layoutThrottle = UI.CreateFrame("Frame", "PrioCastLayoutThrottle")
	layoutThrottle:SetScript("OnUpdate", CreateLayoutThrottleAction(layoutState, RefreshAdaptiveLayout))
	cfgFrame:SetScript("OnSizeChanged", RequestLayoutRefreshAction(layoutState))

	local function AddResizeHandle(name, direction, width, height, points)
		local handle = UI.CreateButton(cfgFrame, name, nil, false)
		handle:SetFrameLevel((cfgFrame.GetFrameLevel and cfgFrame:GetFrameLevel() or 1) + 20)
		if width then handle:SetWidth(width) end; if height then handle:SetHeight(height) end
		for _, point in ipairs(points) do handle:SetPoint(unpack(point)) end
		handle:RegisterForDrag("LeftButton")
		local lines = {}
		local function makeLine(point1, relativePoint1, point2, relativePoint2, horizontal)
			local tex = handle:CreateTexture(nil, "OVERLAY")
			tex:SetTexture("Interface\\Buttons\\WHITE8x8"); tex:SetVertexColor(THEME.accent[1], THEME.accent[2], THEME.accent[3], THEME.alpha.opaque)
			tex:SetPoint(point1, cfgFrame, relativePoint1, 0, 0)
			tex:SetPoint(point2, cfgFrame, relativePoint2, 0, 0)
			if horizontal then tex:SetHeight(2) else tex:SetWidth(2) end
			tex:Hide(); lines[#lines + 1] = tex
		end
		local function top() makeLine("TOPLEFT", "TOPLEFT", "TOPRIGHT", "TOPRIGHT", true) end
		local function bottom() makeLine("BOTTOMLEFT", "BOTTOMLEFT", "BOTTOMRIGHT", "BOTTOMRIGHT", true) end
		local function left() makeLine("TOPLEFT", "TOPLEFT", "BOTTOMLEFT", "BOTTOMLEFT", false) end
		local function right() makeLine("TOPRIGHT", "TOPRIGHT", "BOTTOMRIGHT", "BOTTOMRIGHT", false) end
		if direction == "N" then top()
		elseif direction == "S" then bottom()
		elseif direction == "E" then right()
		elseif direction == "W" then left()
		elseif direction == "NE" then top(); right()
		elseif direction == "NW" then top(); left()
		elseif direction == "SE" then bottom(); right()
		else bottom(); left() end
		handle._lines = lines
		BindWindowResizeActions(handle, direction, lines, function()
			layoutState.pending, layoutState.elapsed = false, 0
			RefreshAdaptiveLayout()
		end)
		UI.SetTooltip(handle, L.UI_RESIZE_WINDOW, L.UI_RESIZE_WINDOW_TOOLTIP)
		return handle
	end
	local resizeHandles = {
		AddResizeHandle("PrioCastResizeN", "N", nil, 12, {{"TOPLEFT", cfgFrame, "TOPLEFT", 16, 6}, {"TOPRIGHT", cfgFrame, "TOPRIGHT", -150, 6}}),
		AddResizeHandle("PrioCastResizeS", "S", nil, 12, {{"BOTTOMLEFT", cfgFrame, "BOTTOMLEFT", 16, -6}, {"BOTTOMRIGHT", cfgFrame, "BOTTOMRIGHT", -16, -6}}),
		AddResizeHandle("PrioCastResizeE", "E", 12, nil, {{"TOPRIGHT", cfgFrame, "TOPRIGHT", 6, -34}, {"BOTTOMRIGHT", cfgFrame, "BOTTOMRIGHT", 6, 16}}),
		AddResizeHandle("PrioCastResizeW", "W", 12, nil, {{"TOPLEFT", cfgFrame, "TOPLEFT", -6, -16}, {"BOTTOMLEFT", cfgFrame, "BOTTOMLEFT", -6, 16}}),
		AddResizeHandle("PrioCastResizeNE", "NE", 12, 12, {{"TOPRIGHT", cfgFrame, "TOPRIGHT", 6, -34}}),
		AddResizeHandle("PrioCastResizeNW", "NW", 12, 12, {{"TOPLEFT", cfgFrame, "TOPLEFT", -6, 6}}),
		AddResizeHandle("PrioCastResizeSE", "SE", 12, 12, {{"BOTTOMRIGHT", cfgFrame, "BOTTOMRIGHT", 6, -6}}),
		AddResizeHandle("PrioCastResizeSW", "SW", 12, 12, {{"BOTTOMLEFT", cfgFrame, "BOTTOMLEFT", -6, -6}}),
	}
	if testHooks then testHooks.resizeHandles = resizeHandles end


	LoadRotationIntoForm(GetCharacterPreference("criteriaText") or "", GetCharacterPreference("draftRows"), GetCharacterPreference("draftMode"))
	SelectConfigTab("Rotation")
	cfgFrame:Hide()
end
if testHooks then testHooks.createConfigFrame = CreateConfigFrame end
