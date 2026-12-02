-- Application log policy and notice publishing for the shared log transcript.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function AddonLog(level, ...)
	local parts = {}
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
	local displayMsg = table.concat(parts, " "):gsub("^%[" .. ADDON_NAME .. "%]%s*", "")
	local plain = displayMsg:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	local low = plain:lower()
	if level == "info" and (low:find("error", 1, true) or low:find("failed", 1, true) or low:find("invalid", 1, true)
		or low:find("unknown spell", 1, true) or low:find("cooldown", 1, true) or low:find("not supported", 1, true)
		or low:find("missing", 1, true) or low:find("limit reached", 1, true) or low:find("refused", 1, true)
		or low:find("exists", 1, true) or low:find("at least one", 1, true) or low:find("must be", 1, true)
		or low:find("nothing to save", 1, true)) then level = "error" end
	local setting = GetAccountPreference("addonLogLevel") or "all"
	local rank = ({ error = 1, info = 2, debug = 3 })[level] or 2
	local threshold = ({ off = 0, errors = 1, all = 2, verbose = 3 })[setting] or 2
	local mustNotify = level == "error" or low:find("server confirmed", 1, true) or low:find("server did not save", 1, true)
		or low:find("saved list", 1, true) or low:find("was not synced", 1, true)
		or low:find("upload failed", 1, true) or low:find("sync on cooldown", 1, true)
	if rank <= threshold then AppendLogLine("[Addon/" .. level .. "] " .. plain) end
	PublishLogNotification({ level = level, text = displayMsg, echo = rank <= threshold or mustNotify })
end
function PublishApplicationNotice(level, messageKey, parameters)
	PublishPrioCastEvent("application/localised-notice", { level = level, key = messageKey, parameters = parameters })
end
function dprint(...) AddonLog("debug", ...) end
