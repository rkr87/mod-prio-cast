-- Presentation actions for macro editing and icon selection.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateOpenMacroIconPickerAction(openPicker, targetBox) return function() openPicker(targetBox) end end
function CreateChooseMacroIconAction(texture, refreshEditor, picker)
	return function()
		if picker.targetBox then picker.targetBox:SetText(GetMacroIconFilename(texture)) end
		refreshEditor(); picker:Hide()
	end
end
function CreateMakeListSyncMacroAction(panel, syncIconBox, refreshEditor)
	return function()
		local listName = panel._pcEditingList
		if not listName then return end
		local icon = TrimText(syncIconBox:GetText() or "")
		local ok, why = CreateSyncMacroForList(listName, icon ~= "" and icon or QUESTION_ICON)
		if ok then refreshEditor(); AddonLog("info", PrioCastLocalise("UI_MACRO_CREATED_OR_UPDATED", { result = tostring(why), name = listName }))
		else AddonLog("error", PrioCastLocalise("UI_LIST_SYNC_MACRO_CREATE_FAILED", { reason = tostring(why) })) end
	end
end
function CreateSaveListMacroSettingsAction(panel, iconBox, syncIconBox, prefixBox, suffixBox, hidePicker, refreshEditor)
	return function()
		local prefix, suffix = prefixBox:GetText() or "", suffixBox:GetText() or ""
		if #prefix + #suffix > GetMacroEditorAffixBudget() then AddonLog("error", L.UI_MACRO_PREFIX_AND_SUFFIX_EXCEED_THE); return end
		local icon = TrimText(iconBox:GetText()); if icon == "" then icon = QUESTION_ICON end
		local syncIcon = TrimText(syncIconBox:GetText()); if syncIcon == "" then syncIcon = QUESTION_ICON end
		local listName = panel._pcEditingList
		SaveListMacroSettings(listName, { icon = icon, syncIcon = syncIcon, prefix = prefix, suffix = suffix })
		hidePicker(); panel:Hide(); AddonLog("info", PrioCastLocalise("UI_MACRO_SETTINGS_SAVED", { name = listName }))
	end
end
function CreateCloseListMacroEditorAction(panel, hidePicker) return function() hidePicker(); panel:Hide() end end
