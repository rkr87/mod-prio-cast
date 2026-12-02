-- Presentation bridge from application events to view updates.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local function callIfReady(name, ...)
	local callback = ns[name]
	if type(callback) == "function" then return callback(...) end
end
SubscribePrioCastEvent("saved-lists-changed", function() callIfReady("UpdateListPanel") end)
SubscribePrioCastEvent("saved-list-selected", function(state)
	if state then callIfReady("LoadRotationIntoForm", state.text, state.rows) end
end)
SubscribePrioCastEvent("presentation/create-minimap-button", function() callIfReady("CreateMinimapButton") end)
SubscribePrioCastEvent("presentation/refresh-version", function() callIfReady("RefreshVersionStatus") end)
SubscribePrioCastEvent("presentation/refresh-debug-access", function() callIfReady("RefreshDebugToolsAccess") end)
SubscribePrioCastEvent("presentation/refresh-clear-button", function() callIfReady("RefreshClearActiveRotationButton") end)
SubscribePrioCastEvent("presentation/refresh-rotation-rules", function() callIfReady("RefreshRotationServerRuleHighlights") end)
SubscribePrioCastEvent("presentation/refresh-row-availability", function()
	callIfReady("RefreshRowSpellAvailability")
	callIfReady("UpdateListPanel")
end)
SubscribePrioCastEvent("presentation/server-log-level-updated", function(level) callIfReady("RefreshServerLogSettingsPresentation", level) end)
SubscribePrioCastEvent("presentation/server-row-limit-updated", function() callIfReady("RefreshServerRowLimitPresentation") end)
