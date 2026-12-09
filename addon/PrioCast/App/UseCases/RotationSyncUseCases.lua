-- Application policy and feedback for rotation synchronisation.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function SyncCooldownRemaining() return ApplicationPorts.server.cooldownRemaining() end
function NextUploadTransferId()
	local serial = (tonumber(GetAccountPreference("uploadSerial")) or 0) + 1
	if serial > 2000000000 then serial = 1 end
	SetAccountPreference("uploadSerial", serial)
	return serial
end
local function SyncFailure(reason, remaining)
	if reason == "pending" then PublishApplicationNotice("info", "UI_ERROR_PRIOCAST_PREVIOUS_UPLOAD_IS_STILL_IN")
	elseif reason == "cooldown" then PublishApplicationNotice("info", "UI_SYNC_COOLDOWN_STATUS", { seconds = string.format("%.1f", remaining or SyncCooldownRemaining()) })
	elseif reason == "payload-too-large" then PublishApplicationNotice("info", "UI_ERROR_PRIOCAST_ROTATION_IS_TOO_LARGE_FOR")
	elseif reason == "chunk-sizing" then PublishApplicationNotice("info", "UI_ERROR_PRIOCAST_INTERNAL_CHUNK_SIZING_ERROR_NOTHING")
	end
end
function SyncToServer(text, force, onComplete, savedRows, rotationName)
	if not ApplicationPorts.triggerMacro.isKnown() then
		PublishApplicationNotice("warning", "UI_TRIGGER_SPELL_REQUIRED_FOR_SYNC")
		return false
	end
	if ApplicationPorts.server.isPending() then SyncFailure("pending"); return false end
	local remaining = SyncCooldownRemaining()
	if not force and remaining > 0 then SyncFailure("cooldown", remaining); return false end
	if BuildStoredSyncText then
		local filtered, enabledCount, overCap, _, omittedInvalidRows = BuildStoredSyncText(text, savedRows)
		if overCap then PublishApplicationNotice("error", "UI_ROTATION_LIMIT_EXCEEDED", { limit = RotationEntryLimit() }); return false end
		if (tonumber(omittedInvalidRows) or 0) > 0 then
			PublishApplicationNotice("warning", "UI_INVALID_CONDITION_ROWS_OMITTED", { rows = omittedInvalidRows })
		end
		if enabledCount == 0 then
			if (tonumber(omittedInvalidRows) or 0) == 0 then PublishApplicationNotice("error", "UI_THERE_ARE_NO_ENABLED_KNOWN_SPELL") end
			return false
		end
		text = filtered
	end
	local body = BuildPayload(text)
	if not body then return false end
	if not force and not onComplete then
		onComplete = function(ok, reason)
			if ok then PublishApplicationNotice("info", "UI_PRIOCAST_SERVER_CONFIRMED_THE_ROTATION_WAS")
			else PublishApplicationNotice("error", "UI_SERVER_SAVE_FAILED", { reason = reason or { localisationKey = "UI_SERVER_UPLOAD_REJECTED_FALLBACK" } }) end
		end
	end
	local name = type(rotationName) == "string" and ApplicationPorts.lists.validateName(rotationName) and rotationName or ""
	local ok, mode, detail = ApplicationPorts.server.sendRotationPayload(body, name, force == true, onComplete, NextUploadTransferId)
	if not ok then SyncFailure(mode, detail); return false end
	local count = CountRotationEntries(text)
	if mode == "single" then PublishApplicationNotice("info", "UI_SYNC_UPLOAD", { entries = count })
	else PublishApplicationNotice("info", "UI_SYNC_PROGRESS", { entries = count, chunks = detail }) end
	return true
end
function ClearStoredRotationOnServer(onComplete, automatic)
	if ApplicationPorts.server.isPending() then SyncFailure("pending"); return false end
	local remaining = SyncCooldownRemaining()
	if remaining > 0 then SyncFailure("cooldown", remaining); return false end
	local ok, reason, detail = ApplicationPorts.server.clearTransport(onComplete)
	if not ok then SyncFailure(reason, detail); return false end
	if automatic ~= false then PublishApplicationNotice("info", "UI_AUTO_FOCUS_ROTATION_CLEARED") end
	return true
end
SubscribePrioCastEvent("server/invalid-condition-rows-rejected", function(result)
	local rows = type(result) == "table" and tonumber(result.rows) or 0
	if rows and rows > 0 then
		PublishApplicationNotice("warning", "UI_SERVER_REJECTED_CONDITION_ROWS", {
			rows = rows, reason = tostring(result.reason or "invalid or unsupported conditions"),
		})
	end
end)

function PrioCastSaveRotation()
	local text = GetCharacterPreference("criteriaText") or ""
	local rows = GetCharacterPreference("draftRowsText") == text and GetCharacterPreference("draftRows") or nil
	return SyncToServer(text, false, nil, rows)
end
_G.PrioCastSaveRotation = PrioCastSaveRotation
