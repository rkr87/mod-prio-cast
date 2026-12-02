-- Presentation view and renderer for the addon log transcript.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local logWrappedCache = {}
local logTotalWrappedRows, logCacheWidth, logNeedsFullIndex, logIndexedCount = 0, nil, true, 0
local logRowTexts = ns.logRowTexts

function EnsureLogFrame()
	if not cfgFrame then CreateConfigFrame() end
	if SelectConfigTab then SelectConfigTab("Log") end
end

function RenderLogNow(resetToTop)
	if not cfgFrame or not logBox or not logText or not cfgPages or not cfgPages.Log or not cfgPages.Log:IsShown() then return end
	if logScrollFrame._pcRenderingLog then return end
	logScrollFrame._pcRenderingLog = true
	local transcript = GetLogLinesSnapshot()
	local viewportWidth = (logScrollFrame.GetWidth and logScrollFrame:GetWidth()) or 700
	local width = ClampNumber(((cfgFrame.GetWidth and cfgFrame:GetWidth()) or 900) - 80, 280, viewportWidth)
	local textWidth = math.max(260, width - 12)
	if logCacheWidth ~= textWidth then
		wipe(logWrappedCache); logTotalWrappedRows = 0; logCacheWidth = textWidth; logNeedsFullIndex = true; logIndexedCount = 0
	end
	logBox:SetWidth(width); logText:SetWidth(textWidth)
	if logText.SetWordWrap then logText:SetWordWrap(false) end
	local rowHeight = 16
	local viewportHeight = (logScrollFrame.GetHeight and logScrollFrame:GetHeight()) or 400
	if resetToTop and logScrollFrame.SetVerticalScroll then logScrollFrame:SetVerticalScroll(0) end
	local scrollOffset = (logScrollFrame.GetVerticalScroll and logScrollFrame:GetVerticalScroll()) or 0
	local firstVisible = math.floor(math.max(0, scrollOffset) / rowHeight) + 1
	local lastVisible = firstVisible + math.ceil(viewportHeight / rowHeight) + 4
	local visibleRows, allRowsForTest = {}, testHooks and {} or nil
	local totalRows = 0
	local scanAll = logNeedsFullIndex or testHooks ~= nil
	local previousIndexedCount = logIndexedCount
	local fallbackChars = math.max(32, math.floor(textWidth / 8))
	local function fitsWidth(candidate)
		if logText.SetText then logText:SetText(candidate) end
		if logText.GetStringWidth then
			local measured = tonumber(logText:GetStringWidth())
			if measured then return measured <= textWidth end
		end
		return #candidate <= fallbackChars
	end
	local function wrapLine(line)
		local wrapped = {}
		if line == "" then wrapped[1] = ""; return wrapped end
		local indent = line:match("^%s+") or ""
		local content = line:sub(#indent + 1)
		local current = indent
		for token in content:gmatch("%s*%S+") do
			local tokenSpace = token:match("^%s+") or ""
			local remainingWord = token:sub(#tokenSpace + 1)
			local separator = current == indent and "" or (tokenSpace ~= "" and tokenSpace or " ")
			local candidate = current .. separator .. remainingWord
			if fitsWidth(candidate) then current = candidate
			else
				if current ~= indent then wrapped[#wrapped + 1] = current end
				current = indent
				while #remainingWord > 0 and not fitsWidth(current .. remainingWord) do
					local take = math.max(1, #remainingWord - 1)
					while take > 1 and not fitsWidth(current .. remainingWord:sub(1, take)) do take = take - 1 end
					wrapped[#wrapped + 1] = current .. remainingWord:sub(1, take)
					remainingWord = remainingWord:sub(take + 1); current = ""
				end
				current = current .. remainingWord
			end
		end
		if current ~= indent or #wrapped == 0 then wrapped[#wrapped + 1] = current end
		return wrapped
	end
	for entryIndex = #transcript, 1, -1 do
		local rawLine = tostring(transcript[entryIndex] or ""):gsub("\r", "")
		local cached = logWrappedCache[entryIndex]
		if not cached or cached.source ~= rawLine or cached.width ~= textWidth then
			local oldCount = cached and #cached.rows or 0
			local entryRows = {}
			for rawPart in (rawLine .. "\n"):gmatch("(.-)\n") do
				local line = rawPart:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
				local partRows = wrapLine(line)
				for _, row in ipairs(partRows) do entryRows[#entryRows + 1] = row end
			end
			cached = { source = rawLine, width = textWidth, rows = entryRows }
			logWrappedCache[entryIndex] = cached
			logTotalWrappedRows = math.max(0, logTotalWrappedRows + #entryRows - oldCount)
		end
		for _, row in ipairs(cached.rows) do
			totalRows = totalRows + 1
			if allRowsForTest then allRowsForTest[totalRows] = row end
			if totalRows >= firstVisible and totalRows <= lastVisible then
				visibleRows[#visibleRows + 1] = { text = row, index = totalRows }
			end
		end
		if not scanAll and entryIndex == previousIndexedCount + 1 then logIndexedCount = #transcript end
		if not scanAll and entryIndex <= logIndexedCount and totalRows >= lastVisible then break end
	end
	if logNeedsFullIndex and scanAll then logNeedsFullIndex = false; logIndexedCount = #transcript end
	local textHeight = math.max(1, logTotalWrappedRows * rowHeight)
	local contentHeight = math.max(viewportHeight, textHeight + 8)
	-- Virtualize the text regions: transcript history is complete, but only the
	-- viewport plus a small buffer is allocated/updated. This prevents long
	-- verbose sessions from creating thousands of FontStrings per refresh.
	logText:SetText(""); logText:Hide(); logText:SetHeight(textHeight)
	for i, item in ipairs(visibleRows) do
		local fontString = logRowTexts[i]
		if not fontString then
			fontString = logBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			fontString:SetJustifyH("LEFT")
			if fontString.SetWordWrap then fontString:SetWordWrap(false) end
			UI.ThemeFont(fontString, 13, false)
			fontString:SetTextColor(THEME.white[1], THEME.white[2], THEME.white[3])
			logRowTexts[i] = fontString
		end
		fontString:ClearAllPoints()
		fontString:SetPoint("TOPLEFT", logBox, "TOPLEFT", 6, -4 - (item.index - 1) * rowHeight)
		fontString:SetWidth(textWidth); fontString:SetHeight(rowHeight)
		if fontString:GetText() ~= item.text then fontString:SetText(item.text) end
		fontString:Show()
	end
	for i = #visibleRows + 1, #logRowTexts do logRowTexts[i]:Hide() end
	if testHooks then
		testHooks.getRenderedLogText = function() return table.concat(allRowsForTest, "\n") end
		testHooks.getRenderedLogRowCount = function() return totalRows end
		testHooks.getRenderedLogVisibleRowCount = function() return #visibleRows end
		testHooks.getRenderedLogRow = function(index) return logRowTexts[index] end
	end
	logBox:SetHeight(contentHeight)
	if ScrollFrame_UpdateScrollChildRect then ScrollFrame_UpdateScrollChildRect(logScrollFrame) end
	UpdateScrollBarVisibility(logScrollFrame)
	logScrollFrame._pcRenderingLog = false
end
local logRenderPending, logRenderElapsed = false, 0
local logRenderThrottle = UI.CreateFrame("Frame", "PrioCastLogRenderThrottle")
logRenderThrottle:Show()
logRenderThrottle:SetScript("OnUpdate", function(_, elapsed)
	if not logRenderPending then return end
	logRenderElapsed = logRenderElapsed + (elapsed or 0)
	if logRenderElapsed >= 0.10 then logRenderPending = false; logRenderElapsed = 0; RenderLogNow(false) end
end)
RenderLog = function(force)
	if not cfgFrame or not logBox or not cfgPages or not cfgPages.Log or not cfgPages.Log:IsShown() then return end
	if force then logRenderPending = false; logRenderElapsed = 0; RenderLogNow(true)
	else logRenderPending = true end
end
if testHooks then testHooks.renderLog = function() RenderLogNow() end end

SubscribeLogChanged(function(change)
	if change == "clear" then
		wipe(logWrappedCache)
		logTotalWrappedRows, logCacheWidth, logNeedsFullIndex, logIndexedCount = 0, nil, true, 0
	end
	if RenderLog then RenderLog(change == "clear") end
end)

