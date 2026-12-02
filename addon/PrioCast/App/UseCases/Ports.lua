-- Application capability contracts implemented by the composition root.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

ApplicationPorts = {
	getUnitIdentity = nil,
	unitExists = nil,
	getSpellInfo = nil,
	lists = { ensureStorage = nil, findNameConflict = nil, get = nil, save = nil, count = nil, sortedNames = nil, validateName = nil },
	rotationDraft = {},
	triggerMacro = {},
	listMacros = {},
	macroIcons = {},
	server = { requestDetails = nil, sendRotationPayload = nil, clearTransport = nil, isPending = nil, cooldownRemaining = nil },
	spellbook = {},
	preferences = { initialise = nil, getAccount = nil, setAccount = nil, getCharacter = nil, setCharacter = nil },
	notifications = { chat = nil },
	schedule = nil,
}
