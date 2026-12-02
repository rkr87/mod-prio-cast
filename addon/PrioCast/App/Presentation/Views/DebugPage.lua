-- Presentation view for GM-only condition diagnostics.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function BuildDebugPage(debugPage)
	local heading = debugPage:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	heading:SetPoint("TOPLEFT", 16, -14); heading:SetText(L.UI_DEBUG_TITLE); UI.ThemeFont(heading, 18, true)
	heading:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
	local run = UI.CreateButton(debugPage, "PrioCastDebugConditionRun")
	run:SetSize(136, 26); run:SetPoint("TOPRIGHT", debugPage, "TOPRIGHT", -18, -12); run:SetText(L.UI_DEBUG_TEST_CONDITION)
	UI.SetTooltip(run, L.UI_DEBUG_TEST_CONDITION, L.UI_DEBUG_CONDITION_TOOLTIP)

	local innerWidth = math.max(250, (debugPage.GetWidth and debugPage:GetWidth() or 640) - 48)
	local gap, columnWidth = 12, 0
	local intro = debugPage:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	intro:SetPoint("TOPLEFT", 16, -48); intro:SetJustifyH("LEFT")
	intro:SetText(L.UI_DEBUG_INTRO); UI.ThemeFont(intro, 12, false); intro:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
	if intro.SetWordWrap then intro:SetWordWrap(true) end

	local inputLabel = debugPage:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	inputLabel:SetText(L.UI_DEBUG_CONDITION_LABEL); UI.ThemeFont(inputLabel, 13, true); inputLabel:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
	local inputFrame = UI.CreateFrame("Frame", "PrioCastDebugConditionInputFrame", debugPage)
	inputFrame:SetHeight(108); UI.ThemeEditBox(inputFrame)
	local input = UI.CreateFrame("EditBox", "PrioCastDebugConditionInput", inputFrame)
	input:SetMultiLine(true); input:SetAutoFocus(false); input:SetMaxLetters(180)
	input:SetFontObject(ChatFontNormal); input:SetTextColor(THEME.text[1], THEME.text[2], THEME.text[3]); if input.SetTextInsets then input:SetTextInsets(6, 6, 4, 4) end
	input:SetPoint("TOPLEFT", inputFrame, "TOPLEFT", 6, -6); input:SetPoint("BOTTOMRIGHT", inputFrame, "BOTTOMRIGHT", -6, 6)
	input:SetScript("OnEscapePressed", CloseModalOnEscapeAction)

	local resultLabel = debugPage:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	resultLabel:SetText(L.UI_DEBUG_RESULTS_LABEL); UI.ThemeFont(resultLabel, 13, true); resultLabel:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
	local resultFrame = UI.CreateFrame("Frame", "PrioCastDebugConditionResultsFrame", debugPage)
	resultFrame:SetHeight(108); UI.ThemeEditBox(resultFrame)
	local result = UI.CreateFrame("EditBox", "PrioCastDebugConditionResults", resultFrame)
	result:SetMultiLine(true); result:SetAutoFocus(false); result:SetMaxLetters(1200)
	result:SetFontObject(ChatFontNormal); result:SetTextColor(THEME.text[1], THEME.text[2], THEME.text[3]); if result.SetTextInsets then result:SetTextInsets(6, 6, 4, 4) end
	result:SetPoint("TOPLEFT", resultFrame, "TOPLEFT", 6, -6); result:SetPoint("BOTTOMRIGHT", resultFrame, "BOTTOMRIGHT", -6, 6)
	result:SetText("")
	debugConditionResultText = result
	run:SetScript("OnClick", CreateRunConditionDebugAction(input, result))

	local conditionsHeading = debugPage:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	conditionsHeading:SetPoint("TOPLEFT", 16, -166); conditionsHeading:SetText(L.UI_DEBUG_CONDITIONS_HEADING); UI.ThemeFont(conditionsHeading, 14, true); conditionsHeading:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])

	local categoryButtons, categoryData = {}, {}
	local sampleByField = {}
	for _, choice in ipairs(DEBUG_CONDITION_CHOICES) do
		local field = tostring(choice):match("^([%a_][%w_]*)")
		if field then sampleByField[field] = DebugConditionSample(choice) end
	end
	for _, section in ipairs(L.CONDITION_REFERENCE or {}) do
		local category = { key = section[1], label = (L.UI_DEBUG_CATEGORY_NAMES or {})[section[1]] or section[1], choices = {}, targetSpecs = false }
		for _, entry in ipairs(section[2] or {}) do
			local sample = sampleByField[entry.field]
			if sample then category.choices[#category.choices + 1] = sample end
		end
		if #category.choices > 0 then categoryData[#categoryData + 1] = category end
	end
	categoryData[#categoryData + 1] = {
		key = "target-specs", label = L.UI_DEBUG_TARGET_SPECS_CATEGORY,
		choices = DEBUG_UNIT_SPECS, targetSpecs = true,
	}
	local selectedCategory = categoryData[1] and categoryData[1].key
	local suggestionsScroll = UI.CreateScrollFrame(debugPage, "PrioCastDebugConditionsScroll", 30)
	suggestionsScroll:SetPoint("BOTTOMRIGHT", -30, 14)
	if suggestionsScroll.SetClipsChildren then suggestionsScroll:SetClipsChildren(true) end
	local suggestionsContent = UI.CreateFrame("Frame", nil, suggestionsScroll)
	UI.SetScrollChild(suggestionsScroll, suggestionsContent, 30)
	local conditionButtons = {}

	local LayoutSuggestions
	local function SetConditionCategory(key)
		selectedCategory = key
		for _, data in ipairs(categoryData) do
			local button = categoryButtons[data.key]
			if button then UI.SetThemeButtonActive(button, data.key == key) end
		end
		local selected
		for _, data in ipairs(categoryData) do if data.key == key then selected = data; break end end
		for _, button in pairs(conditionButtons) do button:Hide() end
		if selected then
			for index, sample in ipairs(selected.choices) do
				local button = conditionButtons[sample]
				if button then
					button:Show()
				end
			end
		end
		LayoutSuggestions()
	end

	for _, data in ipairs(categoryData) do
		local categoryKey = data.key
		local button = UI.CreateButton(debugPage, nil)
		button:SetHeight(24); button:SetText(data.label); button.category = categoryKey
		UI.ThemeFont(button, 12, true)
		button:SetScript("OnClick", CreateDebugCategorySelectAction(categoryKey, SetConditionCategory))
		categoryButtons[categoryKey] = button
	end
	for _, category in ipairs(categoryData) do
		if not category.targetSpecs then
			for _, sample in ipairs(category.choices) do
				if not conditionButtons[sample] then
					local button = UI.CreateButton(suggestionsContent, nil)
					button:SetHeight(24); button:SetText(sample)
					button:SetScript("OnClick", CreateDebugConditionSelectAction(input, result, sample))
					UI.SetTooltip(button, ColourConditionSource(sample), ColourConditionSource(ConditionSuggestionHelp(sample)))
					button:Hide()
					conditionButtons[sample] = button
				end
			end
		end
	end
	for _, spec in ipairs(DEBUG_UNIT_SPECS) do
		local button = UI.CreateButton(suggestionsContent, nil)
		button:SetHeight(24); button:SetText(spec)
		button:SetScript("OnClick", CreateDebugConditionSelectAction(input, result, spec))
		UI.SetTooltip(button, ColourConditionSource(spec), ColourConditionSource(ConditionSuggestionHelp(spec)))
		button:Hide(); conditionButtons[spec] = button
	end

	LayoutSuggestions = function()
		local selected
		for _, data in ipairs(categoryData) do if data.key == selectedCategory then selected = data; break end end
		local choices = selected and selected.choices or {}
		local conditionColumns = 3
		local rows = math.ceil(#choices / conditionColumns)
		for index, token in ipairs(choices) do
			local button = conditionButtons[token]
			if button then
				button:SetWidth((innerWidth - 16) / 3)
				button:ClearAllPoints()
				button:SetPoint("TOPLEFT", ((index - 1) % conditionColumns) * ((innerWidth - 16) / conditionColumns + 8), -math.floor((index - 1) / conditionColumns) * 28)
			end
		end
		suggestionsContent:SetWidth(innerWidth)
		suggestionsContent:SetHeight(math.max(1, rows * 28))
		UpdateScrollBarVisibility(suggestionsScroll)
	end

	function LayoutDebugPage()
		local pageWidth = debugPage.GetWidth and debugPage:GetWidth() or 0
		if not pageWidth or pageWidth < 300 then pageWidth = 640 end
		innerWidth = math.max(250, pageWidth - 48)
		columnWidth = (innerWidth - gap * 2) / 3
		intro:SetWidth(columnWidth)
		inputLabel:ClearAllPoints(); inputLabel:SetPoint("TOPLEFT", 16 + columnWidth + gap, -30)
		inputFrame:SetSize(columnWidth, 108); inputFrame:ClearAllPoints(); inputFrame:SetPoint("TOPLEFT", 16 + columnWidth + gap, -48)
		resultLabel:ClearAllPoints(); resultLabel:SetPoint("TOPLEFT", 16 + (columnWidth + gap) * 2, -30)
		resultFrame:SetSize(columnWidth, 108); resultFrame:ClearAllPoints(); resultFrame:SetPoint("TOPLEFT", 16 + (columnWidth + gap) * 2, -48)
		local categoryColumns = 3
		local categoryGap = 6
		local categoryWidth = (innerWidth - categoryGap * (categoryColumns - 1)) / categoryColumns
		for index, data in ipairs(categoryData) do
			local button = categoryButtons[data.key]
			local column = (index - 1) % categoryColumns
			local row = math.floor((index - 1) / categoryColumns)
			button:SetWidth(categoryWidth); button:ClearAllPoints()
			button:SetPoint("TOPLEFT", 14 + column * (categoryWidth + categoryGap), -190 - row * 28)
		end
		local categoryRows = math.ceil(#categoryData / categoryColumns)
		local scrollTop = 190 + categoryRows * 28 + 8
		suggestionsScroll:ClearAllPoints()
		suggestionsScroll:SetPoint("TOPLEFT", 14, -scrollTop); suggestionsScroll:SetPoint("BOTTOMRIGHT", -30, 14)
		local runWidth = ClampNumber(innerWidth * 0.2, 120, 150)
		run:SetWidth(runWidth)
		LayoutSuggestions()
	end

	LayoutDebugPage()
	SetConditionCategory(selectedCategory)
	debugPage:SetScript("OnSizeChanged", LayoutDebugPage)
	if testHooks then
		testHooks.debugPage = debugPage; testHooks.debugIntro = intro; testHooks.debugInputLabel = inputLabel; testHooks.debugResultLabel = resultLabel; testHooks.debugInput = input; testHooks.debugInputFrame = inputFrame; testHooks.debugResult = result; testHooks.debugResultFrame = resultFrame; testHooks.debugRun = run
		testHooks.debugConditionButtons = conditionButtons; testHooks.debugCategoryButtons = categoryButtons
		testHooks.debugSpecButtons = conditionButtons
		testHooks.debugSuggestionsScroll = suggestionsScroll; testHooks.debugSuggestionsContent = suggestionsContent
		testHooks.getSelectedDebugCategory = function() return selectedCategory end
		testHooks.layoutDebugPage = LayoutDebugPage
	end
end
