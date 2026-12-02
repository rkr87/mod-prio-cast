-- Application validation and resolution for rotation target specifications.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

------------------------------------------------------------------------------
-- Server-resolved @specs are sent as-is. Focus is the only client-only unit
-- token: it is resolved to an exact GUID at upload time and refreshed by the
-- optional focus-change auto-sync. @unit(name) remains a named server target.
------------------------------------------------------------------------------
SERVER_SPECS = {
	self = true, target = true, targettarget = true, targettargettarget = true,
	pet = true, pettarget = true, unit = true, unitguid = true,
}
CLIENT_UNIT_SPECS = { focus = true }
function ValidUnitTarget(target)
	local name = tostring(target or ""):match("^unit:(.+)$")
	return name ~= nil and #name >= 2 and #name <= 64 and not name:find('[|%[%]"(),]')
end
function ResolveClientUnitSpec(spec)
	local unit = tostring(spec or ""):lower()
	if not CLIENT_UNIT_SPECS[unit] then return "@" .. spec end
	if not ApplicationPorts.getUnitIdentity then
		PublishApplicationNotice("error", "UI_CANNOT_SAVE_TARGET", { target = "@" .. unit })
		return nil
	end
	local identity = ApplicationPorts.getUnitIdentity(unit)
	if not identity or not identity.exists then PublishApplicationNotice("error", "UI_CLIENT_TARGET_UNAVAILABLE", { target = "@" .. unit }); return nil end
	local guid = tostring(identity.guid or "")
	local hex = guid:gsub("^0[xX]", "")
	if hex == "" or #hex > 16 or not hex:match("^%x+$") then
		PublishApplicationNotice("error", "UI_CANNOT_RESOLVE_TARGET", { target = "@" .. unit })
		return nil
	end
	return "@unitguid(" .. hex .. ")"
end
function ResolveClientUnitSpecs(text, resolveNow)
	local failed = false
	local resolved = tostring(text or ""):gsub("@([%w_]+)", function(spec)
		local low = spec:lower()
		if CLIENT_UNIT_SPECS[low] then
			if resolveNow == false then return "@" .. spec end
			local value = ResolveClientUnitSpec(low)
			if not value then failed = true; return "@" .. spec end
			return value
		end
		return "@" .. spec
	end)
	if failed then return nil end
	return resolved
end

