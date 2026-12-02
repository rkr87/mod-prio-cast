-- Presentation labels and translations for log controls.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local function resolveLocalisedValue(value)
	if type(value) ~= "table" then return value end
	if type(value.localisationKey) == "string" then return PrioCastLocalise(value.localisationKey, value.parameters) end
	local result = {}
	for key, item in pairs(value) do result[key] = resolveLocalisedValue(item) end
	return result
end
function LocaliseApplicationResult(value, fallback)
	if type(value) == "table" and type(value.localisationKey) == "string" then
		return PrioCastLocalise(value.localisationKey, resolveLocalisedValue(value.parameters or {}))
	end
	if value == nil then return fallback end
	return tostring(value)
end
function FormatLogLevelLabel(level)
	return L.LOG_LEVEL_LABELS[level] or tostring(level)
end
