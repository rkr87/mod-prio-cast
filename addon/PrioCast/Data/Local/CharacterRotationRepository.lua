-- Data repository for the character rotation draft and active-list state.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function SaveListRows(name, text, rows)
	local data = GetListData(name, true)
	data.rotation = text
	data.rows = CopyRotationRows(rows)
	return data
end

function PersistRotationDraft(text, rows, mode)
	PrioCastCharacterDB.criteriaText = text
	PrioCastCharacterDB.draftRows = CopyRotationRows(rows)
	PrioCastCharacterDB.draftRowsText = text
	PrioCastCharacterDB.draftMode = mode
	PrioCastCharacterDB.editingListName = rotationEditingList
end
