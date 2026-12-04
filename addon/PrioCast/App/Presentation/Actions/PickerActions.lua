-- Presentation actions for spell and target pickers.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateSelectSpellAction(picker, result)
	return function()
		-- Older call sites pass a bare spell name; new results are tables that
		-- can also describe an item or a companion.
		if type(result) ~= "table" then result = { name = result, kind = "spell" } end
		if result.kind == "item" then
			SetPickedSpell(ItemRowToken(result.itemId), picker.rowIndex)
		elseif result.kind == "companion" then
			-- Companions are ordinary spell rows: the summon spell id is what the
			-- server casts, so the row carries the companion's spell.
			SetPickedSpell(result.spellName or result.name, picker.rowIndex)
		else
			SetPickedSpell(result.name, picker.rowIndex)
		end
		picker:Hide()
	end
end

function CreateUseTypedSpellAction(picker, editBox)
	return function()
		if SetPickedSpell(editBox:GetText(), picker.rowIndex) then picker:Hide() end
	end
end

-- Hovering a picker row shows what it would add: an item's own tooltip for
-- items, the spell's for spells. Companions have no castable spell of their own,
-- so they fall back to their summon spell's tooltip.
function CreatePickerEntryTooltipAction(entry)
	return function(button)
		if not GameTooltip or type(entry) ~= "table" then return end
		if entry.itemId then return ShowSpellButtonTooltip(button, ItemRowToken(entry.itemId)) end
		local spellRef = entry.spellId and ("#" .. tostring(entry.spellId)) or entry.spellName or entry.name
		if spellRef and TrimText(tostring(spellRef)) ~= "" then ShowSpellButtonTooltip(button, tostring(spellRef)) end
	end
end

-- The picker offers spells first, then equipped/bag items and vanity
-- companions. Items and companions are tagged so the row can carry a token the
-- payload builder understands.
function GetItemPickerResults(query)
	query = TrimLowerText(query or "")
	local results = {}
	local function matches(name) return query == "" or tostring(name or ""):lower():find(query, 1, true) end
	for _, item in ipairs(ApplicationPorts.items.equipped and ApplicationPorts.items.equipped() or {}) do
		if matches(item.name) then
			results[#results + 1] = { name = item.name, icon = item.icon, kind = "item", itemId = item.id, rank = 0,
				label = PrioCastLocalise("UI_PICKER_EQUIPPED_ITEM", { name = tostring(item.name or ("#" .. tostring(item.id))) }) }
		end
	end
	for _, item in ipairs(ApplicationPorts.items.bags and ApplicationPorts.items.bags() or {}) do
		if matches(item.name) then
			results[#results + 1] = { name = item.name, icon = item.icon, kind = "item", itemId = item.id, rank = 0,
				label = PrioCastLocalise("UI_PICKER_BAG_ITEM", { name = tostring(item.name or ("#" .. tostring(item.id))) }) }
		end
	end
	for _, companion in ipairs(ApplicationPorts.items.companions and ApplicationPorts.items.companions() or {}) do
		if matches(companion.name) then
			local summonName
			if companion.spellId then summonName = select(1, GetSpellDisplayData("#" .. companion.spellId)) end
			results[#results + 1] = { name = companion.name, icon = companion.icon, kind = "companion", rank = 0,
				companionKind = companion.kind, companionIndex = companion.index, spellId = companion.spellId,
				spellName = summonName and summonName or companion.name,
				label = PrioCastLocalise(
					companion.kind == "MOUNT" and "UI_PICKER_MOUNT" or "UI_PICKER_COMPANION",
					{ name = tostring(companion.name or "?") }) }
		end
	end
	return results
end

function GetSpellPickerResults(query)
	local combined = {}
	for _, spell in ipairs(SearchSpellCatalogue(query)) do
		spell.kind = spell.kind or "spell"
		combined[#combined + 1] = spell
	end
	for _, other in ipairs(GetItemPickerResults(query)) do combined[#combined + 1] = other end
	return combined
end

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

