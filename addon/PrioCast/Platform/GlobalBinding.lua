-- Platform bindings for optional WoW global functions.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function BindWoWGlobal(name)
	if type(_G[name]) ~= "function" then return nil end
	return function(...)
		local current = _G[name]
		if type(current) ~= "function" then return nil end
		return current(...)
	end
end
