-- Platform adapter for the WoW character macro API.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local getMacroInfo = BindWoWGlobal("GetMacroInfo")
local getMacroIconInfo = BindWoWGlobal("GetMacroIconInfo")
local getMacroIcons = BindWoWGlobal("GetMacroIcons")

WoWMacroAPI = {
	getNumMacros = BindWoWGlobal("GetNumMacros"),
	getMacroInfo = getMacroInfo and function(index)
		return ClientResponseModels.macroInfo(getMacroInfo(index))
	end or nil,
	getMacroIcons = getMacroIcons and function(...)
		local values = { getMacroIcons(...) }
		if #values == 1 and type(values[1]) == "table" then values = values[1] end
		local icons = {}
		for index, texture in pairs(values) do
			if type(texture) == "table" then
				icons[#icons + 1] = ClientResponseModels.macroIcon(texture.index or index, texture.texture, texture.name)
			else
				icons[#icons + 1] = ClientResponseModels.macroIcon(index, texture)
			end
		end
		return icons
	end or nil,
	getNumMacroIcons = BindWoWGlobal("GetNumMacroIcons"),
	getMacroIconInfo = getMacroIconInfo and function(index)
		return ClientResponseModels.macroIcon(index, getMacroIconInfo(index))
	end or nil,
	createMacro = BindWoWGlobal("CreateMacro"),
	editMacro = BindWoWGlobal("EditMacro"),
	deleteMacro = BindWoWGlobal("DeleteMacro"),
	inCombatLockdown = BindWoWGlobal("InCombatLockdown"),
}
