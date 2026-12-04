-- Non-rotational spells: profession skills and campfires, by spell id.
-- Professions sit on the General tab beside real spells, so position cannot
-- identify them and names are localised. Every profession rank is listed.
local NON_ROTATION_IDS = {
	-- Primary professions (rank 1 through Grand Master)
	2018, 3100, 3538, 9785, 29844, 51300,             -- Blacksmithing
	2259, 3101, 3464, 11611, 28596, 28597, 51304,     -- Alchemy
	2108, 3104, 3811, 10662, 32549, 51302,            -- Leatherworking
	3908, 3909, 3910, 12180, 26790, 51309,            -- Tailoring
	4036, 4037, 4038, 12656, 30350, 51306,            -- Engineering
	7411, 7412, 7413, 13920, 28029, 51313,            -- Enchanting
	2366, 2368, 3570, 11993, 28695, 50300,            -- Herbalism
	2575, 2576, 3564, 10248, 29354, 50310,            -- Mining
	8613, 8617, 8618, 10768, 32678, 50305,            -- Skinning
	25229, 25230, 28894, 28895, 28897, 51311,         -- Jewelcrafting
	45357, 45358, 45359, 45360, 45361, 45363,         -- Inscription
	-- Secondary skills
	2550, 3102, 3413, 18260, 33359, 51296,            -- Cooking
	3273, 3274, 7924, 10846, 27028, 45542,            -- First Aid
	7620, 7731, 7732, 18248, 33095, 64484,            -- Fishing
	-- Profession buttons
	2580, 2383, 43308,                                -- Find Minerals, Find Herbs, Find Fish
	2656, 2657, 3569, 10097, 29356,                   -- Smelting
	13262, 51005, 31252, 55503,                       -- Disenchant, Milling, Prospecting, Lifeblood
	-- Campfires: no class owns them and there is nothing to cast in a rotation
	818, 25535, 44437,
}

local ids = {}
for _, id in ipairs(NON_ROTATION_IDS) do ids[id] = true end

local function IsNonRotationSpellId(id)
	local number = tonumber(id)
	return number ~= nil and ids[number] == true
end

_G.PrioCastModules = _G.PrioCastModules or {}
_G.PrioCastModules.ProfessionSkills = {
	ids = ids,
	isNonRotationSpellId = IsNonRotationSpellId,
}
