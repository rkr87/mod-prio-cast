-- Platform adapter for registering slash commands with the WoW client.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WoWSlashCommandAPI = {}
function WoWSlashCommandAPI.register(name, callback, aliases)
	if type(name) ~= "string" or type(callback) ~= "function" then return false end
	local registry = _G.SlashCmdList
	if type(registry) ~= "table" then return false end
	registry[name] = callback
	for index, alias in ipairs(aliases or {}) do _G["SLASH_" .. name .. index] = alias end
	return true
end
