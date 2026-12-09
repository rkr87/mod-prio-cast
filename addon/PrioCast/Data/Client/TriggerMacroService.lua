-- Data service for configuring the character trigger macro.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

TRIGGER_SPELL_ID = nil
TRIGGER_SPELL_NAME = nil
TRIGGER_ITEM_ID = nil
TRIGGER_ITEM_NAME = nil
TRIGGER_ITEM_AUTO_GRANT = nil
TRIGGER_MACRO_COMMAND = nil
TRIGGER_MACRO_TEXT = nil
macroUpdatePending = nil

-- The macro now drives the trigger item, not the carrier spell: item use is the
-- only activation the client never validates against caster auras.
function ConfigureTriggerItem(itemId, itemName, autoGrant)
	local id = tonumber(itemId)
	if not id or id <= 0 or id ~= math.floor(id) then return false, "invalid trigger item ID" end
	-- The item is custom, so the client cache may not have it; prefer the name the
	-- server reports for the /use macro.
	if type(itemName) ~= "string" or itemName == "" then
		itemName = WoWSpellAPI.getItemInfo and select(1, WoWSpellAPI.getItemInfo(id)) or nil
	end
	if type(itemName) ~= "string" or itemName == "" then
		-- Either the world database has no item_template row for this id, or the
		-- module has not been rebuilt with the trigger-item code.
		return false, "the server did not report a name for item " .. id
	end
	TRIGGER_ITEM_ID, TRIGGER_ITEM_NAME = id, itemName
	if autoGrant ~= nil then TRIGGER_ITEM_AUTO_GRANT = (tonumber(autoGrant) == 1) end
	TRIGGER_MACRO_COMMAND = "/use " .. itemName
	TRIGGER_MACRO_TEXT = TRIGGER_MACRO_COMMAND
	if SetTriggerItemId then SetTriggerItemId(id) end
	return true
end

function ConfigureTriggerSpell(spellId)
	local id = tonumber(spellId)
	if not id or id <= 0 or id ~= math.floor(id) then return false, "invalid trigger spell ID" end
	if not WoWSpellAPI.getSpellInfo then return false, "client spell information is unavailable" end
	local ok, spellInfo = pcall(WoWSpellAPI.getSpellInfo, id)
	local localisedName = ok and type(spellInfo) == "table" and spellInfo.name
	if not ok or type(localisedName) ~= "string" or localisedName == "" then
		return false, "trigger spell is unavailable in the client spell database"
	end
	TRIGGER_SPELL_ID, TRIGGER_SPELL_NAME = id, localisedName
	TRIGGER_MACRO_COMMAND = "/cast " .. localisedName
	TRIGGER_MACRO_TEXT = TRIGGER_MACRO_COMMAND
	return true
end

function MacroSpellName()
	return TRIGGER_SPELL_NAME
end

function IsConfiguredTriggerSpellKnown()
	local id = tonumber(TRIGGER_SPELL_ID)
	if not id or id <= 0 then return false end
	if WoWSpellAPI.isSpellKnown then
		local ok, known = pcall(WoWSpellAPI.isSpellKnown, id)
		if ok and type(known) == "boolean" then return known end
	end
	if WoWSpellAPI.isPlayerSpell then
		local ok, known = pcall(WoWSpellAPI.isPlayerSpell, id)
		if ok and type(known) == "boolean" then return known end
	end
	return Spellbook:IsKnown("#" .. tostring(id))
end

-- The server grants the item on login and recreates it during a sync when
-- auto-grant is on, so a missing item is not the client's to refuse then.
function IsConfiguredTriggerItemHeld()
	local id = tonumber(TRIGGER_ITEM_ID)
	if not id then return false end
	if TRIGGER_ITEM_AUTO_GRANT == true and (WoWItemAPI and WoWItemAPI.isCarried) and not WoWItemAPI.isCarried(id) then
		return true   -- the server will supply it
	end
	if WoWItemAPI and WoWItemAPI.isCarried then return WoWItemAPI.isCarried(id) end
	return false
end

function MacroBody(prefix, suffix)
	if not TRIGGER_MACRO_COMMAND then return nil end
	prefix, suffix = tostring(prefix or ""), tostring(suffix or "")
	if prefix == "" and suffix == "" then return TRIGGER_MACRO_COMMAND end
	return prefix .. "\n" .. TRIGGER_MACRO_COMMAND .. "\n" .. suffix
end
function CollectPrioCastMacros()
	if not WoWMacroAPI.getMacroInfo then return {} end
	local globalCount, characterCount = 0, 0
	if WoWMacroAPI.getNumMacros then
		local ok, globals, characters = pcall(WoWMacroAPI.getNumMacros)
		if ok then globalCount, characterCount = tonumber(globals) or 0, tonumber(characters) or 0 end
	end
	local total = globalCount + characterCount
	-- 3.3.5 forks differ in whether local macro IDs are compacted after the
	-- account macros or live in reserved slots. Scan the entire API index range.
	local scanTo = math.max(total, 54, 138)
	local matches = {}
	for index = 1, scanTo do
		local ok, macro = pcall(WoWMacroAPI.getMacroInfo, index)
		if ok and type(macro) == "table" and macro.name == "PrioCast" then
			local inferredLocal = (index > globalCount and index <= total) or index >= 121
			matches[#matches + 1] = { index = index, icon = macro.icon, body = macro.body, isLocal = macro.isLocal or inferredLocal }
		end
	end
	table.sort(matches, function(a, b) return a.index < b.index end)
	return matches
end
function FindCharacterMacro()
	local matches = CollectPrioCastMacros()
	for _, item in ipairs(matches) do if item.isLocal then return item.index, item.icon, matches end end
	if matches[1] then return matches[1].index, matches[1].icon, matches end
	return nil, nil, matches
end
function RemoveDuplicatePrioCastMacros()
	if not WoWMacroAPI.deleteMacro then return FindCharacterMacro() end
	for _ = 1, 18 do
		local keep, _, matches = FindCharacterMacro()
		if not keep or #matches <= 1 then return keep end
		local victim
		for i = #matches, 1, -1 do
			if matches[i].index ~= keep then victim = matches[i].index; break end
		end
		if not victim then return keep end
		local before = #matches
		local ok = pcall(WoWMacroAPI.deleteMacro, victim)
		if not ok or #CollectPrioCastMacros() >= before then return keep end
	end
	return FindCharacterMacro()
end

function WriteCharacterMacro(icon, prefix, suffix, createIfMissing)
	if not TRIGGER_MACRO_COMMAND then return false, "server trigger spell has not been received" end
	if WoWMacroAPI.inCombatLockdown and WoWMacroAPI.inCombatLockdown() then
		macroUpdatePending = { icon = icon, prefix = prefix, suffix = suffix, create = createIfMissing }
		return true, "queued until combat ends"
	end
	local index = FindCharacterMacro()
	local body = MacroBody(prefix, suffix)
	if #body > 255 then return false, "macro text exceeds WoW's 255-character limit" end
	icon = MacroIconIndex(icon)
	if index and WoWMacroAPI.editMacro then
		-- Pass WotLK's local/isLocal flags as well as the core fields; harmless
		-- on clients that ignore the trailing legacy arguments.
		local ok, result = pcall(WoWMacroAPI.editMacro, index, "PrioCast", icon, body, 1, 1)
		if ok then RemoveDuplicatePrioCastMacros(); return true end
		return false, tostring(result)
	end
	if not createIfMissing then return false, "character macro not found" end
	if not WoWMacroAPI.createMacro then return false, "macro API unavailable" end
	local ok, newIndex = pcall(WoWMacroAPI.createMacro, "PrioCast", icon, body, 1)
	if ok and newIndex and newIndex ~= 0 then RemoveDuplicatePrioCastMacros(); return true end
	return false, ok and "macro creation failed or character macro slots are full" or tostring(newIndex)
end
ApplyDefaultMacro = function() return WriteCharacterMacro(QUESTION_ICON, "", "", true) end
ApplyMacroForList = function(name)
	local meta = GetListData(name, true)
	return WriteCharacterMacro(meta.icon or QUESTION_ICON, meta.prefix or "", meta.suffix or "", true)
end
EnsureDefaultMacro = function()
	-- An existing macro remains usable while startup metadata is in flight; the
	-- details-configuration event refreshes it once the trigger ID is known.
	if FindCharacterMacro() then RemoveDuplicatePrioCastMacros(); return true end
	-- No trigger yet is a normal startup state, not a macro-update failure.
	if not TRIGGER_MACRO_COMMAND then return true, "waiting for server trigger spell" end
	return ApplyDefaultMacro()
end
ApplyQueuedMacroUpdate = function()
	-- The combat-end event fires even when no sync queued a macro write. Treat
	-- that no-op as success so it cannot surface as an "unknown error" notice.
	if not macroUpdatePending or (WoWMacroAPI.inCombatLockdown and WoWMacroAPI.inCombatLockdown()) then return true end
	local update = macroUpdatePending; macroUpdatePending = nil
	return WriteCharacterMacro(update.icon, update.prefix, update.suffix, update.create)
end
if testHooks then
	testHooks.configureTriggerSpell = ConfigureTriggerSpell
	testHooks.configureTriggerItem = ConfigureTriggerItem
end

