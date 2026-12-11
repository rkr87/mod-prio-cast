-- Platform adapter for querying the WoW spellbook.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local getNumTabs = BindWoWGlobal("GetNumSpellTabs")
local getTabInfo = BindWoWGlobal("GetSpellTabInfo")
local getSpellLink = BindWoWGlobal("GetSpellLink")
local getSpellInfo = BindWoWGlobal("GetSpellInfo")
local getItemInfo = BindWoWGlobal("GetItemInfo")

WoWSpellAPI = {
	trim = TrimText,
	getNumTabs = getNumTabs,
	getTabInfo = getTabInfo and function(index)
		return ClientResponseModels.spellbookTab(getTabInfo(index))
	end or nil,
	getSpellLink = getSpellLink and function(...)
		return ClientResponseModels.spellLink(getSpellLink(...))
	end or nil,
	getSpellInfo = getSpellInfo and function(...)
		-- 3.3.5a: no spell id and no spell family in this return list.
		local name, rank, icon = getSpellInfo(...)
		return ClientResponseModels.spellInfo(name, rank, icon)
	end or nil,
	getItemInfo = getItemInfo and function(itemId)
		local name, _, _, _, _, _, _, _, _, icon = getItemInfo(itemId)
		return ClientResponseModels.itemInfo(name, icon, itemId)
	end or nil,
	getSpellTexture = BindWoWGlobal("GetSpellTexture"),
	isSpellKnown = BindWoWGlobal("IsSpellKnown"),
	isPlayerSpell = BindWoWGlobal("IsPlayerSpell"),
	-- Takes a spellbook slot index, never a spell id.
	isPassiveSpell = BindWoWGlobal("IsPassiveSpell"),
	getProfessions = BindWoWGlobal("GetProfessions"),
	getProfessionInfo = BindWoWGlobal("GetProfessionInfo"),
	-- Takes an id or a name; unlearnt spells have no tooltip to take an icon from.
	getSpellTexture = BindWoWGlobal("GetSpellTexture"),
	getClass = function() return WoWUnitAPI.getClass() end,
}
