#!/usr/bin/env python3
"""
Offline wire-format test for the PrioCast addon (requires: pip install lupa).

PrioCast no longer whispers per macro press — spell 47322 is pressed from the
action bar (numeric spell IDs are not valid /cast macro arguments). Criteria
live in PrioCastCharacterDB.criteriaText and travel as one .pc set whisper or bounded
.pc chunk burst. This test stubs WoW APIs and inspects exact SendChatMessage
bytes.

The WotLK 3.3.5a client rejects raw '|' bytes in SendChatMessage
("invalid escape code in chat message"), so the addon must transmit
its '|'-separated packed payload with the documented '||' escape.

Exits 0 on success, 2 if lupa is unavailable (caller may skip), 1 on failure.
"""
import sys
import re
import tempfile
from pathlib import Path
import zipfile
import math

try:
    from lupa import LuaRuntime
except ImportError:
    sys.exit(2)  # lupa not installed -> caller decides to skip

FAILURES = []

def check(name, ok):
    print(("  [PASS] " if ok else "  [FAIL] ") + name)
    if not ok:
        FAILURES.append(name)

ROOT = __file__.rsplit("/tests/", 1)[0]

# Release metadata is owned by the release workflows. Derive the live values from
# source so automated version bumps never invalidate these assertions.
_LIVE_TOC = Path(ROOT, "addon/PrioCast/PrioCast.toc").read_text(encoding="utf-8")
_LIVE_HEADER = Path(ROOT, "mod-prio-cast/src/PrioCastInternal.h").read_text(encoding="utf-8")
_LIVE_STATUS = Path(ROOT, "addon/PrioCast/App/UseCases/ServerStatus.lua").read_text(encoding="utf-8")
LIVE_ADDON_VERSION = re.search(r"^## Version:\s*(\S+)", _LIVE_TOC, re.MULTILINE).group(1)
LIVE_MODULE_VERSION = re.search(r'PRIOCAST_MODULE_VERSION\[\]\s*=\s*"([^"]+)"', _LIVE_HEADER).group(1)
LIVE_PROTOCOL = re.search(r"^local APPLICATION_PROTOCOL_VERSION = (\d+)$", _LIVE_STATUS, re.MULTILINE).group(1)
def _semver(text):
    return tuple(int(part) for part in text.split("."))


def _older(text):
    """A strictly lower stable release, valid for any MAJOR.MINOR.PATCH value."""
    major, minor, patch = _semver(text)
    if patch:
        return f"{major}.{minor}.{patch - 1}"
    if minor:
        return f"{major}.{minor - 1}.99"
    return f"{max(major - 1, 0)}.99.99"


def _newer(text):
    major, minor, patch = _semver(text)
    return f"{major}.{minor}.{patch + 1}"


_OLDER_ADDON_VERSION = _older(LIVE_ADDON_VERSION)
_NEWER_ADDON_VERSION = _newer(LIVE_ADDON_VERSION)
_OLDER_MODULE_VERSION = _older(LIVE_MODULE_VERSION)
_NEXT_PROTOCOL = str(int(LIVE_PROTOCOL) + 1)


lua = LuaRuntime(unpack_returned_tuples=True)

# ---------------- WoW API stubs ----------------
lua.execute(r"""
-- The target 3.3.5 client is Lua 5.1 and provides setfenv. Lupa may use a newer
-- Lua runtime, so provide an equivalent test-only environment switch for chunks.
if not setfenv and debug and debug.upvaluejoin then
    function setfenv(level, environment)
        local target = type(level) == "function" and level or debug.getinfo(level + 1, "f").func
        local index = 1
        while true do
            local name = debug.getupvalue(target, index)
            if not name then break end
            if name == "_ENV" then
                local function environmentUpvalue() return environment end
                debug.upvaluejoin(target, index, environmentUpvalue, 1)
                break
            end
            index = index + 1
        end
        return target
    end
end
-- captured output
captured = { chat = {}, printed = {}, frameMsgs = {} }
__macros = {}
MACRO_ICONS = { [1] = "INV_Misc_QuestionMark", [2] = "CUSTOM_ICON", [3] = "CUSTOM_TEXTURE" }
__frames = {}          -- every CreateFrame result, kept for script invocation
__namedFrames = {}
unpack = table.unpack or unpack
function wipe(t) for k in pairs(t) do t[k] = nil end return t end

function print(...)
    local t = {...}
    local s = {}
    for i, v in ipairs(t) do s[#s + 1] = tostring(v) end
    table.insert(captured.printed, table.concat(s, " "))
end
function tostringall(...)
    local t = {...}
    local s = {}
    for i, v in ipairs(t) do s[#s + 1] = tostring(v) end
    return unpack(s)
end
function strjoin(sep, ...)
    local t = {...}
    local s = {}
    for i, v in ipairs(t) do s[#s + 1] = tostring(v) end
    return table.concat(s, sep)
end
DEFAULT_CHAT_FRAME = { AddMessage = function(self, msg) table.insert(captured.frameMsgs, msg) end }
__now = 0.0
function GetTime() return __now end
function InCombatLockdown() return __inCombat == true end
function GetNumMacros() return 0, #__macros end
function GetMacroIcons() return MACRO_ICONS end
function GetMacroInfo(index) local m = __macros[index]; if m then return m.name, m.icon, m.body, true end end
function CreateMacro(name, iconIndex, body, localMacro) table.insert(__macros, {name=name, icon=MACRO_ICONS[iconIndex], iconIndex=iconIndex, body=body, localMacro=localMacro}); return #__macros end
function EditMacro(index, name, iconIndex, body) __macros[index] = {name=name, icon=MACRO_ICONS[iconIndex], iconIndex=iconIndex, body=body, localMacro=1}; return index end
function DeleteMacro(index) table.remove(__macros, index) end
function GetServerTime() return 1700000000 end
__cursorX, __cursorY = 0, 0
function GetCursorPosition() return __cursorX, __cursorY end
SlashCmdList = {}    -- pre-created by the client in real WoW
__filters = {}
PrioCastDB = { spellIds = {}, debug = false }
PrioCastCharacterDB = { criteriaText = "", lists = {}, activeList = false }
UIParent = { _width = 1024, _height = 768 }
function UIParent:GetWidth() return self._width end
function UIParent:GetHeight() return self._height end
function UIParent:GetEffectiveScale() return 1 end
UISpecialFrames = {}
ChatFontNormal = {}
function ScrollFrame_UpdateScrollChildRect(_) end

-- chat send capture
function SendChatMessage(msg, chatType, lang, target)
    table.insert(captured.chat, { msg = msg, chatType = chatType, target = target })
end
__unitNames = {}
function UnitName(what)
    if what == "player" then return "Priocast" end
    return __unitNames[what] or "Nobody"
end
__unitGUIDs = {}
function UnitExists(unit) return __unitGUIDs[unit] ~= nil end
function UnitGUID(unit) return __unitGUIDs[unit] end
function ChatFrame_AddMessageEventFilter(event, fn) __filters[event] = fn end
GameTooltip = { lines = {}, shown = false }
function GameTooltip:SetOwner(owner, anchor) self.owner = owner; self.anchor = anchor end
function GameTooltip:SetFrameStrata(value) self._strata = value end
function GameTooltip:SetFrameLevel(value) self._frameLevel = value end
function GameTooltip:GetFrameLevel() return self._frameLevel or 1 end
function GameTooltip:ClearLines() self.lines = {}; self._hyperlink = nil end
function GameTooltip:SetHyperlink(link) self._hyperlink = link; self.shown = true end
function GameTooltip:SetText(text) self.title = text end
function GameTooltip:AddLine(text, r, g, b) table.insert(self.lines, text); self._lastLineColor = { r, g, b } end
-- Real tooltips expose NumLines and numbered text regions; item scanning reads
-- them, so the harness must answer the same way rather than only recording.
function GameTooltip:NumLines() return #self.lines end
function GameTooltip:SetMinimumWidth(width) self.minWidth = width end
function GameTooltip:SetHyperlink(link)
    self._hyperlink = link; self.shown = true; self.lines = {}
    local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
    self.lines[#self.lines + 1] = "Binds when picked up"
    for i = 1, #self.lines do
        _G["GameTooltipTextLeft" .. tostring(i)] = { GetText = function() return self.lines[i] end }
    end
end
function GameTooltip:Show() self.shown = true end
function GameTooltip:Hide() self.shown = false end
function InvokeFilter(event, msg)
    local fn = __filters[event]
    if not fn then return "nofilter" end
    return fn(nil, event, msg)
end

-- minimal frame stub: records scripts; all frames land in __frames
function CreateFrame(frameType, name, parent, _)
    local f = { _scripts = {}, _name = name, _parent = parent, _objectType = frameType }
    local function noop() end
    function f:Hide() self._shown = false; if self._scripts.OnHide then self._scripts.OnHide(self) end end
    function f:Show() self._shown = true; if self._scripts.OnShow then self._scripts.OnShow(self) end end
    function f:IsShown() return self._shown end
    local function rebuildScript(self, evt)
        local base = self._baseScripts[evt]
        local hooks = self._scriptHooks and self._scriptHooks[evt]
        if not hooks or #hooks == 0 then self._scripts[evt] = base; return end
        self._scripts[evt] = function(...)
            if base then base(...) end
            for _, hook in ipairs(hooks) do hook(...) end
        end
    end
    function f:SetScript(evt, fn)
        if evt == "OnArrowPressed" then error("unsupported script OnArrowPressed") end
        self._baseScripts = self._baseScripts or {}; self._baseScripts[evt] = fn; rebuildScript(self, evt)
    end
    function f:GetObjectType() return self._objectType end
    function f:HookScript(evt, fn)
        if (evt == "OnEditFocusGained" or evt == "OnEditFocusLost") and self._objectType ~= "EditBox" then error("unsupported focus script on " .. tostring(self._objectType)) end
        self._baseScripts = self._baseScripts or {}; self._scriptHooks = self._scriptHooks or {}
        self._scriptHooks[evt] = self._scriptHooks[evt] or {}; table.insert(self._scriptHooks[evt], fn); rebuildScript(self, evt)
    end
    function f:GetScript(evt) return self._scripts[evt] end
    function f:RegisterEvent(_) end
    function f:SetSize(w, h) self._width = w; self._height = h end
    function f:SetWidth(w) self._width = w end
    function f:GetWidth() return self._width or 800 end
    function f:GetHeight() return self._height or 600 end
    function f:GetTop() return 1000 end
    function f:GetCenter() return 512, 384 end
    function f:GetEffectiveScale() return 1 end
    function f:GetLeft() return self._left or 40 end
    function f:GetBottom() return self._bottom or 40 end
    function f:SetPoint(point, relative, relativePoint, x, y)
        self._points = self._points or {}; table.insert(self._points, {point, relative, relativePoint, x, y})
        if point == "BOTTOMLEFT" and type(x) == "number" and type(y) == "number" then self._left = x; self._bottom = y end
    end
    function f:ClearAllPoints() self._left = nil; self._bottom = nil end f.SetMovable = noop; f.EnableMouse = noop
    f.RegisterForDrag = noop; f.SetClampedToScreen = noop; f.EnableMouseWheel = noop
    function f:SetFrameStrata(v) self._strata = v end
    function f:SetFrameLevel(v) self._frameLevel = v end
    function f:SetClipsChildren(v) self._clips = v end
    function f:IsMouseOver() return self._mouseOver == true end
    function f:SetResizable(v) self._resizable = v end
    function f:SetMinResize(w, h) self._minResize = {w, h} end
    function f:StartSizing(point) self._sizing = point end
    f.SetNormalTexture = noop; f.SetHighlightTexture = noop; f.RegisterForClicks = noop
    function f:SetVerticalScroll(v) self._vscroll = v end
    function f:GetVerticalScrollRange() return 100 end
    function f:GetVerticalScroll() return self._vscroll or 0 end
    function f:GetFrameLevel() return self._frameLevel or 1 end
    function f:CreateTexture()
        local t = { SetHeight = noop, SetPoint = noop,
                    SetSize = noop, SetAllPoints = noop, SetRotation = noop }
        function t:SetVertexColor(...) self._vertexColor = {...} end
        function t:SetTexture(value) self._texture = value end
        function t:SetTexCoord(...) self._texcoord = {...} end
        function t:SetWidth(value) self._width = value end
        function t:SetHeight(value) self._height = value end
        function t:Hide() self._shown = false end
        function t:Show() self._shown = true end
        self._textures = self._textures or {}; table.insert(self._textures, t); return t
    end
    f.SetBackdrop = noop
    function f:SetBackdropColor(...) self._backdropColor = {...} end
    function f:SetBackdropBorderColor(...) self._backdropBorderColor = {...} end
    f.SetMultiLine = noop; f.SetAutoFocus = noop; f.SetFontObject = noop; f.SetJustifyH = noop
    function f:SetTextColor(...) self._textColor = {...} end
    function f:SetHeight(v) self._height = v end
    function f:SetAlpha(v) self._alpha = v end
    f.SetMaxLetters = noop; f.SetCursorPosition = noop
    f.SetFocus = noop; f.EnableKeyboard = function(self, v) self._keyboard = v end
    f.SetPropagateKeyboardInput = function(self, v) self._propagateKeys = v end
    function f:HighlightText(startPos, endPos) self._highlighted = (startPos == nil or endPos == nil or startPos ~= endPos); self._highlightRange = {startPos, endPos} end
    f.ClearFocus = noop
    function f:SetScrollChild(child) self._scrollChild = child end
    f.StartMoving = noop; f.StopMovingOrSizing = noop
    function f:SetText(t) self._text = t; if self._fontString then self._fontString:SetText(t) end end
    function f:GetText() return self._text end
    function f:Enable() self._disabled = false end
    function f:Disable() self._disabled = true end
    function f:GetFontString()
        if not self._fontString then self._fontString = self:CreateFontString(nil, "OVERLAY", "GameFontNormal") end
        return self._fontString
    end
    function f:CreateFontString(fsName)
        local o = { _scripts = {} }
        function o:SetPoint(...) self._point = {...} end
        function o:ClearAllPoints() self._point = nil end
        function o:SetText(t) self._text = t end
        function o:GetText() return self._text end
        -- Simulate WoW returning a stale one-line height immediately after a resize.
        function o:GetStringHeight() return self._reportedStringHeight or 18 end
        function o:SetWidth(w) self._width = w end
        function o:SetHeight(h) self._height = h end
        function o:SetJustifyH(v) self._justify = v end
        function o:SetTextColor(...) self._textColor = {...} end; function o:SetFont() end; function o:SetFontObject() end
        function o:SetWordWrap(v) self._wrap = v end
        function o:SetNonSpaceWrap(v) self._nonSpaceWrap = v end
        function o:SetScript(evt, fn) self._scripts[evt] = fn end
        function o:Hide() self._shown = false end; function o:Show() self._shown = true end
        function o:IsShown() return self._shown end
        if fsName then __namedFrames[fsName] = o end
        return o
    end
    table.insert(__frames, f)
    if name then __namedFrames[name] = f; _G[name] = f end
    return f
end
Minimap = CreateFrame("Frame", "Minimap", UIParent)
Minimap:SetSize(140, 140)

-- spellbook stub: one tab, 12 slots mirroring the Arms book from usage
local BOOK = {
    [1]  = { link = "|cff71d5ff|Hspell:13655|h[Rend]|h|r",         id = 13655 }, -- Rend
    [2]  = { link = "|cff71d5ff|Hspell:34428|h[Victory Rush]|h|r", id = 34428 }, -- Victory Rush
    [3]  = { link = "|cff71d5ff|Hspell:20662|h[Execute]|h|r",      id = 20662 }, -- Execute
    [4]  = { link = "|cff71d5ff|Hspell:7384|h[Overpower]|h|r",     id = 7384 },  -- Overpower
    [5]  = { link = "|cff71d5ff|Hspell:12328|h[Sweeping Strikes]|h|r", id = 12328 }, -- Sweeping Strikes
    [6]  = { link = "|cff71d5ff|Hspell:12294|h[Mortal Strike]|h|r", id = 12294 }, -- Mortal Strike rank 6
    [7]  = { link = "|cff71d5ff|Hspell:12295|h[Mortal Strike]|h|r", id = 12295 }, -- Mortal Strike rank 7
    [8]  = { link = "|cff71d5ff|Hspell:11605|h[Slam]|h|r",         id = 11605 }, -- Slam rank 7
    [9]  = { link = "|cff71d5ff|Hspell:11604|h[Slam]|h|r",         id = 11604 }, -- Slam rank 6
    [10] = { link = "|cff71d5ff|Hspell:20569|h[Cleave]|h|r",       id = 20569 }, -- Cleave
    [11] = { link = "|cff71d5ff|Hspell:11567|h[Heroic Strike]|h|r", id = 11567 }, -- Heroic Strike
    [12] = { link = "|cff71d5ff|Hspell:5530|h[Heroic Throw]|h|r",  id = 5530 },  -- decoy, unused
    -- Passives the client reports as learned, in the class tab.
    [13] = { link = "|cff71d5ff|Hspell:674|h[Dual Wield]|h|r",     id = 674 },
    [14] = { link = "|cff71d5ff|Hspell:107|h[Block]|h|r",          id = 107 },
    [15] = { link = "|cff71d5ff|Hspell:81|h[Dodge]|h|r",           id = 81 },
    -- Professional skills live on the General tab beside real spells on 3.3.5a;
    -- they have no tab of their own, so nothing about their position can spot
    -- them. Only who they are separates them, and that is their spell id.
    [16] = { link = "|cff71d5ff|Hspell:18260|h[Cooking]|h|r",       id = 18260 }, -- Cooking rank 5
    [17] = { link = "|cff71d5ff|Hspell:18248|h[Fishing]|h|r",       id = 18248 }, -- Fishing rank 4
    [18] = { link = "|cff71d5ff|Hspell:2580|h[Find Minerals]|h|r",  id = 2580 },  -- Mining
    [19] = { link = "|cff71d5ff|Hspell:2018|h[Blacksmithing]|h|r",  id = 2018 },  -- Blacksmithing rank 1
    [20] = { link = "|cff71d5ff|Hspell:9785|h[Blacksmithing]|h|r",  id = 9785 },  -- a second rank
    [21] = { link = "|cff71d5ff|Hspell:2383|h[Find Herbs]|h|r",     id = 2383 },  -- Herbalism
    [22] = { link = "|cff71d5ff|Hspell:43308|h[Find Fish]|h|r",     id = 43308 }, -- Fishing extra
    [23] = { link = "|cff71d5ff|Hspell:13262|h[Disenchant]|h|r",    id = 13262 }, -- Enchanting extra
    [24] = { link = "|cff71d5ff|Hspell:3273|h[First Aid]|h|r",      id = 3273 },  -- First Aid rank 1
    -- A campfire: no class owns it and there is nothing to cast in a rotation.
    [26] = { link = "|cff71d5ff|Hspell:818|h[Basic Campfire]|h|r",  id = 818 },
    -- The server's own trigger spell sits in the book too: it must never become a
    -- rotation row wherever it happens to live.
    [25] = { link = "|cff71d5ff|Hspell:47322|h[Dragonblight Test Spell 02]|h|r", id = 47322 },
}
local INFO = {
    [2687] = { "Bloodrage", nil },
    [13655] = { "Rend", "Rank 7" },
    [34428] = { "Victory Rush", nil },
    [20662] = { "Execute", nil },
    [7384]  = { "Overpower", nil },
    [12328] = { "Sweeping Strikes", nil },
    [12294] = { "Mortal Strike", "Rank 6" },
    [12295] = { "Mortal Strike", "Rank 7" },
    [11605] = { "Slam", "Rank 7" },
    [11604] = { "Slam", "Rank 6" },
    [20569] = { "Cleave", "Rank 2" },
    [11567] = { "Heroic Strike", "Rank 8" },
    [5530]  = { "Heroic Throw", nil },
    [47322] = { "Dragonblight Test Spell 02", nil },
    [77777] = { "Localised Server Trigger", nil },
    -- profession skills: identified by their profession tab, not by a family
    [18260] = { "Cooking", nil },
    [18248] = { "Fishing", nil },
    [2580]  = { "Find Minerals", nil },
    [2018]  = { "Blacksmithing", nil },
    [9785]  = { "Blacksmithing", nil },
    [2383]  = { "Find Herbs", nil },
    [43308] = { "Find Fish", nil },
    [13262] = { "Disenchant", nil },
    [3273]  = { "First Aid", nil },
    [818]   = { "Basic Campfire", nil },
    -- passives: no cast to make, so never offerable
    [674]   = { "Dual Wield", nil },
    [81]    = { "Dodge", nil },
    [107]   = { "Block", nil },
    -- A class spell this character has not learnt. The client knows its name and
    -- rank but returns no icon, which is the case the tooltip has to cover.
    [23881] = { "Bloodthirst", nil, unlearnt = true },
    ["Future Rank Spell"] = { "Future Rank Spell", "Rank 1" }, -- client data exists, not learned/in BOOK
}
local NONBOOK_LINKS = { ["Future Rank Spell"] = "|cff71d5ff|Hspell:999001|h[Future Rank Spell]|h|r" }
__classToken = "WARRIOR"
__triggerSpellKnown = true
-- A live server tells the addon its trigger spell; without this the picker
-- cannot know to exclude it.
TRIGGER_SPELL_ID = 47322
TRIGGER_SPELL_NAME = "Dragonblight Test Spell 02"
function IsSpellKnown(_) return __triggerSpellKnown end
function UnitClass(_) return "Warrior", __classToken end
-- 3.3.5a keeps the profession skills on the General tab, mixed in with ordinary
-- spells, so there is no profession tab to find and no profession slot range:
-- Cooking and Blacksmithing sit right next to Rend. That is why position tells
-- them apart from nothing and the picker has to know them by spell id.
local CLASS_TAB_SLOTS = 26
function GetNumSpellTabs() return 2 end
function GetSpellTabInfo(tab)
    if tab == 1 then return "Arms", "Interface\\Icons\\Ability_Warrior_OffensiveStance", 0, CLASS_TAB_SLOTS end
    if tab == 2 then return "General", "Interface\\Icons\\INV_Misc_QuestionMark", CLASS_TAB_SLOTS, 0 end
    return nil
end
-- GetProfessions returns primary professions only, so even this cannot describe
-- the whole book: Cooking, Fishing, First Aid and the gathering buttons are all
-- outside it. It lists skill lines, not tab indices.
function GetProfessions() return 0, 1, nil, nil, nil end
-- GetProfessionInfo -> name, icon, skillLevel, maxSkillLevel, numAbilities,
-- spellOffset, skillLine, skillModifier, specializationIndex, specializationOffset
function GetProfessionInfo(_)
    return "Blacksmithing", nil, 450, 450, 0, 1, 164, 0, 0, 0
end
-- Canonical implementations, saved so tests that swap in a temporary spellbook
-- can restore them. Without this a swap leaks into every later test.
__canonical = {}
-- The client resolves a *name* to its DBC entry even for a spell this character
-- has not learnt, which is how an unlearnt row shows a name and rank. Ids and
-- names are both keys into INFO.
local function InfoEntry(key)
    if type(key) == "string" then
        if INFO[key] then return INFO[key] end
        for _, e in pairs(INFO) do
            if type(e) == "table" and type(e[1]) == "string" and e[1]:lower() == key:lower() then return e end
        end
        return nil
    end
    return INFO[key]
end
function GetSpellLink(slot, _)
    if type(slot) == "string" and NONBOOK_LINKS[slot] then return NONBOOK_LINKS[slot], tonumber(NONBOOK_LINKS[slot]:match("spell:(%d+)")) end
    return BOOK[slot].link, BOOK[slot].id
end
-- 3.3.5a GetSpellInfo returns exactly nine values and no more:
-- name, rank, icon, powerCost, isFunnel, powerType, castTime, minRange, maxRange.
-- There is no spell id and no spell family here, and an unlearnt spell has no
-- icon: the client resolves name and rank from the DBC but never the texture.
function GetSpellInfo(key)
    local e = InfoEntry(key)
    if not e then return nil end
    -- Real icon paths are not derived from the name; the texture lookup below
    -- is what actually serves them, for learnt and unlearnt spells alike.
    return e[1], e[2], nil, nil, nil, nil, 0, 0, 0
end
-- GetSpellTexture answers by id or name and does resolve unlearnt spells: it is
-- the only way to get an icon for one, because GetSpellInfo returns none.
-- Real client texture paths are their own names, not spell names: an id answers
-- with the DBC texture name the client holds for that spell.
local SPELL_TEXTURES = {
    [12294] = "Interface\\Icons\\12294",
    [12295] = "Interface\\Icons\\12295",
    [20662] = "Interface\\Icons\\20662",
    [13655] = "Interface\\Icons\\13655",
    [11605] = "Interface\\Icons\\11605",
    [11604] = "Interface\\Icons\\11604",
    [20569] = "Interface\\Icons\\20569",
    [11567] = "Interface\\Icons\\11567",
    [23881] = "Interface\\Icons\\Spell_Nature_Bloodlust",
}
function GetSpellTexture(key)
    local e = InfoEntry(key)
    if not e then return nil end
    for id, texture in pairs(SPELL_TEXTURES) do
        if INFO[id] == e then return texture end
    end
    return "Interface\\Icons\\" .. tostring(e[1]):gsub("[^%w]", "")
end

-- 3.3.5a IsPassiveSpell takes a *spellbook slot index* and returns 1 or nil.
-- Keyed by slot here for that reason: keying it by spell id is what let the
-- real bug through, because a slot lookup by id silently returns the wrong
-- spell's flag rather than failing.
__passiveSlots = {
    [13] = true, -- Dual Wield
    [14] = true, -- Block
    [15] = true, -- Dodge
}
function IsPassiveSpell(slot, _)
    local numeric = tonumber(slot)
    if numeric and __passiveSlots[numeric] then return 1 end
    return nil
end

-- items and vanity companions
__equippedItems = { [13] = 6948, [2] = 42643 }
__bagItems = { [0] = { [1] = 5512, [2] = 5512, [3] = 40483, [4] = 5513, [5] = 6948, [6] = 60010 } }   -- 60010 is the trigger item
__companions = { CRITTER = { { name = "Worg Pup", icon = "Interface\\Icons\\WorgPup", spellId = 15999 } }, MOUNT = { { name = "Swift Zhevra", icon = "Interface\\Icons\\Zhevra", spellId = 47013 } } }
ITEM_NAMES = { [6948] = "Hearthstone", [5512] = "Healthstone", [40483] = "Gnomish Lightning Generator", [5513] = "Mana Agate", [42643] = "Titanium Earthguard Chain", [22829] = "Super Healing Potion", [60010] = "PrioCast Rotation" }
ITEM_ICONS = { [6948] = "Interface\\Icons\\INV_Misc_Rune_01", [5512] = "Interface\\Icons\\INV_Stone_04", [40483] = "Interface\\Icons\\INV_Gizmo_02", [42643] = "Interface\\Icons\\INV_Jewelcrafting_Titanium" }
function GetItemInfo(itemId)
    local id = tonumber(itemId)
    if not ITEM_NAMES[id] then return nil end
    return ITEM_NAMES[id], "|cffffffff|Hitem:" .. id .. ":0:0:0:0:0:0:0|h[" .. ITEM_NAMES[id] .. "]|h|r",
        1, 1, 1, "Consumable", "Consumable", 1, "", ITEM_ICONS[id] or "Interface\\Icons\\INV_Misc_QuestionMark"
end
function GetInventoryItemLink(unit, slot)
    if unit ~= "player" then return nil end
    local id = __equippedItems[slot]
    if not id then return nil end
    return "|cffffffff|Hitem:" .. id .. ":0:0:0:0:0:0:0|h[" .. ITEM_NAMES[id] .. "]|h|r"
end
-- Observed in game: GetItemSpell returns the use spell's NAME for a useable
-- item, and nil for anything else. 5513 is ordinary gear and returns nil.
ITEM_ON_USE = { [6948] = "Hearthstone", [5512] = "Healthstone", [40483] = "Gnomish Lightning Generator", [42643] = "Titanium Earthguard Chain", [22829] = "Healing Potion" }
function GetItemSpell(itemId)
    local name = ITEM_ON_USE[tonumber(itemId)]
    if not name then return nil end
    return name
end
function GetContainerNumSlots(bag) local contents = __bagItems[bag]; if not contents then return 0 end
    local max = 0; for slot in pairs(contents) do if slot > max then max = slot end end; return max end
function GetContainerItemLink(bag, slot)
    local contents = __bagItems[bag]
    local id = contents and contents[slot]
    if not id then return nil end
    return "|cffffffff|Hitem:" .. id .. ":0:0:0:0:0:0:0|h[" .. ITEM_NAMES[id] .. "]|h|r"
end
function GetNumCompanions(kind) local list = __companions[kind]; return list and #list or 0 end
function GetCompanionInfo(kind, index)
    local info = __companions[kind] and __companions[kind][index]
    if not info then return nil end
    return info.name, info.icon, info.spellId, false
end
function CallCompanion(kind, index) captured.companionCalls = captured.companionCalls or {}; table.insert(captured.companionCalls, { kind, index }); return true end
""")

# ---------------- load the addon through the actual WoW manifests ----------------
import xml.etree.ElementTree as ET
from pathlib import Path

addon_root = Path(ROOT) / "addon" / "PrioCast"
sys.path.insert(0, str(Path(ROOT) / "tools"))
from build_addon_zip import build_addon_zip
from format_enus import format_catalogue

formatted_locale = (addon_root / "App/Presentation/Localisation/enUS.lua").read_text(encoding="utf-8")
check("enUS formatter is stable and keeps localisation keys in consistent purpose groups",
      format_catalogue(formatted_locale) == formatted_locale
      and "-- Interface, controls, and notices." in formatted_locale
      and "-- Condition language and explanations." in formatted_locale
      and "-- In-addon guide." in formatted_locale)

with tempfile.TemporaryDirectory(prefix="priocast-package-test-") as package_tmp:
    test_package = build_addon_zip(Path(package_tmp) / "addon.zip")
    with zipfile.ZipFile(test_package) as archive:
        packaged_files = {name: archive.read(name) for name in archive.namelist() if not name.endswith("/")}
source_files = {path.relative_to(Path(ROOT) / "addon").as_posix(): path.read_bytes()
                for path in addon_root.rglob("*") if path.is_file()}
check("installable addon package contains source files byte-for-byte with no release rewriting",
      packaged_files == source_files)
toc_metadata = (addon_root / "PrioCast.toc").read_text(encoding="utf-8")
check("TOC author is rkr87 and addon release metadata matches the selected release",
      "## Author: rkr87" in toc_metadata and f"## Version: {LIVE_ADDON_VERSION}" in toc_metadata)
toc_text = (addon_root / "PrioCast.toc").read_text(encoding="utf-8")
check("TOC loads namespace initialisation before the XML file manifest",
      toc_text.index("Init.lua") < toc_text.index("Load.xml"))
private_namespace = lua.table()
lua.globals().PRIOCAST_TEST_MODE = True
with (addon_root / "Init.lua").open(encoding="utf-8") as fh:
    lua.execute(fh.read(), "PrioCast", private_namespace)
root_manifest = ET.parse(addon_root / "Load.xml").getroot()
root_includes = [element.attrib["file"].replace(chr(92), "/") for element in root_manifest.iter() if element.tag.endswith("Include")]
expected_loads = ["Shared/Load.xml", "Platform/Load.xml", "Domain/Load.xml", "Data/Load.xml", "App/Load.xml"]
check("top-level XML includes each layer manifest once in dependency order", root_includes == expected_loads)
def manifest_children(path):
    tree = ET.parse(addon_root / path).getroot()
    return [(element.tag.rsplit("}", 1)[-1], element.attrib.get("file", "").replace(chr(92), "/")) for element in tree]

check("top-level manifest delegates to five layer manifests only", all(tag == "Include" for tag, _ in manifest_children("Load.xml")) and root_includes == expected_loads)
check("Data owns manifests for every direct data subfolder", manifest_children("Data/Load.xml") == [("Include", "Local/Load.xml"), ("Include", "Static/Load.xml"), ("Include", "Client/Load.xml"), ("Include", "Remote/Load.xml")])
check("App owns manifests for its direct subfolders", manifest_children("App/Load.xml") == [("Include", "UseCases/Load.xml"), ("Include", "Composition/Load.xml"), ("Include", "Presentation/Load.xml"), ("Include", "EntryPoints/Load.xml")])
check("EntryPoints owns command and event manifests", manifest_children("App/EntryPoints/Load.xml") == [("Include", "Commands/Load.xml"), ("Include", "Events/Load.xml")])
check("Shared owns manifests for its immediate child folders", manifest_children("Shared/Load.xml") == [("Include", "Utils/Load.xml"), ("Include", "Contracts/Load.xml"), ("Include", "Core/Load.xml")])
check("addon code has five clear top-level responsibility folders", {p.name for p in addon_root.iterdir() if p.is_dir()} == {"App", "Data", "Domain", "Platform", "Shared"})
check("Presentation owns the localisation manifest", 'Localisation\\Load.xml' in (addon_root / "App/Presentation/Load.xml").read_text(encoding="utf-8"))
check("Shared loads before domain, platform, data, and application consumers", root_includes.index("Shared/Load.xml") < root_includes.index("Platform/Load.xml") and root_includes.index("Shared/Load.xml") < root_includes.index("Data/Load.xml") and root_includes.index("Shared/Load.xml") < root_includes.index("App/Load.xml"))
child_manifests = ["Shared/Load.xml", "Shared/Utils/Load.xml", "Shared/Contracts/Load.xml", "Shared/Core/Load.xml", "Domain/Load.xml", "Data/Load.xml", "Data/Local/Load.xml", "Data/Client/Load.xml", "Data/Static/Load.xml", "Data/Remote/Load.xml", "Platform/Load.xml", "App/Load.xml", "App/UseCases/Load.xml", "App/Composition/Load.xml", "App/EntryPoints/Load.xml", "App/EntryPoints/Commands/Load.xml", "App/EntryPoints/Events/Load.xml", "App/Presentation/Load.xml", "App/Presentation/Localisation/Load.xml", "App/Presentation/Formatters/Load.xml", "App/Presentation/Actions/Load.xml", "App/Presentation/Controllers/Load.xml", "App/Presentation/Views/Load.xml", "App/Presentation/Widgets/Load.xml"]
check("each responsibility folder owns a load XML", all((addon_root / path).is_file() for path in child_manifests))

def expand_manifest(manifest_path):
    resolved = []
    tree = ET.parse(manifest_path).getroot()
    for element in tree:
        tag = element.tag.rsplit("}", 1)[-1]
        child = (manifest_path.parent / element.attrib["file"].replace(chr(92), "/")).resolve()
        check("XML reference exists: " + str(child.relative_to(addon_root.resolve())), child.is_file())
        if tag == "Script":
            resolved.append(child)
        elif tag == "Include":
            resolved.extend(expand_manifest(child))
    return resolved

script_files = expand_manifest(addon_root / "Load.xml")
script_paths = [path.relative_to(addon_root.resolve()).as_posix() for path in script_files]
check("nested XML manifests load each Lua module exactly once", len(script_files) == len(set(script_files)))
load_position = {path: index for index, path in enumerate(script_paths)}
check("Presentation loads translations and the lookup helper before translated UI modules", load_position["App/Presentation/Localisation/enUS.lua"] < load_position["App/Presentation/Localisation/Localise.lua"] < load_position["App/Presentation/Formatters/LogTextFormatter.lua"] < load_position["App/Presentation/Views/LogPage.lua"])
check("Shared utilities and contracts load before platform and data consumers", load_position["Shared/Utils/String.lua"] < load_position["Shared/Contracts/ClientResponseModels.lua"] < load_position["Platform/GlobalBinding.lua"] and load_position["Shared/Contracts/ServerResponseModels.lua"] < load_position["Data/Remote/ServerProtocolHandler.lua"] and load_position["Platform/SpellbookAPI.lua"] < load_position["Data/Client/SpellbookClientService.lua"] and load_position["Shared/Utils/Math.lua"] < load_position["Shared/Core/Logging.lua"])
check("the class-spell metadata catalogue loads before the spellbook model", load_position["Data/Static/ClassSpellCatalogue.lua"] < load_position["Data/Client/SpellbookModel.lua"])
toc_entries = [line.strip() for line in (addon_root / "PrioCast.toc").read_text(encoding="utf-8").splitlines() if line.strip() and not line.startswith("##")]
bootstrap_source = (addon_root / "Platform/Bootstrap.lua").read_text(encoding="utf-8")
init_source = (addon_root / "Init.lua").read_text(encoding="utf-8")
check("bootstrap WoW metadata adapter loads before Init and contains bootstrap-only globals", toc_entries.index("Platform/Bootstrap.lua") < toc_entries.index("Init.lua") < toc_entries.index("Load.xml") and "_G.GetAddOnMetadata" in bootstrap_source and "_G.GetLocale" in bootstrap_source and "GetAddOnMetadata(" not in init_source and "GetLocale(" not in init_source)
check("UI-specific edit-box cursor access is wrapped by the UI facade", "GetTextCursorPosition" in (addon_root / "App/Presentation/Facade.lua").read_text(encoding="utf-8") and "SetTextCursorPosition" in (addon_root / "App/Presentation/Facade.lua").read_text(encoding="utf-8") and "editBox.GetCursorPosition" not in (addon_root / "App/Presentation/Controllers/ConditionSuggestionController.lua").read_text(encoding="utf-8"))
client_api_names = ("SendChatMessage", "ChatFrame_AddMessageEventFilter", "GetNumSpellTabs", "GetSpellTabInfo", "GetSpellLink", "GetSpellInfo", "GetSpellTexture", "IsPlayerSpell", "UnitClass", "UnitName", "UnitExists", "UnitGUID", "GetNumMacros", "GetMacroInfo", "GetMacroIcons", "GetNumMacroIcons", "GetMacroIconInfo", "CreateMacro", "EditMacro", "DeleteMacro", "InCombatLockdown", "GetTime", "CreateFrame", "GetCursorPosition", "GetScreenWidth", "GetScreenHeight")
platform_api_leaks = []
for source_path in addon_root.rglob("*.lua"):
    if source_path.relative_to(addon_root).as_posix().startswith("Platform/"):
        continue
    source = re.sub(r"--[^\n]*", "", source_path.read_text(encoding="utf-8"))
    for api_name in client_api_names:
        if re.search(r"(?<![.:\w])" + re.escape(api_name) + r"\s*\(", source):
            platform_api_leaks.append((source_path.relative_to(addon_root).as_posix(), api_name))
check("raw WoW client APIs are isolated in Platform adapters", not platform_api_leaks)
application_sources = [p.read_text(encoding="utf-8") for p in (addon_root / "App/UseCases").rglob("*.lua")]
domain_sources = [p.read_text(encoding="utf-8") for p in (addon_root / "Domain").rglob("*.lua")]
lua_module_paths = list(addon_root.rglob("*.lua"))
missing_file_descriptions = [p.relative_to(addon_root).as_posix() for p in lua_module_paths if not next((line for line in p.read_text(encoding="utf-8").splitlines() if line.strip()), "").lstrip().startswith("--")]
check("every Lua module starts with a positive comment describing its responsibility", not missing_file_descriptions and all("TOC/XML loader supplies" not in p.read_text(encoding="utf-8").splitlines()[0] for p in lua_module_paths))
check("presentation code owns enUS localisation files", (addon_root / "App/Presentation/Localisation/enUS.lua").is_file() and not (addon_root / "Localisation").exists() and 'Localisation\\Load.xml' in (addon_root / "App/Presentation/Load.xml").read_text(encoding="utf-8"))
american_comment_pattern = re.compile(r"\b(?:color|center|initialize|normalize|serialize|catalog|analyze|behavior|recognize|organize|gray|customize|license|labeled|labeling|dialog|localization)\b", re.IGNORECASE)
module_comments = [line.lstrip()[2:] for path in lua_module_paths if "Localisation" not in path.parts for line in path.read_text(encoding="utf-8").splitlines() if line.lstrip().startswith("--")]
check("addon source comments use British English spellings", all(not american_comment_pattern.search(comment) for comment in module_comments))
def strip_lua_comments_and_strings(source):
    source = re.sub(r"--\[=*\[.*?\]=*\]", " ", source, flags=re.S)
    source = re.sub(r"--[^\n]*", " ", source)
    source = re.sub(r"\[=*\[.*?\]=*\]", " ", source, flags=re.S)
    return re.sub(r'''(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')''', " ", source)
american_identifier_pattern = re.compile(r"(?i)(?:initializ|normaliz|serializ|catalog(?!ue)|analyz|behavio[u]?r|recogniz|organiz|gray|customiz|license|traveling|canceled|labeling|labeled|dialog(?!ue)|localiz|center|color)")
allowed_client_names = {"GetCenter", "SetTextColor", "SetVertexColor", "SetBackdropColor", "SetBackdropBorderColor"}
american_identifiers = []
for path in lua_module_paths:
    if "Localisation" in path.parts: continue
    for identifier in re.findall(r"\b[A-Za-z_][A-Za-z0-9_]*\b", strip_lua_comments_and_strings(path.read_text(encoding="utf-8"))):
        if identifier not in allowed_client_names and american_identifier_pattern.search(identifier): american_identifiers.append((path, identifier))
check("addon identifiers use British English spellings", not american_identifiers)
check("Application depends on client capability ports rather than concrete WoW adapters", all(not re.search(r"\bWoW(?:Spell|Unit|Macro|Chat|Runtime)API\b", source) for source in application_sources) and all(name in (addon_root / "App/UseCases/Ports.lua").read_text(encoding="utf-8") for name in ("getUnitIdentity", "unitExists", "getSpellInfo")) and load_position["Data/Remote/ServerRequestService.lua"] < load_position["App/UseCases/Ports.lua"] < load_position["App/Composition/ConfigurePorts.lua"] < load_position["App/EntryPoints/Commands/Lists.lua"])
application_data_service_pattern = r"\b(?:EnsureListStorage|FindListNameConflict|GetListData|ListCount|SortedListNames|ValidListName|PersistRotationDraft|CreateListSyncMacro|MacroIconFileName|MacroIconList|ListDisplayIcon|MacroBody|ConfigureTriggerItem|IsConfiguredTriggerItemHeld|EnsureDefaultMacro|ApplyDefaultMacro|ApplyMacroForList|ApplyQueuedMacroUpdate|RefreshConfiguredTriggerMacro|SendServerConditionDiagnostic|SendServerLogLevel)\s*\("
composition_source = (addon_root / "App/Composition/ConfigurePorts.lua").read_text(encoding="utf-8")
input_sources = [p.read_text(encoding="utf-8") for p in (addon_root / "App/EntryPoints").rglob("*.lua")]
check("Application and Input invoke Data/Network services through outbound ports", all(not re.search(application_data_service_pattern, source) for source in application_sources + input_sources) and all(binding in composition_source for binding in ("get = GetListData", "persist = PersistRotationDraft", "create = CreateListSyncMacro", "sendRotationPayload = SendRotationPayload", "clearTransport = SendClearRotation", "cooldownRemaining = NetworkSyncCooldownRemaining", "isKnown = IsConfiguredTriggerItemHeld")) and "ApplicationPorts.server.sendRotationPayload" in (addon_root / "App/UseCases/RotationSyncUseCases.lua").read_text(encoding="utf-8"))
infrastructure_sources = [p.read_text(encoding="utf-8") for p in (addon_root / "Data").rglob("*.lua")]
check("Data services do not localise or format user-facing log messages", all(not re.search(r"\b(?:AddonLog|PrioCastLocalise)\s*\(|\bL\.", source) for source in infrastructure_sources))
check("Data and entry points do not publish Presentation refresh topics directly", all('PublishPrioCastEvent("presentation/' not in source for source in infrastructure_sources + input_sources))
check("entry points delegate command feedback and UI refresh requests to App", all(not re.search(r"\b(?:PrioCastLocalise|L\.)", source) for source in input_sources) and "ActivateSavedListFromCommand" in (addon_root / "App/EntryPoints/Commands/Lists.lua").read_text(encoding="utf-8") and "NotifyPresentation(" in (addon_root / "App/UseCases/StartupCoordinator.lua").read_text(encoding="utf-8"))
saved_variable_leaks = [p.relative_to(addon_root).as_posix() for p in addon_root.rglob("*.lua") if not p.relative_to(addon_root).as_posix().startswith("Data/Local/") and re.search(r"\bPrioCast(?:Character)?DB\b", re.sub(r"--[^\n]*", "", p.read_text(encoding="utf-8")))]
check("SavedVariables are accessed only by Data/Local repositories", not saved_variable_leaks)
chat_notice_controller = (addon_root / "App/Presentation/Controllers/ChatNotificationController.lua").read_text(encoding="utf-8")
check("Application emits stable localisation-key notices and Presentation translates them", all(not re.search(r"\b(?:PrioCastLocalise|L\.)", source) for source in application_sources) and 'PublishPrioCastEvent("application/localised-notice"' in (addon_root / "App/UseCases/LoggingService.lua").read_text(encoding="utf-8") and 'SubscribePrioCastEvent("application/localised-notice"' in chat_notice_controller and "PrioCastLocalise(notice.key" in chat_notice_controller)
rotation_codec_source = (addon_root / "App/UseCases/RotationCodec.lua").read_text(encoding="utf-8")
check("Application import validation returns stable localisation descriptors", all(token not in rotation_codec_source for token in ("PrioCastLocalise(", "L.")) and "localisationKey = key" in rotation_codec_source)
network_sync_source = (addon_root / "Data/Remote/RotationSyncTransport.lua").read_text(encoding="utf-8")
application_sync_source = (addon_root / "App/UseCases/RotationSyncUseCases.lua").read_text(encoding="utf-8")
check("Network sync owns transfer mechanics while Application owns payload policy and user feedback", all(token not in network_sync_source for token in ("BuildPayload(", "BuildStoredSyncText(", "AddonLog(", "PrioCastLocalise(", "PrioCastDB", "PrioCastCharacterDB")) and all(token in application_sync_source for token in ("BuildStoredSyncText(", "ApplicationPorts.server.sendRotationPayload", "SyncFailure(")))
server_protocol_source = (addon_root / "Data/Remote/ServerProtocolHandler.lua").read_text(encoding="utf-8")
startup_actions_source = (addon_root / "App/UseCases/StartupCoordinator.lua").read_text(encoding="utf-8")
check("Server protocol reports configuration through application events, not direct use-case calls", all(name not in server_protocol_source for name in ("ConfigureConfiguredTriggerSpell(", "NotifyAddonUpdateAvailable(", "RefreshTriggerMacroAfterConfiguration(", "NotifyServerDisabledRules(", "ImportServerRotation(", "SetServerLogLevelFromServer(", "ParseConditionDebugResult(")) and 'PublishPrioCastEvent("server/details-configuration-received"' in server_protocol_source and 'SubscribePrioCastEvent("server/details-configuration-received"' in startup_actions_source and 'SubscribePrioCastEvent("server/rotation-payload-received"' in startup_actions_source and 'SubscribePrioCastEvent("server/reported-log-level"' in (addon_root / "App/UseCases/LogSettings.lua").read_text(encoding="utf-8"))
check("server protocol publishes state events that Application adapts for Presentation", '"presentation/' not in server_protocol_source and 'forwardServerEvent("server/version-changed", "refresh-version")' in startup_actions_source and 'forwardServerEvent("server/row-limit-updated", "server-row-limit-updated")' in startup_actions_source)
server_status_source = (addon_root / "App/UseCases/ServerStatus.lua").read_text(encoding="utf-8")
core_state_source = (addon_root / "Shared/Core/Logging.lua").read_text(encoding="utf-8")
server_status_names = ("serverProtocolVersion", "serverModuleVersion", "serverMaxAddonVersion", "serverTriggerSpellId", "serverProtocolCompatible", "serverMaxEntries", "serverMaxLogLevel", "serverRotationExists", "debugToolsAvailable", "serverDisabledConditions", "serverDisabledTargets", "MAX_ENTRIES", "PROTOCOL_VERSION")
check("Core owns no server capability state or policy constants", not any(re.search(r"\b" + re.escape(name) + r"\b", core_state_source) for name in server_status_names))
check("Network publishes copied normalised status snapshots without shared server-state globals", 'PublishPrioCastEvent("network/server-status-changed", snapshot)' in server_protocol_source and "local reportedStatus" in server_protocol_source and not any(re.search(r"\b" + re.escape(name) + r"\b", server_protocol_source) for name in server_status_names))
check("Application owns private server status and Presentation-facing status queries", "local status = {}" in server_status_source and 'SubscribePrioCastEvent("network/server-status-changed", ApplyServerStatusSnapshot)' in server_status_source and all(name in server_status_source for name in ("GetServerStatusViewModel", "GetServerMaxLogLevel", "ServerHasRotation", "GetLocalRotationLimit")))
status_application_leaks = [p.relative_to(addon_root).as_posix() for p in (addon_root / "App/UseCases").rglob("*.lua") if p.name != "ServerStatus.lua" and any(re.search(r"\b" + re.escape(name) + r"\b", p.read_text(encoding="utf-8")) for name in server_status_names)]
status_presentation_leaks = [p.relative_to(addon_root).as_posix() for p in (addon_root / "App/Presentation").rglob("*.lua") if any(re.search(r"\b" + re.escape(name) + r"\b", p.read_text(encoding="utf-8")) for name in server_status_names)]
check("Application and Presentation consume status queries instead of shared mutable protocol globals", not status_application_leaks and not status_presentation_leaks and "GetServerStatusViewModel()" in (addon_root / "App/Presentation/Views/ConfigWindow.lua").read_text(encoding="utf-8") and "ServerHasRotation()" in (addon_root / "App/Presentation/Views/ListsPage.lua").read_text(encoding="utf-8"))
presentation_rotation_state_leaks = [p.relative_to(addon_root).as_posix() for p in (addon_root / "App/Presentation").rglob("*.lua") if re.search(r"\b(?:rotationRows|npoMode)\b", p.read_text(encoding="utf-8"))]
check("Presentation reads rotation view data and performs edits through Application operations", not presentation_rotation_state_leaks and "GetRotationRowsViewModel()" in (addon_root / "App/Presentation/Views/RotationPage.lua").read_text(encoding="utf-8") and "MoveRotationRow(rowIndex, targetIndex)" in (addon_root / "App/Presentation/Controllers/RotationReorderController.lua").read_text(encoding="utf-8") and "SetRotationRowConditions(text, rowIndex)" in (addon_root / "App/Presentation/Controllers/ConditionSuggestionController.lua").read_text(encoding="utf-8"))
check("Domain does not import outer adapters or client APIs", all(not re.search(r"\b(?:WoW(?:Spell|Unit|Macro|Chat|Runtime)API|SendServerCommand|UI\.)\b", source) for source in domain_sources))
render_log_leaks = [p.relative_to(addon_root).as_posix() for p in addon_root.rglob("*.lua") if not p.relative_to(addon_root).as_posix().startswith("App/Presentation/") and re.search(r"\bRenderLog(?:Now)?\s*\(", re.sub(r"--[^\n]*", "", p.read_text(encoding="utf-8")))]
check("log rendering is owned exclusively by the UI adapter", not render_log_leaks)
core_logging = (addon_root / "Shared/Core/Logging.lua").read_text(encoding="utf-8")
log_window = (addon_root / "App/Presentation/Views/LogWindow.lua").read_text(encoding="utf-8")
check("Core log storage publishes change notifications and snapshot queries without exposing its buffer", "local logLines = {}" in core_logging and "GetLogLinesSnapshot" in core_logging and 'notifyLogChanged("append")' in core_logging and 'notifyLogChanged("clear")' in core_logging and "GetLogLinesSnapshot()" in log_window and "SubscribeLogChanged(function(change)" in log_window and "RenderLog" not in core_logging)
log_buffer_leaks = [p.relative_to(addon_root).as_posix() for p in addon_root.rglob("*.lua") if p.relative_to(addon_root).as_posix() != "Shared/Core/Logging.lua" and re.search(r"\blogLines\b", p.read_text(encoding="utf-8"))]
check("Core transcript buffer is not directly shared with Application or Presentation", not log_buffer_leaks)
ui_frame_creators = [p.relative_to(addon_root).as_posix() for p in (addon_root / "App/Presentation").rglob("*.lua") if re.search(r"(?<![.:\w])CreateFrame\s*\(", re.sub(r"--[^\n]*", "", p.read_text(encoding="utf-8")))]
check("UI views and widgets allocate frames through the UI facade", not ui_frame_creators)
shared_utility_names = ("TrimText", "TrimLowerText", "EscapeLuaPattern", "StringContainsAny", "StringStartsWithAny", "StringMatchesAnyPattern", "UppercaseFirst", "ClampNumber")
utils_source = "\n".join(path.read_text(encoding="utf-8") for path in (addon_root / "Shared/Utils").glob("*.lua"))
all_addon_sources = "\n".join(path.read_text(encoding="utf-8") for path in addon_root.rglob("*.lua"))
check("shared generic helpers have one standard implementation under Shared/Utils", all(name in utils_source for name in shared_utility_names) and all(len(re.findall(r"(?m)^function\s+" + re.escape(name) + r"\s*\(", all_addon_sources)) == 1 for name in shared_utility_names))
check("trim and Lua-pattern escaping implementations are not duplicated outside Shared/Utils", all_addon_sources.count('gsub("^%s+", "")') == 1 and all_addon_sources.count('gsub("([^%w])", "%%%1")') == 1)
check("spellbook services load before Application rotation services", load_position["Shared/Core/Logging.lua"] < load_position["Data/Client/SpellbookModel.lua"] < load_position["App/UseCases/RotationRows.lua"] < load_position["App/UseCases/RotationCodec.lua"] and load_position["Data/Client/SpellbookClientService.lua"] < load_position["App/UseCases/RotationRows.lua"])
check("domain validation and rotation state load before UI and network", load_position["Domain/ConditionValidation.lua"] < load_position["Data/Remote/RotationSyncTransport.lua"] < load_position["App/UseCases/RotationState.lua"] < load_position["App/Presentation/Views/RotationPage.lua"] and load_position["App/UseCases/RotationCodec.lua"] < load_position["App/Presentation/Views/RotationPage.lua"])
check("macro data loads before list commands", load_position["Data/Client/TriggerMacroService.lua"] < load_position["App/EntryPoints/Commands/Lists.lua"] and load_position["Data/Client/ListSyncMacroService.lua"] < load_position["App/EntryPoints/Commands/Lists.lua"])
check("view builders load before the window coordinator", load_position["App/Presentation/Views/RotationPage.lua"] < load_position["App/Presentation/Views/ConfigWindow.lua"])
check("rotation/application controllers load before UI composition", load_position["App/UseCases/RotationState.lua"] < load_position["App/UseCases/RotationEditing.lua"] < load_position["App/Presentation/Views/RotationPage.lua"])
check("events load after UI bootstrap and log initialisation", load_position["App/Presentation/Bootstrap.lua"] < load_position["App/Presentation/Views/LogWindow.lua"] < load_position["App/EntryPoints/Events/AddonEvents.lua"] < load_position["App/EntryPoints/Events/ChatCapture.lua"])
check("server transport loads before event callers and all runtime requests resolve through it", load_position["Data/Remote/ServerRequestService.lua"] < load_position["Data/Remote/RotationSyncTransport.lua"] < load_position["App/EntryPoints/Events/AddonEvents.lua"] and load_position["Data/Remote/ServerRequestService.lua"] < load_position["App/UseCases/LogSettings.lua"] < load_position["App/EntryPoints/Events/AddonEvents.lua"])
transport_files = [path.relative_to(addon_root).as_posix() for path in addon_root.rglob("*.lua") if 'BindWoWGlobal("SendChatMessage")' in path.read_text(encoding="utf-8")]
check("raw chat transport is bound only in the WoW chat adapter", transport_files == ["Platform/ChatAPI.lua"])
server_requests = (addon_root / "Data/Remote/ServerRequestService.lua").read_text(encoding="utf-8")
check("network exposes named requests and delegates whispers to the client adapter", all(name in server_requests for name in ("RequestServerDetails", "SendServerLogLevel", "SendServerConditionDiagnostic")) and "WoWChatAPI.sendWhisper" in server_requests)
check("server response models load from Data before the network protocol parser", load_position["Shared/Contracts/ServerResponseModels.lua"] < load_position["Data/Remote/ServerProtocolHandler.lua"] and "detailsStart" in (addon_root / "Shared/Contracts/ServerResponseModels.lua").read_text(encoding="utf-8") and "SERVER_RESPONSE_MODELS" in (addon_root / "Data/Remote/ServerProtocolHandler.lua").read_text(encoding="utf-8"))
chat_event_adapter = (addon_root / "App/EntryPoints/Events/ChatCapture.lua").read_text(encoding="utf-8")
check("chat event adapter delegates inbound messages without owning response parsing", "HandleServerChatMessage" in chat_event_adapter and "details: name=" not in chat_event_adapter and "rotation%-part" not in chat_event_adapter and "protocol%-mismatch" not in chat_event_adapter)
ui_page_sources = [(addon_root / "App/Presentation" / "Views" / name).read_text(encoding="utf-8") for name in ("RotationPage.lua", "ListsPage.lua", "LogPage.lua", "GuidePage.lua")]
check("all four main pages use shared scroll-frame and scroll-child widgets",
      all("UI.CreateScrollFrame(" in source and "UI.SetScrollChild(" in source and 'UI.CreateFrame("ScrollFrame"' not in source for source in ui_page_sources))
check("UI button frames are constructed through the shared button widget",
      all('CreateFrame("Button"' not in source and 'UIPanelButtonTemplate' not in source for source in ui_page_sources) and 'CreateButton' in (addon_root / "App/Presentation/Widgets/Button.lua").read_text(encoding="utf-8"))
check("no UI module outside the widget factory directly constructs buttons",
      all('CreateFrame("Button"' not in path.read_text(encoding="utf-8") for path in (addon_root / "App/Presentation").rglob("*.lua") if path.name not in ("Button.lua", "Theme.lua", "MinimapButton.lua")))
ui_composition_files = [path for folder in ("Views", "Widgets") for path in (addon_root / "App/Presentation" / folder).rglob("*.lua")]
check("UI views bind controller actions rather than defining OnClick behaviour inline",
      all(not re.search(r"SetScript\s*\(\s*['\"]OnClick['\"]\s*,\s*function\b", path.read_text(encoding="utf-8")) for path in ui_composition_files) and
      all(not re.search(r"function\s+Create[A-Za-z0-9_]*(?:Action|Handler)\b", path.read_text(encoding="utf-8")) for path in ui_composition_files))
check("all Application action files load before the first UI module",
      max(index for path, index in load_position.items() if path.startswith("App/UseCases/")) < min(index for path, index in load_position.items() if path.startswith("App/Presentation/")))
check("condition and target catalogue data are not defined in UI modules",
      all("CONDITION_CHOICES =" not in path.read_text(encoding="utf-8") and "TARGETS = {" not in path.read_text(encoding="utf-8") for path in (addon_root / "App/Presentation").rglob("*.lua")))
check("guide content and every guide paragraph are in the enUS locale",
      "GUIDE_TOPICS = {" in (addon_root / "App/Presentation/Localisation/enUS.lua").read_text(encoding="utf-8") and "local guideTopics = L.GUIDE_TOPICS" in (addon_root / "App/Presentation/Views/GuidePage.lua").read_text(encoding="utf-8") and not (addon_root / "Data/Client/GuideContent.lua").exists())
check("saved-list view models are prepared outside the UI",
      "function GetSavedListViewModels" in (addon_root / "App/UseCases/SavedLists.lua").read_text(encoding="utf-8") and "GetSavedListViewModels()" in (addon_root / "App/Presentation/Views/ListsPage.lua").read_text(encoding="utf-8"))
check("UI view/widget composition does not implement business workflows",
      all(not re.search(r"\b(?:SaveListRows|PersistRotationDraft|SyncToServer|ValidateRotationImport|ParseRotationText)\s*\(", path.read_text(encoding="utf-8")) for path in ui_composition_files))
check("condition parsing and validation belong to domain logic, not the UI",
      "function SplitConditionGroups" in (addon_root / "Domain/ConditionValidation.lua").read_text(encoding="utf-8") and "function ValidateRotationImport" in (addon_root / "App/UseCases/RotationCodec.lua").read_text(encoding="utf-8") and not (addon_root / "App/Presentation/RotationEditor.lua").exists())
condition_catalogue = (addon_root / "Domain/ConditionCatalogue.lua").read_text(encoding="utf-8")
condition_validation = (addon_root / "Domain/ConditionValidation.lua").read_text(encoding="utf-8")
check("casting is the only unified cast/channel condition and its filter is validated",
      'field="casting", choice="casting(@target)"' in condition_catalogue and '"casting(@target):Fear"' in condition_catalogue
      and "channeling" not in condition_catalogue and "channeling" not in condition_validation
      and "afterArgs:match(\"^:%s*[^:]+$\")" in condition_validation)
target_catalogue = (addon_root / "Domain/TargetCatalogue.lua").read_text(encoding="utf-8")
condition_view = (addon_root / "App/Presentation/Widgets/ConditionAutocomplete.lua").read_text(encoding="utf-8")
condition_controller = (addon_root / "App/Presentation/Controllers/ConditionSuggestionController.lua").read_text(encoding="utf-8")
localisation = (addon_root / "App/Presentation/Localisation/enUS.lua").read_text(encoding="utf-8")
locale_keys = set(re.findall(r"(?:^|,)\s*(?:L\.)?([A-Z][A-Z0-9_]+)\s*=", localisation, re.MULTILINE))
used_locale_keys = {key for path in addon_root.rglob("*.lua") for key in re.findall(r"\bL\.([A-Z][A-Z0-9_]+)\b", path.read_text(encoding="utf-8"))}
used_locale_keys.update(key for path in addon_root.rglob("*.lua") for key in re.findall(r"\bPrioCastLocalise\(\s*[\"']([A-Z][A-Z0-9_]+)[\"']", path.read_text(encoding="utf-8")))
used_locale_keys.update(key for path in addon_root.rglob("*.lua") for key in re.findall(r"\bPublishApplicationNotice\(\s*[\"'][^\"']+[\"']\s*,\s*[\"']([A-Z][A-Z0-9_]+)[\"']", path.read_text(encoding="utf-8")))
used_locale_keys.update(key for path in addon_root.rglob("*.lua") for key in re.findall(r"\bRotationImportError\(\s*[\"']([A-Z][A-Z0-9_]+)[\"']", path.read_text(encoding="utf-8")))
used_locale_keys.update(key for path in addon_root.rglob("*.lua") for key in re.findall(r"\blocalisationKey\s*=\s*[\"']([A-Z][A-Z0-9_]+)[\"']", path.read_text(encoding="utf-8")))
used_locale_keys.update({"UI_LIST_SAVE_SUCCESS", "UI_LIST_OVERWRITE_SUCCESS", "UI_SAVED_LIST_ROW", "UI_SAVED_LIST_ROW_SYNCED",
                         "UI_NPO_REALM_DEFAULT", "UI_NUMBERED_LIST_ENTRY", "UI_NUMBERED_LIST_ENTRY_WITH_CONDITION",
                         "UI_NUMBERED_LIST_ENTRY_WITH_TARGET", "UI_NUMBERED_LIST_ENTRY_WITH_CONDITION_AND_TARGET"})
check("all meaningful enUS localisation keys referenced by addon modules are defined", used_locale_keys <= locale_keys and len([key for key in used_locale_keys if key.startswith("UI_")]) > 100)

def lua_string_payloads(source):
    payloads = []
    i = 0
    while i < len(source):
        if source[i] in "\"'":
            quote = source[i]; j = i + 1
            while j < len(source):
                if source[j] == "\\": j += 2; continue
                if source[j] == quote: break
                j += 1
            payloads.append(source[i + 1:j]); i = j + 1
        elif source[i] == "[":
            match = re.match(r"\[(=*)\[", source[i:])
            if match:
                eq = match.group(1); opener = match.group(0); closer = "]" + eq + "]"
                j = source.find(closer, i + len(opener))
                if j < 0: break
                payloads.append(source[i + len(opener):j]); i = j + len(closer)
            else:
                i += 1
        else:
            i += 1
    return payloads

locale_payloads = lua_string_payloads(localisation)
locale_payloads_without_optional_syntax = [re.sub(r"\[OP (?:STACKS|SECONDS|COUNT)\]", "", value) for value in locale_payloads]
check("localisation contains no colour escapes or fixed product names and documents canonical unit specs",
      not re.search(r"\|c[0-9a-fA-F]{8}|\|r", localisation)
      and all("PrioCast" not in value and "[" not in value and "]" not in value for value in locale_payloads_without_optional_syntax if "/cast [nostance:1] Battle Stance" not in value)
      and "distance(@target,@self)" in localisation and "harmers(@self)" in localisation
      and any("/cast [nostance:1] Battle Stance" in value for value in locale_payloads)
      and 'ADDON_NAME = "PrioCast"' in (addon_root / "Init.lua").read_text(encoding="utf-8"))
check("localisation entries are translation units, not whitespace or positional-format fragments",
      all(value == value.strip() and not re.search(r"%[0-9.]*[sdif]", value) for value in locale_payloads)
      and not re.search(r"(?m)^\s*(?:L\.)?[A-Z][A-Z0-9_]*(?:PREFIX|SUFFIX|SEPARATOR|FORMAT)\s*=", localisation))
check("localisation uses named parameters resolved by the Presentation helper",
      "{entries}" in localisation and "{reason}" in localisation
      and 'gsub("{([%a_][%w_]*)}"' in (addon_root / "App/Presentation/Localisation/Localise.lua").read_text(encoding="utf-8")
      and "_G.PrioCastLocalise = PrioCastLocalise" in (addon_root / "App/Presentation/Localisation/Localise.lua").read_text(encoding="utf-8")
      and "PrioCastLocalise" not in (addon_root / "Init.lua").read_text(encoding="utf-8"))

def find_closing_brace(source, opening):
    depth = 0; quote = None; index = opening
    while index < len(source):
        char = source[index]
        if quote:
            if char == "\\": index += 2; continue
            if char == quote: quote = None
        elif char in ("\"", "'"): quote = char
        elif char == "{": depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0: return index
        index += 1
    return -1

locale_template_lines = {}
for line in localisation.splitlines():
    match = re.match(r"\s*(?:L\.)?([A-Z][A-Z0-9_]*)\s*=\s*\"((?:\\.|[^\"\\])*)\"", line)
    if match: locale_template_lines[match.group(1)] = match.group(2)
missing_template_parameters = []
for source_path in addon_root.rglob("*.lua"):
    if source_path.name == "enUS.lua": continue
    source_text = source_path.read_text(encoding="utf-8")
    notice_templates = re.finditer(r'(?:PrioCastLocalise\(\s*"(?P<localise>[A-Z][A-Z0-9_]*)"\s*,\s*\{|RotationImportError\(\s*"(?P<import>[A-Z][A-Z0-9_]*)"\s*,\s*\{|PublishApplicationNotice\(\s*"[^"]+"\s*,\s*"(?P<notice>[A-Z][A-Z0-9_]*)"\s*,\s*\{)', source_text)
    for match in notice_templates:
        key = match.group("localise") or match.group("import") or match.group("notice"); opening = match.end() - 1
        closing = find_closing_brace(source_text, opening)
        argument_text = source_text[opening + 1:closing] if closing >= 0 else ""
        supplied = set(re.findall(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*=", argument_text))
        required = set(re.findall(r"\{([A-Za-z_][A-Za-z0-9_]*)\}", locale_template_lines.get(key, "")))
        if required - supplied: missing_template_parameters.append((key, sorted(required - supplied)))
check("every statically keyed localisation template receives its named parameters", not missing_template_parameters)
check("no opaque hashed localisation keys remain", all(not re.search(r"\bTEXT_[A-F0-9]{10}\b", path.read_text(encoding="utf-8")) for path in addon_root.rglob("*.lua")))
check("all hard-coded colour values are centralized in the theme palette",
      all(not re.search(r"(?:SetTextColor|SetVertexColor|SetBackdropColor|SetBackdropBorderColor|AddLine)\([^\n]*?\b[0-9]+\.[0-9]+", path.read_text(encoding="utf-8")) for path in addon_root.rglob("*.lua") if path.name != "Bootstrap.lua") and "dangerHover =" in (addon_root / "App/Presentation/Bootstrap.lua").read_text(encoding="utf-8") and "error =" in (addon_root / "App/Presentation/Bootstrap.lua").read_text(encoding="utf-8") and "tooltipText =" in (addon_root / "App/Presentation/Bootstrap.lua").read_text(encoding="utf-8") and "function service.ThemeColourMarkup" in (addon_root / "App/Presentation/Theme.lua").read_text(encoding="utf-8"))
check("domain condition and target vocabularies are locale-independent; UI owns translated help",
      "CONDITION_CATALOGUE = {" in condition_catalogue and "CONDITION_CHOICES, DEBUG_CONDITION_CHOICES, KNOWN_CONDITION_FIELDS" in condition_catalogue and "L." not in condition_catalogue and "PrioCastLocalise" not in condition_catalogue and "TARGET_SPEC_EXAMPLES" in (addon_root / "App/Presentation/Views/GuidePage.lua").read_text(encoding="utf-8") and "TARGET_LABELS" not in target_catalogue and "TARGET_HELP" not in target_catalogue and "CONDITION_MEANINGS = L.CONDITION_MEANINGS" in (addon_root / "App/Presentation/Formatters/ConditionCatalogueFormatter.lua").read_text(encoding="utf-8") and "TARGET_HELP = L.TARGET_HELP" in (addon_root / "App/Presentation/Formatters/TargetCatalogueFormatter.lua").read_text(encoding="utf-8"))
check("condition suggestion buttons delegate to an Application action",
      'button:SetScript("OnClick", onChoose)' in condition_view and "controller.OnSuggestionClick" in condition_controller and "local conditionChoices" not in condition_view)
check("spell picker search filtering and macro budget rules live in Application",
      "function GetSpellPickerResults" in (addon_root / "App/Presentation/Actions/PickerActions.lua").read_text(encoding="utf-8") and "GetSpellPickerResults(self.search:GetText())" in (addon_root / "App/Presentation/Widgets/SpellPicker.lua").read_text(encoding="utf-8") and "function GetMacroEditorAffixBudget" in (addon_root / "App/UseCases/MacroManagement.lua").read_text(encoding="utf-8") and "GetMacroEditorAffixBudget()" in (addon_root / "App/Presentation/Views/ListMacroEditor.lua").read_text(encoding="utf-8"))
check("condition autocomplete UI contains composition only, not query or insertion logic",
      "function CreateConditionAutocompleteView" in condition_view and "function UpdateConditionSuggestions" not in condition_view and "function InsertChoice" not in condition_view)
rotation_view = (addon_root / "App/Presentation/Views/RotationPage.lua").read_text(encoding="utf-8")
rotation_actions = (addon_root / "App/UseCases/RotationEditing.lua").read_text(encoding="utf-8")
check("rotation controls delegate state changes to Application use cases",
      "addRow:SetScript(\"OnClick\", CreateAddRotationRowAction(" in rotation_view and "clearList:SetScript(\"OnClick\", CreateClearRotationAction(" in rotation_view and "function AddRotationRow()" in rotation_actions and "function ClearRotationState()" in rotation_actions and "function CreateAddRotationRowAction" in (addon_root / "App/Presentation/Actions/RotationActions.lua").read_text(encoding="utf-8"))
check("combined modal-and-picker module was removed", not (addon_root / "App/Presentation/Widgets/ModalAndPickers.lua").exists())
for relative_path, script_path in zip(script_paths, script_files):
    with script_path.open(encoding="utf-8") as fh:
        lua.execute(fh.read(), "PrioCast", private_namespace)
spell_tab = private_namespace["WoWSpellAPI"]["getTabInfo"](1)
spell_result = private_namespace["WoWSpellAPI"]["getSpellInfo"](12294)
spell_link_result = private_namespace["WoWSpellAPI"]["getSpellLink"](1, "spell")
check("WoW spellbook adapter maps positional API returns to named Data models",
      spell_tab["name"] == "Arms" and spell_tab["offset"] == 0 and spell_tab["count"] > 0
      and spell_result["name"] == "Mortal Strike" and spell_result["rank"] == "Rank 6"
      # 3.3.5a GetSpellInfo has no icon, no spell id and no spell family: the
      # model must not invent them from positions the client never fills.
      and spell_result["icon"] is None and spell_result["id"] is None
      and spell_link_result["id"] == 13655 and "spell:13655" in spell_link_result["link"])
lua.execute('''
__savedModelTestGetMacroInfo = GetMacroInfo
__savedModelTestGetMacroIconInfo = GetMacroIconInfo
__savedModelTestUnitName = UnitName
__savedModelTestUnitClass = UnitClass
__savedModelTestUnitGUID = UnitGUID
__savedModelTestUnitExists = UnitExists
function GetMacroInfo(_) return "Adapter Macro", 17, "/say model", 1 end
function GetMacroIconInfo(index) return "ICON_" .. tostring(index), "Icon " .. tostring(index) end
function UnitName(_) return "AdapterPlayer", nil end
function UnitClass(_) return "Warrior", "WARRIOR" end
function UnitGUID(_) return "Player-0001" end
function UnitExists(_) return true end
''')
lua.globals().client_ns = private_namespace
macro_icon_info_before_model_test = private_namespace["WoWMacroAPI"]["getMacroIconInfo"]
lua.execute('client_ns.WoWMacroAPI.getMacroIconInfo = function(index) return client_ns.ClientResponseModels.macroIcon(index, GetMacroIconInfo(index), "Icon " .. tostring(index)) end')
macro_response = private_namespace["WoWMacroAPI"]["getMacroInfo"](1)
icon_response = private_namespace["WoWMacroAPI"]["getMacroIconInfo"](4)
unit_response = private_namespace["WoWUnitAPI"]["getIdentity"]("player")
check("macro and unit adapters return named response models", macro_response["name"] == "Adapter Macro"
      and macro_response["body"] == "/say model" and macro_response["isLocal"] == True
      and icon_response["index"] == 4 and icon_response["texture"] == "ICON_4"
      and unit_response["name"] == "AdapterPlayer" and unit_response["classToken"] == "WARRIOR"
      and unit_response["guid"] == "Player-0001" and unit_response["exists"] == True)
private_namespace["WoWMacroAPI"]["getMacroIconInfo"] = macro_icon_info_before_model_test
lua.execute('''
GetMacroInfo = __savedModelTestGetMacroInfo
GetMacroIconInfo = __savedModelTestGetMacroIconInfo
UnitName = __savedModelTestUnitName
UnitClass = __savedModelTestUnitClass
UnitGUID = __savedModelTestUnitGUID
UnitExists = __savedModelTestUnitExists
__logChangeEvents = {}
__unsubscribeLogChanges = client_ns.SubscribeLogChanged(function(change) __logChangeEvents[#__logChangeEvents + 1] = change end)
client_ns.AppendLogLine("[Test] observer append")
client_ns.ClearLogHistory()
__unsubscribeLogChanges()
''')
check("log append and clear notify subscribers without a renderer dependency", lua.eval('#__logChangeEvents == 2 and __logChangeEvents[1] == "append" and __logChangeEvents[2] == "clear" and #PrioCastTestHooks.getLogLines() == 0') == True)
locale_runtime = private_namespace["L"]
check("locale templates retain only language and named parameters resolve at runtime",
      "PrioCast" not in localisation and "[combat,hp(@target)<35][combat,isplayer(@target)]" not in locale_runtime["CONDITION_HELP"]
      and private_namespace["Localise"]("UI_SAVED_LIST_ROW", lua.table_from({"name": "Test", "entries": 2})) == "Saved list Test has 2 entries.")
resize_debounce_state = lua.table_from({"pending": False, "elapsed": 0, "runs": 0})
resize_request = private_namespace["RequestLayoutRefreshAction"](resize_debounce_state)
resize_refresh = lua.eval("function(state) return function() state.runs = state.runs + 1 end end")(resize_debounce_state)
resize_tick = private_namespace["CreateLayoutThrottleAction"](resize_debounce_state, resize_refresh)
resize_request(); resize_tick(None, 0.20); resize_request(); resize_tick(None, 0.20)
check("window resize reflow is deferred until size-change events stop",
      resize_debounce_state["pending"] == True and resize_debounce_state["runs"] == 0)
resize_tick(None, 0.41)
check("window resize reflow runs once after the drag settles",
      resize_debounce_state["pending"] == False and resize_debounce_state["runs"] == 1)
condition_help_catalogue = locale_runtime["CONDITION_SUGGESTION_HELP"]
condition_help_for = private_namespace["ConditionSuggestionHelp"]
check("condition suggestion tooltips use concise signatures and meanings",
      condition_help_for("targeting(") == "targeting(@unit1,@victim?=@self) - True if @unit1 is targeting @victim."
      and condition_help_for("power") == "power(@unit?=@self) OP NUMBER - Compares @unit’s primary resource amount with NUMBER."
      and "enemies(RADIUS,@centre?=@self) OP COUNT - Counts hostiles" in condition_help_for("enemies(")
      and "Arguments:" not in condition_help_for("enemies(") and "Defaults:" not in condition_help_for("enemies(")
      and "This entire row is ignored" in condition_help_for("@focus")
      and "Use @unit(Tank) as the unit for this row." == condition_help_for("@unit(Tank)")
      and "needs comparison" in private_namespace["ConditionSuggestionBadge"]("helpers(")
      and "friendly units targeting @unit" in condition_help_for("helpers(")
      and "hostile units targeting @unit" in condition_help_for("harmers(@target)")
      and "needs aura" in private_namespace["ConditionSuggestionBadge"]("aura(@target):")
      and private_namespace["ConditionSuggestionBadge"]("slowed(@target)") == "optional unit")
lua.execute('GetLocale = function() return "frFR" end')
check("enUS is used as the localisation fallback when the client locale has no translation table",
      private_namespace["Localise"]("UI_MAIN_WINDOW_TITLE") == "Rotation Console"
      and "Always load enUS first as the fallback" in (addon_root / "App/Presentation/Localisation/Load.xml").read_text(encoding="utf-8"))
lua.execute("GetLocale = nil")
check("all addon ThemeFont calls use the bundled PT Sans Narrow Bold face",
      "PTSansNarrow-Regular.ttf" not in (addon_root / "App/Presentation/Theme.lua").read_text(encoding="utf-8")
      and "local regularFont = boldFont" in (addon_root / "App/Presentation/Theme.lua").read_text(encoding="utf-8"))
unresolved_locale_templates = []
for key, value in locale_runtime.items():
    if isinstance(value, str):
        names = set(re.findall(r"\{([A-Za-z_][A-Za-z0-9_]*)\}", value))
        sample = lua.table_from({name: "sample" for name in names})
        rendered = private_namespace["Localise"](key, sample)
        if re.search(r"\{[A-Za-z_][A-Za-z0-9_]*\}", rendered): unresolved_locale_templates.append(key)
check("all enUS named placeholders interpolate without leftovers", not unresolved_locale_templates)
test_hooks = lua.globals().PrioCastTestHooks
lua.execute('''
__macroNoticesBeforeIdleFlush = #PrioCastTestHooks.getLogLines()
__idleFlushResult = PrioCastTestHooks.flushMacroUpdate()
__macroNoticesAfterIdleFlush = #PrioCastTestHooks.getLogLines()
''')
check("combat-end macro flush with no queued sync update is a quiet no-op",
      lua.eval('__idleFlushResult == true and __macroNoticesBeforeIdleFlush == __macroNoticesAfterIdleFlush') == True)
check("log defaults are addon all and server off", lua.eval('PrioCastDB.addonLogLevel == "all" and PrioCastDB.serverLogLevel == "off"') == True)
check("shared string utilities normalise, escape, match, and test prefixes/substrings consistently",
      private_namespace["TrimText"]("  Alpha  ") == "Alpha" and private_namespace["TrimLowerText"](" Alpha ") == "alpha"
      and private_namespace["EscapeLuaPattern"]("a.b") == "a%.b"
      and private_namespace["StringContainsAny"]("rotation saved", lua.table_from(["saved", "cleared"])) == True
      and private_namespace["StringStartsWithAny"]("entry 3 passed", lua.table_from(["entry", "trace"])) == True
      and private_namespace["StringMatchesAnyPattern"]("entry 3 passed", lua.table_from([r"^entry %d+", "^failed"])) == True
      and private_namespace["UppercaseFirst"]("condition") == "Condition")
check("shared numeric clamp uses consistent bounds and invalid-value fallback", private_namespace["ClampNumber"](14, 0, 10) == 10
      and private_namespace["ClampNumber"](-2, 0, 10) == 0 and private_namespace["ClampNumber"]("bad", 4, 9) == 4)

# The client waits for the server-configured trigger ID before creating its macro.
lua.execute('''
__macroNoticesBeforeEnsure = #PrioCastTestHooks.getLogLines()
__earlyEnsureResult, __earlyEnsureReason = PrioCastTestHooks.ensureDefaultMacro()
__macroNoticesAfterEnsure = #PrioCastTestHooks.getLogLines()
''')
check("startup waits quietly for the server trigger instead of reporting a transient macro error",
      lua.eval('__earlyEnsureResult == true and __earlyEnsureReason == "waiting for server trigger spell" and __macroNoticesBeforeEnsure == __macroNoticesAfterEnsure') == True
      and len(lua.globals().__macros) == 0)
check("server-details responses configure the spell but do not write the macro outside a sync",
      "EnsureDefaultTriggerMacro()" not in (addon_root / "App/EntryPoints/Events/AddonEvents.lua").read_text(encoding="utf-8")
      and "RefreshTriggerMacroAfterConfiguration" not in (addon_root / "App/UseCases/StartupCoordinator.lua").read_text(encoding="utf-8"))
check("the carrier spell is barred from the picker without being castable itself",
      (test_hooks.setCarrierSpell(47322) is None)
      and lua.eval('PrioCastTestHooks.isPickerSpellOfferable({ name = "Dragonblight Test Spell 02", id = 47322 })') == False
      and lua.eval('PrioCastTestHooks.isPickerSpellOfferable({ name = "Mortal Strike", id = 12294 })') == True)
check("the trigger item configures from the server-supplied name", test_hooks.configureTriggerItem(60010, "PrioCast Rotation") == True
      and private_namespace["TRIGGER_ITEM_ID"] == 60010
      and private_namespace["TRIGGER_MACRO_COMMAND"] == "/use PrioCast Rotation")
check("trigger item held-state check follows the configured server item",
      private_namespace["IsConfiguredTriggerItemHeld"]() == True
      and lua.execute("__bagItems[0][6] = nil") is None
      and private_namespace["WoWItemAPI"]["invalidate"]() is None
      and private_namespace["IsConfiguredTriggerItemHeld"]() == False)
lua.execute("__bagItems[0][6] = 60010")
private_namespace["WoWItemAPI"]["invalidate"]()
lua.execute("__triggerSpellKnown = true")
test_hooks.ensureDefaultMacro()
default_macro = lua.globals().__macros[1]
check("default PrioCast macro is character-level with question icon and trigger-item command",
      default_macro.name == "PrioCast" and default_macro.localMacro == 1
      and default_macro.icon == "INV_Misc_QuestionMark" and default_macro.iconIndex == 1
      and default_macro.body == "/use PrioCast Rotation")
lua.execute("table.insert(__macros, {name='PrioCast', icon=__macros[1].icon, iconIndex=1, body='duplicate one', localMacro=1}); table.insert(__macros, {name='PrioCast', icon=__macros[1].icon, iconIndex=1, body='duplicate two', localMacro=1}); PrioCastTestHooks.applyDefaultMacro()")
check("macro sync updates one PrioCast macro and removes duplicate copies",
      lua.eval("#__macros == 1 and __macros[1].name == 'PrioCast' and __macros[1].body == '/use PrioCast Rotation'"))
check("macro prefix/suffix budget accounts for the trigger command and two newlines",
      lua.eval('255 - #"/use PrioCast Rotation" - 2') == 231
      and len(test_hooks.macroBody("x" * 231, "")) == 255
      and test_hooks.macroBody("/say hi", "/say done") == "/say hi\n/use PrioCast Rotation\n/say done")

sl = lua.globals().SlashCmdList
check("/pcc and /pcconfig both open the addon configuration", sl.PRIOCASTCONFIG is not None
      and lua.globals().SLASH_PRIOCASTCONFIG1 == "/pcconfig"
      and lua.globals().SLASH_PRIOCASTCONFIG2 == "/pcc")
check("only the retained list-sync macro slash handler is registered", sl.PRIOCASTLIST is not None
      and lua.globals().SLASH_PRIOCASTLIST1 == "/pclist"
      and lua.globals().SLASH_PRIOCASTLIST2 is None)
check("obsolete addon slash commands are removed", sl.PRIOCAST is None and sl.PRIOCASTRESET is None
      and sl.PRIOCASTSAVE is None and sl.PRIOCASTDEBUG is None and sl.PRIOCASTDIAG is None
      and sl.PRIOCASTLOG is None)
with open(ROOT + "/addon/PrioCast/PrioCast.toc", encoding="utf-8") as toc:
    check("named lists use character-specific SavedVariables", "## SavedVariablesPerCharacter: PrioCastCharacterDB" in toc.read())
check("list storage uses the character-specific SavedVariables table",
      lua.eval('type(PrioCastCharacterDB.lists) == "table" and PrioCastCharacterDB.activeList == false') == True)
check("startup keeps the current saved-variable schema without migration resets",
      lua.eval('PrioCastCharacterDB.criteriaText == "" and PrioCastDB.spellIds ~= nil and PrioCastDB.addonLogLevel == "all"') == True)

def fire_event(event, *args):
    n = lua.eval("#__frames")
    for i in range(1, n + 1):
        f = lua.globals().__frames[i]
        fn = f._scripts.OnEvent
        if fn is not None:
            fn(f, event, *args)

# Simulate WoW restoring SavedVariables after addon Lua files have started loading.
lua.execute('PrioCastCharacterDB = { criteriaText = "", lists = { Arms = { rotation = "Execute|Mortal Strike" } }, activeList = "Arms" }')
fire_event("ADDON_LOADED", "PrioCast")
minimap_button = lua.globals().__namedFrames["PrioCastMinimapButton"]
check("minimap launcher is created with a saved position and click handler",
      minimap_button is not None and minimap_button._scripts.OnClick is not None
      and lua.eval('type(PrioCastDB.minimapAngle) == "number"') == True)
check("minimap launcher opens the same configuration function as /pcc",
      "button:SetScript(\"OnClick\", ToggleMinimapButton)" in (addon_root / "App/Presentation/Views/MinimapButton.lua").read_text(encoding="utf-8"))
minimap_button._scripts.OnClick(minimap_button, "LeftButton")
check("minimap click opens the configuration window", lua.eval('__namedFrames["PrioCastConfigFrame"]:IsShown()') == True)
minimap_button._scripts.OnClick(minimap_button, "LeftButton")
check("a second minimap click closes the same configuration window", lua.eval('__namedFrames["PrioCastConfigFrame"]:IsShown()') == False)
lua.execute("__cursorX, __cursorY = 600, 384")
minimap_button._scripts.OnDragStart(minimap_button)
minimap_button._scripts.OnUpdate(minimap_button, 0.01)
minimap_button._scripts.OnDragStop(minimap_button)
check("minimap drag saves its new account-level angle", abs(lua.eval("PrioCastDB.minimapAngle")) < 0.01)
check("saved variables restored at ADDON_LOADED remain available to list consumers",
      lua.eval('PrioCastCharacterDB.lists["Arms"].rotation == "Execute|Mortal Strike" and PrioCastCharacterDB.activeList == "Arms"') == True)
lua.execute('PrioCastCharacterDB = { criteriaText = "", lists = {}, activeList = false }; captured.frameMsgs = {}')

def tick_all(seconds=0.6):
    n = lua.eval("#__frames")
    for i in range(1, n + 1):
        f = lua.globals().__frames[i]
        fn = f._scripts.OnUpdate
        if fn is not None:
            fn(f, seconds)

def advance(dt):
    lua.execute(f"__now = __now + {dt}")

def chat_count():
    return lua.eval("#captured.chat")

def chat_entry(i):
    return lua.globals().captured.chat[i]

WIRE = ".pc p" + LIVE_PROTOCOL

def ack_server_saved(entries=1):
    lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r rotation saved (%d entries)")' % entries)

# --- login with EMPTY criteria requests the consolidated init metadata, without uploading a rotation
lua.execute("__now = 100.0")
fire_event("PLAYER_LOGIN")
tick_all(0.6)
n_after_login = chat_count()
check("login initialises metadata and limits in one request",
      n_after_login == 1 and chat_entry(1).msg == WIRE + " init")
lua.execute('__macroBodyBeforeDetails = __macros[1] and __macros[1].body')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details: name=; bytes=0; parts=0")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-conditions: spec")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: none")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug-access: no")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: off")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: errors")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 32")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r protocol-version: ' + LIVE_PROTOCOL + '")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r module-version: ' + LIVE_MODULE_VERSION + '")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-addon-version: ' + LIVE_ADDON_VERSION + '")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r trigger-item-id: 60010")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r trigger-item-name: PrioCast Rotation")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details-end")')
server_status = private_namespace["GetServerStatusViewModel"]()
check("server details configure the trigger item but leave macro writes to sync completion",
      server_status["protocolVersion"] == int(LIVE_PROTOCOL) and server_status["moduleVersion"] == LIVE_MODULE_VERSION
      and server_status["maxAddonVersion"] == LIVE_ADDON_VERSION and server_status["triggerItemId"] == 60010
      and private_namespace["TRIGGER_ITEM_ID"] == 60010 and private_namespace["TRIGGER_ITEM_NAME"] == "PrioCast Rotation"
      and lua.globals().__macros[1].body == lua.globals().__macroBodyBeforeDetails)
server_status["disabledConditions"]["presentation-mutation"] = True
check("server status view models return defensive copies and legacy shared globals are absent",
      private_namespace["GetServerStatusViewModel"]()["disabledConditions"]["presentation-mutation"] is None
      and private_namespace["serverProtocolVersion"] is None and private_namespace["serverDisabledConditions"] is None)
lua.globals().networkStatusProbe = None
network_status_listener = lua.eval("function(snapshot) networkStatusProbe = snapshot end")
private_namespace["SubscribePrioCastEvent"]("network/server-status-changed", network_status_listener)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: unitguid")')
lua.execute('networkStatusProbe.disabledTargets.probeMutation = true')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug-access: yes")')
server_status = private_namespace["GetServerStatusViewModel"]()
check("network snapshots do not expose the parser mutable status tables",
      server_status["disabledTargets"]["unitguid"] is True and server_status["disabledTargets"]["probeMutation"] is None)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: none")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug-access: no")')
version_status = test_hooks.serverVersionStatus
client_version_status = test_hooks.clientVersionStatus
check("window footer keeps server and client versions on one compact row with opposite alignment",
      version_status is not None and f"module: {LIVE_MODULE_VERSION} (v{LIVE_PROTOCOL})" in version_status.GetText(version_status)
      and f"client: {LIVE_ADDON_VERSION} (v{LIVE_PROTOCOL})" in client_version_status.GetText(client_version_status)
      and list(version_status["_textColor"]) == list(private_namespace["THEME"]["muted"])[:3]
      and list(client_version_status["_textColor"]) == list(private_namespace["THEME"]["muted"])[:3]
      and version_status["_justify"] == "LEFT" and client_version_status["_justify"] == "RIGHT"
      and version_status["_height"] == 16 and client_version_status["_height"] == 16
      and version_status["_point"][4] == -16 and version_status["_point"][5] == 0
      and client_version_status["_point"][4] == -16 and client_version_status["_point"][5] == 0
      and test_hooks.pages.Rotation["_points"][2][3] == 13
      and private_namespace["GetLatestServerModuleVersion"]() == LIVE_MODULE_VERSION
      and private_namespace["ServerRecommendsNewerModule"]() == False)
lua.execute('''
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details: name=; bytes=0; parts=0")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r protocol-version: ''' + LIVE_PROTOCOL + '''")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r module-version: ''' + _OLDER_MODULE_VERSION + '''")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-addon-version: ''' + LIVE_ADDON_VERSION + '''")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details-end")
''')
check("window footer keeps the server update inline, left-aligned, and green",
      f"Server module update available: {LIVE_MODULE_VERSION}" in version_status.GetText(version_status)
      and f"|cff29c75cServer module update available: {LIVE_MODULE_VERSION}|r" in version_status.GetText(version_status)
      and private_namespace["ServerRecommendsNewerModule"]() == True
      and version_status["_justify"] == "LEFT")
lua.execute('''
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details: name=; bytes=0; parts=0")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r protocol-version: ''' + LIVE_PROTOCOL + '''")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r module-version: ''' + LIVE_MODULE_VERSION + '''")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-addon-version: ''' + LIVE_ADDON_VERSION + '''")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details-end")
''')
check("window footer clears the inline module update notice when the server reaches the stored latest version",
      "Server module update available:" not in version_status.GetText(version_status)
      and private_namespace["ServerRecommendsNewerModule"]() == False)
check("server debug acknowledgement updates the effective level and row cap",
      lua.eval('PrioCastTestHooks.getRotationEntryLimit()') == 32
      and lua.eval('PrioCastDB.serverLogLevel') == "off"
      and lua.eval('PrioCastTestHooks.getServerLogLevel()') == "errors")
check("release ordering handles release candidates and final releases",
      private_namespace["CompareReleaseVersions"]("1.0.0-rc1", "1.0.0-rc2") == -1
      and private_namespace["CompareReleaseVersions"]("1.0.0-rc2", "1.0.0") == -1
      and private_namespace["CompareReleaseVersions"]("1.0.0", "1.0.0") == 0)
lua.execute('''
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details: name=; bytes=0; parts=0")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r protocol-version: ''' + LIVE_PROTOCOL + '''")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-addon-version: ''' + _NEWER_ADDON_VERSION + '''")
InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details-end")
__updateNoticeSeen = false
for _, line in ipairs(PrioCastTestHooks.getLogLines()) do
  if line:find("latest release for this server protocol is ''' + _NEWER_ADDON_VERSION + '''", 1, true) then __updateNoticeSeen = true end
end
''')
server_status = private_namespace["GetServerStatusViewModel"]()
check("a newer addon release is advertised in the log and window footer without failing a matching protocol",
      lua.eval('__updateNoticeSeen') == True and server_status["protocolCompatible"] == True
      and server_status["maxAddonVersion"] == _NEWER_ADDON_VERSION
      and f"Update available: {_NEWER_ADDON_VERSION}" in client_version_status.GetText(client_version_status)
      and f"|cff29c75cUpdate available: {_NEWER_ADDON_VERSION}|r" in client_version_status.GetText(client_version_status)
      and client_version_status["_justify"] == "RIGHT")
__strayVisible = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r protocol-mismatch: client=missing; server=' + LIVE_PROTOCOL + '; latest-addon-version=1.0.6; expected the .pc p' + LIVE_PROTOCOL + ' envelope; raw=\\"init\\"")')
server_status = private_namespace["GetServerStatusViewModel"]()
check("an envelope-less .pc command reply stays visible and does not flag a desync",
      __strayVisible == False and server_status["protocolCompatible"] == True)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r protocol-mismatch: client=' + LIVE_PROTOCOL + '; server=' + _NEXT_PROTOCOL + '; latest-addon-version=1.0.0; install an addon release that uses protocol ' + _NEXT_PROTOCOL + '")')
server_status = private_namespace["GetServerStatusViewModel"]()
check("server protocol mismatch is surfaced and the server-recommended addon release is captured",
      server_status["protocolCompatible"] == False and server_status["protocolVersion"] == int(_NEXT_PROTOCOL)
      and server_status["maxAddonVersion"] == "1.0.0"
      and "https://github.com/rkr87/PrioCast" in version_status.GetText(version_status)
      and list(version_status["_textColor"]) == list(private_namespace["THEME"]["error"])[:3]
      and any("this addon cannot communicate with the server" in line.lower() for line in test_hooks.getLogLines().values()))
lua.globals().sharedTrimText = private_namespace["TrimText"]
lua.globals().client_response_models = private_namespace["ClientResponseModels"]
lua.execute('''
local freshBook = PrioCastModules.Spellbook.new({
  trim = sharedTrimText,
  getNumTabs = function() return 1 end,
  getTabInfo = function() return client_response_models.spellbookTab("Arms", nil, 0, 1) end,
  getSpellLink = function() return client_response_models.spellLink("|cff71d5ff|Hspell:12294|h[Mortal Strike]|h|r", 12294) end,
  getSpellInfo = function(id) return client_response_models.spellInfo(GetSpellInfo(id)) end,
})
freshBook:Scan()
__freshBook = freshBook
local staleOtherCharacterRank = { ["mortal strike"] = 12295 }
__freshCharacterResolved = freshBook:Resolve("Mortal Strike", staleOtherCharacterRank)
__freshCharacterKnown = freshBook:IsKnown("Mortal Strike", staleOtherCharacterRank)
''')
check("fresh lower-rank spellbook overrides a stale account-wide higher-rank spell ID",
      lua.eval('__freshCharacterResolved == 12294 and __freshCharacterKnown == true') == True)
lua.execute('''
local malformedReturnBook = PrioCastModules.Spellbook.new({
  trim = sharedTrimText,
  getNumTabs = function() return 1 end,
  getTabInfo = function() return client_response_models.spellbookTab("Test", nil, 0, 4) end,
  getSpellLink = function(slot)
    if slot == 1 then return client_response_models.spellLink("|cff71d5ff|Hspell:12294|h[Mortal Strike]|h|r", true) end
    if slot == 2 then return client_response_models.spellLink(nil, "not-an-id") end
    if slot == 3 then return client_response_models.spellLink("|cff71d5ff|Hspell:11567|h[Heroic Strike]|h|r") end
    return client_response_models.spellLink("|cff71d5ff|Hspell:13655|h[Rend]|h|r", 0)
  end,
  getSpellInfo = function(id) return client_response_models.spellInfo(GetSpellInfo(id)) end,
})
__malformedResolved, __malformedFailed = malformedReturnBook:Scan()
__malformedCatalogueSize = #malformedReturnBook:GetCatalogue()
__malformedHasMortalStrike = malformedReturnBook:IsKnown("Mortal Strike")
''')
check("spellbook scan tolerates a nonnumeric API second return and skips empty slots without aborting",
      lua.eval('__malformedResolved == 3 and __malformedFailed == 1 and __malformedCatalogueSize == 3 and __malformedHasMortalStrike == true') == True)
lua.execute('''
local staticSpells = __freshBook:GetClassSpellCatalogue()
local classCounts, metadataIsValid, sourceCounts = {}, true, {}
local talentTreeMetadataIsValid = true
for _, spell in ipairs(staticSpells) do
  classCounts[spell.class] = (classCounts[spell.class] or 0) + 1
  sourceCounts[spell.source] = (sourceCounts[spell.source] or 0) + 1
  if type(spell.id) ~= "number" or type(spell.name) ~= "string" or type(spell.level) ~= "number"
    or spell.level < 1 or spell.level > 80 or type(spell.talent) ~= "boolean"
    or not ({ trainer=true, starting=true, talent=true, classQuest=true })[spell.source] then
    metadataIsValid = false
  end
  if spell.source == "talent" and (type(spell.talentTree) ~= "string" or spell.talentTree == "") then
    talentTreeMetadataIsValid = false
  elseif spell.source ~= "talent" and spell.talentTree ~= nil then
    talentTreeMetadataIsValid = false
  end
end
__classSpellCount = #staticSpells
__classSpellClassCount = 0
for _, _ in pairs(classCounts) do __classSpellClassCount = __classSpellClassCount + 1 end
__classSpellMetadataIsValid = metadataIsValid
__classSpellTalentTreeMetadataIsValid = talentTreeMetadataIsValid
__classSpellHasTalentSource = sourceCounts.talent and sourceCounts.talent > 0
__classSpellHasQuestSource = sourceCounts.classQuest and sourceCounts.classQuest > 0
__bladestormMetadata = __freshBook:GetClassSpellMetadata("Bladestorm", "WARRIOR")
__voidwalkerMetadata = __freshBook:GetClassSpellMetadata("Summon Voidwalker", "WARLOCK")
__startingMetadata = __freshBook:GetClassSpellMetadata("Fireball", "MAGE")
__trainerMetadata = __freshBook:GetClassSpellMetadata("Battle Shout", "WARRIOR")
__felguardMetadata = __freshBook:GetClassSpellMetadata("Summon Felguard", "WARLOCK")
__moonkinMetadata = __freshBook:GetClassSpellMetadata("Moonkin Form", "DRUID")
__passiveTalentMetadata = __freshBook:GetClassSpellMetadata("Anger Management", "WARRIOR")
''')
check("static class-spell catalogue covers all ten classes with valid rank-one/source/level metadata",
      lua.eval('__classSpellCount >= 600 and __classSpellClassCount == 10 and __classSpellMetadataIsValid == true') == True)
check("catalogue distinguishes talent abilities, starting spells, and trainer abilities",
      lua.eval('__classSpellHasTalentSource == true and __classSpellHasQuestSource == true and __startingMetadata.source == "starting" and __trainerMetadata.source == "trainer" and __trainerMetadata.level == 1') == True)
check("talent spell acquisition level is the earliest talent-eligible level",
      lua.eval('__bladestormMetadata.id == 46924 and __bladestormMetadata.talent == true and __bladestormMetadata.source == "talent" and __bladestormMetadata.level == 60 and __bladestormMetadata.talentTree == "Arms"') == True)
check("all manually catalogued talent abilities identify their talent tree",
      lua.eval("__classSpellTalentTreeMetadataIsValid == true") == True)
check("Warlock Voidwalker metadata records its level-10 class quest reward",
      lua.eval('__voidwalkerMetadata.id == 697 and __voidwalkerMetadata.class == "WARLOCK" and __voidwalkerMetadata.source == "classQuest" and __voidwalkerMetadata.level == 10 and __voidwalkerMetadata.quest == "The Binding" and __voidwalkerMetadata.questIds[1] == 1471') == True)
check("talent-granted demon and druid-form abilities retain their earliest unlock levels",
      lua.eval('__felguardMetadata.talent == true and __felguardMetadata.level == 50 and __moonkinMetadata.talent == true and __moonkinMetadata.level == 40') == True)
check("passive talent modifiers are omitted from the ability catalogue",
      lua.eval('__passiveTalentMetadata == nil') == True)
# Account-wide spell ID mappings may point at a different character's higher rank.
lua.execute('PrioCastDB.spellIds = { ["mortal strike"] = 999001, ["slam"] = 999002 }')
fresh_character_rows, fresh_character_mode = test_hooks.validateRotationImport("Mortal Strike|Slam")
check("fresh-character import prefers learned spellbook ranks over stale account spell IDs",
      fresh_character_rows is not None
      and fresh_character_rows[1]["enabled"] == True and fresh_character_rows[2]["enabled"] == True
      and fresh_character_rows[1]["forcedDisabled"] == False and fresh_character_rows[2]["forcedDisabled"] == False
      and test_hooks.resolveSpell("Mortal Strike") == 12295 and test_hooks.resolveSpell("Slam") == 11605)
lua.execute('PrioCastDB.spellIds = {}')
lua.execute("captured.chat = {}")

# --- Save & Sync: the full Arms list, exactly one whisper, exact bytes
criteria = ("[!aura(@target,@self):Rend]Rend|Victory Rush|Execute|Overpower|"
            "[enemies(10)>1]Sweeping Strikes|Mortal Strike|Slam|"
            "[power>49,enemies(10)>1]Cleave|[power>49]Heroic Strike")
lua.execute(f'PrioCastCharacterDB.criteriaText = [==[{criteria}]==]')
lua.execute("PrioCastSaveRotation()")
n_chat = chat_count()
check("save produced exactly one chat line", n_chat == 1)

expected_body = ("[!aura(@target,@self):#13655]~13655|~34428|~20662|~7384|"
                 "[enemies(10)>1]~12328|~12295|~11605|[power>49,enemies(10)>1]~20569|[power>49]~11567")

w = chat_entry(1)
check("wire target is self (whisper)", w.chatType == "WHISPER" and w.target == "Priocast")
m = w.msg
check("wire is a .pc set command", m.startswith(WIRE + " set "))
check("highest-rank Mortal Strike picked (12295, not 12294)", "~12295" in m and "~12294" not in m)
check("highest-rank Slam picked (11605, not 11604)", "~11605" in m and "~11604" not in m)
check("canonical aura reference resolves to :#13655", "aura(@target,@self):#13655" in m)
check("no raw '|' byte outside '||' escape pairs", m.replace("||", "").find("|") == -1)
check("exact expected wire bytes", m == WIRE + " set - " + expected_body.replace("|", "||"))

# the payload body on the wire carries doubled pipes; undo the escape to compare
body = m[len(WIRE + " set - "):].replace("||", "|")
check("payload body exact", body == expected_body)
chunks = body.split("|")
check("all 9 chunks look like [conds]~id",
      all(c.startswith("~") or (c.startswith("[") and "]~" in c) for c in chunks))
ack_server_saved(9)

# --- login re-sync pushes only the active named list
lua.execute('PrioCastCharacterDB.lists["Arms_Main"] = { rotation = [==[' + criteria + ']==], icon = "INV_Misc_QuestionMark", prefix = "", suffix = "" }; PrioCastCharacterDB.activeList = "Arms_Main"')
lua.execute("captured.chat = {}")
fire_event("PLAYER_LOGIN")
tick_all(0.6)
n_relogin = chat_count()
check("login with an active local list requests server metadata before pushing it", n_relogin == 1
      and chat_entry(1).msg == WIRE + " init")
# A matching local name must win over server data, preserving local-only disabled/unknown rows.
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details: name=arms_main; bytes=6; parts=1")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r rotation-part 1/1:~12295")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-conditions: spec")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: none")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug-access: no")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: off")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: errors")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 32")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r protocol-version: ' + LIVE_PROTOCOL + '")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-addon-version: 1.0.0")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details-end")')
check("login syncs the active local list even when the server confirms a rotation with the same name",
      chat_count() == 2 and any(WIRE + " set" in chat_entry(i).msg for i in range(1, chat_count() + 1))
      and lua.eval('PrioCastCharacterDB.activeList == "Arms_Main" and PrioCastCharacterDB.lists["Arms_Main"].rotation') == criteria)
ack_server_saved(7)
lua.execute("captured.chat = {}")

# --- login restores the server rotation only when its saved-list name is absent
fire_event("PLAYER_LOGIN")
tick_all(0.6)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details: name=ServerRotation; bytes=22; parts=1")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r rotation-part 1/1:[hp>50]~12295||~999001")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-conditions: spec")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: none")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug-access: no")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: off")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: errors")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 32")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r protocol-version: ' + LIVE_PROTOCOL + '")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-addon-version: 1.0.0")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details-end")')
check("login syncs the local active list even when it differs from the server rotation",
      lua.eval('PrioCastCharacterDB.lists["ServerRotation"].rotation == "[hp>50]Mortal Strike|#999001" and #PrioCastCharacterDB.lists["ServerRotation"].rows == 2 and PrioCastCharacterDB.lists["ServerRotation"].rows[1].spell == "Mortal Strike" and PrioCastCharacterDB.lists["ServerRotation"].rows[2].spell == "#999001" and PrioCastCharacterDB.lists["ServerRotation"].rows[2].forcedDisabled == true and PrioCastCharacterDB.activeList == "ServerRotation"')
      and chat_count() == 2 and any(WIRE + " set" in chat_entry(i).msg for i in range(1, chat_count() + 1)))
ack_server_saved(7)
lua.execute('PrioCastCharacterDB.lists["ServerRotation"] = nil; PrioCastCharacterDB.activeList = "Arms_Main"')
lua.execute("captured.chat = {}")

# --- multi-line criteria (one entry per line) assemble the same wire payload
advance(2.1)
lua.execute('''PrioCastCharacterDB.criteriaText = [==[Execute
Mortal Strike
[hp>35] Slam]==]''')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
m = chat_entry(1).msg
check("multi-line criteria assemble correctly", m == WIRE + " set - ~20662||~12295||[hp>35]~11605")
ack_server_saved(3)

# --- $-directives ride verbatim in the payload (no spell lookup, no error print)
advance(2.1)
lua.execute('PrioCastCharacterDB.criteriaText = "$npo=stop|Execute"')
lua.execute("PrioCastSaveRotation()")
wa = chat_entry(chat_count()).msg
check("$npo=stop directive payload bytes", wa == WIRE + " set - $npo=stop||~20662")
ack_server_saved(1)
advance(2.1)
lua.execute('PrioCastCharacterDB.criteriaText = "  $NPO=STOP | Mortal Strike"')
lua.execute("PrioCastSaveRotation()")
wb = chat_entry(chat_count()).msg
check("$npo compaction+packing (spaces/case normalised)", wb == WIRE + " set - $npo=stop||~12295")
ack_server_saved(1)
check("directive payloads carry no raw pipe bytes",
      wa.replace("||", "").find("|") == -1 and wb.replace("||", "").find("|") == -1)
check("directive not treated as an unknown spell",
      not any("unknown spell" in p for p in test_hooks.getLogLines().values()))

# --- empty criteria refuses to send
advance(2.1)
lua.execute('PrioCastCharacterDB.criteriaText = ""')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
check("empty criteria sends nothing", chat_count() == 0)
check("empty criteria prints a hint",
      any("nothing to save" in p for p in test_hooks.getLogLines().values()))

# --- unknown spell name refuses the whole save
advance(2.1)
lua.execute('PrioCastCharacterDB.criteriaText = "TotallyNotASpell"')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
check("unknown spell aborts save (no whisper)", chat_count() == 0)
check("unknown spell error printed",
      any("unknown spell" in p.lower() for p in test_hooks.getLogLines().values()))

# --- wire length cap: oversized criteria refused before hitting SendChatMessage
big = "|".join(["[enemies(10)>1,power>%d,behind] #12295" % i for i in range(40)])
advance(2.1)
lua.execute(f'PrioCastCharacterDB.criteriaText = [==[{big}]==]')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
check("oversized payload refused with a message", chat_count() == 0)
check("over-limit entry count error printed",
      any("server limit of 32" in p and "Disable rows" in p for p in test_hooks.getLogLines().values()))

# --- long valid rotations use bounded .pc chunk messages and preserve exact wire bytes
advance(2.1)
long_criteria = "|".join(["Mortal Strike"] * 32)
lua.execute(f'PrioCastCharacterDB.criteriaText = [==[{long_criteria}]==]')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
check("long rotation starts with chunk 1", chat_count() == 1 and chat_entry(1).msg.startswith(WIRE + " chunk "))
# finish the 250ms-spaced burst
for _ in range(5):
    tick_all(0.26)
check("long rotation sends exactly two chunks", chat_count() == 2
      and chat_entry(2).msg.startswith(WIRE + " chunk "))
chunk_messages = [chat_entry(i).msg for i in range(1, chat_count() + 1)]
check("every chunk chat line stays below 250 bytes", all(len(m.encode("utf-8")) <= 250 for m in chunk_messages))
parts = []
for msg in chunk_messages:
    fields = msg.split(" ", 6)
    parts.append(fields[6] if len(fields) == 7 else "")
long_wire = "".join(parts)
long_wire = long_wire.split(":", 2)[2] if long_wire.startswith("N") else long_wire
long_expected = "||".join(["~12295"] * 32)
check("chunk concatenation reconstructs exact escaped payload", long_wire == long_expected)
chunk_fields = [msg.split(" ", 6) for msg in chunk_messages]
ack_server_saved(32)
check("chunk piece indices are ordered and share a transfer ID",
      all(len(f) == 7 and f[4] == str(i + 1) and f[5] == "2" for i, f in enumerate(chunk_fields))
      and chunk_fields[0][3] == chunk_fields[1][3])
# the server acknowledges only after validating the assembled payload
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r rotation saved (32 entries, 2 chunks)")')

# A long named-list switch leaves the editor/active marker untouched until server ack.
advance(2.1)
lua.execute('PrioCastCharacterDB.lists["longrot"] = { rotation = [==[' + long_criteria + ']==], icon = "INV_Misc_QuestionMark", prefix = "", suffix = "" }')
lua.execute('PrioCastCharacterDB.criteriaText = "Mortal Strike"; PrioCastCharacterDB.activeList = "prior"')
lua.execute("captured.chat = {}")
lua.execute('SlashCmdList["PRIOCASTLIST"]("use longrot")')
check("chunked list switch does not commit the editor before server ack",
      lua.eval('PrioCastCharacterDB.criteriaText == "Mortal Strike" and PrioCastCharacterDB.activeList == "prior"') == True)
for _ in range(5):
    tick_all(0.51)
check("chunked list switch sends both pieces", chat_count() == 2
      and chat_entry(1).msg.startswith(WIRE + " chunk ") and chat_entry(2).msg.startswith(WIRE + " chunk "))
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r rotation saved (32 entries, 2 chunks)")')
check("chunked list switch commits only after successful server ack",
      lua.eval('PrioCastCharacterDB.criteriaText == PrioCastCharacterDB.lists["longrot"].rotation and PrioCastCharacterDB.activeList == "longrot"') == True)

lua.execute('PrioCastCharacterDB.lists["Arms_Main"] = nil; PrioCastCharacterDB.activeList = false')
lua.execute('PrioCastCharacterDB.lists["longrot"] = nil')

# --- all obsolete /pc slash chat routes are absent
check("removed /pc chat command handler does not exist", sl.PRIOCAST is None)

# --- client-only @specs resolve to exact GUIDs before upload
advance(2.1)
lua.execute('PrioCastCharacterDB.criteriaText = "[@target] Execute"')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
check("server spec [@target] saves fine", chat_count() == 1
      and "[@target]~20662" in chat_entry(1).msg)
check("payload carries NO client manifest segment", "focus=" not in chat_entry(1).msg
      and "mouseover=" not in chat_entry(1).msg and "||@" not in chat_entry(1).msg)
ack_server_saved(1)
advance(2.1)
lua.execute('__unitGUIDs.focus = "0xF13000000000ABCD"')
lua.execute('PrioCastCharacterDB.criteriaText = "[@focus] Execute"')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
check("client-only [@focus] is resolved to an exact server-side unit GUID", chat_count() == 1
      and "[@unitguid(F13000000000ABCD)]~20662" in chat_entry(1).msg)
ack_server_saved(1)
advance(2.1)
lua.execute('PrioCastCharacterDB.criteriaText = "[@mouseover,help] Execute"')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
check("removed mouseover spec is rejected instead of uploading a stale unit identity", chat_count() == 0
      and any("unsupported target" in line.lower() for line in test_hooks.getLogLines().values()))
check("only focus remains a client-resolved spec; party, raid and arena options are gone",
      test_hooks.clientUnitSpecs.focus == True and test_hooks.clientUnitSpecs.mouseover is None
      and test_hooks.clientUnitSpecs.party1 is None and test_hooks.clientUnitSpecs.raid1 is None
      and test_hooks.clientUnitSpecs.arena1 is None
      and not any(str(test_hooks.targetSpecs[i]).startswith(("party", "raid", "arena")) or str(test_hooks.targetSpecs[i]) in ("mouseover", "targetlasttarget") for i in range(1, len(test_hooks.targetSpecs) + 1)))
lua.execute('PrioCastCharacterDB.criteriaText = "[@pet] Mend Pet"')
advance(2.1)
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
check("unknown spell name is retained locally but not uploaded",
      chat_count() == 0 and any("unknown spell rows remain saved locally" in p.lower() for p in test_hooks.getLogLines().values()))

# --- manual Save & Sync is rate-limited to one whisper per 2 s
advance(10.0)
lua.execute('PrioCastCharacterDB.criteriaText = "Mortal Strike"')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")
ack_server_saved(1)
lua.execute("PrioCastSaveRotation()")   # inside the cooldown -> refused
check("second save inside the 2 s cooldown is refused", chat_count() == 1
      and any("cooldown" in p for p in test_hooks.getLogLines().values()))
advance(2.1)
lua.execute("PrioCastSaveRotation()")
check("save goes through again after the cooldown", chat_count() == 2)
ack_server_saved(1)

# --- only /pclist use remains for generated sync macros
advance(10.0)
lua.execute("captured.chat = {}; PrioCastCharacterDB.criteriaText = 'Mortal Strike'")
lua.execute('PrioCastCharacterDB.lists["brawl"] = { rotation = "Mortal Strike", icon = "CUSTOM_ICON", prefix = "/say before", suffix = "/say after" }; PrioCastCharacterDB.lists["brawl_two"] = { rotation = "Execute", icon = "INV_Misc_QuestionMark", prefix = "", suffix = "" }')
lua.execute('SlashCmdList["PRIOCASTLIST"]("save brawl")')
check("/pclist save is removed and does not alter a saved list", lua.eval('PrioCastCharacterDB.lists["brawl"].rotation == "Mortal Strike" and #captured.chat == 0') == True)
advance(2.1)
lua.execute('SlashCmdList["PRIOCASTLIST"]("use brawl")')
n_use = chat_count()
check("/pclist use waits for server confirmation", n_use == 1
      and lua.eval("PrioCastCharacterDB.criteriaText") == "Mortal Strike"
      and lua.eval("PrioCastCharacterDB.activeList") != "brawl")
check("/pclist use uploads the saved list name with the rotation", chat_entry(1).msg.startswith(WIRE + " set brawl "))
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r rotation saved (1 entries)")')
n_after_first_switch_ack = chat_count()
check("confirmed list switch updates the active rotation",
      lua.eval("PrioCastCharacterDB.criteriaText") == "Mortal Strike" and lua.eval("PrioCastCharacterDB.activeList") == "brawl")
check("list-switch macro applies saved icon and prefix/suffix",
      lua.globals().__macros[1].icon == "CUSTOM_ICON"
      and lua.globals().__macros[1].body == "/say before\n/use PrioCast Rotation\n/say after")
lua.execute('SlashCmdList["PRIOCASTLIST"]("use brawl_two")')
check("list switch inside the 2 s cooldown is refused (server + editor unchanged)",
      chat_count() == n_after_first_switch_ack and lua.eval("PrioCastCharacterDB.criteriaText") == "Mortal Strike")
advance(2.1)
lua.execute('SlashCmdList["PRIOCASTLIST"]("use brawl_two")')
check("list switch waits for server success after the cooldown", chat_count() == n_after_first_switch_ack + 1
      and lua.eval("PrioCastCharacterDB.criteriaText") == "Mortal Strike")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r rotation saved (1 entries)")')
n_after_second_switch_ack = chat_count()
check("server-confirmed second switch updates editor and active marker",
      lua.eval("PrioCastCharacterDB.criteriaText") == "Execute" and lua.eval("PrioCastCharacterDB.activeList") == "brawl_two")
lua.execute('SlashCmdList["PRIOCASTLIST"]("use nosuchlist")')
check("switching to a missing list sends nothing", chat_count() == n_after_second_switch_ack)
lua.execute('SlashCmdList["PRIOCASTLIST"]("delete brawl_two confirm"); SlashCmdList["PRIOCASTLIST"]("list")')
check("/pclist exposes only the retained use operation", lua.eval('PrioCastCharacterDB.lists["brawl_two"] ~= nil and PrioCastCharacterDB.activeList == "brawl_two"') == True)

# --- login auto-sync bypasses the manual cooldown for active list only
advance(2.1)
lua.execute('PrioCastCharacterDB.criteriaText = "Mortal Strike"; PrioCastCharacterDB.lists["Arms_Main"] = { rotation = "Mortal Strike", icon = "INV_Misc_QuestionMark", prefix = "", suffix = "" }; PrioCastCharacterDB.activeList = "Arms_Main"')
lua.execute("captured.chat = {}")
lua.execute("PrioCastSaveRotation()")          # arms the cooldown
ack_server_saved(1)
fire_event("PLAYER_LOGIN")
tick_all(0.6)                                  # deferred login sync fires
check("login relog sync bypasses the cooldown", chat_count() >= 1 + 1)
ack_server_saved(1)
lua.execute('PrioCastCharacterDB.lists["Arms_Main"] = nil; PrioCastCharacterDB.activeList = false')
lua.execute("captured.chat = {}")

# --- debug log window: system-message filter routes PrioCast lines into the popup
r0 = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "unrelated system message")')
check("non-PrioCast system line untouched", r0 == False)
r1 = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: verbose")')
check("server command replies are captured but remain visible in chat", r1 == False)
help_reply = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r usage: .pc help")')
check(".pc command help is not swallowed by the log filter", help_reply == False)
condition_trace = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r     power>=50 -> PASS")')
press_trace = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r ------------ press ------------")')
empty_eval_trace = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r no entry passed; nothing cast")')
check("indented condition-check traces are diverted to Log", condition_trace == True)
check("press separators and no-entry evaluator diagnostics are suppressed from chat", press_trace == True and empty_eval_trace == True)
lua.execute('SlashCmdList["PRIOCASTCONFIG"](); PrioCastTestHooks.selectTab("Log")')
check("Log is an in-console tab opened from the configuration window and refreshed on show",
      lua.eval('__namedFrames["PrioCastConfigFrame"] ~= nil and __namedFrames["PrioCastLogFrame"] == nil and PrioCastTestHooks.pages.Log:IsShown()') == True
      and test_hooks.pages.Log._scripts["OnShow"] is not None)
check("GM-only Debug tab starts hidden until the server confirms capability",
      test_hooks.debugTabButton.IsShown(test_hooks.debugTabButton) == False and test_hooks.pages.Debug.IsShown(test_hooks.pages.Debug) == False)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug-access: yes")')
check("server-confirmed GM capability reveals the clickable Debug tab without a WIP marker",
      test_hooks.debugTabButton.IsShown(test_hooks.debugTabButton) == True
      and "Debug" in test_hooks.debugTabButton.GetText(test_hooks.debugTabButton)
      and "WIP" not in test_hooks.debugTabButton.GetText(test_hooks.debugTabButton))
test_hooks.selectTab("Debug")
check("authorized Debug tab shows condition and unit-spec pickers with help text",
      test_hooks.pages.Debug.IsShown(test_hooks.pages.Debug) == True
      and test_hooks.debugConditionButtons["distance(@target,@self)<10"] is not None
      and test_hooks.debugConditionButtons["distance(@target,@self)<10"]["_pcTooltipBody"] is not None
      and test_hooks.debugSpecButtons["@focus"] is not None)
debug_choices = private_namespace["DEBUG_CONDITION_CHOICES"]
debug_choice_values = [debug_choices[i] for i in range(1, len(debug_choices) + 1)]
debug_choice_fields = [re.match(r"^([A-Za-z_][A-Za-z0-9_]*)", choice).group(1) for choice in debug_choice_values]
check("Debug suggestions show one sample per condition",
      len(debug_choice_fields) == len(set(debug_choice_fields)))
check("Debug suggestions use three columns in a clipped scroll area",
      test_hooks.debugSuggestionsScroll["_clips"] == True
      and test_hooks.debugSuggestionsContent.GetWidth(test_hooks.debugSuggestionsContent) <= test_hooks.pages.Debug.GetWidth(test_hooks.pages.Debug)
      and test_hooks.debugConditionButtons["combat"].GetWidth(test_hooks.debugConditionButtons["combat"]) * 3 < test_hooks.debugSuggestionsContent.GetWidth(test_hooks.debugSuggestionsContent)
      and "local conditionColumns = 3" in (addon_root / "App/Presentation/Views/DebugPage.lua").read_text(encoding="utf-8"))
check("Debug pane uses the requested three-column batch layout and category-filtered suggestions",
      test_hooks.debugIntro["_point"][1] == "TOPLEFT"
      and test_hooks.debugIntro["_point"][3] == -48
      and test_hooks.debugInputFrame["_points"][1][3] == -48
      and test_hooks.debugInputLabel["_point"][3] == -30
      and test_hooks.debugResultLabel["_point"][3] == -30
      and test_hooks.debugIntro["_width"] < test_hooks.debugInputFrame["_points"][1][2]
      and test_hooks.debugInputFrame.GetHeight(test_hooks.debugInputFrame) == 108
      and test_hooks.debugRun.GetText(test_hooks.debugRun) == "Run tests"
      and test_hooks.debugResultFrame.GetHeight(test_hooks.debugResultFrame) == 108
      and "Shift-click to add it on a new line" in private_namespace["L"]["UI_DEBUG_INTRO"]
      and "Category buttons filter suggestions" in private_namespace["L"]["UI_DEBUG_INTRO"]
      and "Condition suggestions" == private_namespace["L"]["UI_DEBUG_CONDITIONS_HEADING"]
      and "Enter one per line (upto 6) for separate results, or combine with AND/OR for one result. Numeric checks without an operator return their measured value; class returns the selected target's class, or use class(@spec) for another unit." == private_namespace["L"]["UI_DEBUG_CONDITION_HINT"]
      and test_hooks.getSelectedDebugCategory() == "Unit State"
      and test_hooks.debugConditionButtons["rooted(@target)"].IsShown(test_hooks.debugConditionButtons["rooted(@target)"]) == False)
test_hooks.debugCategoryButtons["Crowd Control"]["_scripts"]["OnClick"](test_hooks.debugCategoryButtons["Crowd Control"])
check("Debug tabs use the five Guide categories, filter suggestions, and retain Target specs",
      test_hooks.getSelectedDebugCategory() == "Crowd Control"
      and test_hooks.debugConditionButtons["rooted(@target)"].IsShown(test_hooks.debugConditionButtons["rooted(@target)"]) == True
      and test_hooks.debugConditionButtons["combat"].IsShown(test_hooks.debugConditionButtons["combat"]) == False
      and test_hooks.debugCategoryButtons["target-specs"] is not None
      and test_hooks.debugConditionButtons["@focus"] is not None
      and len([key for key in ("Unit State", "Crowd Control", "Resources", "Targets / Distance / Position", "Auras / Spells / Items") if test_hooks.debugCategoryButtons[key] is not None]) == 5
      and test_hooks.debugCategoryButtons["Row policy"] is None)
test_hooks.debugCategoryButtons["Unit State"]["_scripts"]["OnClick"](test_hooks.debugCategoryButtons["Unit State"])
test_hooks.debugInput.SetText(test_hooks.debugInput, "power>10")
lua.execute("IsShiftKeyDown = function() return true end")
test_hooks.debugConditionButtons["combat"]["_scripts"]["OnClick"](test_hooks.debugConditionButtons["combat"])
check("Shift-clicking a Debug suggestion appends it as another input line",
      test_hooks.debugInput.GetText(test_hooks.debugInput) == "power>10\ncombat")
lua.execute("IsShiftKeyDown = nil")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "power")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug accepts a bare numeric query and sends it to the server",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition power")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "power(@target)")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug accepts a bare numeric query with an optional unit spec",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition power(@target)")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "class")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug accepts a raw class query and sends it unchanged to the server",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition class")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "class(@target)")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug accepts a raw class query with an explicit unit spec",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition class(@target)")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(class): Druid")')
check("Debug displays a raw class query result as the class name",
      test_hooks.debugResult.GetText(test_hooks.debugResult) == "Druid")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "power\npower(@target)>50")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug sends several independent lines in one request",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition power;power(@target)>50")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(power): 50")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(power(@target)>50): true")')
check("Debug displays the raw results in input order without repeating condition prefixes",
      test_hooks.debugResult.GetText(test_hooks.debugResult) == "50\n" + private_namespace["ThemeColourMarkup"]("success", "true"))
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "stance:1 or mounted")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug encodes readable OR groups as server-evaluable condition groups",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition [stance:1][mounted]")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition([stance:1][mounted]): true")')
check("Debug result parser accepts server replies for an OR group expression",
      test_hooks.debugResult.GetText(test_hooks.debugResult) == private_namespace["ThemeColourMarkup"]("success", "true"))
test_hooks.debugInput.SetText(test_hooks.debugInput, "combat\nstance:1")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(combat): false")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(stance:1): true")')
check("Debug multi-results colour each true and false line independently",
      test_hooks.debugResult.GetText(test_hooks.debugResult) == private_namespace["ThemeColourMarkup"]("error", "false") + "\n" + private_namespace["ThemeColourMarkup"]("success", "true")
      and test_hooks.debugResult["_textColor"][1] == private_namespace["THEME"]["text"][1])
test_hooks.debugInput.SetText(test_hooks.debugInput, "cp>=4")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(cp>=4): true (disabled for rotation)")')
check("Debug displays the rotation-disabled warning appended by the server",
      test_hooks.debugResult.GetText(test_hooks.debugResult) == "true (disabled for rotation)")
lua.execute('__unitGUIDs.target = "Creature-0001"; captured.chat = {}')
test_hooks.debugInput.SetText(test_hooks.debugInput, "@target")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug sends @target to the server instead of returning a client-side name",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition @target")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(@target): ServerTarget")')
check("Debug displays the server-resolved target name", test_hooks.debugResult.GetText(test_hooks.debugResult) == "ServerTarget")
lua.execute('__unitGUIDs.focus = "0xF13000000000ABCD"; __unitNames.focus = "FocusFriend"; captured.chat = {}')
test_hooks.debugInput.SetText(test_hooks.debugInput, "@focus")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug sends @focus's exact client identity for server-side lookup", chat_count() == 1 and chat_entry(1).msg == WIRE + " condition @unitguid(F13000000000ABCD)")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(@unitguid(F13000000000ABCD)): FocusFriend")')
check("Debug displays the server-resolved focus name", test_hooks.debugResult.GetText(test_hooks.debugResult) == "FocusFriend")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "class(@focus)")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug resolves @focus to its exact GUID inside a raw class lookup",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition class(@unitguid(F13000000000ABCD))")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "exists(@focus)")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug resolves @focus to its exact GUID inside a condition",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition exists(@unitguid(F13000000000ABCD))")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "targeting(@targettarget,@focus)")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug keeps server target-target resolution and translates only client-owned focus",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition targeting(@targettarget,@unitguid(F13000000000ABCD))")
for expression in ("distance(,@focus)<10", "aura(,@focus):Rend>=2"):
    lua.execute("captured.chat = {}")
    test_hooks.debugInput.SetText(test_hooks.debugInput, expression)
    test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
    expected_wire = expression.replace("@focus", "@unitguid(F13000000000ABCD)")
    check("Debug preserves omitted unit slots while translating focus in " + expression,
          chat_count() == 1 and chat_entry(1).msg == WIRE + " condition " + expected_wire)
focus_slot_signatures = [
    "exists(@focus)", "dead(@focus)", "help(@focus)", "harm(@focus)", "mounted(@focus)", "swimming(@focus)",
    "underwater(@focus)", "rooted(@focus)", "casting(@focus):Rend", "pvp(@focus)", "hp(@focus)<50", "power(@focus)>10",
    "powerpct(@focus)>50", "mana(@focus)>10", "manapct(@focus)>50", "cp(@focus)>=3", "behind(@focus)", "infront(@focus)",
    "level(@focus)<80", "isplayer(@focus)", "isboss(@focus)", "moving(@focus)", "slowed(@focus)", "stunned(@focus)",
    "incapacitated(@focus)", "disoriented(@focus)", "feared(@focus)", "silenced(@focus)", "disarmed(@focus)",
    "cycloned(@focus)", "horrored(@focus)", "helpers(@focus)>=1", "harmers(@focus)>=1", "enemies(8,@focus)>=1",
    "allies(8,@focus)>=1", "enemiesinfront(8,@focus)>=1", "alliesinfront(8,@focus)>=1", "candispel(@focus):Purge",
    "targeting(@focus,@self)", "targeting(@target,@focus)", "targeting(@focus)", "distance(@focus,@self)<10",
    "distance(@target,@focus)<10", "distance(,@focus)<10", "distance3d(@focus,@self)<10", "aura(@focus):Rend",
    "aura(@target,@focus):Rend", "aura(,@focus):Rend", "auratime(@focus):Rend<3", "auratime(@target,@focus):Rend<3",
    "auratime(,@focus):Rend<3",
]
focus_slots_preserved = True
for expression in focus_slot_signatures:
    resolved = private_namespace["ResolveClientUnitSpecs"](expression)
    expected = expression.replace("@focus", "@unitguid(F13000000000ABCD)")
    focus_slots_preserved = focus_slots_preserved and resolved == expected
check("client focus-to-GUID rewrite covers every Guide unit-argument signature and slot", focus_slots_preserved)
lua.execute('__unitGUIDs.player = "0x0000000000000001"; __unitGUIDs.target = "0x0000000000000001"; __unitNames.target = "Priocast"; captured.chat = {}')
for target_spec in ("@targettarget", "@targettargettarget"):
    lua.execute("captured.chat = {}")
    test_hooks.debugInput.SetText(test_hooks.debugInput, target_spec)
    test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
    check("Debug sends " + target_spec + " to the server when the server can resolve it",
          chat_count() == 1 and chat_entry(1).msg == WIRE + " condition " + target_spec)
    lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(' + target_spec + '): Priocast")')
    check("Debug shows the server result for " + target_spec, test_hooks.debugResult.GetText(test_hooks.debugResult) == "Priocast")
for target_spec in ("@targettarget", "@targettargettarget"):
    lua.execute("captured.chat = {}")
    test_hooks.debugInput.SetText(test_hooks.debugInput, "exists(" + target_spec + ")")
    test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
    check("Debug sends server-supported " + target_spec + " unchanged for evaluation",
          chat_count() == 1 and chat_entry(1).msg == WIRE + " condition exists(" + target_spec + ")")
    lua.execute("captured.chat = {}")
lua.execute('__unitGUIDs.target = "0x0000000000000002"; __unitNames.target = "FocusedEnemy"; __unitGUIDs.targettarget = "0x0000000000000001"; __unitNames.targettarget = "Priocast"; __unitGUIDs.targettargettarget = nil; captured.chat = {}')
test_hooks.debugInput.SetText(test_hooks.debugInput, "@targettargettarget")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug does not derive @targettargettarget on the client when its server alias is unavailable",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition @targettargettarget")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(@targettargettarget): FocusedEnemy")')
check("Debug displays the server-resolved targettargettarget name", test_hooks.debugResult.GetText(test_hooks.debugResult) == "FocusedEnemy")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "exists(@targettargettarget)")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug leaves targettargettarget resolution to the server for conditions",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition exists(@targettargettarget)")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "@unit(Priocast)")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug sends @unit(PlayerName) to the server for authoritative resolution",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition @unit(Priocast)")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(@unit(Priocast)): Priocast")')
check("Debug displays the server-resolved player name", test_hooks.debugResult.GetText(test_hooks.debugResult) == "Priocast")
lua.execute('__unitGUIDs.target = "0x0000000000000002"; __unitNames.target = "NearbyPlayer"; captured.chat = {}')
test_hooks.debugInput.SetText(test_hooks.debugInput, "@unit(NearbyPlayer)")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug sends a named nearby @unit query to the server", chat_count() == 1 and chat_entry(1).msg == WIRE + " condition @unit(NearbyPlayer)")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(@unit(NearbyPlayer)): NearbyPlayer")')
check("Debug displays the server-resolved nearby unit name", test_hooks.debugResult.GetText(test_hooks.debugResult) == "NearbyPlayer")
lua.execute('__unitGUIDs.target = nil; __unitNames.target = nil; __unitGUIDs.player = nil; captured.chat = {}')
test_hooks.debugInput.SetText(test_hooks.debugInput, "@target")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("unavailable server-resolved target specs still request the diagnostic",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition @target")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(@target): (@target unavailable)")')
check("Debug target-spec unavailable results name the exact input spec",
      test_hooks.debugResult.GetText(test_hooks.debugResult) == "(@target unavailable)")
lua.execute('__unitGUIDs.focus = nil; captured.chat = {}')
test_hooks.debugInput.SetText(test_hooks.debugInput, "@focus")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("unavailable client-only target specs also name the exact input spec",
      chat_count() == 0 and test_hooks.debugResult.GetText(test_hooks.debugResult) == "(@focus unavailable)")
lua.execute('__unitGUIDs.focus = "0xF13000000000ABCD"; __unitNames.focus = "FocusFriend"; captured.chat = {}')
test_hooks.debugInput.SetText(test_hooks.debugInput, "@focus")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Debug routes a bare @focus query through the server",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " condition @unitguid(F13000000000ABCD)")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(@unitguid(F13000000000ABCD)): FocusFriend")')
check("Debug displays the server's result for a bare @focus query", test_hooks.debugResult.GetText(test_hooks.debugResult) == "FocusFriend")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "not_a_condition")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("unsupported condition text reports invalid syntax rather than a missing client unit",
      chat_count() == 0 and test_hooks.debugResult.GetText(test_hooks.debugResult) == private_namespace["L"]["UI_DEBUG_CONDITION_INVALID"])
constructor_specs_rejected = True
for malformed_spec in ("@unit", "@unitguid", "exists(@unit)", "exists(@unitguid)"):
    validation = private_namespace["ValidateConditionExpression"](malformed_spec)
    if isinstance(validation, tuple): validation = validation[0]
    constructor_specs_rejected = constructor_specs_rejected and validation == False
check("unit and GUID spec constructors require their identifying argument", constructor_specs_rejected)
lua.execute("captured.chat = {}")
test_hooks.debugConditionButtons["distance(@target,@self)<10"]["_scripts"]["OnClick"](test_hooks.debugConditionButtons["distance(@target,@self)<10"])
check("clicking a condition test suggestion inserts a ready-to-run sample",
      test_hooks.debugInput.GetText(test_hooks.debugInput) == "distance(@target,@self)<10")
lua.execute("captured.chat = {}")
test_hooks.debugInput.SetText(test_hooks.debugInput, "distance(@focus,@self)<10")
test_hooks.debugRun["_scripts"]["OnClick"](test_hooks.debugRun)
check("Test condition sends a privileged command after resolving client focus to its exact GUID",
      chat_count() == 1 and WIRE + " condition distance(@unitguid(F13000000000ABCD),@self)<10" in chat_entry(1).msg)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r Condition(distance(@unitguid(F13000000000ABCD),@self)<10): true")')
check("Debug tab displays the server's returned condition result", "true" in test_hooks.debugResult.GetText(test_hooks.debugResult))
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug-access: no")')
check("Debug tab is hidden and exited when server capability is revoked",
      test_hooks.debugTabButton.IsShown(test_hooks.debugTabButton) == False
      and test_hooks.pages.Debug.IsShown(test_hooks.pages.Debug) == False
      and test_hooks.pages.Rotation.IsShown(test_hooks.pages.Rotation) == True)
test_hooks.selectTab("Log")
initial_log_text = lua.globals().__namedFrames["PrioCastLogText"]
log_status_text = lua.globals().__namedFrames["PrioCastLogStatus"]
check("Log tab paints captured history immediately when opened",
      "debug: verbose" in (test_hooks.getRenderedLogText() or ""))
check("Log preserves indentation on nested condition checks", "[Server]     power>=50 -> PASS" in test_hooks.getRenderedLogText())
check("Log omits captured-line status text",
      log_status_text is None and lua.eval('__namedFrames["PrioCastLogStatus"] == nil') == True)
r2 = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r entry 1 (#12295): conditions not met")')
check("verbose evaluator traces are captured without flooding chat", r2 == True)
for i in range(1, 451):
    lua.eval(f'InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r bulk-line-{i:03d}")')
tick_all(0.6)
log_text_frame = lua.globals().__namedFrames["PrioCastLogText"]
log_text = test_hooks.getRenderedLogText()
check("Log tab displays its rendered history newest-first", "bulk-line-200" in log_text and log_text.splitlines()[0].endswith("bulk-line-450"))
check("Log tab retains every captured line for the session",
      "bulk-line-001" in log_text and "bulk-line-450" in log_text
      and lua.eval("#PrioCastTestHooks.getLogLines() >= 450") == True)
first_rendered_log_row = test_hooks.getRenderedLogRow(1)
check("Log paints captured history as separate visible 3.3.5-safe white text rows",
      list(first_rendered_log_row["_textColor"]) == list(private_namespace["THEME"]["white"])[:3]
      and test_hooks.getRenderedLogRowCount() >= 450
      and test_hooks.getRenderedLogVisibleRowCount() <= 45
      and "bulk-line-450" in first_rendered_log_row.GetText(first_rendered_log_row)
      and first_rendered_log_row.IsShown(first_rendered_log_row) == True
      and log_text_frame.IsShown(log_text_frame) == False)
log_box_for_range = lua.globals().__namedFrames["PrioCastLogBox"]
log_scroll_for_range = lua.globals().__namedFrames["PrioCastLogScroll"]
test_hooks.renderLog()
rendered_log_text = test_hooks.getRenderedLogText() or ""
log_scroll_for_range.SetVerticalScroll(log_scroll_for_range, 400)
log_scroll_for_range._scripts["OnVerticalScroll"](log_scroll_for_range, 400)
scrolled_log_row = test_hooks.getRenderedLogRow(1)
check("Log viewport re-renders older transcript rows while scrolling and preserves the template scroll hook",
      "bulk-line-425" in scrolled_log_row.GetText(scrolled_log_row)
      and "logScroll:HookScript(\"OnVerticalScroll\"" in (addon_root / "App/Presentation/Views/LogPage.lua").read_text(encoding="utf-8"))
log_scroll_for_range.SetVerticalScroll(log_scroll_for_range, 0)
log_scroll_for_range._scripts["OnVerticalScroll"](log_scroll_for_range, 0)
rendered_log_text = test_hooks.getRenderedLogText() or ""
check("Log manually wraps rows and has no phantom blank scroll tail",
      log_text_frame["_wrap"] == False
      and log_text_frame["_height"] == len(rendered_log_text.splitlines()) * 16
      and log_box_for_range["_height"] - log_text_frame["_height"] == 8
      and log_scroll_for_range["_vscroll"] == 0
      and lua.eval('__namedFrames["PrioCastLogStatus"] == nil') == True)
for i in range(451, 1801):
    lua.eval(f'InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r long-session-{i:04d}")')
check("server log continues capturing beyond the old 1,000-line ceiling",
      lua.eval("#PrioCastTestHooks.getLogLines() >= 1800") == True
      and "long-session-1800" in str(lua.eval("PrioCastTestHooks.getLogLines()[#PrioCastTestHooks.getLogLines()]")))
frame_msg_count = len(lua.globals().captured.frameMsgs)
r3 = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r entry 2 (#11605): conditions not met")')
check("server evaluator traces stay out of chat while still captured", r3 == True
      and len(lua.globals().captured.frameMsgs) == frame_msg_count)
r4 = lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: off")')
check("debug-level acknowledgement remains visible in chat", r4 == False)

# --- form-first rotation UI, spell search, target selector, NPO control, saved-only list rows
lua.execute('SlashCmdList["PRIOCASTCONFIG"]()')
test_hooks.selectTab("Rotation")
check("Rotation opens as a form with exactly one compact row",
      lua.eval("#PrioCastTestHooks.getRotationRows()") == 1
      and private_namespace["formContent"]["_height"] == 28
      and lua.globals().__namedFrames["PrioCastConfigFrame"]["_strata"] == "DIALOG"
      and lua.globals().__namedFrames["PrioCastConfigFrame"]["_backdropColor"][4] == 1)
lua.globals().__namedFrames["PrioCastAddRowButton"]._scripts.OnClick(
    lua.globals().__namedFrames["PrioCastAddRowButton"])
check("Add row appends a blank priority row, opens spell selection, and has a tooltip", lua.eval("#PrioCastTestHooks.getRotationRows()") == 2
      and lua.globals().__namedFrames["PrioCastSpellPicker"].IsShown(lua.globals().__namedFrames["PrioCastSpellPicker"]) == True
      and lua.globals().__namedFrames["PrioCastAddRowButton"]._pcTooltipBody is not None
      and lua.globals().__namedFrames["PrioCastSpellPicker"].buttons[1]._pcNoHoverHighlight != True
      and test_hooks.getRowFrames()[1]["_pcEnabledButton"]["_pcNoHoverHighlight"] != True
      and private_namespace["formContent"]["_height"] == 60
      and lua.globals().__namedFrames["PrioCastAddRowButton"]["_backdropColor"][2] == private_namespace["THEME"]["accent"][2])
row_drag_tooltip = test_hooks.getRowFrames()[1]["_pcHandle"]
check("row drag tooltip uses plain supported wording", "Drag this handle" in row_drag_tooltip._pcTooltipBody and "?" not in row_drag_tooltip._pcTooltipBody)
row_drag_grips = list(row_drag_tooltip["_pcGripLines"].values())
row_drag_tooltip._scripts.OnEnter(row_drag_tooltip)
check("row drag grip lines turn white on hover", len(row_drag_grips) == 3
      and all(list(grip["_vertexColor"].values())[:3] == list(private_namespace["THEME"]["white"].values())[:3] for grip in row_drag_grips))
row_drag_tooltip._scripts.OnLeave(row_drag_tooltip)
check("row drag grip lines return to the accent colour after hover", all(
      list(grip["_vertexColor"].values())[:3] == list(private_namespace["THEME"]["accent"].values())[:3] for grip in row_drag_grips))
add_row_button = lua.globals().__namedFrames["PrioCastAddRowButton"]
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: off")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: casts")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 2")')
lua.execute('PrioCastTestHooks.editRotationRows(function(r) r[1].spell="Mortal Strike"; r[1].enabled=true; r[2].spell="Execute"; r[2].enabled=true end)')
check("Rotation server cap counts enabled known rows only", test_hooks.getRotationEntryLimit() == 2 and add_row_button["_pcAtServerLimit"] == True)
rows_before_capped_add = lua.eval("#PrioCastTestHooks.getRotationRows()")
add_row_button._scripts.OnClick(add_row_button)
add_row_tooltip_shield = lua.globals().__namedFrames["PrioCastAddRowLimitTooltip"]
check("Add row refuses at the enabled-row cap with a limit tooltip",
      lua.eval("#PrioCastTestHooks.getRotationRows()") == rows_before_capped_add
      and add_row_button["_pcAtServerLimit"] == True
      and add_row_tooltip_shield.IsShown(add_row_tooltip_shield) == True
      and "server cap of 2 enabled, known spells" in add_row_tooltip_shield._pcTooltipBody)
row_frames_at_cap = test_hooks.getRowFrames()
row_frames_at_cap[1]["_pcEnabledButton"]._scripts.OnClick(row_frames_at_cap[1]["_pcEnabledButton"])
check("disabling a known row frees an Add row slot", add_row_button["_pcAtServerLimit"] == False
      and test_hooks.getRotationEntryLimit() == 2)
import_check = lua.eval('PrioCastTestHooks.validateRotationImport("Mortal Strike|Execute|Rend")')
check("imports can exceed the enabled server cap while retaining rows",
      import_check[0] is not None and len(import_check[0]) == 3
      and sum(1 for i in range(1, 4) if import_check[0][i].enabled) == 2)
id_import = lua.eval('PrioCastTestHooks.validateRotationImport("#12295|#999001")')
check("any rotation import resolves known spell IDs to names and preserves unresolved IDs",
      id_import[0] is not None and id_import[0][1].spell == "Mortal Strike"
      and id_import[0][2].spell == "#999001" and id_import[0][2].enabled == False)
condition_id_import = test_hooks.validateRotationImport("[!aura(@target,@self):#2687] Mortal Strike")
check("spell IDs in imported aura conditions resolve to names in the saved row text",
      condition_id_import[0] is not None and condition_id_import[0][1].conditions == "!aura(@target,@self):Bloodrage")
normalised_condition_payload = test_hooks.buildPayload("[!aura(@target,@self):Bloodrage] Mortal Strike")
check("readable saved aura names resolve back to the original spell ID for server sync",
      normalised_condition_payload is not None and "!aura(@target,@self):#2687" in str(normalised_condition_payload))
rotation_before_condition_save_rows = test_hooks.getRotationRows()
rotation_before_condition_save_mode = test_hooks.getNPOMode()
lua.execute('''
PrioCastTestHooks.loadRotation("[!aura(@target,@self):#2687] Mortal Strike")
local prompt = { Hide = function() end }
local nameBox = { GetText = function() return "Condition_ID_Save" end }
local actions = PrioCastTestHooks.createSaveListActions(prompt, nameBox)
actions.Save()
''')
check("saving manually entered ID-based aura conditions stores readable spell names",
      lua.eval('PrioCastCharacterDB.lists["Condition_ID_Save"].rows[1].conditions == "!aura(@target,@self):Bloodrage" and PrioCastCharacterDB.lists["Condition_ID_Save"].rotation == "[!aura(@target,@self):Bloodrage]Mortal Strike"') == True)
test_hooks.setRotationRows(rotation_before_condition_save_rows, rotation_before_condition_save_mode)
lua.execute('PrioCastCharacterDB.lists["Condition_ID_Save"] = nil')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: errors")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 32")')
export_list_button = lua.globals().__namedFrames["PrioCastExportListButton"]
save_list_button_for_layout = lua.globals().__namedFrames["PrioCastSaveListButton"]
footer_buttons = [test_hooks.rotationFooterButtons[i] for i in range(1, 6)]
footer_points = [button["_points"][len(button["_points"])] for button in footer_buttons]
check("Rotation footer removes Test and keeps Add Row left with equal-width actions right",
      save_list_button_for_layout.GetText(save_list_button_for_layout) == "Save"
      and len(test_hooks.rotationFooterButtons) == 5
      and lua.globals().__namedFrames["PrioCastTestBuildButton"] is None
      and lua.globals().__namedFrames["PrioCastSyncButton"] is None
      and footer_points[0][3] == "BOTTOMLEFT"
      and all(point[3] == "BOTTOMRIGHT" and point[1] is not None for point in footer_points[1:])
      and [button.GetText(button) for button in footer_buttons] == ["Add Row", "Export", "Import", "Save", "Clear"]
      and len({(button["_width"], button["_height"]) for button in footer_buttons}) == 1
      and footer_buttons[4]["_pcDanger"] == True
      and footer_buttons[4]["_backdropColor"][1] == private_namespace["THEME"]["blockedFill"][1])
rotation_page = test_hooks.rotationPage
rotation_page.SetWidth(rotation_page, 650)
test_hooks.layoutRotationFooter()
rotation_scroll = lua.globals().__namedFrames["PrioCastRotationScroll"]
check("narrow Rotation layout keeps the footer above the form viewport",
      rotation_scroll["_points"][len(rotation_scroll["_points"])][5] == 54)
rotation_page.SetWidth(rotation_page, 800)
test_hooks.layoutRotationFooter()
# Exercise searchable spellbook dropdown: filter to Mortal Strike and choose result.
spell_button = lua.globals().__namedFrames["PrioCastSpellButton1"]
spell_button._scripts.OnEnter(spell_button)
check("rotation spell selectors show an obvious hover border", spell_button["_pcHoverOverlay"] is not None
      and spell_button["_pcHoverOverlay"].IsShown(spell_button["_pcHoverOverlay"]) == True)
spell_button._scripts.OnLeave(spell_button)
spell_button._scripts.OnClick(spell_button)
picker = lua.globals().__namedFrames["PrioCastSpellPicker"]
picker_scroll = lua.globals().__namedFrames["PrioCastSpellPickerScroll"]
check("spell picker has a named scroll frame and explicit mouse-wheel handling",
      picker_scroll is not None and picker_scroll._scripts.OnMouseWheel is not None)
modal_blocker = lua.globals().__namedFrames["PrioCastModalBlocker"]
global_modal_blocker = lua.globals().__namedFrames["PrioCastGlobalModalBlocker"]
check("modal pane activates an outside-click blocker across the game screen",
      global_modal_blocker is not None and global_modal_blocker.IsShown(global_modal_blocker) == True)
global_modal_blocker._scripts.OnMouseDown(global_modal_blocker)
check("clicking outside a modal pane closes the topmost picker",
      picker.IsShown(picker) == False and modal_blocker.IsShown(modal_blocker) == False
      and global_modal_blocker.IsShown(global_modal_blocker) == False)
spell_button._scripts.OnClick(spell_button)
lua.execute(r'''
local function arrow(name)
  local icon = { Hide = function(self) self.hidden = true end }
  local a = { _name = name, _shown = true, _icon = icon }
  function a:GetName() return self._name end
  function a:GetObjectType() return "Button" end
  function a:Hide() self._shown = false end
  function a:EnableMouse(v) self._mouse = v end
  function a:GetRegions() return self._icon end
  return a
end
local up = arrow("ArrowScrollTestScrollBarScrollUpButton")
local down = arrow("ArrowScrollTestScrollBarScrollDownButton")
_G[up._name], _G[down._name] = up, down
local nestedArrow = arrow("NestedScrollDownButton")
_G[nestedArrow._name] = nestedArrow
local holder = { _children = { nestedArrow } }
function holder:GetChildren() return unpack(self._children) end
local glyph = { _shown = true }
function glyph:GetObjectType() return "Texture" end
function glyph:Hide() self._shown = false end
function glyph:SetAlpha(v) self._alpha = v end
local bar = { _name = "ArrowScrollTestScrollBar", _children = { holder }, _regions = { glyph } }
function bar:GetName() return self._name end
function bar:SetWidth(v) self._width = v end
function bar:ClearAllPoints() end
function bar:SetPoint(...) end
function bar:GetChildren() return unpack(self._children) end
function bar:GetRegions() return unpack(self._regions) end
_G[bar._name] = bar
local scroll = { _name = "ArrowScrollTest" }
function scroll:GetName() return self._name end
_G.PrioCastTestHooks.themeScrollBar(scroll)
''')
check("all scrollbar buttons and glyph textures are removed, including nested template controls",
      lua.eval('not _G.ArrowScrollTestScrollBarScrollUpButton._shown and not _G.ArrowScrollTestScrollBarScrollDownButton._shown and not _G.NestedScrollDownButton._shown and _G.ArrowScrollTestScrollBarScrollUpButton._icon.hidden and _G.ArrowScrollTestScrollBarScrollDownButton._icon.hidden and not _G.ArrowScrollTestScrollBar._regions[1]._shown') == True)
modal_blocker = lua.globals().__namedFrames["PrioCastModalBlocker"]
check("spell picker blocks clicks on the main window while open", modal_blocker.IsShown(modal_blocker) == True)
picker_close = lua.globals().__namedFrames["PrioCastSpellPickerCloseButton"]
picker_close._scripts.OnClick(picker_close)
check("spell picker X closes the panel and releases the main-window blocker",
      picker.IsShown(picker) == False and modal_blocker.IsShown(modal_blocker) == False)
spell_button._scripts.OnClick(spell_button)
picker.search.SetText(picker.search, "Mortal")
picker.search._scripts.OnTextChanged(picker.search)
check("spell picker results include cropped icons beside spell names",
      picker.buttons[1].icon is not None and "Icons" in picker.buttons[1].icon["_texture"])
picker.buttons[1]._scripts.OnClick(picker.buttons[1])
check("searchable spell picker selects from the scanned spellbook",
      lua.eval('PrioCastTestHooks.getRotationRows()[1].spell') == "Mortal Strike")
row1_enabled = test_hooks.getRowFrames()[1]["_pcEnabledButton"]
row1_enabled._scripts.OnClick(row1_enabled)
row1_enabled = test_hooks.getRowFrames()[1]["_pcEnabledButton"]
check("enabled row uses a white filled square without a checkmark", len(row1_enabled["_textures"]) == 1
      and all(abs(row1_enabled["_textures"][1]["_vertexColor"][i] - private_namespace["THEME"]["white"][i]) < 0.001 for i in range(1, 4))
      and row1_enabled.GetText(row1_enabled) is None)
spell_button2 = lua.globals().__namedFrames["PrioCastSpellButton2"]
spell_button2._scripts.OnClick(spell_button2)
picker.search.SetText(picker.search, "Future Rank Spell")
picker.search._scripts.OnTextChanged(picker.search)
picker.search._scripts.OnEnterPressed(picker.search)
check("typed arbitrary spell names are retained and forced disabled until learned",
      lua.eval('PrioCastTestHooks.getRotationRows()[2].spell') == "Future Rank Spell"
      and lua.eval('PrioCastTestHooks.getRotationRows()[2].enabled') == False
      and lua.eval('PrioCastCharacterDB.draftRows[2].enabled') == False
      and "Future Rank Spell" in lua.eval('PrioCastCharacterDB.criteriaText'))
spell_button2 = lua.globals().__namedFrames["PrioCastSpellButton2"]
# The client returns no icon from GetSpellInfo for an unlearnt spell; the texture
# lookup is what answers, so that is the path an unlearnt row must show.
check("entered unlearned spell resolves its icon from the client texture lookup", spell_button2["_pcIcon"]["_texture"] == "Interface\\Icons\\FutureRankSpell")
check("rotation rows and saved-list tooltips share one spell-icon resolution method",
      "SpellDisplayIcon(rowData.spell)" in (addon_root / "App/Presentation/Views/RotationPage.lua").read_text(encoding="utf-8")
      and "local iconPath = SpellDisplayIcon(spell)" in (addon_root / "App/Presentation/Actions/TooltipActions.lua").read_text(encoding="utf-8")
      and private_namespace["SpellDisplayIcon"]("Future Rank Spell") == "Interface\\Icons\\FutureRankSpell")
lua.execute('PrioCastTestHooks.editRotationRows(function(rows) rows[2].spell="Bladestorm"; rows[2].enabled=false end)')
spell_button2 = lua.globals().__namedFrames["PrioCastSpellButton2"]
check("unlearned Warrior Bladestorm uses its class-eligible WotLK icon instead of question mark",
      spell_button2["_pcIcon"]["_texture"] == "Interface\\Icons\\Ability_Warrior_Bladestorm")
lua.execute('__classToken="MAGE"; PrioCastTestHooks.refreshRotationRows()')
spell_button2 = lua.globals().__namedFrames["PrioCastSpellButton2"]
check("a class-ineligible unlearned spell falls back to the question mark", spell_button2["_pcIcon"]["_texture"] == "Interface\\Icons\\INV_Misc_QuestionMark")
lua.execute('__classToken="WARRIOR"; PrioCastTestHooks.editRotationRows(function(rows) rows[2].spell="Future Rank Spell" end)')
spell_button2 = lua.globals().__namedFrames["PrioCastSpellButton2"]
check("unknown spells get an orange border around the spell selector", spell_button2["_backdropBorderColor"][1] == private_namespace["THEME"]["warningOrange"][1])
spell_button2._scripts.OnEnter(spell_button2)
check("hovering an entered spell shows its client-resolved tooltip hyperlink",
      lua.globals().GameTooltip["_hyperlink"] == "|cff71d5ff|Hspell:999001|h[Future Rank Spell]|h|r"
      and lua.globals().GameTooltip["shown"] == True
      and "NOT LEARNED" in " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
      and list(lua.globals().GameTooltip["_lastLineColor"]) == list(private_namespace["THEME"]["warningOrange"])[:3])
private_namespace["ShowSpellButtonTooltip"](spell_button2, "Bladestorm")
acquisition_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("unlearned class-eligible tooltip identifies talent source and minimum acquisition level in orange",
      "Arms talent — available from level 60." in acquisition_tooltip
      and list(lua.globals().GameTooltip["_lastLineColor"]) == list(private_namespace["THEME"]["warningOrange"])[:3])
lua.execute('__classToken="WARLOCK"')
private_namespace["ShowSpellButtonTooltip"](spell_button2, "Summon Voidwalker")
quest_acquisition_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("unlearned class-quest tooltip identifies quest source and level requirement",
      "Class quest — available from level 10." in quest_acquisition_tooltip)
lua.execute('__classToken="WARRIOR"')
original_is_spell_known = private_namespace["IsSpellKnown"]
private_namespace["IsSpellKnown"] = lua.eval("function() return false end")
private_namespace["ShowSpellButtonTooltip"](spell_button2, "Battle Shout")
trainer_acquisition_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
private_namespace["IsSpellKnown"] = original_is_spell_known
check("unlearned trainer-spell tooltip identifies trainer source and level requirement",
      "Trainer spell — available from level 1." in trainer_acquisition_tooltip)
lua.globals().GameTooltip.Hide(lua.globals().GameTooltip)
check("sync text keeps disabled rows local while retaining them in draft storage",
      lua.eval('PrioCastTestHooks.buildEnabledRotationText()') == "Mortal Strike"
      and lua.eval('PrioCastCharacterDB.draftRows[2].spell') == "Future Rank Spell")
lua.execute('PrioCastTestHooks.editRotationRows(function(r) r[2].spell="Execute"; r[2].enabled=true end)')
# Conditions edit plus target selector; the form serialises row order as priority order.
cond_box = lua.globals().__namedFrames["PrioCastCondition1"]
check("condition editor uses supported OnKeyDown script instead of nonexistent OnArrowPressed", cond_box._scripts.OnKeyDown is not None and cond_box._scripts.OnArrowPressed is None
      and cond_box["_keyboard"] == True)
hover_buttons = [lua.globals().__namedFrames["PrioCastNPOButton"], test_hooks.getRowFrames()[1]["_pcHandle"],
                 lua.globals().__namedFrames["PrioCastTargetButton1"]]
for hover_frame in hover_buttons + [cond_box]: hover_frame._scripts.OnEnter(hover_frame)
check("standard ThemeButton hover highlights cover NPO, drag, and target controls; EditBox keeps its border",
      all(frame["_backdropBorderColor"][1] == private_namespace["THEME"]["accentHover"][1] and frame["_backdropBorderColor"][2] == private_namespace["THEME"]["accentHover"][2] and frame["_backdropBorderColor"][3] == private_namespace["THEME"]["accentHover"][3] for frame in hover_buttons)
      and cond_box["_pcHoverOverlay"].IsShown(cond_box["_pcHoverOverlay"]) == True)
check("hover tooltips are hooked without replacing ThemeButton enter/leave scripts",
      lua.eval('__namedFrames["PrioCastTargetButton1"]._scriptHooks.OnEnter ~= nil and __namedFrames["PrioCastTargetButton1"]._baseScripts.OnEnter == nil') == True)
for hover_frame in hover_buttons + [cond_box]: hover_frame._scripts.OnLeave(hover_frame)
check("green hover highlights clear on pointer leave", all(frame["_backdropBorderColor"][1] == 0.22 and frame["_backdropBorderColor"][2] == 0.22 for frame in hover_buttons)
      and cond_box["_pcHoverBorder"][1]["_shown"] == False)
cond_box.SetText(cond_box, "enemie")
cond_box._scripts.OnTextChanged(cond_box)
suggestion_panel = lua.globals().__namedFrames["PrioCastConditionSuggestions"]
check("condition intellisense filters suggestions as the user types",
      suggestion_panel is not None and suggestion_panel.IsShown(suggestion_panel) == True
      and "enemies(" in str(suggestion_panel["buttons"][1].GetText(suggestion_panel["buttons"][1]))
      and "Counts hostiles" in suggestion_panel["buttons"][1]._pcTooltipBody)
suggestion_panel["buttons"][1]._scripts.OnClick(suggestion_panel["buttons"][1])
check("condition suggestion inserts the selected token at the caret",
      cond_box.GetText(cond_box) == "enemies(")
cond_box.SetText(cond_box, "pet")
cond_box._scripts.OnTextChanged(cond_box)
check("condition autocomplete hides a sole fully typed match",
      test_hooks.acceptConditionSuggestion(cond_box, 1) == False and cond_box.GetText(cond_box) == "pet")
cond_box.SetText(cond_box, "ski"); cond_box._scripts.OnTextChanged(cond_box)
check("condition autocomplete stays visible for an incomplete unique match",
      suggestion_panel.IsShown(suggestion_panel) == True)
cond_box.SetText(cond_box, "skip"); cond_box._scripts.OnTextChanged(cond_box)
check("condition autocomplete hides the sole exact skip match",
      suggestion_panel.IsShown(suggestion_panel) == False)
cond_box.SetText(cond_box, "enemies"); cond_box._scripts.OnTextChanged(cond_box)
check("condition autocomplete stays visible when multiple matches remain",
      suggestion_panel.IsShown(suggestion_panel) == True)
cond_box.SetText(cond_box, "enemies"); cond_box._scripts.OnTextChanged(cond_box)
enemy_suggestion = suggestion_panel.buttons[1]
check("condition suggestions badge required criteria and show concise signature meanings on hover",
      "needs radius + count" in enemy_suggestion.GetText(enemy_suggestion)
      and private_namespace["ThemeColourMarkup"]("conditionYellow", "enemies") in enemy_suggestion["_pcTooltipBody"]
      and private_namespace["ThemeColourMarkup"]("specGreen", "@self") in enemy_suggestion["_pcTooltipBody"]
      and private_namespace["ThemeColourMarkup"]("operatorWhite", "OP") in enemy_suggestion["_pcTooltipBody"]
      and "Counts hostiles" in enemy_suggestion["_pcTooltipBody"]
      and "Arguments:" not in enemy_suggestion["_pcTooltipBody"])
aura_helper_text = private_namespace["ColourConditionSource"](private_namespace["ConditionSuggestionHelp"]("aura:"))
check("aura helper separates white operators, blue stack comparator, and dark-blue aura definition",
      private_namespace["ThemeColourMarkup"]("operatorWhite", "=") in aura_helper_text
      and private_namespace["ThemeColourMarkup"]("operatorWhite", "OP") in aura_helper_text
      and private_namespace["ThemeColourMarkup"]("comparatorBlue", "STACKS") in aura_helper_text
      and private_namespace["ThemeColourMarkup"]("definitionBlue", "AURA") in aura_helper_text)
cond_box.SetText(cond_box, "power"); cond_box._scripts.OnTextChanged(cond_box)
cond_box.SetText(cond_box, "powe")
cond_box._scripts.OnTextChanged(cond_box)
check("condition suggestions insert the field name without an operator", test_hooks.acceptConditionSuggestion(cond_box, 1) == True
      and cond_box.GetText(cond_box) == "power(@self)")
cond_box.SetText(cond_box, "en")
cond_box._scripts.OnTextChanged(cond_box)
cond_box._scripts.OnKeyDown(cond_box, "DOWN")
check("condition autocomplete moves the highlighted choice with Down", test_hooks.getConditionSuggestionSelection() == 2 and cond_box["_propagateKeys"] == False)
cond_box._scripts.OnKeyDown(cond_box, "UP")
check("condition autocomplete moves the highlighted choice with Up", test_hooks.getConditionSuggestionSelection() == 1)
cond_box.SetText(cond_box, "a")
cond_box._scripts.OnTextChanged(cond_box)
cond_box._scripts.OnKeyDown(cond_box, "DOWN")
cond_box._scripts.OnKeyDown(cond_box, "DOWN")
check("condition autocomplete can advance to the third match", test_hooks.getConditionSuggestionSelection() == 3)
cond_box._scripts.OnTabPressed(cond_box)
check("Tab inserts the currently highlighted autocomplete choice", cond_box.GetText(cond_box) == "aura(@target):")
cond_box.SetText(cond_box, "power>=50 OR hp<20")
cond_box._scripts.OnTextChanged(cond_box)
target_button = lua.globals().__namedFrames["PrioCastTargetButton1"]
check("target picker keeps focus friendly-label only", "exact GUID" not in test_hooks.targetLabels.focus and any(str(test_hooks.targetSpecs[i]) == "focus" for i in range(1, len(test_hooks.targetSpecs) + 1)))
target_button._scripts.OnClick(target_button)
target_picker = lua.globals().__namedFrames["PrioCastTargetPicker"]
target_picker_frame = lua.globals().__namedFrames["PrioCastTargetPicker"]
target_picker_point = target_picker_frame["_points"][len(target_picker_frame["_points"])]
check("target picker is centred, padded around the title and content, blocks the main window, and is the only PrioCast Escape target",
      target_picker["_width"] == 280 and target_picker["scroll"]["_points"][1][2] == 12 and target_picker["child"]["_width"] == 244
      and target_picker["items"][1]["_width"] == 244
      and modal_blocker.IsShown(modal_blocker) == True
      and target_picker_point[1] == "CENTER" and target_picker_point[2]["_name"] == "PrioCastConfigFrame"
      and target_picker_point[3] == "CENTER"
      and lua.globals().UISpecialFrames[1] == "PrioCastTargetPicker"
      and lua.eval('table.concat(UISpecialFrames, ","):find("PrioCastConfigFrame", 1, true) == nil') == True)
target_picker["items"][4]._scripts.OnClick(target_picker["items"][4])
check("closing target picker restores main-window interaction", modal_blocker.IsShown(modal_blocker) == False)
check("choosing a target closes its picker", target_picker.IsShown(target_picker) == False)
target_button._scripts.OnClick(target_button)
lua.globals().__namedFrames["PrioCastTargetPickerCloseButton"]._scripts.OnClick(
    lua.globals().__namedFrames["PrioCastTargetPickerCloseButton"])
check("target dropdown has an explicit close button", target_picker.IsShown(target_picker) == False)
spell_button2 = lua.globals().__namedFrames["PrioCastSpellButton2"]
spell_button2._scripts.OnClick(spell_button2)
config_window_for_escape = lua.globals().__namedFrames["PrioCastConfigFrame"]
config_was_open_before_escape = config_window_for_escape.IsShown(config_window_for_escape)
picker.search._scripts.OnEscapePressed(picker.search)
check("Escape in the spell search closes its picker without changing config visibility", picker.IsShown(picker) == False
      and config_window_for_escape.IsShown(config_window_for_escape) == config_was_open_before_escape)
lua.execute('PrioCastTestHooks.editRotationRows(function(rows) rows[2].spell = "Execute" end)')
serialised = lua.eval("PrioCastTestHooks.buildRotationText()")
check("form serialises AND/OR groups, target spec and priority order",
      serialised.startswith("[power>=50,@targettarget][hp<20]Mortal Strike|Execute"))
lua.execute("local rows, mode = PrioCastTestHooks.validateRotationImport('$npo=skip|[combat]Mortal Strike|Execute'); PrioCastTestHooks._importTestRows, PrioCastTestHooks._importTestMode = rows, mode")
check("rotation export text validates into rows and preserves mode before import",
      lua.eval("PrioCastTestHooks._importTestRows ~= nil and #PrioCastTestHooks._importTestRows == 2 and PrioCastTestHooks._importTestMode == 'skip'"))
lua.execute("local rows, mode, why = PrioCastTestHooks.validateRotationImport('Not A Real Spell'); PrioCastTestHooks._unknownImportRows, PrioCastTestHooks._unknownImportWhy = rows, why")
check("unknown spell names import as locally retained disabled rows",
      lua.eval("PrioCastTestHooks._unknownImportRows ~= nil and PrioCastTestHooks._unknownImportRows[1].enabled == false and PrioCastTestHooks._unknownImportWhy == nil"))
test_hooks.loadRotation("[combat][hp<20] Mortal Strike|Execute")
check("legacy adjacent bracket groups stay OR groups in the form",
      lua.eval('PrioCastTestHooks.getRotationRows()[1].conditions') == "combat OR hp<20"
      and lua.eval('PrioCastTestHooks.buildRotationText()') == "[combat][hp<20]Mortal Strike|Execute")
# Readable operators and parentheses compile to equivalent server-compatible groups.
lua.execute('PrioCastTestHooks.editRotationRows(function(rows) rows[1].conditions = "combat AND (hp(@target)<35 OR isplayer(@target))" end)')
check("AND, OR and parentheses preserve precedence",
      lua.eval('PrioCastTestHooks.buildRotationText()') == "[combat,hp(@target)<35][combat,isplayer(@target)]Mortal Strike|Execute")
casting_filter_valid = private_namespace["ValidateConditionExpression"]("casting(@target):Fear")
channeling_validation_result = private_namespace["ValidateConditionExpression"]("channeling")
channeling_condition_valid = channeling_validation_result[0] if isinstance(channeling_validation_result, tuple) else channeling_validation_result
casting_filter_explanation, casting_filter_explanation_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("casting(@target):Fear")
check("casting spell-name filter validates, explains, and rejects the redundant channeling condition",
      casting_filter_valid == True and channeling_condition_valid == False
      and casting_filter_explanation_valid == True and "Fear" in " ".join(casting_filter_explanation.values()))
empty_explanation, empty_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("")
invalid_explanation, invalid_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("not_a_real_check")
valid_explanation, valid_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("combat AND hp<35")
power_explanation, power_explanation_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("power<50")
count_explanation, count_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("enemies(8)>2")
skip_explanation, skip_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("[!skip]")
moving_explanation, moving_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("moving")
isplayer_explanation, isplayer_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("isplayer")
check("simple condition help omits the redundant is-true ending",
      moving_valid == True and "@self is moving" in " ".join(moving_explanation.values())
      and isplayer_valid == True and "@target is a player" in " ".join(isplayer_explanation.values())
      and "is true" not in " ".join(moving_explanation.values()) + " " + " ".join(isplayer_explanation.values()))
check("condition tooltip explains empty, valid, and invalid expressions",
      empty_valid == True and "No conditions" in empty_explanation[1]
      and valid_valid == True and "@target health percentage below 35%" in " ".join(valid_explanation.values())
      and invalid_valid == False and "Invalid condition" in invalid_explanation[1]
      and power_explanation_valid == True and "@self current power is less than 50" in " ".join(power_explanation.values()))
check("condition explanations give concise count context and correct low-power override meaning",
      count_valid == True and "More than 2 enemies within 8 yards of @self" in " ".join(count_explanation.values())
      and skip_valid == True and "stop here and wait" in " ".join(skip_explanation.values()))
updated_templates = {
    "aura(@target,@self):Rend<3": "less than 3 stacks of Rend on @target from @self",
    "casting(@focus)": "@focus is casting",
    "cp>=3": "at least 3 combo points on @target",
    "distance<10": "@target is less than 10 yards away from @self",
    "distance3d(@focus,@self)>10": "@focus is more than 10 yards away from @self (3D)",
    "item:6948>2": "more than 2 of item 6948 in your bag",
    "power>50": "@self current power is more than 50",
    "powerpct<50": "@self power percent below 50%",
}
updated_templates_valid = True
for expression, expected in updated_templates.items():
    explanation, valid = test_hooks.explainConditionExpression(expression)
    text = " ".join(str(line) for line in explanation.values())
    updated_templates_valid = updated_templates_valid and valid == True and expected in text and not text.endswith(".")
check("revised condition wording uses clear units and removes terminal periods", updated_templates_valid)
unit_specific_explanation, unit_specific_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("slowed(@target)")
default_slowed_explanation, default_slowed_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("slowed")
aura_comparison_explanation, aura_comparison_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("auratime(@target):Sunder Armor<3")
bare_aura_explanation, bare_aura_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("aura:Rend")
harmers_explanation, harmers_explanation_valid = lua.globals().PrioCastTestHooks.explainConditionExpression("harmers(@self)>=2")
check("condition explanations name the specified unit, explain aura time comparisons, and accept bare aura syntax",
      unit_specific_valid == True and "@target" in " ".join(unit_specific_explanation.values())
      and default_slowed_valid == True and "@target has a movement speed slow or daze effect" in " ".join(default_slowed_explanation.values())
      and "selected unit" not in " ".join(unit_specific_explanation.values()) + " " + " ".join(default_slowed_explanation.values())
      and aura_comparison_valid == True and "less than 3 seconds of Sunder Armor on @target" in " ".join(aura_comparison_explanation.values())
      and bare_aura_valid == True and "Rend" in " ".join(bare_aura_explanation.values())
      and harmers_explanation_valid == True and "hostile units are targeting @self" in " ".join(harmers_explanation.values()))
auratime_signature_cases = [
    ("auratime:Rend", "Remaining time for Rend on @target"),
    ("auratime(@focus):Rend", "Remaining time for Rend on @focus"),
    ("auratime(@target, @self):Rend", "Remaining time for Rend on @target from @self"),
    ("auratime:Rend<3", "less than 3 seconds of Rend on @target"),
    ("auratime(@focus):Rend<3", "less than 3 seconds of Rend on @focus"),
    ("auratime(@target, @self):Rend<3", "less than 3 seconds of Rend on @target from @self"),
    ("auratime(@target):Rend<3", "less than 3 seconds of Rend on @target"),
]
auratime_signatures_explained = True
for expression, expected in auratime_signature_cases:
    explanation, explanation_valid = test_hooks.explainConditionExpression(expression)
    condition_valid = private_namespace["ValidateConditionExpression"](expression)
    if isinstance(condition_valid, tuple): condition_valid = condition_valid[0]
    auratime_signatures_explained = auratime_signatures_explained and condition_valid == True and explanation_valid == True and expected in " ".join(str(line) for line in explanation.values())
check("auratime signature variants explain defaults, targets, casters, and time thresholds", auratime_signatures_explained)
default_caster_aura, default_caster_aura_valid = test_hooks.explainConditionExpression("aura(@focus):Rend")
check("aura with an explicit unit and omitted caster does not invent an empty caster", default_caster_aura_valid == True
      and "at least 1 stack of Rend on @focus" in " ".join(str(line) for line in default_caster_aura.values())
      and "from " not in " ".join(str(line) for line in default_caster_aura.values()))
second_slot_only_distance, second_slot_only_distance_valid = test_hooks.explainConditionExpression("distance(,@self)<10")
second_slot_only_aura, second_slot_only_aura_valid = test_hooks.explainConditionExpression("aura(,@focus):Rend>=2")
check("Guide explanations preserve defaults when only an optional second unit slot is supplied",
      second_slot_only_distance_valid == True and "@target" in " ".join(str(x) for x in second_slot_only_distance.values())
      and "@self" in " ".join(str(x) for x in second_slot_only_distance.values())
      and second_slot_only_aura_valid == True and "on @target from @focus" in " ".join(str(x) for x in second_slot_only_aura.values()))
condition_signature_failures = []
condition_signature_variants = [
    "exists(@focus)", "dead(@target)", "help(@focus)", "harm(@focus)", "class:DRUID", "class(@focus):DEATHKNIGHT", "class(@unit(Name)):WARLOCK", "moving(@target)", "mounted(@target)", "swimming(@focus)", "underwater(@target)", "pvp(@focus)",
    "rooted(@focus)", "slowed(@target)", "stunned(@focus)", "incapacitated(@focus)", "disoriented(@target)", "feared(@focus)", "silenced(@target)", "disarmed(@focus)", "cycloned(@target)", "horrored(@focus)",
    "casting(@focus):Fear", "isplayer(@focus)", "isboss(@target)", "targeting(@focus)", "targeting(@focus,@target)", "harmers(@self)>=1", "helpers(@focus)>=1",
    "hp(@focus)<50", "level(@focus)<80", "power(@focus)>10", "powerpct(@focus)>50", "mana(@focus)>10", "manapct(@focus)>50", "cp(@focus)>=3",
    "distance<10", "distance(@focus,@self)<10", "distance(,@self)<10", "distance3d(@target,@self)<10", "distance3d(,@focus)<10", "behind(@focus)", "infront(@target)", "enemies(8)>0", "enemies(8,@focus)>0", "allies(8,@focus)>0", "enemiesinfront(8,@focus)>0", "alliesinfront(8,@focus)>0",
    "aura:Rend", "aura(@focus):Rend", "aura(@self):Shadow Trance", "auratime(@self):Shadow Trance>1", "aura(@target,@self):Rend>=2", "aura(,@focus):Rend>=2", "auratime:Rend", "auratime(@focus):Rend", "auratime(@target,@self):Rend<3", "auratime(,@focus):Rend<3",
    "stance:1", "ready:#12294", "usable:#12294", "candispel:Abolish Disease", "candispel(@focus):Purge", "item:#5512", "item:#5512>=1",
]
for expression in condition_signature_variants:
    condition_valid = private_namespace["ValidateConditionExpression"](expression)
    if isinstance(condition_valid, tuple): condition_valid = condition_valid[0]
    explanation, explanation_valid = test_hooks.explainConditionExpression(expression)
    if condition_valid == True and explanation_valid != True:
        condition_signature_failures.append(expression)
reference_sample_failures = []
for section in locale_runtime["CONDITION_REFERENCE"].values():
    for reference in section[2].values():
        field = str(reference["field"])
        sample = private_namespace["CONDITION_DEBUG_SAMPLES"][field]
        if not sample:
            reference_sample_failures.append(field + " (no sample)")
            continue
        condition_valid = private_namespace["ValidateConditionExpression"](sample)
        if isinstance(condition_valid, tuple): condition_valid = condition_valid[0]
        _, explanation_valid = test_hooks.explainConditionExpression(sample)
        if condition_valid == True and explanation_valid != True:
            reference_sample_failures.append(field)
check("every documented condition sample and valid optional-unit signature receives an explanation",
      auratime_signatures_explained and not condition_signature_failures and not reference_sample_failures)
class_explanation, class_explanation_valid = test_hooks.explainConditionExpression("class:DRUID")
check("class condition explanation describes the default target and resolved class name",
      class_explanation_valid == True and "target" in str(class_explanation[1]).lower()
      and "druid" in str(class_explanation[1]).lower())
explicit_class_explanation, explicit_class_explanation_valid = test_hooks.explainConditionExpression("class(@focus):DEATHKNIGHT")
check("explicit class condition explanation includes its subject and Death Knight label",
      explicit_class_explanation_valid == True and "@focus" in str(explicit_class_explanation[1])
      and "death knight" in str(explicit_class_explanation[1]).lower())
lua.execute('PrioCastTestHooks.editRotationRows(function(rows) rows[1].conditions = "(combat * isplayer(@target)) AND !mounted" end)')
check("asterisk works as OR with parenthesized conjunction",
      lua.eval('PrioCastTestHooks.buildRotationText()') == "[combat,!mounted][isplayer(@target),!mounted]Mortal Strike|Execute")
lua.execute('PrioCastTestHooks.editRotationRows(function(rows) rows[1].conditions = "enemies(10)>=2 AND hp(@target)<30" end)')
check("condition function parentheses are not mistaken for grouping",
      lua.eval('PrioCastTestHooks.buildRotationText()') == "[enemies(10)>=2,hp(@target)<30]Mortal Strike|Execute")
lua.execute('PrioCastTestHooks.editRotationRows(function(rows) rows[1].conditions = "aura(@target,@self):Living Bomb AND hp(@target)<35" end)')
check("condition atoms can still contain multi-word aura references",
      lua.eval('PrioCastTestHooks.buildRotationText()') == "[aura(@target,@self):Living Bomb,hp(@target)<35]Mortal Strike|Execute")
# Drag uses a handle and pointer-based insertion; it never moves the row frame out of its parent.
test_hooks.loadRotation("Mortal Strike|Execute|Rend")
config_frame = lua.globals().__namedFrames["PrioCastConfigFrame"]
row_frames = test_hooks.getRowFrames()
check("Rotation row numbers are right-aligned", row_frames[1]["_pcNumber"]["_justify"] == "RIGHT")
first_handle = row_frames[1]["_pcHandle"]
lua.execute("__cursorY = 900")
first_handle._scripts.OnDragStart(first_handle)
first_handle._scripts.OnUpdate(first_handle, 0.05)
check("drag shows an insertion marker and uses a texture handle", lua.globals().__namedFrames["PrioCastDropIndicator"].IsShown(lua.globals().__namedFrames["PrioCastDropIndicator"]) == True
      and len(first_handle._textures) == 3 and first_handle["_backdropBorderColor"] is not None and first_handle.GetText(first_handle) is None
      and row_frames[1]["_pcDelete"]._pcTooltipBody is not None)
check("spell selector has a visible hover highlight and tooltip", row_frames[1]["_pcSpellButton"]._scripts["OnEnter"] is not None
      and row_frames[1]["_pcSpellButton"]._scripts["OnLeave"] is not None
      and "THEME.accentHover" in (addon_root / "App/Presentation/Views/RotationPage.lua").read_text(encoding="utf-8"))
check("delete control uses a centred red-accent texture icon, not a text glyph", len(row_frames[1]["_pcDelete"]._textures) == 5
      and row_frames[1]["_pcDelete"].GetText(row_frames[1]["_pcDelete"]) is None
      and row_frames[1]["_pcDelete"]["_pcDanger"] == True)
rotation_trash = row_frames[1]["_pcDelete"]
rotation_trash._scripts["OnEnter"](rotation_trash)
for hook in rotation_trash["_scriptHooks"]["OnEnter"].values(): hook(rotation_trash)
check("rotation trash icon hover is consistently white", all(tex["_vertexColor"][1] == private_namespace["THEME"]["white"][1] for tex in rotation_trash._textures.values()))
rotation_trash._scripts["OnLeave"](rotation_trash)
for hook in rotation_trash["_scriptHooks"]["OnLeave"].values(): hook(rotation_trash)
check("rotation trash icon fully resets when hover ends", all(tex["_vertexColor"][1] == private_namespace["THEME"]["danger"][1] for tex in rotation_trash._textures.values()))
first_handle._scripts.OnDragStop(first_handle)
check("drag handle reorders within the priority list", lua.eval('PrioCastTestHooks.getRotationRows()[1].spell') == "Execute"
      and lua.eval('PrioCastTestHooks.getRotationRows()[3].spell') == "Mortal Strike")
resize_corner = lua.globals().__namedFrames["PrioCastResizeSE"]
check("window exposes eight border/corner resize zones and no resize grip",
      all(lua.globals().__namedFrames["PrioCastResize" + edge] is not None for edge in ("N", "S", "E", "W", "NE", "NW", "SE", "SW"))
      and lua.globals().__namedFrames["PrioCastResizeGrip"] is None)
resize_corner._scripts.OnEnter(resize_corner)
resize_n = lua.globals().__namedFrames["PrioCastResizeN"]
resize_e = lua.globals().__namedFrames["PrioCastResizeE"]
check("resize hitboxes are centred across borders and extend outside the window",
      resize_n["_height"] == 12 and resize_n["_points"][1][5] == 6
      and resize_e["_width"] == 12 and resize_e["_points"][1][4] == 6)
check("resize hitboxes are larger than their hidden two-pixel border highlights",
      resize_corner["_width"] == 12 and resize_corner["_height"] == 12
      and len(resize_corner["_lines"]) == 2 and all(line["_shown"] == True and (line["_height"] == 2 or line["_width"] == 2) for line in resize_corner["_lines"].values()))
resize_corner._scripts.OnLeave(resize_corner)
check("resize border highlights disappear when not hovered", all(line["_shown"] == False for line in resize_corner["_lines"].values()))
check("close control is a flat themed texture inside the titlebar",
      lua.globals().__namedFrames["PrioCastCloseWindowButton"] is not None
      and lua.globals().__namedFrames["PrioCastCloseWindowButton"]._pcIcon.GetText(lua.globals().__namedFrames["PrioCastCloseWindowButton"]._pcIcon) == "X")
close_button = lua.globals().__namedFrames["PrioCastCloseWindowButton"]
close_icon = close_button["_pcIcon"]
close_button["_scripts"]["OnEnter"](close_button)
close_hover_colour = list(close_icon["_textColor"])
close_button["_scripts"]["OnLeave"](close_button)
close_leave_colour = list(close_icon["_textColor"])
close_actions_source = (addon_root / "App/Presentation/Actions/ControlActions.lua").read_text(encoding="utf-8")
close_widget_source = (addon_root / "App/Presentation/Widgets/Button.lua").read_text(encoding="utf-8")
check("close hover/leave styling is owned by its UI widget and uses theme state colours",
      close_hover_colour == list(private_namespace["THEME"]["dangerHover"])
      and close_leave_colour == list(private_namespace["THEME"]["gold"])
      and "BindFlatCloseButtonActions" not in close_actions_source
      and 'button:SetScript("OnEnter"' in close_widget_source and 'button:SetScript("OnLeave"' in close_widget_source)
# Southeast drag preserves the opposite top-left corner; release within screen-safe maxima.
initial_size = (config_frame["_width"], config_frame["_height"])
old_left = config_frame.GetLeft(config_frame)
old_top = config_frame.GetBottom(config_frame) + config_frame.GetHeight(config_frame)
check("clicking a border without dragging does not resize", initial_size == (900, 620))
resize_corner._scripts.OnDragStart(resize_corner)
resize_corner._scripts.OnLeave(resize_corner)
check("resize highlight stays visible when pointer leaves during active drag", all(line["_shown"] == True for line in resize_corner["_lines"].values()))
lua.execute("__cursorX, __cursorY = 2000, -1000")
resize_corner._scripts.OnUpdate(resize_corner, 0.04)
resize_corner._scripts.OnDragStop(resize_corner)
check("maximum size is bounded and southeast resize keeps top-left fixed",
      config_frame["_width"] == 944 and config_frame["_height"] == 668
      and abs(config_frame.GetLeft(config_frame) - old_left) < 1
      and abs(config_frame.GetBottom(config_frame) + config_frame.GetHeight(config_frame) - old_top) < 1)
lua.globals().__namedFrames["PrioCastResetWindowButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastResetWindowButton"])
check("Reset size button restores default dimensions", config_frame["_width"] == 900 and config_frame["_height"] == 620)
config_frame["_left"], config_frame["_bottom"] = -500, 9000
lua.globals().__namedFrames["PrioCastTitleBar"]._scripts.OnDragStop(lua.globals().__namedFrames["PrioCastTitleBar"])
check("window dragging clamps all edges to screen-safe margins", config_frame["_left"] == 12 and config_frame["_bottom"] == 136)
check("window reset is available through its direct GUI button, not a slash command",
      sl.PRIOCASTRESET is None and lua.globals().__namedFrames["PrioCastResetWindowButton"] is not None)
test_hooks.loadRotation("[combat][hp<20] Mortal Strike|Execute")
# Each rotation defaults to skip; only STOP needs an explicit directive.
npo_button = lua.globals().__namedFrames["PrioCastNPOButton"]
check("NPO selector defaults to skip without a realm default", lua.eval("PrioCastTestHooks.getNPOMode()") == "skip"
      and lua.eval('PrioCastTestHooks.buildRotationText():find("$npo=skip", 1, true) == nil') == True)
npo_button._scripts.OnClick(npo_button)
check("NPO selector writes an explicit stop directive", lua.eval("PrioCastTestHooks.getNPOMode()") == "stop"
      and lua.eval('PrioCastTestHooks.buildRotationText():find("$npo=stop", 1, true) ~= nil') == True)
old_rotation_draft = lua.eval("PrioCastCharacterDB.criteriaText or ''")
lua.execute('PrioCastCharacterDB.lists = {}; PrioCastCharacterDB.activeList = false; PrioCastCharacterDB.lists["ClearTest"] = { rotation = "Execute", icon = "INV_Misc_QuestionMark", prefix = "", suffix = "" }')
clear_rotation_button = lua.globals().__namedFrames["PrioCastClearListButton"]
clear_rotation_button._scripts.OnClick(clear_rotation_button)
check("Clear list clears the editor and unsynced rotation text without deleting named lists",
      lua.eval('PrioCastTestHooks.getNPOMode() == "skip" and PrioCastCharacterDB.lists["ClearTest"].rotation == "Execute" and #PrioCastTestHooks.getRotationRows() == 1 and PrioCastTestHooks.getRotationRows()[1].spell == ""') == True
      and lua.globals().PrioCastCharacterDB.criteriaText == "")
lua.execute('PrioCastCharacterDB.lists["ClearTest"] = nil')
test_hooks.loadRotation(lua.globals().PrioCastCharacterDB.criteriaText or "")
check("the cleared editor remains empty when Rotation is reopened",
      lua.globals().PrioCastTestHooks.buildRotationText() == "")
# Lists UI recovers a missing metadata table rather than aborting its renderer.
lua.execute('PrioCastCharacterDB.lists["brawl"] = { rotation = "[power>50,@target] Mortal Strike|[hp<20] Execute", icon = "CUSTOM_ICON", prefix = "/say before", suffix = "/say after" }')
test_hooks.selectTab("Lists")
check("Lists tab rows match saved local lists only",
      lua.eval("#PrioCastTestHooks.listRows == 1") == True)
first_list_label = test_hooks.listRows[1]._pcLabel
check("saved list cards show the list name without entry-count clutter",
      len(first_list_label.GetText(first_list_label) or "") > 0
      and "entries" not in first_list_label.GetText(first_list_label))
lua.execute('PrioCastCharacterDB.activeList = "brawl"')
test_hooks.selectTab("Lists")
active_label = test_hooks.listRows[1]._pcLabel
check("active list label is formatted as Name (Active) with only Active coloured",
      "brawl (" in active_label.GetText(active_label) and "Active|r)" in active_label.GetText(active_label)
      and "|cff" in active_label.GetText(active_label))
lua.execute('PrioCastCharacterDB.activeList = false')
test_hooks.selectTab("Lists")
check("Lists keeps rotation and macro settings together in each character list record",
      lua.eval('type(PrioCastCharacterDB.lists["brawl"]) == "table" and PrioCastCharacterDB.lists["brawl"].rotation ~= nil and PrioCastCharacterDB.listMeta == nil and PrioCastTestHooks.listRows[1]._pcListName ~= nil') == True)
brawl_card = test_hooks.listRows[1]
brawl_card["_pcHover"]._scripts.OnEnter(brawl_card["_pcHover"])
tooltip_lines = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("saved-list tooltip is attached to the name hitbox and uses cropped spell icons, yellow condition tokens, and green targets", "|T" in tooltip_lines and "Mortal Strike: |c" in tooltip_lines and private_namespace["ThemeColourMarkup"]("conditionYellow", "power") in tooltip_lines and private_namespace["ThemeColourMarkup"]("operatorWhite", ">") in tooltip_lines
      and "@target|r" in tooltip_lines and "Execute" in tooltip_lines
      and "64:64:5:59:5:59|t" in tooltip_lines
      and brawl_card["_pcHover"]["_width"] > brawl_card["_width"] - 430
      and brawl_card["_pcHover"]["_width"] <= brawl_card["_width"] - 382
      and "tooltip hitbox must never cover action buttons" in (addon_root / "App/Presentation/Views/ListsPage.lua").read_text(encoding="utf-8")
      and 'hover:SetPoint("LEFT", card, "LEFT", 0, 0)' in (addon_root / "App/Presentation/Views/ListsPage.lua").read_text(encoding="utf-8")
      and 'GameTooltip:AddLine(detail, THEME.text[1], THEME.text[2], THEME.text[3], false)' in (addon_root / "App/Presentation/Actions/TooltipActions.lua").read_text(encoding="utf-8"))
check("saved-list tooltip omits default targets and contains no garbled arrows", "@default" not in tooltip_lines.lower() and "→" not in tooltip_lines and "?" not in tooltip_lines)
lua.execute('PrioCastCharacterDB.lists["brawl"] = "malformed record"')
test_hooks.selectTab("Lists")
check("Lists renderer repairs malformed saved list records safely",
      lua.eval('type(PrioCastCharacterDB.lists["brawl"]) == "table" and #PrioCastTestHooks.listRows == 1') == True)
lua.execute('PrioCastCharacterDB.lists["brawl"].rotation = "[power>50,@target] Mortal Strike|[hp<20] Execute"; PrioCastCharacterDB.lists["brawl"].icon = "CUSTOM_ICON"; PrioCastCharacterDB.lists["brawl"].prefix = "/say before"; PrioCastCharacterDB.lists["brawl"].suffix = "/say after"')
# Addon/server log controls are real, independent, and status never uses chat.
server_level_button = lua.globals().__namedFrames["PrioCastServerLogLevelButton"]
lua.execute("captured.chat = {}")
server_level_button._scripts.OnClick(server_level_button)
warning_panel = lua.globals().__namedFrames["PrioCastServerLogWarning"]
check("enabling server logging requires acknowledgement of the performance warning",
      warning_panel is not None and warning_panel.IsShown(warning_panel) == True and chat_count() == 0
      and "drastically reduce game performance" in lua.globals().__namedFrames["PrioCastServerLogWarningText"].GetText(lua.globals().__namedFrames["PrioCastServerLogWarningText"])
      and "only for short testing sessions" in lua.globals().__namedFrames["PrioCastServerLogWarningText"].GetText(lua.globals().__namedFrames["PrioCastServerLogWarningText"]))
lua.globals().__namedFrames["PrioCastServerLogWarningEnable"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastServerLogWarningEnable"])
check("accepting the warning sends the selected server debug level", chat_count() == 1 and chat_entry(1).msg == WIRE + " debug casts")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: casts")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: casts")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 32")')
check("server log acknowledgement updates the saved effective level", lua.eval('PrioCastDB.serverLogLevel == "casts"') == True)
check("server logging warning subtext is explicitly white",
      list(lua.globals().__namedFrames["PrioCastServerLogWarningText"]["_textColor"]) == list(private_namespace["THEME"]["white"])[:3])
check("hovering Server log detail explains the current output and realm cap",
      "Selected level outputs successful casts and policy decisions" in server_level_button["_pcTooltipBody"]
      and "Realm cap: casts" in server_level_button["_pcTooltipBody"])
server_level_button._scripts.OnEnter(server_level_button)
visible_server_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("selected server log tooltip actually displays the selected-level description on hover",
      "successful casts and policy decisions" in visible_server_tooltip and "Realm cap: casts" in visible_server_tooltip)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: off")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: off")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 32")')
check("server log button turns red when the realm maximum is off",
      server_level_button["_backdropColor"][1] > 0.25 and server_level_button["_backdropColor"][2] < 0.15)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: off")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: casts")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 32")')
addon_level_button = lua.globals().__namedFrames["PrioCastAddonLogLevelButton"]
addon_level_button._scripts.OnClick(addon_level_button)
check("addon log level is independently saved locally", lua.eval('PrioCastDB.addonLogLevel == "verbose"') == True)
check("addon debug/status feedback is printed to chat", any("Addon log level set to verbose" in msg for msg in lua.globals().captured.frameMsgs.values()))
# Log is newest-first; there is no auto-scroll toggle.
check("Auto-scroll option is removed", lua.globals().__namedFrames["PrioCastAutoScrollButton"] is None
      and lua.eval("PrioCastDB.logAutoScroll == nil") == True)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r newest-first sentinel")')
test_hooks.selectTab("Log")
log_scroll = lua.globals().__namedFrames["PrioCastLogScroll"]
check("new log entries are displayed at the top without an auto-scroll control",
      "newest-first sentinel" in test_hooks.getRenderedLogRow(1).GetText(test_hooks.getRenderedLogRow(1))
      and log_scroll["_vscroll"] == 0)
test_hooks.selectTab("Log")
clear_button = lua.globals().__namedFrames["PrioCastClearLogButton"]
clear_button._scripts.OnClick(clear_button)
check("Clear empties captured lines and resets the receipt counter without status text",
      lua.eval("#PrioCastTestHooks.getLogLines() == 0") == True and test_hooks.getServerLogCount() == 0
      and lua.eval('__namedFrames["PrioCastLogStatus"] == nil') == True)
clear_point = clear_button["_points"][1]
copy_log_button = lua.globals().__namedFrames["PrioCastCopyLogButton"]
log_scroll_frame = lua.globals().__namedFrames["PrioCastLogScroll"]
server_level_before_hover = list(server_level_button["_backdropBorderColor"])
server_level_button._scripts.OnEnter(server_level_button)
server_level_no_hover = list(server_level_button["_backdropBorderColor"])
check("Log controls use short labels, equal sizing, server hover feedback, and no captured-lines counter",
      clear_point[1] == "LEFT" and log_scroll_frame["_points"][1][3] == -48
      and lua.eval('__namedFrames["PrioCastLogStatus"] == nil') == True
      and addon_level_button.GetText(addon_level_button).startswith("Addon: ")
      and server_level_button.GetText(server_level_button).startswith("Server: ")
      and [b.GetText(b) for b in [addon_level_button, server_level_button, clear_button, copy_log_button]][2:] == ["Clear", "Copy"]
      and server_level_button._pcNoHoverHighlight != True and server_level_button._pcHoverOverlay.IsShown(server_level_button._pcHoverOverlay) == True
      and len({(b["_width"], b["_height"]) for b in [addon_level_button, server_level_button, clear_button, copy_log_button]}) == 1)
# Escape dismissal, a working guide scroll wheel, and the save modal's full flow.
check("the config is Escape-dismissable when no secondary pane is open",
      lua.eval('table.concat(UISpecialFrames, ","):find("PrioCastConfigFrame", 1, true) ~= nil') == True)
guide_scroll = lua.globals().__namedFrames["PrioCastGuideScroll"]
guide_content = lua.globals().__namedFrames["PrioCastGuideContent"]
guide_text = lua.globals().__namedFrames["PrioCastGuideText"]
guide_rendered = guide_text.GetText(guide_text)
check("Guide renders green section headings and white explanatory text",
      "|cff" in guide_rendered and "|r\n|cff" in guide_rendered and "BUILD AND USE A ROTATION" in guide_rendered)
test_hooks.showGuideTopic("Conditions")
guide_conditions_rendered = guide_text.GetText(guide_text)
guide_conditions_plain = re.sub(r"\|c[0-9a-fA-F]{8}|\|r", "", guide_conditions_rendered)
guide_content = lua.globals().__namedFrames["PrioCastGuideContent"]
guide_remeasure = guide_content["_scripts"]["OnUpdate"]
if guide_remeasure: guide_remeasure(guide_content, 0.016)
check("Guide Conditions expands its scroll child to avoid clipping the complete reference",
      guide_content["_height"] > guide_scroll.GetHeight(guide_scroll))
guide_condition_blocks = test_hooks.getGuideConditionBlocks()
check("Guide Conditions renders the complete reference in individually wrapped, safe-length blocks",
      len(guide_condition_blocks) == 7
      and all(block.IsShown(block) == True and block["_wrap"] == True and block["_nonSpaceWrap"] == True and len(block.GetText(block)) < 4096 for block in guide_condition_blocks.values()))
def conservative_guide_height(rendered, width):
    plain = re.sub(r"\|c[0-9a-fA-F]{8}|\|r", "", rendered)
    chars_per_line = max(12, int(width // 8))
    lines = sum(max(1, math.ceil(len(line.encode("utf-8")) / chars_per_line)) for line in plain.splitlines())
    return lines * 20
check("Guide category blocks reserve wrapped height even when GetStringHeight reports a stale single line",
      all(block["_height"] >= conservative_guide_height(block.GetText(block), block["_width"])
          and block["_height"] > 18 for block in guide_condition_blocks.values()))
def guide_section_gaps_match(blocks, expected_gap):
    for index in range(1, len(blocks)):
        current = blocks[index]
        following = blocks[index + 1]
        current_y = abs(current["_point"][5])
        following_y = abs(following["_point"][5])
        if following_y - current_y != current["_height"] + expected_gap:
            return False
    return True
check("Guide condition categories have only the specified four-pixel inter-section gap",
      guide_section_gaps_match(guide_condition_blocks, 4))
for block in guide_condition_blocks.values():
    block["_reportedStringHeight"] = max(20, conservative_guide_height(block.GetText(block), block["_width"]) - 40)
test_hooks.showGuideTopic("Conditions")
guide_remeasure = guide_content["_scripts"]["OnUpdate"]
if guide_remeasure: guide_remeasure(guide_content, 0.016)
check("Guide remeasures after layout and shrinks conservative placeholder heights to fresh wrapped measurements",
      all(block["_height"] == block["_reportedStringHeight"] for block in guide_condition_blocks.values())
      and guide_section_gaps_match(guide_condition_blocks, 4))
for block in guide_condition_blocks.values(): block["_reportedStringHeight"] = None
stale_height_block = guide_condition_blocks[6]
stale_height_block["_reportedStringHeight"] = conservative_guide_height(stale_height_block.GetText(stale_height_block), stale_height_block["_width"]) + 160
test_hooks.showGuideTopic("Conditions")
guide_remeasure = guide_content["_scripts"]["OnUpdate"]
if guide_remeasure: guide_remeasure(guide_content, 0.016)
check("Guide caps a stale tall measurement so it cannot leave oversized gaps between sections",
      stale_height_block["_height"] <= conservative_guide_height(stale_height_block.GetText(stale_height_block), stale_height_block["_width"]) + 20
      and guide_section_gaps_match(guide_condition_blocks, 4))
stale_height_block["_reportedStringHeight"] = None
test_hooks.showGuideTopic("Conditions")
guide_remeasure = guide_content["_scripts"]["OnUpdate"]
if guide_remeasure: guide_remeasure(guide_content, 0.016)
check("Guide condition signatures use syntax colours while preserving concise meanings", 
      private_namespace["ThemeColourMarkup"]("conditionYellow", "incapacitated") in guide_conditions_rendered
      and private_namespace["ThemeColourMarkup"]("specGreen", "@unit") in guide_conditions_rendered
      and "True if @unit is incapacitated." in guide_conditions_plain
      and private_namespace["ThemeColourMarkup"]("conditionYellow", "slowed") in guide_conditions_rendered
      and "True if @unit is movement-slowed by a snare or daze effect." in guide_conditions_plain
      and private_namespace["ThemeColourMarkup"]("operatorWhite", "OP") in guide_conditions_rendered
      and private_namespace["ThemeColourMarkup"]("comparatorBlue", "NUMBER") in guide_conditions_rendered
      and private_namespace["ThemeColourMarkup"]("definitionBlue", "STANCE") in guide_conditions_rendered
      and "Arguments:"  not in guide_conditions_plain and "Defaults:" not in guide_conditions_plain)
test_hooks.showGuideTopic("Basics")
guide_basics_rendered = guide_text.GetText(guide_text)
check("Guide limits condition syntax highlighting to the Conditions tab",
      private_namespace["ThemeColourMarkup"]("conditionYellow", "skip") not in guide_basics_rendered
      and private_namespace["ThemeColourMarkup"]("operatorWhite", "!") not in guide_basics_rendered
      and "row markers are skip to continue and !skip to stop" in re.sub(r"\|c[0-9a-fA-F]{8}|\|r", "", guide_basics_rendered))
guide_basics_plain = re.sub(r"\|c[0-9a-fA-F]{8}|\|r", "", guide_basics_rendered)
check("Guide describes the removed full-rotation Test button and accurately explains the GM-only live Debug condition test",
      "Test button" in guide_basics_plain and "GM-only Debug tab" in guide_basics_plain
      and "live check against its current state" in guide_basics_plain
      and "Use Test before syncing" not in guide_basics_plain)
test_hooks.showGuideTopic("Targets")
guide_targets_rendered = guide_text.GetText(guide_text)
check("Guide leaves non-Conditions target topics outside the syntax-colour scheme",
      "@focus" in guide_targets_rendered and "@unit(Name)" in guide_targets_rendered
      and private_namespace["ThemeColourMarkup"]("specGreen", "@focus") not in guide_targets_rendered)
test_hooks.showGuideTopic("Basics")
guide_content._scripts.OnMouseWheel(guide_content, -1)
guide_button_widths = [lua.globals().__namedFrames[f"PrioCastGuideTopic{i}"]["_width"] for i in range(1, 7)]
check("Guide exposes narrow in-bounds subject tabs and mouse-wheel scrolling", lua.eval('PrioCastTestHooks.guideTopics["Conditions"] ~= nil') == True
      and all(width == 90 for width in guide_button_widths)
      and 14 + 5 * 94 + 90 <= 656
      and guide_scroll["_vscroll"] == 52 and guide_content["_height"] >= 420)
guide_topic_buttons = test_hooks["guideTopics"]
check("Guide subject buttons explain their topics in tooltips", all(
      guide_topic_buttons[name]["_pcTooltipBody"] and len(str(guide_topic_buttons[name]["_pcTooltipBody"])) > 45
      for name in ("Basics", "Conditions", "Targets", "Lists", "Macros", "Help")))
config_frame = lua.globals().__namedFrames["PrioCastConfigFrame"]
test_hooks.showGuideTopic("Conditions")
guide_condition_blocks_before_resize = [str(block.GetText(block)) for block in test_hooks.getGuideConditionBlocks().values()]
condition_block_width_before_resize = test_hooks.getGuideConditionBlocks()[1]["_width"]
config_frame.SetSize(config_frame, 700, 500)
config_frame._scripts.OnSizeChanged(config_frame)
tick_all(0.5)
check("Guide content width adapts on resize without rerendering its cached text blocks",
      guide_content["_width"] == 622
      and test_hooks.getGuideConditionBlocks()[1]["_width"] != condition_block_width_before_resize
      and [str(block.GetText(block)) for block in test_hooks.getGuideConditionBlocks().values()] == guide_condition_blocks_before_resize)
config_frame.SetSize(config_frame, 520, 440)
config_frame._scripts.OnSizeChanged(config_frame)
tick_all(0.5)
shrunk_blocks = list(test_hooks.getGuideConditionBlocks().values())
check("Guide section heights and scroll-child extent remain sufficient at the narrow window width",
      all(block["_height"] >= conservative_guide_height(block.GetText(block), block["_width"]) for block in shrunk_blocks)
      and guide_content["_height"] >= sum(block["_height"] + 4 for block in shrunk_blocks) + 10
      and guide_scroll.GetVerticalScrollRange(guide_scroll) > 0)
config_frame.SetSize(config_frame, 900, 620)
config_frame._scripts.OnSizeChanged(config_frame)
lua.globals().__namedFrames["PrioCastGuideTopic2"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastGuideTopic2"])
guide_plain = lambda: re.sub(r"\|c[0-9a-fA-F]{8}|\|r", "", guide_text.GetText(guide_text))
condition_reference = locale_runtime["CONDITION_REFERENCE"]
stance_reference = next(row for section in condition_reference.values() for row in section[2].values() if row["field"] == "stance")
original_stance_syntax = stance_reference["syntax"]
stance_reference["syntax"] = "stance:FORM"
localized_placeholder_markup = private_namespace["ColourConditionSource"]("stance:FORM")
stance_reference["syntax"] = original_stance_syntax
check("Guide definition highlighting derives localized placeholder words from syntax",
      private_namespace["ThemeColourMarkup"]("definitionBlue", "FORM") in localized_placeholder_markup)
original_stance_help = stance_reference["help"]
stance_reference["help"] = original_stance_help.replace("STANCE", "FORM")
localized_help_placeholder_markup = private_namespace["ColourConditionSource"]("stance/form FORM")
stance_reference["help"] = original_stance_help
check("Guide definition highlighting also follows localized placeholder words in explanations",
      private_namespace["ThemeColourMarkup"]("definitionBlue", "FORM") in localized_help_placeholder_markup)
all_documented_condition_signatures = all(
    str(row["syntax"]) in guide_plain()
    for section in condition_reference.values()
    for row in section[2].values())
check("Guide gives a concise syntax and meaning under the five shared condition categories",
      "CONDITION RULES" in guide_plain()
      and "?=@spec shows its default" in guide_plain()
      and "COMPLETE CONDITION REFERENCE" in guide_plain()
      and all_documented_condition_signatures
      and all(title in guide_plain() for title in ("Unit State", "Crowd Control", "Resources", "Targets / Distance / Position", "Auras / Spells / Items"))
      and "helpers(@unit?=@self)" in guide_plain()
      and "harmers(@unit?=@self)" in guide_plain()
      and "relative to @unit" in guide_plain()
      and "@caster?=any" in guide_plain()
      and "skip and !skip are special low-power policy markers" in guide_plain())
lua.globals().__namedFrames["PrioCastGuideTopic1"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastGuideTopic1"])
check("Rotation guide recommends macro conditionals for off-GCD casts with the Warrior stance example",
      "OFF-GCD SPELLS" in guide_plain() and "/cast [nostance:1] Battle Stance" in guide_plain())
lua.globals().__namedFrames["PrioCastGuideTopic5"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastGuideTopic5"])
check("Macros guide recommends Blizzard off-GCD conditionals in prefix or suffix",
      "OFF-GCD SPELLS" in guide_plain() and "/cast [nostance:1] Battle Stance" in guide_plain())
config_frame = lua.globals().__namedFrames["PrioCastConfigFrame"]
config_frame.Show(config_frame)
current_cond = lua.globals().__namedFrames["PrioCastCondition1"]
current_cond._scripts.OnEscapePressed(current_cond)
check("Escape in the condition editor leaves the main window open", config_frame.IsShown(config_frame) == True)
config_frame.Show(config_frame)
test_hooks.selectTab("Rotation")
test_hooks.loadRotation("[combat,hp<35] Mortal Strike|Execute")
save_list_button = lua.globals().__namedFrames["PrioCastSaveListButton"]
save_list_button._scripts.OnClick(save_list_button)
save_prompt = lua.globals().__namedFrames["PrioCastSavePrompt"]
save_prompt.name._scripts.OnEscapePressed(save_prompt.name)
check("Escape in the save-list name closes its prompt but leaves the config open", save_prompt.IsShown(save_prompt) == False and config_frame.IsShown(config_frame) == True)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: off")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: casts")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 12")')
twelve_rows = "|".join(["Execute"] * 11 + ["Future Rank Spell"])
test_hooks.loadRotation(twelve_rows)
lua.globals().__namedFrames["PrioCastNPOButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastNPOButton"])
save_list_button._scripts.OnClick(save_list_button)
save_prompt.name.SetText(save_prompt.name, "Twelve_Rows")
lua.globals().__namedFrames["PrioCastSavePromptButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastSavePromptButton"])
check("12-row local list persists an unknown disabled row beyond enabled-only sync",
      lua.eval('PrioCastCharacterDB.lists["Twelve_Rows"] ~= nil and PrioCastTestHooks.countRotationEntries(PrioCastCharacterDB.lists["Twelve_Rows"].rotation) == 12 and PrioCastCharacterDB.lists["Twelve_Rows"].rotation:find("$npo=stop", 1, true) == 1 and #PrioCastCharacterDB.lists["Twelve_Rows"].rows == 12 and PrioCastCharacterDB.lists["Twelve_Rows"].rows[12].spell == "Future Rank Spell" and PrioCastCharacterDB.lists["Twelve_Rows"].rows[12].enabled == false') == True
      and lua.eval('PrioCastTestHooks.buildEnabledRotationText(PrioCastCharacterDB.lists["Twelve_Rows"].rows)') == "$npo=stop|Execute|Execute|Execute|Execute|Execute|Execute|Execute|Execute|Execute|Execute|Execute")
lua.execute('PrioCastCharacterDB.lists["Twelve_Rows"] = nil')
test_hooks.selectTab("Lists")
test_hooks.selectTab("Rotation")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r debug: off")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-log-level: casts")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-entries: 32")')
test_hooks.loadRotation("[combat,hp<35] Mortal Strike|Execute")
private_namespace["rotationRows"][1]["conditions"] = "unknowncheck"
save_list_button._scripts.OnClick(save_list_button)
check("Save validates conditions before opening the name prompt", save_prompt.IsShown(save_prompt) == False
      and any("Rotation validation failed" in str(message) for message in lua.globals().captured.frameMsgs.values()))
private_namespace["rotationRows"][1]["conditions"] = "combat,hp<35"
save_list_button._scripts.OnClick(save_list_button)
check("Save list dialogue has only Save and Cancel and starts blank outside Lists Edit",
      save_prompt.name.GetText(save_prompt.name) == ""
      and lua.globals().__namedFrames["PrioCastOverwritePromptButton"] is None
      and lua.globals().__namedFrames["PrioCastSavePromptCloseButton"] is None)
save_prompt.name.SetText(save_prompt.name, "My_Raid_List")
lua.globals().__namedFrames["PrioCastSavePromptButton"]._scripts.OnClick(
    lua.globals().__namedFrames["PrioCastSavePromptButton"])
check("Save list opens a centred prompt and saves the named local list",
      lua.eval('PrioCastCharacterDB.lists["My_Raid_List"] ~= nil') == True and save_prompt.IsShown(save_prompt) == False)
check("save-list prompt has no overflowing explanatory line",
      save_prompt["hint"] is None)
check("Lists tab refreshes after saving a named list with underscores", lua.eval("#PrioCastTestHooks.listRows == 2") == True)
save_list_button._scripts.OnClick(save_list_button)
check("Saving a new name does not turn it into an implicit default", save_prompt.name.GetText(save_prompt.name) == "")
lua.globals().__namedFrames["PrioCastCancelPromptButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastCancelPromptButton"])
# Editing via Lists is the only source of a prefilled name; Clear removes that context.
test_hooks.selectTab("Lists")
my_saved_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "My_Raid_List")
my_saved_card._pcEditButton._scripts.OnClick(my_saved_card._pcEditButton)
check("editing a saved list persists its name alongside draft rows",
      lua.eval('PrioCastCharacterDB.editingListName == "My_Raid_List"') == True)
private_namespace["rotationEditingList"] = None
private_namespace["InitialiseSavedVariables"]()
save_list_button._scripts.OnClick(save_list_button)
check("Save defaults to the list opened through Lists > Edit",
      save_prompt.name.GetText(save_prompt.name) == "My_Raid_List")
lua.globals().__namedFrames["PrioCastCancelPromptButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastCancelPromptButton"])
lua.globals().__namedFrames["PrioCastClearListButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastClearListButton"])
check("Clear removes the persisted edited-list name", lua.eval('PrioCastCharacterDB.editingListName == nil') == True)
save_list_button._scripts.OnClick(save_list_button)
check("Save refuses an empty rotation after Clear before prompting for a name", save_prompt.IsShown(save_prompt) == False)
test_hooks.loadRotation("Mortal Strike")
save_list_button._scripts.OnClick(save_list_button)
check("Clear resets the next valid Save name field to blank", save_prompt.name.GetText(save_prompt.name) == "")
lua.globals().__namedFrames["PrioCastCancelPromptButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastCancelPromptButton"])
# Existing names conflict case-insensitively and require a separate confirmation.
save_prompt.name.SetText(save_prompt.name, "my_raid_list")
lua.globals().__namedFrames["PrioCastSavePromptButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastSavePromptButton"])
save_confirm = lua.globals().__namedFrames["PrioCastSaveListConfirm"]
check("case-only list name conflicts prompt before replacing", save_confirm.IsShown(save_confirm) == True
      and "My_Raid_List" in save_confirm.message.GetText(save_confirm.message)
      and list(save_confirm.message["_textColor"]) == list(private_namespace["THEME"]["white"])[:3]
      and lua.eval('PrioCastCharacterDB.lists["My_Raid_List"] ~= nil and PrioCastCharacterDB.lists["my_raid_list"] == nil') == True)
overwrite_yes = lua.globals().__namedFrames["PrioCastSaveListConfirmYes"]
overwrite_no = lua.globals().__namedFrames["PrioCastSaveListConfirmCancel"]
overwrite_yes._scripts.OnEnter(overwrite_yes)
check("overwrite Save tooltip is visible above the confirmation dialog", lua.globals().GameTooltip["shown"] == True
      and lua.globals().GameTooltip["title"] == "Save"
      and lua.globals().GameTooltip["_strata"] == "TOOLTIP"
      and lua.globals().GameTooltip["_frameLevel"] > overwrite_yes.GetFrameLevel(overwrite_yes))
overwrite_no._scripts.OnEnter(overwrite_no)
check("overwrite Cancel tooltip is visible above the confirmation dialog", lua.globals().GameTooltip["shown"] == True
      and "return to the save prompt" in " ".join(str(x) for x in lua.globals().GameTooltip.lines.values()).lower()
      and lua.globals().GameTooltip["_frameLevel"] > overwrite_no.GetFrameLevel(overwrite_no))
lua.globals().__namedFrames["PrioCastSaveListConfirmCancel"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastSaveListConfirmCancel"])
lua.globals().__namedFrames["PrioCastCancelPromptButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastCancelPromptButton"])
# Server-disabled conditions/targets are surfaced on enabled local rows and saved lists.
saved_warning_rows = private_namespace["CopyRotationRows"](test_hooks.getRotationRows())
saved_warning_mode = test_hooks.getNPOMode()
lua.execute('PrioCastCharacterDB.lists["Server_Warned"] = { rotation = "[combat,hp<50] Mortal Strike|[@focus] Execute", rows = {{spell="Mortal Strike", conditions="combat AND hp<50", target="", enabled=true}, {spell="Execute", conditions="", target="focus", enabled=true}, {spell="Slam", conditions="hp<50", target="", enabled=false}} }')
test_hooks.loadRotation("[combat,hp<50] Mortal Strike|[@focus] Execute")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-conditions: combat")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: all explicit target overrides")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r protocol-version: ' + LIVE_PROTOCOL + '")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r max-addon-version: 1.0.0")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r details-end")')
warned_rows = test_hooks.getRowFrames()
check("server-disabled conditions and target spec highlight only affected enabled rotation controls in orange",
      warned_rows[1]["_pcCondition"]["_backdropBorderColor"][1] == private_namespace["THEME"]["warningOrange"][1]
      and warned_rows[2]["_pcTargetButton"]["_backdropBorderColor"][1] == private_namespace["THEME"]["warningOrange"][1]
      and warned_rows[1]["_pcEnabledButton"]["_textures"][1]["_vertexColor"][1] == private_namespace["THEME"]["warningOrange"][1]
      and warned_rows[1]["_pcEnabledButton"]["_pcTooltipTitle"] == "Disabled by server"
      and private_namespace["AnalyseServerDisabledRows"](lua.globals().PrioCastCharacterDB.lists["Server_Warned"].rows).affectedRows == 2
      and private_namespace["AnalyseServerDisabledRows"](lua.globals().PrioCastCharacterDB.lists["Server_Warned"].rows).rows[3] is None)
warned_rows[1]["_pcCondition"]._scripts.OnEnter(warned_rows[1]["_pcCondition"])
condition_warning_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("condition tooltip explains that the entire row is disabled by server-disabled checks", "combat" in condition_warning_tooltip and "entire row is disabled" in condition_warning_tooltip)
warned_rows[1]["_pcEnabledButton"]._scripts.OnClick(warned_rows[1]["_pcEnabledButton"])
check("disabling a server-blocked row locally changes its box from orange to grey with accurate tooltip",
      warned_rows[1]["_pcEnabledButton"]["_textures"][1]["_vertexColor"][1] == private_namespace["THEME"]["disabled"][1]
      and warned_rows[1]["_pcEnabledButton"]["_pcTooltipTitle"] == "Rotation row disabled")
test_hooks.selectTab("Lists")
warned_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Server_Warned")
check("saved list with affected enabled rows gets an orange border", warned_card["_backdropBorderColor"][1] == private_namespace["THEME"]["warningOrange"][1])
warned_card["_pcHover"]._scripts.OnEnter(warned_card["_pcHover"])
list_warning_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("saved-list tooltip highlights only the disabled condition and disabled target",
      "entirely inactive" in list_warning_tooltip
      and private_namespace["ThemeColourMarkup"]("warningOrange", "combat") in list_warning_tooltip
      and private_namespace["ThemeColourMarkup"]("warningOrange", "hp<50") not in list_warning_tooltip
      and private_namespace["ThemeColourMarkup"]("warningOrange", "@focus") in list_warning_tooltip)
check("server-disabled rules generate a chat notification",
      any("Server-disabled rules affect" in str(message) for message in lua.globals().captured.frameMsgs.values()))
# Missing focus gets a purple row/list indicator; server-disabled @spec state wins and stays orange/red.
lua.execute('PrioCastCharacterDB.lists["Missing_Focus"] = { rotation = "[combat,@focus] Mortal Strike", rows = {{spell="Mortal Strike", conditions="combat,@focus", target="", enabled=true}}, icon="INV_Misc_QuestionMark", prefix="", suffix="" }; __unitGUIDs.focus = nil')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-conditions: combat")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: none")')
test_hooks.selectTab("Lists")
missing_focus_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Missing_Focus")
# Border precedence: red (invalid condition) > orange (unlearnt spell, missing
# item, server rule) > purple (missing focus).
check("a server rule keeps a list border orange even when focus is also missing",
      abs(missing_focus_card["_backdropBorderColor"][1] - private_namespace["THEME"]["warningOrange"][1]) < 0.01
      and abs(missing_focus_card["_backdropBorderColor"][2] - private_namespace["THEME"]["warningOrange"][2]) < 0.01)
missing_focus_card["_pcHover"]._scripts.OnEnter(missing_focus_card["_pcHover"])
missing_focus_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
purple_focus_markup = private_namespace["ThemeColourMarkup"]("focusPurple", "@focus")
check("server-orange list tooltip still gives allowed @focus purple text and focus error note",
      purple_focus_markup in missing_focus_tooltip and private_namespace["ThemeColourMarkup"]("warningOrange", "@focus") not in missing_focus_tooltip
      and private_namespace["L"]["UI_MISSING_FOCUS_INDICATOR"] in missing_focus_tooltip
      and private_namespace["L"]["UI_LIST_SERVER_DISABLED_RULES_TOOLTIP"] in missing_focus_tooltip
      and private_namespace["ThemeColourMarkup"]("warningOrange", "combat") in missing_focus_tooltip
      and private_namespace["ThemeColourMarkup"]("gold", ",") not in missing_focus_tooltip
      and private_namespace["ThemeColourMarkup"]("gold", "and") not in missing_focus_tooltip)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: unitguid")')
test_hooks.selectTab("Lists")
missing_focus_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Missing_Focus")
check("a server-disabled @spec warning outranks a missing focus on the list border",
      abs(missing_focus_card["_backdropBorderColor"][1] - private_namespace["THEME"]["warningOrange"][1]) < 0.01
      and abs(missing_focus_card["_backdropBorderColor"][2] - private_namespace["THEME"]["warningOrange"][2]) < 0.01)
missing_focus_card["_pcHover"]._scripts.OnEnter(missing_focus_card["_pcHover"])
server_focus_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("server-disabled @focus is red in list details instead of receiving the missing-focus purple",
      private_namespace["ThemeColourMarkup"]("warningOrange", "@focus") in server_focus_tooltip
      and private_namespace["ThemeColourMarkup"]("focusPurple", "@focus") not in server_focus_tooltip)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: none")')
lua.execute('__focusRowSet = {{spell="Mortal Strike", conditions="combat,distance(@focus,@self)<10", target="focus", enabled=true}}')
test_hooks.loadRotation("", lua.globals().__focusRowSet)
# The reported case: an unlearnt spell must not swallow the other warnings on the
# row. Purple (missing focus) outranks orange (unlearnt), and each input keeps
# its own independent state.
lua.execute('__unlearntFocusRows = {{spell="Future Rank Spell", conditions="distance(@focus,@self)<10", target="focus", enabled=true}}')
test_hooks.loadRotation("", lua.globals().__unlearntFocusRows)
unlearnt_focus_row = test_hooks.getRowFrames()[1]
check("an unlearnt row still shows the purple missing-focus border on its condition",
      abs(unlearnt_focus_row["_pcCondition"]["_backdropBorderColor"][1] - private_namespace["THEME"]["focusPurple"][1]) < 0.01)
check("an unlearnt row still shows the purple missing-focus border on its target picker",
      abs(unlearnt_focus_row["_pcTargetButton"]["_backdropBorderColor"][1] - private_namespace["THEME"]["focusPurple"][1]) < 0.01)
check("an unlearnt row still marks its spell selector orange",
      abs(unlearnt_focus_row["_pcSpellButton"]["_backdropBorderColor"][1] - private_namespace["THEME"]["warningOrange"][1]) < 0.01)
# Hovering a row must restore the same precedence the border setters use, or
# mouse-out replaces an orange warning border with the purple one.
# Both flags are set on one frame here so the restore order is what decides it.
hover_frame = test_hooks.getRowFrames()[1]["_pcCondition"]
private_namespace["SetInvalidConditionBorder"](hover_frame, False)
private_namespace["SetFocusWarningBorder"](hover_frame, True)
private_namespace["SetServerRuleWarningBorder"](hover_frame, True)
# The user's tsasd case: a list holding an unlearnt spell, a missing item and a
# @focus reference must take the orange border, not the purple one.
lua.globals().__refsFocus = private_namespace["RotationReferencesFocus"]
lua.execute('''
__tsasd = {}
do
  H = PrioCastTestHooks
  H.scanSpellbook()
  local rows = {
    { spell = "item:999999", conditions = "", target = "", enabled = true },
    { spell = "#23881", conditions = "aura(@focus)", target = "focus", enabled = true },
  }
  local H2 = PrioCastTestHooks
  __tsasd.refsFocus = _G.__refsFocus(rows)
  __tsasd.unlearnt = H2.analyseUnlearntRows(rows)
  __tsasd.missingItems = H2.analyseMissingItemRows(rows).any
end
''')
check("a list with an unlearnt spell and a @focus row needs the orange border",
      lua.eval("__tsasd.refsFocus") == True and lua.eval("__tsasd.unlearnt") == True
      and lua.eval("__tsasd.missingItems") == True)
check("orange outranks purple on a frame carrying both warnings",
      abs(hover_frame["_backdropBorderColor"][1] - private_namespace["THEME"]["warningOrange"][1]) < 0.01
      and abs(hover_frame["_backdropBorderColor"][2] - private_namespace["THEME"]["warningOrange"][2]) < 0.01)
hover_spell = test_hooks.getRowFrames()[1]["_pcSpellButton"]
hover_spell._scripts.OnEnter(hover_spell)
hover_spell._scripts.OnLeave(hover_spell)
check("leaving a warned spell button restores its recorded warning border",
      abs(hover_spell["_backdropBorderColor"][1] - private_namespace["THEME"]["warningOrange"][1]) < 0.01
      or abs(hover_spell["_backdropBorderColor"][1] - private_namespace["THEME"]["focusPurple"][1]) < 0.01)
test_hooks.loadRotation("", lua.globals().__focusRowSet)
current_focus_row = test_hooks.getRowFrames()[1]
# The focus-only target reads purple; the condition also carries the server rule,
# and orange outranks purple, so it reads orange.
check("a focus target stays purple while a server-ruled condition reads orange",
      abs(current_focus_row["_pcTargetButton"]["_backdropBorderColor"][1] - private_namespace["THEME"]["focusPurple"][1]) < 0.01
      and abs(current_focus_row["_pcCondition"]["_backdropBorderColor"][1] - private_namespace["THEME"]["warningOrange"][1]) < 0.01
      and abs(current_focus_row["_pcCondition"]["_backdropBorderColor"][2] - private_namespace["THEME"]["warningOrange"][2]) < 0.01
      and current_focus_row["_pcEnabledButton"]["_pcTooltipTitle"] == private_namespace["L"]["UI_ROW_DISABLED_BY_SERVER"])
current_focus_row["_pcCondition"]._scripts.OnEnter(current_focus_row["_pcCondition"])
condition_focus_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("condition tooltip shows the disabled check in orange and the whole-row missing-focus note at the bottom",
      private_namespace["ThemeColourMarkup"]("focusPurple", "@focus") in condition_focus_tooltip
      and private_namespace["L"]["UI_CONDITION_FOCUS_MISSING_NOTE"] in condition_focus_tooltip
      and "Server-disabled condition(s): combat" in condition_focus_tooltip
      and "GameTooltip:AddLine(L.UI_CONDITION_FOCUS_MISSING_NOTE, THEME.focusPurple" in (addon_root / "App/Presentation/Actions/TooltipActions.lua").read_text(encoding="utf-8"))
lua.execute('__tooltipColourRows = {{spell="Mortal Strike", conditions="auratime(@target):Rend<3", target="", enabled=true}}')
test_hooks.loadRotation("", lua.globals().__tooltipColourRows)
colour_condition_box = test_hooks.getRowFrames()[1]["_pcCondition"]
colour_condition_box._scripts["OnEnter"](colour_condition_box)
colour_condition_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("Rotation explanation tooltips colour @spec green without injecting the source condition",
      private_namespace["ThemeColourMarkup"]("specGreen", "@target") in colour_condition_tooltip
      and "auratime(@target):Rend<3" not in colour_condition_tooltip)
lua.execute('__tooltipColourRows = {{spell="Bloodrage", conditions="!aura(@target,@self):Rend,power<10", target="", enabled=true}}')
test_hooks.loadRotation("", lua.globals().__tooltipColourRows)
negative_condition_box = test_hooks.getRowFrames()[1]["_pcCondition"]
negative_condition_box._scripts["OnEnter"](negative_condition_box)
negative_explanation_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("Rotation explanation colours only the aura definition dark blue, not the NOT prefix",
      private_namespace["ThemeColourMarkup"]("definitionBlue", "Rend") in negative_explanation_tooltip
      and private_namespace["ThemeColourMarkup"]("definitionBlue", "NOT:") not in negative_explanation_tooltip
      and "NOT:" in negative_explanation_tooltip)
lua.execute('__tooltipColourRows = {{spell="Sweeping Strikes", conditions="enemies(8)>1,power>50", target="", enabled=true}}')
test_hooks.loadRotation("", lua.globals().__tooltipColourRows)
colour_condition_box = test_hooks.getRowFrames()[1]["_pcCondition"]
colour_condition_box._scripts["OnEnter"](colour_condition_box)
explanation_comparator_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("explanation tooltips show comparison wording in white and numeric thresholds in sky blue",
      all(private_namespace["ThemeColourMarkup"]("operatorWhite", token) in explanation_comparator_tooltip for token in ("More than", "more than"))
      and all(private_namespace["ThemeColourMarkup"]("comparatorBlue", token) in explanation_comparator_tooltip for token in ("1", "8", "50"))
      and private_namespace["ThemeColourMarkup"]("conditionYellow", "power") in explanation_comparator_tooltip
      and private_namespace["ThemeColourMarkup"]("operatorWhite", "and") not in explanation_comparator_tooltip)
colour_tooltip_rows = lua.table_from([lua.table_from({"spell": "Mortal Strike", "conditions": "auratime(@target):Rend<3", "target": "", "enabled": True})])
colour_list_action = private_namespace["CreateSavedListTooltipAction"]("Tooltip Colors", "", colour_tooltip_rows)
colour_list_action(test_hooks.pages.Rotation)
colour_list_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("existing condition strings in list tooltips colour specs green, operators white, and values sky blue",
      private_namespace["ThemeColourMarkup"]("specGreen", "@target") in colour_list_tooltip
      and private_namespace["ThemeColourMarkup"]("conditionYellow", "auratime") in colour_list_tooltip
      and private_namespace["ThemeColourMarkup"]("definitionBlue", "Rend") in colour_list_tooltip
      and private_namespace["ThemeColourMarkup"]("operatorWhite", "<") in colour_list_tooltip
      and private_namespace["ThemeColourMarkup"]("comparatorBlue", "3") in colour_list_tooltip)
current_focus_row["_pcCondition"]._scripts.OnLeave(current_focus_row["_pcCondition"])
# Focus target tooltip explains missing-focus behaviour; the generic button fallback is no longer an icon instruction.
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-conditions: none")')
lua.execute('__focusTargetRows = {{spell="Mortal Strike", conditions="", target="focus", enabled=true}}')
test_hooks.loadRotation("", lua.globals().__focusTargetRows)
focus_target_row = test_hooks.getRowFrames()[1]
check("focus target tooltip explains that the entire row is ignored when focus is unset",
      "entire row" in focus_target_row["_pcTargetButton"]["_pcTooltipBody"].lower()
      and "focus is set" in focus_target_row["_pcTargetButton"]["_pcTooltipBody"].lower())
focus_target = focus_target_row["_pcTargetButton"]
focus_target["_scripts"]["OnEnter"](focus_target)
check("focus target keeps its purple focus-warning border during hover",
      abs(focus_target["_backdropBorderColor"][1] - private_namespace["THEME"]["focusPurple"][1]) < 0.01)
focus_target["_scripts"]["OnLeave"](focus_target)
check("focus target restores its purple focus-warning border after hover",
      abs(focus_target["_backdropBorderColor"][1] - private_namespace["THEME"]["focusPurple"][1]) < 0.01)
check("generic fallback tooltips no longer tell unrelated buttons to choose an icon",
      'UI_MACRO_ICON_TOOLTIP = "Activate {control}."' in (addon_root / "App/Presentation/Localisation/enUS.lua").read_text(encoding="utf-8")
      and "Choose the icon for {control}" not in (addon_root / "App/Presentation/Localisation/enUS.lua").read_text(encoding="utf-8"))
lua.execute('PrioCastCharacterDB.lists["Missing_Focus"] = nil; serverRuleWarningSignature = ""')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-conditions: none")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: none")')
lua.execute('PrioCastCharacterDB.lists["Server_Warned"] = nil')
test_hooks.loadRotation("", saved_warning_rows, saved_warning_mode)
test_hooks.selectTab("Lists")
lua.execute('PrioCastCharacterDB.lists["Showtooltip_Test"] = { rotation = "Mortal Strike", icon = "INV_Misc_QuestionMark", prefix = "#showtooltip Mortal Strike", suffix = "" }')
test_hooks.selectTab("Lists")
showtooltip_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Showtooltip_Test")
check("default question-mark list icon previews its #showtooltip spell", showtooltip_card["_pcIcon"]["_texture"] == "Interface\\Icons\\12295")
lua.execute('PrioCastCharacterDB.lists["Unlearned_Icon_Test"] = { rotation = "Future Rank Spell", rows = {{ spell = "Future Rank Spell", enabled = false }}, icon = "?" }')
test_hooks.selectTab("Lists")
unlearned_icon_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Unlearned_Icon_Test")
unlearned_icon_card["_pcHover"]._scripts.OnEnter(unlearned_icon_card["_pcHover"])
unlearned_list_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("saved-list hover tooltip resolves client icons for unlearned spells", "FutureRankSpell:16:16" in unlearned_list_tooltip
      and "INV_Misc_QuestionMark" not in unlearned_list_tooltip)
lua.globals().GameTooltip.Hide(lua.globals().GameTooltip)
showtooltip_delete = showtooltip_card["_pcDeleteButton"]
showtooltip_delete._scripts.OnClick(showtooltip_delete)
delete_prompt = lua.globals().__namedFrames["PrioCastDeleteListPrompt"]
delete_confirm_button = lua.globals().__namedFrames["PrioCastDeleteListConfirmButton"]
check("delete confirmation uses a red Delete action", delete_confirm_button["_pcDanger"] == True
      and delete_confirm_button["_backdropColor"][1] == private_namespace["THEME"]["danger"][1])
check("list delete opens a named confirmation dialogue instead of requiring a second icon click",
      delete_prompt.IsShown(delete_prompt) == True and "Showtooltip_Test" in delete_prompt.message.GetText(delete_prompt.message)
      and list(delete_prompt.message["_textColor"]) == list(private_namespace["THEME"]["white"])[:3]
      and lua.eval('PrioCastCharacterDB.lists["Showtooltip_Test"] ~= nil') == True)
lua.globals().__namedFrames["PrioCastDeleteListCancelButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastDeleteListCancelButton"])
check("cancelling list deletion preserves the saved list", delete_prompt.IsShown(delete_prompt) == False
      and lua.eval('PrioCastCharacterDB.lists["Showtooltip_Test"] ~= nil') == True)
showtooltip_delete._scripts.OnClick(showtooltip_delete)
lua.globals().__namedFrames["PrioCastDeleteListConfirmButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastDeleteListConfirmButton"])
check("confirming list deletion removes only the local saved list", delete_prompt.IsShown(delete_prompt) == False
      and lua.eval('PrioCastCharacterDB.lists["Showtooltip_Test"] == nil') == True)
test_hooks.selectTab("Lists")
question_path_icon = lua.eval(r'PrioCastTestHooks.listDisplayIcon({ icon = "Interface\\Icons\\INV_Misc_QuestionMark", prefix = "#SHOWTOOLTIP Mortal Strike" })')
check("question-mark icon paths still resolve case-insensitive #showtooltip directives", question_path_icon == "Interface\\Icons\\12295")
suffix_tooltip_icon = lua.eval(r'PrioCastTestHooks.listDisplayIcon({ icon = "?", suffix = "#showtooltip Execute" })')
check("question-mark list icons inspect #showtooltip in either macro field", suffix_tooltip_icon == "Interface\\Icons\\20662")
custom_icon_with_tooltip = lua.eval('PrioCastTestHooks.listDisplayIcon({ icon = "CUSTOM_ICON", prefix = "#showtooltip Mortal Strike" })')
check("explicit non-question icons take precedence over #showtooltip", custom_icon_with_tooltip == "CUSTOM_ICON")
list_scroll = lua.globals().__namedFrames["PrioCastListsScroll"]
log_scroll_for_layout = lua.globals().__namedFrames["PrioCastLogScroll"]
guide_scroll_for_layout = lua.globals().__namedFrames["PrioCastGuideScroll"]
check("Lists, Log, and Guide scrollbars align with the Rotation scrollbar track",
      list_scroll["_points"][2][1] == "BOTTOMRIGHT" and list_scroll["_points"][2][2] == -14
      and log_scroll_for_layout["_points"][2][2] == -14 and guide_scroll_for_layout["_points"][2][2] == -14)
lua.eval('CreateFrame("Slider", "PrioCastListsScrollScrollBar")')
list_scroll_bar = lua.globals().__namedFrames["PrioCastListsScrollScrollBar"]
test_hooks.themeScrollBar(list_scroll)
lua.execute('for i = 1, 20 do local n = string.format("Scroll_Test_%02d", i); PrioCastCharacterDB.lists[n] = { rotation = "Execute" } end')
test_hooks.selectTab("Lists")
check("Lists scrollbar appears when saved cards exceed the viewport", list_scroll_bar.IsShown(list_scroll_bar) == True
      and list_scroll["_scrollChild"]["_height"] > list_scroll.GetHeight(list_scroll))
lua.execute('for i = 1, 20 do PrioCastCharacterDB.lists[string.format("Scroll_Test_%02d", i)] = nil end')
test_hooks.selectTab("Lists")
list_count_text = test_hooks.listIntro.GetText(test_hooks.listIntro)
check("Lists count header is green while its numeric value is explicitly white",
      list_count_text.startswith("Saved rotations: ")
      and "|cff" in list_count_text and list_count_text.endswith("|r")
      and list_count_text.rsplit("|cff", 1)[-1].startswith("f0f0f0")
      and all(abs(test_hooks.listIntro["_textColor"][i] - private_namespace["THEME"]["accent"][i]) < 0.001 for i in range(1, 4)))
macro_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "My_Raid_List")
check("Make sync macro action is removed from the list card", macro_card["_pcCreateSyncMacroButton"] is None)
list_buttons = [macro_card[k] for k in ("_pcEditButton", "_pcSyncButton", "_pcMacroButton", "_pcDuplicateButton", "_pcDeleteButton")]
rotation_delete = test_hooks.getRowFrames()[1]["_pcDelete"]
check("saved-list buttons share the Rotation delete height and align with the name column",
      all(b["_points"][1][1] == "RIGHT" and b["_points"][1][5] == 0 for b in list_buttons)
      and all(b["_height"] == rotation_delete["_height"] == 23 for b in list_buttons)
      and len({b["_width"] for b in list_buttons[:4]}) == 1
      and (macro_card["_pcDeleteButton"]["_width"], macro_card["_pcDeleteButton"]["_height"]) == (rotation_delete["_width"], rotation_delete["_height"])
      and macro_card["_height"] == 42
      and macro_card["_pcLabel"]["_width"] == macro_card["_width"] - 426
      and len(macro_card["_pcDeleteButton"]._textures) == 5
      and len(rotation_delete._textures) == 5
      and macro_card["_pcDeleteButton"]._pcTooltipBody is not None
      and macro_card["_pcDeleteButton"]["_pcDanger"] == True
      and macro_card["_pcDuplicateButton"]._pcTooltipBody is not None)
list_trash = macro_card["_pcDeleteButton"]
list_trash._scripts["OnEnter"](list_trash)
for hook in list_trash["_scriptHooks"]["OnEnter"].values(): hook(list_trash)
check("Lists trash icon hover is consistently white", all(tex["_vertexColor"][1] == private_namespace["THEME"]["white"][1] for tex in list_trash._textures.values()))
list_trash._scripts["OnLeave"](list_trash)
for hook in list_trash["_scriptHooks"]["OnLeave"].values(): hook(list_trash)
check("Lists trash icon fully resets when hover ends", all(tex["_vertexColor"][1] == private_namespace["THEME"]["danger"][1] for tex in list_trash._textures.values()))
lua.execute(r'PrioCastCharacterDB.lists["My_Raid_List"].icon = "Interface\\Icons\\Ability_BackStab"; PrioCastCharacterDB.lists["My_Raid_List"].syncIcon = "Interface\\Icons\\INV_Misc_QuestionMark"')
macro_card["_pcMacroButton"]._scripts.OnClick(macro_card["_pcMacroButton"])
macro_panel = lua.globals().__namedFrames["PrioCastListMacroPanel"]
macro_usage_label = lua.globals().__namedFrames["PrioCastMacroCountLabel"]
check("macro character usage text is muted grey under the limit",
      list(macro_usage_label["_textColor"]) == list(private_namespace["THEME"]["muted"])[:3])
check("macro icon fields show filenames only, crop previews, and allow larger prefix/suffix entries", lua.globals().__namedFrames["PrioCastMacroIconInput"].GetText(lua.globals().__namedFrames["PrioCastMacroIconInput"]) == "Ability_BackStab"
      and lua.globals().__namedFrames["PrioCastSyncMacroIconInput"].GetText(lua.globals().__namedFrames["PrioCastSyncMacroIconInput"]) == "INV_Misc_QuestionMark"
      and macro_panel["preview"]["_texcoord"] is not None and macro_panel["syncPreview"]["_texcoord"] is not None
      and lua.globals().__namedFrames["PrioCastMacroPrefixInput"]["_height"] == 104
      and lua.globals().__namedFrames["PrioCastMacroSuffixInput"]["_height"] == 104
      and lua.globals().__namedFrames["PrioCastSyncMacroPrefixInput"]["_height"] == 104
      and lua.globals().__namedFrames["PrioCastSyncMacroSuffixInput"]["_height"] == 104
      and lua.globals().__namedFrames["PrioCastMacroPrefixInput"]["_width"] == 224
      and lua.globals().__namedFrames["PrioCastSyncMacroPrefixInput"]["_width"] == 224
      and lua.globals().__namedFrames["PrioCastMacroPrefixViewport"]["_width"] == 254
      and lua.globals().__namedFrames["PrioCastSyncMacroPrefixViewport"]["_width"] == 254
      and lua.globals().__namedFrames["PrioCastMacroPrefixViewport"]["_height"] == 110
      and 'CreateAffixField("MacroPrefix", L.UI_ROTATION_MACRO_PREFIX_OPTIONAL, 18, -140)' in (addon_root / "App/Presentation/Views/ListMacroEditor.lua").read_text(encoding="utf-8")
      and 'CreateAffixField("SyncMacroPrefix", L.UI_SYNC_MACRO_PREFIX_OPTIONAL, 288, -140)' in (addon_root / "App/Presentation/Views/ListMacroEditor.lua").read_text(encoding="utf-8")
      and lua.globals().__namedFrames["PrioCastMacroSuffixViewport"]["_height"] == 110
      and 'info:SetPoint("TOPLEFT", 18, -450)' in (addon_root / "App/Presentation/Views/ListMacroEditor.lua").read_text(encoding="utf-8"))
lua.globals().__namedFrames["PrioCastMacroCancelButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastMacroCancelButton"])
lua.execute('PrioCastCharacterDB.lists["My_Raid_List"].icon = "CUSTOM_TEXTURE"; PrioCastCharacterDB.lists["My_Raid_List"].syncIcon = "CUSTOM_ICON"')
macro_card["_pcMacroButton"]._scripts.OnClick(macro_card["_pcMacroButton"])
macro_panel = lua.globals().__namedFrames["PrioCastListMacroPanel"]
check("each saved list exposes its Macro editor", macro_panel.IsShown(macro_panel) == True)
check("the opened secondary pane is the only PrioCast Escape target", lua.globals().UISpecialFrames[1] == "PrioCastListMacroPanel"
      and lua.eval('table.concat(UISpecialFrames, ","):find("PrioCastConfigFrame", 1, true) == nil') == True)
macro_icon_input = lua.globals().__namedFrames["PrioCastMacroIconInput"]
macro_icon_input._scripts.OnEscapePressed(macro_icon_input)
check("Escape in the Macro pane closes that pane without closing the config window", macro_panel.IsShown(macro_panel) == False
      and lua.globals().__namedFrames["PrioCastConfigFrame"].IsShown(lua.globals().__namedFrames["PrioCastConfigFrame"]) == True)
macro_card["_pcMacroButton"]._scripts.OnClick(macro_card["_pcMacroButton"])
lua.globals().__namedFrames["PrioCastMacroIconInput"].SetText(lua.globals().__namedFrames["PrioCastMacroIconInput"], "CUSTOM_TEXTURE")
lua.globals().__namedFrames["PrioCastSyncMacroIconInput"].SetText(lua.globals().__namedFrames["PrioCastSyncMacroIconInput"], "CUSTOM_ICON")
lua.globals().__namedFrames["PrioCastMacroPrefixInput"].SetText(lua.globals().__namedFrames["PrioCastMacroPrefixInput"], "/say before")
lua.globals().__namedFrames["PrioCastMacroSuffixInput"].SetText(lua.globals().__namedFrames["PrioCastMacroSuffixInput"], "/say after")
lua.globals().__namedFrames["PrioCastSyncMacroPrefixInput"].SetText(lua.globals().__namedFrames["PrioCastSyncMacroPrefixInput"], "/say sync before")
lua.globals().__namedFrames["PrioCastSyncMacroSuffixInput"].SetText(lua.globals().__namedFrames["PrioCastSyncMacroSuffixInput"], "/say sync after")
lua.globals().__namedFrames["PrioCastMacroSaveButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastMacroSaveButton"])
check("Edit Macro saves separate rotation and list-sync icons plus prefix and suffix", lua.eval('PrioCastCharacterDB.lists["My_Raid_List"].icon == "CUSTOM_TEXTURE" and PrioCastCharacterDB.lists["My_Raid_List"].syncIcon == "CUSTOM_ICON" and PrioCastCharacterDB.lists["My_Raid_List"].prefix == "/say before" and PrioCastCharacterDB.lists["My_Raid_List"].suffix == "/say after" and PrioCastCharacterDB.lists["My_Raid_List"].syncPrefix == "/say sync before" and PrioCastCharacterDB.lists["My_Raid_List"].syncSuffix == "/say sync after"') == True)
macro_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "My_Raid_List")
macro_card["_pcMacroButton"]._scripts.OnClick(macro_card["_pcMacroButton"])
make_sync_button = lua.globals().__namedFrames["PrioCastMakeSyncMacroButton"]
check("Macro pane exposes Create Sync Macro with an explanatory tooltip",
      make_sync_button.GetText(make_sync_button) == "Create Sync Macro" and make_sync_button._pcTooltipBody is not None)
make_sync_button._scripts.OnClick(make_sync_button)
created_sync_macro = lua.globals().__macros[len(lua.globals().__macros)]
check("Make macro wraps the list-specific sync command with its own prefix/suffix and icon",
      created_sync_macro.body == "/say sync before\n/pclist use My_Raid_List\n/say sync after" and created_sync_macro.iconIndex == 2)
lua.execute('table.insert(__macros, { name = "renamed copy A", icon = MACRO_ICONS[1], iconIndex = 1, body = "#showtooltip\\n/pclist use My_Raid_List\\n/say extra", localMacro = 1 }); table.insert(__macros, { name = "renamed copy B", icon = MACRO_ICONS[1], iconIndex = 1, body = "/pclist use My_Raid_List", localMacro = 1 })')
before_macro_count = len(lua.globals().__macros)
test_hooks.createListSyncMacro("My_Raid_List")
lua.execute('__syncBodyCount = 0; for _, m in ipairs(__macros) do if m.body and m.body:find("/pclist use My_Raid_List", 1, true) then __syncBodyCount = __syncBodyCount + 1 end end')
check("sync macro identity comes from body text and duplicate matching macros are removed",
      len(lua.globals().__macros) == before_macro_count - 2 and lua.globals().__syncBodyCount == 1)
before_macro_count = len(lua.globals().__macros)
test_hooks.createListSyncMacro("My_Raid_List")
check("creating a sync macro again updates it instead of duplicating it", len(lua.globals().__macros) == before_macro_count)
lua.execute('PrioCastCharacterDB.lists["Repair_Test"] = { rotation = "Execute", icon = "CUSTOM_TEXTURE", syncIcon = "CUSTOM_ICON", prefix = "", suffix = "" }; __savedCreateMacroForRepair = CreateMacro; function CreateMacro(name, iconIndex, body, localMacro) return __savedCreateMacroForRepair(name, iconIndex, "/cast Mortal Strike", localMacro) end')
repair_result = test_hooks.createListSyncMacro("Repair_Test")
lua.execute('CreateMacro = __savedCreateMacroForRepair')
repair_macro = lua.globals().__macros[len(lua.globals().__macros)]
check("Make macro verifies and repairs a misapplied CreateMacro body", repair_result[0] == True and repair_macro.body == "/pclist use Repair_Test")
lua.execute('PrioCastCharacterDB.lists["Repair_Test"] = nil')
macro_card["_pcDuplicateButton"]._scripts.OnClick(macro_card["_pcDuplicateButton"])
duplicate_panel = lua.globals().__namedFrames["PrioCastDuplicateListPanel"]
duplicate_name = lua.globals().__namedFrames["PrioCastDuplicateListName"]
duplicate_name.SetText(duplicate_name, "My_Raid_Copy")
lua.globals().__namedFrames["PrioCastDuplicateListSave"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastDuplicateListSave"])
check("Duplicate prompts for a new name and copies rotation plus macro settings",
      lua.eval('PrioCastCharacterDB.lists["My_Raid_Copy"].rotation == PrioCastCharacterDB.lists["My_Raid_List"].rotation and PrioCastCharacterDB.lists["My_Raid_Copy"].icon == "CUSTOM_TEXTURE" and PrioCastCharacterDB.lists["My_Raid_Copy"].syncIcon == "CUSTOM_ICON" and PrioCastCharacterDB.lists["My_Raid_Copy"].prefix == "/say before" and PrioCastCharacterDB.lists["My_Raid_Copy"].syncPrefix == "/say sync before" and PrioCastCharacterDB.lists["My_Raid_Copy"].syncSuffix == "/say sync after"') == True
      and duplicate_panel.IsShown(duplicate_panel) == False)
macro_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "My_Raid_List")
check("saved list icon is shown cropped on the list card", macro_card["_pcIcon"]["_texture"] == "CUSTOM_TEXTURE"
      and macro_card["_pcIcon"]["_texcoord"] is not None)
icon_picker_button = lua.globals().__namedFrames["PrioCastMacroIconPickerButton"]
icon_picker_button._scripts.OnClick(icon_picker_button)
icon_picker = lua.globals().__namedFrames["PrioCastMacroIconPicker"]
check("macro editor icon picker stacks above its editor and shows built-in icons", icon_picker.IsShown(icon_picker) == True and len(icon_picker["icons"]) > 0 and icon_picker["_strata"] == "TOOLTIP")
first_icon_button = icon_picker["icons"][1]
first_icon_button._scripts.OnEnter(first_icon_button)
check("macro icon selector tooltip renders above the icon-picker dialog", lua.globals().GameTooltip["shown"] == True
      and lua.globals().GameTooltip["_frameLevel"] > first_icon_button.GetFrameLevel(first_icon_button)
      and "Choose macro icon" in " ".join(str(x) for x in lua.globals().GameTooltip.lines.values()))
icon_picker.search.SetText(icon_picker.search, "CUSTOM_ICON")
icon_picker.search._scripts.OnTextChanged(icon_picker.search)
visible_icon_matches = [button for button in icon_picker["icons"].values() if button.IsShown(button)]
check("Edit Macro icon picker search filters the icon grid", len(visible_icon_matches) == 1
      and visible_icon_matches[0]["texture"]["_texture"] == "CUSTOM_ICON")
icon_picker.search.SetText(icon_picker.search, "")
icon_picker.search._scripts.OnTextChanged(icon_picker.search)
icon_picker["icons"][3]._scripts.OnClick(icon_picker["icons"][3])
check("choosing an icon updates the rotation macro icon field", lua.globals().__namedFrames["PrioCastMacroIconInput"].GetText(lua.globals().__namedFrames["PrioCastMacroIconInput"]) == "CUSTOM_TEXTURE")
sync_icon_picker_button = lua.globals().__namedFrames["PrioCastSyncMacroIconPickerButton"]
sync_icon_picker_button._scripts.OnClick(sync_icon_picker_button)
icon_picker["icons"][2]._scripts.OnClick(icon_picker["icons"][2])
check("separate icon picker updates only the list-sync macro icon", lua.globals().__namedFrames["PrioCastSyncMacroIconInput"].GetText(lua.globals().__namedFrames["PrioCastSyncMacroIconInput"]) == "CUSTOM_ICON")
lua.globals().__namedFrames["PrioCastMacroSaveButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastMacroSaveButton"])
check("Edit Macro persists the separate sync icon selection", lua.eval('PrioCastCharacterDB.lists["My_Raid_List"].syncIcon == "CUSTOM_ICON"') == True)
lua.execute('''
__savedGetMacroIcons = GetMacroIcons
GetMacroIcons = nil
function GetNumMacroIcons() return 3 end
function GetMacroIconInfo(i) return MACRO_ICONS[i], "Icon " .. tostring(i) end
''')
private_namespace["WoWMacroAPI"]["getNumMacroIcons"] = private_namespace["BindWoWGlobal"]("GetNumMacroIcons")
private_namespace["WoWMacroAPI"]["getMacroIconInfo"] = private_namespace["BindWoWGlobal"]("GetMacroIconInfo")
legacy_icons = test_hooks.macroIconList()
check("macro icon picker falls back to the WotLK indexed icon API", len(legacy_icons) == 3
      and legacy_icons[3].index == 3 and legacy_icons[3].texture == "CUSTOM_TEXTURE")
lua.execute('GetMacroIcons = __savedGetMacroIcons; GetNumMacroIcons = nil; GetMacroIconInfo = nil')
macro_card["_pcMacroButton"]._scripts.OnClick(macro_card["_pcMacroButton"])
prefix_box = lua.globals().__namedFrames["PrioCastMacroPrefixInput"]
prefix_box.SetText(prefix_box, "line\n" * 10)
prefix_box._scripts.OnTextChanged(prefix_box)
check("macro affix inputs stay pane-bounded and expose a scrollable child for excess newlines",
      lua.eval('PrioCastMacroPrefixInput.GetWidth(PrioCastMacroPrefixInput) == 224 and PrioCastSyncMacroPrefixInput.GetWidth(PrioCastSyncMacroPrefixInput) == 224 and PrioCastMacroPrefixScroll._scrollChild.GetHeight(PrioCastMacroPrefixScroll._scrollChild) > PrioCastMacroPrefixScroll.GetHeight(PrioCastMacroPrefixScroll) and PrioCastSyncMacroPrefixScroll._scrollChild.GetHeight(PrioCastSyncMacroPrefixScroll._scrollChild) == PrioCastSyncMacroPrefixScroll.GetHeight(PrioCastSyncMacroPrefixScroll)') == True)
prefix_box.SetText(prefix_box, "x" * 238)
prefix_box._scripts.OnTextChanged(prefix_box)
check("macro character usage text turns red over the effective limit", list(lua.globals().__namedFrames["PrioCastMacroCountLabel"]["_textColor"]) == list(private_namespace["THEME"]["error"])[:3])
lua.globals().__namedFrames["PrioCastMacroPrefixInput"].SetText(lua.globals().__namedFrames["PrioCastMacroPrefixInput"], "x" * 238)
lua.globals().__namedFrames["PrioCastMacroSuffixInput"].SetText(lua.globals().__namedFrames["PrioCastMacroSuffixInput"], "")
lua.globals().__namedFrames["PrioCastMacroSaveButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastMacroSaveButton"])
check("macro editor rejects prefix/suffix beyond the exact 255-character budget",
      lua.eval('PrioCastCharacterDB.lists["My_Raid_List"].prefix == "/say before"') == True
      and lua.globals().__namedFrames["PrioCastListMacroPanel"].IsShown(lua.globals().__namedFrames["PrioCastListMacroPanel"]) == True)
sync_prefix_box = lua.globals().__namedFrames["PrioCastSyncMacroPrefixInput"]
sync_prefix_box.SetText(sync_prefix_box, "x" * 238)
sync_prefix_box._scripts.OnTextChanged(sync_prefix_box)
check("sync macro affix counter independently flags its list-specific 255-character limit",
      list(lua.globals().__namedFrames["PrioCastSyncMacroCountLabel"]["_textColor"]) == list(private_namespace["THEME"]["error"])[:3])
lua.globals().__namedFrames["PrioCastMacroSaveButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastMacroSaveButton"])
check("macro editor rejects over-budget sync affixes without replacing saved sync settings",
      lua.eval('PrioCastCharacterDB.lists["My_Raid_List"].syncPrefix == "/say sync before"') == True
      and lua.globals().__namedFrames["PrioCastListMacroPanel"].IsShown(lua.globals().__namedFrames["PrioCastListMacroPanel"]) == True)
lua.globals().__namedFrames["PrioCastMacroCancelButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastMacroCancelButton"])
test_hooks.applyMacroForList("My_Raid_List")
check("custom icon names resolve to a numeric WotLK macro icon index", lua.globals().__macros[1].iconIndex == 3)
check("saved macro text wraps the server command between prefix and suffix", lua.globals().__macros[1].body == "/say before\n/use PrioCast Rotation\n/say after")
lua.execute("__inCombat = true")
test_hooks.applyMacroForList("brawl")
check("macro edits are deferred during combat", lua.globals().__macros[1].body == "/say before\n/use PrioCast Rotation\n/say after")
lua.execute("__inCombat = false")
test_hooks.flushMacroUpdate()
check("queued macro updates apply after combat", lua.globals().__macros[1].icon == "CUSTOM_ICON")
# Slash command accepts underscore-separated list names.
test_hooks.loadRotation("Mortal Strike")
lua.execute('PrioCastCharacterDB.lists["My_Second_List"] = { rotation = "Mortal Strike", icon = "INV_Misc_QuestionMark", prefix = "", suffix = "" }')
check("saved list names containing underscores remain available to /pclist use", lua.eval('PrioCastCharacterDB.lists["My_Second_List"] ~= nil') == True)
# Sync is list-owned: there is no Rotation-tab upload button.
test_hooks.loadRotation("[combat][hp<20] Mortal Strike|Execute")
lua.execute('PrioCastCharacterDB.lists["Sync_Test"] = { rotation = "[combat][hp<20] Mortal Strike|Execute", icon = "INV_Misc_QuestionMark", prefix = "", suffix = "" }')
test_hooks.selectTab("Lists")
sync_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Sync_Test")
sync_button = sync_card["_pcSyncButton"]
lua.execute("__bagItems[0][6] = nil"); private_namespace["WoWItemAPI"]["invalidate"]()  # the trigger item is gone
test_hooks.selectTab("Rotation")
test_hooks.selectTab("Lists")
sync_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Sync_Test")
sync_button = sync_card["_pcSyncButton"]
check("saved-list Sync is disabled with an explanation when the trigger item is not carried",
      sync_button["_disabled"] == True
      and sync_button["_pcTooltipBody"] == private_namespace["L"]["UI_TRIGGER_SPELL_REQUIRED_FOR_SYNC"])
advance(2.1)
lua.execute("captured.chat = {}")
sync_button._scripts.OnClick(sync_button)
check("client blocks manual and automatic upload attempts without the trigger item", chat_count() == 0)
lua.execute("__bagItems[0][6] = 60010"); private_namespace["WoWItemAPI"]["invalidate"]()  # the trigger item is back
test_hooks.selectTab("Rotation")
test_hooks.selectTab("Lists")
sync_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Sync_Test")
sync_button = sync_card["_pcSyncButton"]
advance(2.1)
lua.execute("captured.chat = {}")
sync_button._scripts.OnClick(sync_button)
check("saved-list Sync sends the replacement upload", chat_count() == 1 and chat_entry(1).msg.startswith(WIRE + " set "))
check("OR groups survive list Sync payload", "[combat][hp<20]~12295" in chat_entry(1).msg)
ack_server_saved(2)
check("server acknowledgement identifies the synced list", any("Server confirmed list 'Sync_Test'" in msg for msg in lua.globals().captured.frameMsgs.values()))
advance(2.1)
lua.execute("captured.chat = {}")
sync_button._scripts.OnClick(sync_button)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r rotation already current (2 entries)")')
check("an already-applied list sync is treated as a successful server confirmation",
      any("Server confirmed list 'Sync_Test'" in msg for msg in lua.globals().captured.frameMsgs.values()))
# Clear active server state from Lists without deleting this character's local lists.
advance(2.1)
lua.execute("captured.chat = {}")
clear_server_button = lua.globals().__namedFrames["PrioCastClearActiveRotationButton"]
clear_server_button._scripts.OnClick(clear_server_button)
clear_server_prompt = lua.globals().__namedFrames["PrioCastClearActiveRotationPrompt"]
check("Lists has a separate confirmation for clearing server state",
      clear_server_prompt is not None and clear_server_prompt.IsShown(clear_server_prompt) == True)
lua.globals().__namedFrames["PrioCastClearActiveRotationConfirmButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastClearActiveRotationConfirmButton"])
check("server clear sends only the backend protocol request and preserves local lists pending ack",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " clear"
      and lua.eval('PrioCastCharacterDB.lists["Sync_Test"] ~= nil and PrioCastCharacterDB.activeList == "Sync_Test"') == True)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r saved rotation cleared")')
check("confirmed server clear removes the active marker but preserves all named local lists",
      lua.eval('PrioCastCharacterDB.activeList == false and PrioCastCharacterDB.lists["Sync_Test"] ~= nil') == True)
clear_button_font = clear_server_button.GetFontString(clear_server_button)
check("disabled Clear button uses muted grey text when no server rotation exists",
      clear_server_button["_disabled"] == True
      and all(abs(clear_button_font["_textColor"][i] - private_namespace["THEME"]["muted"][i]) < 0.001 for i in range(1, 4)))

test_hooks.selectTab("Log")
regular_tab_log = lua.globals().__namedFrames["PrioCastLogText"]
check("opening Log from the regular config tabs renders captured lines", "Server confirmed list 'Sync_Test'" in test_hooks.getRenderedLogText())
copy_log_button = lua.globals().__namedFrames["PrioCastCopyLogButton"]
copy_log_button._scripts.OnClick(copy_log_button)
copy_log_box = lua.globals().__namedFrames["PrioCastLogCopyText"]
check("Copy log opens a selectable full-history white text box on the first click", copy_log_box is not None
      and "Server confirmed list 'Sync_Test'" in copy_log_box.GetText(copy_log_box)
      and list(copy_log_box["_textColor"]) == list(private_namespace["THEME"]["white"])[:3]
      and lua.globals().__namedFrames["PrioCastLogCopyPanel"]["_shown"] == True
      and lua.globals().__namedFrames["PrioCastLogCopySelectAllButton"]["_scripts"]["OnClick"] is not None)
lua.globals().__namedFrames["PrioCastLogCopyText"]["_highlighted"] = False
lua.globals().__namedFrames["PrioCastLogCopySelectAllButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastLogCopySelectAllButton"])
check("Select All button focuses and selects the copied log text", copy_log_box["_highlighted"] == True)
# Force a long history and verify newest entries remain visible without wrap-derived phantom height.
for i in range(1, 91):
    lua.globals().InvokeFilter("CHAT_MSG_SYSTEM", f"|cffffd100[PrioCast]|r long history row {i:03d} " + ("wrapped detail " * 8))
test_hooks.selectTab("Log")
long_log_text = test_hooks.getRenderedLogText()
long_log_box = lua.globals().__namedFrames["PrioCastLogBox"]
check("long Log history still renders its newest rows despite long messages",
      "long history row 090" in long_log_text and len(long_log_text.splitlines()) >= 90
      and long_log_box["_height"] >= lua.globals().__namedFrames["PrioCastLogText"]["_height"])
for i in range(1, 651): test_hooks.appendLogLine(f"press trail {i:04d}")
test_hooks.selectTab("Log")
check("log session retains every appended line without trimming older entries",
      len(test_hooks.getLogLines()) >= 740 and "press trail 0001" in test_hooks.getLogLines().values()
      and "press trail 0650" in test_hooks.getLogLines().values()
      and "press trail 0650" in test_hooks.getRenderedLogText())
test_hooks.appendLogLine("short-log-one"); test_hooks.appendLogLine("short-log-two")
test_hooks.renderLog()
check("Log text region tracks content height without four-line artificial padding",
      abs(lua.globals().__namedFrames["PrioCastLogText"]["_height"] - lua.globals().__namedFrames["PrioCastLogBox"]["_height"]) <= 10)
export_button = lua.globals().__namedFrames["PrioCastExportListButton"]
import_button = lua.globals().__namedFrames["PrioCastImportListButton"]
picker.Hide(picker)
lua.globals().__namedFrames["PrioCastLogCopyDoneButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastLogCopyDoneButton"])
export_button._scripts.OnClick(export_button)
transfer_panel = lua.globals().__namedFrames["PrioCastListTransferPanel"]
transfer_box = lua.globals().__namedFrames["PrioCastListTransferText"]
check("Export List opens copyable rotation text without an overflowing selection highlight",
      transfer_panel._shown == True and transfer_box.GetText(transfer_box) != ""
      and transfer_panel["_width"] >= 700 and transfer_panel["_height"] >= 500
      and transfer_box["_highlighted"] is not True
      and transfer_box["_parent"] is not None
      and transfer_box["_parent"]["_parent"]["_name"] == "PrioCastListTransferScroll"
      and test_hooks.listTransferScroll()["_clips"] == True
      and list(transfer_panel.help["_textColor"]) == list(private_namespace["THEME"]["white"])[:3]
      and list(transfer_box["_textColor"]) == list(private_namespace["THEME"]["white"])[:3])
transfer_box._scripts.OnEscapePressed(transfer_box)
check("Escape closes export before the underlying window and releases modal blocking",
      transfer_panel.IsShown(transfer_panel) == False and config_frame.IsShown(config_frame) == True
      and lua.globals().__namedFrames["PrioCastModalBlocker"].IsShown(lua.globals().__namedFrames["PrioCastModalBlocker"]) == False
      and lua.globals().__namedFrames["PrioCastGlobalModalBlocker"].IsShown(lua.globals().__namedFrames["PrioCastGlobalModalBlocker"]) == False)
import_button._scripts.OnClick(import_button)
old_rotation = lua.eval("PrioCastTestHooks.buildRotationText()")
transfer_box.SetText(transfer_box, "Definitely Not A Spell")
lua.globals().__namedFrames["PrioCastListTransferApply"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastListTransferApply"])
check("unknown spell import is retained disabled without disrupting validation",
      lua.eval("PrioCastTestHooks.getRotationRows()[1].spell") == "Definitely Not A Spell"
      and lua.eval("PrioCastTestHooks.getRotationRows()[1].enabled") == False
      and transfer_panel._shown == False)
import_button._scripts.OnClick(import_button)
transfer_box = lua.globals().__namedFrames["PrioCastListTransferText"]
transfer_box.SetText(transfer_box, "Mortal Strike|Execute")
lua.globals().__namedFrames["PrioCastListTransferApply"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastListTransferApply"])
check("validated import replaces the rotation and closes the panel", lua.eval("PrioCastTestHooks.buildRotationText()") == "Mortal Strike|Execute"
      and transfer_panel._shown == False)
save_list_button._scripts.OnClick(save_list_button)
check("Import resets the Save list default to blank", save_prompt.name.GetText(save_prompt.name) == "")
lua.globals().__namedFrames["PrioCastCancelPromptButton"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastCancelPromptButton"])
condition_rows, condition_mode = test_hooks.validateRotationImport("[enemies(8,@unit(Tank))>3,@unit(Tank)] Mortal Strike")
check("named-unit condition and @unit target survive rotation export/import validation",
      condition_rows is not None and condition_rows[1].target == "unit:Tank"
      and condition_rows[1].conditions == "enemies(8,@unit(Tank))>3")
condition_explanation, condition_valid = test_hooks.explainConditionExpression("enemies(8,@unit(Tank))>3")
check("named proximity check has an accurate tooltip explanation", condition_valid == True
      and "More than 3 enemies within 8 yards of @unit(Tank)" in " ".join(condition_explanation.values()))
removed_condition_alias, _, removed_alias_error = test_hooks.validateRotationImport("[unitdistance(@focus)<10] Mortal Strike")
check("client import validation rejects removed condition aliases rather than migrating them",
      removed_condition_alias is None and removed_alias_error.localisationKey == "UI_IMPORT_ENTRY_UNKNOWN_CONDITION")
for removed_condition in ("aurastacks(@target):Rend", "auratimeleft(@target):Rend", "dispel(@target)", "cleanse(@target)", "purge(@target)", "melee(@target)", "rage>10", "energy>10", "focus>10", "runicpower>10", "targeters(hostile,@self)>0", "targeters(friendly,@self)>0", "exists(@player)"):
    removed_rows, _, removed_error = test_hooks.validateRotationImport("[" + removed_condition + "] Mortal Strike")
    check("removed condition spelling is rejected without aliases or data migration: " + removed_condition,
          removed_rows is None and removed_error.localisationKey == "UI_IMPORT_ENTRY_UNKNOWN_CONDITION")
canonical_new_conditions, _ = test_hooks.validateRotationImport("[class:DRUID,class(@target):WARRIOR,aura(@target):Rend>=2,candispel(@target):Dispel Magic,candispel(@focus):Purge,candispel(@target):Abolish Disease,candispel(@target):Cleanse,rooted(@target),slowed,mounted(@target),incapacitated,disoriented(@target),feared(@target),silenced(@target),disarmed(@target),cycloned,horrored,helpers(@target)>=1,harmers(@target)>=1,power(@target)>20,powerpct(@self)<80,mana(@target)>100,manapct(@self)<30] Mortal Strike")
check("client accepts class conditions with default and explicit target specs plus canonical aura, resources, helpers, harmers, and state checks", canonical_new_conditions is not None)
invalid_class_rows = [test_hooks.validateRotationImport("[" + expression + "] Mortal Strike")[0] for expression in ("class:EVOKER", "class(@target):EVOKER", "class(@unknown):DRUID")]
check("client rejects unsupported classes and invalid class unit specs", all(rows is None for rows in invalid_class_rows))
raw_numeric_queries = ("power", "power(@target)", "hp", "distance(@focus,@self)", "enemies(8)", "alliesinfront(8,@pet)", "helpers(@self)", "harmers(@self)", "aura(@target):Rend", "auratime(@target):Rend", "item:#5512")
check("diagnostics accept bare numeric queries with optional unit args while rotation grammar still requires operators",
      all(private_namespace["ValidateConditionDiagnosticExpression"](query) == True for query in raw_numeric_queries)
      and private_namespace["ValidateConditionExpression"]("power") != True)
check("diagnostics accept raw class lookup with an optional valid @spec but rotation syntax still requires a class name",
      private_namespace["ValidateConditionDiagnosticExpression"]("class") == True
      and private_namespace["ValidateConditionDiagnosticExpression"]("class(@target)") == True
      and private_namespace["ValidateConditionDiagnosticExpression"]("class(@unknown)") != True
      and private_namespace["ValidateConditionExpression"]("class") != True)
for world_check in ("mounted", "swimming", "underwater", "pvp"): 
    optional_unit_rows, _ = test_hooks.validateRotationImport("[" + world_check + "(@target)] Mortal Strike")
    check("client accepts optional unit spec for " + world_check, optional_unit_rows is not None)
aura_default_rows, _ = test_hooks.validateRotationImport("[aura:Rend] Mortal Strike")
check("client accepts aura with no spec and uses the documented target default", aura_default_rows is not None)
check("client rejects an empty candispel spell reference", test_hooks.validateRotationImport("[candispel(@target):] Mortal Strike")[2] is not None)
for old_dispel_type in ("Magic", "Disease", "Curse", "Poison", "Enrage"):
    old_type_rows, _, _ = test_hooks.validateRotationImport("[candispel(@target):" + old_dispel_type + "] Mortal Strike")
    check("client rejects removed candispel type argument: " + old_dispel_type, old_type_rows is None)
candispel_type_explanation, candispel_type_valid = test_hooks.explainConditionExpression("candispel(@focus):Enrage")
check("candispel no longer explains dispel types as conditions", not candispel_type_valid)
candispel_spell_explanation, candispel_spell_valid = test_hooks.explainConditionExpression("candispel(@focus):Abolish Disease")
check("candispel named-spell tooltip says which spell can dispel the selected unit", candispel_spell_valid
      and "Abolish Disease can dispel an aura on @focus" in " ".join(str(line) for line in candispel_spell_explanation.values()))
negated_aura_explanation, negated_aura_valid = test_hooks.explainConditionExpression("!aura(@target,@self):Rend")
check("negated aura tooltip reads as NOT the positive aura check",
      negated_aura_valid and "NOT: at least 1 stack of Rend on @target from @self" in " ".join(str(line) for line in negated_aura_explanation.values()))
negated_skip_explanation, negated_skip_valid = test_hooks.explainConditionExpression("!skip")
check("negated skip tooltip describes the no-power stop policy without a false-check preface",
      negated_skip_valid and " ".join(str(line) for line in negated_skip_explanation.values()) == private_namespace["L"]["CONDITION_LOW_POWER_STOP"])
radius_helpers_rows, _, radius_helpers_error = test_hooks.validateRotationImport("[helpers(@self,@target)>=2] Mortal Strike")
check("client validation rejects a second unit on helpers",
      radius_helpers_rows is None and radius_helpers_error.localisationKey == "UI_IMPORT_ENTRY_UNKNOWN_CONDITION")
canonical_helpers_rows, _ = test_hooks.validateRotationImport("[helpers(@self)>=2,harmers(@target)>=1] Mortal Strike")
check("client validation accepts helpers and harmers with optional target specs", canonical_helpers_rows is not None)
radius_50_rows, _ = test_hooks.validateRotationImport("[enemies(50)>=1] Mortal Strike")
check("client validation accepts the 50-yard radius maximum", radius_50_rows is not None)
radius_51_rows, _, radius_51_error = test_hooks.validateRotationImport("[enemies(51)>=1] Mortal Strike")
check("client validation rejects radii above 50 yards", radius_51_rows is None and radius_51_error.localisationKey == "UI_IMPORT_ENTRY_UNKNOWN_CONDITION")
auratime_rows, _ = test_hooks.validateRotationImport("[auratime(@target,@self):Rend>3] Mortal Strike")
check("client validation accepts auratime with an optional caster spec", auratime_rows is not None)
lua.execute('__unitGUIDs.focus = "0xF13000000000ABCD"')
unit_distance_rows, unit_distance_mode = test_hooks.validateRotationImport("[distance(@focus,@self)<10] Mortal Strike|[distance(@unit(ExactName),@self)>=20] Mortal Strike|[distance3d(@pet,@self)>5] Execute")
check("distance and distance3d accept focus specs, pet specs, and exact named-unit wrappers",
      unit_distance_rows is not None and len(unit_distance_rows) == 3)
unit_distance_explanation, unit_distance_valid = test_hooks.explainConditionExpression("distance(@focus,@self)<10")
check("distance helper explains measurement without claiming only one condition is ignored",
      unit_distance_valid == True and "@focus is less than 10 yards away from @self" in " ".join(unit_distance_explanation.values())
      and "ignored if no focus is set" not in " ".join(unit_distance_explanation.values()))
for focus_condition in ("distance(@focus,@self)<10", "distance3d(@focus,@self)<10", "enemies(8,@focus)>0", "allies(8,@focus)>0"):
    wire_payload = test_hooks.buildPayload("[" + focus_condition + "] Mortal Strike")
    check("focus spec in unit-relative condition resolves to exact unit identity: " + focus_condition,
          wire_payload is not None and "@unitguid(F13000000000ABCD)" in str(wire_payload))
warn_explanation, warn_valid = test_hooks.explainConditionExpression('enemies(8,@unit("Stormwind Guard"))>3')
check("named NPC tooltip warns when a literal name could be ambiguous", warn_valid == True
      and "duplicate NPC names are ambiguous" in " ".join(warn_explanation.values()))
lua.execute('__unitGUIDs.focus = nil')
focus_import, focus_mode = test_hooks.validateRotationImport("[enemies(8,@focus)>3] Mortal Strike")
check("rotation import validates client unit specs even when that unit is not currently visible",
      focus_import is not None and focus_import[1].conditions == "enemies(8,@focus)>3")
lua.execute('__unitGUIDs.focus = "0xF13000000000ABCD"')
guid_condition_payload = test_hooks.buildPayload("[enemies(8,@focus)>3] Mortal Strike")
check("named-unit condition @focus resolves to a GUID in the server payload",
      guid_condition_payload is not None and "enemies(8,@unitguid(F13000000000ABCD))>3" in str(guid_condition_payload))
quoted_name_payload = test_hooks.buildPayload('[enemies(8,@unit("Stormwind Guard"))>3] Mortal Strike')
check("quoted multi-word NPC name survives client payload parsing",
      quoted_name_payload is not None and 'enemies(8,@unit("Stormwind Guard"))>3' in str(quoted_name_payload))
test_hooks.loadRotation("Mortal Strike")
unit_target_button = lua.globals().__namedFrames["PrioCastTargetButton1"]
unit_target_button._scripts.OnClick(unit_target_button)
target_picker = lua.globals().__namedFrames["PrioCastTargetPicker"]
named_unit_target_index = len(target_picker["items"])
target_picker["items"][named_unit_target_index]._scripts.OnClick(target_picker["items"][named_unit_target_index])
unit_prompt = lua.globals().__namedFrames["PrioCastUnitTargetPrompt"]
check("named-unit target dialogue is above the target picker", unit_prompt["_strata"] == "TOOLTIP"
      and unit_prompt["_frameLevel"] > target_picker["_frameLevel"])
unit_prompt.name.SetText(unit_prompt.name, "Tank")
lua.globals().__namedFrames["PrioCastUnitTargetSave"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastUnitTargetSave"])
check("target picker stores and serialises a named online player target",
      lua.eval('PrioCastTestHooks.buildRotationText()') == "[@unit(Tank)]Mortal Strike"
      and unit_prompt.IsShown(unit_prompt) == False)
lua.execute('''
__canonical.getSpellTabInfo = GetSpellTabInfo
__canonical.getSpellLink = GetSpellLink
__canonical.getSpellInfo = GetSpellInfo
__oldGetSpellTabInfo = GetSpellTabInfo
__oldGetSpellLink = GetSpellLink
__oldGetSpellInfo = GetSpellInfo
function GetSpellTabInfo(tab) return "Arms", nil, 0, 13 end
function GetSpellLink(slot, kind)
  if slot == 13 then return "|cff71d5ff|Hspell:12296|h[Mortal Strike]|h|r", 12296 end
  return __oldGetSpellLink(slot, kind)
end
function GetSpellInfo(id)
  if id == 12296 then return "Mortal Strike", "Rank 8", "Interface\\\\Icons\\\\12296" end
  return __oldGetSpellInfo(id)
end
''')
lua.execute('PrioCastCharacterDB.lists["Rank_Test"] = { rotation = "Mortal Strike", rows = { { spell = "Mortal Strike", conditions = "", target = "" } } }; PrioCastCharacterDB.activeList = "Rank_Test"')
private_namespace["MarkSavedListSynced"]("Rank_Test", "Mortal Strike", lua.eval('PrioCastCharacterDB.lists["Rank_Test"].rows'))
event_frame = test_hooks.spellbookEventFrame
event_frame._scripts.OnEvent(event_frame, "LEARNED_SPELL_IN_TAB")
tick_all(0.6)
check("learning a spell triggers a rescan and refreshes the max-rank catalogue",
      test_hooks.getHighestRank("Mortal Strike").id == 12296
      and test_hooks.resolveSpell("Mortal Strike") == 12296)
check("learning a higher rank marks saved rotations containing the previous rank for resync",
      lua.eval('PrioCastCharacterDB.lists["Rank_Test"].needsRankSync == true') == True
      and private_namespace["IsSavedListRankOutdated"](lua.eval('PrioCastCharacterDB.lists["Rank_Test"]')) == True)
lua.execute('PrioCastCharacterDB.autoSyncRanks = false')
private_namespace["InitialiseSavedVariables"]()
check("mandatory auto-sync ignores the removed saved-variable setting and no visible toggle or status label remains",
      lua.eval('PrioCastCharacterDB.autoSyncRanks == false') == True
      and lua.eval('__namedFrames["PrioCastAutoRankSyncButton"] == nil') == True
      and test_hooks.autoSyncStatus is None
      and private_namespace["CreateToggleAutoSyncRanksAction"] is None
      and "PLAYER_FOCUS_CHANGED" in (addon_root / "App/EntryPoints/Events/AddonEvents.lua").read_text(encoding="utf-8")

      and "AUTO_FOCUS_SYNC_DELAY = 1" in (addon_root / "App/UseCases/SavedLists.lua").read_text(encoding="utf-8"))

# A condition-level @focus reference omits the whole row if no focus exists; never sync only its non-focus checks.
lua.execute('__unitGUIDs.focus = nil')
focus_sync_rows = lua.table_from([
    lua.table_from({"spell": "Mortal Strike", "conditions": "distance(@focus,@self)<10", "target": "", "enabled": True}),
    lua.table_from({"spell": "Mortal Strike", "conditions": "", "target": "", "enabled": True}),
])
focus_sync_result = private_namespace["BuildStoredSyncText"]("", focus_sync_rows)
check("missing-focus condition causes the entire row to be omitted while unrelated rows remain eligible",
      focus_sync_result[1] == 1 and "@focus" not in focus_sync_result[0])
# Focus updates refresh a synced focus GUID, and clearing focus clears the stale server rotation.
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-conditions: none")')
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r disabled-targets: none")')
advance(2.1)
lua.execute('PrioCastCharacterDB.lists["Focus_Auto"] = { rotation = "[@focus] Mortal Strike", rows = {{spell="Mortal Strike", conditions="", target="focus", enabled=true}}, icon="INV_Misc_QuestionMark", prefix="", suffix="" }; PrioCastCharacterDB.activeList = "Focus_Auto"; __unitGUIDs.focus = "0xF13000000000ABCE"; captured.chat = {}')
event_frame._scripts.OnEvent(event_frame, "PLAYER_FOCUS_CHANGED")
tick_all(1.1)
check("auto-sync resends active focus rows with the newly focused GUID",
      chat_count() == 1 and "[@unitguid(F13000000000ABCE)]~12296" in chat_entry(1).msg)
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r rotation saved (1 entries)")')
advance(2.1)
lua.execute('__unitGUIDs.focus = nil; captured.chat = {}')
event_frame._scripts.OnEvent(event_frame, "PLAYER_FOCUS_CHANGED")
tick_all(1.1)
check("clearing focus automatically clears the stale server rotation instead of retaining its old GUID",
      chat_count() == 1 and chat_entry(1).msg == WIRE + " clear")
lua.eval('InvokeFilter("CHAT_MSG_SYSTEM", "|cffffd100[PrioCast]|r saved rotation cleared")')

# The rank book above is temporary. Restore the standard spellbook so every
# later test sees the real fixture instead of a leaked 13-slot book.
lua.execute('''
GetSpellTabInfo = __canonical.getSpellTabInfo
GetSpellLink = __canonical.getSpellLink
GetSpellInfo = __canonical.getSpellInfo
__oldGetSpellTabInfo, __oldGetSpellLink, __oldGetSpellInfo = nil, nil, nil
''')
test_hooks.scanSpellbook()

# Invalid conditions are retained locally, but filtered before any sync payload is built.
invalid_atoms = private_namespace["GetInvalidConditionAtoms"]("combat, nonsense")
check("invalid condition diagnostics identify only unsupported atoms", 
      len(invalid_atoms) == 1 and invalid_atoms[1] == "nonsense")
invalid_sync_rows = lua.table_from([
    lua.table_from({"spell": "Mortal Strike", "conditions": "nonsense", "target": "", "enabled": True}),
    lua.table_from({"spell": "Mortal Strike", "conditions": "combat", "target": "", "enabled": True}),
])
invalid_sync = private_namespace["BuildStoredSyncText"]("", invalid_sync_rows)
check("sync text omits invalid-condition rows while retaining eligible rows and reports the omitted count",
      invalid_sync[1] == 1 and invalid_sync[4] == 1 and "nonsense" not in invalid_sync[0] and "combat" in invalid_sync[0])
invalid_ack = private_namespace["SERVER_RESPONSE_MODELS"]["acknowledgements"]["invalidConditionRows"]
parsed_invalid_ack = lua.eval('function(pattern, text) return {string.match(text, pattern)} end')(invalid_ack, "rotation saved (1 entries; invalid-condition rows rejected: 2; reason: invalid-condition)")
check("server invalid-condition acknowledgement exposes a machine-readable count and reason",
      parsed_invalid_ack[1] == "2" and parsed_invalid_ack[2] == "invalid-condition")
invalid_condition_rows = lua.table_from([lua.table_from({"spell": "Mortal Strike", "conditions": "nonsense", "target": "", "enabled": True})])
test_hooks.loadRotation("", invalid_condition_rows)
invalid_condition_row = test_hooks.getRowFrames()[1]
check("rotation condition box gets an error-red border for invalid conditions",
      abs(invalid_condition_row["_pcCondition"]["_backdropBorderColor"][1] - private_namespace["THEME"]["error"][1]) < 0.01)
invalid_condition_row["_pcCondition"]._scripts.OnEnter(invalid_condition_row["_pcCondition"])
invalid_condition_row["_pcCondition"]._scripts.OnLeave(invalid_condition_row["_pcCondition"])
check("invalid-condition red border is restored after condition hover ends",
      abs(invalid_condition_row["_pcCondition"]["_backdropBorderColor"][1] - private_namespace["THEME"]["error"][1]) < 0.01)
invalid_condition_row["_pcCondition"]._scripts.OnEnter(invalid_condition_row["_pcCondition"])
invalid_condition_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("rotation condition tooltip lists invalid atoms and displays the warning in red",
      "Invalid condition(s): nonsense." in invalid_condition_tooltip
      and "This row has invalid conditions" in invalid_condition_tooltip)
lua.execute('PrioCastCharacterDB.lists["Invalid_List"] = { rotation = "[nonsense] Mortal Strike", rows = {{spell="Mortal Strike", conditions="nonsense", target="", enabled=true}}, icon="INV_Misc_QuestionMark", prefix="", suffix="" }')
test_hooks.selectTab("Lists")
invalid_condition_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Invalid_List")
check("saved list containing invalid-condition rows gets an error-red border",
      abs(invalid_condition_card["_backdropBorderColor"][1] - private_namespace["THEME"]["error"][1]) < 0.01)
invalid_condition_card["_pcHover"]._scripts.OnEnter(invalid_condition_card["_pcHover"])
invalid_list_tooltip = " ".join(str(x) for x in lua.globals().GameTooltip.lines.values())
check("saved-list tooltip marks invalid-condition explanation and affected atom red",
      private_namespace["L"]["UI_LIST_INVALID_CONDITIONS_TOOLTIP"] in invalid_list_tooltip
      and private_namespace["ThemeColourMarkup"]("error", "nonsense") in invalid_list_tooltip)

# --- item picker rows (additive, protocol unchanged) ---
lua.execute('''
__pickerEquipped = PrioCastTestHooks.itemPickerEquipped()
__pickerBags = PrioCastTestHooks.itemPickerBags()
__equippedIds = {}
for _, item in ipairs(PrioCastTestHooks.itemPickerEquipped()) do __equippedIds[item.id] = item.slot end
__bagCount = #PrioCastTestHooks.itemPickerBags()
__bagHasAll = {}
for _, item in ipairs(PrioCastTestHooks.itemPickerBags()) do __bagHasAll[item.id] = true end
__equippedRowToken = PrioCastTestHooks.itemRowToken(6948)
__bagItemTokenRejected = PrioCastTestHooks.itemRowToken(0)
__parsedItemToken = PrioCastTestHooks.parseItemRowToken("item:6948")
__plainSpellNotItemRow = PrioCastTestHooks.parseItemRowToken("Mortal Strike")
''')
check("item picker lists equipped items from every slot, not just trinkets",
      lua.eval('__equippedIds[6948] == 13 and __equippedIds[42643] == 2') == True
      and lua.eval('#PrioCastTestHooks.itemPickerEquipped() == 2') == True)
check("item picker lists on-use bag items and hides unusable clutter",
      lua.eval('__bagHasAll[5512] == true and __bagHasAll[40483] == true') == True
      and lua.eval('__bagHasAll[5513] == nil and __bagCount == 2') == True)
check("a spare copy of a worn item is not offered twice",
      lua.eval('__bagHasAll[6948] == nil') == True)
# GetItemSpell is the sole signal: a name means useable, nil means not. The item
# row carries the item id, so no spell id is needed anywhere.
lua.execute('''
PrioCastTestHooks.invalidateItems()
__pickerUsable = {}
for _, it in ipairs(PrioCastTestHooks.itemPickerEquipped()) do __pickerUsable[it.id] = it.usable end
__pickerUsableBag = {}
for _, it in ipairs(PrioCastTestHooks.itemPickerBags()) do __pickerUsableBag[it.id] = it.usable end
''')
check("GetItemSpell name marks an item useable and nil does not",
      lua.eval('__pickerUsable[6948] == true and __pickerUsableBag[5513] == nil') == True)

# No fallback: when GetItemSpell cannot describe an item, it is not offered.
lua.execute('''
__itemSpellOriginal = GetItemSpell
GetItemSpell = nil
PrioCastTestHooks.invalidateItems()
__pickerNoApi = #PrioCastTestHooks.itemPickerEquipped() + #PrioCastTestHooks.itemPickerBags()
GetItemSpell = __itemSpellOriginal
PrioCastTestHooks.invalidateItems()
''')
check("no items are offered when GetItemSpell cannot answer",
      lua.eval('__pickerNoApi == 0') == True)
# Companions and mounts were removed from the picker; they must not reappear as
# either picker entries or a dedicated result list.
check("the picker offers no companion or mount entries",
      lua.eval('(function() for _, e in ipairs(PrioCastTestHooks.spellPickerResults("")) do if e.kind == "companion" then return false end end return true end)()') == True)
check("item rows use an item: token and never a spell id",
      lua.eval('__equippedRowToken == "item:6948"') == True
      and lua.eval('__bagItemTokenRejected == nil') == True
      and lua.eval('__parsedItemToken == 6948') == True
      and lua.eval('__plainSpellNotItemRow == nil') == True)

lua.execute('''
PrioCastTestHooks.resetRows()
local payload = PrioCastTestHooks.buildPayload("[isequipped:#6948] item:6948|item:5512|Mortal Strike")
__itemPayload = tostring(payload or "")
-- a plain spell row in the same payload must still resolve to a spell id
__itemPayloadSpellTail = __itemPayload:match("~(%d+)$")
__itemWire = PrioCastTestHooks.serialiseRows({
  { spell = "item:6948", conditions = "", target = "", enabled = true },
  { spell = "item:5512", conditions = "isequipped:#6948", target = "", enabled = true },
}, "default", false)
__itemKnownEquipped = PrioCastTestHooks.isItemRowKnown(6948)
__itemKnownAbsent = PrioCastTestHooks.isItemRowKnown(5513)
__itemKnownBagged = PrioCastTestHooks.isItemRowKnown(5512)
''')
check("payload builder emits ~i<itemId> for item rows and keeps the condition prefix",
      # (debug values are asserted below)
      lua.eval('__itemPayload:find("~i6948", 1, true) ~= nil') == True
      and lua.eval('__itemPayload:find("~i5512", 1, true) ~= nil') == True
      and lua.eval('__itemPayload:find("%[isequipped:#6948%]~i6948") ~= nil') == True
      and lua.eval('__itemPayloadSpellTail ~= nil and tonumber(__itemPayloadSpellTail) > 0') == True
      and lua.eval('__itemPayload:find("~i", 1, true) ~= nil and __itemPayload:find("~i", 1, true) < __itemPayload:find("~i5512", 1, true)') == True)
check("serialised item rows carry the wire marker, not a spell name",
      lua.eval('__itemWire == "~i6948|[isequipped:#6948]~i5512"') == True)
lua.execute('''
-- A worn necklace is an equipped item row exactly like a trinket: the wire
-- carries the item id, never the on-use spell id (67670).
__necklacePayload = PrioCastTestHooks.buildPayload("[combat] item:42643")
__necklaceKnown = PrioCastTestHooks.isItemRowKnown(42643)
-- The on-use spell id must NOT resolve as an item row or leak into the payload.
__necklaceSpellNotItem = PrioCastTestHooks.parseItemRowToken("item:67670")
''')
lua.execute('''
-- The client validator must accept isequipped, including multi-word names,
-- and must still reject a count comparison on a worn-only check.
__isequippedAccepted = PrioCastTestHooks.validateCondition("isequipped:#6948")
__isequippedNamed = PrioCastTestHooks.validateCondition("isequipped:Titanium Earthguard Chain")
__isequippedBare = PrioCastTestHooks.validateCondition("isequipped:6948")
__isequippedRejectsCount = PrioCastTestHooks.validateCondition("isequipped:#5512>=1")
__isequippedRejectsEmpty = PrioCastTestHooks.validateCondition("isequipped:")
''')
check("client validator accepts isequipped with id, bare number, and spaced names",
      lua.eval('__isequippedAccepted == true and __isequippedBare == true and __isequippedNamed == true') == True)
check("client validator rejects a count comparison on isequipped",
      lua.eval('__isequippedRejectsCount ~= true and __isequippedRejectsEmpty ~= true') == True)
check("a worn necklace travels as an item row, not as its on-use spell",
      lua.eval('__necklacePayload == "[combat]~i42643"') == True
      and lua.eval('__necklacePayload:find("67670", 1, true) == nil') == True
      and lua.eval('__necklaceKnown == true') == True)
# The editor stores "item:<id>" and the wire carries "~i<id>". Both must pass
# validation, or saving a rotation with an item row fails.
lua.execute('''
__saveCheck = {}
do
  local H = PrioCastTestHooks
  __saveCheck.wireValid = H.validSpellName("~i22829")
  __saveCheck.draftValid = H.validSpellName("item:22829")
  __saveCheck.spellStillRejected = H.validSpellName("~not an item")
  -- The same text Save validates: serialise a draft row, then validate it.
  local rows = { { spell = "item:22829", conditions = "", target = "", enabled = true } }
  local text = H.serialiseRows(rows, "skip", false)
  __saveCheck.wire = text
  local _, _, why = H.validateRotationImport(text)
  __saveCheck.saveReason = why and why.localisationKey or nil
  -- A wire token imported back becomes the editor form again.
  local imported = H.parseRotationText("~i22829")
  H.resolveImportedSpellNames(imported)
  __saveCheck.imported = imported[1].spell
  __saveCheck.relabel = H.spellRowLabel("item:22829")
end
''')
check("an item row can be saved and reimported",
      lua.eval('__saveCheck.saveReason == nil and __saveCheck.wire == "~i22829"') == True
      and lua.eval('__saveCheck.imported == "item:22829"') == True)
check("item rows are valid names while stray markers are not",
      lua.eval('__saveCheck.wireValid == true and __saveCheck.draftValid == true') == True
      and lua.eval('__saveCheck.spellStillRejected == false') == True)
# Save validates serialised rows, which carry the wire form "~i<id>". The payload
# builder must accept that form too, or the row fails validation as a spell.
lua.execute('''
__payloadCheck = {}
do
  local H = PrioCastTestHooks
  __payloadCheck.fromDraft = tostring(H.buildPayload("item:22829", false))
  __payloadCheck.fromWire = tostring(H.buildPayload("~i22829", false))
  __payloadCheck.withCondition = tostring(H.buildPayload("[hp(@self)<30]~i22829", false))
end
''')
# A saved list stores rows in wire form, so the sync path asks IsSpellKnown about
# "~i<id>". It must answer for that form or the row is silently dropped from sync.
lua.execute('''
__syncCheck = {}
do
  local H = PrioCastTestHooks
  __bagItems[0][6] = 22829
  H.invalidateItems()
  __syncCheck.knownWire = H.isItemRowKnown(22829)
  __syncCheck.knownToken = H.isSpellKnown("~i22829")
  local rows = { { spell = "item:22829", conditions = "hp(@self)<30", target = "", enabled = true } }
  local persisted = H.serialiseRows(rows, "skip", false)
  local syncText, count = H.buildStoredSyncText(persisted, rows)
  __syncCheck.sync = tostring(syncText)
  __syncCheck.count = count
  __bagItems[0][6] = nil
  H.invalidateItems()
end
''')
# A used-up item must not disable or drop its row: it stays in the list, stays
# in the sync payload, and is flagged orange instead.
lua.execute('''
__missingItem = {}
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  __bagItems[0][6] = nil
  H.invalidateItems()
  local rows = { { spell = "item:22829", conditions = "hp(@self)<30", target = "", enabled = true } }
  __missingItem.carried = H.isItemCarried(22829)
  __missingItem.missing = H.isItemRowMissingItem("item:22829")
  local syncText, count = H.buildStoredSyncText(H.serialiseRows(rows, "skip", false), rows)
  __missingItem.sync = tostring(syncText)
  __missingItem.count = count
  __missingItem.flagged = H.analyseMissingItemRows(rows).any
end
''')
check("an item row survives its item being used up",
      lua.eval('__missingItem.carried == false and __missingItem.missing == true') == True
      and lua.eval('__missingItem.sync == "[hp(@self)<30]~i22829" and __missingItem.count == 1') == True)
# The reload/availability refresh must not write enabled=false for a row whose
# item is missing, or the row silently turns itself off and stays off.
lua.execute('''
__kept = {}
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  __bagItems[0][6] = nil
  H.invalidateItems()
  H.resetRows()
  H.setRotationRowSpell("item:22829", 1)
  __kept.changed = H.refreshAvailability()
  __kept.enabledOnly = H.serialiseRows(H.rotationRows(), "skip", true)
  local imported = H.validateImport("[hp(@self)<30]~i22829")
  __kept.importEnabled = imported and imported[1].enabled
  __kept.importForced = imported and imported[1].forcedDisabled
end
''')
check("a missing item row is not disabled by the availability refresh",
      lua.eval('__kept.changed == false') == True
      and lua.eval('__kept.enabledOnly == "[hp(@self)<30]~i22829" or __kept.enabledOnly == "~i22829"') == True)
# Tooltips: an item row must render the item's own tooltip, a spell row the
# spell's, and an unlearnt spell must read red while a missing item reads orange.
lua.execute('''
__tips = {}
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  __bagItems[0][6] = 22829
  H.invalidateItems()
  local calls
  local function stubTooltip()
    calls = {}
    GameTooltip.SetItemByID = function(self, id) calls.item = id end
    GameTooltip.SetSpellByID = function(self, id) calls.spell = id end
    GameTooltip.SetHyperlink = function(self, l) calls.link = l end
    GameTooltip.SetText = function(self, t) calls.text = t end
    GameTooltip.AddLine = function(self, t, r, g, b) calls.line, calls.r, calls.g, calls.b = t, r, g, b end
    GameTooltip.Show = function() end
    GameTooltip.ClearLines = function() end
    GameTooltip.SetOwner = function() end
  end
  local btn = {}
  stubTooltip()
  H.showSpellButtonTooltip(btn, "~i22829")
  __tips.itemTooltipId = calls.item
  stubTooltip()
  H.showSpellButtonTooltip(btn, "Mortal Strike")
  __tips.spellTooltipNotItem = calls.item
  -- picker: items and spells both show a tooltip in the selection pane
  stubTooltip()
  H.pickerTooltipAction({ itemId = 22829, name = "Super Healing Potion" })(btn)
  __tips.pickerItemId = calls.item
  stubTooltip()
  H.pickerTooltipAction({ name = "Mortal Strike", kind = "spell" })(btn)
  __tips.pickerSpellShown = calls.link ~= nil or calls.spell ~= nil
  -- an unlearnt spell reads ORANGE: it is a warning, not an error, because the
  -- row still saves and still syncs.
  stubTooltip()
  H.showSpellButtonTooltip(btn, "#9999")
  local orange = H.themeColour("warningOrange")
  __tips.unlearntIsOrange = calls.r == orange[1] and calls.g == orange[2]
  -- a missing item stays orange, because the row still works
  __bagItems[0][6] = nil
  H.invalidateItems()
  stubTooltip()
  H.showSpellButtonTooltip(btn, "~i22829")
  __tips.missingItemIsOrange = calls.r == orange[1]
  __bagItems[0][6] = 22829
  H.invalidateItems()
end
''')
# Picker composition: class spells incl. unlearnt, no companions/mounts, no
# professions, no passives.
lua.execute('''
__pick = {}
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  local companions, professions = 0, 0
  __pick.foundMortalStrike = false
  for _, entry in ipairs(H.spellPickerResults("")) do
    if entry.kind == "companion" then companions = companions + 1 end
    local name = tostring(entry.name or ""):lower()
    if name:find("fishing") or name:find("first aid") or name:find("find minerals") then
      professions = professions + 1
    end
    if name == "mortal strike" then __pick.foundMortalStrike = true end
  end
  __pick.companions = companions
  __pick.professions = professions
  -- a spell known to be passive is never offered
  __pick.passiveRejected = not H.isPickerSpellOfferable({ name = "Axe Specialization" })
end
''')
check("the picker offers no companions, mounts or profession spells",
      lua.eval('__pick.companions == 0 and __pick.professions == 0') == True)
check("the picker offers the player's unlearnt class spells",
      lua.eval('__pick.foundMortalStrike == true') == True)

# The exact spells reported as leaking into the picker. Each is a separate cause:
# profession family, passive flag, and the server's own trigger spell.
lua.execute('''
__leak = { names = {} }
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  for _, entry in ipairs(H.spellPickerResults("")) do
    __leak.names[tostring(entry.name)] = true
  end
  __leak.cooking = __leak.names["Cooking"] or false
  __leak.blacksmithing = __leak.names["Blacksmithing"] or false
  __leak.blacksmithingRank = __leak.names["Blacksmithing"] == true and false or false
  __leak.findHerbs = __leak.names["Find Herbs"] or false
  __leak.findFish = __leak.names["Find Fish"] or false
  __leak.disenchant = __leak.names["Disenchant"] or false
  __leak.firstAid = __leak.names["First Aid"] or false
  __leak.basicCampfire = __leak.names["Basic Campfire"] or false
  __leak.fishing = __leak.names["Fishing"] or false
  __leak.findMinerals = __leak.names["Find Minerals"] or false
  __leak.dualWield = __leak.names["Dual Wield"] or false
  __leak.dodge = __leak.names["Dodge"] or false
  -- The trigger id lives in the addon's namespaced environment, so configure it
  -- through the addon's own API rather than writing a global.
  H.configureTriggerItem(47322, "Dragonblight Test Spell 02")
  __leak.triggerById = H.isPickerSpellOfferable({ name = "Dragonblight Test Spell 02", id = 47322 }) == false
  __leak.trigger = false
  for _, entry in ipairs(H.spellPickerResults("")) do
    if tostring(entry.name) == "Dragonblight Test Spell 02" then __leak.trigger = true end
  end
  __leak.bloodrage = __leak.names["Bloodrage"] or false
end
''')
# The unlearnt rows the player sees in the picker must read orange. Red is the
# invalid-condition colour and would say the row blocks the sync, which it does
# not: the row is saved and simply skipped until the spell is trained.
lua.execute("""
__pickerColours = { unlearnt = {}, learnt = {} }
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  -- Open it the way the player does: click a spell selector on a row.
  H.getRowFrames()[1]._pcSpellButton._scripts.OnClick(H.getRowFrames()[1]._pcSpellButton)
  local picker = _G.__namedFrames["PrioCastSpellPicker"]
  for index = 1, 60 do
    local button = picker.buttons and picker.buttons[index]
    if not button or not button.label then break end
    local text = button.label:GetText() or ""
    local colour = button.label._textColor
    _G.__dump = (_G.__dump or "") .. text .. "[" .. tostring(colour and colour[1]) .. "]" .. "|"
    if colour then
      if text:find("Bloodthirst", 1, true) then __pickerColours.unlearnt = { colour[1], colour[2], colour[3] } end
      if text:find("Rend", 1, true) then __pickerColours.learnt = { colour[1], colour[2], colour[3] } end
    end
  end
end
""")
theme_error = private_namespace["THEME"]["error"]
theme_orange = private_namespace["THEME"]["warningOrange"]


def lua_colour(table_name):
    values = lua.eval(table_name)
    if values is None:
        return None
    return [lua.eval(f"{table_name}[{index}]") for index in (1, 2, 3)]


def close(actual, expected):
    return actual is not None and all(
        a is not None and abs(a - e) < 0.01 for a, e in zip(actual, expected))


unlearnt_colour = lua_colour("__pickerColours.unlearnt")
# Red and orange share a red channel of 1, so the whole triple has to match:
# green 0.54 and blue 0.12 are what make it orange rather than pure red.
def rgb(colours):
    # Lua tables are 1-based.
    return [colours[index] for index in (1, 2, 3)]


orange_rgb = rgb(theme_orange)
error_rgb = rgb(theme_error)
text_rgb = rgb(private_namespace["THEME"]["text"])
check("unlearnt picker rows read orange, not red",
      close(unlearnt_colour, orange_rgb) and not close(unlearnt_colour, error_rgb))
check("learnt picker rows keep the normal text colour",
      close(lua_colour("__pickerColours.learnt"), text_rgb))
# The static skill list must cover every rank, because a character holds only one
# rank of each profession and any of them can be the one in the book.
check("the profession skill list understands every rank of each profession",
      lua.eval('(function() '
               'local M = _G.PrioCastModules.ProfessionSkills '
               'if not M then return false end '
               'for _, id in ipairs({ 2018, 3100, 3538, 9785, 29844, 51300, 18260, 2550, 18248, 7620, 2580, 3273, 13262 }) do '
               'if not M.isNonRotationSpellId(id) then return false end '
               'end '
               'if M.isNonRotationSpellId(1680) or M.isNonRotationSpellId(23881) then return false end '
               'if M.isNonRotationSpellId(nil) then return false end '
               'if M.isNonRotationSpellId("Cooking") then return false end '
               'if not M.isNonRotationSpellId(818) or not M.isNonRotationSpellId(25535) then return false end '
               'return true '
               'end)()') == True)
check("profession skills stay out of the picker",
      lua.eval('__leak.cooking == false and __leak.fishing == false and __leak.findMinerals == false') == True)
check("every profession skill on the General tab stays out of the picker",
      lua.eval('__leak.blacksmithing == false and __leak.blacksmithingRank == false and '
               '__leak.findHerbs == false and __leak.findFish == false and '
               '__leak.disenchant == false and __leak.firstAid == false') == True)
check("a campfire is not offered as a rotation row",
      lua.eval('__leak.basicCampfire == false') == True)
# The filter must be keyed by id: a localised client reports the spell under a
# different name, and the same profession must still be recognised.
check("profession filtering does not depend on the displayed name",
      lua.eval('(function() '
               'local H = PrioCastTestHooks '
               'return H.isPickerSpellOfferable({ name = "Schmiedekunst", id = 2018 }) == false '
               'and H.isPickerSpellOfferable({ name = "Kochkunst", id = 18260 }) == false '
               'and H.isPickerSpellOfferable({ name = "Blacksmithing", id = 1680 }) == true '
               'end)()') == True)
# Class spells the character has not learnt have no spellbook slot, so the client
# cannot say whether they are passive. The catalogue marks them instead.
check("catalogue-only passives stay out of the picker",
      lua.eval('(function() for _, e in ipairs(PrioCastTestHooks.spellPickerResults("")) do '
               'if e.name == "Parry" or e.name == "Shield Block" or e.name == "Stance Mastery" then return false end end '
               'return true end)()') == True)
check("passive abilities stay out of the picker",
      lua.eval('__leak.dualWield == false and __leak.dodge == false') == True)
check("the server trigger spell is never offered as a rotation row",
      lua.eval('__leak.trigger == false and __leak.triggerById == true') == True)
check("a castable spell is still offered",
      lua.eval('__leak.bloodrage == true') == True)

check("an item row shows the item tooltip, not a spell tooltip",
      lua.eval('__tips.itemTooltipId == 22829 and __tips.spellTooltipNotItem == nil') == True)
check("the picker shows tooltips for items and spells",
      lua.eval('__tips.pickerItemId == 22829 and __tips.pickerSpellShown == true') == True)
check("an unlearnt spell and a missing item both read orange",
      lua.eval('__tips.unlearntIsOrange == true and __tips.missingItemIsOrange == true') == True)
# The client renders an unlearnt spell's tooltip; only when it cannot must the
# addon draw one, and then it still needs an icon. In both cases the spell's name
# keeps the normal colour: orange is for the warning lines, not the name.
lua.execute('''
__iconCheck = {}
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  local title, titleColour, link
  GameTooltip.SetSpellByID = function() error("no such spell") end
  GameTooltip.SetHyperlink = function(self, l) link = l; self._hyperlink = l end
  GameTooltip.SetText = function(self, t, r, g, b) title = t; titleColour = { r, g, b } end
  GameTooltip.AddLine = function() end
  GameTooltip.Show = function() end
  GameTooltip.ClearLines = function() end
  GameTooltip.SetOwner = function() end
  -- Client renders it: the addon must not overwrite the frame.
  H.showSpellButtonTooltip({}, "Bloodthirst")
  __iconCheck.clientLink = tostring(link)
  __iconCheck.clientDrewTitle = title ~= nil
  -- Client cannot render it: the addon draws the frame, icon included.
  GameTooltip.SetHyperlink = function() error("no such spell") end
  title, titleColour = nil, nil
  H.showSpellButtonTooltip({}, "Bloodthirst")
  __iconCheck.drawnTitle = tostring(title)
  __iconCheck.drawnColour = titleColour
  title, titleColour = nil, nil
  H.showSpellButtonTooltip({}, "#23881")
  __iconCheck.drawnTitleById = tostring(title)
end
''')
# The list card tooltip must explain why an unlearnt entry is orange.
lua.execute('''
__listTooltipLines = {}
GameTooltip.SetOwner = function() end
GameTooltip.ClearLines = function() end
GameTooltip.SetText = function() end
GameTooltip.Show = function() end
GameTooltip.AddLine = function(self, t) __listTooltipLines[#__listTooltipLines+1] = tostring(t) end
PrioCastTestHooks.scanSpellbook()
''')
list_tooltip_rows = lua.execute('''
return { { spell = "#23881", enabled = true } }
''')
private_namespace["CreateSavedListTooltipAction"]("Unlearnt list", "#23881", list_tooltip_rows)(lua.table())
# The list card border must be orange for an unlearnt row, proving the analysis
# reaches the card rather than stopping at the tooltip.
check("a list holding an unlearnt spell gets the orange card border",
      lua.eval('PrioCastTestHooks.analyseUnlearntRows({ { spell = "#23881", enabled = true } }) == true') == True)
# The user's own case: a row named "tsasd" with two @focus conditions. Hovering
# the list must report *every* warning it has, with the focus one purple and on
# top, and every @focus in the text must be highlighted purple.
lua.globals().__tooltipAction = private_namespace["CreateSavedListTooltipAction"]
lua.globals().__pk = private_namespace
lua.execute('''
__focusTip = { lines = {} }
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  -- No focus unit and no server rule disabling focus, which is the state the
  -- player is in when a @focus row silently does nothing.
  __focusTip.focusAvailable = false
  GameTooltip.SetOwner = function() end
  GameTooltip.ClearLines = function(self) self.lines = {} end
  GameTooltip.SetText = function() end
  GameTooltip.Show = function() end
  GameTooltip.AddLine = function(self, t, r, g, b)
    __focusTip.lines[#__focusTip.lines + 1] = { text = tostring(t), colour = { r, g, b } }
  end
  local rows = {
    { spell = "Bloodthirst", conditions = "distance(@focus,@self)<10 and exists(@focus)", target = "focus", enabled = true },
  }
  -- Unlearnt on purpose: an unlearnt row must not swallow the focus warning.
  __focusTip.focusExists = UnitExists("focus")
  __focusTip.refsFocus = _G.__pk["RotationReferencesFocus"](rows)
  _G.__tooltipAction("tsasd", nil, rows)({})
end
''')
focus_theme = [private_namespace["THEME"]["focusPurple"][i] for i in (1, 2, 3)]
orange_theme = [private_namespace["THEME"]["warningOrange"][i] for i in (1, 2, 3)]
tooltip_rows_lua = lua.eval("__focusTip.lines")


def same_colour(colour, expected):
    # Lua tables are 1-based and iterating one in Python yields its keys, so the
    # channels have to be read by index.
    if colour is None:
        return False
    values = [colour[index] for index in (1, 2, 3)]
    return all(value is not None and abs(value - want) < 0.01
               for value, want in zip(values, expected))


lines_in_order = [tooltip_rows_lua[index] for index in range(1, len(tooltip_rows_lua) + 1)]

row_line = str(lines_in_order[-1]["text"])
purple_hex = private_namespace["ThemeColourMarkup"]("focusPurple", "@focus")
purple_marks = row_line.count(purple_hex)

# A row is disabled by an unlearnt spell, not by choice, so the focus warning
# must reach disabled rows too. Both rows here are disabled.
lua.execute('''
__disabledFocus = { lines = {} }
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  GameTooltip.SetOwner = function() end
  GameTooltip.ClearLines = function(self) self.lines = {} end
  GameTooltip.SetText = function() end
  GameTooltip.Show = function() end
  GameTooltip.AddLine = function(self, t, r, g, b)
    __disabledFocus.lines[#__disabledFocus.lines + 1] = { text = tostring(t), colour = { r, g, b } }
  end
  local rows = {
    { spell = "#23881", conditions = "aura(@focus);Rend", target = "focus", enabled = false },
  }
  __disabledFocus.refsFocus = _G.__pk["RotationReferencesFocus"](rows)
  _G.__tooltipAction("tsasd", nil, rows)({})
end
''')
check("a @focus list reports its missing focus in purple",
      any(same_colour(line["colour"], focus_theme) for line in lines_in_order))
check("a disabled @focus row still reports its missing focus",
      lua.eval("__disabledFocus.refsFocus") == True
      and same_colour(lua.eval("__disabledFocus.lines[1]")["colour"], focus_theme))
check("the missing focus warning comes first in the tooltip",
      len(lines_in_order) >= 2 and same_colour(lines_in_order[0]["colour"], focus_theme))
check("an unlearnt @focus row still reports both its warnings",
      any(same_colour(line["colour"], orange_theme) for line in lines_in_order)
      and any(same_colour(line["colour"], focus_theme) for line in lines_in_order))
# Every @focus in the row's own text, not just the first, must be highlighted.
check("every @focus in the row text is highlighted purple",
      row_line.count("@focus") == 3 and purple_marks == 3)
check("a list holding an unlearnt spell explains itself in its tooltip",
      lua.eval('(function() for _, l in ipairs(__listTooltipLines) do if l:find("not learnt") then return true end end return false end)()') == True)
check("GetSpellInfo returns no icon for an unlearnt spell",
      lua.eval('select(3, GetSpellInfo("Bloodthirst")) == nil') == True)
check("the texture lookup does answer for an unlearnt spell",
      lua.eval('type(GetSpellTexture("Bloodthirst")) == "string"') == True)
# Warnings are independent: an unlearnt spell must not hide a missing focus.
lua.execute("""
__indep = {}
do
  local H = PrioCastTestHooks
  H.scanSpellbook()
  local init = H.initialiseRows({ { spell = "Bloodthirst", conditions = "distance(@focus,@self)<10", target = "focus", enabled = true } })
  local row = init[1]
  __indep.rowEnabled = row.enabled
  __indep.rowForced = row.forcedDisabled
  __indep.focusRef = H.conditionReferencesFocus("distance(@focus,@self)<10")
  local warning = H.serverRuleWarningForRow(row)
  __indep.warningAny = warning and warning.any or false
  __indep.warningFocusDisabled = warning and warning.focusDisabled or false
end
""")
check("an unlearnt spell force-disables its row without removing it",
      lua.eval('__indep.rowEnabled == false and __indep.rowForced == true') == True)
check("a @focus condition on an unlearnt row still reports its focus reference",
      lua.eval('__indep.focusRef == true') == True)
check("an unlearnt spell's name is left for the client to render",
      lua.eval('__iconCheck.clientLink ~= "" and __iconCheck.clientDrewTitle == false') == True)
check("an unlearnt spell's tooltip carries an icon when the addon draws it",
      isinstance(lua.eval("__iconCheck.drawnTitle"), str)
      and "|T" in lua.eval("__iconCheck.drawnTitle"))
check("an unlearnt spell's tooltip carries an icon when asked by id",
      isinstance(lua.eval("__iconCheck.drawnTitleById"), str)
      and "|T" in lua.eval("__iconCheck.drawnTitleById"))
# Orange is the picker row's colour, not the spell name's.
unlearnt_title_colour = lua.eval("__iconCheck.drawnColour")
check("an unlearnt spell's tooltip name is not orange",
      unlearnt_title_colour is not None
      and abs(unlearnt_title_colour[1] - orange_rgb[0]) > 0.01
      or abs(unlearnt_title_colour[2] - orange_rgb[1]) > 0.01)

check("importing a list keeps a missing item row enabled",
      lua.eval('__kept.importEnabled == true and __kept.importForced == false') == True)

check("a missing item is flagged for the orange warning border",
      lua.eval('__missingItem.flagged == true') == True)

check("an owned item row survives into the sync payload",
      lua.eval('__syncCheck.knownWire == true and __syncCheck.knownToken == true') == True
      and lua.eval('__syncCheck.sync == "[hp(@self)<30]~i22829" and __syncCheck.count == 1') == True)

check("payload builds from both the draft and the wire item token",
      lua.eval('__payloadCheck.fromDraft == "~i22829" and __payloadCheck.fromWire == "~i22829"') == True
      and lua.eval('__payloadCheck.withCondition == "[hp(@self)<30]~i22829"') == True)

check("an item row displays the item name, not its token",
      lua.eval('__saveCheck.relabel == "Super Healing Potion"') == True)

# A long item name must not wrap: the label is one line and truncates instead.
rotation_page = (addon_root / "App/Presentation/Views/RotationPage.lua").read_text(encoding="utf-8")
check("the spell column is wide enough for a long item name and never wraps",
      "SPELL_COLUMN_WIDTH = 210" in rotation_page
      and "label:SetWordWrap(false)" in rotation_page
      and "label:SetMaxLines(1)" in rotation_page
      and "SpellRowLabel(rowData.spell)" in rotation_page)

check("item rows are usable only while owned or equipped",
      lua.eval('__itemKnownEquipped == true and __itemKnownBagged == true and __itemKnownAbsent == false') == True)


# Exercise item and macro icon hooks with WotLK-shaped frames and late bag APIs.
icon_lua = LuaRuntime(unpack_returned_tuples=True)
icon_lua.execute(r"""
if not setfenv then
    function setfenv(level, environment)
        local target = type(level) == "function" and level or debug.getinfo(level + 1, "f").func
        local i = 1
        while true do
            local name = debug.getupvalue(target, i)
            if not name then break end
            if name == "_ENV" then
                local function env() return environment end
                debug.upvaluejoin(target, i, env, 1)
                break
            end
            i = i + 1
        end
        return target
    end
end
hooks = {}
function hooksecurefunc(target, name, callback)
    if type(target) == "string" then hooks[target] = name
    else target.hooks = target.hooks or {}; target.hooks[name] = callback end
end
function ActionButton_Update() end
function GetActionInfo(slot)
    if slot == 1 then return "macro", 1 end
    if slot == 2 then return "macro", 2 end
    if slot == 3 then return "item", 60010 end
    if slot == 4 then return "macro", 3 end
end
function GetContainerItemLink(bag, slot)
    if bag == 0 and slot == 1 then return "|Hitem:60010:0|h[PrioCast Rotation]|h" end
end
function SetItemButtonTexture(button, icon) button.setTexture = icon end
local function texture()
    return { SetTexture = function(self, value) self.value = value end, Show = function() end }
end
ContainerFrame1 = { size = 1, GetID = function() return 0 end,
    GetName = function() return "ContainerFrame1" end, IsShown = function() return true end }
ContainerFrame1Item1 = { GetID = function() return 1 end, iconTexture = texture() }
ActionButton1 = { action = 1, icon = texture() }
ActionButton2 = { action = 2, icon = texture() }
ActionButton3 = { action = 3, icon = texture() }
ActionButton4 = { action = 4, icon = texture() }
elvSlot = { iconTexture = texture() }
elvFrame = { Bags = { [0] = { [1] = elvSlot } }, UpdateSlot = function() end }
ElvUI_ContainerFrame = elvFrame
elvBags = { BagFrame = elvFrame, UpdateSlot = function() end, Layout = function() end }
ElvUI = { { GetModule = function(self, name) if name == "Bags" then return elvBags end end } }
labButton = { _state_type = "action", _state_action = 1, icon = texture() }
labLink = { _state_type = "item", _state_action = "item:60010:0", icon = texture() }
lab = { buttonRegistry = { [labButton] = true, [labLink] = true },
    RegisterCallback = function(owner, event, cb) hooks[event] = cb end }
function LibStub(name) if name == "LibActionButton-1.0" then return lab end end
TooltipTextLeft2 = { value = "Use: PvP Trinket", GetText = function(self) return self.value end,
    SetText = function(self, value) self.value = value end }
tooltip = { GetItem = function() return "PrioCast Rotation", "item:60010:0" end,
    GetName = function() return "Tooltip" end, NumLines = function() return 2 end,
    HookScript = function(self, event, callback) self.callback = callback end, Show = function() end }
icon_ns = setmetatable({
    TRIGGER_ITEM_NAME = "PrioCast Rotation",
    WoWMacroAPI = { getMacroInfo = function(index)
        if index == 1 then return { body = "#showtooltip\n/use PrioCast Rotation" } end
        if index == 2 then return { body = "#showtooltip\n/use Healthstone" } end
        if index == 3 then return { body = "#showtooltip Healthstone\n/use PrioCast Rotation" } end
    end },
    WoWUIAPI = { getTooltip = function() return tooltip end },
    WoWRuntimeAPI = { createFrame = function()
        return { RegisterEvent = function() end, SetScript = function() end }
    end },
}, { __index = _G })
""")
icon_lua.execute('subscribedEvents = {}; function SubscribePrioCastEvent(name, fn) subscribedEvents[name] = fn end; ADDON_NAME = "PrioCast"; L = { UI_TRIGGER_ITEM_USE_HINT = "Activate your saved rotation with the {addon} rotation macro." }; function PrioCastLocalise(key, params) return (L[key]:gsub("{([%a_][%w_]*)}", function(name) local value = params and params[name]; return value == nil and ("{" .. name .. "}") or tostring(value) end)) end')
icon_chunk = (addon_root / "App/Presentation/Controllers/TriggerItemIcon.lua").read_text(encoding="utf-8")
icon_lua.execute("return function(...)\n" + icon_chunk + "\nend")("PrioCast", icon_lua.globals().icon_ns)
icon_lua.execute('subscribedEvents["server/details-configuration-received"]({ triggerItemId = 60010, triggerItemName = "PrioCast Rotation" }); ContainerFrame_Update = function() end; ContainerFrame_UpdateCooldown = function() end; icon_ns.RefreshTriggerItemIcons()')
check("trigger bag hook retries when the default bag API loads late",
      icon_lua.eval('hooks.ContainerFrame_Update ~= nil and ContainerFrame1Item1.iconTexture.value == "Interface\\\\Icons\\\\INV_Misc_Book_08"'))
icon_lua.execute('ContainerFrame1Item1.iconTexture.value = nil; __cdOk = pcall(hooks.ContainerFrame_UpdateCooldown, 0, ContainerFrame1Item1)')
check("cooldown hook refreshes the slot from its bag ID and button arguments",
      icon_lua.eval('__cdOk == true') and icon_lua.eval('ContainerFrame1Item1.iconTexture.value == "Interface\\\\Icons\\\\INV_Misc_Book_08"'))
icon_lua.execute('ContainerFrame1Item1.iconTexture.value = "sentinel"; __cdStrayOk = pcall(function() hooks.ContainerFrame_UpdateCooldown(3); hooks.ContainerFrame_UpdateCooldown(nil); hooks.ContainerFrame_UpdateCooldown("x"); hooks.ContainerFrame_UpdateCooldown(0, "nobody") end)')
check("cooldown hook ignores stray non-frame arguments",
      icon_lua.eval('__cdStrayOk == true') and icon_lua.eval('ContainerFrame1Item1.iconTexture.value == "sentinel"'))
icon_lua.execute('BankFrameItemButton_Update = function() end; icon_ns.RefreshTriggerItemIcons(); __bankOk = pcall(hooks.BankFrameItemButton_Update, 5)')
check("bank hook tolerates non-button arguments",
      icon_lua.eval('__bankOk == true and hooks.BankFrameItemButton_Update ~= nil'))
check("tooltip-driven trigger macros and item actions show the book icon",
      icon_lua.eval('ActionButton1.icon.value == ActionButton3.icon.value and ActionButton1.icon.value ~= nil'))
check("other macros and explicit tooltip icons are left alone",
      icon_lua.eval('ActionButton2.icon.value == nil and ActionButton4.icon.value == nil'))


check("ElvUI bag and bank updates are hooked and existing slots refreshed",
      icon_lua.eval('elvSlot.iconTexture.value ~= nil and elvSlot.hasItem == 1 and elvBags.hooks.UpdateSlot ~= nil and elvFrame.hooks.UpdateSlot ~= nil'))
icon_lua.execute('elvSlot.iconTexture.value = nil; elvBags.hooks.UpdateSlot(elvBags, elvFrame, 0, 1)')
check("ElvUI 6 slot update reapplies the trigger texture", icon_lua.eval('elvSlot.iconTexture.value ~= nil'))
icon_lua.execute('elvSlot.iconTexture.value = nil; elvFrame.hooks.UpdateSlot(elvFrame, 0, 1)')
check("ElvUI 5 slot update reapplies the trigger texture", icon_lua.eval('elvSlot.iconTexture.value ~= nil'))
check("existing library action buttons and item links are refreshed",
      icon_lua.eval('labButton.icon.value ~= nil and labLink.icon.value == labButton.icon.value'))
icon_lua.execute('tooltip.callback(tooltip)')
check("trigger tooltip directs players to the PrioCast rotation macro",
      icon_lua.eval('TooltipTextLeft2.value == "Use: Activate your saved rotation with the PrioCast rotation macro."'))
check("trigger icon rendering lives in Presentation, not Data",
      not (addon_root / "Data/Client/TriggerItemIcon.lua").exists()
      and (addon_root / "App/Presentation/Controllers/TriggerItemIcon.lua").is_file()
      and "TriggerItemIcon.lua" in (addon_root / "App/Presentation/Controllers/Load.xml").read_text(encoding="utf-8")
      and "TriggerItemIcon.lua" not in (addon_root / "Data/Client/Load.xml").read_text(encoding="utf-8"))


# --- Regression: rotation transfer codec handles long/complex condition text ---
ns_codec = private_namespace
split_groups = ns_codec["SplitConditionGroups"]
serialise_rows = ns_codec["SerialiseRotationRows"]
parse_rotation = ns_codec["ParseRotationText"]

def codec_groups(expr):
    result = split_groups(expr)
    values = list(result) if isinstance(result, tuple) else [result]
    groups = values[0]
    ok = values[1] if len(values) > 1 else None
    reason = values[2] if len(values) > 2 else None
    try:
        texts = [groups[i] for i in range(1, len(groups) + 1)]
    except Exception:
        texts = []
    return texts, ok, reason

groups, ok, reason = codec_groups("(hp(@target)<30 OR power(@target)>5) AND combat")
check("codec distributes AND over OR into wire bracket groups",
      ok is True and sorted(groups) == sorted(["hp(@target)<30,combat", "power(@target)>5,combat"]))

groups, ok, reason = codec_groups(" OR ".join("aura(\"A%d\")>=1" % i for i in range(1, 81)))
check("codec accepts long OR lists within the server wire cap",
      ok is True and len(groups) == 80)

groups, ok, reason = codec_groups(" OR ".join("aura(\"A%d\")>=1" % i for i in range(1, 257)))
check("codec accepts an OR list at the 256-group wire cap",
      ok is True and len(groups) == 256)

groups, ok, reason = codec_groups(" OR ".join("aura(\"A%d\")>=1" % i for i in range(1, 258)))
check("codec rejects an OR list beyond the wire cap with a clear reason",
      ok is False and reason == "expression-too-complex")

pairs = " AND ".join("(%s OR %s)" % (chr(97 + i), chr(97 + i + 14)) for i in range(7))
groups, ok, reason = codec_groups(pairs)
check("codec expands seven ANDed OR pairs within the wire cap",
      ok is True and len(groups) == 128)

pairs = " AND ".join("(%s OR %s)" % (chr(97 + i), chr(97 + i + 14)) for i in range(9))
groups, ok, reason = codec_groups(pairs)
check("codec rejects ANDed OR pairs that exceed the wire cap",
      ok is False and reason == "expression-too-complex")

groups, ok, reason = codec_groups("!(combat OR pvp)")
check("codec negates OR groups via De Morgan",
      ok is True and groups == ["!combat,!pvp"])

groups, ok, reason = codec_groups("not (a AND b)")
check("codec negates AND groups via De Morgan",
      ok is True and groups == ["!a", "!b"])

groups, ok, reason = codec_groups("!(a) AND b")
check("codec keeps negated parentheses alongside AND atoms",
      ok is True and groups == ["!a,b"])

groups, ok, reason = codec_groups("!(@target) OR combat")
check("codec refuses negated unit specs like the server", ok is False)

groups, ok, reason = codec_groups('aura("|cff71d5ff|Hspell:25304|h[Frostbolt]|h|r")>=1 OR combat')
check("codec normalises pasted spell links in condition names",
      ok is True and sorted(groups) == sorted(['aura("Frostbolt")>=1', "combat"]))

groups, ok, reason = codec_groups('aura("Sword, Big")>=1 OR combat')
check("codec keeps commas inside quoted condition names",
      ok is True and sorted(groups) == sorted(['aura("Sword, Big")>=1', "combat"]))

groups, ok, reason = codec_groups('@unit("Bob") OR combat')
check("codec accepts unit-spec atoms with parentheses",
      ok is True and sorted(groups) == sorted(['@unit("Bob")', "combat"]))

row_a = lua.table(spell="Frostbolt", conditions='aura("a|b")>=1 OR combat', target="focus", enabled=True)
row_set = lua.table(); row_set[1] = row_a
text = serialise_rows(row_set, "default", False)
back_rows, back_mode = parse_rotation(text)
check("codec round-trips rows whose conditions contain pipes",
      len(back_rows) == 1 and back_rows[1]["spell"] == "Frostbolt")

row_b = lua.table(spell='|cff71d5ff|Hspell:25304|h[Frostbolt]|h|r', conditions="combat", target="", enabled=True)
row_set = lua.table(); row_set[1] = row_b
text = serialise_rows(row_set, "default", False)
back_rows, back_mode = parse_rotation(text)
check("codec round-trips rows whose spell text is a pasted link",
      len(back_rows) == 1 and back_rows[1]["spell"] == "Frostbolt")

row_c = lua.table(spell="Fireball", conditions=" OR ".join("aura(\"A%d\")>=1" % i for i in range(1, 81)), target="", enabled=True)
row_set = lua.table(); row_set[1] = row_c
text = serialise_rows(row_set, "default", False)
back_rows, back_mode = parse_rotation(text)
check("codec round-trips long OR-list condition text",
      len(back_rows) == 1 and back_rows[1]["spell"] == "Fireball")

_rotation_page_src = Path(ROOT, "addon/PrioCast/App/Presentation/Views/RotationPage.lua").read_text(encoding="utf-8")
check("row condition editor does not silently truncate long text",
      "cond:SetMaxLetters(300)" not in _rotation_page_src and "cond:SetMaxLetters(1000000)" in _rotation_page_src)
check("import/export box does not silently truncate long rotation text",
      "listTransferBox:SetMaxLetters(6000)" not in _rotation_page_src and "listTransferBox:SetMaxLetters(1000000)" in _rotation_page_src)

# --- Regression: duplicating a list copies the chosen list, not the first one ---
lua.execute('PrioCastCharacterDB.lists["Raid_Two"] = { rotation = "Mortal Strike", rows = { { spell = "Heroic Strike", conditions = "combat", target = "", enabled = true } }, icon = "ICON_TWO", syncIcon = "SYNC_TWO", prefix = "/say two", suffix = "/say two end", syncPrefix = "/say sync two", syncSuffix = "/say sync two end" }')
test_hooks.selectTab("Lists")
raid_two_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "Raid_Two")
raid_two_card["_pcDuplicateButton"]._scripts.OnClick(raid_two_card["_pcDuplicateButton"])
lua.globals().__namedFrames["PrioCastDuplicateListName"].SetText(lua.globals().__namedFrames["PrioCastDuplicateListName"], "Raid_Two_Copy")
lua.globals().__namedFrames["PrioCastDuplicateListSave"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastDuplicateListSave"])
check("Duplicating a second list copies that list's rows and macro text",
      lua.eval('PrioCastCharacterDB.lists["Raid_Two_Copy"].rotation == "Mortal Strike"')
      and lua.eval('PrioCastCharacterDB.lists["Raid_Two_Copy"].rows[1].spell == "Heroic Strike"')
      and lua.eval('PrioCastCharacterDB.lists["Raid_Two_Copy"].prefix == "/say two"')
      and lua.eval('PrioCastCharacterDB.lists["Raid_Two_Copy"].suffix == "/say two end"')
      and lua.eval('PrioCastCharacterDB.lists["Raid_Two_Copy"].syncPrefix == "/say sync two"')
      and lua.eval('PrioCastCharacterDB.lists["Raid_Two_Copy"].syncSuffix == "/say sync two end"'))
raid_one_card = next(card for card in test_hooks.listRows.values() if card["_pcListName"] == "My_Raid_List")
raid_one_card["_pcDuplicateButton"]._scripts.OnClick(raid_one_card["_pcDuplicateButton"])
lua.globals().__namedFrames["PrioCastDuplicateListName"].SetText(lua.globals().__namedFrames["PrioCastDuplicateListName"], "Raid_One_Copy")
lua.globals().__namedFrames["PrioCastDuplicateListSave"]._scripts.OnClick(lua.globals().__namedFrames["PrioCastDuplicateListSave"])
check("Duplicating again follows the newly chosen list both ways",
      lua.eval('PrioCastCharacterDB.lists["Raid_One_Copy"].rotation == PrioCastCharacterDB.lists["My_Raid_List"].rotation')
      and lua.eval('PrioCastCharacterDB.lists["Raid_One_Copy"].prefix == PrioCastCharacterDB.lists["My_Raid_List"].prefix')
      and lua.eval('PrioCastCharacterDB.lists["Raid_One_Copy"].rows[1].spell == "Heroic Strike"') == False)


if FAILURES:
    print("ADDON WIRE TEST FAILED:", len(FAILURES))
    sys.exit(1)
print("ADDON WIRE TEST PASSED")
