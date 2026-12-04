-- Presentation translations for expressions in the canonical condition language.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function ComparePhrase(op)
	local names = { [">"] = "gt", [">="] = "gte", ["<"] = "lt", ["<="] = "lte", ["="] = "eq", ["=="] = "eq", ["!="] = "ne" }
	return L.CONDITION_COMPARISON_WORDS[names[op]] or op
end
function ComparePercentPhrase(op)
	local names = { [">"] = "gt", [">="] = "gte", ["<"] = "lt", ["<="] = "lte", ["="] = "eq", ["=="] = "eq", ["!="] = "ne" }
	return L.CONDITION_PERCENT_COMPARISON_WORDS[names[op]] or ComparePhrase(op)
end
local function unitLabel(spec)
	if not spec or spec == "" then return "target" end
	local name = spec:match("^@unit%((.*)%)$") or spec:match("^@unitguid%((.*)%)$")
	if name then return name:gsub('^"(.*)"$', "%1") end
	return spec
end
local function FinaliseExplanationLines(lines)
	for index, line in ipairs(lines) do
		lines[index] = TrimText(tostring(line or "")):gsub("%.$", "")
	end
	return lines
end
local function DistanceExplanation(field, first, second, op, value)
	local dimension = field == "distance3d" and " (3D)" or ""
	return PrioCastLocalise("CONDITION_DISTANCE_EXPLANATION", {
		unit1 = first, comparison = ComparePhrase(op), value = value, unit2 = second, dimension = dimension,
	})
end
local function defaultUnitSpec(field, position)
	position = position or 1
	for _, section in ipairs(L.CONDITION_REFERENCE or {}) do
		for _, reference in ipairs(section[2] or {}) do
			if reference.field == field then
				local defaults, signature = {}, reference.syntax
				for spec in signature:gmatch("%?=@([%w_]+)") do defaults[#defaults + 1] = "@" .. spec end
				return defaults[position]
			end
		end
	end
	return nil
end
local function countMeaning(field, args, op, value)
	local radius, subjectSpec = args:match("^%s*([%d%.]+)%s*,?%s*([^,]*)%s*$")
	if not radius then return nil end
	local side = field == "allies" or field == "alliesinfront"
	local subject = side and L.CONDITION_FRIENDLY_UNITS or L.CONDITION_HOSTILE_UNITS
	local centre = subjectSpec ~= "" and TrimText(subjectSpec) or defaultUnitSpec(field, 1) or "@self"
	local location = field:find("infront", 1, true) and ("in front of " .. centre) or ("of " .. centre)
	local explanation = PrioCastLocalise("CONDITION_COUNT_LOCATION", {
		comparison = UppercaseFirst(ComparePhrase(op)), count = value, subject = subject, radius = radius, location = location,
	})
	if subjectSpec and subjectSpec:match("^@unit%(") then
		explanation = PrioCastLocalise("CONDITION_AMBIGUOUS_NPC_EXPLANATION", { meaning = explanation })
	end
	return explanation
end
function ExplainConditionExpression(text)
	text = TrimText(text)
	if text == "" then return FinaliseExplanationLines({ L.CONDITION_NO_CONDITIONS_EXPLANATION }), true end
	local groups, valid, why = SplitConditionGroups(text)
	if not valid then return FinaliseExplanationLines({ PrioCastLocalise("CONDITION_INVALID", { reason = tostring(why or L.CONDITION_SYNTAX_HINT) }) }), false end
	local lines = {}
	for groupIndex, group in ipairs(groups) do
		if #groups > 1 then lines[#lines + 1] = PrioCastLocalise("CONDITION_GROUP_HEADING", { number = groupIndex }) end
		for _, rawAtom in ipairs(SplitConditionAtoms(tostring(group))) do
			local atom = TrimText(rawAtom)
			local negative = atom:sub(1, 1) == "!"
			local lookup = negative and TrimText(atom:gsub("^!+", "")) or atom
			local policyAtom = lookup == "skip"
			local meaning
			if policyAtom then
				meaning = negative and L.CONDITION_LOW_POWER_STOP or L.CONDITION_LOW_POWER_CONTINUE
			elseif lookup:sub(1, 1) == "@" then
				meaning = PrioCastLocalise("CONDITION_TARGET_OVERRIDE", { target = lookup })
		else
			local bareDistance, bareOperator, bareValue = lookup:match("^(distance3d)%s*([!<>=]+)%s*(%-?[%d%.]+)$")
			if not bareDistance then bareDistance, bareOperator, bareValue = lookup:match("^(distance)%s*([!<>=]+)%s*(%-?[%d%.]+)$") end
			if bareDistance then
				meaning = DistanceExplanation(bareDistance, defaultUnitSpec(bareDistance, 1) or "@target", defaultUnitSpec(bareDistance, 2) or "@self", bareOperator, bareValue)
			end
			local field, args, op, value = lookup:match("^([%a_][%w_]*)%s*%((.*)%)%s*([!<>=]+)%s*(%-?[%d%.]+)$")
				if field == "enemies" or field == "allies" or field == "enemiesinfront" or field == "alliesinfront" then
					meaning = countMeaning(field, args, op, value)
				elseif field == "distance" or field == "distance3d" then
					local first, second = args:match("^%s*([^,]*)%s*,?%s*([^,]*)%s*$")
					first, second = TrimText(first or ""), TrimText(second or "")
					first = first ~= "" and first or defaultUnitSpec(field, 1) or "@target"
					second = second ~= "" and second or defaultUnitSpec(field, 2) or "@self"
					meaning = DistanceExplanation(field, first, second, op, value)
				elseif field == "helpers" or field == "harmers" then
					local spec = TrimText(args or "")
					if spec == "" then spec = defaultUnitSpec(field, 1) or "@self" end
					local relation = field == "helpers" and L.CONDITION_FRIENDLY_RELATIVE or L.CONDITION_HOSTILE_RELATIVE
					meaning = PrioCastLocalise("CONDITION_UNIT_TARGETING_EXPLANATION", {
						comparison = UppercaseFirst(ComparePhrase(op)), count = value, relation = relation, unit = unitLabel(spec),
					})
				end
				if not meaning then
					local metric, metricArgs, metricOp, metricValue = lookup:match("^([%a_][%w_]*)%s*%((.-)%)%s*([!<>=]+)%s*(%-?[%d%.]+)$")
					if not metric then metric, metricOp, metricValue = lookup:match("^([%a_][%w_]*)%s*([!<>=]+)%s*(%-?[%d%.]+)$") end
					if metric then
						local labels = { hp=L.CONDITION_LABEL_TARGET_HEALTH, power=L.CONDITION_LABEL_CURRENT_POWER, powerpct=L.CONDITION_LABEL_POWER_PERCENT, mana=L.CONDITION_LABEL_MANA, manapct=L.CONDITION_LABEL_MANA_PERCENT, cp=L.CONDITION_LABEL_COMBO_POINTS, level=L.CONDITION_LABEL_TARGET_LEVEL, auratime="aura time left" }
						local label = labels[metric]
						local metricUnit = metricArgs and TrimText(metricArgs) or defaultUnitSpec(metric)
						if metric == "hp" and metricUnit then label = metricUnit .. " health percentage" end
						if metric == "level" and metricUnit then label = metricUnit .. " level" end
						if metric == "cp" then
							meaning = PrioCastLocalise("CONDITION_COMBO_POINTS", { comparison = ComparePhrase(metricOp), value = metricValue, unit = metricUnit or defaultUnitSpec(metric) or "@target" })
							label = nil
						end
						if metricUnit and (metric == "power" or metric == "powerpct" or metric == "mana" or metric == "manapct") then label = metricUnit .. " " .. label:sub(1, 1):lower() .. label:sub(2) end
						if label then
							local percent = metric == "hp" or metric == "powerpct" or metric == "manapct"
						meaning = PrioCastLocalise(percent and "CONDITION_PERCENT_COMPARISON" or "CONDITION_COMPARISON", { subject = label, comparison = percent and ComparePercentPhrase(metricOp) or ComparePhrase(metricOp), value = metricValue })
						end
					end
				end
				if not meaning then
					local auraField, auraArgs, auraName, auraOp, auraValue = lookup:match("^(aura[%w]*)%s*%((.-)%)%s*:%s*([^<>=!]+)%s*([!<>=]+)%s*(%-?[%d%.]+)$")
					if auraField ~= "aura" and auraField ~= "auratime" then auraField = nil end
					if not auraField then auraField, auraArgs, auraName = lookup:match("^(aura[%w]*)%s*%((.-)%)%s*:%s*(.+)$") end
					if auraField ~= "aura" and auraField ~= "auratime" then auraField, auraArgs, auraName = nil, nil, nil end
					if not auraField then auraField, auraName, auraOp, auraValue = lookup:match("^(aura[%w]*)%s*:%s*([^<>=!]+)%s*([!<>=]+)%s*(%-?[%d%.]+)$") end
					if auraField ~= "aura" and auraField ~= "auratime" then auraField, auraName, auraOp, auraValue = nil, nil, nil, nil end
					if not auraField then auraField, auraName = lookup:match("^(aura[%w]*)%s*:%s*(.+)$") end
					if auraField ~= "aura" and auraField ~= "auratime" then auraField, auraName = nil, nil end
					if auraField then
						auraName = TrimText(auraName or "")
						local firstArg, secondArg
						if auraArgs then firstArg, secondArg = auraArgs:match("^%s*([^,]*),?%s*([^,]*)%s*$") end
						local firstSpec = TrimText(firstArg or "")
						local secondSpec = TrimText(secondArg or "")
						local subject = firstSpec ~= "" and firstSpec or defaultUnitSpec(auraField, 1) or "@target"
						local caster = secondSpec ~= "" and secondSpec or nil
						local predicate
						if auraField == "auratime" then
							if auraOp then
								local timeComparisons = { ["<"]="less than", ["<="]="at most", [">"]="more than", [">="]="at least", ["="]="exactly", ["=="]="exactly", ["!="]="not exactly" }
								predicate = (timeComparisons[auraOp] or ComparePhrase(auraOp)) .. " " .. auraValue .. " seconds of " .. auraName .. " on " .. subject
							else
							predicate = "Remaining time for " .. auraName .. " on " .. subject
							end
						elseif auraOp then
							predicate = PrioCastLocalise("CONDITION_AURA_STACKS", { comparison = ComparePhrase(auraOp), count = auraValue, aura = auraName, unit = subject })
						else
							predicate = "at least 1 stack of " .. auraName .. " on " .. subject
						end
						if caster then predicate = predicate .. " from " .. caster end
						meaning = predicate
					end
				end
				if not meaning then
					local dispelArgs, dispelRef = lookup:match("^candispel%s*%((.-)%)%s*:%s*(.-)$")
					if not dispelRef then dispelRef = lookup:match("^candispel%s*:%s*(.-)$") end
					if dispelRef and TrimText(dispelRef) ~= "" then
						local normalised = TrimText(dispelRef):lower()
						local oldTypes = { magic=true, disease=true, curse=true, poison=true, enrage=true }
						if not oldTypes[normalised] then
							local subject = dispelArgs and TrimText(dispelArgs) or "@target"
						meaning = TrimText(dispelRef) .. " can dispel an aura on " .. unitLabel(subject)
						end
					end
				end
				if not meaning then
					local castingArgs, castingName = lookup:match("^casting%s*%((.-)%)%s*:%s*(.+)$")
					if not castingName then castingName = lookup:match("^casting%s*:%s*(.+)$") end
					if castingName and TrimText(castingName) ~= "" then
						local subject = castingArgs and (castingArgs:match("^%s*([^,]+)%s*$") or defaultUnitSpec("casting") or "@self") or (defaultUnitSpec("casting") or "@self")
						meaning = unitLabel(subject) .. " is casting " .. TrimText(castingName)
					end
				end
				if not meaning then
					local classArgs, classToken = lookup:match("^class%s*%((.-)%)%s*:%s*([%a_]+)$")
					if not classToken then classToken = lookup:match("^class%s*:%s*([%a_]+)$") end
					if classToken then
						local labels = { warrior="Warrior", paladin="Paladin", hunter="Hunter", rogue="Rogue", priest="Priest", deathknight="Death Knight", death_knight="Death Knight", shaman="Shaman", mage="Mage", warlock="Warlock", druid="Druid" }
						local subject = classArgs and TrimText(classArgs) or defaultUnitSpec("class") or "@target"
						meaning = PrioCastLocalise("CONDITION_CLASS_EXPLANATION", { unit = unitLabel(subject), class = labels[classToken:lower()] or classToken })
					end
					local stance = lookup:match("^stance%s*:%s*(.+)$")
					local readySpell = lookup:match("^ready%s*:%s*(.+)$")
					local usableSpell = lookup:match("^usable%s*:%s*(.+)$")
					local equippedRef = lookup:match("^isequipped%s*:%s*(.+)$")
					if equippedRef then
						meaning = PrioCastLocalise("CONDITION_ISEQUIPPED", { item = TrimText(equippedRef):gsub("^#", "") })
					end
					local itemRef, itemOp, itemValue = lookup:match("^item%s*:%s*([^<>=!]+)%s*([!<>=]+)%s*(%-?[%d%.]+)$")
					if itemRef then
						meaning = PrioCastLocalise("CONDITION_ITEM_COUNT", { comparison = ComparePhrase(itemOp), count = itemValue, item = TrimText(itemRef) })
					else
						itemRef = lookup:match("^item%s*:%s*(.+)$")
						if itemRef then meaning = PrioCastLocalise("CONDITION_ITEM_PRESENT", { item = TrimText(itemRef) }) end
					end
					if stance then meaning = "Your stance/form is " .. TrimText(stance) end
					if readySpell then meaning = TrimText(readySpell) .. " is known and off cooldown" end
					if usableSpell then meaning = TrimText(usableSpell) .. " is castable on its resolved target" end
					local targetingArgs = lookup:match("^targeting%s*%((.-)%)$")
					if targetingArgs then
						local first, second = targetingArgs:match("^%s*([^,]+)%s*,?%s*([^,]*)%s*$")
						first, second = TrimText(first or ""), TrimText(second or "")
						if second == "" then second = "@self" end
						if first ~= "" then meaning = first .. " is targeting " .. second end
					end
				end
				if not meaning then
					local targetField = lookup:match("^([%a_][%w_]*)%s*%(") or lookup
					local meanings = { exists=L.CONDITION_MEANINGS.exists, dead=L.CONDITION_MEANINGS.dead, help=L.CONDITION_MEANINGS.help, harm=L.CONDITION_MEANINGS.harm, moving=L.CONDITION_MEANINGS.moving, rooted=L.CONDITION_MEANINGS.rooted, slowed=L.CONDITION_MEANINGS.slowed, stunned=L.CONDITION_MEANINGS.stunned, incapacitated=L.CONDITION_MEANINGS.incapacitated, disoriented=L.CONDITION_MEANINGS.disoriented, feared=L.CONDITION_MEANINGS.feared, silenced=L.CONDITION_MEANINGS.silenced, disarmed=L.CONDITION_MEANINGS.disarmed, cycloned=L.CONDITION_MEANINGS.cycloned, horrored=L.CONDITION_MEANINGS.horrored, casting=L.CONDITION_MEANINGS.casting, isplayer=L.CONDITION_MEANINGS.isplayer, isboss=L.CONDITION_MEANINGS.isboss, pet=L.CONDITION_MEANINGS.pet, combat=L.CONDITION_MEANINGS.combat, battleground=L.CONDITION_MEANINGS.battleground, stealth=L.CONDITION_MEANINGS.stealth, mounted=L.CONDITION_MEANINGS.mounted, swimming=L.CONDITION_MEANINGS.swimming, underwater=L.CONDITION_MEANINGS.underwater, pvp=L.CONDITION_MEANINGS.pvp, behind=L.CONDITION_MEANINGS.behind, infront=L.CONDITION_MEANINGS.infront }
					local base = meanings[targetField]
					if base then
						local explicitSpec = lookup:match("^[%a_]+%s*%(%s*([^,%)]+)")
						local spec = explicitSpec and TrimText(explicitSpec) or defaultUnitSpec(targetField)
						if spec then
							local predicates = { mounted="is mounted", swimming="is swimming", underwater="is underwater", pvp="is PvP flagged" }
							if predicates[targetField] then
								base = spec .. " " .. predicates[targetField]
							else
								base = base:gsub("the selected unit", spec)
								base = base:gsub("your target", spec)
							end
						end
						meaning = PrioCastLocalise("CONDITION_SIMPLE_CHECK", { condition = base })
					end
				end
			end
			if not meaning then return FinaliseExplanationLines({ PrioCastLocalise("CONDITION_INVALID", { reason = L.CONDITION_SYNTAX_HINT }) }), false end
			if negative and not policyAtom then
				meaning = PrioCastLocalise("CONDITION_NEGATED_MEANING", { meaning = meaning })
			end
			lines[#lines + 1] = meaning
		end
	end
	return FinaliseExplanationLines(lines), true
end
if testHooks then testHooks.explainConditionExpression = ExplainConditionExpression end
