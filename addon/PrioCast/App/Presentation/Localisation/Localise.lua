-- Presentation translation lookup and named-parameter substitution.
local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function PrioCastLocalise(key, parameters)
	local locale = WoWBootstrapAPI and WoWBootstrapAPI.getLocale and WoWBootstrapAPI.getLocale() or nil
	local english = L and (L.enUS or L)
	local localised = locale and L and L[locale]
	local template = (localised and localised[key]) or (english and english[key]) or (L and L[key])
	if type(template) ~= "string" then return "[missing localisation: " .. tostring(key) .. "]" end
	parameters = parameters or {}
	return (template:gsub("{([%a_][%w_]*)}", function(name)
		local value = parameters[name]
		return value == nil and ("{" .. name .. "}") or tostring(value)
	end))
end
ns.Localise = PrioCastLocalise
_G.PrioCastLocalise = PrioCastLocalise
