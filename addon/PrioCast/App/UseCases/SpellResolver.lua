-- Application operations for resolving spells and presenting spellbook status.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function ScanSpellbook()
	local resolved, failed, issue = ApplicationPorts.spellbook.scan()
	if issue then
		PublishApplicationNotice("info", "UI_SPELLBOOK_SCAN_UNAVAILABLE", { issue = issue })
		return
	end
	dprint("Spellbook scan completed; resolved:", resolved, "unresolved:", failed)
	return resolved
end

local function savedSpellIds()
	local ids = GetAccountPreference("spellIds")
	if type(ids) ~= "table" then ids = {}; SetAccountPreference("spellIds", ids) end
	return ids
end
function ResolveSpell(name)
	return ApplicationPorts.spellbook.resolve(name, savedSpellIds())
end
-- Resolve an equipped/bag item name to its item id for the isequipped condition.
function ResolveEquippedItemRef(name)
	name = TrimLowerText(name or "")
	if name == "" then return nil end
	for _, item in ipairs((ApplicationPorts.items.equipped and ApplicationPorts.items.equipped()) or {}) do
		if tostring(item.name or ""):lower() == name then return item.id end
	end
	for _, item in ipairs((ApplicationPorts.items.bags and ApplicationPorts.items.bags()) or {}) do
		if tostring(item.name or ""):lower() == name then return item.id end
	end
	return nil
end
-- True when the player is carrying the item right now (worn or in a bag).
-- An item row whose item has been used up is still a valid rotation row; the
-- row is simply skipped at cast time until more are acquired.
function IsItemCarried(itemId)
	if not itemId then return false end
	if ApplicationPorts.items and ApplicationPorts.items.isEquipped then
		if ApplicationPorts.items.isEquipped(itemId) then return true end
	end
	for _, item in ipairs((ApplicationPorts.items and ApplicationPorts.items.bags and ApplicationPorts.items.bags()) or {}) do
		if item.id == itemId then return true end
	end
	return false
end

function IsSpellKnown(spell)
	-- Saved lists persist the wire form ("~i<id>"), drafts and the editor use
	-- "item:<id>"; both name the same item.
	local itemId = ParseItemRowToken(spell) or ParseItemWireToken(spell)
	if itemId then return IsItemCarried(itemId) end
	return ApplicationPorts.spellbook.isKnown(spell, savedSpellIds())
end

-- A row stays in the rotation when its item is missing; it is not an error like
-- an unlearnt spell, so it gets its own predicate for the warning border.
function IsItemRowMissingItem(spell)
	local itemId = ParseItemRowToken(spell) or ParseItemWireToken(spell)
	if not itemId then return false end
	return not IsItemCarried(itemId)
end

-- One question for every caller that decides whether a row may stay enabled:
-- "can this row be kept?" A missing item can; an unlearnt spell cannot.
function RowIsUsable(spell)
	return IsSpellKnown(spell) or IsItemRowMissingItem(spell)
end
function GetSpellDisplayData(spell)
	return ApplicationPorts.spellbook.displayData(spell, savedSpellIds())
end
function GetSpellDisplayIcon(spell)
	return ApplicationPorts.spellbook.displayIcon(spell, savedSpellIds())
end
-- The label a row shows. Item rows read "item:<id>" on the wire but must
-- display the item's name, exactly as a spell row displays its spell name.
function SpellRowLabel(spell)
	local text = TrimText(spell or "")
	local itemId = ParseItemRowToken(text) or ParseItemWireToken(text)
	if itemId then
		local _, name = GetSpellDisplayData(ItemRowToken(itemId))
		if type(name) == "string" and name ~= "" then return name end
		return "item #" .. tostring(itemId)
	end
	return text
end
function GetHighestSpellRank(spell) return ApplicationPorts.spellbook.highestRank(spell) end
function GetSpellCatalogue() return ApplicationPorts.spellbook.catalogue() end
-- The picker search covers the class catalogue too, so a not-yet-trained class
-- spell can be found by name. Other classes never enter the list.
local function GetPickerCatalogue()
	local port = ApplicationPorts.spellbook.offerableCatalogue
	return (port and port()) or GetSpellCatalogue()
end

function SearchSpellCatalogue(query)
	query = TrimLowerText(query)
	local results = {}
	for _, item in ipairs(GetPickerCatalogue()) do
		if query == "" or item.name:lower():find(query, 1, true) then results[#results + 1] = item end
	end
	return results
end

-- Normalise imported spell-ID rows to spell names when the client has name data.
-- Names resolve to the character's highest learned rank on later syncs; unresolved
-- IDs remain explicit so unknown spells are still retained locally.
-- An item row is stored as "item:<id>" and travels as "~i<id>"; both are valid
-- row names even though the wire form carries characters a spell name cannot.
function ParseItemWireToken(spell)
	local id = tostring(spell or ""):match("^~i(%d+)$")
	return id and tonumber(id) or nil
end

function ResolveImportedSpellNames(rows)
	local function spellNameForId(idText)
		local id = tonumber(idText)
		if not id or not ApplicationPorts.getSpellInfo then return nil end
		local ok, info = pcall(ApplicationPorts.getSpellInfo, id)
		local name = ok and type(info) == "table" and info.name
		if ok and type(name) == "string" and name ~= "" and ValidSpellName(name) then
			local ids = savedSpellIds()
			ids[name:lower()] = id
			return name
		end
		return nil
	end
	for _, row in ipairs(type(rows) == "table" and rows or {}) do
		local token = TrimText(row.spell or "")
		-- "~i<id>" is the wire form; the editor and saved drafts use "item:<id>".
		local wireItemId = ParseItemWireToken(token)
		if wireItemId then row.spell = ItemRowToken(wireItemId) end
		local idText = token:match("^#?(%d+)$")
		if idText then row.spell = spellNameForId(idText) or row.spell end
		-- Aura and spell condition references are saved as readable names too;
		-- ResolveCondRefs converts them back to IDs for the wire payload at sync.
		if type(row.conditions) == "string" then
			local function readableRef(ref)
				local trimmed = ref:match("^%s*(.-)%s*$") or ref
				local core, suffix = trimmed:match("^(.-)([<>]=?=?%-?[%d%.]+)$")
				if core then trimmed = core end
				local conditionId = trimmed:match("^#?(%d+)$")
				local name = conditionId and spellNameForId(conditionId)
				return name and (name .. (suffix or "")) or ref
			end
			row.conditions = row.conditions:gsub("([%a_][%w_]*%([^)]*%):)([^,%[%]]+)", function(prefix, ref)
				local field = prefix:match("^([%a_][%w_]*)")
				if field ~= "aura" and field ~= "auratime" then return prefix .. ref end
				return prefix .. readableRef(ref)
			end)
			row.conditions = row.conditions:gsub("([%a_][%w_]*:)([^,%[%]]+)", function(prefix, ref)
				local field = prefix:sub(1, -2):lower()
				if field ~= "ready" and field ~= "usable" then return prefix .. ref end
				return prefix .. readableRef(ref)
			end)
		end
	end
	return rows
end

-- Item rows are stored as "item:<itemId>" so they survive save/load alongside
-- spell names. The wire form is "~i<itemId>".
ITEM_ROW_PREFIX = "item:"

function ItemRowToken(itemId)
	local id = tonumber(itemId)
	if not id or id <= 0 then return nil end
	return ITEM_ROW_PREFIX .. tostring(math.floor(id))
end

function ParseItemRowToken(spell)
	local id = tostring(spell or ""):match("^item:(%d+)$")
	return id and tonumber(id) or nil
end

function IsItemRow(spell)
	return ParseItemRowToken(spell) ~= nil
end

function ValidSpellName(spell)
	spell = TrimText(spell or "")
	if ParseItemWireToken(spell) then return true end
	if IsItemRow(spell) then return true end
	return spell ~= "" and #spell <= 80 and not spell:find('[|%[%]~\r\n]')
end

-- Rewrite canonical aura and spell references to IDs for the server payload; leave unresolved names intact.
function ResolveCondRefs(cond)
	cond = cond:gsub("(isequipped):([^,%[%]]+)", function(field, ref)
		local trimmed = ref:match("^%s*(.-)%s*$")
		if trimmed:match("^[%d#]") then return field .. ":" .. trimmed end
		local id = ResolveEquippedItemRef(trimmed)
		return id and (field .. ":#" .. id) or (field .. ":" .. trimmed)
	end)
	cond = cond:gsub(":([^,%[%]]+)", function(ref)
		local trimmed = ref:match("^%s*(.-)%s*$")
		if trimmed:match("^[%d#]") then
			return ":" .. trimmed
		end
		local id = ResolveSpell(trimmed)
		if id then
			return ":#" .. id
		end
		return ":" .. trimmed  -- leave for server-side AURA_ALIASES lookup
	end)
	return cond
end

