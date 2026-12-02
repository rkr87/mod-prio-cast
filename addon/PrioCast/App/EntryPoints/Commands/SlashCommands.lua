-- Input adapter for registering configuration slash commands.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WoWSlashCommandAPI.register("PRIOCASTCONFIG", function()
	RequestConfigurationToggle()
end, { "/pcconfig", "/pcc" })
