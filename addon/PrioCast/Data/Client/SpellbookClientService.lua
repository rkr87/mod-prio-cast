-- Data service combining the spellbook model with the WoW spellbook API.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

Spellbook = _G.PrioCastModules.Spellbook.new(WoWSpellAPI)
