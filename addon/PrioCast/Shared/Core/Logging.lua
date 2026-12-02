-- Core transcript storage and log-change notification operations.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local logLines = {}
local serverLogCount = 0
function GetLogLinesSnapshot()
	local snapshot = {}
	for index, line in ipairs(logLines) do snapshot[index] = line end
	return snapshot
end
function IncrementServerLogCount() serverLogCount = serverLogCount + 1; return serverLogCount end
function GetServerLogCount() return serverLogCount end
function LogTextNewestFirst()
	local lines = {}
	for i = #logLines, 1, -1 do lines[#lines + 1] = logLines[i] end
	return table.concat(lines, "\n")
end
local logChangedListeners = {}

function SubscribeLogChanged(listener)
	if type(listener) ~= "function" then return nil end
	logChangedListeners[#logChangedListeners + 1] = listener
	local active = true
	return function()
		if not active then return end
		active = false
		for index = #logChangedListeners, 1, -1 do
			if logChangedListeners[index] == listener then table.remove(logChangedListeners, index); break end
		end
	end
end

local function notifyLogChanged(change)
	for _, listener in ipairs(logChangedListeners) do
		pcall(listener, change)
	end
end

function AppendLogLine(line)
	-- Keep the full session transcript. The prior configurable 100-1,000 row
	-- cap looked like capture stopped; Clear log is the user's explicit reset.
	logLines[#logLines + 1] = line
	notifyLogChanged("append")
end

function ClearLogHistory()
	wipe(logLines)
	serverLogCount = 0
	notifyLogChanged("clear")
end
local logNotificationListeners, pendingLogNotifications = {}, {}
function SubscribeLogNotification(listener)
	if type(listener) ~= "function" then return nil end
	logNotificationListeners[#logNotificationListeners + 1] = listener
	for _, record in ipairs(pendingLogNotifications) do pcall(listener, record) end
	pendingLogNotifications = {}
	local active = true
	return function()
		if not active then return end
		active = false
		for index = #logNotificationListeners, 1, -1 do
			if logNotificationListeners[index] == listener then table.remove(logNotificationListeners, index); break end
		end
	end
end
function PublishLogNotification(record)
	local notified = false
	for _, listener in ipairs(logNotificationListeners) do notified = true; pcall(listener, record) end
	if not notified then pendingLogNotifications[#pendingLogNotifications + 1] = record end
end
