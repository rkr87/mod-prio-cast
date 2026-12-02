-- Presentation widget for condition autocomplete suggestions.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateConditionAutocompleteView(parent)
	local panel, buttons
	local view = {}

	function view:Hide()
		if panel then panel:Hide() end
	end

	function view:IsMouseOver()
		return panel and panel.IsMouseOver and panel:IsMouseOver() or false
	end

	function view:Render(editBox, choices, selected, onChoose)
		if not panel then
			panel = UI.CreateFrame("Frame", "PrioCastConditionSuggestions", parent)
			panel:SetSize(402, 142); panel:SetFrameStrata("TOOLTIP"); UI.StylePanel(panel, 1)
			panel.buttons = {}; buttons = panel.buttons
		end
		panel:ClearAllPoints(); panel:SetPoint("TOPLEFT", editBox, "BOTTOMLEFT", 0, -2)
		if panel.SetFrameLevel and parent and parent.GetFrameLevel then panel:SetFrameLevel(parent:GetFrameLevel() + 90) end
		for index = 1, 6 do
			local button = buttons[index]
			if not button then
				button = UI.CreateButton(panel, nil)
				button:SetSize(390, 21); button:SetPoint("TOPLEFT", 6, -4 - (index - 1) * 22)
				buttons[index] = button
			end
			local choice = choices[index]
			if choice then
				button._pcChoice, button._pcOwner = choice, editBox
				local badge = ConditionSuggestionBadge and ConditionSuggestionBadge(choice)
				local hint = badge and ("  |cff79c9a3" .. badge .. "|r") or ""
				button:SetText((index == selected and "> " or "  ") .. choice .. hint)
				UI.SetThemeButtonActive(button, index == selected)
				button:SetScript("OnClick", onChoose)
				UI.SetTooltip(button, ColourConditionSource(choice), ColourConditionSource(ConditionSuggestionHelp(choice)))
				button:Show()
			else
				button._pcChoice, button._pcOwner = nil, nil
				button:Hide()
			end
		end
		panel:Show()
	end

	return view
end
