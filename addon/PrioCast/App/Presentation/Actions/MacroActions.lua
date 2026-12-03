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
function CreateMakeListSyncMacroAction(panel, iconBox, syncIconBox, prefixBox, suffixBox, syncPrefixBox, syncSuffixBox, refreshEditor)
	return function()
		local listName = panel._pcEditingList
		if not listName then return end
		local prefix, suffix = prefixBox:GetText() or "", suffixBox:GetText() or ""
		local syncPrefix, syncSuffix = syncPrefixBox:GetText() or "", syncSuffixBox:GetText() or ""
		if #prefix + #suffix > GetMacroEditorAffixBudget() then AddonLog("error", L.UI_MACRO_PREFIX_AND_SUFFIX_EXCEED_THE); return end
		if #syncPrefix + #syncSuffix > GetListSyncMacroAffixBudget(listName) then AddonLog("error", L.UI_SYNC_MACRO_PREFIX_AND_SUFFIX_EXCEED_THE); return end
		local icon = TrimText(iconBox:GetText()); if icon == "" then icon = QUESTION_ICON end
		local syncIcon = TrimText(syncIconBox:GetText()); if syncIcon == "" then syncIcon = QUESTION_ICON end
		SaveListMacroSettings(listName, { icon = icon, syncIcon = syncIcon, prefix = prefix, suffix = suffix,
			syncPrefix = syncPrefix, syncSuffix = syncSuffix })
		local ok, why = CreateSyncMacroForList(listName, syncIcon, syncPrefix, syncSuffix)
		if ok then refreshEditor(); AddonLog("info", PrioCastLocalise("UI_MACRO_CREATED_OR_UPDATED", { result = tostring(why), name = listName }))
		else AddonLog("error", PrioCastLocalise("UI_LIST_SYNC_MACRO_CREATE_FAILED", { reason = tostring(why) })) end
	end
end
function CreateSaveListMacroSettingsAction(panel, iconBox, syncIconBox, prefixBox, suffixBox, syncPrefixBox, syncSuffixBox, hidePicker, refreshEditor)
	return function()
		local prefix, suffix = prefixBox:GetText() or "", suffixBox:GetText() or ""
		local syncPrefix, syncSuffix = syncPrefixBox:GetText() or "", syncSuffixBox:GetText() or ""
		local listName = panel._pcEditingList
		if #prefix + #suffix > GetMacroEditorAffixBudget() then AddonLog("error", L.UI_MACRO_PREFIX_AND_SUFFIX_EXCEED_THE); return end
		if #syncPrefix + #syncSuffix > GetListSyncMacroAffixBudget(listName) then AddonLog("error", L.UI_SYNC_MACRO_PREFIX_AND_SUFFIX_EXCEED_THE); return end
		local icon = TrimText(iconBox:GetText()); if icon == "" then icon = QUESTION_ICON end
		local syncIcon = TrimText(syncIconBox:GetText()); if syncIcon == "" then syncIcon = QUESTION_ICON end
		SaveListMacroSettings(listName, { icon = icon, syncIcon = syncIcon, prefix = prefix, suffix = suffix,
			syncPrefix = syncPrefix, syncSuffix = syncSuffix })
		hidePicker(); panel:Hide(); AddonLog("info", PrioCastLocalise("UI_MACRO_SETTINGS_SAVED", { name = listName }))
	end
end
function CreateCloseListMacroEditorAction(panel, hidePicker) return function() hidePicker(); panel:Hide() end end
