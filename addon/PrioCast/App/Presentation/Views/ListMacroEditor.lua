-- Presentation view for saved-list macro settings.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

-- List-specific macro editing and icon selection live outside the list-row view.
function CreateListMacroEditor()
	local macroPanel, macroIconBox, macroSyncIconBox, macroPrefixBox, macroSuffixBox, macroSyncPrefixBox, macroSyncSuffixBox, macroCountLabel, syncMacroCountLabel
	local macroPrefixScroll, macroSuffixScroll, macroSyncPrefixScroll, macroSyncSuffixScroll
	local macroPrefixContent, macroSuffixContent, macroSyncPrefixContent, macroSyncSuffixContent
	local macroPrefixViewport, macroSuffixViewport, macroSyncPrefixViewport, macroSyncSuffixViewport
	local macroIconPickerTarget
	local editingMacroList
	local function UpdateAffixScroll(box, scroll, content)
		if not box or not scroll or not content then return end
		local text = box:GetText() or ""
		local lines = 1
		for _ in text:gmatch("\n") do lines = lines + 1 end
		local height = math.max(104, lines * 16 + 12)
		box:SetHeight(height); content:SetHeight(height)
		UpdateScrollBarVisibility(scroll)
	end
	local function UpdateMacroEditor()
		if not macroPanel then return end
		local prefix = macroPrefixBox:GetText() or ""
		local suffix = macroSuffixBox:GetText() or ""
		local syncPrefix = macroSyncPrefixBox:GetText() or ""
		local syncSuffix = macroSyncSuffixBox:GetText() or ""
		UpdateAffixScroll(macroPrefixBox, macroPrefixScroll, macroPrefixContent)
		UpdateAffixScroll(macroSuffixBox, macroSuffixScroll, macroSuffixContent)
		UpdateAffixScroll(macroSyncPrefixBox, macroSyncPrefixScroll, macroSyncPrefixContent)
		UpdateAffixScroll(macroSyncSuffixBox, macroSyncSuffixScroll, macroSyncSuffixContent)
		local count, budget = #prefix + #suffix, GetMacroEditorAffixBudget()
		macroCountLabel:SetText(PrioCastLocalise("UI_PREFIX_SUFFIX_CHARACTERS", { used = count, maximum = budget }))
		if count > budget then macroCountLabel:SetTextColor(THEME.error[1], THEME.error[2], THEME.error[3]) else macroCountLabel:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3]) end
		local syncCount, syncBudget = #syncPrefix + #syncSuffix, GetListSyncMacroAffixBudget(editingMacroList)
		syncMacroCountLabel:SetText(PrioCastLocalise("UI_PREFIX_SUFFIX_CHARACTERS", { used = syncCount, maximum = syncBudget }))
		if syncCount > syncBudget then syncMacroCountLabel:SetTextColor(THEME.error[1], THEME.error[2], THEME.error[3]) else syncMacroCountLabel:SetTextColor(THEME.muted[1], THEME.muted[2], THEME.muted[3]) end
		macroPanel.preview:SetTexture(MacroIcon(macroIconBox:GetText()))
		if macroPanel.syncPreview then macroPanel.syncPreview:SetTexture(MacroIcon(macroSyncIconBox:GetText())) end
	end
	local function OpenMacroEditor(savedName)
		if not macroPanel then
			macroPanel = UI.CreateFrame("Frame", "PrioCastListMacroPanel", cfgFrame)
			macroPanel:Hide(); RegisterModalFrame(macroPanel)
			macroPanel:SetSize(560, 560); macroPanel:SetFrameStrata("DIALOG"); macroPanel:EnableMouse(true); UI.StylePanel(macroPanel, 1)
			RegisterEscapeFrame("PrioCastListMacroPanel")
			local title = macroPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
			title:SetPoint("TOPLEFT", 18, -16); title:SetText(L.UI_LIST_MACRO_SETTINGS); UI.ThemeFont(title, 19, true); title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			macroPanel.listLabel = macroPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			macroPanel.listLabel:SetPoint("TOPLEFT", 18, -44); UI.ThemeFont(macroPanel.listLabel, 15, true); macroPanel.listLabel:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			macroPanel.preview = macroPanel:CreateTexture(nil, "ARTWORK")
			macroPanel.preview:SetSize(32, 32); macroPanel.preview:SetPoint("TOPLEFT", 18, -92)
		if macroPanel.preview.SetTexCoord then macroPanel.preview:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
			local iconLabel = macroPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			iconLabel:SetPoint("TOPLEFT", 18, -68); iconLabel:SetText(L.UI_ROTATION_MACRO_ICON); UI.ThemeFont(iconLabel, 14, true); iconLabel:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			macroIconBox = UI.CreateFrame("EditBox", "PrioCastMacroIconInput", macroPanel)
			macroIconBox:SetSize(124, 24); macroIconBox:SetPoint("TOPLEFT", 56, -96); macroIconBox:SetAutoFocus(false); macroIconBox:SetMaxLetters(255); UI.ThemeEditBox(macroIconBox)
			local iconPick = UI.CreateButton(macroPanel, "PrioCastMacroIconPickerButton")
			iconPick:SetSize(74, 24); iconPick:SetPoint("TOPLEFT", 186, -96); iconPick:SetText(L.UI_CHOOSE)
			UI.SetTooltip(iconPick, L.UI_CHOOSE_MACRO_ICON, L.UI_BROWSE_THE_CLIENT_S_BUILT_IN)
			local function OpenMacroIconPicker(targetBox)
				macroIconPickerTarget = targetBox
				local picker = _G.PrioCastMacroIconPicker
				if not picker then
					picker = UI.CreateFrame("Frame", "PrioCastMacroIconPicker", cfgFrame)
					picker:Hide(); picker:SetSize(440, 360); picker:SetFrameStrata("DIALOG"); UI.StylePanel(picker, 1); RegisterModalFrame(picker); picker:SetFrameStrata("TOOLTIP"); RegisterEscapeFrame("PrioCastMacroIconPicker")
					local title = picker:CreateFontString(nil, "OVERLAY", "GameFontNormal")
					title:SetPoint("TOPLEFT", 14, -12); title:SetText(L.UI_CHOOSE_MACRO_ICON); UI.ThemeFont(title, 16, true); title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
					local close = UI.CreateFlatCloseButton(picker, "PrioCastMacroIconPickerClose"); close:SetScript("OnClick", HideFrameAction(picker))
					local search = UI.CreateFrame("EditBox", "PrioCastMacroIconSearch", picker)
					search:SetSize(396, 24); search:SetPoint("TOPLEFT", 14, -36); search:SetAutoFocus(false); search:SetMaxLetters(80)
					search:SetText(""); UI.ThemeEditBox(search); search:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
					picker.search = search
					local scroll = UI.CreateScrollFrame(picker, "PrioCastMacroIconPickerScroll", 32)
					scroll:SetPoint("TOPLEFT", 12, -66); scroll:SetPoint("BOTTOMRIGHT", -28, 12)
					local child = UI.CreateFrame("Frame", nil, scroll); child:SetSize(380, 1); UI.SetScrollChild(scroll, child, 32)
					picker.icons, picker.child, picker.scroll, picker.values = {}, child, scroll, GetMacroIconChoices()
					function picker:RefreshIcons()
						local query = TrimLowerText(self.search:GetText())
						local shown = 0
						for _, item in ipairs(self.values) do
							local texture, iconIndex = tostring(item.texture), item.index
							if query == "" or texture:lower():find(query, 1, true) or tostring(iconIndex):find(query, 1, true) then
								shown = shown + 1
								local icon = self.icons[shown]
								if not icon then
									icon = UI.CreateButton(self.child, nil, nil, false); icon:SetSize(32, 32)
									icon.texture = icon:CreateTexture(nil, "ARTWORK"); icon.texture:SetAllPoints(icon)
									if icon.texture.SetTexCoord then icon.texture:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
									self.icons[shown] = icon
								end
								icon:ClearAllPoints(); icon:SetPoint("TOPLEFT", ((shown - 1) % 10) * 36, -math.floor((shown - 1) / 10) * 36)
								icon.texture:SetTexture(item.texture)
								icon:SetScript("OnClick", CreateChooseMacroIconAction(item.texture, UpdateMacroEditor, self))
								UI.SetTooltip(icon, texture, PrioCastLocalise("UI_ICON_PICKER_BUTTON_TOOLTIP", { index = iconIndex }))
								icon:Show()
							end
						end
						for i = shown + 1, #self.icons do self.icons[i]:Hide() end
						self.child:SetHeight(math.max(1, math.ceil(shown / 10) * 36)); UpdateScrollBarVisibility(self.scroll)
					end
					picker.iconCount = #picker.values
					search:SetScript("OnTextChanged", function() picker:RefreshIcons() end)
					picker:RefreshIcons()
				end
				picker.targetBox = macroIconPickerTarget
				picker:ClearAllPoints(); picker:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0)
				if picker.SetFrameLevel and cfgFrame.GetFrameLevel then picker:SetFrameLevel(cfgFrame:GetFrameLevel() + 100) end
				picker:Show()
			end
			iconPick:SetScript("OnClick", CreateOpenMacroIconPickerAction(OpenMacroIconPicker, macroIconBox))
			local function HideMacroIconPicker()
				local picker = _G.PrioCastMacroIconPicker
				if picker and picker.Hide then picker:Hide() end
			end
			macroPanel.syncPreview = macroPanel:CreateTexture(nil, "ARTWORK")
			macroPanel.syncPreview:SetSize(32, 32); macroPanel.syncPreview:SetPoint("TOPLEFT", 288, -92)
		if macroPanel.syncPreview.SetTexCoord then macroPanel.syncPreview:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
			local syncIconLabel = macroPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			syncIconLabel:SetPoint("TOPLEFT", 288, -68); syncIconLabel:SetText(L.UI_LIST_SYNC_MACRO_ICON); UI.ThemeFont(syncIconLabel, 14, true); syncIconLabel:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			macroSyncIconBox = UI.CreateFrame("EditBox", "PrioCastSyncMacroIconInput", macroPanel)
			macroSyncIconBox:SetSize(124, 24); macroSyncIconBox:SetPoint("TOPLEFT", 326, -96); macroSyncIconBox:SetAutoFocus(false); macroSyncIconBox:SetMaxLetters(255); UI.ThemeEditBox(macroSyncIconBox)
			local syncIconPick = UI.CreateButton(macroPanel, "PrioCastSyncMacroIconPickerButton")
			syncIconPick:SetSize(74, 24); syncIconPick:SetPoint("TOPLEFT", 456, -96); syncIconPick:SetText(L.UI_CHOOSE)
			syncIconPick:SetScript("OnClick", CreateOpenMacroIconPickerAction(OpenMacroIconPicker, macroSyncIconBox))
			UI.SetTooltip(syncIconPick, L.UI_CHOOSE_LIST_SYNC_MACRO_ICON, L.UI_LIST_SYNC_ICON_TOOLTIP)
			local function CreateAffixField(prefix, labelText, x, y)
				local label = macroPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
				label:SetPoint("TOPLEFT", x, y); label:SetText(labelText); UI.ThemeFont(label, 14, true); label:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
				local viewport = UI.CreateFrame("Frame", "PrioCast" .. prefix .. "Viewport", macroPanel)
				viewport:SetSize(254, 110); viewport:SetPoint("TOPLEFT", x, y - 22); UI.StylePanel(viewport, 1)
				local scroll = UI.CreateScrollFrame(viewport, "PrioCast" .. prefix .. "Scroll", 16)
				scroll:SetSize(248, 104); scroll:SetPoint("TOPLEFT", 3, -3)
				local content = UI.CreateFrame("Frame", nil, scroll); content:SetSize(224, 104); UI.SetScrollChild(scroll, content, 16)
				local box = UI.CreateFrame("EditBox", "PrioCast" .. prefix .. "Input", content)
				box:SetSize(224, 104); box:SetPoint("TOPLEFT", 0, 0); box:SetAutoFocus(false); box:SetMultiLine(true); box:SetMaxLetters(255); UI.ThemeFont(box, 14, false)
				if box.SetTextColor then box:SetTextColor(THEME.text[1], THEME.text[2], THEME.text[3]) end
				if box.SetTextInsets then box:SetTextInsets(6, 6, 2, 2) end
				return box, scroll, content, viewport
			end
			macroPrefixBox, macroPrefixScroll, macroPrefixContent, macroPrefixViewport = CreateAffixField("MacroPrefix", L.UI_ROTATION_MACRO_PREFIX_OPTIONAL, 18, -140)
			macroSyncPrefixBox, macroSyncPrefixScroll, macroSyncPrefixContent, macroSyncPrefixViewport = CreateAffixField("SyncMacroPrefix", L.UI_SYNC_MACRO_PREFIX_OPTIONAL, 288, -140)
			macroSuffixBox, macroSuffixScroll, macroSuffixContent, macroSuffixViewport = CreateAffixField("MacroSuffix", L.UI_MACRO_SUFFIX_OPTIONAL, 18, -284)
			macroSyncSuffixBox, macroSyncSuffixScroll, macroSyncSuffixContent, macroSyncSuffixViewport = CreateAffixField("SyncMacroSuffix", L.UI_SYNC_MACRO_SUFFIX_OPTIONAL, 288, -284)
			macroIconBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			macroSyncIconBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			macroPrefixBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			macroSuffixBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			macroSyncPrefixBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			macroSyncSuffixBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			macroCountLabel = macroPanel:CreateFontString("PrioCastMacroCountLabel", "OVERLAY", "GameFontNormalSmall")
			macroCountLabel:SetPoint("TOPLEFT", 18, -426); UI.ThemeFont(macroCountLabel, 12, false)
			syncMacroCountLabel = macroPanel:CreateFontString("PrioCastSyncMacroCountLabel", "OVERLAY", "GameFontNormalSmall")
			syncMacroCountLabel:SetPoint("TOPLEFT", 288, -426); UI.ThemeFont(syncMacroCountLabel, 12, false)
			local info = macroPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			info:SetPoint("TOPLEFT", 18, -450); info:SetWidth(524); info:SetJustifyH("LEFT")
			info:SetText(L.UI_ROTATION_MACRO_SETTINGS_HELP); UI.ThemeFont(info, 12, false); info:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
			local save = UI.CreateButton(macroPanel, "PrioCastMacroSaveButton")
			save:SetSize(120, 26); save:SetPoint("BOTTOMLEFT", 18, 16); save:SetText(L.UI_SAVE); UI.SetThemeButtonActive(save, true)
			UI.SetTooltip(save, L.UI_SAVE_SETTINGS, L.UI_SAVE_THESE_MACRO_SETTINGS_TO_THE)
			local cancel = UI.CreateButton(macroPanel, "PrioCastMacroCancelButton")
			cancel:SetSize(120, 26); cancel:SetPoint("LEFT", save, "RIGHT", 8, 0); cancel:SetText(L.UI_CANCEL)
			local makeSync = UI.CreateButton(macroPanel, "PrioCastMakeSyncMacroButton")
			makeSync:SetSize(120, 26); makeSync:SetPoint("BOTTOMRIGHT", macroPanel, "BOTTOMRIGHT", -18, 16); makeSync:SetText(L.UI_CREATE_SYNC_MACRO)
			UI.SetTooltip(makeSync, L.UI_MAKE_LIST_SYNC_MACRO, L.UI_CREATE_OR_UPDATE_THE_MACRO_FOR)
			makeSync:SetScript("OnClick", CreateMakeListSyncMacroAction(macroPanel, macroIconBox, macroSyncIconBox, macroPrefixBox, macroSuffixBox, macroSyncPrefixBox, macroSyncSuffixBox, UpdateMacroEditor))
			macroPanel.makeSyncButton = makeSync
			local close = UI.CreateFlatCloseButton(macroPanel, "PrioCastMacroPanelCloseButton")
			close:SetScript("OnClick", CreateCloseListMacroEditorAction(macroPanel, HideMacroIconPicker))
			macroIconBox:SetScript("OnTextChanged", UpdateMacroEditor)
			macroSyncIconBox:SetScript("OnTextChanged", UpdateMacroEditor)
			macroPrefixBox:SetScript("OnTextChanged", UpdateMacroEditor); macroSuffixBox:SetScript("OnTextChanged", UpdateMacroEditor)
			macroSyncPrefixBox:SetScript("OnTextChanged", UpdateMacroEditor); macroSyncSuffixBox:SetScript("OnTextChanged", UpdateMacroEditor)
			save:SetScript("OnClick", CreateSaveListMacroSettingsAction(macroPanel, macroIconBox, macroSyncIconBox, macroPrefixBox, macroSuffixBox, macroSyncPrefixBox, macroSyncSuffixBox, HideMacroIconPicker, UpdateMacroEditor))
			cancel:SetScript("OnClick", CreateCloseListMacroEditorAction(macroPanel, HideMacroIconPicker))
		end
		local picker = _G.PrioCastMacroIconPicker
		if picker and picker.Hide then picker:Hide() end
		editingMacroList = savedName
		macroPanel._pcEditingList = savedName
		local meta = GetSavedListMacroSettings(savedName)
		macroPanel.listLabel:SetText(savedName)
		macroIconBox:SetText(GetMacroIconFilename(meta.icon or QUESTION_ICON))
		macroSyncIconBox:SetText(GetMacroIconFilename(meta.syncIcon or QUESTION_ICON))
		macroPrefixBox:SetText(meta.prefix or ""); macroSuffixBox:SetText(meta.suffix or "")
		macroSyncPrefixBox:SetText(meta.syncPrefix or ""); macroSyncSuffixBox:SetText(meta.syncSuffix or "")
		UpdateMacroEditor()
		macroPanel:ClearAllPoints(); macroPanel:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0); macroPanel:Show()
	end
	if testHooks then testHooks.openMacroEditor = OpenMacroEditor end
	return OpenMacroEditor
end
