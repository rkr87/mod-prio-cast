-- Application actions for preparing condition diagnostics and requesting server tests.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function DebugConditionSample(choice)
	local token = tostring(choice or "")
	if CONDITION_DEBUG_SAMPLES[token] then return CONDITION_DEBUG_SAMPLES[token] end
	if token:sub(1, 1) == "@" or token == "!skip" or token == "skip" then return token end
	if token:sub(-1) == "(" then return token .. "@target)>0" end
	if token:sub(-1) == ":" then return token .. "#12294" end
	if token:find("<") or token:find(">") or token:find(":") then return token end
	return token
end
-- Focus is client-owned; all other target specs must be resolved by the server
-- so Debug reports server state instead of a client-side guess.
local DEBUG_CLIENT_UNITS = { focus = true }

local function DebugUnitIdentity(token)
	if not ApplicationPorts.getUnitIdentity then return nil end
	return ApplicationPorts.getUnitIdentity(token)
end

local function ResolveDebugClientUnitSpecs(text)
	local failed = false
	local resolved = tostring(text or ""):gsub("@([%w_]+)", function(spec)
		local low = spec:lower()
		if not DEBUG_CLIENT_UNITS[low] then return "@" .. spec end
		local identity = DebugUnitIdentity(low)
		local hex = identity and identity.exists and tostring(identity.guid or ""):gsub("^0[xX]", "") or ""
		if hex == "" or #hex > 16 or not hex:match("^%x+$") then
			failed = true
			return "@" .. spec
		end
		return "@unitguid(" .. hex .. ")"
	end)
	if failed then return nil end
	return resolved
end

function RequestConditionDiagnostic(condition)
	condition = tostring(condition or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
	if TrimText(condition) == "" then return false, "empty" end
	if #condition > 180 then return false, "too-long" end
	local conditions, wireConditions = {}, {}
	for rawLine in condition:gmatch("[^\n]+") do
		local line = TrimText(rawLine)
		if line ~= "" then
			if line:find(";", 1, true) or not ValidateConditionDiagnosticExpression(line) then return false, "invalid-condition" end
			conditions[#conditions + 1] = line
			if #conditions > 6 then return false, "too-many" end
			local wireLine
			local lowerLine = line:lower()
			local rawClassQuery = lowerLine == "class" or lowerLine:match("^class%s*%b()$")
			local bareUnitSpec = line:match("^@[%a_][%w_]*$") or line:match("^@[%a_][%w_]*%b()$")
			if rawClassQuery or bareUnitSpec then
				wireLine = ResolveDebugClientUnitSpecs(line)
			else
				local expressionGroups, expressionValid = SplitConditionGroups(line)
				if not expressionValid then return false, "invalid-condition" end
				local needsGroupEncoding = #expressionGroups > 1 or expressionGroups[1] ~= line
				if needsGroupEncoding then
					local encodedGroups = {}
					for _, group in ipairs(expressionGroups) do
						local resolvedGroup = ResolveDebugClientUnitSpecs(group)
						if not resolvedGroup then return false, "unit-unavailable", group:match("@[%a_][%w_]*") or "@unit" end
						encodedGroups[#encodedGroups + 1] = "[" .. resolvedGroup .. "]"
					end
					wireLine = table.concat(encodedGroups)
				else
					wireLine = ResolveDebugClientUnitSpecs(line)
				end
			end
			if not wireLine then return false, "unit-unavailable", line:match("@[%a_][%w_]*") or "@unit" end
			wireConditions[#wireConditions + 1] = wireLine
		end
	end
	if #conditions == 0 then return false, "empty" end
	if #wireConditions > 0 then ApplicationPorts.server.sendConditionDiagnostic(table.concat(wireConditions, ";")) end
	return true, table.concat(conditions, "\n"), { count = #conditions, conditions = conditions }
end
if testHooks then testHooks.debugConditionSample = DebugConditionSample end
