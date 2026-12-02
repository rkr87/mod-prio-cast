-- Presentation actions connecting rotation controls to application use cases.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateRefreshRowAvailabilityAction(rebuild)
	return function() RefreshRotationAvailabilityState(); rebuild() end
end
function CreateLoadRotationIntoFormAction(refreshNPO, rebuild)
	return function(text, savedRows, savedMode)
		LoadRotationState(text, savedRows, savedMode)
		if testHooks then
			testHooks.getRotationRows = GetRotationRowsViewModel
			testHooks.setRotationRows = function(rows, mode)
				LoadRotationState(BuildRotationText(), rows, mode); refreshNPO(); rebuild()
			end
			testHooks.editRotationRows = function(editRows)
				local rows = GetRotationRowsViewModel()
				if type(editRows) == "function" then editRows(rows) end
				LoadRotationState(BuildRotationText(), rows, GetRotationNoPowerMode())
				if testHooks.refreshRotationRows then testHooks.refreshRotationRows() end
			end
			testHooks.buildRotationText = BuildRotationText
			testHooks.buildEnabledRotationText = BuildEnabledRotationText
			testHooks.loadRotation = LoadRotationIntoForm
		end
		refreshNPO(); rebuild()
	end
end
function FormatNPOButtonLabel(mode) return L.NPO_LABELS[mode] or tostring(mode):upper() end
function CreateCycleNoPowerAction(button)
	return function() button:SetText(FormatNPOButtonLabel(SetRotationNoPowerMode())) end
end
function CreateToggleRotationRowAction(rowIndex, rebuild)
	return function()
		local ok, reason = SetRotationRowEnabled(rowIndex)
		if not ok then
			if reason == "spell-unavailable" then AddonLog("info", L.UI_LEARN_THIS_SPELL_BEFORE_ENABLING_ITS)
			else AddonLog("error", PrioCastLocalise("UI_ROTATION_SERVER_CAP_REACHED", { limit = RotationEntryLimit() })) end
			return
		end
		rebuild()
	end
end
function CreateOpenSpellPickerAction(button, rowIndex) return function() ShowSpellPicker(button, rowIndex) end end
function CreateOpenTargetPickerAction(button, rowIndex) return function() ShowTargetPicker(button, rowIndex) end end
function CreateDeleteRotationRowAction(rowIndex, rebuild)
	return function() if DeleteRotationRow(rowIndex) then rebuild() end end
end
function CreateAddRotationRowAction(button, rebuild, rowWidgets)
	return function()
		local rowIndex, reason = AddRotationRow()
		if not rowIndex then
			if reason == "local-limit" then AddonLog("error", PrioCastLocalise("UI_LOCAL_ROTATION_LIMIT", { limit = GetLocalRotationLimit() }))
			else AddonLog("error", PrioCastLocalise("UI_ROTATION_LIMIT_EXPLANATION", { limit = RotationEntryLimit() })) end
			if button._pcUpdateServerLimit then button:_pcUpdateServerLimit() end
			return
		end
		if button._pcUpdateServerLimit then button:_pcUpdateServerLimit() end
		rebuild()
		local lastRow = rowWidgets[#rowWidgets]
		local lastSpellButton = lastRow and lastRow._pcSpellButton
		if lastSpellButton then ShowSpellPicker(lastSpellButton, rowIndex) end
	end
end
function CreateExportRotationAction(openTransfer) return function() SaveRotationDraft(); openTransfer(false) end end
function CreateImportRotationAction(openTransfer) return function() openTransfer(true) end end
function CreateSaveListAction()
	return function()
		local why = SaveCurrentRotationValidation()
		if why then AddonLog("error", PrioCastLocalise("UI_SAVE_VALIDATION_FAILED", { reason = LocaliseApplicationResult(why, L.UI_IMPORT_VALIDATION_FAILED) })); return end
		SaveRotationDraft(); OpenSaveListPrompt()
	end
end
function CreateClearRotationAction(hideSuggestions, rebuild, refreshNPO)
	return function()
		ClearRotationState(); refreshNPO(); hideSuggestions(); rebuild()
		AddonLog("info", L.UI_CLEARED_THE_CURRENT_ROTATION_EDITOR_AND)
	end
end
function CreateImportValidatedRotationAction(textBox, panel, rebuild, refreshNPO)
	return function()
		local ok, result = ImportRotationText(textBox:GetText() or "")
		if not ok then panel.status:SetText(LocaliseApplicationResult(result, L.UI_IMPORT_VALIDATION_FAILED)); panel.status:SetTextColor(THEME.error[1], THEME.error[2], THEME.error[3]); return end
		refreshNPO(); rebuild(); panel:Hide()
		AddonLog("info", PrioCastLocalise("UI_IMPORT_SUCCESS", { entries = result }))
	end
end
