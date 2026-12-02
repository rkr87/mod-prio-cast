-- Presentation labels and help text for domain target specifications.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

TARGET_LABELS = L.TARGET_LABELS
TARGET_HELP = L.TARGET_HELP
function TargetLabel(value)
	local name = tostring(value or ""):match("^unit:(.+)$")
	return name and PrioCastLocalise("UI_NAMED_UNIT_TARGET_LABEL", { name = name }) or (TARGET_LABELS[value] or (CLIENT_UNIT_SPECS[value] and ("@" .. value) or L.TARGET_DEFAULT))
end
if testHooks then testHooks.targetLabels = TARGET_LABELS end
