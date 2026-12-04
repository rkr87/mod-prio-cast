-- Application rotation-row operations for copying, availability and serialisation.

_G.PrioCastModules = _G.PrioCastModules or {}

local RotationRows = {}

function RotationRows.new(dependencies)
	local deps = dependencies or {}
	local trim = deps.trim or TrimText
	local isSpellKnown = deps.isSpellKnown or function() return false end
	local parseItemRowToken = deps.parseItemRowToken or function() return nil end
	local rowItemMissing = deps.rowMissingItem or function() return false end
	local entryLimit = deps.entryLimit or function() return 32 end
	local splitGroups = deps.splitConditionGroups or function(value) return { value } end
	local splitAtoms = deps.splitConditionAtoms or function(value) return { value } end
	local service = {}

	local function serverDisabled(row)
		return GetServerDisabledRuleWarning and GetServerDisabledRuleWarning(row).any or false
	end

	function service:Copy(rows)
		local copy = {}
		for _, row in ipairs(type(rows) == "table" and rows or {}) do
			if type(row) == "table" then
				copy[#copy + 1] = {
					spell = trim(row.spell),
					conditions = tostring(row.conditions or ""),
					target = tostring(row.target or ""),
					enabled = row.enabled ~= false,
					forcedDisabled = row.forcedDisabled == true,
				}
			end
		end
		return copy
	end

	function service:CountEnabled(rows)
		local count = 0
		for _, row in ipairs(rows or {}) do
			local known = trim(row.spell) ~= "" and (isSpellKnown(row.spell) or rowItemMissing(row.spell))
			if row.enabled ~= false and known and not serverDisabled(row) then
				count = count + 1
			end
		end
		return count
	end

	function service:Initialise(rows)
		local normalised, enabledCount = self:Copy(rows), 0
		for _, row in ipairs(normalised) do
			local hasSpell = trim(row.spell) ~= ""
			-- A missing item is not a reason to disable the row: it keeps its place
			-- and is skipped at cast time. Only an unlearnt spell disables.
			local known = hasSpell and (isSpellKnown(row.spell) or rowItemMissing(row.spell))
			row.forcedDisabled = hasSpell and not known or false
			if not known then
				row.enabled = false
			elseif row.enabled ~= false then
				if not serverDisabled(row) and enabledCount < entryLimit() then
					row.enabled = true
					enabledCount = enabledCount + 1
				else
					row.enabled = false
				end
			end
		end
		return normalised
	end

	function service:Serialise(rows, mode, enabledOnly)
		local entries = {}
		mode = mode or "default"
		if mode == "stop" then entries[#entries + 1] = "$npo=stop" end
		for _, row in ipairs(rows or {}) do
			local spell, conditions, target = trim(row.spell), trim(row.conditions), trim(row.target)
			local blocked = enabledOnly and serverDisabled(row)
			-- An item row stays serialisable when the item has been used up: the
			-- row is kept and skipped at cast time, not dropped from the list.
			local known = isSpellKnown(spell) or rowItemMissing(spell)
			local include = spell ~= "" and not blocked and (not enabledOnly or (row.enabled ~= false and known))
			if include then
				local atomsByGroup = {}
				for _, group in ipairs(splitGroups(conditions)) do
					local atoms = {}
					for _, rawAtom in ipairs(splitAtoms(group)) do
						local atom = trim(rawAtom)
						if atom ~= "" then atoms[#atoms + 1] = atom end
					end
					if #atoms > 0 then atomsByGroup[#atomsByGroup + 1] = atoms end
				end
				if target ~= "" and target ~= "default" then
					if #atomsByGroup == 0 then atomsByGroup[1] = {} end
					local namedUnit = target:match("^unit:(.+)$")
					local targetSpec = namedUnit and ("unit(" .. (namedUnit:find("%s") and ('"' .. namedUnit .. '"') or namedUnit) .. ")") or target
					atomsByGroup[1][#atomsByGroup[1] + 1] = "@" .. targetSpec
				end
				local prefix = ""
				for _, atoms in ipairs(atomsByGroup) do prefix = prefix .. "[" .. table.concat(atoms, ",") .. "]" end
				local itemId = parseItemRowToken(spell)
				entries[#entries + 1] = prefix .. (itemId and ("~i" .. itemId) or spell)
			end
		end
		return table.concat(entries, "|")
	end

	return service
end

_G.PrioCastModules.RotationRows = RotationRows
