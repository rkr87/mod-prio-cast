-- Composition-root bindings from Application ports to platform and infrastructure services.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local ProfessionSkills = _G.PrioCastModules and _G.PrioCastModules.ProfessionSkills
local function IsProfessionSkillId(id)
	return ProfessionSkills ~= nil and ProfessionSkills.isProfessionSkillId(id)
end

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
	-- A spell the player has not learnt has no spellbook slot, so neither client
	-- API can answer for it: it is left in the picker as an unlearnt option.
	--
	-- Professions cannot be told apart from class spells by tab or by slot: on
	-- 3.3.5a the profession *skills* live on the General tab beside real spells, so
	-- only the spell's identity separates them, and that identity is its id. Names
	-- are localised and some are not even the profession's name ("Herb Gathering"
	-- for Herbalism), so they are never matched on.
	isProfessionSpell = function(id)
		return IsProfessionSkillId(id)
	end,
	-- The spellbook slot for a name, or nil when this character has not learnt it.
	slotOf = function(name)
		local entry = Spellbook:GetHighestRank(name or "")
		return entry and entry.slot or nil
	end,
	-- IsPassiveSpell is slot-indexed on 3.3.5a and returns 1 or nil.
	isPassive = function(slot)
		local api = WoWSpellAPI and WoWSpellAPI.isPassiveSpell
		if not slot or not api then return false end
		local ok, passive = pcall(api, slot, "spell")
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
