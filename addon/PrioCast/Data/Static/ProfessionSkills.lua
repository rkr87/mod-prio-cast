-- Profession skill spells, keyed by spell id.
--
-- On 3.3.5a the spellbook puts the profession *skills* on the **General** tab,
-- right beside real class spells, so neither the tab index nor the slot tells a
-- profession apart from a spell you would cast. The client exposes no spell
-- family on this version either. That leaves identity, and identity must be the
-- spell id: display names are localised, so matching on "Blacksmithing" would
-- find nothing on a German client.
--
-- Every rank of a profession is a separate spell id (~2018, 9785, 51300 ... all
-- mean Blacksmithing), so all ranks are listed. A character holds exactly one
-- rank per profession, and whichever one it is, it is in this set.
--
-- Ranks are taken from the 3.3.5a `spell_ranks` chains: rank 1 is the id a
-- trainer teaches first and each later id supersedes it.
local SKILL_SPELL_IDS = {
	-- Primary professions
	2018, 3100, 3538, 9785, 29844, 51300,             -- Blacksmithing
	2259, 3101, 3464, 11611, 28596, 28597, 51304,     -- Alchemy
	2108, 3104, 3811, 10662, 32549, 51302,            -- Leatherworking
	3908, 3909, 3910, 12180, 26790, 51309,            -- Tailoring
	4036, 4037, 4038, 12656, 30350, 51306,            -- Engineering
	7411, 7412, 7413, 13920, 28029, 51313,            -- Enchanting
	2366, 2368, 3570, 11993, 28695, 50300,            -- Herbalism ("Herb Gathering" in the book)
	2575, 2576, 3564, 10248, 29354, 50310,            -- Mining
	8613, 8617, 8618, 10768, 32678, 50305,            -- Skinning
	25229, 25230, 28894, 28895, 28897, 51311,         -- Jewelcrafting
	45357, 45358, 45359, 45360, 45361, 45363,         -- Inscription
	-- Secondary skills
	2550, 3102, 3413, 18260, 33359, 51296,            -- Cooking
	3273, 3274, 7924, 10846, 27028, 45542,            -- First Aid
	7620, 7731, 7732, 18248, 33095, 64484,            -- Fishing
	-- Gathering buttons granted by a profession
	2580,                                             -- Find Minerals
	2383,                                             -- Find Herbs
	43308,                                            -- Find Fish
	2656, 2657, 3569, 10097, 29356,                    -- Smelting
	13262,                                            -- Disenchant
	51005,                                            -- Milling
	31252,                                            -- Prospecting
	55503,                                            -- Lifeblood (Herbalism)
}

local ids = {}
for _, id in ipairs(SKILL_SPELL_IDS) do ids[id] = true end

local function IsProfessionSkillId(id)
	local number = tonumber(id)
	return number ~= nil and ids[number] == true
end

_G.PrioCastModules = _G.PrioCastModules or {}
_G.PrioCastModules.ProfessionSkills = {
	ids = ids,
	isProfessionSkillId = IsProfessionSkillId,
}
