-- Composition-root bindings from Application ports to platform and infrastructure services.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

ApplicationPorts.getUnitIdentity = function(token) return WoWUnitAPI.getIdentity(token) end
ApplicationPorts.unitExists = function(token)
	local identity = WoWUnitAPI.getIdentity(token)
	return identity ~= nil and identity.exists == true
end
ApplicationPorts.getSpellInfo = function(...)
	return WoWSpellAPI.getSpellInfo and WoWSpellAPI.getSpellInfo(...)
end

ApplicationPorts.lists = {
	ensureStorage = EnsureListStorage,
	findNameConflict = FindListNameConflict,
	get = GetListData,
	save = SaveListRows,
	count = ListCount,
	sortedNames = SortedListNames,
	validateName = ValidListName,
}
ApplicationPorts.rotationDraft = { persist = PersistRotationDraft }
ApplicationPorts.triggerMacro = {
	configure = ConfigureTriggerSpell,
	isKnown = IsConfiguredTriggerSpellKnown,
	ensureDefault = EnsureDefaultMacro,
	applyDefault = ApplyDefaultMacro,
	applyForList = ApplyMacroForList,
	applyQueued = ApplyQueuedMacroUpdate,
	body = MacroBody,
}
ApplicationPorts.listMacros = { create = CreateListSyncMacro }
ApplicationPorts.macroIcons = {
	fileName = MacroIconFileName,
	list = MacroIconList,
	display = ListDisplayIcon,
}
ApplicationPorts.server = {
	requestDetails = RequestServerDetails,
	sendRotationPayload = SendRotationPayload,
	clearTransport = SendClearRotation,
	isPending = NetworkSyncPending,
	cooldownRemaining = NetworkSyncCooldownRemaining,
	sendLogLevel = SendServerLogLevel,
	sendConditionDiagnostic = SendServerConditionDiagnostic,
}
ApplicationPorts.spellbook = {
	scan = function(...) return Spellbook:Scan(...) end,
	resolve = function(...) return Spellbook:Resolve(...) end,
	isKnown = function(...) return Spellbook:IsKnown(...) end,
	highestRank = function(...) return Spellbook:GetHighestRank(...) end,
	classSpellMetadata = function(...) return Spellbook:GetClassSpellMetadata(...) end,
	catalogue = function(...) return Spellbook:GetCatalogue(...) end,
	rankSnapshot = function(...) return Spellbook:GetHighestRankSnapshot(...) end,
	displayData = function(...) return Spellbook:GetDisplayData(...) end,
	displayIcon = function(...) return Spellbook:GetDisplayIcon(...) end,
}
ApplicationPorts.items = {
	equipped = function() return WoWItemAPI.enumerateEquipped() end,
	bags = function() return WoWItemAPI.enumerateBags() end,
	isEquipped = function(itemId) return WoWItemAPI.isEquipped(itemId) end,
	companions = function() return WoWItemAPI.enumerateCompanions() end,
	callCompanion = function(kind, index) return WoWItemAPI.callCompanion(kind, index) end,
}
ApplicationPorts.preferences = {
	initialise = InitialiseSavedVariables,
	getAccount = ReadAccountPreference,
	setAccount = WriteAccountPreference,
	getCharacter = ReadCharacterPreference,
	setCharacter = WriteCharacterPreference,
}
ApplicationPorts.notifications.chat = function(message) return WoWChatAPI.printLocalMessage(message) end
ApplicationPorts.schedule = function(seconds, callback)
	return WoWRuntimeAPI.after(seconds, callback)
end
rotationEditingList = ReadCharacterPreference("editingListName")
