-- Presentation dialogue for searching and selecting spells.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function ShowSpellPicker(anchor, rowIndex)
	if not spellPicker then
		spellPicker = UI.CreateFrame("Frame", "PrioCastSpellPicker", cfgFrame)
		spellPicker:Hide(); RegisterModalFrame(spellPicker)
		PrioCastSpellPicker = spellPicker
		spellPicker:SetSize(360, 390); spellPicker:SetFrameStrata("DIALOG"); StylePanel(spellPicker, 1)
		RegisterEscapeFrame("PrioCastSpellPicker")
		local title = spellPicker:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOPLEFT", 12, -10); title:SetText(L.UI_CHOOSE_A_SPELL); ThemeFont(title, 15, true); title:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
		local search = UI.CreateFrame("EditBox", nil, spellPicker)
		search:SetSize(320, 24); search:SetPoint("TOPLEFT", 14, -34); search:SetAutoFocus(false)
		search:SetFontObject(ChatFontNormal); ThemeFont(search, 14, false); search:SetMaxLetters(80); search:SetText("")
		spellPicker.search = search
		local idBox = UI.CreateFrame("EditBox", nil, spellPicker)
		idBox:SetSize(190, 24); idBox:SetPoint("BOTTOMLEFT", 14, 12); idBox:SetAutoFocus(false)
		idBox:SetFontObject(ChatFontNormal); ThemeFont(idBox, 14, false); idBox:SetMaxLetters(12); idBox:SetText("")
		spellPicker.idBox = idBox
		local useID = CreateButton(spellPicker, nil)
		useID:SetSize(118, 24); useID:SetPoint("LEFT", idBox, "RIGHT", 8, 0); useID:SetText(L.UI_USE_SPELL_ID)
		spellPicker.useID = useID
		local scroll = CreateScrollFrame(spellPicker, "PrioCastSpellPickerScroll", 36)
		scroll:SetPoint("TOPLEFT", 10, -64); scroll:SetPoint("BOTTOMRIGHT", -28, 48)
		local child = UI.CreateFrame("Frame", nil, scroll); child:SetSize(300, 1); SetScrollChild(scroll, child, 36)
		spellPicker.scroll, spellPicker.child, spellPicker.buttons = scroll, child, {}
		function spellPicker:Refresh()
			local results = GetSpellPickerResults(self.search:GetText())
			local shown = 0
			for _, item in ipairs(results) do
					shown = shown + 1
					local buttonIndex = shown
					local b = self.buttons[buttonIndex]
					if not b then
						b = CreateButton(self.child, nil)
							b:SetSize(300, 22); self.buttons[shown] = b
						if b.CreateTexture then
							b.icon = b:CreateTexture(nil, "ARTWORK")
							b.icon:SetSize(18, 18); b.icon:SetPoint("LEFT", b, "LEFT", 5, 0)
							if b.icon.SetTexCoord then b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
						end
						b.label = b.GetFontString and b:GetFontString()
						if b.label then
							b.label:ClearAllPoints(); b.label:SetPoint("LEFT", b, "LEFT", 29, 0); b.label:SetWidth(264)
							if b.label.SetJustifyH then b.label:SetJustifyH("LEFT") end
						end
					end
					b:ClearAllPoints(); b:SetPoint("TOPLEFT", 0, -(shown - 1) * 24)
					-- rank is absent on some catalogue rows, so compare numerically
					-- rather than assuming it is set.
					local rank = tonumber(item.rank) or 0
					local labelText = item.label
						or (rank > 0 and PrioCastLocalise("UI_SPELL_NAME_WITH_RANK", { spell = item.name, rank = rank }) or item.name)
					if item.unlearnt and not item.label then
						-- Say plainly that the row can be added but will not run yet.
						local level = tonumber(item.level)
						labelText = level and PrioCastLocalise("UI_PICKER_UNLEARNT_WITH_LEVEL", { spell = item.name, level = level })
							or PrioCastLocalise("UI_PICKER_UNLEARNT", { spell = item.name })
					end
					if b.icon then b.icon:SetTexture(item.icon or SpellDisplayIcon(item.name)) end
					if b.label then
						b:SetText(""); b.label:SetText(labelText)
						-- Orange, not red: red means an invalid condition that blocks the
					-- sync, while an unlearnt row is only skipped until it is trained.
					local colour = item.unlearnt and THEME.warningOrange or THEME.text
						if b.label.SetTextColor then b.label:SetTextColor(colour[1], colour[2], colour[3]) end
					else b:SetText(labelText) end
					b:SetScript("OnClick", CreateSelectSpellAction(self, item))
					-- Items get their own tooltip; spells get theirs.
					b:SetScript("OnEnter", CreatePickerEntryTooltipAction(item))
					b:SetScript("OnLeave", HideGameTooltipAction)
					b:Show()
			end
			for i = shown + 1, #self.buttons do self.buttons[i]:Hide() end
			self.child:SetHeight(math.max(1, shown * 24))
		end
		search:SetScript("OnTextChanged", CreateRefreshSpellPickerAction(spellPicker))
		search:SetScript("OnEnterPressed", CreateUseTypedSpellAction(spellPicker, search))
		search:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
		idBox:SetScript("OnEscapePressed", CloseModalOnEscapeAction)
		useID:SetScript("OnClick", CreateUseSpellIdAction(spellPicker, idBox))
		local close = CreateFlatCloseButton(spellPicker, "PrioCastSpellPickerCloseButton")
		close:SetScript("OnClick", HideFrameAction(spellPicker))
	end
	spellPicker.rowIndex = rowIndex
	spellPicker:ClearAllPoints(); spellPicker:SetPoint("CENTER", cfgFrame, "CENTER", 0, 0)
	spellPicker.search:SetText(""); spellPicker.idBox:SetText("")
	spellPicker:Refresh(); spellPicker:Show(); spellPicker.search:SetFocus()
end

