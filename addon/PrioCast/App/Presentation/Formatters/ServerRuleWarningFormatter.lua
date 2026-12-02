-- Presentation text and styling for server-disabled rule warnings.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function ServerDisabledRuleNote(warning)
	if type(warning) ~= "table" or not warning.any then return "" end
	local notes = { L.UI_SERVER_DISABLED_ROW_TOOLTIP }
	if #warning.conditions > 0 then
		notes[#notes + 1] = PrioCastLocalise("UI_SERVER_DISABLED_CONDITION_TOOLTIP", { conditions = table.concat(warning.conditions, ", ") })
	end
	if warning.target or warning.conditionTarget then notes[#notes + 1] = L.UI_SERVER_DISABLED_TARGET_TOOLTIP end
	return table.concat(notes, "\n")
end

