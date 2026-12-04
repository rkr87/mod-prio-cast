-- Data contracts for normalised client API response values.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

ClientResponseModels = {}

local function numberOr(value, fallback)
	value = tonumber(value)
	return value or fallback
end

function ClientResponseModels.spellbookTab(name, texture, offset, count)
	return {
		name = type(name) == "string" and name or nil,
		texture = texture,
		offset = numberOr(offset, 0),
		count = numberOr(count, 0),
	}
end

function ClientResponseModels.spellInfo(name, rank, icon, spellId, spellFamily, spellFamilyName)
	return {
		id = numberOr(spellId),
		spellFamily = spellFamily,
		spellFamilyName = type(spellFamilyName) == "string" and spellFamilyName or nil,
		name = type(name) == "string" and name or nil,
		rank = rank,
		icon = icon,
	}
end

function ClientResponseModels.spellLink(link, spellId)
	return { link = type(link) == "string" and link or nil, id = numberOr(spellId) }
end

function ClientResponseModels.itemInfo(name, icon, itemId)
	return {
		id = numberOr(itemId),
		name = type(name) == "string" and name or nil,
		icon = icon,
	}
end

function ClientResponseModels.macroInfo(name, icon, body, isLocal)
	return {
		name = type(name) == "string" and name or nil,
		icon = icon,
		body = type(body) == "string" and body or nil,
		isLocal = isLocal == true or tonumber(isLocal) == 1,
	}
end

function ClientResponseModels.macroIcon(index, texture, name)
	return {
		index = numberOr(index),
		texture = type(texture) == "string" and texture ~= "" and texture or nil,
		name = type(name) == "string" and name or nil,
	}
end

function ClientResponseModels.unitIdentity(token, name, className, classToken, guid, exists)
	return {
		token = type(token) == "string" and token or nil,
		name = type(name) == "string" and name or nil,
		className = type(className) == "string" and className or nil,
		classToken = type(classToken) == "string" and classToken or nil,
		guid = type(guid) == "string" and guid or nil,
		exists = exists == true,
	}
end
