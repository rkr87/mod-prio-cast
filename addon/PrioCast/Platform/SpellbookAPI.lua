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
		-- 3.3.5a GetSpellInfo -> name, rank, icon, powerCost, isFunnel, powerType,
		-- castTime, minRange, maxRange. There is no spell id and no spell family in
		-- this build: reading further returns would silently yield nils, which is
		-- how the picker filter once came to depend on data this client never sends.
		local name, rank, icon = getSpellInfo(...)
		return ClientResponseModels.spellInfo(name, rank, icon)
	end or nil,
	-- GetItemInfo -> name, link, rarity, ilvl, minLevel, type, subType, stacks, equipLoc, icon
	getItemInfo = getItemInfo and function(itemId)
		local name, _, _, _, _, _, _, _, _, icon = getItemInfo(itemId)
		return ClientResponseModels.itemInfo(name, icon, itemId)
	end or nil,
	getSpellTexture = BindWoWGlobal("GetSpellTexture"),
	isSpellKnown = BindWoWGlobal("IsSpellKnown"),
	isPlayerSpell = BindWoWGlobal("IsPlayerSpell"),
	-- IsPassiveSpell takes a *spellbook slot index*, not a spell id, and returns
	-- 1 or nil. Callers must pass a slot; passing an id looks up whatever happens
	-- to sit at that index and reports the wrong spell's flag.
	isPassiveSpell = BindWoWGlobal("IsPassiveSpell"),
	-- Profession tabs sit past the class tabs and are listed by GetProfessions.
	-- This is the only reliable profession signal on 3.3.5a: the client does not
	-- expose a spell family, and tab names are localised.
	getProfessions = BindWoWGlobal("GetProfessions"),
	getProfessionInfo = BindWoWGlobal("GetProfessionInfo"),
	-- GetSpellTexture takes an id or name. Used for unlearnt spells, which have no
	-- tooltip for SetSpellByID to draw, so the icon must be fetched directly.
	getSpellTexture = BindWoWGlobal("GetSpellTexture"),
	getClass = function() return WoWUnitAPI.getClass() end,
}
