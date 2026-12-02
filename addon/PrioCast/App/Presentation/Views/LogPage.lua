-- Presentation view for addon logs and server logging controls.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)
local GameTooltip = WoWUIAPI.getTooltip()
local serverLogLevelButton

function RefreshServerLogSettingsPresentation(level)
	if not serverLogLevelButton then return end
	serverLogLevelButton:SetText(PrioCastLocalise("UI_SERVER_LOG_LEVEL_LABEL", { level = FormatLogLevelLabel(level or GetAccountPreference("serverLogLevel") or "off") }))
	if serverLogLevelButton._pcUpdateServerLogCap then serverLogLevelButton._pcUpdateServerLogCap() end
end

function BuildLogPage(logPage)
	-- Log settings: local addon detail level and independent server debug level.
	local logButtonWidth, logButtonHeight = 112, 26
	local logButtonGap = 6
	local addonLevel = UI.CreateButton(logPage, "PrioCastAddonLogLevelButton")
	addonLevel:SetSize(logButtonWidth, logButtonHeight); addonLevel:SetPoint("TOPLEFT", 12, -10)
	local serverLevel = UI.CreateButton(logPage, "PrioCastServerLogLevelButton")
	serverLogLevelButton = serverLevel
	UI.ThemeButton(serverLevel, false)
	UI.AddHoverBorder(serverLevel)
	serverLevel:SetSize(logButtonWidth, logButtonHeight); serverLevel:SetPoint("LEFT", addonLevel, "RIGHT", logButtonGap, 0)
	local clearLog = UI.CreateButton(logPage, "PrioCastClearLogButton")
	clearLog:SetSize(logButtonWidth, logButtonHeight); clearLog:SetPoint("LEFT", serverLevel, "RIGHT", logButtonGap, 0); clearLog:SetText(L.UI_CLEAR_LOG)
	local copyLog = UI.CreateButton(logPage, "PrioCastCopyLogButton")
	copyLog:SetSize(logButtonWidth, logButtonHeight); copyLog:SetPoint("LEFT", clearLog, "RIGHT", logButtonGap, 0); copyLog:SetText(L.UI_COPY_LOG)
	UI.SetTooltip(addonLevel, L.UI_ADDON_LOG_DETAIL, L.UI_CYCLE_LOCAL_CAPTURED_MESSAGE_DETAIL_OFF)
	UI.SetTooltip(clearLog, L.UI_CLEAR_LOG, L.UI_REMOVE_ALL_CAPTURED_LINES_AND_RESET)
	UI.SetTooltip(copyLog, L.UI_COPY_LOG, L.UI_OPEN_A_SELECTABLE_COPY_OF_THE)
	local copyPanel, copyBox, copyScroll
	local function OpenLogCopyPanel()
		if not copyPanel then
			copyPanel = UI.CreateFrame("Frame", "PrioCastLogCopyPanel", cfgFrame)
			copyPanel:Hide(); RegisterModalFrame(copyPanel)
			copyPanel:SetSize(620, 470); copyPanel:SetFrameStrata("DIALOG"); copyPanel:EnableMouse(true); UI.StylePanel(copyPanel, 1)
			RegisterEscapeFrame("PrioCastLogCopyPanel")
			local title = copyPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
			title:SetPoint("TOPLEFT", 16, -14); title:SetText(L.UI_COPY_CAPTURED_LOG); UI.ThemeFont(title, 18, true); title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			local instruction = copyPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			instruction:SetPoint("TOPLEFT", 16, -40); instruction:SetText(L.UI_TEXT_IS_SELECTED_PRESS_CTRL_C); UI.ThemeFont(instruction, 12, false)
			instruction:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
			local close = UI.CreateFlatCloseButton(copyPanel, "PrioCastLogCopyCloseButton")
			close:SetScript("OnClick", HideFrameAction(copyPanel))
			copyScroll = UI.CreateScrollFrame(copyPanel, "PrioCastLogCopyScroll", 40)
			copyScroll:SetPoint("TOPLEFT", 12, -64); copyScroll:SetPoint("BOTTOMRIGHT", -28, 52)
			copyBox = UI.CreateFrame("EditBox", "PrioCastLogCopyText", copyScroll)
			copyBox:SetMultiLine(true); copyBox:SetAutoFocus(false); copyBox:SetMaxLetters(1000000); copyBox:SetWidth(560); copyBox:SetHeight(360); copyBox:SetJustifyH("LEFT")
			UI.ThemeFont(copyBox, 13, false); copyBox:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3]); UI.SetScrollChild(copyScroll, copyBox, 40)
			copyBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			local selectAll = UI.CreateButton(copyPanel, "PrioCastLogCopySelectAllButton")
			selectAll:SetSize(100, 26); selectAll:SetPoint("BOTTOMLEFT", 14, 14); selectAll:SetText(L.UI_SELECT_ALL)
			selectAll:SetScript("OnClick", SelectAllEditTextAction(copyBox))
			local done = UI.CreateButton(copyPanel, "PrioCastLogCopyDoneButton")
			done:SetSize(92, 26); done:SetPoint("BOTTOMRIGHT", -14, 14); done:SetText(L.UI_DONE); done:SetScript("OnClick", HideFrameAction(copyPanel))
		end
		local text = LogTextNewestFirst()
		copyBox:SetText(text); copyBox:SetWidth(560)
		local rows = 0; for line in (text .. "\n"):gmatch("(.-)\n") do rows = rows + 1 end
		copyBox:SetHeight(math.max(copyScroll:GetHeight() or 340, (rows + 2) * 16))
		UI.SetScrollChild(copyScroll, copyBox, 40); UpdateScrollBarVisibility(copyScroll)
		copyPanel:ClearAllPoints(); copyPanel:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0); copyPanel:Show()
		copyBox:SetFocus(); copyBox:HighlightText()
	end
	copyLog:SetScript("OnClick", CreateOpenLogCopyAction(OpenLogCopyPanel))
	if testHooks then testHooks.openLogCopy = OpenLogCopyPanel end
	serverLevel._pcUpdateServerLogCap = function()
		local level = GetAccountPreference("serverLogLevel") or "off"
		local descriptionKey = "UI_SERVER_LOG_" .. string.upper(level) .. "_DESCRIPTION"
		local description = L[descriptionKey] or L.UI_SERVER_LOG_OFF_DESCRIPTION
		local cap = FormatLogLevelLabel(GetServerMaxLogLevel() or "off")
		serverLevel._pcTooltipTitle = L.UI_SERVER_LOG_DETAIL
		serverLevel._pcTooltipBody = PrioCastLocalise("UI_SERVER_LOG_LEVEL_TOOLTIP", {
			description = description, cap = cap, cap_note = L.UI_SERVER_LOG_CAP_DESCRIPTION })
		local blocked = GetServerMaxLogLevel() == "off"
		serverLevel._pcDanger = blocked
		local fill = blocked and THEME.blockedFill or THEME.bg2
		local edge = blocked and THEME.blockedEdge or THEME.border
		if serverLevel.SetBackdropColor then serverLevel:SetBackdropColor(fill[1], fill[2], fill[3], fill[4] or THEME.alpha.opaque) end
		if serverLevel.SetBackdropBorderColor then serverLevel:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4] or THEME.alpha.opaque) end
		local fs = serverLevel.GetFontString and serverLevel:GetFontString()
		if fs and fs.SetTextColor then
			if blocked then fs:SetTextColor(THEME.blockedText[1], THEME.blockedText[2], THEME.blockedText[3]) else fs:SetTextColor(THEME.serverLogText[1], THEME.serverLogText[2], THEME.serverLogText[3]) end
		end
	end
	local function ShowServerLogLevelTooltip(button)
		if not GameTooltip then return end
		GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
		GameTooltip:ClearLines()
		GameTooltip:SetText(button._pcTooltipTitle or L.UI_SERVER_LOG_DETAIL, THEME.accent[1], THEME.accent[2], THEME.accent[3])
		GameTooltip:AddLine(button._pcTooltipBody or "", THEME.tooltipText[1], THEME.tooltipText[2], THEME.tooltipText[3], true)
		GameTooltip:Show()
	end
	serverLevel:SetScript("OnEnter", function(self)
		local colour = self._pcDanger and THEME.dangerHover or THEME.accentHover
		if self.SetBackdropColor then self:SetBackdropColor(colour[1], colour[2], colour[3], THEME.alpha.opaque) end
		if self.SetBackdropBorderColor then self:SetBackdropBorderColor(colour[1], colour[2], colour[3], THEME.alpha.opaque) end
		ShowServerLogLevelTooltip(self)
	end)
	serverLevel:SetScript("OnLeave", function(self)
		if GameTooltip then GameTooltip:Hide() end
		self._pcUpdateServerLogCap()
	end)
	local function RefreshLogSettings()
		addonLevel:SetText(PrioCastLocalise("UI_ADDON_LOG_LEVEL_LABEL", { level = FormatLogLevelLabel(GetAccountPreference("addonLogLevel") or "all") }))
		serverLevel:SetText(PrioCastLocalise("UI_SERVER_LOG_LEVEL_LABEL", { level = FormatLogLevelLabel(GetAccountPreference("serverLogLevel") or "off") }))
		serverLevel._pcUpdateServerLogCap()
	end
	addonLevel:SetScript("OnClick", CreateCycleAddonLogAction(RefreshLogSettings))
	local ApplyServerLogLevel = CreateApplyServerLogLevelAction(RefreshLogSettings)
	local serverLogWarning
	local function ConfirmServerLogLevel(value)
		if not serverLogWarning then
			serverLogWarning = UI.CreateFrame("Frame", "PrioCastServerLogWarning", cfgFrame)
			serverLogWarning:Hide(); serverLogWarning:SetSize(480, 188); serverLogWarning:SetFrameStrata("DIALOG")
			serverLogWarning:EnableMouse(true); UI.StylePanel(serverLogWarning, 1)
			RegisterModalFrame(serverLogWarning); RegisterEscapeFrame("PrioCastServerLogWarning")
			local title = serverLogWarning:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
			title:SetPoint("TOPLEFT", 18, -16); title:SetText(L.UI_SERVER_LOGGING_PERFORMANCE_WARNING)
			UI.ThemeFont(title, 18, true); title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			local message = serverLogWarning:CreateFontString("PrioCastServerLogWarningText", "OVERLAY", "GameFontNormal")
			message:SetPoint("TOPLEFT", 18, -48); message:SetWidth(444); message:SetJustifyH("LEFT")
			message:SetText(L.UI_SERVER_LOGGING_CAN_DRASTICALLY_REDUCE_GAME)
			UI.ThemeFont(message, 13, false); message:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
			local enable = UI.CreateButton(serverLogWarning, "PrioCastServerLogWarningEnable")
			enable:SetSize(150, 26); enable:SetPoint("BOTTOMRIGHT", serverLogWarning, "BOTTOMRIGHT", -18, 14); enable:SetText(L.UI_ENABLE_FOR_TESTING)
			UI.SetTooltip(enable, L.UI_ENABLE_SERVER_LOGGING, L.UI_START_THE_SELECTED_SERVER_LOG_LEVEL)
			enable:SetScript("OnClick", CreateApplyServerLogWarningAction(serverLogWarning, ApplyServerLogLevel))
			local cancel = UI.CreateButton(serverLogWarning, "PrioCastServerLogWarningCancel")
			cancel:SetSize(92, 26); cancel:SetPoint("RIGHT", enable, "LEFT", -8, 0); cancel:SetText(L.UI_CANCEL)
			cancel:SetScript("OnClick", HideFrameAction(serverLogWarning))
		end
		serverLogWarning.requestedLevel = value
		serverLogWarning:ClearAllPoints(); serverLogWarning:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0); serverLogWarning:Show()
	end
	serverLevel:SetScript("OnClick", CreateCycleServerLogAction(ConfirmServerLogLevel, ApplyServerLogLevel))

	clearLog:SetScript("OnClick", ClearAddonLogHistory)
	local logScroll = UI.CreateScrollFrame(logPage, "PrioCastLogScroll", 42)
	logScrollFrame = logScroll
	-- UIPanelScrollFrameTemplate owns OnVerticalScroll to synchronize its slider.
	-- Hook it rather than replacing the template handler or the viewport/thumb drift apart.
	logScroll:HookScript("OnVerticalScroll", function() RenderLogNow(false) end)
	-- Refresh after the frame is actually shown; selecting Log while the window is
	-- being opened/resized can otherwise run the render guard before visibility settles.
	logPage:SetScript("OnShow", function() if RenderLog then RenderLog(true) end end)
	logScroll:SetPoint("TOPLEFT", 12, -48); logScroll:SetPoint("BOTTOMRIGHT", -14, 14)
	logBox = UI.CreateFrame("Frame", "PrioCastLogBox", logScroll)
	logBox:SetWidth(800); logBox:SetHeight(500)
	logText = logBox:CreateFontString("PrioCastLogText", "OVERLAY", "GameFontNormalSmall")
	logText:SetPoint("TOPLEFT", 6, -4); logText:SetJustifyH("LEFT"); if logText.SetWordWrap then logText:SetWordWrap(false) end; UI.ThemeFont(logText, 13, false); logText:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
	logStatusText = nil
	local function LayoutLogControls()
		local pageWidth = (logPage.GetWidth and logPage:GetWidth()) or 880
		local controlWidth = ClampNumber(math.floor((pageWidth - 12 - 38 - 18) / 4), 88, 112)
		local controls = { addonLevel, serverLevel, clearLog, copyLog }
		for index, control in ipairs(controls) do
			control:SetSize(controlWidth, logButtonHeight)
			control:ClearAllPoints()
			if index == 1 then control:SetPoint("TOPLEFT", logPage, "TOPLEFT", 12, -10)
			else control:SetPoint("LEFT", controls[index - 1], "RIGHT", logButtonGap, 0) end
		end
	end
	LayoutLogControls()
	UI.SetScrollChild(logScroll, logBox, 42)
	if ScrollFrame_UpdateScrollChildRect then ScrollFrame_UpdateScrollChildRect(logScroll) end
	RefreshLogSettings()

	return LayoutLogControls, logScroll
end
