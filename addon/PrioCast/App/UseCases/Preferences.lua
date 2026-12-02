-- Application preference operations backed by the data repository.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function GetAccountPreference(key) return ApplicationPorts.preferences.getAccount(key) end
function SetAccountPreference(key, value) return ApplicationPorts.preferences.setAccount(key, value) end
function GetCharacterPreference(key) return ApplicationPorts.preferences.getCharacter(key) end
function SetCharacterPreference(key, value) return ApplicationPorts.preferences.setCharacter(key, value) end
