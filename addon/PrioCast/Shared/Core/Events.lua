-- Core event bus for publishing and subscribing to addon state changes.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local listeners = {}
function SubscribePrioCastEvent(name, listener)
	if type(name) ~= "string" or type(listener) ~= "function" then return function() end end
	listeners[name] = listeners[name] or {}
	local bucket = listeners[name]
	bucket[#bucket + 1] = listener
	local active = true
	return function()
		if not active then return end
		active = false
		for index = #bucket, 1, -1 do if bucket[index] == listener then table.remove(bucket, index); break end end
	end
end
function PublishPrioCastEvent(name, payload)
	for _, listener in ipairs(listeners[name] or {}) do pcall(listener, payload) end
end
