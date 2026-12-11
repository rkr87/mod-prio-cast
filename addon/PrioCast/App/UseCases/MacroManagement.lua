-- Application use cases for saved-list macros and trigger-spell configuration.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function GetMacroEditorAffixBudget() return math.max(0, 255 - #(TRIGGER_MACRO_COMMAND or "") - 2) end
function GetListSyncMacroAffixBudget(name)
	local command = "/pclist use " .. tostring(name or "")
	return math.max(0, 255 - #command - 2)
end
function GetSavedListMacroSettings(name)
	local data = ApplicationPorts.lists.get(name, true)
	return { icon = data.icon, syncIcon = data.syncIcon, prefix = data.prefix, suffix = data.suffix,
		syncPrefix = data.syncPrefix, syncSuffix = data.syncSuffix }
end
function SaveListMacroSettings(name, settings)
	local data = ApplicationPorts.lists.get(name, true)
	data.icon, data.syncIcon = settings.icon, settings.syncIcon
	data.prefix, data.suffix = settings.prefix, settings.suffix
	data.syncPrefix, data.syncSuffix = settings.syncPrefix or "", settings.syncSuffix or ""
	NotifySavedListsChanged()
	return true
end
function ConfigureConfiguredTriggerItem(itemId, itemName, autoGrant, carrierSpellId)
	if carrierSpellId then ApplicationPorts.triggerMacro.setCarrierSpell(carrierSpellId) end
	local ok, reason = ApplicationPorts.triggerMacro.configureItem(itemId, itemName, autoGrant)
	if not ok then PublishApplicationNotice("error", "UI_TRIGGER_SPELL_UNAVAILABLE", { spell_id = tostring(itemId or "unknown"), reason = tostring(reason or "") }) end
	return ok, reason
end
function NotifyAddonUpdateAvailable(maxVersion)
	if maxVersion and CompareReleaseVersions(ADDON_VERSION, maxVersion) == -1 then
		PublishApplicationNotice("info", "UI_ADDON_UPDATE_AVAILABLE", { current = ADDON_VERSION, latest = maxVersion })
		return true
	end
	return false
end
local function ReportMacroResult(ok, reason)
	if not ok then PublishApplicationNotice("error", "UI_MACRO_UPDATE_FAILED", { addon = ADDON_NAME, reason = tostring(reason or "unknown error") }) end
	return ok, reason
end
function ApplyDefaultTriggerMacro(...) return ReportMacroResult(ApplicationPorts.triggerMacro.applyDefault(...)) end
function ApplyListTriggerMacro(name) return ReportMacroResult(ApplicationPorts.triggerMacro.applyForList(name)) end
function EnsureDefaultTriggerMacro() return ReportMacroResult(ApplicationPorts.triggerMacro.ensureDefault()) end
function ApplyQueuedTriggerMacro() return ReportMacroResult(ApplicationPorts.triggerMacro.applyQueued()) end
function CreateSyncMacroForList(name, icon, syncPrefix, syncSuffix)
	local data = ApplicationPorts.lists.get(name, true)
	data.syncIcon = icon or data.syncIcon
	if syncPrefix ~= nil then data.syncPrefix = syncPrefix end
	if syncSuffix ~= nil then data.syncSuffix = syncSuffix end
	return ApplicationPorts.listMacros.create(name)
end
