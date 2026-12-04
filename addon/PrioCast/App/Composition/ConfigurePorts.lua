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
	-- Passive spells cannot be cast from a rotation row, so the picker omits them.
	-- IsPassiveSpell returns 1/nil on 3.3.5a, never a boolean, so test truthiness.
	isProfession = function(name, id)
		local api = WoWSpellAPI and WoWSpellAPI.getSpellInfoFull
		if not api then return false end
		local spelled = Spellbook:Resolve(name or "", nil) or id
		if not spelled then return false end
		local ok, _, _, _, _, _, _, _, familyName = pcall(api, spelled)
		if not ok or type(familyName) ~= "string" then return false end
		return familyName == "Trade Skills" or familyName == "Professions"
	end,
	isPassive = function(name, id)
		local api = WoWSpellAPI and WoWSpellAPI.isPassiveSpell
		if not api then return false end
		local spelled = Spellbook:Resolve(name or "", nil) or id
		if not spelled then return false end
		local ok, passive = pcall(api, spelled)
		return ok and (passive == 1 or passive == true)
	end,
	highestRank = function(...) return Spellbook:GetHighestRank(...) end,
	classSpellMetadata = function(...) return Spellbook:GetClassSpellMetadata(...) end,
	catalogue = function(...) return Spellbook:GetCatalogue(...) end,
	-- Learned spells plus this class's not-yet-trained spells, for the picker.
	offerableCatalogue = function(...) return Spellbook:GetOfferableCatalogue(...) end,
	rankSnapshot = function(...) return Spellbook:GetHighestRankSnapshot(...) end,
	displayData = function(...) return Spellbook:GetDisplayData(...) end,
	displayIcon = function(...) return Spellbook:GetDisplayIcon(...) end,
}
ApplicationPorts.items = {
	equipped = function() return WoWItemAPI.enumerateEquipped() end,
	bags = function() return WoWItemAPI.enumerateBags() end,
	isEquipped = function(itemId) return WoWItemAPI.isEquipped(itemId) end,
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
