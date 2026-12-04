-- Presentation view for saved rotation lists and list actions.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function BuildListsPage(listPage)
	-- Lists are compact live rows: no empty placeholders, each with Edit / Sync / Delete.
		local listIntro = listPage:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		listIntro:SetPoint("TOPLEFT", 18, -14); listIntro:SetText(L.UI_SAVED_ROTATIONS_TITLE); UI.ThemeFont(listIntro, 16, true)
		listIntro:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
	if testHooks then testHooks.listIntro = listIntro end
	local listScroll = UI.CreateScrollFrame(listPage, "PrioCastListsScroll", 44)
	listScroll:SetPoint("TOPLEFT", 14, -42); listScroll:SetPoint("BOTTOMRIGHT", -14, 14)
	listRowsContainer = UI.CreateFrame("Frame", nil, listScroll); listRowsContainer:SetSize(820, 1); UI.SetScrollChild(listScroll, listRowsContainer, 44)
	local OpenDuplicateListPrompt
	local duplicatePanel, duplicateNameBox
	OpenDuplicateListPrompt = function(sourceName)
		if not duplicatePanel then
			duplicatePanel = UI.CreateFrame("Frame", "PrioCastDuplicateListPanel", cfgFrame)
			duplicatePanel:Hide(); duplicatePanel:SetSize(380, 170); duplicatePanel:SetFrameStrata("DIALOG"); UI.StylePanel(duplicatePanel, 1); RegisterModalFrame(duplicatePanel); RegisterEscapeFrame("PrioCastDuplicateListPanel")
			local title = duplicatePanel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
			title:SetPoint("TOPLEFT", 16, -14); title:SetText(L.UI_DUPLICATE_SAVED_LIST); UI.ThemeFont(title, 18, true); title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			duplicateNameBox = UI.CreateFrame("EditBox", "PrioCastDuplicateListName", duplicatePanel)
			duplicateNameBox:SetSize(340, 26); duplicateNameBox:SetPoint("TOPLEFT", 18, -52); duplicateNameBox:SetAutoFocus(false); duplicateNameBox:SetMaxLetters(24); UI.ThemeEditBox(duplicateNameBox)
			duplicateNameBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			local save = UI.CreateButton(duplicatePanel, "PrioCastDuplicateListSave")
			save:SetSize(112, 26); save:SetPoint("BOTTOMLEFT", 18, 14); save:SetText(L.UI_DUPLICATE)
			save:SetScript("OnClick", CreateDuplicateListAction(sourceName, duplicateNameBox, duplicatePanel))
			local cancel = UI.CreateButton(duplicatePanel, "PrioCastDuplicateListCancel")
			cancel:SetSize(88, 26); cancel:SetPoint("LEFT", save, "RIGHT", 10, 0); cancel:SetText(L.UI_CANCEL); cancel:SetScript("OnClick", HideFrameAction(duplicatePanel))
			local close = UI.CreateFlatCloseButton(duplicatePanel, "PrioCastDuplicateListClose"); close:SetScript("OnClick", HideFrameAction(duplicatePanel))
		end
		duplicatePanel.sourceName = sourceName
		duplicateNameBox:SetText(sourceName .. "_copy")
		duplicatePanel:ClearAllPoints(); duplicatePanel:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0); duplicatePanel:Show(); duplicateNameBox:SetFocus()
	end
	if testHooks then testHooks.openDuplicateList = function(name) OpenDuplicateListPrompt(name) end end
	local OpenMacroEditor = CreateListMacroEditor()
	if testHooks then testHooks.openMacroEditor = OpenMacroEditor end
	local deleteListPrompt
	local function OpenDeleteListPrompt(savedName)
		if not deleteListPrompt then
			deleteListPrompt = UI.CreateFrame("Frame", "PrioCastDeleteListPrompt", cfgFrame)
			deleteListPrompt:Hide(); deleteListPrompt:SetSize(390, 156); deleteListPrompt:SetFrameStrata("DIALOG")
			UI.StylePanel(deleteListPrompt, 1); RegisterModalFrame(deleteListPrompt); RegisterEscapeFrame("PrioCastDeleteListPrompt")
			local close = UI.CreateFlatCloseButton(deleteListPrompt, "PrioCastDeleteListPromptCloseButton")
			close:SetScript("OnClick", HideFrameAction(deleteListPrompt))
			local title = deleteListPrompt:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
			title:SetPoint("TOPLEFT", 16, -14); title:SetText(L.UI_DELETE_SAVED_ROTATION)
			UI.ThemeFont(title, 18, true); title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			deleteListPrompt.message = deleteListPrompt:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			deleteListPrompt.message:SetPoint("TOPLEFT", 16, -48); deleteListPrompt.message:SetWidth(356)
			deleteListPrompt.message:SetJustifyH("LEFT"); UI.ThemeFont(deleteListPrompt.message, 14, false)
			deleteListPrompt.message:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
			local confirm = UI.CreateButton(deleteListPrompt, "PrioCastDeleteListConfirmButton")
			confirm:SetSize(110, 24); confirm:SetPoint("BOTTOMRIGHT", deleteListPrompt, "BOTTOMRIGHT", -16, 14); confirm:SetText(L.UI_DELETE); confirm._pcDanger = true
			if confirm.SetBackdropColor then confirm:SetBackdropColor(THEME.danger[1], THEME.danger[2], THEME.danger[3], THEME.alpha.opaque) end
			if confirm.SetBackdropBorderColor then confirm:SetBackdropBorderColor(THEME.danger[1], THEME.danger[2], THEME.danger[3], THEME.alpha.opaque) end
			local cancel = UI.CreateButton(deleteListPrompt, "PrioCastDeleteListCancelButton")
			cancel:SetSize(100, 24); cancel:SetPoint("RIGHT", confirm, "LEFT", -8, 0); cancel:SetText(L.UI_CANCEL)
			cancel:SetScript("OnClick", HideFrameAction(deleteListPrompt))
			confirm:SetScript("OnClick", CreateConfirmDeleteListAction(deleteListPrompt))
		end
		deleteListPrompt.listName = savedName
		deleteListPrompt.message:SetText(PrioCastLocalise("UI_LIST_DELETE_DIALOG", { name = savedName }))
		deleteListPrompt:ClearAllPoints(); deleteListPrompt:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0)
		deleteListPrompt:Show()
	end
	local clearActivePrompt
	local function OpenClearActivePrompt()
		if not clearActivePrompt then
			clearActivePrompt = UI.CreateFrame("Frame", "PrioCastClearActiveRotationPrompt", cfgFrame)
			clearActivePrompt:Hide(); clearActivePrompt:SetSize(410, 166); clearActivePrompt:SetFrameStrata("DIALOG")
			UI.StylePanel(clearActivePrompt, 1); RegisterModalFrame(clearActivePrompt); RegisterEscapeFrame("PrioCastClearActiveRotationPrompt")
			local close = UI.CreateFlatCloseButton(clearActivePrompt, "PrioCastClearActiveRotationCloseButton")
			close:SetScript("OnClick", HideFrameAction(clearActivePrompt))
			local title = clearActivePrompt:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
			title:SetPoint("TOPLEFT", 16, -14); title:SetText(L.UI_CLEAR_ACTIVE_ROTATION_TITLE)
			UI.ThemeFont(title, 18, true); title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			clearActivePrompt.message = clearActivePrompt:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			clearActivePrompt.message:SetPoint("TOPLEFT", 16, -48); clearActivePrompt.message:SetWidth(374)
			clearActivePrompt.message:SetJustifyH("LEFT"); UI.ThemeFont(clearActivePrompt.message, 14, false)
			clearActivePrompt.message:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
			local confirm = UI.CreateButton(clearActivePrompt, "PrioCastClearActiveRotationConfirmButton")
			confirm:SetSize(120, 24); confirm:SetPoint("BOTTOMRIGHT", clearActivePrompt, "BOTTOMRIGHT", -16, 14)
			confirm:SetText(L.UI_CLEAR_ACTIVE_ROTATION); confirm._pcDanger = true
			if confirm.SetBackdropColor then confirm:SetBackdropColor(THEME.danger[1], THEME.danger[2], THEME.danger[3], THEME.alpha.opaque) end
			if confirm.SetBackdropBorderColor then confirm:SetBackdropBorderColor(THEME.danger[1], THEME.danger[2], THEME.danger[3], THEME.alpha.opaque) end
			local cancel = UI.CreateButton(clearActivePrompt, "PrioCastClearActiveRotationCancelButton")
			cancel:SetSize(100, 24); cancel:SetPoint("RIGHT", confirm, "LEFT", -8, 0); cancel:SetText(L.UI_CANCEL)
			cancel:SetScript("OnClick", HideFrameAction(clearActivePrompt))
			confirm:SetScript("OnClick", CreateClearActiveRotationAction(clearActivePrompt))
		end
		clearActivePrompt.message:SetText(L.UI_CLEAR_ACTIVE_ROTATION_PROMPT)
		clearActivePrompt:ClearAllPoints(); clearActivePrompt:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0)
		clearActivePrompt:Show()
	end
	local clearActiveButton = UI.CreateButton(listPage, "PrioCastClearActiveRotationButton")
	clearActiveButton:SetSize(72, 24); clearActiveButton:SetPoint("TOPRIGHT", listPage, "TOPRIGHT", -18, -10)
	clearActiveButton:SetText(L.UI_CLEAR_ACTIVE_ROTATION)
	clearActiveButton:SetScript("OnClick", OpenClearActivePrompt)
	function RefreshClearActiveRotationButton()
		if not clearActiveButton then return end
		local fontString = clearActiveButton.GetFontString and clearActiveButton:GetFontString()
		if ServerHasRotation() then
			if clearActiveButton.Enable then clearActiveButton:Enable() end
			if fontString and fontString.SetTextColor then fontString:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3]) end
			UI.SetTooltip(clearActiveButton, L.UI_CLEAR_ACTIVE_ROTATION, L.UI_CLEAR_ACTIVE_ROTATION_PROMPT)
		else
			if clearActiveButton.Disable then clearActiveButton:Disable() end
			if fontString and fontString.SetTextColor then fontString:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3]) end
			UI.SetTooltip(clearActiveButton, L.UI_CLEAR_ACTIVE_ROTATION, L.UI_CLEAR_ACTIVE_ROTATION_DISABLED)
		end
	end
	RefreshClearActiveRotationButton()
	if testHooks then
		testHooks.clearActiveRotationButton = clearActiveButton
		testHooks.refreshClearActiveRotationButton = RefreshClearActiveRotationButton
		testHooks.openClearActiveRotationPrompt = OpenClearActivePrompt
	end

	local function buildLists()
		local savedLists = GetSavedListViewModels()
		local listWidth = (listScroll.GetWidth and listScroll:GetWidth()) or 820
		listRowsContainer:SetWidth(math.max(540, listWidth - 6))
		for _, old in ipairs(listRows) do old:Hide() end
		wipe(listRows)
		local sorted = savedLists
		listIntro:SetText(PrioCastLocalise("UI_SAVED_ROTATIONS_COUNT", { count = ThemeColourMarkup("white", #sorted) }))
		listIntro:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
		if #sorted == 0 then
			local empty = listRowsContainer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			empty:SetPoint("TOPLEFT", 8, -12); empty:SetText(L.UI_NO_SAVED_LISTS_YET_USE_SAVE)
			listRows[1] = empty
		else
			for i, viewModel in ipairs(sorted) do
				local savedName = viewModel.name
				local meta = viewModel.data
				local savedText = viewModel.rotation
				local savedRows = viewModel.rows
				local card = UI.CreateFrame("Frame", nil, listRowsContainer)
				local cardWidth = math.max(540, listWidth - 12)
				card:SetSize(cardWidth, 42); card:SetPoint("TOPLEFT", 4, -(i - 1) * 46); UI.StylePanel(card, 0.22); card._pcListName = savedName
				local serverRuleWarning = GetSavedListServerRuleWarning(savedName)
				local savedRowsForFocus = type(savedRows) == "table" and savedRows or {}
				local invalidConditionWarning = AnalyseInvalidConditionRows(savedRowsForFocus)
				local missingFocus = not FocusUnitAvailable() and RotationReferencesFocus(savedRowsForFocus)
				-- Precedence matters: red (invalid) beats purple (missing focus) beats
				-- orange (unlearnt spell, missing item, server rule). The list border
				-- shows the most severe reason the list will not behave as written.
				local unlearnt = AnalyseUnlearntRows(savedRowsForFocus)
				local missingItems = AnalyseMissingItemRows(savedRowsForFocus).any
				SetInvalidConditionBorder(card, invalidConditionWarning.any)
				SetFocusWarningBorder(card, missingFocus)
				SetServerRuleWarningBorder(card, serverRuleWarning.any or unlearnt or missingItems)
				local icon = card:CreateTexture(nil, "ARTWORK")
				local displayIcon = GetSavedListDisplayIcon(meta)
				icon:SetTexture(displayIcon); icon:SetSize(26, 26); icon:SetPoint("LEFT", 8, 0)
				if icon.SetTexCoord then icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
				local label = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
				label:SetPoint("LEFT", icon, "RIGHT", 8, 0)
				label:SetWidth(math.max(28, cardWidth - 426)); label:SetJustifyH("LEFT"); if label.SetWordWrap then label:SetWordWrap(false) end; UI.ThemeFont(label, 15, true)
				label:SetTextColor(THEME.text[1], THEME.text[2], THEME.text[3])
				local displayName = viewModel.rankOutdated and (savedName .. " " .. ThemeColourMarkup("warningOrange", L.UI_LIST_NEEDS_SYNC_MARKER)) or savedName
				label:SetText(viewModel.active and PrioCastLocalise("UI_ACTIVE_SAVED_LIST_LABEL", {
					name = displayName, active = ThemeColourMarkup("success", L.UI_ACTIVE_LABEL),
				}) or displayName)
				if viewModel.rankOutdated then label:SetTextColor(THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3]) end
				card._pcLabel, card._pcIcon, card._pcRotation = label, icon, savedText

				local hover = UI.CreateButton(card, nil, nil, false)
				-- Tooltip hit area spans the list icon/name space but stops just before Edit.
				-- End at the left edge of Edit; the transparent tooltip hitbox must never cover action buttons.
				hover:SetSize(math.max(1, cardWidth - 382), 30); hover:SetPoint("LEFT", card, "LEFT", 0, 0)
				hover:SetScript("OnEnter", CreateSavedListTooltipAction(savedName, savedText, savedRows)); hover:SetScript("OnLeave", HideGameTooltipAction)
				card._pcHover = hover
			local listActionWidth, listActionHeight, listActionGap = 82, 23, 4
			local function btn(text, callback, right)
				local b = UI.CreateButton(card, nil)
				b:SetSize(listActionWidth, listActionHeight); b:SetPoint("RIGHT", card, "RIGHT", -right, 0)
				b:SetText(text); b:SetScript("OnClick", callback)
				return b
			end
			local right = 8
			local del = btn("", CreateOpenListViewAction(OpenDeleteListPrompt, savedName), right)
			del:SetSize(24, 23)
			AddTrashCanIcon(del); card._pcDeleteButton = del
			UI.SetTooltip(del, L.UI_DELETE_SAVED_LIST, L.UI_OPEN_A_CONFIRMATION_DIALOGUE_TO_REMOVE)
			right = right + 24 + listActionGap
			local duplicate = btn(L.UI_DUPLICATE, CreateOpenListViewAction(OpenDuplicateListPrompt, savedName), right)
			card._pcDuplicateButton = duplicate; UI.SetTooltip(duplicate, L.UI_DUPLICATE_LIST, L.UI_COPY_THIS_ROTATION_AND_ITS_MACRO)
			right = right + listActionWidth + listActionGap
			card._pcMacroButton = btn(L.UI_MACRO, CreateOpenListViewAction(OpenMacroEditor, savedName), right)
			right = right + listActionWidth + listActionGap
			local sync = btn(L.UI_SYNC, CreateSyncSavedListAction(savedName, savedText, savedRows), right)
			card._pcSyncButton = sync
			local triggerKnown = IsTriggerSpellKnown()
			UI.SetThemeButtonActive(sync, triggerKnown)
			if triggerKnown then
				if sync.Enable then sync:Enable() end
				UI.SetTooltip(sync, L.UI_SYNC, L.UI_UPLOAD_THIS_SAVED_LIST_TO_THE)
			else
				if sync.Disable then sync:Disable() end
				UI.SetTooltip(sync, L.UI_SYNC, L.UI_TRIGGER_SPELL_REQUIRED_FOR_SYNC)
			end
			right = right + listActionWidth + listActionGap
			card._pcEditButton = btn(L.UI_EDIT, CreateEditSavedListAction(savedName, savedText, savedRows), right)
				listRows[#listRows + 1] = card
			end
		end
		local contentHeight = #sorted == 0 and 56 or #sorted * 46
		listRowsContainer:SetHeight(contentHeight)
		UpdateScrollBarVisibility(listScroll)
		local listScrollBar = _G.PrioCastListsScrollScrollBar
		if listScrollBar then
			local viewportHeight = (listScroll.GetHeight and listScroll:GetHeight()) or 0
			if contentHeight > viewportHeight + 1 then listScrollBar:Show() else listScrollBar:Hide() end
		end
	end
	UpdateListPanel = buildLists

	return listRowsContainer, listScroll
end
