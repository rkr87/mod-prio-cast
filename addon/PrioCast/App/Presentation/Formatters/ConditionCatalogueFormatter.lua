-- Presentation labels and help text for canonical condition tokens.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

CONDITION_MEANINGS = L.CONDITION_MEANINGS
CONDITION_HELP = L.CONDITION_HELP
NPO_HELP = L.NPO_HELP

local CONDITION_REFERENCE_BY_FIELD = {}
for _, section in ipairs(L.CONDITION_REFERENCE or {}) do
	for _, reference in ipairs(section[2] or {}) do
		CONDITION_REFERENCE_BY_FIELD[reference.field] = reference
	end
end

local SUGGESTION_BADGES = {
	exists = "optional unit", dead = "optional unit", help = "optional unit", harm = "optional unit",
	mounted = "optional unit", swimming = "optional unit", underwater = "optional unit", pvp = "optional unit",
	moving = "optional unit", rooted = "optional unit", slowed = "optional unit", stunned = "optional unit", incapacitated = "optional unit", disoriented = "optional unit",
	feared = "optional unit", silenced = "optional unit", disarmed = "optional unit", cycloned = "optional unit", horrored = "optional unit",
	isplayer = "optional unit", isboss = "optional unit", behind = "optional unit", infront = "optional unit", casting = "optional unit + spell",
	targeting = "needs first unit · optional second",
	hp = "needs comparison · optional unit", level = "needs comparison · optional unit", cp = "needs comparison · optional unit",
	power = "needs comparison · optional unit", powerpct = "needs comparison · optional unit", mana = "needs comparison · optional unit", manapct = "needs comparison · optional unit",
	enemies = "needs radius + count · optional centre", allies = "needs radius + count · optional centre",
	enemiesinfront = "needs radius + count · optional centre", alliesinfront = "needs radius + count · optional centre",
	helpers = "needs comparison · optional unit", harmers = "needs comparison · optional unit", distance = "needs comparison · 2 optional specs", distance3d = "needs comparison · 2 optional specs",
	aura = "needs aura · 2 optional specs", auratime = "needs aura · 2 optional specs", candispel = "needs spell · optional unit",
	stance = "needs stance", ready = "needs spell", usable = "needs spell", item = "needs item",
}

function ConditionSuggestionBadge(choice)
	local field = tostring(choice or ""):lower():match("^([%a_][%w_]*)")
	return field and SUGGESTION_BADGES[field] or nil
end

function ConditionSuggestionHelp(choice)
	local rawToken = tostring(choice or "")
	local token = rawToken:lower()
	if token:sub(1, 1) == "@" then
		local instruction = PrioCastLocalise("CONDITION_SUGGESTION_UNIT", { unit = rawToken })
		if token == "@focus" then
			return PrioCastLocalise("CONDITION_SUGGESTION_WITH_FOCUS", {
				help = instruction, focus_note = L.UI_CONDITION_FOCUS_MISSING_NOTE,
			})
		end
		return instruction
	end
	local field = token:match("^([%a_][%w_]*)")
	local reference = field and CONDITION_REFERENCE_BY_FIELD[field]
	if reference then
		return PrioCastLocalise("CONDITION_SUGGESTION_REFERENCE", {
			syntax = reference.syntax, help = reference.help,
		})
	end
	local body = L.CONDITION_SUGGESTION_HELP[token] or (field and L.CONDITION_SUGGESTION_HELP[field])
	if body then return body end
	if (token:find("[<>]=?") or token:find(")", 1, true)) and ExplainConditionExpression then
		local lines, valid = ExplainConditionExpression(rawToken)
		if valid and lines[1] then return table.concat(lines, "\n") end
	end
	local stripped = token:gsub("[:%(]$", "")
	local meaning = CONDITION_MEANINGS[stripped]
	if meaning then return PrioCastLocalise("CONDITION_SUGGESTION_CHECK", { meaning = meaning }) end
	local sample = CONDITION_DEBUG_SAMPLES[stripped]
	if sample then
		local lines, valid = ExplainConditionExpression(sample)
		if valid and lines[1] then return lines[1] end
	end
	return CONDITION_HELP
end
