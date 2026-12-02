-- Presentation actions for saved-list operations and feedback.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local duplicateErrors = {
	["invalid-name"] = "UI_DUPLICATE_LIST_NAME_VALIDATION",
	["name-conflict"] = "UI_SAVED_LIST_WITH_THAT_NAME_ALREADY",
	["list-limit"] = "UI_LIST_LIMIT_REACHED",
	["source-missing"] = "UI_SOURCE_LIST_NO_LONGER_EXISTS",
}
function CreateOpenListViewAction(openView, name) return function() openView(name) end end
function CreateDuplicateListAction(sourceName, nameBox, panel)
	return function()
		local name = TrimText(nameBox:GetText() or "")
		local ok, reason = DuplicateSavedList(sourceName, name)
		if not ok then AddonLog("error", L[duplicateErrors[reason] or "UI_LIST_DUPLICATE_FAILED"]); return end
		panel:Hide(); AddonLog("info", PrioCastLocalise("UI_LIST_DUPLICATED", { source = sourceName, destination = name }))
	end
end
function CreateConfirmDeleteListAction(prompt)
	return function()
		local ok = DeleteSavedList(prompt.listName)
		prompt:Hide()
		if ok then AddonLog("info", PrioCastLocalise("UI_LIST_DELETE_SUCCESS", { name = prompt.listName })) end
	end
end
function CreateSyncSavedListAction(savedName, savedText, savedRows)
	return function() SyncSavedList(savedName, savedText, savedRows) end
end
function CreateClearActiveRotationAction(prompt)
	return function()
		ClearServerRotation(function(ok, reason)
			if ok then prompt:Hide(); AddonLog("info", L.UI_ACTIVE_SERVER_ROTATION_CLEARED)
			else AddonLog("error", PrioCastLocalise("UI_SERVER_SAVE_FAILED", { reason = tostring(reason or L.UI_SERVER_UPLOAD_REJECTED_FALLBACK) })) end
		end)
	end
end
function CreateEditSavedListAction(savedName, savedText, savedRows)
	return function()
		if not BeginEditingSavedList(savedName) then return end
		LoadRotationIntoForm(savedText, savedRows)
		SelectConfigTab("Rotation")
		if cfgFrame then cfgFrame:Show() end
	end
end
