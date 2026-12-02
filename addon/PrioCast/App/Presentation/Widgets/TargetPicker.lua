-- Presentation dialogue for choosing rotation targets.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function ShowTargetPicker(anchor, rowIndex)
	if not targetPicker then
		targetPicker = UI.CreateFrame("Frame", "PrioCastTargetPicker", cfgFrame)
		targetPicker:Hide(); RegisterModalFrame(targetPicker)
		PrioCastTargetPicker = targetPicker
		targetPicker:SetSize(280, 390); targetPicker:SetFrameStrata("DIALOG"); StylePanel(targetPicker, 1)
		RegisterEscapeFrame("PrioCastTargetPicker")
		local close = CreateFlatCloseButton(targetPicker, "PrioCastTargetPickerCloseButton")
		close:SetScript("OnClick", HideFrameAction(targetPicker))
		local heading = targetPicker:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		heading:SetPoint("TOPLEFT", 18, -12); heading:SetText(L.UI_CHOOSE_TARGET); ThemeFont(heading, 15, true); heading:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
		local scroll = CreateScrollFrame(targetPicker, "PrioCastTargetPickerScroll", 30)
		scroll:SetPoint("TOPLEFT", 12, -40); scroll:SetPoint("BOTTOMRIGHT", -12, 12)
		local child = UI.CreateFrame("Frame", "PrioCastTargetPickerItems", scroll); child:SetSize(244, 1); SetScrollChild(scroll, child, 30)
		targetPicker.scroll, targetPicker.child, targetPicker.items = scroll, child, {}
	end
	targetPicker:ClearAllPoints(); targetPicker:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0)
	if targetPicker.SetFrameLevel and cfgFrame.GetFrameLevel then targetPicker:SetFrameLevel(cfgFrame:GetFrameLevel() + 100) end
	local function OpenUnitTargetPrompt()
		if not unitTargetPrompt then
			unitTargetPrompt = UI.CreateFrame("Frame", "PrioCastUnitTargetPrompt", cfgFrame)
			unitTargetPrompt:Hide(); unitTargetPrompt:SetSize(340, 164); unitTargetPrompt:SetFrameStrata("TOOLTIP"); StylePanel(unitTargetPrompt, 1)
			if unitTargetPrompt.SetFrameLevel and targetPicker.GetFrameLevel then unitTargetPrompt:SetFrameLevel(targetPicker:GetFrameLevel() + 20) end
			RegisterModalFrame(unitTargetPrompt)
			unitTargetPrompt:SetFrameStrata("TOOLTIP")
			if unitTargetPrompt.SetFrameLevel and targetPicker.GetFrameLevel then unitTargetPrompt:SetFrameLevel(targetPicker:GetFrameLevel() + 20) end
			RegisterEscapeFrame("PrioCastUnitTargetPrompt")
			local title = unitTargetPrompt:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			title:SetPoint("TOPLEFT", 16, -14); title:SetText(L.UI_NAMED_PLAYER_TARGET); ThemeFont(title, 16, true); title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
			local note = unitTargetPrompt:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			note:SetPoint("TOPLEFT", 16, -42); note:SetText(L.UI_ENTER_AN_EXACT_PLAYER_OR_NPC); ThemeFont(note, 12, false)
			unitTargetPrompt.name = UI.CreateFrame("EditBox", "PrioCastUnitTargetName", unitTargetPrompt)
			unitTargetPrompt.name:SetSize(300, 26); unitTargetPrompt.name:SetPoint("TOPLEFT", 18, -68); unitTargetPrompt.name:SetAutoFocus(false); unitTargetPrompt.name:SetMaxLetters(64)
			unitTargetPrompt.name:SetFontObject(ChatFontNormal); ThemeFont(unitTargetPrompt.name, 14, false); ThemeEditBox(unitTargetPrompt.name)
			unitTargetPrompt.name:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
			unitTargetPrompt.status = unitTargetPrompt:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			unitTargetPrompt.status:SetPoint("BOTTOMLEFT", 18, 50); unitTargetPrompt.status:SetWidth(300); unitTargetPrompt.status:SetJustifyH("LEFT"); ThemeFont(unitTargetPrompt.status, 12, false)
			local save = CreateButton(unitTargetPrompt, "PrioCastUnitTargetSave")
			save:SetSize(100, 24); save:SetPoint("BOTTOMRIGHT", -18, 14); save:SetText(L.UI_USE_TARGET)
			save:SetScript("OnClick", CreateSaveNamedTargetAction(unitTargetPrompt, targetPicker))
			local cancel = CreateButton(unitTargetPrompt, "PrioCastUnitTargetCancel")
			cancel:SetSize(84, 24); cancel:SetPoint("RIGHT", save, "LEFT", -8, 0); cancel:SetText(L.UI_CANCEL)
			cancel:SetScript("OnClick", HideFrameAction(unitTargetPrompt))
			local close = CreateFlatCloseButton(unitTargetPrompt, "PrioCastUnitTargetClose")
			close:SetScript("OnClick", HideFrameAction(unitTargetPrompt))
		end
		unitTargetPrompt.rowIndex = rowIndex
		unitTargetPrompt.status:SetText(""); unitTargetPrompt.name:SetText("")
		unitTargetPrompt:ClearAllPoints(); unitTargetPrompt:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0); unitTargetPrompt:Show()
		unitTargetPrompt.name:SetFocus()
	end
	targetPicker.openUnitTargetPrompt = OpenUnitTargetPrompt
	for i, target in ipairs(TARGETS) do
		local itemIndex, targetValue = i, target
		local b = targetPicker.items[itemIndex]
		if not b then
			b = CreateButton(targetPicker.child, nil)
			b:SetSize(244, 24); targetPicker.items[itemIndex] = b
		end
		b:ClearAllPoints(); b:SetPoint("TOPLEFT", 0, -(itemIndex - 1) * 27)
		b:SetText(TARGET_LABELS[targetValue] or targetValue)
		b:SetScript("OnClick", CreateSelectTargetAction(targetPicker, rowIndex, targetValue))
		b:Show()
	end
	targetPicker.child:SetHeight(math.max(1, #TARGETS * 27))
	UpdateScrollBarVisibility(targetPicker.scroll)
	targetPicker:Show()
end

