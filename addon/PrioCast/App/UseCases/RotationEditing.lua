-- Application use cases for editing, validating and importing rotations.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function LoadRotationState(text, savedRows, savedMode)
	local parsedRows, parsedMode = ParseRotationText(text or "")
	rotationRows = InitialiseRotationRows(savedRows or parsedRows)
	npoMode = (savedMode or parsedMode) == "stop" and "stop" or "skip"
	SaveRotationDraft()
	return rotationRows, npoMode
end
function SetRotationNoPowerMode()
	npoMode = npoMode == "skip" and "stop" or "skip"
	SaveRotationDraft()
	return npoMode
end
function SetRotationRowEnabled(rowIndex)
	local row = rotationRows[rowIndex]
	if type(row) ~= "table" then return false, "spell-unavailable" end
	if not row or TrimText(row.spell or "") == "" or not IsSpellKnown(row.spell) then return false, "spell-unavailable" end
	if row.enabled == false and CountEnabledRows(rotationRows) >= RotationEntryLimit() then return false, "row-limit" end
	row.enabled = row.enabled == false
	row.forcedDisabled = false
	SaveRotationDraft()
	return true, row.enabled
end
function DeleteRotationRow(rowIndex)
	if not rotationRows[rowIndex] then return false end
	table.remove(rotationRows, rowIndex)
	if #rotationRows == 0 then rotationRows[1] = { spell = "", conditions = "", target = "" } end
	SaveRotationDraft()
	return true
end
function AddRotationRow()
	if #rotationRows >= GetLocalRotationLimit() then return nil, "local-limit" end
	if CountEnabledRows(rotationRows) >= RotationEntryLimit() then return nil, "server-limit" end
	rotationRows[#rotationRows + 1] = { spell = "", conditions = "", target = "" }
	SaveRotationDraft()
	return #rotationRows
end
function ClearRotationState()
	rotationRows = { { spell = "", conditions = "", target = "" } }
	rotationEditingList = nil
	SetCharacterPreference("editingListName", nil)
	npoMode = "skip"
	SaveRotationDraft()
end
function SetRotationRowSpell(name, rowIndex)
	name = TrimText(name or "")
	if not ValidSpellName(name) or not rotationRows[rowIndex] then return false, "invalid-spell" end
	local row = rotationRows[rowIndex]
	local wasForced = row.forcedDisabled
	row.spell = name
	if not IsSpellKnown(name) then row.enabled, row.forcedDisabled = false, true
	else
		row.forcedDisabled = false
		if wasForced then row.enabled = true end
		if row.enabled ~= false and CountEnabledRows(rotationRows) > RotationEntryLimit() then row.enabled = false end
	end
	SaveRotationDraft()
	return true
end
function SetRotationRowConditions(conditions, rowIndex)
	if not rotationRows[rowIndex] then return false end
	rotationRows[rowIndex].conditions = tostring(conditions or "")
	SaveRotationDraft()
	return true
end
function MoveRotationRow(rowIndex, targetIndex)
	if not rotationRows[rowIndex] then return false end
	targetIndex = ClampNumber(math.floor(tonumber(targetIndex) or rowIndex), 1, #rotationRows)
	if targetIndex == rowIndex then return false end
	local moved = table.remove(rotationRows, rowIndex)
	table.insert(rotationRows, targetIndex, moved)
	SaveRotationDraft()
	return true
end
function SetRotationRowTarget(target, rowIndex)
	if not rotationRows[rowIndex] then return false end
	rotationRows[rowIndex].target = target
	SaveRotationDraft()
	return true
end
function SaveNamedUnitTarget(name, rowIndex)
	name = TrimText(name or "")
	if #name < 2 or #name > 64 or name:find('[|%[%]"(),]') then return false, "invalid-name" end
	if not rotationRows[rowIndex] then return false, "missing-row" end
	return SetRotationRowTarget("unit:" .. name, rowIndex)
end
function SaveCurrentRotationValidation()
	local currentText = SerialiseRotationRows(rotationRows, npoMode, false)
	local _, _, why = ValidateRotationImport(currentText)
	return why
end
function ImportRotationText(text)
	local imported, importedMode, why = ValidateRotationImport(text or "")
	if not imported then return false, why end
	rotationRows, npoMode = imported, importedMode or "skip"
	rotationEditingList = nil
	SetCharacterPreference("editingListName", nil)
	SaveRotationDraft()
	return true, #imported
end
function RefreshRotationAvailabilityState()
	local changed = false
	for _, row in ipairs(rotationRows) do
		local locked = TrimText(row.spell or "") ~= "" and not IsSpellKnown(row.spell)
		if locked then
			if row.enabled ~= false or row.forcedDisabled ~= true then changed = true end
			row.enabled, row.forcedDisabled = false, true
		elseif row.forcedDisabled then row.forcedDisabled = false; changed = true end
	end
	if changed then SaveRotationDraft() end
	return changed
end
