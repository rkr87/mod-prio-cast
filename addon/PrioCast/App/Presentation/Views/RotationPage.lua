-- Presentation view for rotation rows, conditions and targets.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local addRowControl
function RefreshServerRowLimitPresentation()
	if addRowControl and addRowControl._pcUpdateServerLimit then addRowControl:_pcUpdateServerLimit() end
end

function BuildRotationPage(rotationPage)
	-- Rotation form: exactly three user-facing columns, one initial row, order = priority.
	local conditionSuggestionView = UI.CreateConditionAutocompleteView(cfgFrame)
	local conditionAutocomplete = CreateConditionSuggestionController(conditionSuggestionView)
	local npoLabel = rotationPage:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	npoLabel:SetPoint("TOPLEFT", 14, -12); npoLabel:SetText(L.UI_NO_POWER_POLICY); UI.ThemeFont(npoLabel, 15, true)
	npoLabel:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
	local npoButton = UI.CreateButton(rotationPage, "PrioCastNPOButton")
	npoButton:SetSize(150, 24); npoButton:SetPoint("LEFT", npoLabel, "RIGHT", 14, 0)
	UI.SetTooltip(npoButton, L.UI_NO_POWER_POLICY, NPO_HELP)
	local function RefreshNPO() npoButton:SetText(FormatNPOButtonLabel(GetRotationNoPowerMode())) end
	if testHooks then testHooks.getNPOMode = GetRotationNoPowerMode end
	npoButton:SetScript("OnClick", CreateCycleNoPowerAction(npoButton))
	RefreshNPO()
	-- Spell button/label share this width so a name never wraps; overlong names
	-- are truncated by the label instead of spilling onto a second line.
	local SPELL_COLUMN_WIDTH = 210
	local columns = UI.CreateFrame("Frame", nil, rotationPage); columns:SetPoint("TOPLEFT", 14, -38); columns:SetSize(830, 24)
	local spellHeader = columns:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	spellHeader:SetPoint("LEFT", 52, 0); spellHeader:SetText(L.UI_SPELL_COLUMN_HEADER); spellHeader:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
	local conditionHeader = columns:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	conditionHeader:SetPoint("LEFT", 74 + SPELL_COLUMN_WIDTH + 5, 0); conditionHeader:SetText(L.UI_CONDITIONS_COLUMN_HEADER); conditionHeader:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
	local targetHeader = columns:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	targetHeader:SetPoint("LEFT", 707, 0); targetHeader:SetText(L.UI_TARGET_COLUMN_HEADER); targetHeader:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
	formScroll = UI.CreateScrollFrame(rotationPage, "PrioCastRotationScroll", 42)
	formScroll:SetPoint("TOPLEFT", 10, -64); formScroll:SetPoint("BOTTOMRIGHT", -14, 58)
	formContent = UI.CreateFrame("Frame", nil, formScroll); formContent:SetSize(820, 1); UI.SetScrollChild(formScroll, formContent, 42)
	local dragIndicator = UI.CreateFrame("Frame", "PrioCastDropIndicator", formContent)
	dragIndicator:SetHeight(2); dragIndicator:SetFrameStrata("HIGH")
	local indicatorTexture = dragIndicator:CreateTexture(nil, "OVERLAY")
	indicatorTexture:SetTexture("Interface\\Buttons\\WHITE8x8"); indicatorTexture:SetVertexColor(THEME.accent[1], THEME.accent[2], THEME.accent[3], THEME.alpha.opaque)
	indicatorTexture:SetAllPoints(dragIndicator); dragIndicator:Hide()

	local function AddTrashCanIcon(button)
		button._pcDanger = true
		local pieces = {}
		local function segment(width, height, x, y)
			local tex = button:CreateTexture(nil, "OVERLAY")
			tex:SetTexture("Interface\\Buttons\\WHITE8x8"); tex:SetVertexColor(THEME.blockedEdge[1], THEME.blockedEdge[2], THEME.blockedEdge[3], THEME.alpha.opaque)
			tex:SetSize(width, height); tex:SetPoint("CENTER", button, "CENTER", x, y); pieces[#pieces + 1] = tex
		end
		local function TintTrash(colour)
			for _, tex in ipairs(pieces) do tex:SetVertexColor(colour[1], colour[2], colour[3], THEME.alpha.opaque) end
		end
		local function SetTrashHovered(hovered)
			TintTrash(hovered and THEME.white or THEME.danger)
			if button.SetBackdropColor then
				local fill = hovered and THEME.dangerHover or THEME.blockedFill
				button:SetBackdropColor(fill[1], fill[2], fill[3], THEME.alpha.opaque)
			end
			if button.SetBackdropBorderColor then
				local edge = hovered and THEME.dangerHover or THEME.blockedEdge
				button:SetBackdropBorderColor(edge[1], edge[2], edge[3], THEME.alpha.opaque)
			end
		end
		segment(10, 2, 0, 6); segment(5, 2, 0, 3)
		segment(2, 9, -3, -2); segment(2, 9, 3, -2); segment(8, 2, 0, -7)
		SetTrashHovered(false)
		button:SetScript("OnEnter", function() SetTrashHovered(true) end)
		button:SetScript("OnLeave", function()
			SetTrashHovered(false)
			HideGameTooltipAction()
		end)
	end
	local ResizeRotationLayout
	local function GetRotationRowWidths()
		local available = (formScroll and formScroll.GetWidth and formScroll:GetWidth()) or 830
		available = math.min(available, ((cfgFrame.GetWidth and cfgFrame:GetWidth()) or 900) - 52)
		available = math.max(580, available)
		-- The spell column must fit a long item name on one line ("Super Healing
		-- Potion"), so it keeps a fixed generous width and conditions take the rest.
		local rowWidth = math.max(560, available - 6)
		return rowWidth, math.max(120, rowWidth - SPELL_COLUMN_WIDTH - 208), available
	end
	local function RebuildRows()
		for _, old in ipairs(rowWidgets) do old:Hide() end
		wipe(rowWidgets)
		local rowWidth, conditionWidth = GetRotationRowWidths()
		local rows = GetRotationRowsViewModel()
		for i, data in ipairs(rows) do
			local rowIndex, rowData = i, data
			local row = UI.CreateFrame("Frame", nil, formContent)
			row:SetSize(rowWidth, 28); row:SetPoint("TOPLEFT", formContent, "TOPLEFT", 4, -(rowIndex - 1) * 32)
			UI.StylePanel(row, i % 2 == 0 and 0.24 or 0.12)
			local number = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			number:SetWidth(16); number:SetJustifyH("RIGHT"); number:SetPoint("LEFT", 2, 0); number:SetText(tostring(rowIndex)); number:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			local handle = UI.CreateButton(row, nil, nil, false)
			UI.ThemeButton(handle, false)
			handle:RegisterForDrag("LeftButton"); handle:SetSize(22, 22); handle:SetPoint("LEFT", 26, 0)
			local gripLines = {}
			local function SetGripHover(isHovered)
				local colour = isHovered and THEME.white or THEME.accent
				local alpha = isHovered and THEME.alpha.opaque or THEME.alpha.drag
				for _, gripLine in ipairs(gripLines) do gripLine:SetVertexColor(colour[1], colour[2], colour[3], alpha) end
			end
			for _, yOffset in ipairs({ -4, 0, 4 }) do
				local gripLine = handle:CreateTexture(nil, "OVERLAY")
				gripLine:SetTexture("Interface\\Buttons\\WHITE8x8"); gripLine:SetSize(10, 2); gripLine:SetPoint("CENTER", handle, "CENTER", 0, yOffset)
				gripLines[#gripLines + 1] = gripLine
			end
			SetGripHover(false)
			handle._pcGripLines = gripLines
			handle:HookScript("OnEnter", function() SetGripHover(true) end)
			handle:HookScript("OnLeave", function() SetGripHover(false) end)
			handle.dragFrom = rowIndex; row._pcHandle = handle
			BindRotationReorderActions(handle, row, rowIndex, dragIndicator, formContent, RebuildRows)
			UI.SetTooltip(handle, L.UI_PRIORITY_ORDER, L.UI_DRAG_THIS_HANDLE_UP_OR_DOWN)
			local enabledButton = UI.CreateButton(row, "PrioCastRowEnabled" .. rowIndex, nil, false)
			enabledButton:SetSize(18, 18); enabledButton:SetPoint("LEFT", row, "LEFT", 52, 0); UI.ThemeButton(enabledButton, false)
			local enabledFill = enabledButton:CreateTexture(nil, "ARTWORK")
			enabledFill:SetTexture("Interface\\Buttons\\WHITE8x8"); enabledFill:SetSize(12, 12); enabledFill:SetPoint("CENTER")
			local function RefreshEnabledVisual()
				local serverWarning = GetServerDisabledRuleWarning(rowData)
				local savedEnabled = rowData.enabled ~= false
				local hasSpell = TrimText(rowData.spell or "") ~= ""
				local known = hasSpell and RowIsUsable(rowData.spell)
				local missingItem = hasSpell and IsItemRowMissingItem(rowData.spell)
				local missingFocus = savedEnabled and RowReferencesFocus(rowData) and not FocusUnitAvailable()
				local enabled = savedEnabled and known and not serverWarning.any and not missingFocus
				if (serverWarning.any or missingItem) and savedEnabled then
					enabledFill:SetVertexColor(THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], THEME.alpha.opaque)
				elseif hasSpell and not known and not missingItem then
					-- An unlearnt spell cannot be enabled at all, so the tick stays grey
					-- and clicks are refused, exactly as before items existed.
					enabledFill:SetVertexColor(THEME.disabled[1], THEME.disabled[2], THEME.disabled[3], THEME.alpha.opaque)
				elseif missingFocus then
					enabledFill:SetVertexColor(THEME.focusPurple[1], THEME.focusPurple[2], THEME.focusPurple[3], THEME.alpha.opaque)
				elseif enabled then enabledFill:SetVertexColor(THEME.white[1], THEME.white[2], THEME.white[3], THEME.alpha.opaque)
				else enabledFill:SetVertexColor(THEME.disabled[1], THEME.disabled[2], THEME.disabled[3], THEME.alpha.opaque) end
				if serverWarning.any and savedEnabled then
					UI.SetTooltip(enabledButton, L.UI_ROW_DISABLED_BY_SERVER, L.UI_ROW_DISABLED_BY_SERVER_HINT)
				elseif missingFocus then
					UI.SetTooltip(enabledButton, L.UI_ROW_DISABLED_BY_FOCUS, L.UI_FOCUS_ROW_DISABLED)
				elseif hasSpell and not known then
					UI.SetTooltip(enabledButton, L.UI_SPELL_NOT_LEARNED, L.UI_THIS_SPELL_REMAINS_SAVED_LOCALLY_BUT)
				elseif savedEnabled then
					UI.SetTooltip(enabledButton, L.UI_ROTATION_ROW_ENABLED, L.UI_ROW_CLICK_TO_DISABLE)
				else
					UI.SetTooltip(enabledButton, L.UI_ROTATION_ROW_DISABLED, L.UI_ROW_CLICK_TO_ENABLE)
				end
			end
			enabledButton:SetScript("OnClick", CreateToggleRotationRowAction(rowIndex, RebuildRows))
			row._pcEnabledButton = enabledButton; row._pcRefreshEnabledVisual = RefreshEnabledVisual; RefreshEnabledVisual()
			local spell = UI.CreateButton(row, "PrioCastSpellButton" .. rowIndex)
			UI.ThemeButton(spell, false); UI.AddHoverBorder(spell)
			spell:SetSize(SPELL_COLUMN_WIDTH, 23); spell:SetPoint("LEFT", row, "LEFT", 74, 0)
			spell:SetText(rowData.spell ~= "" and SpellRowLabel(rowData.spell) or L.UI_SPELL_BUTTON_PLACEHOLDER)
			if spell.CreateTexture then
				local tex = spell:CreateTexture(nil, "ARTWORK")
				tex:SetSize(16, 16); tex:SetPoint("LEFT", spell, "LEFT", 4, 0)
				if tex.SetTexCoord then tex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
				tex:SetTexture(SpellDisplayIcon(rowData.spell))
				spell._pcIcon = tex
				local label = spell.GetFontString and spell:GetFontString()
				if label then
					label:ClearAllPoints(); label:SetPoint("LEFT", spell, "LEFT", 23, 0)
					label:SetWidth(SPELL_COLUMN_WIDTH - 28)
					-- One line only: no wrapping, and the tail is cut off rather than
					-- pushing the row taller.
					if label.SetWordWrap then label:SetWordWrap(false) end
					if label.SetNonSpaceWrap then label:SetNonSpaceWrap(false) end
					if label.SetMaxLines then label:SetMaxLines(1) end
					if label.SetJustifyH then label:SetJustifyH("LEFT") end
				end
			end
			spell:SetScript("OnClick", CreateOpenSpellPickerAction(spell, rowIndex))
			local showSpellTooltip = CreateSpellButtonTooltipAction(rowData.spell)
			spell:SetScript("OnEnter", function(self)
				local fill, edge = THEME.accentHover, THEME.accentHover
				if self.SetBackdropColor then self:SetBackdropColor(fill[1], fill[2], fill[3], THEME.alpha.opaque) end
				if self.SetBackdropBorderColor then self:SetBackdropBorderColor(edge[1], edge[2], edge[3], THEME.alpha.opaque) end
				if self._pcHoverOverlay then self._pcHoverOverlay:Show() end
				for _, piece in ipairs(self._pcHoverBorder or {}) do piece:Show() end
				showSpellTooltip(self)
			end)
			spell:SetScript("OnLeave", function(self)
				if self.SetBackdropColor then self:SetBackdropColor(THEME.bg2[1], THEME.bg2[2], THEME.bg2[3], THEME.alpha.opaque) end
				-- Restore in the same precedence the border setters use, or a red
				-- invalid border is replaced on mouse-out. Purple outranks orange: a
				-- missing focus stops the row working, a warning only annotates it.
				local border = self._pcInvalidConditionBorder or self._pcFocusWarningBorder
					or self._pcWarningBorder or THEME.border
				if self.SetBackdropBorderColor then self:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or THEME.alpha.opaque) end
				if self._pcHoverOverlay then self._pcHoverOverlay:Hide() end
				for _, piece in ipairs(self._pcHoverBorder or {}) do piece:Hide() end
				HideGameTooltipAction()
			end)
			row._pcSpellButton = spell
			local cond = UI.CreateFrame("EditBox", "PrioCastCondition" .. rowIndex, row)
			cond:SetSize(conditionWidth, 22); cond:SetPoint("LEFT", spell, "RIGHT", 5, 0); cond:SetAutoFocus(false); row._pcCondition = cond; row._pcNumber = number
			cond:SetFontObject(ChatFontNormal); UI.ThemeFont(cond, 14, true); cond:SetMaxLetters(300); cond:SetText(rowData.conditions or "")
			cond._pcOnConditionChanged = CreateConditionChangeHandler(rowIndex)
			conditionAutocomplete:Attach(cond)
			SetConditionTooltip(cond, function()
				local rowData = GetRotationRowViewModel(rowIndex)
				return GetServerDisabledRuleWarning(rowData), GetInvalidConditionWarning(rowData)
			end); UI.AddHoverBorder(cond)
			local target = UI.CreateButton(row, "PrioCastTargetButton" .. rowIndex)
			target:SetSize(96, 23); target:SetPoint("LEFT", cond, "RIGHT", 5, 0)
			target:SetText(TargetLabel(rowData.target)); row._pcTargetButton = target
			target:SetScript("OnClick", CreateOpenTargetPickerAction(target, rowIndex))
			UI.SetTooltip(target, L.UI_TARGET_OVERRIDE, TARGET_HELP)
			local remove = UI.CreateButton(row, nil, nil, false)
			UI.ThemeButton(remove, false)
			remove:SetSize(24, 23); remove:SetPoint("LEFT", target, "RIGHT", 4, 0); row._pcDelete = remove
			AddTrashCanIcon(remove)
			UI.SetTooltip(remove, L.UI_DELETE_PRIORITY_ROW, L.UI_REMOVE_THIS_ROW_FROM_THE_ROTATION)
			remove:SetScript("OnClick", CreateDeleteRotationRowAction(rowIndex, RebuildRows))
			rowWidgets[#rowWidgets + 1] = row
		end
		if ResizeRotationLayout then ResizeRotationLayout() end
		if RefreshRotationServerRuleHighlights then RefreshRotationServerRuleHighlights() end
		RefreshServerRowLimitPresentation()
	end
	ResizeRotationLayout = function()
		local rowWidth, conditionWidth, available = GetRotationRowWidths()
		formContent:SetWidth(math.max(560, available))
		formContent:SetHeight(math.max(28, (GetRotationRowCount() - 1) * 32 + 28))
		columns:SetWidth(rowWidth)
		targetHeader:ClearAllPoints(); targetHeader:SetPoint("LEFT", 74 + SPELL_COLUMN_WIDTH + conditionWidth + 10, 0)
		for _, row in ipairs(rowWidgets) do
			row:SetWidth(rowWidth)
			if row._pcCondition then row._pcCondition:SetWidth(conditionWidth) end
		end
		dragIndicator:SetWidth(rowWidth - 4)
		UpdateScrollBarVisibility(formScroll)
	end
	RefreshRotationServerRuleHighlights = function()
		local rows = GetRotationRowsViewModel()
		for index, row in ipairs(rowWidgets) do
			local rowData = rows[index]
			local warning = GetServerDisabledRuleWarning(rowData)
			local invalid = GetInvalidConditionWarning(rowData)
			-- A missing focus breaks the row whatever else is wrong with it, so this
			-- must not be gated on the row being enabled: an unlearnt spell forces the
			-- row disabled, and hiding the purple behind the orange told the player
			-- there was nothing else to fix.
			local missingFocus = rowData and RowReferencesFocus(rowData) and not FocusUnitAvailable()
			if row._pcRefreshEnabledVisual then row._pcRefreshEnabledVisual() end
			local conditionUsesFocus = ConditionReferencesFocus and ConditionReferencesFocus(rowData and rowData.conditions)
			local targetUsesFocus = TrimLowerText(rowData and rowData.target or "") == "focus"
			SetInvalidConditionBorder(row._pcCondition, invalid.any)
			SetServerRuleWarningBorder(row._pcCondition, #warning.conditions > 0 or warning.conditionTarget)
			-- Purple wins over orange: a missing focus stops the row working, while
			-- an unlearnt spell or server rule only annotates it.
			SetFocusWarningBorder(row._pcCondition, missingFocus and conditionUsesFocus)
			SetServerRuleWarningBorder(row._pcTargetButton, warning.target)
			SetFocusWarningBorder(row._pcTargetButton, missingFocus and targetUsesFocus)
			local spellText = rowData and TrimText(rowData.spell or "") or ""
			-- Both "not learnt" and "item not carried" are warnings: the row is kept
			-- and synced either way, so both read orange. Red is reserved for
			-- invalid conditions, which do block a sync.
			local missingItem = spellText ~= "" and IsItemRowMissingItem(spellText)
			local unlearnt = spellText ~= "" and not IsSpellKnown(spellText) and not missingItem
			SetInvalidConditionBorder(row._pcSpellButton, false)
			SetServerRuleWarningBorder(row._pcSpellButton, missingItem or unlearnt)
			if row._pcTargetButton then
				local body = TARGET_HELP
				if targetUsesFocus and missingFocus and not warning.focusDisabled then body = body .. "\n" .. ThemeColourMarkup("focusPurple", L.UI_CONDITION_FOCUS_MISSING_NOTE) end
				if warning.target then body = body .. "\n" .. ThemeColourMarkup("warningOrange", L.UI_SERVER_DISABLED_TARGET_TOOLTIP) end
				UI.SetTooltip(row._pcTargetButton, L.UI_TARGET_OVERRIDE, body)
			end
		end
	end
	UpdateRotationRows = RebuildRows
	if testHooks then testHooks.refreshRotationRows = RebuildRows end
	RefreshRowSpellAvailability = CreateRefreshRowAvailabilityAction(RebuildRows)
	if testHooks then testHooks.getRowFrames = function() return rowWidgets end end
	local listTransferPanel, listTransferBox, listTransferScroll, listTransferContent
	local function OpenListTransfer(importMode)
		if not listTransferPanel then
			listTransferPanel = UI.CreateFrame("Frame", "PrioCastListTransferPanel", cfgFrame)
			listTransferPanel:SetSize(720, 500); listTransferPanel:SetFrameStrata("DIALOG"); listTransferPanel:EnableMouse(true); UI.StylePanel(listTransferPanel, 1)
			if listTransferPanel.SetClipsChildren then listTransferPanel:SetClipsChildren(true) end
			RegisterModalFrame(listTransferPanel); RegisterEscapeFrame("PrioCastListTransferPanel")
			local heading = listTransferPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
			heading:SetPoint("TOPLEFT", 18, -16); UI.ThemeFont(heading, 19, true); heading:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3]); listTransferPanel.heading = heading
			local help = listTransferPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			help:SetPoint("TOPLEFT", 18, -45); help:SetWidth(660); help:SetJustifyH("LEFT"); UI.ThemeFont(help, 12, false)
			help:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3]); listTransferPanel.help = help
			listTransferScroll = UI.CreateScrollFrame(listTransferPanel, "PrioCastListTransferScroll", 28)
			listTransferScroll:SetPoint("TOPLEFT", 18, -76); listTransferScroll:SetPoint("BOTTOMRIGHT", -30, 64)
			if listTransferScroll.SetClipsChildren then listTransferScroll:SetClipsChildren(true) end

			listTransferContent = UI.CreateFrame("Frame", "PrioCastListTransferContent", listTransferScroll)
			listTransferContent:SetSize(650, 350); UI.SetScrollChild(listTransferScroll, listTransferContent, 28)
			listTransferBox = UI.CreateFrame("EditBox", "PrioCastListTransferText", listTransferContent)
			listTransferBox:SetSize(650, 350); listTransferBox:SetPoint("TOPLEFT", 0, 0); listTransferBox:SetAutoFocus(false); listTransferBox:SetMultiLine(true); listTransferBox:SetMaxLetters(6000); UI.ThemeEditBox(listTransferBox); listTransferBox:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
			listTransferBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			listTransferPanel.status = listTransferPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			listTransferPanel.status:SetPoint("BOTTOMLEFT", 18, 48); listTransferPanel.status:SetWidth(550); listTransferPanel.status:SetJustifyH("LEFT"); UI.ThemeFont(listTransferPanel.status, 12, false)
			local close = UI.CreateFlatCloseButton(listTransferPanel, "PrioCastListTransferCloseButton"); close:SetScript("OnClick", HideFrameAction(listTransferPanel))
			listTransferPanel.apply = UI.CreateButton(listTransferPanel, "PrioCastListTransferApply")
			listTransferPanel.apply:SetSize(128, 26); listTransferPanel.apply:SetPoint("BOTTOMRIGHT", -18, 14)
			local function UpdateTransferChild()
				local w, h = listTransferPanel:GetWidth(), listTransferPanel:GetHeight()
				local boxWidth, boxHeight = math.max(300, w - 66), math.max(160, h - 150)
				listTransferScroll:SetWidth(boxWidth + 12); listTransferScroll:SetHeight(boxHeight)
				listTransferContent:SetWidth(boxWidth); listTransferBox:SetWidth(boxWidth)
				local text = listTransferBox:GetText() or ""
				local contentLines = 1; for _ in text:gmatch("\n") do contentLines = contentLines + 1 end
				local wrapped = math.ceil(#text / math.max(1, math.floor(boxWidth / 7)))
				local needed = math.max(boxHeight, contentLines * 18, wrapped * 18)
				listTransferContent:SetHeight(needed); listTransferBox:SetHeight(needed)
				help:SetWidth(math.max(260, w - 60)); listTransferPanel.status:SetWidth(math.max(260, w - 170))
			end
			listTransferPanel:SetScript("OnSizeChanged", UpdateTransferChild)
			listTransferBox:SetScript("OnTextChanged", UpdateTransferChild)
			listTransferPanel.apply:SetScript("OnClick", CreateImportValidatedRotationAction(listTransferBox, listTransferPanel, RebuildRows, RefreshNPO))
		end
		if importMode then
			listTransferPanel.heading:SetText(L.UI_IMPORT_ROTATION_LIST)
			listTransferPanel.help:SetText(L.UI_PASTE_EXPORTED_ROTATION)
			listTransferPanel.status:SetText(""); listTransferPanel.apply:Show(); listTransferPanel.apply:SetText(L.UI_VALIDATE_IMPORT)
			listTransferBox:SetText(""); listTransferBox:SetHeight(math.max(160, listTransferScroll:GetHeight() or 350)); listTransferContent:SetHeight(listTransferBox:GetHeight()); UI.SetScrollChild(listTransferScroll, listTransferContent, 28); listTransferBox:SetFocus()
		else
			listTransferPanel.heading:SetText(L.UI_EXPORT_ROTATION_LIST)
			listTransferPanel.help:SetText(L.UI_ROTATION_EXPORT_HELP)
			listTransferPanel.status:SetText(L.UI_SELECT_THE_TEXT_THEN_PRESS_CTRL); listTransferPanel.status:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3])
			listTransferPanel.apply:Hide(); listTransferBox:SetText(BuildRotationText()); listTransferBox:SetFocus(); listTransferBox:SetCursorPosition(0); listTransferBox:HighlightText(0, 0)
		end
		local width = ClampNumber(((cfgFrame.GetWidth and cfgFrame:GetWidth()) or 900) - 100, 540, 760)
		local height = ClampNumber(((cfgFrame.GetHeight and cfgFrame:GetHeight()) or 620) - 80, 360, 560)
		listTransferPanel:SetSize(width, height)
		if listTransferPanel:GetScript("OnSizeChanged") then listTransferPanel:GetScript("OnSizeChanged")(listTransferPanel) end
		listTransferPanel:ClearAllPoints(); listTransferPanel:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0); listTransferPanel:Show()
	end
	if testHooks then testHooks.openListTransfer = OpenListTransfer; testHooks.listTransferBox = function() return listTransferBox end; testHooks.listTransferScroll = function() return listTransferScroll end end
	local addRow = UI.CreateButton(rotationPage, "PrioCastAddRowButton")
	addRowControl = addRow
	addRow:SetSize(72, 26); addRow:SetPoint("BOTTOMLEFT", rotationPage, "BOTTOMLEFT", 14, 16); addRow:SetText(L.UI_ADD_ROTATION_ROW_BUTTON)
	UI.ThemeButton(addRow, false)
	UI.SetTooltip(addRow, L.UI_ADD_PRIORITY_ROW, PrioCastLocalise("UI_SERVER_CAP_HELP", { limit = RotationEntryLimit() }))
	local addRowTooltipShield = UI.CreateFrame("Frame", "PrioCastAddRowLimitTooltip", rotationPage)
	if addRowTooltipShield.SetAllPoints then addRowTooltipShield:SetAllPoints(addRow) end
	if addRowTooltipShield.SetFrameLevel and addRow.GetFrameLevel then addRowTooltipShield:SetFrameLevel(addRow:GetFrameLevel() + 2) end
	addRowTooltipShield:EnableMouse(true); addRowTooltipShield:Hide()
	UI.SetTooltip(addRowTooltipShield, L.UI_ADD_PRIORITY_ROW, L.UI_SERVER_ROW_LIMIT_HAS_BEEN_REACHED)
	local function StyleAddRowLimitState()
		local capped = addRow._pcAtServerLimit
		local fill = capped and THEME.blockedFill or (addRow._pcHovered and THEME.accentHover or THEME.accent)
		local edge = capped and THEME.blockedEdge or (addRow._pcHovered and THEME.accentHover or THEME.accentEdge)
		if addRow.SetBackdropColor then addRow:SetBackdropColor(fill[1], fill[2], fill[3], fill[4] or THEME.alpha.opaque) end
		if addRow.SetBackdropBorderColor then addRow:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4] or THEME.alpha.opaque) end
		local fs = addRow.GetFontString and addRow:GetFontString()
		if fs and fs.SetTextColor then
			if capped then fs:SetTextColor(THEME.blockedText[1], THEME.blockedText[2], THEME.blockedText[3]) else fs:SetTextColor(THEME.serverLogText[1], THEME.serverLogText[2], THEME.serverLogText[3]) end
		end
	end
	if addRow.HookScript then
		addRow:HookScript("OnEnter", function() addRow._pcHovered = true; StyleAddRowLimitState() end)
		addRow:HookScript("OnLeave", function() addRow._pcHovered = false; StyleAddRowLimitState() end)
	end
	addRow._pcUpdateServerLimit = function()
		local limits = GetRotationLimitViewModel()
		local serverCapped, localCapped = limits.serverCapped, limits.localCapped
		local capped = serverCapped or localCapped
		addRow._pcAtServerLimit = serverCapped
		if capped and addRow.Disable then addRow:Disable() elseif not capped and addRow.Enable then addRow:Enable() end
		StyleAddRowLimitState()
		addRow._pcTooltipBody = localCapped and (PrioCastLocalise("UI_LOCAL_ROTATION_LIMIT", { limit = GetLocalRotationLimit() }))
			or (serverCapped and (PrioCastLocalise("UI_ROTATION_LIMIT_TOOLTIP", { limit = RotationEntryLimit() }))
			or (PrioCastLocalise("UI_ADD_ROW_HELP", { limit = RotationEntryLimit() })))
		addRowTooltipShield._pcTooltipBody = addRow._pcTooltipBody
		if capped then addRowTooltipShield:Show() else addRowTooltipShield:Hide() end
	end
	addRow._pcUpdateServerLimit()
	addRow:SetScript("OnClick", CreateAddRotationRowAction(addRow, RebuildRows, rowWidgets))
	local exportList = UI.CreateButton(rotationPage, "PrioCastExportListButton")
	exportList:SetSize(72, 26); exportList:SetText(L.UI_EXPORT)
	exportList:SetScript("OnClick", CreateExportRotationAction(OpenListTransfer))
	local importList = UI.CreateButton(rotationPage, "PrioCastImportListButton")
	importList:SetSize(72, 26); importList:SetText(L.UI_IMPORT)
	importList:SetScript("OnClick", CreateImportRotationAction(OpenListTransfer))
	local saveList = UI.CreateButton(rotationPage, "PrioCastSaveListButton")
	saveList:SetSize(72, 26); saveList:SetText(L.UI_SAVE); UI.SetThemeButtonActive(saveList, true)
	UI.SetTooltip(saveList, L.UI_SAVE_LIST, L.UI_SAVE_THE_CURRENT_ROTATION_AS_A)
	saveList:SetScript("OnClick", CreateSaveListAction())
	local clearList = UI.CreateButton(rotationPage, "PrioCastClearListButton")
	clearList:SetSize(72, 26); clearList:SetText(L.UI_CLEAR)
	if clearList.SetBackdropColor then clearList:SetBackdropColor(THEME.blockedFill[1], THEME.blockedFill[2], THEME.blockedFill[3], THEME.alpha.opaque) end
	if clearList.SetBackdropBorderColor then clearList:SetBackdropBorderColor(THEME.blockedEdge[1], THEME.blockedEdge[2], THEME.blockedEdge[3], THEME.alpha.opaque) end
	clearList._pcDanger = true
	UI.SetTooltip(clearList, L.UI_CLEAR_CURRENT_ROTATION, L.UI_REMOVES_ALL_ROWS_AND_CLEARS_THE)
	clearList:SetScript("OnClick", CreateClearRotationAction(conditionAutocomplete.Hide, RebuildRows, RefreshNPO))
	local function LayoutRotationFooter()
		local width = (rotationPage.GetWidth and rotationPage:GetWidth()) or 820
		local footer = { clearList, saveList, exportList, importList }
		local gap, buttonWidth = 5, 72
		local rightOffset = 14
		for index, button in ipairs(footer) do
			button:SetSize(buttonWidth, 26); button:ClearAllPoints()
			button:SetPoint("BOTTOMRIGHT", rotationPage, "BOTTOMRIGHT", -rightOffset, 16)
			rightOffset = rightOffset + buttonWidth + gap
		end
		formScroll:ClearAllPoints(); formScroll:SetPoint("TOPLEFT", rotationPage, "TOPLEFT", 10, -64)
		formScroll:SetPoint("BOTTOMRIGHT", rotationPage, "BOTTOMRIGHT", -14, width >= 540 and 54 or 86)
	end
	LayoutRotationFooter()
	if testHooks then
		testHooks.layoutRotationFooter = LayoutRotationFooter; testHooks.rotationPage = rotationPage
		testHooks.rotationFooterButtons = { addRow, exportList, importList, saveList, clearList }
		testHooks.clearRotationDraft = function() clearList:GetScript("OnClick")(clearList) end
	end


	return RefreshNPO, RebuildRows, LayoutRotationFooter, ResizeRotationLayout, AddTrashCanIcon
end
