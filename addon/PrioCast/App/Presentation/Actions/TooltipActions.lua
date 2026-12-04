-- Presentation content and interaction for spell, list and condition tooltips.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)
local GameTooltip = WoWUIAPI.getTooltip()
local UNKNOWN_SPELL_ICON = _G.PrioCastModules and _G.PrioCastModules.UnknownSpellIcon

function SpellDisplayData(spellText)
	return GetSpellDisplayData(spellText, GetAccountPreference("spellIds"))
end

-- Keep every spell-icon surface on the same cache, class fallback, and default path.
function SpellDisplayIcon(spellText)
	return GetSpellDisplayIcon(spellText, GetAccountPreference("spellIds"))
end

-- Item rows carry "~i<id>" on the wire and "item:<id>" in the editor, but the
-- tooltip the player wants is the item's own, exactly as a spell row shows its
-- spell's. The id is the only thing needed: the client renders the rest.

-- Always crop displayed spell icons to remove the atlas bezel, including tooltip icons.
local function CroppedTooltipIcon(iconPath, size)
	return "|T" .. tostring(iconPath) .. ":" .. tostring(size or 16) .. ":" .. tostring(size or 16) .. ":0:0:64:64:5:59:5:59|t"
end

local function ShowItemButtonTooltip(button, itemId, spellText)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip:ClearLines()
	local shown = false
	if GameTooltip.SetItemByID then
		local ok = pcall(GameTooltip.SetItemByID, GameTooltip, itemId)
		shown = ok
	end
	if not shown then
		-- Not in the client's item cache: link the id so the tooltip still works.
		local link = "item:" .. tostring(itemId)
		if GameTooltip.SetHyperlink then shown = pcall(GameTooltip.SetHyperlink, GameTooltip, link) end
	end
	if not shown then
		GameTooltip:SetText(SpellRowLabel(spellText), THEME.accent[1], THEME.accent[2], THEME.accent[3])
	end
	if IsItemRowMissingItem(spellText) then
		GameTooltip:AddLine(L.UI_ITEM_NOT_CARRIED_RETAINED, THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], true)
	end
	GameTooltip:Show()
end

function ShowSpellButtonTooltip(button, spellText)
	if not GameTooltip or TrimText(spellText or "") == "" then return end
	local itemId = ParseItemRowToken(spellText) or ParseItemWireToken(spellText)
	if itemId then return ShowItemButtonTooltip(button, itemId, spellText) end
	local spellId, spellName, rank, _, link = SpellDisplayData(spellText)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip:ClearLines()
	local shown = false
	if link and GameTooltip.SetHyperlink then
		local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, link)
		shown = ok
	end
	if not shown and spellId and GameTooltip.SetSpellByID then
		local ok = pcall(GameTooltip.SetSpellByID, GameTooltip, spellId)
		shown = ok
	end
	-- Unlearnt is a warning, not an error: the row is saved and synced, it just
	-- cannot cast yet, so it reads orange like a missing item.
	local unlearnt = not IsSpellKnown(spellText) and not IsItemRowMissingItem(spellText)
	-- A hyperlink can render without an icon, and an unlearnt spell has no icon in
	-- the client's cache at all, so the tooltip is drawn here instead: the spell's
	-- own frame is what makes it look like a learnt spell's. Only a learnt spell
	-- with a real hyperlink keeps the client-rendered form.
	if unlearnt then shown = false end
	if not shown then
		local nameColour = unlearnt and THEME.warningOrange or THEME.accent
		-- The unlearnt path cannot use SetSpellByID, so the icon has to be drawn
		-- from the catalogue: without it the tooltip has no icon where a learnt
		-- spell's would, which is exactly how it looks broken.
		-- Resolve the icon by id first: ids are locale-proof, and the client can
		-- answer for an unlearnt spell's texture by id where it cannot by name.
		local iconPath
		if spellId and spellId > 0 then iconPath = SpellDisplayIcon("#" .. tostring(spellId)) end
		if not iconPath or iconPath == UNKNOWN_SPELL_ICON then iconPath = SpellDisplayIcon(spellText) end
		if iconPath == UNKNOWN_SPELL_ICON then iconPath = nil end
		local title = spellName or spellText
		if type(title) ~= "string" or title == "" then title = spellText end
		if iconPath then title = CroppedTooltipIcon(iconPath, 16) .. " " .. title end
		GameTooltip:SetText(title, nameColour[1], nameColour[2], nameColour[3])
		if rank and rank ~= "" then
			local rankColour = unlearnt and THEME.warningOrange or THEME.serverLogText
			GameTooltip:AddLine(rank, rankColour[1], rankColour[2], rankColour[3])
		end
	end
	if IsItemRowMissingItem(spellText) then
		GameTooltip:AddLine(L.UI_ITEM_NOT_CARRIED_RETAINED, THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], true)
	elseif not IsSpellKnown(spellText) then
		GameTooltip:AddLine(L.UI_NOT_LEARNED_RETAINED_LOCALLY, THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], true)
		local metadata = ApplicationPorts.spellbook.classSpellMetadata(spellText)
		if metadata then
			local sourceKey = ({ trainer = "UI_UNLEARNED_SOURCE_TRAINER", talent = "UI_UNLEARNED_SOURCE_TALENT",
				classQuest = "UI_UNLEARNED_SOURCE_CLASS_QUEST", starting = "UI_UNLEARNED_SOURCE_STARTING" })[metadata.source]
			if sourceKey then
				local sourceLabel = L[sourceKey]
				if metadata.source == "talent" and metadata.talentTree then
					sourceLabel = PrioCastLocalise("UI_UNLEARNED_SOURCE_TALENT_TREE", { tree = metadata.talentTree })
				end
				local level = tonumber(metadata.level)
				local hint = level and PrioCastLocalise("UI_UNLEARNED_ACQUISITION_LEVEL", { source = sourceLabel, level = level })
					or PrioCastLocalise("UI_UNLEARNED_ACQUISITION_LEVEL_UNKNOWN", { source = sourceLabel })
				-- Every line describing an unlearnt spell reads orange, including the
				-- acquisition hint: it is one state, not two.
				GameTooltip:AddLine(hint, THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], true)
			end
		end
	end
	GameTooltip:Show()
end

function CreateSpellButtonTooltipAction(spellText)
	return function(button) ShowSpellButtonTooltip(button, spellText) end
end


local function ColourFocusReference(text)
	text = tostring(text or "")
	return text:gsub("@focus", function(found) return ThemeColourMarkup("focusPurple", found) end)
end

local function ConditionKeywordSet()
	local keywords = { skip = true }
	for _, section in ipairs(L.CONDITION_REFERENCE or {}) do
		for _, condition in ipairs(section[2] or {}) do keywords[condition.field:lower()] = true end
	end
	return keywords
end

local function ConditionPlaceholderColours()
	-- Derive tokens from localized signatures and explanations rather than
	-- hard-coding English placeholders such as STANCE or SPELL_NAME.
	local colours = {}
	for _, section in ipairs(L.CONDITION_REFERENCE or {}) do
		for _, condition in ipairs(section[2] or {}) do
			local syntax = tostring(condition.syntax or "")
			local definitionPart = syntax:match(":%s*([^%s%[%]]+)") or ""
			for token in syntax:gmatch("[A-Z][A-Z0-9_]*") do
				if token == "OP" then
					colours[token] = "operatorWhite"
				elseif definitionPart:find(token, 1, true) then
					colours[token] = "definitionBlue"
				else
					colours[token] = colours[token] or "comparatorBlue"
				end
			end
			if definitionPart ~= "" then
				for token in tostring(condition.help or ""):gmatch("[A-Z][A-Z0-9_]*") do
					if not colours[token] then colours[token] = "definitionBlue" end
				end
			end
		end
	end
	return colours
end

local CONDITION_DEFINITION_FIELDS = { aura = true, auratime = true, casting = true, candispel = true,
	ready = true, usable = true, item = true, stance = true }

local function IsConditionDefinitionColon(text, index)
	local prefix = TrimText(text:sub(1, index - 1))
	if prefix:match("in%s+aura$") then return true end
	local call = prefix:match("([%a_][%w_]*%b())$")
	if call then
		local field = call:match("^([%a_][%w_]*)")
		return field and CONDITION_DEFINITION_FIELDS[field:lower()] or false
	end
	local field = prefix:match("([%a_][%w_]*)$")
	return field and CONDITION_DEFINITION_FIELDS[field:lower()] or false
end

function ColourConditionSource(text)
	text = tostring(text or "")
	local keywords, placeholderColours, output, index, alreadyColoured = ConditionKeywordSet(), ConditionPlaceholderColours(), {}, 1, false
	while index <= #text do
		local colourStart, colourEnd = text:find("|c%x%x%x%x%x%x%x%x", index)
		local resetStart, resetEnd = text:find("|r", index, true)
		if colourStart == index then
			output[#output + 1] = text:sub(colourStart, colourEnd)
			index, alreadyColoured = colourEnd + 1, true
		elseif resetStart == index then
			output[#output + 1] = "|r"
			index, alreadyColoured = resetEnd + 1, false
		elseif alreadyColoured then
			output[#output + 1] = text:sub(index, index)
			index = index + 1
		else
			local rest = text:sub(index)
			local spec = rest:match("^@[%a_][%w_]*")
			if spec then
				local afterName = index + #spec
				local lower = spec:lower()
				if (lower == "@unit" or lower == "@unitguid") and text:sub(afterName, afterName) == "(" then
					local close = text:find(")", afterName + 1, true)
					if close then spec = text:sub(index, close); afterName = close + 1 end
				end
				output[#output + 1] = ThemeColourMarkup("specGreen", spec)
				index = afterName
			else
				local operator = rest:match("^(>=)") or rest:match("^(<=)") or rest:match("^(==)") or rest:match("^(!=)") or rest:match("^(>)") or rest:match("^(<)") or rest:match("^(=)")
				local definition = IsConditionDefinitionColon(text, index) and rest:match("^:%s*([^<>=!%]%[,]+)") or nil
				local comparisonPhrase
				for _, phrase in ipairs({ "not exactly", "more than", "at least", "less than", "at most", "exactly", "above", "below" }) do
					if rest:sub(1, #phrase):lower() == phrase then
						local afterPhrase = rest:sub(#phrase + 1, #phrase + 1)
						if afterPhrase == "" or afterPhrase:match("[%s%p]") then comparisonPhrase = rest:sub(1, #phrase); break end
					end
				end
				local number = rest:match("^%-?%d+%.?%d*%%?")
				if number and rest:sub(#number + 1, #number + 1):match("[%a_]") then number = nil end
				if operator then
					output[#output + 1] = ThemeColourMarkup("operatorWhite", operator)
					index = index + #operator
				elseif definition and TrimText(definition) ~= "" then
					local prefix = rest:match("^:%s*") or ":"
					local trailingSpace = definition:match("%s+$") or ""
					output[#output + 1] = ThemeColourMarkup("operatorWhite", prefix)
					output[#output + 1] = ThemeColourMarkup("definitionBlue", TrimText(definition)) .. trailingSpace
					index = index + #prefix + #definition
				elseif comparisonPhrase then
					output[#output + 1] = ThemeColourMarkup("operatorWhite", comparisonPhrase)
					index = index + #comparisonPhrase
				elseif number then
					output[#output + 1] = ThemeColourMarkup("comparatorBlue", number)
					index = index + #number
				else
					local word = rest:match("^[A-Za-z_][A-Za-z0-9_]*")
					if rest:sub(1, 1) == "!" then
						output[#output + 1] = ThemeColourMarkup("operatorWhite", "!")
						index = index + 1
					elseif word and placeholderColours[word] then
						output[#output + 1] = ThemeColourMarkup(placeholderColours[word], word)
						index = index + #word
					elseif word and (keywords[word:lower()] or word:lower() == "and" or word:lower() == "or") then
						local colour = (word:lower() == "and" or word:lower() == "or") and "operatorWhite" or "conditionYellow"
						output[#output + 1] = ThemeColourMarkup(colour, word)
						index = index + #word
					else
						output[#output + 1] = word or text:sub(index, index)
						index = index + #(word or " ")
					end
				end
			end
		end
	end
	return table.concat(output)
end

local function InvalidAtomSet(warning)
	local found = {}
	for _, atom in ipairs((warning and warning.invalidAtoms) or {}) do found[atom:lower()] = true end
	return found
end

local function ColourDisabledConditionAtoms(text, warning, invalidWarning)
	text = tostring(text or "")
	local invalid = InvalidAtomSet(invalidWarning)
	for _, atom in ipairs((warning and warning.disabledConditionAtoms) or {}) do
		if atom ~= "" and not invalid[atom:lower()] then
			local pattern = EscapeLuaPattern(atom)
			text = text:gsub(pattern, function(found) return ThemeColourMarkup("warningOrange", found) end)
		end
	end
	return text
end

local function ColourInvalidConditionAtoms(text, warning)
	text = tostring(text or "")
	for _, atom in ipairs((warning and warning.invalidAtoms) or {}) do
		if atom ~= "" then
			local pattern = EscapeLuaPattern(atom)
			text = text:gsub(pattern, function(found) return ThemeColourMarkup("error", found) end)
		end
	end
	return text
end

local function ConditionDefinitionNames(expression)
	local names, seen = {}, {}
	for _, atom in ipairs(SplitConditionAtoms(tostring(expression or ""))) do
		local source = TrimText(atom:gsub("^!+", ""))
		local reference
		if source:match("^in%s+aura%s*:") then
			reference = source:match("^in%s+aura%s*:%s*(.+)$")
		else
			local field = source:match("^([%a_][%w_]*)")
			if field and ({ aura = true, auratime = true, casting = true, candispel = true, ready = true, usable = true })[field:lower()] then
				reference = source:match("^[%a_][%w_]*%s*%b()%s*:%s*(.+)$")
					or source:match("^[%a_][%w_]*%s*:%s*(.+)$")
			end
		end
		local name = reference and TrimText(reference:match("^([^<>=!%,]+)")) or ""
		if name ~= "" and not seen[name:lower()] then
			seen[name:lower()] = true
			names[#names + 1] = name
		end
	end
	return names
end

local function ColourConditionDefinitionNames(text, expression)
	local names = ConditionDefinitionNames(expression)
	if #names == 0 then return text end
	local output, index, alreadyColoured = {}, 1, false
	while index <= #text do
		local colourStart, colourEnd = text:find("|c%x%x%x%x%x%x%x%x", index)
		local resetStart, resetEnd = text:find("|r", index, true)
		if colourStart == index then
			output[#output + 1] = text:sub(colourStart, colourEnd); index = colourEnd + 1; alreadyColoured = true
		elseif resetStart == index then
			output[#output + 1] = "|r"; index = resetEnd + 1; alreadyColoured = false
		elseif alreadyColoured then
			output[#output + 1] = text:sub(index, index); index = index + 1
		else
			local matched
			for _, name in ipairs(names) do
				local candidate = text:sub(index, index + #name - 1)
				local before = index > 1 and text:sub(index - 1, index - 1) or ""
				local after = text:sub(index + #name, index + #name)
				if candidate:lower() == name:lower()
					and (before == "" or not before:match("[%w_]"))
					and (after == "" or not after:match("[%w_]")) then matched = candidate; break end
			end
			if matched then
				output[#output + 1] = ThemeColourMarkup("definitionBlue", matched); index = index + #matched
			else
				output[#output + 1] = text:sub(index, index); index = index + 1
			end
		end
	end
	return table.concat(output)
end

function CreateSavedListTooltipAction(savedName, savedText, savedRows)
	return function(frame)
		if not GameTooltip then return end
		GameTooltip:SetOwner(frame, "ANCHOR_RIGHT"); GameTooltip:ClearLines()
		GameTooltip:SetText(savedName, THEME.accent[1], THEME.accent[2], THEME.accent[3])
		local savedModel = GetSavedListTooltipModel(savedName)
		local savedData = savedModel and savedModel.data
		if savedModel and savedModel.rankOutdated then GameTooltip:AddLine(L.UI_LIST_NEEDS_SYNC_TOOLTIP, THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], true) end
		local rows = type(savedRows) == "table" and savedRows or ParseRotationText(savedText)
		local ruleReport = AnalyseServerDisabledRows(rows)
		local invalidReport = AnalyseInvalidConditionRows(rows)
		local missingFocus = not FocusUnitAvailable() and RotationReferencesFocus(rows)
		local missingItemReport = AnalyseMissingItemRows(rows)
		-- Every reason a list will not run is listed, most severe first, and the
		-- missing focus goes at the top: it is the only one the player fixes on
		-- their own, and the one whose rows silently stop firing. Listing a single
		-- warning here would hide the others.
		if missingFocus and not FocusSpecDisabled() then GameTooltip:AddLine(L.UI_MISSING_FOCUS_INDICATOR, THEME.focusPurple[1], THEME.focusPurple[2], THEME.focusPurple[3], true) end
		if invalidReport.any then GameTooltip:AddLine(L.UI_LIST_INVALID_CONDITIONS_TOOLTIP, THEME.error[1], THEME.error[2], THEME.error[3], true) end
		if ruleReport.any then GameTooltip:AddLine(L.UI_LIST_SERVER_DISABLED_RULES_TOOLTIP, THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], true) end
		if AnalyseUnlearntRows(rows) then GameTooltip:AddLine(L.UI_LIST_UNLEARNT_SPELLS_TOOLTIP, THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], true) end
		if missingItemReport.any then GameTooltip:AddLine(L.UI_LIST_MISSING_ITEMS_TOOLTIP, THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], true) end
		for rowIndex, row in ipairs(rows) do
			local condition = TrimText(row.conditions or "")
			local target = TrimText(row.target or "")
			local namedTarget = target:match("^unit:(.+)$")
			local targetLabel = namedTarget and ("@unit(" .. namedTarget .. ")") or (target ~= "" and ("@" .. target) or "")
			local spell = tostring(row.spell or "")
			local known = spell ~= "" and RowIsUsable(spell)
			local rowDisabled = row.enabled == false or not known
			local iconPath = SpellDisplayIcon(spell)
			local missingItem = missingItemReport.rows[rowIndex]
			-- Unlearnt spells and un-carried items are warnings (orange); only an
			-- invalid condition or a server rule blocks the row (red).
			local unlearnt = not missingItem and spell ~= "" and not IsSpellKnown(spell)
			local spellLabel = (missingItem or unlearnt) and ThemeColourMarkup("warningOrange", SpellRowLabel(spell))
				or SpellRowLabel(spell)
			local warning = ruleReport.rows[rowIndex]
			local invalidWarning = invalidReport.rows[rowIndex]
			local detail = iconPath and (CroppedTooltipIcon(iconPath, 16) .. " " .. spellLabel) or spellLabel
			if condition ~= "" then
				local colouredCondition = condition
				colouredCondition = ColourDisabledConditionAtoms(colouredCondition, warning, invalidWarning)
				colouredCondition = ColourInvalidConditionAtoms(colouredCondition, invalidWarning)
				if missingFocus and not FocusSpecDisabled() then colouredCondition = ColourFocusReference(colouredCondition) end
				colouredCondition = ColourConditionSource(colouredCondition)
				detail = detail .. ": " .. colouredCondition
			end
			if targetLabel ~= "" then
				local targetColour = warning and warning.target and "warningOrange" or (missingFocus and not FocusSpecDisabled() and target:lower() == "focus" and "focusPurple" or "accent")
				detail = detail .. " > " .. ThemeColourMarkup(targetColour, targetLabel)
			end
			GameTooltip:AddLine(detail, THEME.text[1], THEME.text[2], THEME.text[3], false)
		end
		GameTooltip:Show()
	end
end
function SetConditionTooltip(editBox, getServerWarning)
	if not editBox or not editBox.SetScript then return end
	editBox:EnableMouse(true)
	editBox:SetScript("OnEnter", function(self)
		local text = self.GetText and self:GetText() or ""
		local lines, valid = ExplainConditionExpression(text)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:ClearLines()
		if GameTooltip.SetMinimumWidth then GameTooltip:SetMinimumWidth(270) end
		local warning, invalidWarning
		if getServerWarning then warning, invalidWarning = getServerWarning() end
		GameTooltip:AddLine(valid and L.UI_CONDITION_EXPLANATION or L.UI_INVALID_CONDITION,
			invalidWarning and invalidWarning.any and THEME.error[1] or THEME.accent[1],
			invalidWarning and invalidWarning.any and THEME.error[2] or THEME.accent[2],
			invalidWarning and invalidWarning.any and THEME.error[3] or THEME.accent[3])
		local missingFocus = not FocusUnitAvailable() and ConditionReferencesFocus(text)
		for _, line in ipairs(lines) do
			local shown = ColourDisabledConditionAtoms(line, warning, invalidWarning)
			shown = ColourInvalidConditionAtoms(shown, invalidWarning)
			if warning and warning.focusDisabled then
				shown = shown:gsub(" " .. EscapeLuaPattern(L.UI_CONDITION_FOCUS_MISSING_NOTE), "")
			elseif missingFocus then
				shown = ColourFocusReference(shown)
			end
			if valid then shown = ColourConditionDefinitionNames(shown, text) end
			shown = ColourConditionSource(shown)
			GameTooltip:AddLine(shown, THEME.text[1], THEME.text[2], THEME.text[3], false)
		end
		if invalidWarning and invalidWarning.any then
			GameTooltip:AddLine(L.UI_INVALID_CONDITION_ROW_TOOLTIP, THEME.error[1], THEME.error[2], THEME.error[3], true)
			GameTooltip:AddLine(PrioCastLocalise("UI_INVALID_CONDITION_DETAILS_TOOLTIP", {
				conditions = table.concat(invalidWarning.invalidAtoms, ", "),
			}), THEME.error[1], THEME.error[2], THEME.error[3], true)
		end
		local note = ServerDisabledRuleNote(warning)
		if note ~= "" then GameTooltip:AddLine(note, THEME.warningOrange[1], THEME.warningOrange[2], THEME.warningOrange[3], true) end
		if missingFocus and not (warning and warning.focusDisabled) then
			GameTooltip:AddLine(L.UI_CONDITION_FOCUS_MISSING_NOTE, THEME.focusPurple[1], THEME.focusPurple[2], THEME.focusPurple[3], true)
		end
		GameTooltip:Show()
	end)
	editBox:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
end
