-- Presentation actions for spell and target pickers.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateSelectSpellAction(picker, result)
	return function()
		-- Older call sites pass a bare spell name; new results are tables that
		-- can also describe an item.
		if type(result) ~= "table" then result = { name = result, kind = "spell" } end
		if result.kind == "item" then
			SetPickedSpell(ItemRowToken(result.itemId), picker.rowIndex)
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
-- items, the spell's for spells.
function CreatePickerEntryTooltipAction(entry)
	return function(button)
		if not GameTooltip or type(entry) ~= "table" then return end
		if entry.itemId then return ShowSpellButtonTooltip(button, ItemRowToken(entry.itemId)) end
		local spellRef = entry.name
		if spellRef and TrimText(tostring(spellRef)) ~= "" then ShowSpellButtonTooltip(button, tostring(spellRef)) end
	end
end

-- The picker offers spells first, then equipped/bag items. Items are tagged so
-- the row can carry the token the payload builder understands.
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
	return results
end

-- A spell is offered only when a cast could actually be attempted. Three things
-- disqualify it, and none of them can be inferred from the spellbook tab:
--   * professions (Cooking, Find Minerals) - flagged on the spell itself
--   * passives (Dual Wield, Dodge, Axe Specialization) - no cast to make
--   * the server's trigger spell, which is the macro the addon drives
local PROFESSION_FAMILIES = {
	["Trade Skills"] = true,
	Professions = true,
}

local function IsProfessionSpell(spell)
	if spell.familyName and PROFESSION_FAMILIES[spell.familyName] then return true end
	if ApplicationPorts.spellbook.isProfession and ApplicationPorts.spellbook.isProfession(spell.name, spell.id) then return true end
	return false
end

local function IsTriggerSpell(spell)
	local triggerId = tonumber(TRIGGER_SPELL_ID)
	if not triggerId then return false end
	if tonumber(spell.id) == triggerId then return true end
	local triggerName = TRIGGER_SPELL_NAME
	return type(triggerName) == "string" and triggerName ~= "" and spell.name == triggerName
end

function IsPickerSpellOfferable(spell)
	if not spell or type(spell.name) ~= "string" or spell.name == "" then return false end
	if IsTriggerSpell(spell) then return false end
	if ApplicationPorts.spellbook.isPassive and ApplicationPorts.spellbook.isPassive(spell.name, spell.id) then return false end
	if IsProfessionSpell(spell) then return false end
	return true
end

function GetSpellPickerResults(query)
	local combined = {}
	for _, spell in ipairs(SearchSpellCatalogue(query)) do
		spell.kind = spell.kind or "spell"
		if IsPickerSpellOfferable(spell) then combined[#combined + 1] = spell end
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

