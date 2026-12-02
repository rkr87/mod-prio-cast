-- Network request construction for server queries and commands.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function SendServerCommand(command)
	if type(command) ~= "string" or command == "" then return false, "empty server command" end
	return WoWChatAPI.sendWhisper(NETWORK_COMMAND_PREFIX .. " " .. command)
end

function RequestServerDetails()
	return SendServerCommand("init")
end

function SendServerLogLevel(level)
	if not ({ off = true, casts = true, errors = true, rows = true, verbose = true })[level] then
		return false, "invalid server log level"
	end
	return SendServerCommand("debug " .. level)
end

function SendServerConditionDiagnostic(condition)
	if type(condition) ~= "string" or condition == "" or #condition > 180 or condition:find("[\r\n]") then
		return false, "invalid condition diagnostic"
	end
	return SendServerCommand("condition " .. condition)
end
