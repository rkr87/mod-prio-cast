-- Data repository for account and character SavedVariables.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function InitialiseSavedVariables()
	_G.PrioCastDB = type(_G.PrioCastDB) == "table" and _G.PrioCastDB or { spellIds = {} }
	local accountData = _G.PrioCastDB
	if type(accountData.minimapAngle) ~= "number" then accountData.minimapAngle = 220 end
	if not ({ off = true, errors = true, all = true, verbose = true })[accountData.addonLogLevel] then accountData.addonLogLevel = "all" end
	if not ({ off = true, casts = true, rows = true, verbose = true })[accountData.serverLogLevel] then accountData.serverLogLevel = "off" end
	_G.PrioCastCharacterDB = type(_G.PrioCastCharacterDB) == "table" and _G.PrioCastCharacterDB or { criteriaText = "", lists = {}, activeList = false }
	if type(_G.PrioCastCharacterDB.editingListName) ~= "string" or _G.PrioCastCharacterDB.editingListName == "" then _G.PrioCastCharacterDB.editingListName = nil end
	rotationEditingList = _G.PrioCastCharacterDB.editingListName
end

InitialiseSavedVariables()

function ReadAccountPreference(key) return _G.PrioCastDB and _G.PrioCastDB[key] end
function WriteAccountPreference(key, value)
	_G.PrioCastDB = type(_G.PrioCastDB) == "table" and _G.PrioCastDB or {}
	_G.PrioCastDB[key] = value
	return value
end
function ReadCharacterPreference(key) return _G.PrioCastCharacterDB and _G.PrioCastCharacterDB[key] end
function WriteCharacterPreference(key, value)
	_G.PrioCastCharacterDB = type(_G.PrioCastCharacterDB) == "table" and _G.PrioCastCharacterDB or {}
	_G.PrioCastCharacterDB[key] = value
	return value
end
