-- Application use cases for saving, editing, activating and synchronising lists.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function GetSavedListViewModels()
	ApplicationPorts.lists.ensureStorage()
	local models = {}
	for _, name in ipairs(ApplicationPorts.lists.sortedNames()) do
		local meta = ApplicationPorts.lists.get(name, true)
		models[#models + 1] = {
			name = name,
			rotation = type(meta.rotation) == "string" and meta.rotation or "",
			rows = type(meta.rows) == "table" and meta.rows or ParseRotationText(type(meta.rotation) == "string" and meta.rotation or ""),
			data = meta,
			active = GetCharacterPreference("activeList") == name,
			rankOutdated = meta.needsRankSync == true or IsSavedListRankOutdated(meta),
		}
	end
	return models
end

function CaptureSyncedSpellRanks(text, rows)
	local sourceRows = InitialiseRotationRows(rows or ParseRotationText(text or ""))
	local snapshot = {}
	for _, row in ipairs(sourceRows) do
		local name = TrimText(row.spell or "")
		-- Rank snapshots are for spells with ranks; item rows have none.
		if name ~= "" and row.enabled ~= false and IsSpellKnown(name) and not IsItemRowMissingItem(name) then
			local explicitId = name:match("^#?(%d+)$")
			if explicitId then
				local _, spellName, rankText = GetSpellDisplayData(explicitId, GetAccountPreference("spellIds"))
				local rank = tonumber(tostring(rankText or ""):match("(%d+)%s*$")) or 0
				if spellName then snapshot[spellName:lower()] = { id = tonumber(explicitId), rank = rank, name = spellName } end
			else
				local rank = GetHighestSpellRank(name)
				if rank then snapshot[name:lower()] = { id = rank.id, rank = tonumber(rank.rank) or 0, name = rank.name or name } end
			end
		end
	end
	return snapshot
end

function MarkSavedListSynced(name, text, rows)
	local data = name and ApplicationPorts.lists.get(name)
	if not data then return end
	data.syncedSpellRanks = CaptureSyncedSpellRanks(text or data.rotation, rows or data.rows)
	data.needsRankSync = nil
end

function IsSavedListRankOutdated(data)
	if type(data) ~= "table" then return false end
	if data.needsRankSync == true then return true end
	local savedRanks = data.syncedSpellRanks
	if type(savedRanks) ~= "table" then return false end
	local rows = type(data.rows) == "table" and data.rows or ParseRotationText(data.rotation or "")
	for _, row in ipairs(rows) do
		local name = TrimText(row.spell or "")
		local previous = name ~= "" and savedRanks[name:lower()]
		if not previous and name:match("^#?%d+$") then
			local spellId = tonumber(name:gsub("^#", ""))
			for _, rankData in pairs(savedRanks) do if type(rankData) == "table" and tonumber(rankData.id) == spellId then previous = rankData; break end end
		end
		local current = previous and GetHighestSpellRank(previous.name or name)
		if previous and current and ((tonumber(current.rank) or 0) > (tonumber(previous.rank) or 0) or tonumber(current.id) ~= tonumber(previous.id)) then return true end
	end
	return false
end

function GetOutdatedSavedListNames()
	local names = {}
	for _, name in ipairs(ApplicationPorts.lists.sortedNames()) do
		if IsSavedListRankOutdated(ApplicationPorts.lists.get(name)) then names[#names + 1] = name end
	end
	return names
end

local autoRankSyncGeneration = 0
local AUTO_RANK_SYNC_DELAY = 30

local function SyncSavedListNow(savedName, savedText, savedRows, automatic, clearWhenEmpty)
	local syncText, enabledCount, overCap, omittedFocusRows, omittedInvalidRows = BuildStoredSyncText(savedText, savedRows)
	if overCap then
		PublishApplicationNotice("error", "UI_ROTATION_LIMIT_EXCEEDED", { limit = RotationEntryLimit() })
		return false
	end
	if (tonumber(omittedInvalidRows) or 0) > 0 then
		PublishApplicationNotice("warning", "UI_INVALID_LIST_ROWS_OMITTED", { name = savedName, rows = omittedInvalidRows })
	end
	local function complete(ok, why)
		if ok then
			SetCharacterPreference("activeList", savedName)
			MarkSavedListSynced(savedName, savedText, savedRows)
			if not automatic then
				SetCharacterPreference("criteriaText", savedText)
				PublishPrioCastEvent("saved-list-selected", { name = savedName, text = savedText, rows = savedRows })
				ApplyListTriggerMacro(savedName)
				PublishApplicationNotice("info", "UI_SERVER_CONFIRMED_LIST", { name = savedName })
			else
				PublishApplicationNotice("info", "UI_AUTO_RANK_SYNC_SUCCESS", { name = savedName })
			end
		else
			PublishApplicationNotice("error", "UI_LIST_SYNC_FAILED", { name = savedName, reason = why or { localisationKey = "UI_SERVER_REJECTED_UPLOAD" } })
		end
		PublishPrioCastEvent("saved-lists-changed")
	end
	if (tonumber(enabledCount) or 0) == 0 then
		if (tonumber(omittedInvalidRows) or 0) > 0 then return false end
		if clearWhenEmpty and (tonumber(omittedFocusRows) or 0) > 0 then return ClearStoredRotationOnServer(complete) end
		return false
	end
	return SyncToServer(syncText, false, complete, nil, savedName)
end

local AUTO_FOCUS_SYNC_DELAY = 1
local autoRankSyncGeneration = 0

local function SavedListUsesFocus(data)
	if type(data) ~= "table" then return false end
	local rows = type(data.rows) == "table" and data.rows or ParseRotationText(data.rotation or "")
	for _, row in ipairs(rows or {}) do
		if row.enabled ~= false and RowReferencesFocus(row) then return true end
	end
	return false
end

local function ScheduleActiveListAutoSync(delay, reason)
	local activeName = GetCharacterPreference("activeList")
	local data = activeName and ApplicationPorts.lists.get(activeName)
	if not data then return false end
	if reason == "focus" and not SavedListUsesFocus(data) then return false end
	if reason == "rank" and not IsSavedListRankOutdated(data) then return false end
	autoRankSyncGeneration = autoRankSyncGeneration + 1
	local generation = autoRankSyncGeneration
	local function SyncWhenReady()
		if generation ~= autoRankSyncGeneration or GetCharacterPreference("activeList") ~= activeName then return end
		local current = ApplicationPorts.lists.get(activeName)
		if not current then return end
		if reason == "focus" then
			if not SavedListUsesFocus(current) then return end
		elseif not IsSavedListRankOutdated(current) then
			return
		end
		if pendingSyncActive then ApplicationPorts.schedule(1, SyncWhenReady); return end
		local remaining = ApplicationPorts.server.cooldownRemaining()
		if remaining > 0 then ApplicationPorts.schedule(remaining + 0.25, SyncWhenReady); return end
		SyncSavedListNow(activeName, current.rotation, current.rows, true, reason == "focus")
	end
	ApplicationPorts.schedule(delay, SyncWhenReady)
	return true
end

function HandleFocusUnitChanged()
	local active = GetCharacterPreference("activeList")
	local data = active and ApplicationPorts.lists.get(active)
	if not SavedListUsesFocus(data) then return false end
	return ScheduleActiveListAutoSync(AUTO_FOCUS_SYNC_DELAY, "focus")
end

function HandleSpellbookRankUpgrades(upgrades)
	if type(upgrades) ~= "table" or #upgrades == 0 then return end
	for _, listName in ipairs(ApplicationPorts.lists.sortedNames()) do
		local data = ApplicationPorts.lists.get(listName)
		local rows = type(data.rows) == "table" and data.rows or ParseRotationText(data.rotation or "")
		for _, row in ipairs(rows) do
			local rowSpell = TrimText(row.spell or "")
			for _, upgrade in ipairs(upgrades) do
				if rowSpell:lower() == tostring(upgrade.name or ""):lower() or ((rowSpell:match("^#?%d+$")) and tonumber(rowSpell:gsub("^#", "")) == tonumber(upgrade.previousId)) then
					data.needsRankSync = true
				end
			end
		end
	end
	local outdated = GetOutdatedSavedListNames()
	if #outdated == 0 then return end
	local spellNames = {}
	for _, upgrade in ipairs(upgrades) do spellNames[#spellNames + 1] = upgrade.name or tostring(upgrade.id) end
	PublishApplicationNotice("info", "UI_NEW_RANKS_NEED_SYNC", { spells = table.concat(spellNames, ", "), lists = table.concat(outdated, ", ") })
	PublishPrioCastEvent("saved-lists-changed")
	ScheduleActiveListAutoSync(AUTO_RANK_SYNC_DELAY, "rank")
end

function NotifySavedListsChanged() PublishPrioCastEvent("saved-lists-changed") end

function DuplicateSavedList(sourceName, name)
	name = TrimText(name or "")
	local lists = ApplicationPorts.lists.ensureStorage()
	if not ApplicationPorts.lists.validateName(name) then return false, "invalid-name" end
	if ApplicationPorts.lists.findNameConflict(name) then return false, "name-conflict" end
	if ApplicationPorts.lists.count() >= MAX_LISTS then return false, "list-limit" end
	local old = ApplicationPorts.lists.get(sourceName)
	if not old then return false, "source-missing" end
	lists[name] = { rotation = old.rotation, rows = CopyRotationRows(old.rows or ParseRotationText(old.rotation)), icon = old.icon, syncIcon = old.syncIcon, prefix = old.prefix, suffix = old.suffix, syncPrefix = old.syncPrefix, syncSuffix = old.syncSuffix }
	NotifySavedListsChanged()
	return true
end
function DeleteSavedList(name)
	local lists = ApplicationPorts.lists.ensureStorage()
	if not name or lists[name] == nil then return false, "not-found" end
	lists[name] = nil
	if rotationEditingList == name then rotationEditingList = nil; SetCharacterPreference("editingListName", nil) end
	if GetCharacterPreference("activeList") == name then SetCharacterPreference("activeList", false) end
	NotifySavedListsChanged()
	return true
end
function SyncSavedList(name, text, rows) return SyncSavedListNow(name, text, rows, false) end
function ActivateSavedList(name)
	if not ApplicationPorts.lists.validateName(name) then return false, "invalid-name" end
	local data = ApplicationPorts.lists.get(name)
	if not data or type(data.rotation) ~= "string" or data.rotation == "" then return false, "not-found" end
	local remaining = ApplicationPorts.server.cooldownRemaining()
	if remaining > 0 then return false, "cooldown", remaining end
	return SyncSavedListNow(name, data.rotation, data.rows, false)
end
function ActivateSavedListFromCommand(name)
	local ok, reason, remaining = ActivateSavedList(name)
	if not ok and reason == "not-found" then PublishApplicationNotice("info", "UI_LIST_NOT_FOUND", { name = TrimText(name or "") })
	elseif not ok and reason == "cooldown" then PublishApplicationNotice("info", "UI_LIST_SWITCH_COOLDOWN", { seconds = string.format("%.1f", remaining or 0) }) end
	return ok, reason, remaining
end
function ClearServerRotation(onComplete)
	return ClearStoredRotationOnServer(function(ok, reason)
		if ok then SetCharacterPreference("activeList", false); PublishPrioCastEvent("saved-lists-changed") end
		if onComplete then onComplete(ok, reason) end
	end, false)
end
function BeginEditingSavedList(name)
	local data = ApplicationPorts.lists.get(name)
	if not data then return nil end
	rotationEditingList = name
	SetCharacterPreference("editingListName", name)
	return data
end
function FindSavedListNameConflict(name) return ApplicationPorts.lists.findNameConflict(name) end
function GetSavedListMetadata(name, create) return ApplicationPorts.lists.get(name, create) end
function GetSavedListDisplayIcon(data) return ApplicationPorts.macroIcons.display(data) end
function GetMacroIconChoices() return ApplicationPorts.macroIcons.list() end
function GetMacroIconFilename(icon) return ApplicationPorts.macroIcons.fileName(icon) end
function GetSavedListTooltipModel(name)
	local data = ApplicationPorts.lists.get(name)
	if not data then return nil end
	return { data = data, rankOutdated = IsSavedListRankOutdated(data), ruleWarning = GetSavedListServerRuleWarning(name) }
end
function ImportServerRotation(name, payload)
	if type(name) ~= "string" or name == "" or not ApplicationPorts.lists.validateName(name) then return nil, "invalid-name" end
	local existingName = ApplicationPorts.lists.findNameConflict(name)
	if existingName then SetCharacterPreference("activeList", existingName); NotifySavedListsChanged(); return existingName end
	if payload == "" or ApplicationPorts.lists.count() >= MAX_LISTS then return nil, "capacity" end
	local rotationText = payload:gsub("||", "|"):gsub("~(%d+)", "#%1")
	local rows, mode = ParseRotationText(rotationText)
	if not rows or #rows == 0 or (#rows == 1 and TrimText(rows[1].spell or "") == "") then return nil, "invalid-rotation" end
	ResolveImportedSpellNames(rows)
	rows = InitialiseRotationRows(rows)
	local text = SerialiseRotationRows(rows, mode, false)
	ApplicationPorts.lists.save(name, text, rows)
	SetCharacterPreference("activeList", name)
	PublishApplicationNotice("info", "UI_LOGIN_IMPORTED_SERVER_LIST", { name = name })
	NotifySavedListsChanged()
	return name
end
function SaveRotationAsList(name, rows, mode, overwrite)
	name = TrimText(name or "")
	if not ApplicationPorts.lists.validateName(name) then return false, "invalid-name" end
	local conflict = ApplicationPorts.lists.findNameConflict(name)
	if conflict and not overwrite then return false, "name-conflict", conflict end
	if not conflict and ApplicationPorts.lists.count() >= MAX_LISTS then return false, "list-limit" end
	local targetName = conflict or name
	local copied = CopyRotationRows(rows or rotationRows)
	ResolveImportedSpellNames(copied)
	local text = SerialiseRotationRows(copied, mode or npoMode, false)
	if #copied == 0 or (#copied == 1 and TrimText(copied[1].spell or "") == "") then return false, "empty-rotation" end
	if CountEnabledRows(copied) > RotationEntryLimit() then return false, "rotation-limit" end
	ApplicationPorts.lists.save(targetName, text, copied)
	NotifySavedListsChanged()
	return true, targetName
end
function SetSavedListMacroSettings(name, settings)
	local data = ApplicationPorts.lists.get(name, true)
	data.icon, data.syncIcon = settings.icon, settings.syncIcon
	data.prefix, data.suffix = settings.prefix, settings.suffix
	data.syncPrefix, data.syncSuffix = settings.syncPrefix or "", settings.syncSuffix or ""
	NotifySavedListsChanged()
	return true
end
