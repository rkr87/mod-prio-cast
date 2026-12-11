-- Data schemas for messages returned by the PrioCast server module.

SERVER_RESPONSE_MODELS = {
	detailsStart = {
		pattern = "^details: name=([A-Za-z_]*); bytes=(%d+); parts=(%d+)$",
		fields = { "name", "bytes", "parts" },
	},
	rotationPart = {
		pattern = "^rotation%-part (%d+)/(%d+):(.*)$",
		fields = { "index", "total", "payload" },
	},
	detailsEnd = "details-end",
	fields = {
		{ field = "protocolVersion", pattern = "^protocol%-version:%s*(%d+)$", type = "integer", minimum = 1 },
		{ field = "maxAddonVersion", pattern = "^max%-addon%-version:%s*([%w%._%-]+)$", type = "release" },
		{ field = "moduleVersion", pattern = "^module%-version:%s*([%w%._%-]+)$", type = "release" },
		{ field = "triggerItemId", pattern = "^trigger%-item%-id:%s*(%d+)$", type = "integer", minimum = 1, maximum = 4294967295 },
		{ field = "triggerItemName", pattern = "^trigger%-item%-name:%s*(.+)$", type = "string", maximum = 64 },
		{ field = "triggerCarrierSpellId", pattern = "^trigger%-carrier%-spell%-id:%s*(%d+)", type = "integer", minimum = 1, maximum = 4294967295 },
		{ field = "triggerItemAutoGrant", pattern = "^trigger%-carrier%-spell%-id:.*auto%-grant=(%d)", type = "integer", minimum = 0, maximum = 1 },
		{ field = "triggerItemHeld", pattern = "^trigger%-carrier%-spell%-id:.*held=(%a+)", type = "enum", values = { yes = true, no = true } },
		{ field = "maxEntries", pattern = "^max%-entries:%s*(%d+)$", type = "integer", minimum = 1, maximum = 32 },
		{ field = "maxLogLevel", pattern = "^max%-log%-level:%s*([%a]+)$", type = "enum", values = { off = true, casts = true, errors = true, rows = true, verbose = true } },
	},
	disabledConditions = "^disabled%-conditions:%s*(.*)$",
	disabledTargets = "^disabled%-targets:%s*(.*)$",
	debugAccess = "^debug%-access:%s*(%a+)$",
	reportedLogLevel = { "^debug: ([%a]+)", "^debug is ([%a]+)", "server%-log=([%a]+)" },
	conditionResult = "^Condition%(.+%):%s*.*$",
	protocolMismatch = {
		pattern = "^protocol%-mismatch:%s*(.*)$",
		client = "client=(%w+)",
		serverVersion = "server=(%d+)",
		moduleVersion = "module%-version:?[= ]+([%w%._%-]+)",
		maxAddonVersion = "latest%-addon%-version:?[= ]+([%w%._%-]+)",
	},
	unknownCommand = "unknown PrioCast server command",
	acknowledgements = {
		invalidConditionRows = "invalid%-condition rows rejected: (%d+); reason: ([%w%-]+)",
		success = { "saved rotation cleared", "rotation saved", "rotation already current" },
		failure = {
			"discarded", "too many active chunked uploads", "conflicting duplicate chunk",
			"assembled payload", "sync cooldown", "invalid characters", "no valid entries",
			"payload too long", "too long",
		},
	},
	tracePrefixes = {
		"PASS -> casting", "unknown condition '", "------------ press ------------",
		"no entry passed; nothing cast", "evaluation rate-limited (", "a spell is casting or channeling",
	},
	tracePatterns = {
		"^%s*entry %d+ %(", "^%s+.-%s+%-%>%s+PASS$", "^%s+.-%s+%-%>%s+FAIL$",
		"^%s*entry %d+ %(.+%): ",
	},
}

function SERVER_RESPONSE_MODELS.parseConditionDebugResult(message)
	local condition, value = tostring(message or ""):match("^Condition%((.*)%):%s*(.*)$")
	if not condition then return nil end
	local lower = value:lower()
	local numeric = value:match("^%-?%d+%.?%d*$") ~= nil
	local unavailable = lower:find("unavailable", 1, true) ~= nil
	local successful = lower == "true" or numeric or lower:find("yards", 1, true) ~= nil or lower:find("pass", 1, true) ~= nil
	if not successful and not unavailable and lower ~= "false" and lower ~= "invalid condition" and lower ~= "unavailable" then successful = true end
	return { condition = condition, result = value, successful = successful }
end
