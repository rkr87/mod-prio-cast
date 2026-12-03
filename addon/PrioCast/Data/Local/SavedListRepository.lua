-- Data repository for saved rotation lists and their metadata.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function EnsureListStorage()
	if type(PrioCastCharacterDB) ~= "table" then PrioCastCharacterDB = {} end
	if type(PrioCastCharacterDB.lists) ~= "table" then PrioCastCharacterDB.lists = {} end
	if PrioCastCharacterDB.activeList == nil then PrioCastCharacterDB.activeList = false end
	return PrioCastCharacterDB.lists
end
function FindListNameConflict(name)
	local query = tostring(name or ""):lower()
	for _, existing in ipairs(SortedListNames()) do
		if existing:lower() == query then return existing end
	end
	return nil
end

function GetListData(name, create)
	local lists = EnsureListStorage()
	local data = lists[name]
	if type(data) ~= "table" then
		if not create then return nil end
		data = { rotation = "", icon = "INV_Misc_QuestionMark", syncIcon = "INV_Misc_QuestionMark", prefix = "", suffix = "", syncPrefix = "", syncSuffix = "" }
		lists[name] = data
	end
	if type(data.rotation) ~= "string" then data.rotation = "" end
	if type(data.icon) ~= "string" and type(data.icon) ~= "number" then data.icon = "INV_Misc_QuestionMark" end
	if type(data.syncIcon) ~= "string" and type(data.syncIcon) ~= "number" then data.syncIcon = "INV_Misc_QuestionMark" end
	if type(data.prefix) ~= "string" then data.prefix = "" end
	if type(data.suffix) ~= "string" then data.suffix = "" end
	if type(data.syncPrefix) ~= "string" then data.syncPrefix = "" end
	if type(data.syncSuffix) ~= "string" then data.syncSuffix = "" end
	if type(data.rows) ~= "table" then data.rows = nil end
	return data
end


MAX_LISTS = 12

function ListCount()
	local lists = EnsureListStorage()
	local n = 0
	for _ in pairs(lists) do n = n + 1 end
	return n
end

function SortedListNames()
	local lists = EnsureListStorage()
	local names = {}
	for name, value in pairs(lists) do
		if type(name) == "string" and value ~= nil then names[#names + 1] = name end
	end
	table.sort(names)
	return names
end

function ValidListName(name)
	if name == nil or #name < 1 or #name > 24 then return false end
	-- List names intentionally allow only ASCII letters and underscores.
	return name:match("^[A-Za-z_]+$") ~= nil
end

