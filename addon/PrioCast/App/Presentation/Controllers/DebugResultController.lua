-- Presentation controller for server diagnostic actions and results.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function StartDebugResultController()
	if debugResultUnsubscribe then return end
	local batchExpected, batchResults = 1, {}
	local batchConditions, batchLocalResults, nextCondition = {}, {}, 1

	local function RenderResults()
		if not debugConditionResultText then return end
		local rendered = {}
		for index, value in ipairs(batchResults) do
			local colour = value == "true" and "success" or (value == "false" and "error" or nil)
			rendered[index] = colour and ThemeColourMarkup(colour, value) or value
		end
		debugConditionResultText:SetText(table.concat(rendered, "\n"))
		debugConditionResultText:SetTextColor(THEME.text[1], THEME.text[2], THEME.text[3])
	end

	local function AppendLocalResults()
		while batchConditions[nextCondition] and batchLocalResults[nextCondition] do
			batchResults[#batchResults + 1] = tostring(batchLocalResults[nextCondition])
			nextCondition = nextCondition + 1
		end
	end

	SubscribePrioCastEvent("condition-debug-batch-started", function(request)
		batchExpected = math.max(1, tonumber(type(request) == "table" and request.count) or 1)
		batchResults = {}
		batchConditions = type(request) == "table" and request.conditions or {}
		batchLocalResults = type(request) == "table" and request.localResults or {}
		nextCondition = 1
		if debugConditionResultText then
			debugConditionResultText:SetText(PrioCastLocalise("UI_DEBUG_CONDITION_BATCH_WAITING", { count = batchExpected }))
			debugConditionResultText:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
		end
		AppendLocalResults()
		if #batchResults > 0 then RenderResults() end
		if #batchResults >= batchExpected then batchExpected = 1 end
	end)
	debugResultUnsubscribe = SubscribePrioCastEvent("condition-debug-result", function(result)
		if not debugConditionResultText or not result then return end
		AppendLocalResults()
		batchResults[#batchResults + 1] = tostring(result.result or "")
		nextCondition = nextCondition + 1
		AppendLocalResults()
		RenderResults()
		if #batchResults >= batchExpected then batchExpected = 1 end
	end)
end
StartDebugResultController()
