-- Presentation actions for spell and target pickers.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateSelectSpellAction(picker, spellName)
	return function()
		SetPickedSpell(spellName, picker.rowIndex)
		picker:Hide()
	end
end

function CreateUseTypedSpellAction(picker, editBox)
	return function()
		if SetPickedSpell(editBox:GetText(), picker.rowIndex) then picker:Hide() end
	end
end

function GetSpellPickerResults(query) return SearchSpellCatalogue(query) end

function CreateRefreshSpellPickerAction(picker)
	return function() picker:Refresh() end
end

function CreateUseSpellIdAction(picker, idBox)
	return function()
		local id = tonumber(TrimText(idBox:GetText()))
		if id and id > 0 then
			SetPickedSpell("#" .. id, picker.rowIndex)
			picker:Hide()
		else
			AddonLog("error", L.UI_ENTER_A_NUMERIC_SPELL_ID_OR)
		end
	end
end

function CreateSaveNamedTargetAction(prompt, picker)
	return function()
		local ok = SaveNamedUnitTarget(prompt.name:GetText(), prompt.rowIndex)
		if not ok then
			prompt.status:SetText(L.UI_ENTER_A_2_64_CHARACTER_NAME)
			prompt.status:SetTextColor(THEME.error[1], THEME.error[2], THEME.error[3])
			return
		end
		prompt:Hide(); picker:Hide(); if UpdateRotationRows then UpdateRotationRows() end
	end
end

function CreateSelectTargetAction(picker, rowIndex, targetValue)
	return function()
		if targetValue == "unit" then
			if picker.openUnitTargetPrompt then picker.openUnitTargetPrompt(rowIndex) end
			return
		end
		if SetRotationRowTarget(targetValue, rowIndex) then picker:Hide(); if UpdateRotationRows then UpdateRotationRows() end end
	end
end

function CreateConfirmSaveListAction(confirmFrame)
	return function()
		local callback = confirmFrame.onConfirm
		confirmFrame:Hide(); confirmFrame.onConfirm = nil
		if callback then callback() end
	end
end

function CreateUseSpellListActions(prompt, nameBox)
	local function saveList(overwrite)
		local ok, result, conflict = SaveRotationAsList(nameBox:GetText(), GetRotationRowsViewModel(), GetRotationNoPowerMode(), overwrite)
		if not ok and result == "name-conflict" and prompt.confirmOverwrite then
			prompt.confirmOverwrite(conflict, function() saveList(true) end)
			return
		end
		if not ok then
			local messages = {
				["invalid-name"] = L.UI_NEW_LIST_NAME_VALIDATION,
				["list-limit"] = L.UI_LIST_LIMIT_REACHED,
				["empty-rotation"] = L.UI_ADD_AT_LEAST_ONE_SPELL_ROW,
				["rotation-limit"] = PrioCastLocalise("UI_ENABLED_ROWS_LIMIT_EXCEEDED", { limit = RotationEntryLimit() }),
			}
			AddonLog("error", messages[result] or L.UI_NEW_LIST_NAME_VALIDATION)
			return
		end
		AddonLog("info", PrioCastLocalise("UI_SAVED_LIST_CONFIRMATION_DETAIL", { name = result }))
		prompt:Hide()
	end
	return { Save = function() saveList(false) end, Overwrite = function() saveList(true) end }
end

if testHooks then testHooks.createSaveListActions = CreateUseSpellListActions end

function SetPickedSpell(name, rowIndex)
	local ok = SetRotationRowSpell(name, rowIndex)
	if not ok then AddonLog("error", L.UI_ENTER_A_SPELL_NAME_WITHOUT_ROTATION); return false end
	if UpdateRotationRows then UpdateRotationRows() end
	return true
end

