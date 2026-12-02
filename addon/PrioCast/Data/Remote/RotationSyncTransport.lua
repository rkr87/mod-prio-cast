-- Network transport for single and chunked rotation synchronisation.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

SYNC_COOLDOWN = 2
lastSyncAt = -SYNC_COOLDOWN
pendingSyncAck, pendingSyncTimer, pendingSyncActive = nil, nil, false

function NetworkSyncPending() return pendingSyncActive end
function FinishPendingSync(ok, reason)
	local callback = pendingSyncAck
	pendingSyncAck, pendingSyncActive = nil, false
	if pendingSyncTimer then pendingSyncTimer:SetScript("OnUpdate", nil); pendingSyncTimer = nil end
	if callback then callback(ok, reason) else PublishPrioCastEvent("server/sync-completed", { ok = ok, reason = reason }) end
end
function NetworkSyncCooldownRemaining()
	local now = WoWRuntimeAPI.getTime and WoWRuntimeAPI.getTime() or 0
	return math.max(0, SYNC_COOLDOWN - (now - lastSyncAt))
end

local function SafeChunkEnd(text, first, capacity)
	local finish = math.min(first + capacity - 1, #text)
	while finish < #text do
		local nextByte = string.byte(text, finish + 1)
		if nextByte and nextByte >= 128 and nextByte <= 191 then finish = finish - 1 else break end
	end
	if finish < first then finish = math.min(first + capacity - 1, #text) end
	return finish
end
function MakeWireChunks(wire, rotationName)
	local name = type(rotationName) == "string" and rotationName or ""
	local nameHeader = "N" .. #name .. ":" .. name .. ":"
	local chunks, at = {}, 1
	local firstCapacity = NETWORK_CHUNK_DATA_BYTES - #nameHeader
	local finish = SafeChunkEnd(wire, at, firstCapacity)
	chunks[1] = nameHeader .. wire:sub(at, finish)
	at = finish + 1
	while at <= #wire do
		finish = SafeChunkEnd(wire, at, NETWORK_CHUNK_DATA_BYTES)
		chunks[#chunks + 1] = wire:sub(at, finish)
		at = finish + 1
	end
	return chunks
end
local function SendChunkBurst(chunks, transferId)
	local index = 1
	local function sendNext()
		SendServerCommand("chunk " .. transferId .. " " .. index .. " " .. #chunks .. " " .. chunks[index])
		index = index + 1
	end
	sendNext()
	if index > #chunks then return end
	local timer, elapsed = WoWRuntimeAPI.createFrame("Frame"), 0
	timer:SetScript("OnUpdate", function(self, dt)
		elapsed = elapsed + dt
		if elapsed < 0.5 then return end
		elapsed = 0
		if index <= #chunks then sendNext() else self:SetScript("OnUpdate", nil) end
	end)
end
local function armAckTimeout(timeout, failureText)
	pendingSyncTimer = WoWRuntimeAPI.createFrame("Frame")
	local waited = 0
	pendingSyncTimer:SetScript("OnUpdate", function(self, dt)
		waited = waited + dt
		if waited >= timeout then
			self:SetScript("OnUpdate", nil)
			pendingSyncTimer = nil
			FinishPendingSync(false, failureText)
		end
	end)
end

function SendRotationPayload(body, rotationName, force, onComplete, nextTransferId)
	if pendingSyncActive then return false, "pending" end
	local remaining = NetworkSyncCooldownRemaining()
	if not force and remaining > 0 then return false, "cooldown", remaining end
	local name = type(rotationName) == "string" and rotationName or ""
	local wireBody = tostring(body or ""):gsub("|", "||")
	local singleCommand = "set " .. (name ~= "" and name or "-") .. " " .. wireBody
	local single = NETWORK_COMMAND_PREFIX .. " " .. singleCommand
	if #single <= 250 then
		SendServerCommand(singleCommand)
		lastSyncAt = WoWRuntimeAPI.getTime and WoWRuntimeAPI.getTime() or 0
		if onComplete then pendingSyncActive, pendingSyncAck = true, onComplete; armAckTimeout(8, "server did not confirm the list upload within 8s") end
		return true, "single"
	end
	local chunks = MakeWireChunks(wireBody, name)
	if #chunks < 1 or #chunks > 8 then return false, "payload-too-large" end
	local transferId = type(nextTransferId) == "function" and nextTransferId() or 1
	for index, part in ipairs(chunks) do
		if #((NETWORK_COMMAND_PREFIX .. " chunk " .. transferId .. " " .. index .. " " .. #chunks .. " " .. part)) > 250 then return false, "chunk-sizing" end
	end
	lastSyncAt = WoWRuntimeAPI.getTime and WoWRuntimeAPI.getTime() or 0
	pendingSyncActive, pendingSyncAck = true, onComplete
	armAckTimeout(16, "server did not confirm all chunks within 16s")
	SendChunkBurst(chunks, transferId)
	return true, "chunked", #chunks
end

function SendClearRotation(onComplete)
	if pendingSyncActive then return false, "pending" end
	local remaining = NetworkSyncCooldownRemaining()
	if remaining > 0 then return false, "cooldown", remaining end
	pendingSyncActive, pendingSyncAck = true, onComplete
	lastSyncAt = WoWRuntimeAPI.getTime and WoWRuntimeAPI.getTime() or 0
	armAckTimeout(8, "server did not confirm clearing the stale focus rotation within 8s")
	SendServerCommand("clear")
	return true
end
