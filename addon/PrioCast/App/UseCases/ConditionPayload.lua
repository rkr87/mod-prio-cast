-- Application services for preparing, validating and building rotation payloads.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

------------------------------------------------------------------------------
-- entry parsing: "[a,b][c] SpellName" -> "[a,b][c]~spellId"
------------------------------------------------------------------------------
function ParseEntry(line, resolveClientUnits)
	local rest = line
	local conds = ""

	while true do
		local ob = rest:find("^%s*%[")
		if not ob then break end
		local startBracket = rest:find("%[", ob)
		local closeBracket = rest:find("]", startBracket + 1, true)
		if not closeBracket then
			break
		end
		local inner = rest:sub(startBracket + 1, closeBracket - 1)
		local kept = {}
		for _, rawAtom in ipairs(SplitConditionAtoms(inner)) do
			local atom = TrimText(rawAtom)
			if atom ~= "" then kept[#kept + 1] = atom end
		end
		inner = table.concat(kept, ",")
		inner = ResolveClientUnitSpecs(inner, resolveClientUnits ~= false)
		if not inner then return nil end
		for spec in inner:gmatch("@([%w_]+)") do
			local low = spec:lower()
			local valid = SERVER_SPECS[low] or CLIENT_UNIT_SPECS[low]
			if low == "unit" then
				local unitName = inner:match("@unit%((.-)%)")
				valid = unitName ~= nil and #unitName >= 2 and #unitName <= 64
			elseif low == "unitguid" then
				local guid = inner:match("@unitguid%(([%x]+)%)")
				valid = guid ~= nil and #guid <= 16
			end
			if not valid then PublishApplicationNotice("error", "UI_UNSUPPORTED_TARGET", { target = "@" .. spec }); return nil end
		end
		if inner ~= "" then conds = conds .. "[" .. ResolveCondRefs(inner) .. "]" end
		rest = rest:sub(closeBracket + 1)
	end

	local spellName = TrimText(rest)
	if spellName == "" then
		PublishApplicationNotice("info", "UI_ERROR_PRIOCAST_MISSING_SPELL_NAME")
		return nil
	end

	-- Item rows carry the item id, not an on-use spell id: the server must be
	-- able to verify possession before using the trinket. Accept both forms,
	-- because validation runs against serialised rows, which are already "~i".
	local itemId = ParseItemRowToken(spellName) or ParseItemWireToken(spellName)
	if itemId then return conds .. "~i" .. itemId end

	local id = ResolveSpell(spellName)
	if not id then
		PublishApplicationNotice("info", "UI_SPELL_UNKNOWN", { spell = spellName })
		return nil
	end

	return conds .. "~" .. id
end

-- split "[a] One|[b] Two|Three" into trimmed pieces
-- (entries may be separated by '|' and/or newlines — one entry per line works too)
function SplitEntries(text)
	local out = {}
	for piece in tostring(text):gmatch("[^|\r\n]+") do
		local t = TrimText(piece)
		if t ~= "" then out[#out + 1] = t end
	end
	return out
end
function CountRotationEntries(text)
	local count = 0
	for _, piece in ipairs(SplitEntries(text)) do
		if not piece:lower():match("^%$npo%s*=") then count = count + 1 end
	end
	return count
end

------------------------------------------------------------------------------
-- assemble the wire payload from the criteria text (no press-time work left)
-- returns: payloadBody (before the .pc set prefix), or nil + prints the error
------------------------------------------------------------------------------
function BuildPayload(text, resolveClientUnits)
	local pieces = SplitEntries(text)
	if #pieces == 0 then
		PublishApplicationNotice("info", "UI_NOTHING_TO_SAVE")
		return nil
	end
	local segments, entries = {}, {}
	for _, piece in ipairs(pieces) do
		-- leading policy directive "$npo=skip" / "$npo=stop": compacted verbatim
		local dkey, dval = piece:match("^%$(%a[%w_]*)%s*=%s*(%a+)%s*$")
		if dkey then
			segments[#segments + 1] = "$" .. dkey:lower() .. "=" .. dval:lower()
		else
			local entry = ParseEntry(piece, resolveClientUnits ~= false)
			if not entry then return nil end
			segments[#segments + 1] = entry
			entries[#entries + 1] = entry
		end
	end
	if #entries > RotationEntryLimit() then
		PublishApplicationNotice("info", "UI_ROTATION_TOO_LARGE", { entries = #entries, maximum = RotationEntryLimit() })
		return nil
	end
	return table.concat(segments, "|")
end

-- manual syncs (/pclist use and the Lists tab) are rate-limited to
-- at most ONE wire message per SYNC_COOLDOWN seconds — protection against list
-- churn. Login auto-sync is exempt (a relog is not a "change").
