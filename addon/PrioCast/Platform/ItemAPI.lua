-- Platform adapter for items (equipped and bag) and vanity companions.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WoWItemAPI = WoWItemAPI or {}

-- Bag and equipment scans run on the picker and on every known-check, so keep a
-- short-lived cache that a slot change or the caller can drop.
local CACHE_SECONDS = 1
local cache = { equipped = nil, bags = nil, stamp = nil }
local function cachedNow()
	local getTime = _G.GetTime
	return type(getTime) == "function" and getTime() or nil
end
local function fresh(key, build)
	local now = cachedNow()
	if now == nil then return build() end
	if cache.stamp == nil or now - cache.stamp > CACHE_SECONDS then
		cache.equipped, cache.bags, cache.stamp = nil, nil, now
	end
	if cache[key] == nil then cache[key] = build() end
	return cache[key]
end
function WoWItemAPI.invalidate() cache.equipped, cache.bags, cache.stamp = nil, nil, nil end

local getItemInfo = BindWoWGlobal("GetItemInfo")
local getInventoryItemLink = BindWoWGlobal("GetInventoryItemLink")
local getContainerItemLink = BindWoWGlobal("GetContainerItemLink")
local getContainerNumSlots = BindWoWGlobal("GetContainerNumSlots")
local getItemSpell = BindWoWGlobal("GetItemSpell")
local getNumCompanions = BindWoWGlobal("GetNumCompanions")
local getCompanionInfo = BindWoWGlobal("GetCompanionInfo")
local callCompanion = BindWoWGlobal("CallCompanion")

-- Every equipment slot can hold an on-use item: trinkets, but also jewelcrafting
-- necklaces, signet rings, off-hand frills and engineering weapons. Rather than
-- guessing from slot numbers, the item itself is asked whether it has a use.
local EQUIPMENT_SLOTS = {}
for slot = 0, 19 do EQUIPMENT_SLOTS[#EQUIPMENT_SLOTS + 1] = slot end

-- "item:6948:0:0:0:0:0:0:0" / "|cff..|Hitem:6948:...|h[Name]|h|r" -> 6948, Name
local function parseItemLink(link)
	if type(link) ~= "string" then return nil end
	local id = tonumber(link:match("item:(%d+)"))
	if not id then return nil end
	local name = link:match("%[(.-)%]")
	return id, name
end

-- GetItemSpell answers exactly the question the picker asks: it returns the
-- spell name for anything that can be used, and nil otherwise.
--
--   GetItemSpell(6948)  -> "Hearthstone"
--   GetItemSpell(22829) -> "Healing Potion"
--   GetItemSpell(44099) -> nil
--
-- The spell id is not needed and is not wanted: 3.3.5 returns (name, rank) with
-- no id, and the item row travels as ~i<itemId> anyway, so the server resolves
-- the on-use spell itself when it casts.
local function canUse(id)
	-- The bound wrapper always exists and returns nil when the global behind it
	-- is missing, so ask the global directly to tell "no API" from "not usable".
	if not getItemSpell or type(_G.GetItemSpell) ~= "function" then return nil end
	local ok, spellName = pcall(getItemSpell, id)
	if not ok then return nil end
	if type(spellName) == "string" and spellName ~= "" then return true end
	return false
end

local function itemDetails(id, fallbackName)
	local name, icon
	if getItemInfo then
		-- GetItemInfo -> name, link, rarity, ilvl, minLevel, type, subType, stacks, equipLoc, icon
		local ok, rawName, _, _, _, _, _, _, _, _, rawIcon = pcall(getItemInfo, id)
		if ok then name, icon = rawName, rawIcon end
	end
	return { id = id, name = name or fallbackName, icon = icon, usable = canUse(id) }
end


-- Keep only the items GetItemSpell recognised. If the API could not be asked
-- at all, every answer is nil; showing an empty picker then would look broken,
-- so the scan is returned untouched. The bound wrapper always exists, so test
-- what it returned rather than the wrapper itself.
-- Only items GetItemSpell recognised are offered. No fallback: an item it
-- cannot describe is not something the rotation can use.
local function filterUsable(all)
	local kept = {}
	for _, item in ipairs(all) do
		if item.usable then kept[#kept + 1] = item end
	end
	return kept
end

local function buildEquipped()
	local results, seen = {}, {}
	for _, slot in ipairs(EQUIPMENT_SLOTS) do
		local link = getInventoryItemLink and getInventoryItemLink("player", slot)
		local id, linkedName = parseItemLink(link)
		if id and not seen[id] then
			seen[id] = true
			local details = itemDetails(id, linkedName)
			details.slot = slot
			results[#results + 1] = details
		end
	end
	return filterUsable(results)
end

local function buildBags()
	local results, seen = {}, {}
	if not (getContainerItemLink and getContainerNumSlots) then return results end
	-- An item can be worn and carried as a spare. The wire only carries the item
	-- id, so the worn copy always wins; hide the duplicate from the bag list.
	for _, item in ipairs(buildEquipped()) do seen[item.id] = true end
	-- Backpack (0) plus the four bag slots (1-4).
	for bag = 0, 4 do
		local slotCount = tonumber(getContainerNumSlots(bag)) or 0
		for slot = 1, slotCount do
			local link = getContainerItemLink(bag, slot)
			local id, linkedName = parseItemLink(link)
			if id and not seen[id] then
				seen[id] = true
				local details = itemDetails(id, linkedName)
				details.bag, details.slot = bag, slot
				results[#results + 1] = details
			end
		end
	end
	results = filterUsable(results)
	table.sort(results, function(a, b)
		return tostring(a.name or ""):lower() < tostring(b.name or ""):lower()
	end)
	return results
end

function WoWItemAPI.enumerateEquipped() return fresh("equipped", buildEquipped) end
function WoWItemAPI.enumerateBags() return fresh("bags", buildBags) end

function WoWItemAPI.isEquipped(itemId)
	itemId = tonumber(itemId)
	if not itemId then return false end
	for _, item in ipairs(WoWItemAPI.enumerateEquipped()) do
		if item.id == itemId then return true end
	end
	return false
end

-- Companions: vanity pets and mounts only. Hunter pets are a summon and stay
-- spell rows, so they are deliberately not listed here.
function WoWItemAPI.enumerateCompanions()
	local results = {}
	if not (getNumCompanions and getCompanionInfo) then return results end
	local function add(kind, index)
		-- GetCompanionInfo -> name, icon, spellId (the summon spell), ...
		local ok, name, icon, spellId = pcall(getCompanionInfo, kind, index)
		if ok and name then
			results[#results + 1] = { kind = kind, index = index, name = name, icon = icon, spellId = tonumber(spellId) }
		end
	end
	local count = tonumber(getNumCompanions("CRITTER")) or 0
	for index = 1, count do add("CRITTER", index) end
	count = tonumber(getNumCompanions("MOUNT")) or 0
	for index = 1, count do add("MOUNT", index) end
	table.sort(results, function(a, b)
		if a.kind ~= b.kind then return a.kind < b.kind end
		return tostring(a.name or ""):lower() < tostring(b.name or ""):lower() or false
	end)
	return results
end

function WoWItemAPI.callCompanion(kind, index)
	if not callCompanion then return false end
	local ok = pcall(callCompanion, kind, index)
	return ok == true
end
