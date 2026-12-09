-- Application-owned server capability state, policy queries and presentation view data.
local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local MAX_SERVER_ENTRIES = 32
local MAX_LOCAL_ROTATION_ROWS = 128
-- Keep in step with NETWORK_PROTOCOL_VERSION in Data/Remote/ProtocolContract.lua;
-- a mismatch here would mark a healthy server as incompatible.
local APPLICATION_PROTOCOL_VERSION = 2
-- Keep this in sync with each server release, including module-only updates
-- that do not change the wire protocol or addon behaviour.
-- Must match PRIOCAST_MODULE_VERSION in the server header; the footer compares
-- the running module against this to decide whether to show an update notice.
local LATEST_SERVER_MODULE_VERSION = "1.0.11"
local status = {}

local function copySet(source)
	local copy = {}
	for key, value in pairs(source or {}) do copy[key] = value end
	return copy
end

local function resetValues()
	status.maxEntries = MAX_SERVER_ENTRIES
	status.maxLogLevel = "errors"
	status.disabledConditions = {}
	status.disabledTargets = {}
	status.hasRotation = false
	status.debugAvailable = false
	status.protocolVersion = nil
	status.moduleVersion = nil
	status.maxAddonVersion = nil
	status.triggerItemId = nil
	status.triggerItemName = nil
	status.triggerItemAutoGrant = nil
	status.triggerItemHeld = nil
	status.triggerCarrierSpellId = nil
	status.protocolCompatible = nil
end

local function publishStatusChanged()
	PublishPrioCastEvent("application/server-status-changed")
end

resetValues()

function ApplyServerStatusSnapshot(snapshot)
	if type(snapshot) ~= "table" then return end
	if snapshot.reset == true then resetValues() end
	for _, field in ipairs({ "maxEntries", "protocolVersion", "moduleVersion", "maxAddonVersion", "triggerItemId", "triggerItemName", "triggerItemAutoGrant", "triggerItemHeld", "triggerCarrierSpellId", "maxLogLevel", "hasRotation", "debugAvailable" }) do
		if snapshot[field] ~= nil then status[field] = snapshot[field] end
	end
	if type(snapshot.disabledConditions) == "table" then status.disabledConditions = copySet(snapshot.disabledConditions) end
	if type(snapshot.disabledTargets) == "table" then status.disabledTargets = copySet(snapshot.disabledTargets) end
	if snapshot.protocolCompatible ~= nil then
		status.protocolCompatible = snapshot.protocolCompatible == true
	elseif snapshot.protocolVersion ~= nil or snapshot.reset == true then
		status.protocolCompatible = status.protocolVersion ~= nil and tonumber(status.protocolVersion) == APPLICATION_PROTOCOL_VERSION
	end
	if status.maxEntries ~= nil then status.maxEntries = ClampNumber(tonumber(status.maxEntries) or MAX_SERVER_ENTRIES, 1, MAX_SERVER_ENTRIES) end
	publishStatusChanged()
end

function ResetServerStatus()
	resetValues()
	publishStatusChanged()
end

function GetServerStatusViewModel()
	local viewModel = {}
	for key, value in pairs(status) do
		if key == "disabledConditions" or key == "disabledTargets" then viewModel[key] = copySet(value) else viewModel[key] = value end
	end
	return viewModel
end

function GetServerRuleConfiguration()
	return copySet(status.disabledConditions), copySet(status.disabledTargets)
end

function ServerRecommendsNewerAddon(currentVersion)
	return status.maxAddonVersion ~= nil and CompareReleaseVersions(currentVersion, status.maxAddonVersion) == -1
end
function GetLatestServerModuleVersion() return LATEST_SERVER_MODULE_VERSION end
function ServerRecommendsNewerModule()
	return status.moduleVersion ~= nil and CompareReleaseVersions(status.moduleVersion, LATEST_SERVER_MODULE_VERSION) == -1
end
function GetServerMaxLogLevel() return status.maxLogLevel end
function ServerHasRotation() return status.hasRotation == true end
function ServerDebugToolsAvailable() return status.debugAvailable == true end
function GetLocalRotationLimit() return MAX_LOCAL_ROTATION_ROWS end
function GetApplicationProtocolVersion() return APPLICATION_PROTOCOL_VERSION end
function RotationEntryLimit() return ClampNumber(tonumber(status.maxEntries) or MAX_SERVER_ENTRIES, 1, MAX_SERVER_ENTRIES) end
function GetRotationLimitViewModel()
	local rowCount = GetRotationRowCount()
	local enabledCount = CountEnabledRows(GetRotationRowsViewModel())
	local serverLimit, localLimit = RotationEntryLimit(), GetLocalRotationLimit()
	return {
		serverLimit = serverLimit,
		localLimit = localLimit,
		rowCount = rowCount,
		enabledCount = enabledCount,
		serverCapped = enabledCount >= serverLimit,
		localCapped = rowCount >= localLimit,
	}
end
function CompareReleaseVersions(left, right)
	local function parse(value)
		value = tostring(value or "")
		local major, minor, patch, tag, number = value:match("^(%d+)%.(%d+)%.(%d+)%-([%a]+)(%d*)$")
		if not major then major, minor, patch = value:match("^(%d+)%.(%d+)%.(%d+)$") end
		if not major then return nil end
		return tonumber(major), tonumber(minor), tonumber(patch), tag and tag:lower() or nil, tonumber(number) or 0
	end
	local a1, a2, a3, apre, arc = parse(left)
	local b1, b2, b3, bpre, brc = parse(right)
	if not a1 or not b1 then return nil end
	if a1 ~= b1 then return a1 < b1 and -1 or 1 end
	if a2 ~= b2 then return a2 < b2 and -1 or 1 end
	if a3 ~= b3 then return a3 < b3 and -1 or 1 end
	if apre == bpre then
		if arc == brc then return 0 end
		return arc < brc and -1 or 1
	end
	if not apre then return 1 end
	if not bpre then return -1 end
	if apre ~= bpre then return apre < bpre and -1 or 1 end
	return arc < brc and -1 or (arc > brc and 1 or 0)
end

SubscribePrioCastEvent("network/server-status-changed", ApplyServerStatusSnapshot)
