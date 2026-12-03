-- Data service for creating and updating saved-list synchronisation macros.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function ListSyncMacroBody(listName, prefix, suffix)
	local command = "/pclist use " .. tostring(listName or "")
	prefix, suffix = tostring(prefix or ""), tostring(suffix or "")
	if prefix == "" and suffix == "" then return command end
	return prefix .. "\n" .. command .. "\n" .. suffix
end

function CreateListSyncMacro(listName)
	if WoWMacroAPI.inCombatLockdown and WoWMacroAPI.inCombatLockdown() then return false, "leave combat before creating a macro" end
	if not WoWMacroAPI.createMacro or not WoWMacroAPI.getMacroInfo or not WoWMacroAPI.getNumMacros then return false, "macro API unavailable" end
	local meta = GetListData(listName)
	if not meta or meta.rotation == "" then return false, "saved list no longer exists" end
	local body = ListSyncMacroBody(listName, meta.syncPrefix, meta.syncSuffix)
	if #body > 255 then return false, "sync macro text exceeds WoW's 255-character macro limit" end
	local escapedName = listName:gsub("([^%w_])", "%%%1")
	local function IsThisListsUseMacro(macroText)
		macroText = tostring(macroText or ""):gsub("\r", "")
		for line in macroText:gmatch("[^\n]+") do
			local normalised = TrimLowerText(line):gsub("%s+", " ")
			if normalised:match("^/pclist%s+use%s+" .. escapedName:lower() .. "%s*$") then return true end
		end
		return false
	end
	local globalCount, characterCount = 0, 0
	local ok, globals, characters = pcall(WoWMacroAPI.getNumMacros)
	if ok then globalCount, characterCount = tonumber(globals) or 0, tonumber(characters) or 0 end
	-- Include WotLK's reserved character slots and compact-index client forks.
	local scanTo = math.max(globalCount + characterCount, 54, 138)
	local matches, names = {}, {}
	for i = 1, scanTo do
		local got, macro = pcall(WoWMacroAPI.getMacroInfo, i)
		if got and type(macro) == "table" and macro.name then
			names[i] = macro.name
			if IsThisListsUseMacro(macro.body) then matches[#matches + 1] = i end
		end
	end
	-- Keep the first body match, remove extra copies from highest index down so
	-- indices remain stable. Macro text, not a generated name, is the identity.
	if #matches > 1 and WoWMacroAPI.deleteMacro then
		for i = #matches, 2, -1 do pcall(WoWMacroAPI.deleteMacro, matches[i]) end
	end
	local existing = matches[1]
	local chosenName = existing and names[existing] or nil
	if not chosenName then
		local base = "PC_" .. listName:sub(1, 10)
		for suffix = 0, 99 do
			local candidate = base .. string.format("%02d", suffix)
			local occupied = false
			for _, macroName in pairs(names) do if macroName == candidate then occupied = true; break end end
			if not occupied then chosenName = candidate; break end
		end
	end
	if not chosenName then return false, "no unique macro name available" end
	local iconIndex = MacroIconIndex(meta.syncIcon or QUESTION_ICON)
	if existing then
		if not WoWMacroAPI.editMacro then return false, "EditMacro unavailable; refusing to create a duplicate" end
		local edited, result = pcall(WoWMacroAPI.editMacro, existing, chosenName, iconIndex, body, 1, 1)
		if edited then return true, chosenName end
		return false, tostring(result)
	end
	local created, result = pcall(WoWMacroAPI.createMacro, chosenName, iconIndex, body, 1)
	if not created or not result or result == 0 then
		return false, created and "macro creation failed or character macro slots are full" or tostring(result)
	end
	-- Guard against client/API variants returning a created slot whose body was
	-- not applied as requested; repair it rather than leave a PrioCast rotation.
	local got, createdMacro = pcall(WoWMacroAPI.getMacroInfo, result)
	if not got or not createdMacro or not IsThisListsUseMacro(createdMacro.body) then
		if not WoWMacroAPI.editMacro then return false, "created macro body could not be verified" end
		local edited, why = pcall(WoWMacroAPI.editMacro, result, chosenName, iconIndex, body, 1, 1)
		if not edited then return false, tostring(why) end
	end
	return true, chosenName
end
