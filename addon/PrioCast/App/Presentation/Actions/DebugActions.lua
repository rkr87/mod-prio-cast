-- Presentation actions for server diagnostics and result display.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateDebugCategorySelectAction(category, selectCategory)
	return function() selectCategory(category) end
end

function CreateDebugConditionSelectAction(editBox, result, choice)
	local sample = DebugConditionSample(choice)
	return function()
		local nextText = sample
		if IsShiftKeyDown and IsShiftKeyDown() then
			local current = editBox:GetText() or ""
			local separator = "\n"
			if current == "" or current:sub(-1) == "\n" then separator = "" end
			nextText = current .. separator .. sample
		end
		editBox:SetText(nextText)
		if editBox.SetCursorPosition then editBox:SetCursorPosition(#nextText) end
		result:SetText("")
		result:SetTextColor(THEME.text[1], THEME.text[2], THEME.text[3])
	end
end
function CreateRunConditionDebugAction(editBox, result)
	return function()
		local ok, value, batch = RequestConditionDiagnostic(editBox:GetText())
		if not ok then
			local key = value == "empty" and "UI_DEBUG_CONDITION_REQUIRED" or value == "too-long" and "UI_DEBUG_CONDITION_TOO_LONG" or value == "too-many" and "UI_DEBUG_CONDITION_BATCH_TOO_MANY" or value == "invalid-condition" and "UI_DEBUG_CONDITION_INVALID" or "UI_DEBUG_CONDITION_UNIT_UNAVAILABLE"
			local message = value == "unit-unavailable" and PrioCastLocalise(key, { unit = batch or "@unit" }) or L[key]
			result:SetText(message); result:SetTextColor(THEME.error[1], THEME.error[2], THEME.error[3]); return
		end
		result:SetText(PrioCastLocalise("UI_DEBUG_CONDITION_WAITING", { condition = value }))
		result:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3])
		PublishPrioCastEvent("condition-debug-batch-started", batch)
	end
end
