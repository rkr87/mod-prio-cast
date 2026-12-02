-- Presentation dialogue for naming and saving a rotation list.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function OpenSaveListPrompt()
	if not savePrompt then
		savePrompt = UI.CreateFrame("Frame", "PrioCastSavePrompt", cfgFrame)
		savePrompt:Hide(); RegisterModalFrame(savePrompt)
		savePrompt:SetSize(360, 130); savePrompt:SetFrameStrata("DIALOG"); StylePanel(savePrompt, 1)
		RegisterEscapeFrame("PrioCastSavePrompt")
		local title = savePrompt:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOPLEFT", 12, -10); title:SetText(L.UI_SAVE_TO_THIS_CHARACTER); ThemeFont(title, 15, true)
		title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
		local name = UI.CreateFrame("EditBox", nil, savePrompt)
		name:SetSize(330, 24); name:SetPoint("TOPLEFT", 14, -42); name:SetAutoFocus(false)
		name:SetFontObject(ChatFontNormal); ThemeFont(name, 14, false); name:SetMaxLetters(24); name:SetText("")
		name:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
		savePrompt.name = name
		local save = CreateButton(savePrompt, "PrioCastSavePromptButton")
		save:SetSize(90, 24); save:SetPoint("BOTTOMLEFT", 14, 12); save:SetText(L.UI_SAVE); SetThemeButtonActive(save, true)
		UI.SetTooltip(save, L.UI_SAVE_LIST, L.UI_SAVE_THE_CURRENT_ROTATION_AS_A)
		local cancel = CreateButton(savePrompt, "PrioCastCancelPromptButton")
		cancel:SetSize(90, 24); cancel:SetPoint("BOTTOMRIGHT", -14, 12); cancel:SetText(L.UI_CANCEL)
		local saveActions = CreateUseSpellListActions(savePrompt, name)
		save:SetScript("OnClick", saveActions.Save)
		cancel:SetScript("OnClick", HideFrameAction(savePrompt))

		local confirm = UI.CreateFrame("Frame", "PrioCastSaveListConfirm", cfgFrame)
		confirm:Hide(); confirm:SetSize(370, 150); confirm:SetFrameStrata("TOOLTIP"); StylePanel(confirm, 1)
		if confirm.SetFrameLevel and cfgFrame.GetFrameLevel then confirm:SetFrameLevel(cfgFrame:GetFrameLevel() + 160) end
		RegisterModalFrame(confirm); RegisterEscapeFrame("PrioCastSaveListConfirm")
		confirm.message = confirm:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		confirm.message:SetPoint("TOPLEFT", 16, -22); confirm.message:SetWidth(338); confirm.message:SetJustifyH("LEFT")
		ThemeFont(confirm.message, 14, false)
		confirm.message:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
		local yes = CreateButton(confirm, "PrioCastSaveListConfirmYes")
		yes:SetSize(90, 24); yes:SetPoint("BOTTOMLEFT", 16, 14); yes:SetText(L.UI_SAVE); SetThemeButtonActive(yes, true)
		UI.SetTooltip(yes, L.UI_SAVE, L.UI_SAVE_LIST_OVERWRITE_CONFIRM_BODY)
		local no = CreateButton(confirm, "PrioCastSaveListConfirmCancel")
		no:SetSize(90, 24); no:SetPoint("BOTTOMRIGHT", -16, 14); no:SetText(L.UI_CANCEL)
		UI.SetTooltip(no, L.UI_CANCEL, L.UI_KEEP_EXISTING_LIST_AND_RETURN_TO_SAVE)
		yes:SetScript("OnClick", CreateConfirmSaveListAction(confirm))
		no:SetScript("OnClick", HideFrameAction(confirm))
		savePrompt.confirmOverwrite = function(existingName, callback)
			confirm.message:SetText(PrioCastLocalise("UI_SAVE_LIST_OVERWRITE_CONFIRM", { name = existingName }))
			confirm.onConfirm = callback
				confirm:ClearAllPoints(); confirm:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0)
			confirm:SetFrameStrata("TOOLTIP")
			if confirm.SetFrameLevel and cfgFrame.GetFrameLevel then confirm:SetFrameLevel(cfgFrame:GetFrameLevel() + 220) end
			confirm:Show()
		end
	end
	savePrompt:ClearAllPoints(); savePrompt:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0)
	local editingName = rotationEditingList and FindSavedListNameConflict(rotationEditingList)
	savePrompt.name:SetText(editingName or "")
	savePrompt:Show(); savePrompt.name:SetFocus()
end
