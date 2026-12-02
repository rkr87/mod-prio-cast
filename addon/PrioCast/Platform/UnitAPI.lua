-- Platform adapter for WoW unit, player and target identity queries.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WoWUnitAPI = {
	unitName = BindWoWGlobal("UnitName"),
	unitClass = BindWoWGlobal("UnitClass"),
	unitExists = BindWoWGlobal("UnitExists"),
	unitGUID = BindWoWGlobal("UnitGUID"),
}
function WoWUnitAPI.getClass()
	if not WoWUnitAPI.unitClass then return nil end
	local _, classToken = WoWUnitAPI.unitClass("player")
	return classToken
end
function WoWUnitAPI.getIdentity(token)
	local name = WoWUnitAPI.unitName and WoWUnitAPI.unitName(token)
	local className, classToken
	if WoWUnitAPI.unitClass then className, classToken = WoWUnitAPI.unitClass(token) end
	local guid = WoWUnitAPI.unitGUID and WoWUnitAPI.unitGUID(token)
	local exists = WoWUnitAPI.unitExists and WoWUnitAPI.unitExists(token) or false
	return ClientResponseModels.unitIdentity(token, name, className, classToken, guid, exists)
end
