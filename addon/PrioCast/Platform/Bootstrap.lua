-- Platform bootstrap for WoW addon metadata and locale detection.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
if type(ns) ~= "table" then ns = {}; _G.PrioCastPrivate = ns end
if not ns._environmentReady then
	local mt = getmetatable(ns) or {}
	mt.__index = mt.__index or _G
	setmetatable(ns, mt)
	ns._environmentReady = true
end

ns.WoWBootstrapAPI = {
	getAddonMetadata = function(name, field)
		local fn = _G.GetAddOnMetadata
		if type(fn) == "function" then return fn(name, field) end
	end,
	getLocale = function()
		local fn = _G.GetLocale
		if type(fn) == "function" then return fn() end
	end,
}
