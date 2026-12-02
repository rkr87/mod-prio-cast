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
function IsSpellKnown(spell)
	return ApplicationPorts.spellbook.isKnown(spell, savedSpellIds())
end
function GetSpellDisplayData(spell)
	return ApplicationPorts.spellbook.displayData(spell, savedSpellIds())
end
function GetSpellDisplayIcon(spell)
	return ApplicationPorts.spellbook.displayIcon(spell, savedSpellIds())
end
function GetHighestSpellRank(spell) return ApplicationPorts.spellbook.highestRank(spell) end
function GetSpellCatalogue() return ApplicationPorts.spellbook.catalogue() end
function SearchSpellCatalogue(query)
	query = TrimLowerText(query)
	local results = {}
	for _, item in ipairs(GetSpellCatalogue()) do
		if query == "" or item.name:lower():find(query, 1, true) then results[#results + 1] = item end
	end
	return results
end

-- Normalise imported spell-ID rows to spell names when the client has name data.
-- Names resolve to the character's highest learned rank on later syncs; unresolved
-- IDs remain explicit so unknown spells are still retained locally.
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

function ValidSpellName(spell)
	spell = TrimText(spell or "")
	return spell ~= "" and #spell <= 80 and not spell:find('[|%[%]~\r\n]')
end

-- Rewrite canonical aura and spell references to IDs for the server payload; leave unresolved names intact.
function ResolveCondRefs(cond)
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

