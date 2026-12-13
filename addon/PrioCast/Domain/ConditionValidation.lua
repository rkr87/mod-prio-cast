-- Domain grammar parsing and validation for condition expressions.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

-- Strip texture/hyperlink markup so pasted spell or item links read as names.
function StripWowLinks(text)
	text = text:gsub("|c%x+|H[^|]*|h%[(.-)%]|h|r", "%1")
	text = text:gsub("|H[^|]*|h%[(.-)%]|h|r", "%1")
	return text
end

function SplitConditionGroups(text)
	text = StripWowLinks(TrimText(text))
	-- Keep accepting the old [a,b][c] syntax as OR groups.
	if text:match("^%[") then
		local groups, rest = {}, text
		while rest:match("^%s*%[") do
			local open = rest:find("[", 1, true); local close = rest:find("]", open + 1, true)
			if not close then return { text }, false, "missing-closing-bracket" end
			groups[#groups + 1] = TrimText(rest:sub(open + 1, close - 1)); rest = TrimText(rest:sub(close + 1))
		end
		if #groups > 0 and rest == "" then return groups, true end
	end
	if text == "" then return {}, true end

	-- Tokenize the readable expression. Parentheses attached to a condition
	-- name (enemies(10), distance3d(20), etc.) are part of that atom.
	-- Tokenize the readable expression; parentheses after a name belong to its
	-- atom, and quoted text is copied verbatim.
	local tokens, buf, i, functionDepth, inQuotes = {}, "", 1, 0, false
	local function flush()
		local word = TrimText(buf); buf = ""
		if word == "" then return end
		local upper = word:upper()
		tokens[#tokens + 1] = (upper == "AND" or upper == "OR") and upper or word
	end
	while i <= #text do
		local c = text:sub(i, i)
		if inQuotes then
			buf = buf .. c
			if c == '"' then inQuotes = false end
		elseif c == '"' then
			buf = buf .. c
			inQuotes = true
		elseif functionDepth > 0 then
			buf = buf .. c
			if c == "(" then functionDepth = functionDepth + 1 elseif c == ")" then functionDepth = functionDepth - 1 end
		elseif c == "(" then
			if buf:match("^!*[@%a_][%w_]*$") then buf = buf .. c; functionDepth = 1
			else flush(); tokens[#tokens + 1] = "(" end
		elseif c == ")" then flush(); tokens[#tokens + 1] = ")"
		elseif c == "," then flush(); tokens[#tokens + 1] = "AND"
		elseif c == "*" then flush(); tokens[#tokens + 1] = "OR"
		elseif c:match("%s") then
			local j = i
			while j <= #text and text:sub(j, j):match("%s") do j = j + 1 end
			local word = text:sub(j):match("^([%a]+)")
			local afterWord = word and text:sub(j + #word, j + #word) or ""
			local upper = word and word:upper() or ""
			if (upper == "AND" or upper == "OR") and not afterWord:match("[%w_]") then
				flush(); tokens[#tokens + 1] = upper; i = j + #word - 1
			else
				if buf ~= "" then buf = buf .. " " end
				i = j - 1
			end
		else buf = buf .. c end
		i = i + 1
	end
	flush()

	-- Parse with AND precedence; reject malformed syntax safely rather than
	-- accidentally turning an invalid expression into an unconditional row.
	local pos, parseOr = 1, nil
	local function parsePrimary()
		local token = tokens[pos]
		if token == "!" or (token and token:upper() == "NOT") then
			if tokens[pos + 1] == "(" then
				pos = pos + 2
				local node = parseOr()
				if not node or tokens[pos] ~= ")" then return nil end
				pos = pos + 1
				return { neg = true, left = node }
			end
		end
		if token == "(" then
			pos = pos + 1
			local node = parseOr()
			if not node or tokens[pos] ~= ")" then return nil end
			pos = pos + 1
			return node
		end
		if token and token ~= "AND" and token ~= "OR" and token ~= ")" then
			pos = pos + 1
			return { atom = token }
		end
		return nil
	end
	local function parseAnd()
		local node = parsePrimary(); if not node then return nil end
		while tokens[pos] == "AND" do
			pos = pos + 1
			local right = parsePrimary(); if not right then return nil end
			node = { op = "AND", left = node, right = right }
		end
		return node
	end
	parseOr = function()
		local node = parseAnd(); if not node then return nil end
		while tokens[pos] == "OR" do
			pos = pos + 1
			local right = parseAnd(); if not right then return nil end
			node = { op = "OR", left = node, right = right }
		end
		return node
	end
	local tree = parseOr()
	if not tree or pos <= #tokens then return { text }, false, "malformed-expression" end

	-- Push negation to atoms (De Morgan) so !(a OR b) matches server semantics.
	local function pushNeg(node, negated)
		if node.neg then return pushNeg(node.left, not negated) end
		if node.atom then
			local lead = node.atom:match("^(!*)") or ""
			local bare = node.atom:sub(#lead + 1)
			local negatedAtom = (#lead % 2 == 1)
			if negated then negatedAtom = not negatedAtom end
			if negatedAtom and bare:sub(1, 1) == "@" then return nil end
			return { atom = (negatedAtom and "!" or "") .. bare }
		end
		local left = pushNeg(node.left, negated)
		local right = pushNeg(node.right, negated)
		if not left or not right then return nil end
		local op = node.op
		if negated then op = (op == "AND") and "OR" or "AND" end
		return { op = op, left = left, right = right }
	end
	tree = pushNeg(tree, false)
	if not tree then return { text }, false, "malformed-expression" end

	-- The server wire format is OR-of-AND bracket groups; convert to DNF.
	-- Bound expansion to keep a long pasted expression from growing without limit.
	local function toDNF(node)
		if node.atom then return { { node.atom } } end
		local left, right = toDNF(node.left), toDNF(node.right)
		if not left or not right then return nil end
		local out = {}
		if node.op == "OR" then
			for _, group in ipairs(left) do out[#out + 1] = group end
			for _, group in ipairs(right) do out[#out + 1] = group end
			if #out > 256 then return nil end
		else
			for _, a in ipairs(left) do
				for _, b in ipairs(right) do
					if #out >= 256 then return nil end
					local group = {}; for _, atom in ipairs(a) do group[#group + 1] = atom end
					for _, atom in ipairs(b) do group[#group + 1] = atom end
					out[#out + 1] = group
				end
			end
		end
		return out
	end
	local dnf = toDNF(tree)
	if not dnf then return { text }, false, "expression-too-complex" end
	local groups = {}
	for _, group in ipairs(dnf) do groups[#groups + 1] = table.concat(group, ",") end
	return groups, true
end

SplitConditionAtoms = function(text)
	local atoms, start, depth, inQuotes = {}, 1, 0, false
	for i = 1, #text do
		local ch = text:sub(i, i)
		if ch == '"' then inQuotes = not inQuotes end
		if not inQuotes then
			if ch == "(" then depth = depth + 1
			elseif ch == ")" and depth > 0 then depth = depth - 1
			elseif ch == "," and depth == 0 then atoms[#atoms + 1] = TrimText(text:sub(start, i - 1)); start = i + 1 end
		end
	end
	atoms[#atoms + 1] = TrimText(text:sub(start))
	return atoms
end

local function ValidUnitSpec(spec)
	if type(spec) ~= "string" or spec:sub(1, 1) ~= "@" then return false end
	local token = spec:sub(2):lower()
	if (SERVER_SPECS[token] and token ~= "unit" and token ~= "unitguid") or CLIENT_UNIT_SPECS[token] then return true end
	local name = token:match("^unit%((.*)%)$")
	if name then name = name:gsub('^"(.*)"$', "%1"); return name ~= "" and #name <= 64 end
	local guid = token:match("^unitguid%(([%x]+)%)$")
	return guid ~= nil and #guid > 0 and #guid <= 16
end

local function SplitConditionArguments(text)
	local args, start, depth = {}, 1, 0
	for i = 1, #text do
		local char = text:sub(i, i)
		if char == "(" then depth = depth + 1
		elseif char == ")" then depth = depth - 1; if depth < 0 then return nil end
		elseif char == "," and depth == 0 then args[#args + 1] = TrimText(text:sub(start, i - 1)); start = i + 1 end
	end
	if depth ~= 0 then return nil end
	local tail = TrimText(text:sub(start))
	if tail ~= "" or #text > 0 then args[#args + 1] = tail end
	return args
end

local function IsFiniteNumberText(text)
	local number = tonumber(text)
	return number ~= nil and number == number and number ~= math.huge and number ~= -math.huge
end

local function ValidConditionAtom(rawAtom)
	local atom = TrimText(rawAtom):gsub("^!+", "")
	if atom == "" then return false end
	if atom == "skip" then return true end
	if atom:sub(1, 1) == "@" then return ValidUnitSpec(atom) end
	local name = atom:match("^([%a_][%w_]*)")
	local field = name and name:lower()
	if not field or not KNOWN_CONDITION_FIELDS[field] then return false end
	local rest = atom:sub(#name + 1)
	local args, afterArgs
	if rest:sub(1, 1) == "(" then
		local depth, close = 0, nil
		for i = 1, #rest do
			local char = rest:sub(i, i)
			if char == "(" then depth = depth + 1 elseif char == ")" then depth = depth - 1; if depth == 0 then close = i; break end end
		end
		if not close then return false end
		args = SplitConditionArguments(rest:sub(2, close - 1))
		if not args then return false end
		afterArgs = TrimText(rest:sub(close + 1))
	else
		afterArgs = rest
	end
	local function specs(maxCount, minCount, allowOmittedSlots)
		if not args then return minCount == 0 end
		if #args < minCount or #args > maxCount then return false end
		for index, spec in ipairs(args) do
			if not (allowOmittedSlots and spec == "") and not ValidUnitSpec(spec) then return false end
		end
		return true
	end
	local function numericTail(optional)
		if afterArgs == "" then return optional end
		local op, value = afterArgs:match("^([!<>=]+)%s*(%-?[%d%.]+)$")
		return op ~= nil and IsFiniteNumberText(value)
	end
	if field == "distance" or field == "distance3d" then return specs(2, 0, true) and numericTail(false) end
	if field == "hp" or field == "level" or field == "cp" then return specs(1, 0) and numericTail(false) end
	if field == "helpers" or field == "harmers" then
		if not args or #args > 1 then return false end
		if #args == 1 and not ValidUnitSpec(args[1]) then return false end
		return numericTail(false)
	end
	if field == "enemies" or field == "allies" or field == "enemiesinfront" or field == "alliesinfront" then
		if args then
			if #args < 1 or #args > 2 or not IsFiniteNumberText(args[1]) or tonumber(args[1]) <= 0 or tonumber(args[1]) > 50 then return false end
			if #args == 2 and not ValidUnitSpec(args[2]) then return false end
		end
		return numericTail(false)
	end
	if field == "candispel" then
		if args and not specs(1, 0) then return false end
		local dispelRef = afterArgs:match("^:%s*(.-)%s*$")
		if not dispelRef or dispelRef == "" or dispelRef:find(":", 1, true) then return false end
		local name = dispelRef:lower()
		if name == "magic" or name == "disease" or name == "curse" or name == "poison" or name == "enrage" then return false end
		return not dispelRef:find("[%[%]]") and not dispelRef:find("[\r\n]")
	end
	if field == "aura" or field == "auratime" then
		if args and not specs(2, 0, true) then return false end
		local reference = afterArgs:match("^:%s*([^<>=!]+)%s*[!<>=]*%s*%-?[%d%.]*$")
		if not reference or TrimText(reference) == "" then return false end
		local suffix = afterArgs:match(":%s*[^<>=!]+(%s*[!<>=]+%s*%-?[%d%.]+)$")
		return not suffix or IsFiniteNumberText(TrimText(suffix):match("%-?[%d%.]+$"))
	end
	if field == "targeting" then return specs(2, 1) and afterArgs == "" end
	if field == "exists" or field == "dead" or field == "help" or field == "harm" or field == "moving" or field == "stunned"
		or field == "casting" or field == "isplayer" or field == "isboss" or field == "behind"
		or field == "infront" or field == "rooted" or field == "slowed" or field == "mounted" or field == "swimming" or field == "underwater" or field == "pvp"
		or field == "incapacitated" or field == "disoriented" or field == "feared" or field == "silenced"
		or field == "disarmed" or field == "cycloned" or field == "horrored" then
		if field == "casting" and afterArgs:match("^:%s*[^:]+$") then
			return specs(1, 0)
		end
		return specs(1, 0) and afterArgs == ""
	end
	if field == "power" or field == "powerpct" or field == "mana" or field == "manapct" then
		return specs(1, 0) and numericTail(false)
	end
	if field == "class" then
		if args and not specs(1, 0) then return false end
		local classToken = afterArgs:match("^:%s*([%a_]+)$")
		if not classToken then return false end
		classToken = classToken:lower()
		local classes = { warrior=true, paladin=true, hunter=true, rogue=true, priest=true, deathknight=true, death_knight=true, shaman=true, mage=true, warlock=true, druid=true }
		return classes[classToken] == true
	end
	if field == "stance" or field == "ready" or field == "usable" or field == "item" then
		return not args and afterArgs:match("^:%s*[^:]+$") ~= nil
	end
	-- isequipped takes a bare item reference and no count comparison: a player
	-- either wears the item or does not. Item names may contain spaces.
	if field == "isequipped" then
		if args then return false end
		local reference = afterArgs:match("^:%s*(.+)$")
		if not reference then return false end
		reference = TrimText(reference)
		if reference == "" then return false end
		return reference:find("[<>=!]") == nil
	end
	if field == "combat" or field == "stealth" or field == "pet" or field == "battleground" then
		return not args and afterArgs == ""
	end
	return false
end

function ValidateConditionExpression(text)
	local groups, valid, reason = SplitConditionGroups(text)
	if not valid then return false, reason end
	for _, group in ipairs(groups) do
		for _, rawAtom in ipairs(SplitConditionAtoms(tostring(group))) do
			if not ValidConditionAtom(rawAtom) then return false, "invalid-condition" end
		end
	end
	return true
end

-- Numeric conditions normally require an operator in rotations, but the GM
-- diagnostic also accepts a bare metric so the server can return its value.
local DEBUG_NUMERIC_FIELDS = {
	power=true, powerpct=true, mana=true, manapct=true, hp=true, level=true, cp=true,
	distance=true, distance3d=true, enemies=true, allies=true, enemiesinfront=true,
	alliesinfront=true, helpers=true, harmers=true, aura=true, auratime=true, item=true,
}
function ValidateConditionDiagnosticExpression(text)
	if ValidateConditionExpression(text) then return true end
	local raw = TrimText(tostring(text or ""))
	local rawLower = raw:lower()
	if rawLower == "class" then return true end
	local rawClassSpec = rawLower:match("^class%s*%((.-)%)%s*$")
	if rawClassSpec then return ValidUnitSpec(TrimText(rawClassSpec)) end
	if ValidUnitSpec(raw) then return true end
	local field = raw:match("^([%a_][%w_]*)")
	if not field or not DEBUG_NUMERIC_FIELDS[field:lower()] then return false end
	return ValidConditionAtom(raw .. "<=1000000000")
end

function GetInvalidConditionAtoms(text)
	text = TrimText(tostring(text or ""))
	if text == "" then return {} end
	local invalid, seen = {}, {}
	local function inspect(atom)
		atom = TrimText(atom)
		if atom == "" or seen[atom:lower()] then return end
		if not ValidateConditionExpression("[" .. atom .. "]") then
			seen[atom:lower()] = true
			invalid[#invalid + 1] = atom
		end
	end
	local groups, valid = SplitConditionGroups(text)
	if valid then
		for _, group in ipairs(groups) do
			for _, atom in ipairs(SplitConditionAtoms(tostring(group))) do inspect(atom) end
		end
	else
		-- If grouping itself is malformed, salvage complete bracket groups to
		-- identify individual bad atoms; otherwise show the malformed text whole.
		local rest, found = text, false
		while rest:match("^%s*%[") do
			local open = rest:find("[", 1, true)
			local close = rest:find("]", open + 1, true)
			if not close then break end
			found = true
			for _, atom in ipairs(SplitConditionAtoms(rest:sub(open + 1, close - 1))) do inspect(atom) end
			rest = TrimText(rest:sub(close + 1))
		end
		if #invalid == 0 then inspect(text) end
	end
	return invalid
end

function GetInvalidConditionWarning(row)
	local atoms = type(row) == "table" and GetInvalidConditionAtoms(row.conditions) or {}
	return { any = #atoms > 0, invalidAtoms = atoms }
end

function AnalyseInvalidConditionRows(rows)
	local report = { any = false, affectedRows = 0, rows = {} }
	for index, row in ipairs(type(rows) == "table" and rows or {}) do
		local warning = GetInvalidConditionWarning(row)
		if warning.any then
			report.any = true
			report.affectedRows = report.affectedRows + 1
			report.rows[index] = warning
		end
	end
	return report
end
