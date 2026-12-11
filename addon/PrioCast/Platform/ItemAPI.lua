-- Platform adapter for items the player is wearing or carrying.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WoWItemAPI = WoWItemAPI or {}

-- Scans run on every known-check; the cache is dropped on a slot change.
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

-- Any equipment slot can hold an on-use item, so ask the item, not the slot.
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

-- Names an on-use spell or nil. 3.3.5 returns no spell id, and the wire form
-- carries the item id, so the server resolves the spell when it casts.
local function canUse(id)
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

-- Raw slot scan: the picker lists only items GetItemSpell can describe, and the
-- custom trigger item is deliberately not among them.
function WoWItemAPI.isCarried(itemId)
	local want = tonumber(itemId)
	if not want then return false end
	for _, slot in ipairs(EQUIPMENT_SLOTS) do
		local id = parseItemLink(getInventoryItemLink and getInventoryItemLink("player", slot))
		if id == want then return true end
	end
	if not (getContainerItemLink and getContainerNumSlots) then return false end
	for bag = 0, 4 do
		local slotCount = tonumber(getContainerNumSlots(bag)) or 0
		for slot = 1, slotCount do
			local id = parseItemLink(getContainerItemLink(bag, slot))
			if id == want then return true end
		end
	end
	return false
end

function WoWItemAPI.isEquipped(itemId)
	itemId = tonumber(itemId)
	if not itemId then return false end
	for _, item in ipairs(WoWItemAPI.enumerateEquipped()) do
		if item.id == itemId then return true end
	end
	return false
end

