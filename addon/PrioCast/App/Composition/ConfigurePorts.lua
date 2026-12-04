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
	-- A spell the player has not learnt has no spellbook slot, so neither API can
	-- answer for it: it is neither passive nor a profession skill the client
	-- knows about, and it stays in the picker as an unlearnt option.
	--
	-- Profession tabs are the only profession signal on 3.3.5a. They sit past the
	-- class tabs, outside GetNumSpellTabs, and GetProfessions returns their
	-- indices. A profession skill the player has not learnt (Find Minerals) has
	-- no tab and so cannot be identified here; it is left in the picker rather
	-- than guessed at from a localised name.
	isProfessionSlot = function(slot)
		if type(slot) ~= "number" then return false end
		local professions = WoWSpellAPI and WoWSpellAPI.getProfessions
		local info = WoWSpellAPI and WoWSpellAPI.getProfessionInfo
		if not professions or not info then return false end
		local ok, prof1, prof2, archaeology, fishing, cooking = pcall(professions)
		if not ok then return false end
		for _, tab in ipairs({ prof1, prof2, archaeology, fishing, cooking }) do
			if type(tab) == "number" then
				-- GetProfessionInfo -> name, icon, skillLevel, maxSkillLevel,
				-- numAbilities, spellOffset, skillLine, ...
				local infoOk, _, _, _, _, numAbilities, spellOffset = pcall(info, tab)
				if infoOk and type(spellOffset) == "number" and type(numAbilities) == "number"
					and slot > spellOffset and slot <= spellOffset + numAbilities then
					return true
				end
			end
		end
		return false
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
