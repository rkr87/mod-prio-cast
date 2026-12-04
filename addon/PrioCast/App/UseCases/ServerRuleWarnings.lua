-- Application analysis and notices for server-disabled rotation rules.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local disabledConditions, disabledTargets = GetServerRuleConfiguration()
SubscribePrioCastEvent("application/server-status-changed", function()
	disabledConditions, disabledTargets = GetServerRuleConfiguration()
end)

local function TargetSpecClass(spec)
	spec = TrimLowerText(spec)
	if spec == "focus" or spec:match("^unitguid%(") then return "unitguid" end
	if spec:match("^unit%(") then return "unit" end
	return spec
end

local function ConditionField(atom)
	local token = TrimLowerText(atom)
	if token == "" or token == "skip" or token == "!skip" then return nil end
	while token:sub(1, 1) == "!" do token = TrimText(token:sub(2)) end
	local field = token:match("^([%a_][%w_]*)")
	return field and field:lower() or nil
end

local function ConditionSpecDisabled(atom)
	local lower = tostring(atom or ""):lower()
	local pos = 1
	while true do
		local first, after, spec = lower:find("@([%w_]+)", pos)
		if not first then return false end
		local token = spec
		if lower:sub(after + 1, after + 1) == "(" then
			local depth, close = 0, nil
			for i = after + 1, #lower do
				local c = lower:sub(i, i)
				if c == "(" then depth = depth + 1 elseif c == ")" then depth = depth - 1; if depth == 0 then close = i; break end end
			end
			if close then token = token .. lower:sub(after + 1, close); after = close end
		end
		local key = TargetSpecClass(token)
		if (disabledTargets and (disabledTargets.all or disabledTargets[key])) or (disabledConditions and disabledConditions.spec) then return true end
		pos = after + 1
	end
end

function ConditionReferencesFocus(text)
	return tostring(text or ""):lower():find("@focus[%W]") ~= nil or tostring(text or ""):lower():sub(-6) == "@focus"
end
function FocusSpecDisabled()
	return (disabledTargets and (disabledTargets.all or disabledTargets.unitguid))
		or (disabledConditions and disabledConditions.spec) or false
end

function GetServerDisabledRuleWarning(row)
	local warning = { any = false, conditions = {}, disabledConditionAtoms = {}, conditionTarget = false, target = false, focusDisabled = false }
	-- Report the rule for every saved row, enabled or not. "Enabled" is about
	-- whether a row will run, not whether the server would reject its conditions,
	-- and a row is force-disabled for an unlearnt spell: returning early here made
	-- the condition and target warnings vanish for exactly the rows that still
	-- had something to tell the player.
	if type(row) ~= "table" then return warning end
	warning.focusDisabled = (ConditionReferencesFocus(row.conditions) or TrimLowerText(row.target) == "focus") and FocusSpecDisabled() or false
	local seen = {}
	local function addCondition(name, atom)
		if name and disabledConditions and disabledConditions[name] then
			if not seen[name] then
				seen[name] = true
				warning.conditions[#warning.conditions + 1] = name
			end
			warning.disabledConditionAtoms[#warning.disabledConditionAtoms + 1] = TrimText(atom)
		end
	end
	local groups = SplitConditionGroups(tostring(row.conditions or ""))
	for _, group in ipairs(groups or {}) do
		for _, atom in ipairs(SplitConditionAtoms(tostring(group))) do
			local token = TrimText(atom):gsub("^!+", "")
			if token:sub(1, 1) == "@" then
				local rawSpec = token:sub(2):lower()
				local key = TargetSpecClass(rawSpec)
				if (disabledTargets and (disabledTargets.all or disabledTargets[key])) or (disabledConditions and disabledConditions.spec) then
					warning.conditionTarget = true
					warning.disabledConditionAtoms[#warning.disabledConditionAtoms + 1] = TrimText(atom)
				end
			else
				addCondition(ConditionField(atom), atom)
				if ConditionSpecDisabled(atom) then
					warning.conditionTarget = true
					warning.disabledConditionAtoms[#warning.disabledConditionAtoms + 1] = TrimText(atom)
				end
			end
		end
	end
	local target = TrimLowerText(row.target)
	if target ~= "" and target ~= "default" then
        local spec = target:match("^unit:(.+)$") and "unit" or target
        spec = TargetSpecClass(spec)
        if (disabledTargets and (disabledTargets.all or disabledTargets[spec])) or (disabledConditions and disabledConditions.spec) then warning.target = true end
    end
	warning.any = #warning.conditions > 0 or warning.conditionTarget or warning.target
	table.sort(warning.conditions)
	return warning
end

-- Rows naming a spell the player has not learnt. Like a missing item these do
-- not block a sync, so the list border and tooltip report them as warnings.
function AnalyseUnlearntRows(rows)
	-- Initialise force-disables an unlearnt row, so the enabled flag cannot be
	-- used as the filter here: it would exclude exactly the rows we are looking
	-- for and this check could never fire. forcedDisabled is set only for a
	-- named spell the player does not know and that is not a missing item.
	for _, row in ipairs(InitialiseRotationRows(type(rows) == "table" and rows or {})) do
		local spell = TrimText(row.spell or "")
		if spell ~= "" and row.forcedDisabled == true and not IsItemRowMissingItem(spell) then return true end
	end
	return false
end

-- Rows naming an item the player is not carrying. They stay in the rotation and
-- stay synced; the list tooltip flags them in orange like an unlearnt spell.
function AnalyseMissingItemRows(rows)
	local report = { any = false, affectedRows = 0, rows = {}, names = {} }
	for index, row in ipairs(InitialiseRotationRows(type(rows) == "table" and rows or {})) do
		local spell = TrimText(row.spell or "")
		if spell ~= "" and (row.enabled ~= false or row.forcedDisabled == true) and IsItemRowMissingItem(spell) then
			report.any = true
			report.affectedRows = report.affectedRows + 1
			report.rows[index] = true
			local label = SpellRowLabel(spell)
			if label and label ~= "" then report.names[#report.names + 1] = label end
		end
	end
	return report
end

function AnalyseServerDisabledRows(rows)
	local report = { any = false, focusDisabled = false, affectedRows = 0, conditionRows = 0, targetRows = 0, rows = {}, names = {} }
	local normalised = InitialiseRotationRows(type(rows) == "table" and rows or {})
	for index, row in ipairs(normalised) do
		-- A row the player switched off is not worth reporting, but a row the addon
		-- disabled for an unlearnt spell is: its conditions still apply once learnt.
		if row.enabled ~= false or row.forcedDisabled == true then
			local warning = GetServerDisabledRuleWarning(row)
			if warning.any then
				report.any = true
				report.focusDisabled = report.focusDisabled or warning.focusDisabled
				report.affectedRows = report.affectedRows + 1
				if #warning.conditions > 0 then report.conditionRows = report.conditionRows + 1 end
				if warning.target or warning.conditionTarget then report.targetRows = report.targetRows + 1 end
				report.rows[index] = warning
				for _, name in ipairs(warning.conditions) do report.names[name] = true end
				if warning.conditionTarget or warning.target then report.names.spec = true end
			end
		end
	end
	return report
end


function GetSavedListServerRuleWarning(name)
	local data = ApplicationPorts.lists.get(name)
	if not data then return { any = false, affectedRows = 0, rows = {}, names = {} } end
	local rows = type(data.rows) == "table" and data.rows or ParseRotationText(data.rotation or "")
	return AnalyseServerDisabledRows(rows)
end

function CollectServerDisabledRuleNotice()
	local affectedLists, totalRows, affectedRules = {}, 0, {}
	local function collectRules(report)
		for name in pairs(report.names or {}) do affectedRules[name] = true end
	end
	for _, name in ipairs(ApplicationPorts.lists.sortedNames()) do
		local report = GetSavedListServerRuleWarning(name)
		if report.any then
			affectedLists[#affectedLists + 1] = name
			totalRows = totalRows + report.affectedRows
			collectRules(report)
		end
	end
	local currentReport = AnalyseServerDisabledRows(rotationRows or {})
	local activeName = GetCharacterPreference("activeList")
	local activeAlreadyReported = false
	for _, name in ipairs(affectedLists) do if activeName and name:lower() == tostring(activeName):lower() then activeAlreadyReported = true end end
	if currentReport.any and not activeAlreadyReported then
		affectedLists[#affectedLists + 1] = "{current-rotation}"
		totalRows = totalRows + currentReport.affectedRows
		collectRules(currentReport)
	end
	local ruleNames = {}
	for name in pairs(affectedRules) do ruleNames[#ruleNames + 1] = name end
	table.sort(ruleNames)
	return affectedLists, totalRows, ruleNames
end

function NotifyServerDisabledRules()
	local affectedLists, totalRows, ruleNames = CollectServerDisabledRuleNotice()
	if #affectedLists == 0 then serverRuleWarningSignature = ""; return false end
	local ruleText = table.concat(ruleNames, ", ")
	local signature = table.concat(affectedLists, ",") .. ":" .. tostring(totalRows) .. ":" .. ruleText .. ":" .. tostring(disabledTargets)
	if signature == serverRuleWarningSignature then return true end
	serverRuleWarningSignature = signature
	PublishApplicationNotice("warning", "UI_SERVER_DISABLED_RULES_CHAT_NOTICE", {
		lists = table.concat(affectedLists, ", "), rows = totalRows, rules = ruleText,
	})
	return true
end

_G.PrioCastModules.ServerRuleWarnings = {
	row = GetServerDisabledRuleWarning,
	rows = AnalyseServerDisabledRows,
	conditionReferencesFocus = ConditionReferencesFocus,
	focusSpecDisabled = FocusSpecDisabled,
}
