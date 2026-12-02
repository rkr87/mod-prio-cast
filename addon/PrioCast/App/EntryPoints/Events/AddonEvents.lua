-- Input adapter for WoW lifecycle, focus and spellbook events.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WoWChatAPI.registerMessageFilter("CHAT_MSG_WHISPER_INFORM", function(self, event, msg, ...)
	if msg and msg:lower():find("^%" .. "." .. "pc") then return true end
end)

------------------------------------------------------------------------------
-- spellbook refresh + first sync on login
------------------------------------------------------------------------------
eventFrame = WoWRuntimeAPI.createFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("SPELLS_CHANGED")
eventFrame:RegisterEvent("LEARNED_SPELL_IN_TAB")
eventFrame:RegisterEvent("PLAYER_FOCUS_CHANGED")
eventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
if testHooks then testHooks.spellbookEventFrame = eventFrame end
rescanPending = false
local rescanPreviousRanks
function Deferred(seconds, fn)
	return WoWRuntimeAPI.after(seconds, fn)
end
local loginServerDetailsPending, loginServerDetailsStarted = false, false
function OnServerDetailsStarted()
	if loginServerDetailsPending then loginServerDetailsStarted = true end
	HandleServerDetailsStarted()
end

function OnServerProtocolMismatch(message)
	loginServerDetailsPending, loginServerDetailsStarted = false, false
	HandleServerProtocolMismatch(message)
end

function OnServerDetailsReceived(serverResult)
	if not loginServerDetailsPending then return end
	loginServerDetailsPending, loginServerDetailsStarted = false, false
	-- Local SavedVariables are authoritative for this character's active list;
	-- upload them on every login, regardless of whether the server has a rotation.
	SyncActiveSavedListAfterLogin()
end
SubscribePrioCastEvent("server/details-started", OnServerDetailsStarted)
SubscribePrioCastEvent("server/details-received", OnServerDetailsReceived)
SubscribePrioCastEvent("server/protocol-mismatch", OnServerProtocolMismatch)

eventFrame:SetScript("OnEvent", function(self, event, loadedAddon)
	if event == "ADDON_LOADED" then
		if loadedAddon == addonName then
			InitialiseApplicationState()
			NotifyPresentation("create-minimap-button")
		end
		return
	elseif event == "PLAYER_REGEN_ENABLED" then
		ApplyQueuedTriggerMacro()
		return
	elseif event == "PLAYER_FOCUS_CHANGED" then
		HandleApplicationFocusChanged()
		return
	elseif event == "PLAYER_LOGIN" then
		-- small delay so the spellbook is populated; then rescan and re-push
		-- the active saved list, if any, so the server has the selected copy
		Deferred(0.5, function()
			ScanSpellbook()
			NotifyPresentation("refresh-row-availability")
			-- Macro creation waits for server/details configuration, which supplies
			-- the trigger spell and refreshes the macro after it is localised.
			loginServerDetailsPending, loginServerDetailsStarted = true, false
			RequestStartupServerDetails()
			NotifyPresentation("refresh-version")
			Deferred(10, function()
				if loginServerDetailsPending and not loginServerDetailsStarted then OnServerDetailsReceived(nil) end
			end)
		end)
	elseif not rescanPending then
		rescanPending = true
		rescanPreviousRanks = {}
		for key, rank in pairs(GetSpellbookRankSnapshot()) do
			rescanPreviousRanks[key] = { id = rank.id, rank = rank.rank, name = rank.name }
		end
		Deferred(0.5, function()
			ScanSpellbook()
			NotifyPresentation("refresh-row-availability")
			local upgrades = {}
			for key, current in pairs(GetSpellbookRankSnapshot()) do
				local previous = rescanPreviousRanks and rescanPreviousRanks[key]
				if previous and current.id ~= previous.id and (tonumber(current.rank) or 0) > (tonumber(previous.rank) or 0) then
					local upgrade = { id = current.id, rank = current.rank, name = current.name, previousId = previous.id, previousRank = previous.rank }
					upgrades[#upgrades + 1] = upgrade
				end
			end
			rescanPending = false
			rescanPreviousRanks = nil
			if HandleSpellbookRankUpgrades then HandleSpellbookRankUpgrades(upgrades) end
		end)
	end
end)

------------------------------------------------------------------------------
-- /pcconfig — ElvUI-style tabbed console: Rotation, Lists, Log, Guide.
-- Pure WoW frames and SavedVariables; no external UI libraries.
------------------------------------------------------------------------------

------------------------------------------------------------------------------
-- Named-list create, edit, and delete actions are available in the Lists UI.
-- /pclist use <name> is retained for generated sync macros.
------------------------------------------------------------------------------
