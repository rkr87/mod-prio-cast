-- Presentation state for UI instances, selections and view caches.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

cfgFrame, logBox, logText, RenderLog, logScrollFrame, logStatusText = nil
cfgPages, SelectConfigTab, UpdateListPanel, LoadRotationIntoForm, UpdateRotationRows = nil
RefreshRowSpellAvailability = nil
logRowTexts = {}
modalBlocker, globalModalBlocker, modalFrames = nil, nil, {}
modalOrderSerial = 0
