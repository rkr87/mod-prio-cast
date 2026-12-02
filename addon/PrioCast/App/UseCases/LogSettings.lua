-- Application use cases for addon and server log settings.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function SetServerLogLevelFromServer(level)
	SetAccountPreference("serverLogLevel", level)
	PublishPrioCastEvent("presentation/server-log-level-updated", level)
end
SubscribePrioCastEvent("server/reported-log-level", SetServerLogLevelFromServer)
function CreateOpenLogCopyAction(openView)
	return function() openView() end
end

function CreateCycleAddonLogAction(refreshView)
	return function()
		local levels = { "off", "errors", "all", "verbose" }
		local current = GetAccountPreference("addonLogLevel") or "all"
		local index = 1
		for n, level in ipairs(levels) do if level == current then index = n end end
		SetAccountPreference("addonLogLevel", levels[(index % #levels) + 1])
		refreshView()
		PublishApplicationNotice("info", "UI_ADDON_LOG_LEVEL_SET", { levelKey = GetAccountPreference("addonLogLevel"), level = "" })
	end
end

function CreateApplyServerLogLevelAction(refreshView)
	return function(value)
		SetAccountPreference("serverLogLevel", value)
		ApplicationPorts.server.sendLogLevel(value)
		refreshView()
	end
end

function CreateApplyServerLogWarningAction(warning, applyLevel)
	return function()
		local value = warning.requestedLevel
		warning:Hide()
		applyLevel(value)
	end
end

function CreateCycleServerLogAction(confirmLevel, applyLevel)
	return function()
		local levels = { "off", "casts", "errors", "rows", "verbose" }
		local maxIndex = 1
		for index, level in ipairs(levels) do if level == GetServerMaxLogLevel() then maxIndex = index end end
		local available = {}
		for index = 1, maxIndex do available[index] = levels[index] end
		local current = GetAccountPreference("serverLogLevel") or "off"
		local index = 1
		for n, level in ipairs(available) do if level == current then index = n end end
		local value = available[(index % #available) + 1]
		if value == "off" and current == "off" then
			PublishApplicationNotice("info", "UI_SERVER_LOGGING_IS_DISABLED_BY_THE")
			return
		end
		if current == "off" and value ~= "off" then confirmLevel(value) else applyLevel(value) end
	end
end

function ClearAddonLogHistory()
	ClearLogHistory()
end
