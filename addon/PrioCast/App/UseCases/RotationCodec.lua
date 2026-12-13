-- Application services for parsing, validating, importing and exporting rotations.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local function SplitRotationRowPieces(text)
	local pieces, start, inQuotes, i, n = {}, 1, false, 1, #text
	while i <= n do
		local c = text:sub(i, i)
		if c == '"' then
			inQuotes = not inQuotes
			i = i + 1
		elseif not inQuotes and (c == "|" or c == "\r" or c == "\n") then
			if i > start then pieces[#pieces + 1] = text:sub(start, i - 1) end
			i = i + 1
			start = i
		else
			i = i + 1
		end
	end
	if n >= start then pieces[#pieces + 1] = text:sub(start) end
	return pieces
end

ParseRotationText = function(text)
	local rows = {}
	local mode = "skip"
	local cleanText = StripWowLinks(tostring(text or ""))
	for _, rawPiece in ipairs(SplitRotationRowPieces(cleanText)) do
		local piece = TrimText(rawPiece)
		local dk, dv = piece:match("^%$(%a[%w_]*)%s*=%s*(%a+)$")
		if dk and dk:lower() == "npo" and (dv:lower() == "skip" or dv:lower() == "stop") then
			mode = dv:lower()
		else
			local condGroups, target = {}, ""
			local rest = piece
			while true do
				local open = rest:find("^%s*%[")
				if not open then break end
				local a = rest:find("%[", open)
				local b = rest:find("]", a + 1, true)
				if not b then break end
				local inner, groupParts = rest:sub(a + 1, b - 1), {}
				for _, rawPart in ipairs(SplitConditionAtoms(inner)) do
					local part = TrimText(rawPart)
					local spec = part:match("^@([%w]+)$")
					local unitName = part:match("^@unit%((.-)%)$")
					if unitName then
						unitName = unitName:gsub('^"(.*)"$', "%1")
						if unitName ~= "" then target = "unit:" .. unitName end
					elseif spec then target = spec:lower()
					elseif part ~= "" then groupParts[#groupParts + 1] = part end
				end
				if #groupParts > 0 then condGroups[#condGroups + 1] = table.concat(groupParts, ",") end
				rest = rest:sub(b + 1)
			end
			local spell = TrimText(rest)
			if spell ~= "" then rows[#rows + 1] = { spell = spell, conditions = table.concat(condGroups, " OR "), target = target } end
		end
	end
	if #rows == 0 then rows[1] = { spell = "", conditions = "", target = "" } end
	return rows, mode
end

RotationRows = _G.PrioCastModules.RotationRows.new({
	trim = TrimText,
	isSpellKnown = IsSpellKnown,
	rowMissingItem = IsItemRowMissingItem,
	parseItemRowToken = ParseItemRowToken,
	entryLimit = RotationEntryLimit,
	splitConditionGroups = SplitConditionGroups,
	splitConditionAtoms = SplitConditionAtoms,
})

CopyRotationRows = function(rows) return RotationRows:Copy(rows) end
CountEnabledRows = function(rows) return RotationRows:CountEnabled(rows) end
InitialiseRotationRows = function(rows) return RotationRows:Initialise(rows) end
SerialiseRotationRows = function(rows, mode, enabledOnly)
	return RotationRows:Serialise(rows, mode, enabledOnly)
end

local function RotationImportError(key, parameters) return nil, nil, { localisationKey = key, parameters = parameters } end
function ValidateRotationImport(text)
	text = TrimText(text)
	if text == "" then return RotationImportError("IMPORT_PASTE_TEXT_FIRST") end
	local rows, mode = ParseRotationText(text)
	ResolveImportedSpellNames(rows)
	if #rows == 0 or (#rows == 1 and TrimText(rows[1].spell) == "") then return RotationImportError("IMPORT_NO_ROTATION_ENTRIES") end
	if #rows > GetLocalRotationLimit() then return RotationImportError("UI_ROTATION_IMPORT_LIMIT", { limit = GetLocalRotationLimit() }) end
	local enabledCount = 0
	for i, row in ipairs(rows) do
		if not row.spell or TrimText(row.spell) == "" then return RotationImportError("UI_IMPORT_ENTRY_NO_SPELL", { entry = i }) end
		if not ValidSpellName(row.spell) then return RotationImportError("UI_IMPORT_ENTRY_INVALID_SPELL", { entry = i }) end
		-- Importing a list must not disable rows for items the player has not
		-- picked up yet; only an unlearnt spell does that.
		local known = RowIsUsable(row.spell)
		row.forcedDisabled = not known
		row.enabled = known and enabledCount < RotationEntryLimit()
		if row.enabled then enabledCount = enabledCount + 1 end
		if row.target ~= "" and not SERVER_SPECS[row.target] and not CLIENT_UNIT_SPECS[row.target] and not ValidUnitTarget(row.target) then return RotationImportError("UI_IMPORT_ENTRY_UNSUPPORTED_TARGET", { entry = i, target = row.target }) end
		local _, conditionValid, conditionError = SplitConditionGroups(row.conditions or "")
		if not conditionValid then return RotationImportError("UI_IMPORT_ENTRY_INVALID_CONDITIONS", { entry = i, reason = conditionError or { localisationKey = "CONDITION_SYNTAX_CHECK_HINT" } }) end
		local explanationValid = ValidateConditionExpression(row.conditions or "")
		if not explanationValid then return RotationImportError("UI_IMPORT_ENTRY_UNKNOWN_CONDITION", { entry = i }) end
	end
	local enabledText = SerialiseRotationRows(rows, mode, true)
	if CountRotationEntries(enabledText) > 0 and not BuildPayload(enabledText, false) then
		return RotationImportError("IMPORT_ENABLED_PAYLOAD_VALIDATION_FAILED")
	end
	return rows, mode
end
function RowReferencesFocus(row)
	if TrimLowerText(row and row.target or "") == "focus" then return true end
	local conditions = tostring(row and row.conditions or ""):lower()
	return conditions:find("@focus[%W]") ~= nil or conditions:sub(-6) == "@focus"
end
function RotationReferencesFocus(rows)
	-- Every row counts, disabled ones included: a focus reference is a fact about
	-- the rotation, and an unlearnt spell disables its row without removing it.
	for _, row in ipairs(type(rows) == "table" and rows or {}) do
		if RowReferencesFocus(row) then return true end
	end
	return false
end
function FocusUnitAvailable() return ApplicationPorts.unitExists and ApplicationPorts.unitExists("focus") or false end
local RowUsesFocus = RowReferencesFocus

BuildStoredSyncText = function(text, rows)
	local parsedRows, mode = ParseRotationText(text or "")
	local inputRows = rows or parsedRows
	local focusAvailable = ApplicationPorts.unitExists and ApplicationPorts.unitExists("focus") or false
	local omittedFocusRows, omittedInvalidRows, candidateCount = 0, 0, 0
	for _, row in ipairs(inputRows) do
		-- A row whose item is not carried stays eligible: it is skipped at cast
		-- time, not dropped from the rotation the player saved.
		local knownEnabled = row.enabled ~= false and TrimText(row.spell or "") ~= ""
			and (IsSpellKnown(row.spell) or IsItemRowMissingItem(row.spell))
		local blocked = GetServerDisabledRuleWarning and GetServerDisabledRuleWarning(row).any
		local unavailableFocus = knownEnabled and not blocked and not focusAvailable and RowUsesFocus(row)
		local invalid = GetInvalidConditionWarning(row).any
		if unavailableFocus then omittedFocusRows = omittedFocusRows + 1
		elseif knownEnabled and not blocked then
			if invalid then omittedInvalidRows = omittedInvalidRows + 1 else candidateCount = candidateCount + 1 end
		end
	end
	if candidateCount > RotationEntryLimit() then return nil, candidateCount, true, omittedFocusRows, omittedInvalidRows end
	local localRows = InitialiseRotationRows(inputRows)
	local syncRows = {}
	for _, row in ipairs(localRows) do
		local eligible = row.enabled ~= false and TrimText(row.spell or "") ~= ""
			and (IsSpellKnown(row.spell) or IsItemRowMissingItem(row.spell))
		local missingFocus = eligible and not focusAvailable and RowUsesFocus(row)
		if not missingFocus and not GetInvalidConditionWarning(row).any then syncRows[#syncRows + 1] = row end
	end
	return SerialiseRotationRows(syncRows, mode, true), CountEnabledRows(syncRows), false, omittedFocusRows, omittedInvalidRows
end
