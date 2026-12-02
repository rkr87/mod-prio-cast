-- Platform adapter for WoW UI globals and escape-frame registration.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WoWUIAPI = {}
function WoWUIAPI.getRootFrame() return _G.UIParent end
function WoWUIAPI.getTooltip() return _G.GameTooltip end
function WoWUIAPI.registerEscapeFrame(name, removeNames)
	local frames = _G.UISpecialFrames
	if type(frames) ~= "table" or type(name) ~= "string" then return false end
	local remove = {}
	for _, oldName in ipairs(removeNames or {}) do remove[oldName] = true end
	remove[name] = true
	for index = #frames, 1, -1 do if remove[frames[index]] then table.remove(frames, index) end end
	table.insert(frames, 1, name)
	return true
end
function WoWUIAPI.registerEscapeFrameIfAbsent(name)
	local frames = _G.UISpecialFrames
	if type(frames) ~= "table" or type(name) ~= "string" then return false end
	for _, existing in ipairs(frames) do if existing == name then return true end end
	table.insert(frames, 1, name)
	return true
end
