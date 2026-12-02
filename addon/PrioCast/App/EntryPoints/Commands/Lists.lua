-- Input adapter for the saved-list slash command.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WoWSlashCommandAPI.register("PRIOCASTLIST", function(msg)
	local cmd, name = tostring(msg or ""):match("^%s*(%S+)%s*(.-)%s*$")
	if (cmd or ""):lower() ~= "use" then return end
	ActivateSavedListFromCommand(TrimText(name or ""))
end, { "/pclist" })
