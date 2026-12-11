-- Application runtime state and operations for the current rotation.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

rotationRows = { { spell = "", conditions = "", target = "" } }
npoMode = "skip"
rowWidgets, formContent, formScroll = {}, nil, nil
spellPicker, targetPicker, savePrompt, unitTargetPrompt = nil
listRowsContainer = nil
listRows = {}
testHooks = PRIOCAST_TEST_MODE and {} or nil
if testHooks then
	_G.PrioCastTestHooks = testHooks
	testHooks.listRows = listRows
	testHooks.getLogLines = GetLogLinesSnapshot
	testHooks.appendLogLine = AppendLogLine
	testHooks.getServerLogCount = GetServerLogCount
	testHooks.getRotationEntryLimit = RotationEntryLimit
	testHooks.countRotationEntries = CountRotationEntries
	testHooks.getServerLogLevel = GetServerMaxLogLevel
	testHooks.buildPayload = BuildPayload
	testHooks.resolveClientUnitSpecs = ResolveClientUnitSpecs
	testHooks.clientUnitSpecs = CLIENT_UNIT_SPECS
	testHooks.parseConditionGroups = SplitConditionGroups
	testHooks.explainConditionExpression = ExplainConditionExpression
	testHooks.validateCondition = ValidateConditionExpression
	testHooks.itemRowToken = ItemRowToken
	testHooks.parseItemRowToken = ParseItemRowToken
	testHooks.invalidateItems = function() WoWItemAPI.invalidate() end
	testHooks.itemPickerEquipped = function() return WoWItemAPI.enumerateEquipped() end
	testHooks.itemPickerBags = function() return WoWItemAPI.enumerateBags() end
	testHooks.isItemRowKnown = function(itemId) return IsSpellKnown(ItemRowToken(itemId) or "") end
	testHooks.serialiseRows = function(rows, mode, enabledOnly) return SerialiseRotationRows(rows, mode, enabledOnly) end
	testHooks.resetRows = function() for i = #rotationRows, 1, -1 do rotationRows[i] = nil end rotationRows[1] = { spell = "", conditions = "", target = "" } end
	testHooks.validateRotationImport = ValidateRotationImport
	testHooks.validSpellName = ValidSpellName
	testHooks.isSpellKnown = IsSpellKnown
	testHooks.isItemCarried = IsItemCarried
	testHooks.isItemRowMissingItem = IsItemRowMissingItem
	-- Resolved lazily: ServerRuleWarnings loads after this file.
	testHooks.analyseMissingItemRows = function(rows) return AnalyseMissingItemRows(rows) end
	testHooks.analyseUnlearntRows = function(rows) return AnalyseUnlearntRows(rows) end
	testHooks.serverRuleWarningForRow = function(row) return GetServerDisabledRuleWarning(row) end
	testHooks.initialiseRows = function(rows) return InitialiseRotationRows(rows) end
	-- Also resolved lazily: ServerRuleWarnings loads after this file, so reading
	-- the function now would capture nil.
	testHooks.conditionReferencesFocus = function(text) return ConditionReferencesFocus(text) end
	testHooks.buildStoredSyncText = BuildStoredSyncText
	testHooks.setRotationRowSpell = function(name, index) return SetRotationRowSpell(name, index) end
	testHooks.refreshAvailability = function() return RefreshRotationAvailabilityState() end
	testHooks.rotationRows = function() return rotationRows end
	testHooks.validateImport = function(text) return ValidateRotationImport(text) end
	testHooks.showSpellButtonTooltip = function(button, text) return ShowSpellButtonTooltip(button, text) end
	testHooks.spellDisplayData = function(text) return SpellDisplayData(text) end
	testHooks.pickerTooltipAction = function(entry) return CreatePickerEntryTooltipAction(entry) end
	testHooks.themeColour = function(name) return THEME[name] or THEME.text end
	testHooks.isPickerSpellOfferable = function(spell) return IsPickerSpellOfferable(spell) end
	testHooks.spellPickerResults = function(query) return GetSpellPickerResults(query) end
	testHooks.parseItemWireToken = ParseItemWireToken
	testHooks.spellRowLabel = SpellRowLabel
	testHooks.parseRotationText = ParseRotationText
	testHooks.resolveImportedSpellNames = ResolveImportedSpellNames
	testHooks.targetSpecs = TARGETS
	testHooks.targetLabels = TARGET_LABELS
	testHooks.listDisplayIcon = function(...) return ApplicationPorts.macroIcons.display(...) end
	testHooks.macroBody = function(...) return ApplicationPorts.triggerMacro.body(...) end
	testHooks.macroIconList = function(...) return ApplicationPorts.macroIcons.list(...) end
	testHooks.applyDefaultMacro = function(...) return ApplyDefaultTriggerMacro(...) end
	testHooks.applyMacroForList = function(name) return ApplyListTriggerMacro(name) end
	testHooks.createListSyncMacro = function(...) return ApplicationPorts.listMacros.create(...) end
	testHooks.scanSpellbook = ScanSpellbook
	testHooks.resolveSpell = ResolveSpell
	testHooks.getHighestRank = function(name) return GetHighestSpellRank(name) end
	testHooks.ensureDefaultMacro = function() return EnsureDefaultTriggerMacro() end
	testHooks.flushMacroUpdate = function() return ApplyQueuedTriggerMacro() end
	testHooks.configureTriggerItem = function(...) return ApplicationPorts.triggerMacro.configureItem(...) end
	testHooks.setCarrierSpell = function(id) TRIGGER_CARRIER_SPELL_ID = tonumber(id) end
end
function GetRotationRowsViewModel() return CopyRotationRows(rotationRows) end
function GetRotationRowViewModel(rowIndex) return rotationRows[rowIndex] and CopyRotationRows({ rotationRows[rowIndex] })[1] or nil end
function GetRotationRowCount() return #rotationRows end
function GetRotationNoPowerMode() return npoMode end
function BuildRotationText()
	return SerialiseRotationRows(rotationRows, npoMode, false)
end
function BuildEnabledRotationText(rows, mode)
	return SerialiseRotationRows(rows or rotationRows, mode or npoMode, true)
end
function SaveRotationDraft()
	local text = BuildRotationText()
	ApplicationPorts.rotationDraft.persist(text, rotationRows, npoMode)
end
