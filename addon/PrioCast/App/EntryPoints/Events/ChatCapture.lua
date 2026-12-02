-- Input adapter for capturing server responses from WoW chat events.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function FilterPrioCast(frame, event, message, ...)
	if not HandleServerChatMessage then return false end
	return HandleServerChatMessage(frame, event, message, ...)
end

WoWChatAPI.registerMessageFilter("CHAT_MSG_SYSTEM", FilterPrioCast)
if testHooks then testHooks.chatCaptureFilter = FilterPrioCast end
