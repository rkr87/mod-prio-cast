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
		-- Ask by id: the catalogue's name is display data and may not even match
		-- the client's text on a localised client.
		local spellRef = tonumber(entry.id) and ("#" .. tostring(entry.id)) or entry.name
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
-- disqualify it:
--   * profession skills (Cooking, Blacksmithing) - teaching a trade is not a cast
--   * passives (Dual Wield, Dodge, Block) - no cast to make
--   * the server's trigger spell, which is the macro the addon drives
--
-- The passive answer is keyed by *spellbook slot*: IsPassiveSpell takes a slot on
-- 3.3.5a, never a spell id. A spell with no slot is one this character has not
-- learnt, so the client cannot answer for it - there the class catalogue marks the
-- known passives explicitly.
--
-- Professions cannot be answered by slot or tab at all: on 3.3.5a the profession
-- skills sit on the General tab next to ordinary spells. They are recognised by
-- spell id instead, from the static skill list, which covers every rank. Ids are
-- used rather than names because names are localised.
local function SlotOf(spell)
	local slot = tonumber(spell.slot)
	if slot then return slot end
	local port = ApplicationPorts.spellbook.slotOf
	return port and port(spell.name) or nil
end

local function IsProfessionSpell(spell)
	local port = ApplicationPorts.spellbook.isProfessionSpell
	if not port then return false end
	return port(spell.id) == true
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
	if spell.passive == true then return false end
	local slot = SlotOf(spell)
	local isPassive = ApplicationPorts.spellbook.isPassive
	if slot and isPassive and isPassive(slot) then return false end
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

