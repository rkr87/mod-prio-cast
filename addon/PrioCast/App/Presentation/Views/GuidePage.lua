-- Presentation view for the condition and rotation guide.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local TARGET_SPEC_EXAMPLES = "@self, @target, @targettarget, @pet, @pettarget, @focus, @unit(Name), @unitguid(HexGuid)"

function BuildGuidePage(guidePage)
	-- Single-column reference keeps translated topics readable at every window size.
	local guideScroll = UI.CreateScrollFrame(guidePage, "PrioCastGuideScroll", 52)
	guideScroll:SetPoint("TOPLEFT", 12, -48); guideScroll:SetPoint("BOTTOMRIGHT", -14, 12)
	local guideContent = UI.CreateFrame("Frame", "PrioCastGuideContent", guideScroll)
	local guide = guideContent:CreateFontString("PrioCastGuideText", "OVERLAY", "GameFontNormal")
	UI.ThemeFont(guide, 14, false); guide:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
	if guide.SetWordWrap then guide:SetWordWrap(true) end
	if guide.SetNonSpaceWrap then guide:SetNonSpaceWrap(true) end
	if guide.SetJustifyH then guide:SetJustifyH("LEFT") end
	local guideTopics = L.GUIDE_TOPICS
	local function BuildConditionReferenceText()
		local lines = { L.GUIDE_CONDITION_REFERENCE_TITLE or "COMPLETE CONDITION REFERENCE" }
		for _, section in ipairs(L.CONDITION_REFERENCE or {}) do
			lines[#lines + 1] = ""
			local sectionLabels = L.GUIDE_CONDITION_SECTION_LABELS or {}
			lines[#lines + 1] = section.title or sectionLabels[section[1]] or section[1]
			for _, condition in ipairs(section[2] or {}) do
				lines[#lines + 1] = condition.syntax .. " - " .. condition.help
			end
		end
		return table.concat(lines, "\n")
	end
	local function BuildConditionReferenceChunks(introduction)
		local chunks = { introduction or "", L.GUIDE_CONDITION_REFERENCE_TITLE or "COMPLETE CONDITION REFERENCE" }
		for _, section in ipairs(L.CONDITION_REFERENCE or {}) do
			local sectionLines = {}
			local sectionLabels = L.GUIDE_CONDITION_SECTION_LABELS or {}
			sectionLines[#sectionLines + 1] = section.title or sectionLabels[section[1]] or section[1]
			for _, condition in ipairs(section[2] or {}) do
				sectionLines[#sectionLines + 1] = condition.syntax .. " - " .. condition.help
			end
			chunks[#chunks + 1] = table.concat(sectionLines, "\n")
		end
		return chunks
	end
	local topicButtons, conditionTextBlocks, activeConditionChunks, activeConditionRenderedChunks = {}, {}, nil, nil
	local function EstimateGuideTextHeight(text, width)
		local plain = tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		-- Use a deliberately conservative glyph-width estimate. GetStringHeight
		-- can briefly report a stale single-line measurement immediately after
		-- SetWidth/SetText, which must never be allowed to shrink a wrapped block.
		local charsPerLine = math.max(12, math.floor((width or 360) / 8))
		local lines = 0
		for line in (plain .. "\n"):gmatch("(.-)\n") do
			lines = lines + math.max(1, math.ceil(#line / charsPerLine))
		end
		return lines * 20
	end
	local ColourGuideText
	local function ResizeGuideContent(resetScroll, measuredPass)
		local windowWidth = (cfgFrame.GetWidth and cfgFrame:GetWidth()) or 900
		local viewportWidth = (guideScroll.GetWidth and guideScroll:GetWidth()) or (windowWidth - 80)
		local width = math.max(360, math.min(viewportWidth, windowWidth - 60) - 18)
		local viewport = (guideScroll.GetHeight and guideScroll:GetHeight()) or 420
		local contentHeight
		guide:SetWidth(width - 8)
		guide:ClearAllPoints(); guide:SetPoint("TOPLEFT", guideContent, "TOPLEFT", 0, 0)
		if activeConditionChunks then
			guide:Hide()
			local yOffset = 0
			for index, rawChunk in ipairs(activeConditionChunks) do
				local block = conditionTextBlocks[index]
				if not block then
					block = guideContent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
					UI.ThemeFont(block, 14, false); block:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
					if block.SetWordWrap then block:SetWordWrap(true) end
					if block.SetNonSpaceWrap then block:SetNonSpaceWrap(true) end
					if block.SetJustifyH then block:SetJustifyH("LEFT") end
					conditionTextBlocks[index] = block
				end
				block:ClearAllPoints(); block:SetPoint("TOPLEFT", guideContent, "TOPLEFT", 0, -yOffset)
				local blockWidth = width - 8
				if block._pcGuideWidth ~= blockWidth then block:SetWidth(blockWidth); block._pcGuideWidth = blockWidth end
				local renderedText = activeConditionRenderedChunks[index]
				if block._pcGuideText ~= renderedText then block:SetText(renderedText); block._pcGuideText = renderedText end
				block:Show()
				local measured = block.GetStringHeight and block:GetStringHeight() or 0
				local estimated = EstimateGuideTextHeight(rawChunk, blockWidth)
				-- GetStringHeight can retain a taller measurement from the previous
				-- width after resizing. Keep one wrapped line of safety above the
				-- conservative estimate, but don't let a stale value leave a large
				-- blank gap before the next reference section.
				local height = estimated
				if measuredPass and measured and measured > 18 then
					-- After a frame, trust the fresh wrapped measurement when it is
					-- plausible; cap outliers that still reflect a prior width.
					height = math.min(measured, estimated + 20)
				end
				if block._pcGuideHeight ~= height then block:SetHeight(height); block._pcGuideHeight = height end
				yOffset = yOffset + height + 4
			end
			for index = #activeConditionChunks + 1, #conditionTextBlocks do conditionTextBlocks[index]:Hide() end
			contentHeight = yOffset
		else
			guide:Show()
			for _, block in ipairs(conditionTextBlocks) do block:Hide() end
			local measuredHeight = guide.GetStringHeight and guide:GetStringHeight() or 0
			local estimatedHeight = EstimateGuideTextHeight(guide.GetText and guide:GetText() or "", width - 8)
			contentHeight = math.max((measuredHeight or 0), estimatedHeight)
		end
		guideContent:SetWidth(width); guideContent:SetHeight(math.max(viewport, contentHeight + 10))
		UI.SetScrollChild(guideScroll, guideContent, 52)
		if resetScroll then guideScroll:SetVerticalScroll(0) end
		UpdateScrollBarVisibility(guideScroll)
		if activeConditionChunks and not measuredPass and not guideContent._pcGuideMeasurePending then
			guideContent._pcGuideMeasurePending = true
			guideContent:SetScript("OnUpdate", function()
				guideContent:SetScript("OnUpdate", nil)
				guideContent._pcGuideMeasurePending = nil
				ResizeGuideContent(false, true)
			end)
		end
	end
	ColourGuideText = function(text, colourConditionSyntax)
		local green = string.format("|cff%02x%02x%02x", math.floor(THEME.accent[1] * 255), math.floor(THEME.accent[2] * 255), math.floor(THEME.accent[3] * 255))
		local white = string.format("|cff%02x%02x%02x", math.floor(THEME.white[1] * 255), math.floor(THEME.white[2] * 255), math.floor(THEME.white[3] * 255))
		local function HighlightInlineGuideTokens(value)
			return colourConditionSyntax and ColourConditionSource(value) or value
		end
		local function IsConditionSignature(value)
			if not colourConditionSyntax then return false end
			local field = TrimText(value):match("^([%a_][%w_]*)")
			if not field then return TrimText(value):sub(1, 1) == "@" end
			for _, section in ipairs(L.CONDITION_REFERENCE or {}) do
				for _, condition in ipairs(section[2] or {}) do
					if condition.field:lower() == field:lower() then return true end
				end
			end
			return false
		end
		local out = {}
		for line in (text .. "\n"):gmatch("(.-)\n") do
			local trimmed = TrimText(line)
			local isReferenceHeading = false
			for _, section in ipairs(L.CONDITION_REFERENCE or {}) do
				local sectionLabels = L.GUIDE_CONDITION_SECTION_LABELS or {}
				if trimmed == (section.title or sectionLabels[section[1]] or section[1]) then isReferenceHeading = true; break end
			end
			local isHeading = isReferenceHeading or (trimmed ~= "" and trimmed:match("[%a]") and trimmed == trimmed:upper() and not trimmed:find("[%d]", 1))
			if isHeading then
				out[#out + 1] = green .. line .. "|r"
			else
				local split = line:find(" — ", 1, true) or line:find(" - ", 1, true)
				local keyword = split and TrimText(line:sub(1, split - 1))
				if split and keyword ~= "" and IsConditionSignature(keyword) then
					out[#out + 1] = HighlightInlineGuideTokens(line:sub(1, split - 1)) .. " " .. white .. HighlightInlineGuideTokens(line:sub(split + 1)) .. "|r"
				elseif split and keyword ~= "" then
					out[#out + 1] = green .. line:sub(1, split - 1) .. "|r " .. white .. HighlightInlineGuideTokens(line:sub(split + 1)) .. "|r"
				else
					out[#out + 1] = white .. HighlightInlineGuideTokens(line) .. "|r"
				end
			end
		end
		return table.concat(out, "\n")
	end
	local function ShowGuideTopic(topic)
		for _, button in pairs(topicButtons) do UI.SetThemeButtonActive(button, button.topic == topic) end
		activeConditionChunks, activeConditionRenderedChunks = nil, nil
		for _, data in ipairs(guideTopics) do
			if data[1] == topic then
				local text = data[2]
				if topic == "Conditions" then
					activeConditionChunks = BuildConditionReferenceChunks(text)
					activeConditionRenderedChunks = {}
					for index, chunk in ipairs(activeConditionChunks) do
						activeConditionRenderedChunks[index] = ColourGuideText(chunk, true)
					end
					text = text .. "\n\n" .. BuildConditionReferenceText()
				elseif topic == "Targets" then
					text = text .. "\n\n" .. TARGET_SPEC_EXAMPLES
				end
				guide:SetText(ColourGuideText(text, topic == "Conditions")); break
			end
		end
		ResizeGuideContent(true)
	end
	for index, data in ipairs(guideTopics) do
		local button = UI.CreateButton(guidePage, "PrioCastGuideTopic" .. index)
		button:SetSize(90, 26); button:SetPoint("TOPLEFT", 14 + (index - 1) * 94, -12); button:SetText(data[1]); button.topic = data[1]
		UI.SetTooltip(button, data[1], L.GUIDE_TOPIC_TOOLTIPS[data[1]])
		button:SetScript("OnClick", OpenGuideTopicAction(data[1], ShowGuideTopic)); topicButtons[data[1]] = button
	end
	if testHooks then
		testHooks.guideTopics = topicButtons; testHooks.showGuideTopic = ShowGuideTopic
		testHooks.getGuideText = function() return guide end
		testHooks.getGuideConditionBlocks = function() return conditionTextBlocks end
	end
	ShowGuideTopic("Basics")
	return ResizeGuideContent
end
