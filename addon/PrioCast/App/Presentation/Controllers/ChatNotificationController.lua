-- Presentation controller for translated application notices in local chat.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local function resolveNoticeValue(value)
	if type(value) ~= "table" then return value end
	if type(value.localisationKey) == "string" then return PrioCastLocalise(value.localisationKey, value.parameters) end
	local copy = {}
	for key, item in pairs(value) do copy[key] = resolveNoticeValue(item) end
	return copy
end
local function copyNoticeParameters(source)
	local copy = {}
	for key, value in pairs(source or {}) do copy[key] = resolveNoticeValue(value) end
	return copy
end
SubscribePrioCastEvent("application/localised-notice", function(notice)
	if type(notice) ~= "table" or type(notice.key) ~= "string" then return end
	local parameters = type(notice.parameters) == "table" and copyNoticeParameters(notice.parameters) or {}
	for key, value in pairs(parameters) do
		if type(value) == "table" and type(value.localisationKey) == "string" then parameters[key] = PrioCastLocalise(value.localisationKey) end
	end
	if type(parameters.lists) == "string" then parameters.lists = parameters.lists:gsub("{current%-rotation}", PrioCastLocalise("UI_SERVER_RULES_CURRENT_ROTATION_LABEL")) end
	if parameters.levelKey then parameters.level = L.LOG_LEVEL_LABELS[parameters.levelKey] or tostring(parameters.levelKey) end
	AddonLog(notice.level or "info", PrioCastLocalise(notice.key, parameters))
end)
function StartChatNotificationController()
	if chatNotificationUnsubscribe then return end
	chatNotificationUnsubscribe = SubscribeLogNotification(function(record)
		if type(record) ~= "table" or record.echo ~= true then return end
		local colour = record.level == "error" and "error" or "success"
		WoWChatAPI.printLocalMessage(ThemeColourMarkup(colour, "[" .. ADDON_NAME .. "]") .. " " .. tostring(record.text or ""))
	end)
end
StartChatNotificationController()
