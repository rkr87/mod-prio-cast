-- Shared string helpers used by addon modules.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function TrimText(value)
	return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function TrimLowerText(value)
	return TrimText(value):lower()
end

function EscapeLuaPattern(value)
	return (tostring(value or ""):gsub("([^%w])", "%%%1"))
end

function StringContainsAny(text, phrases)
	text = tostring(text or "")
	for _, phrase in ipairs(phrases or {}) do
		if text:find(phrase, 1, true) then return true end
	end
	return false
end

function StringStartsWithAny(text, prefixes)
	text = tostring(text or "")
	for _, prefix in ipairs(prefixes or {}) do
		if text:sub(1, #prefix) == prefix then return true end
	end
	return false
end

function StringMatchesAnyPattern(text, patterns)
	text = tostring(text or "")
	for _, pattern in ipairs(patterns or {}) do
		if text:match(pattern) then return true end
	end
	return false
end

function UppercaseFirst(value)
	value = tostring(value or "")
	return value:sub(1, 1):upper() .. value:sub(2)
end
