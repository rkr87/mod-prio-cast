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
		return ClientResponseModels.spellInfo(getSpellInfo(...))
	end or nil,
	-- GetItemInfo -> name, link, rarity, ilvl, minLevel, type, subType, stacks, equipLoc, icon
	getItemInfo = getItemInfo and function(itemId)
		local name, _, _, _, _, _, _, _, _, icon = getItemInfo(itemId)
		return ClientResponseModels.itemInfo(name, icon, itemId)
	end or nil,
	getSpellTexture = BindWoWGlobal("GetSpellTexture"),
	isSpellKnown = BindWoWGlobal("IsSpellKnown"),
	isPlayerSpell = BindWoWGlobal("IsPlayerSpell"),
	-- Present on 3.3.5a. Used only to keep passive abilities out of the picker:
	-- they cannot be cast from a rotation row.
	isPassiveSpell = BindWoWGlobal("IsPassiveSpell"),
	getClass = function() return WoWUnitAPI.getClass() end,
}
