-- Data model and cache for spellbook entries and rank resolution.

_G.PrioCastModules = _G.PrioCastModules or {}

local Spellbook = {}

-- WotLK clients do not consistently expose DBC/cache icons for unlearned
-- abilities via GetSpellInfo(name). A separate versioned catalogue owns class,
-- acquisition source, minimum acquisition level, and icon fallback metadata.
local UNKNOWN_SPELL_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
-- Published so tooltip and macro code can tell a real icon from the placeholder.
_G.PrioCastModules.UnknownSpellIcon = UNKNOWN_SPELL_ICON
local CLASS_SPELL_CATALOGUE = _G.PrioCastModules.ClassSpellCatalogue or {}
local CLASS_SPELLS_BY_NAME, CLASS_SPELLS_BY_ID = {}, {}

for _, item in ipairs(CLASS_SPELL_CATALOGUE) do
	local key = type(item.name) == "string" and item.name:lower() or nil
	if key then
		CLASS_SPELLS_BY_NAME[key] = CLASS_SPELLS_BY_NAME[key] or {}
		CLASS_SPELLS_BY_NAME[key][#CLASS_SPELLS_BY_NAME[key] + 1] = item
	end
	if type(item.id) == "number" then CLASS_SPELLS_BY_ID[item.id] = item end
end

local function findClassSpell(name, classToken)
	local candidates = CLASS_SPELLS_BY_NAME[tostring(name or ""):lower()]
	if not candidates then return nil, false end
	local found
	for _, item in ipairs(candidates) do
		if not classToken or item.class == classToken then
			if not found or item.level < found.level or (item.level == found.level and item.id < found.id) then
				found = item
			end
		end
	end
	return found, true
end

local function copySpellMetadata(item)
	if not item then return nil end
	local copy = {}
	for key, value in pairs(item) do
		if type(value) == "table" then
			copy[key] = {}
			for index, nestedValue in ipairs(value) do copy[key][index] = nestedValue end
		else
			copy[key] = value
		end
	end
	return copy
end

local function parseSpellId(link, returnedId)
	local id = tonumber(returnedId)
	if (not id or id <= 0 or id ~= math.floor(id)) and type(link) == "string" then
		id = tonumber(link:match("spell:(%d+)"))
	end
	if not id or id <= 0 or id ~= math.floor(id) then return nil end
	return id
end

function Spellbook.new(api)
	api = api or {}
	local trim = api.trim
	if type(trim) ~= "function" then error("Spellbook.new requires the shared trim utility") end
	local service = {
		api = api,
		highestRank = {},
		catalogue = {},
		knownIds = {},
	}

	function service:Scan()
		for key in pairs(self.highestRank) do self.highestRank[key] = nil end
		for key in pairs(self.catalogue) do self.catalogue[key] = nil end
		for key in pairs(self.knownIds) do self.knownIds[key] = nil end

		if not self.api.getNumTabs then return 0, 0, "GetNumSpellTabs missing on this client" end
		if not self.api.getTabInfo then return 0, 0, "GetSpellTabInfo missing on this client" end
		if not self.api.getSpellLink then return 0, 0, "GetSpellLink missing on this client" end

		local tabsOk, numTabs = pcall(self.api.getNumTabs)
		if not tabsOk or type(numTabs) ~= "number" or numTabs < 0 then
			return 0, 0, "GetNumSpellTabs failed on this client"
		end

		local resolved, failed = 0, 0
		for tab = 1, numTabs do
			local tabOk, tabInfo = pcall(self.api.getTabInfo, tab)
			if not tabOk or type(tabInfo) ~= "table" then
				failed = failed + 1
			else
				local offset, numSlots = tabInfo.offset, tabInfo.count
				local tabName = type(tabInfo.name) == "string" and tabInfo.name or ""
				for slotIndex = 1, numSlots do
					local slot = offset + slotIndex
					local linkOk, linkInfo = pcall(self.api.getSpellLink, slot, "spell")
					local id = linkOk and type(linkInfo) == "table" and parseSpellId(linkInfo.link, linkInfo.id) or nil
					local link = linkInfo and linkInfo.link
					if not id then
						failed = failed + 1
					else
						self.knownIds[id] = true
						local name, rankText, icon
						if self.api.getSpellInfo then
							local infoOk, info = pcall(self.api.getSpellInfo, id)
							if infoOk and type(info) == "table" then
								name, rankText, icon = info.name, info.rank, info.icon
							end
						end
						if (type(name) ~= "string" or name == "") and type(link) == "string" then
							name = link:match("|h%[(.-)%]|h")
						end
						if type(name) == "string" and name ~= "" then
							resolved = resolved + 1
							local rank = rankText and tonumber(tostring(rankText):match("(%d+)%s*$")) or 0
							local key = name:lower()
							local previous = self.highestRank[key]
							if not previous or rank > previous.rank or (rank == previous.rank and id > previous.id) then
								-- The slot is the index IsPassiveSpell needs; it cannot take
								-- a spell id on 3.3.5a.
								self.highestRank[key] = { id = id, rank = rank, name = name, icon = icon, tab = tabName, slot = slot }
							end
						else
							failed = failed + 1
						end
					end
				end
			end
		end

		for _, item in pairs(self.highestRank) do self.catalogue[#self.catalogue + 1] = item end
		table.sort(self.catalogue, function(a, b) return a.name:lower() < b.name:lower() end)
		return resolved, failed
	end

	function service:Resolve(name, savedIds)
		name = trim(name)
		if name == "" then return nil end
		local explicit = name:match("^#(%d+)$")
		if explicit then return tonumber(explicit) end
		if tonumber(name) then return tonumber(name) end
		local key = name:lower()
		-- Account-wide saved IDs can belong to another character with a higher
		-- rank. Prefer this character's scanned spellbook so imports/known-state
		-- checks don't disable spells that this character has learned.
		local entry = self.highestRank[key]
		if entry then return entry.id end
		local saved = savedIds and savedIds[key]
		return saved and tonumber(saved) or nil
	end

	function service:IsKnown(name, savedIds)
		local id = self:Resolve(name, savedIds)
		return id ~= nil and self.knownIds[tonumber(id)] == true
	end

	function service:GetHighestRank(name)
		return self.highestRank[trim(name):lower()]
	end

	function service:GetCatalogue()
		return self.catalogue
	end

	-- Learned spells plus the player's own class spells from the acquisition
	-- catalogue, so a spell the character has not trained yet can still be added
	-- to a rotation. Unlearnt entries are flagged and carry their level, which is
	-- what the picker and the row tooltip report. Other classes never appear.
	function service:GetOfferableCatalogue()
		local combined, seen = {}, {}
		for _, item in ipairs(self.catalogue) do
			seen[item.name:lower()] = true
			combined[#combined + 1] = item
		end
		local classToken = self.api.getClass and self.api.getClass()
		for _, item in ipairs(CLASS_SPELL_CATALOGUE) do
			if (not classToken or item.class == classToken) and not seen[item.name:lower()] then
				seen[item.name:lower()] = true
				local copy = copySpellMetadata(item)
				-- Catalogue rows carry no spellbook slot. They are spells this
				-- character has not learnt, so the passive and profession checks have
				-- nothing to read and they stay offerable.
				copy.unlearnt = true
				combined[#combined + 1] = copy
			end
		end
		table.sort(combined, function(a, b) return tostring(a.name):lower() < tostring(b.name):lower() end)
		return combined
	end

	function service:GetClassSpellMetadata(spellNameOrId, classToken)
		local byId = tonumber(tostring(spellNameOrId or ""):match("^#?(%d+)$"))
		local item = byId and CLASS_SPELLS_BY_ID[byId] or nil
		if not item then
			local classSpell
			classSpell = findClassSpell(spellNameOrId, classToken or (self.api.getClass and self.api.getClass()))
			item = classSpell
		end
		if item and classToken and item.class ~= classToken then return nil end
		return copySpellMetadata(item)
	end

	function service:GetClassSpellCatalogue()
		local snapshot = {}
		for index, item in ipairs(CLASS_SPELL_CATALOGUE) do snapshot[index] = copySpellMetadata(item) end
		return snapshot
	end

	function service:GetHighestRankSnapshot()
		local snapshot = {}
		for key, value in pairs(self.highestRank) do snapshot[key] = { id = value.id, rank = value.rank, name = value.name, icon = value.icon } end
		return snapshot
	end

	function service:GetCacheSize()
		local count = 0
		for _ in pairs(self.highestRank) do count = count + 1 end
		return count
	end

	function service:GetDisplayData(spellText, savedIds)
		spellText = trim(spellText)
		if spellText == "" then return nil, nil, nil, nil, nil end
		-- Item rows ("item:<id>") display the item, not a spell.
		local itemId = spellText:match("^item:(%d+)$")
		if itemId then
			local name, icon
			if self.api.getItemInfo then
				local ok, info = pcall(self.api.getItemInfo, tonumber(itemId))
				if ok and type(info) == "table" then name, icon = info.name, info.icon end
			end
			return tonumber(itemId), name, nil, icon, nil
		end
		local spellId = self:Resolve(spellText, savedIds)
		local spellName, rank, icon
		local function readInfo(arg)
			if not self.api.getSpellInfo then return end
			local ok, info = pcall(self.api.getSpellInfo, arg)
			if ok and type(info) == "table" and info.name then
				spellName = spellName or info.name
				rank = rank or info.rank
				icon = icon or info.icon
			end
		end
		if spellId then readInfo(spellId) end
		-- GetSpellInfo may resolve client DBC/cache data even for unlearned spells.
		if not spellName or not icon then readInfo(spellText) end
		local catalogue = self.highestRank[spellText:lower()]
		if catalogue then
			spellName = spellName or catalogue.name
			rank = rank or (catalogue.rank and catalogue.rank > 0 and ("Rank " .. catalogue.rank) or nil)
			icon = icon or catalogue.icon
			spellId = spellId or catalogue.id
		end
		-- GetSpellInfo resolves name and rank from the DBC even for a spell this
		-- character has not learnt, but it never returns the icon for one. The
		-- texture lookup answers by id or name and does, which is the only way an
		-- unlearnt tooltip gets the icon a learnt one shows.
		if not icon and self.api.getSpellTexture then
			local ok, texture = pcall(self.api.getSpellTexture, spellId or spellText)
			if ok and texture then icon = texture end
		end
		local classToken = self.api.getClass and self.api.getClass()
		local classSpell, isClassSpell = findClassSpell(spellText, classToken)
		local requestedId = tonumber(spellText:match("^#?(%d+)$"))
		if not classSpell and requestedId then
			local byId = CLASS_SPELLS_BY_ID[requestedId]
			if byId and (not classToken or byId.class == classToken) then classSpell = byId end
			isClassSpell = byId ~= nil
		end
		if isClassSpell then
			if not classSpell then
				-- The catalogue is authoritative for class eligibility, even if a
				-- client fork returns another class's DBC icon for the same name.
				icon = nil
			else
				-- Ids and catalogue metadata only. The name always comes from the
				-- client so it reads in the player's own language; the catalogue's
				-- name is a last resort for a client that answers nothing.
				spellId = spellId or classSpell.id
				if not spellName or spellName == "" then
					readInfo(classSpell.id or spellText)
					spellName = spellName or classSpell.name or spellText
				end
				rank = rank or (classSpell.rank and ("Rank " .. tostring(classSpell.rank)) or nil)
				icon = icon or classSpell.icon
			end
		end
		local link
		if self.api.getSpellLink then
			local ok, linkInfo = pcall(self.api.getSpellLink, spellText, rank)
			if ok and type(linkInfo) == "table" then link = linkInfo.link end
			if not spellId then spellId = parseSpellId(link, linkInfo and linkInfo.id) end
		end
		if not link and spellId then link = "spell:" .. tostring(spellId) end
		return spellId, spellName, rank, icon, link
	end

	function service:GetDisplayIcon(spellText, savedIds)
		local _, _, _, icon = self:GetDisplayData(spellText, savedIds)
		return icon or UNKNOWN_SPELL_ICON
	end

	return service
end

_G.PrioCastModules.Spellbook = Spellbook
