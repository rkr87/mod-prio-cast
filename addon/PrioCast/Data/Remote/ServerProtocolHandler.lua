-- Network parser and state handler for server protocol responses.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local serverDetailsTransfer, serverDetailsResult
local reportedStatus = { disabledConditions = {}, disabledTargets = {} }

local function publishStatus(changes)
	for key, value in pairs(changes or {}) do reportedStatus[key] = value end
	local snapshot = {}
	for key, value in pairs(reportedStatus) do
		if key == "disabledConditions" or key == "disabledTargets" then
			snapshot[key] = {}
			for name, enabled in pairs(value) do snapshot[key][name] = enabled end
		else
			snapshot[key] = value
		end
	end
	if changes and changes.reset == true then snapshot.reset = true end
	PublishPrioCastEvent("network/server-status-changed", snapshot)
end

local function MatchSchemaValue(content, schema)
	local value = content:match(schema.pattern)
	if value == nil then return nil end
	if schema.type == "integer" then
		value = tonumber(value)
		if not value or value < schema.minimum or (schema.maximum and value > schema.maximum) then return nil end
	elseif schema.type == "enum" and not schema.values[value] then
		return nil
	end
	return value
end

local function FinishServerDetailsTransfer()
	local transfer, result = serverDetailsTransfer, serverDetailsResult
	if not transfer or transfer.received ~= transfer.parts or #transfer.payload ~= transfer.bytes then return end
	transfer.completed = true
	if not result or not result.hasRotation then return end
	PublishPrioCastEvent("server/rotation-payload-received", { name = transfer.name, payload = transfer.payload })
end

function HandleServerChatMessage(_, _, msg)
	if not msg or not msg:find("[PrioCast]", 1, true) then return false end
	local plain = msg:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	-- Remove only the tag's single separator space: any additional whitespace
	-- belongs to the server's nested condition trace and should remain indented.
	local content = plain:gsub("^%[PrioCast%] ?", "")
	local detailName, detailBytes, detailParts = content:match(SERVER_RESPONSE_MODELS.detailsStart.pattern)
	if detailName then
		PublishPrioCastEvent("server/details-started")
		local bytes, parts = tonumber(detailBytes), tonumber(detailParts)
		reportedStatus = { disabledConditions = {}, disabledTargets = {} }
		publishStatus({ reset = true, hasRotation = bytes > 0 and parts > 0, debugAvailable = false })
		PublishPrioCastEvent("server/clear-state-changed")
		serverDetailsTransfer = { name = detailName, bytes = bytes, parts = parts, received = 0, chunks = {} }
		serverDetailsResult = { hasRotation = bytes > 0 and parts > 0, name = detailName }
		if parts == 0 then serverDetailsTransfer.payload = ""; FinishServerDetailsTransfer() end
		return true
	end
	local partIndex, partTotal, partText = content:match(SERVER_RESPONSE_MODELS.rotationPart.pattern)
	if partIndex and serverDetailsTransfer and tonumber(partTotal) == serverDetailsTransfer.parts then
		partIndex = tonumber(partIndex)
		if partIndex >= 1 and partIndex <= serverDetailsTransfer.parts and not serverDetailsTransfer.chunks[partIndex] then
			serverDetailsTransfer.chunks[partIndex] = partText
			serverDetailsTransfer.received = serverDetailsTransfer.received + 1
			if serverDetailsTransfer.received == serverDetailsTransfer.parts then
				local ordered = {}
				for i = 1, serverDetailsTransfer.parts do if not serverDetailsTransfer.chunks[i] then return true end; ordered[i] = serverDetailsTransfer.chunks[i] end
				serverDetailsTransfer.payload = table.concat(ordered)
				FinishServerDetailsTransfer()
			end
		end
		return true
	end
	local serverDetailsConfigLine = false
	local disabledConditionsText = content:match(SERVER_RESPONSE_MODELS.disabledConditions)
	if disabledConditionsText then
		serverDetailsConfigLine = true
		local disabledConditions = {}
		for rawName in disabledConditionsText:gmatch("[^,]+") do
			local name = TrimLowerText(rawName)
			if name ~= "" then disabledConditions[name] = true end
		end
		publishStatus({ disabledConditions = disabledConditions })
	end
	local debugAccess = content:match(SERVER_RESPONSE_MODELS.debugAccess)
	if debugAccess then
		serverDetailsConfigLine = true
		publishStatus({ debugAvailable = debugAccess:lower() == "yes" })
		PublishPrioCastEvent("server/debug-access-changed")
	end
	local disabledTargetsText = content:match(SERVER_RESPONSE_MODELS.disabledTargets)
	if disabledTargetsText then
		serverDetailsConfigLine = true
		disabledTargetsText = TrimLowerText(disabledTargetsText)
		local disabledTargets = {}
        if disabledTargetsText ~= "" and disabledTargetsText ~= "none" then
            for rawTarget in disabledTargetsText:gmatch("[^,]+") do
                local target = TrimLowerText(rawTarget)
                if target == "all explicit target overrides" then disabledTargets.all = true
                elseif target ~= "" then disabledTargets[target] = true end
            end
        end
		publishStatus({ disabledTargets = disabledTargets })
	end
	if content == SERVER_RESPONSE_MODELS.detailsEnd then
		publishStatus({})
		PublishPrioCastEvent("server/version-changed")
		if reportedStatus.protocolVersion ~= NETWORK_PROTOCOL_VERSION then
			PublishPrioCastEvent("server/protocol-mismatch", "server protocol " .. tostring(reportedStatus.protocolVersion or "not reported"))
			serverDetailsTransfer, serverDetailsResult = nil, nil
			return true
		end
		PublishPrioCastEvent("server/details-configuration-received", { triggerItemId = reportedStatus.triggerItemId, triggerItemName = reportedStatus.triggerItemName, triggerItemAutoGrant = reportedStatus.triggerItemAutoGrant, triggerItemHeld = reportedStatus.triggerItemHeld, triggerCarrierSpellId = reportedStatus.triggerCarrierSpellId, maxAddonVersion = reportedStatus.maxAddonVersion })
		PublishPrioCastEvent("server/rotation-rules-changed")
		PublishPrioCastEvent("server/debug-access-changed")
		local result = serverDetailsResult
		PublishPrioCastEvent("server/details-received", result)
		serverDetailsTransfer, serverDetailsResult = nil, nil
		return true
	end
	local parsedFields = {}
	for _, schema in ipairs(SERVER_RESPONSE_MODELS.fields) do
		local value = MatchSchemaValue(content, schema)
		if value ~= nil then parsedFields[schema.field] = value; serverDetailsConfigLine = true end
	end
	if parsedFields.maxEntries then parsedFields.maxEntries = math.min(parsedFields.maxEntries, 32) end
	publishStatus(parsedFields)
	if parsedFields.maxLogLevel then
		PublishPrioCastEvent("server/log-level-updated", parsedFields.maxLogLevel)
	end
	local reportedLevel
	for _, pattern in ipairs(SERVER_RESPONSE_MODELS.reportedLogLevel) do
		reportedLevel = content:match(pattern)
		if reportedLevel then break end
	end
	if content:match("^debug:") and serverDetailsTransfer then serverDetailsConfigLine = true end
	if reportedLevel and ({ off = true, casts = true, errors = true, rows = true, verbose = true })[reportedLevel] then
		PublishPrioCastEvent("server/reported-log-level", reportedLevel)
	end
	PublishPrioCastEvent("server/row-limit-updated", reportedStatus.maxEntries)
	local handledByPendingSync = false
	if pendingSyncActive then
		local rejectedRows, rejectionReason = content:match(SERVER_RESPONSE_MODELS.acknowledgements.invalidConditionRows)
		if rejectedRows then
			PublishPrioCastEvent("server/invalid-condition-rows-rejected", {
				rows = tonumber(rejectedRows) or 0, reason = tostring(rejectionReason or "invalid-condition"),
			})
		end
		local successAck = StringContainsAny(plain, SERVER_RESPONSE_MODELS.acknowledgements.success)
		local failureAck = StringContainsAny(plain, SERVER_RESPONSE_MODELS.acknowledgements.failure)
			or (plain:find("more than ", 1, true) and plain:find(" entries", 1, true))
		if successAck then
			publishStatus({ hasRotation = plain:find("saved rotation cleared", 1, true) == nil })
			PublishPrioCastEvent("server/clear-state-changed")
			handledByPendingSync = true; FinishPendingSync(true)
		elseif failureAck then
			handledByPendingSync = true; FinishPendingSync(false, plain)
		end
	end
	local protocolMismatch = content:match(SERVER_RESPONSE_MODELS.protocolMismatch.pattern)
	-- client=missing is a stray envelope-less command, not version skew: show it in chat and leave sync state alone.
	if protocolMismatch and (protocolMismatch:match(SERVER_RESPONSE_MODELS.protocolMismatch.client) or "missing") == "missing" then
		protocolMismatch = nil
	end
	if not protocolMismatch and content == SERVER_RESPONSE_MODELS.unknownCommand then
		protocolMismatch = "the server does not recognise protocol " .. tostring(NETWORK_PROTOCOL_VERSION) .. "; update the server module"
	end
	if protocolMismatch then
		local mismatchFields = { protocolCompatible = false }
		local serverVersion = tonumber(protocolMismatch:match(SERVER_RESPONSE_MODELS.protocolMismatch.serverVersion))
		if serverVersion then mismatchFields.protocolVersion = serverVersion end
		mismatchFields.moduleVersion = protocolMismatch:match(SERVER_RESPONSE_MODELS.protocolMismatch.moduleVersion) or reportedStatus.moduleVersion
		mismatchFields.maxAddonVersion = protocolMismatch:match(SERVER_RESPONSE_MODELS.protocolMismatch.maxAddonVersion) or reportedStatus.maxAddonVersion
		publishStatus(mismatchFields)
		PublishPrioCastEvent("server/protocol-mismatch", protocolMismatch)
	end
	-- Capture every server line, but keep command acknowledgements/help visible
	-- in chat. Only evaluator traces are diverted to the Log tab.
	IncrementServerLogCount()
	AppendLogLine("[Server] " .. content)
	if content:match(SERVER_RESPONSE_MODELS.conditionResult) then
		local result = SERVER_RESPONSE_MODELS.parseConditionDebugResult(content)
		if result then PublishPrioCastEvent("condition-debug-result", result) end
		return true
	end
	local evaluatorTrace = StringMatchesAnyPattern(content, SERVER_RESPONSE_MODELS.tracePatterns)
		or StringStartsWithAny(content, SERVER_RESPONSE_MODELS.tracePrefixes)
	return evaluatorTrace or handledByPendingSync or serverDetailsConfigLine or protocolMismatch ~= nil
end

