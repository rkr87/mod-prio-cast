-- Platform adapter for WoW chat output, whisper transport and message filters.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local sendChatMessage = BindWoWGlobal("SendChatMessage")
local addMessageFilter = BindWoWGlobal("ChatFrame_AddMessageEventFilter")

WoWChatAPI = {}
function WoWChatAPI.sendWhisper(message, recipient)
	if not sendChatMessage then return false, "chat API unavailable" end
	if not recipient and WoWUnitAPI.getIdentity then
		local player = WoWUnitAPI.getIdentity("player")
		recipient = player and player.name
	end
	if type(recipient) ~= "string" or recipient == "" then return false, "player name unavailable" end
	sendChatMessage(message, "WHISPER", nil, recipient)
	return true
end
function WoWChatAPI.registerMessageFilter(event, callback)
	if not addMessageFilter then return false, "chat filter API unavailable" end
	addMessageFilter(event, callback)
	return true
end
function WoWChatAPI.printLocalMessage(message)
	local frame = _G.DEFAULT_CHAT_FRAME
	if not frame or not frame.AddMessage then return false end
	frame:AddMessage(message)
	return true
end
