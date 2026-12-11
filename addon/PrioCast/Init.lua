-- Addon entry point for private namespace and release metadata setup.
local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
if type(ns) ~= "table" then ns = {}; _G.PrioCastPrivate = ns end
ADDON_NAME = "PrioCast"
ADDON_VERSION = (ns.WoWBootstrapAPI and ns.WoWBootstrapAPI.getAddonMetadata(ADDON_NAME, "Version")) or "2.0.0"
GITHUB_URL = "https://github.com/rkr87/PrioCast"
if not ns._environmentReady then
	local mt = getmetatable(ns) or {}
	mt.__index = mt.__index or _G
	setmetatable(ns, mt)
	ns._environmentReady = true
end
