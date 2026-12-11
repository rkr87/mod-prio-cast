-- Application reactions to lifecycle and server-state events.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function NotifyPresentation(eventName, payload)
	PublishPrioCastEvent("presentation/" .. tostring(eventName), payload)
end
function RequestConfigurationToggle() NotifyPresentation("config-toggle-requested") end
local function forwardServerEvent(serverEvent, presentationEvent)
	SubscribePrioCastEvent(serverEvent, function(payload) NotifyPresentation(presentationEvent, payload) end)
end
forwardServerEvent("server/clear-state-changed", "refresh-clear-button")
forwardServerEvent("server/debug-access-changed", "refresh-debug-access")
forwardServerEvent("server/version-changed", "refresh-version")
forwardServerEvent("server/rotation-rules-changed", "refresh-rotation-rules")
forwardServerEvent("server/log-level-updated", "server-log-level-updated")
forwardServerEvent("server/row-limit-updated", "server-row-limit-updated")
function HandleServerDetailsStarted()
	NotifyPresentation("refresh-clear-button")
end
function HandleServerProtocolMismatch(message)
	NotifyPresentation("refresh-version")
	PublishApplicationNotice("error", "UI_PROTOCOL_MISMATCH", {
		message = tostring(message or ""), server_protocol = tostring(GetServerStatusViewModel().protocolVersion or "unknown"), github = GITHUB_URL,
	})
end
function InitialiseApplicationState() return ApplicationPorts.preferences.initialise() end
function GetSpellbookRankSnapshot() return ApplicationPorts.spellbook.rankSnapshot() end
function IsTriggerItemHeld() return ApplicationPorts.triggerMacro.isKnown() end
function RequestStartupServerDetails()
	SetAccountPreference("serverLogLevel", "off")
	ResetServerStatus()
	return ApplicationPorts.server.requestDetails()
end
function SyncActiveSavedListAfterLogin()
	if not IsTriggerItemHeld() then return false end
	local activeName = GetCharacterPreference("activeList")
	local active = activeName and ApplicationPorts.lists.get(activeName)
	if not active or active.rotation == "" then return false end
	local syncText, enabledCount = BuildStoredSyncText(active.rotation, active.rows)
	if enabledCount <= 0 then return false end
	PublishApplicationNotice("info", "UI_LOGIN_AUTO_SYNCED_LIST", { name = activeName })
	return SyncToServer(syncText, true, function(ok)
		if ok then ApplyListTriggerMacro(activeName) end
	end, active.rows, activeName)
end
function HandleApplicationFocusChanged()
	local result = HandleFocusUnitChanged()
	PublishPrioCastEvent("presentation/refresh-rotation-rules")
	NotifySavedListsChanged()
	return result
end
SubscribePrioCastEvent("server/rotation-payload-received", function(payload)
	if type(payload) == "table" then ImportServerRotation(payload.name, payload.payload) end
end)
SubscribePrioCastEvent("server/details-configuration-received", function(details)
	ConfigureConfiguredTriggerItem(details and details.triggerItemId, details and details.triggerItemName, details and details.triggerItemAutoGrant, details and details.triggerCarrierSpellId)
	NotifyPresentation("refresh-row-availability")
	NotifyAddonUpdateAvailable(details and details.maxAddonVersion)
	if NotifyServerDisabledRules then NotifyServerDisabledRules() end
end)
