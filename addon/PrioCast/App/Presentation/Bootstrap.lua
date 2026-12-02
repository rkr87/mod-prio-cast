-- Presentation service setup for the addon user interface.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

THEME = {
	bg = { 0.10, 0.10, 0.10, 0.96 }, bg2 = { 0.13, 0.13, 0.13, 1 }, bg3 = { 0.07, 0.07, 0.07, 1 },
	border = { 0.22, 0.22, 0.22, 1 }, accent = { 0.18, 0.62, 0.42 }, accentHover = { 0.30, 0.78, 0.56 },
	text = { 0.92, 0.92, 0.92 }, white = { 0.94, 0.94, 0.94 }, muted = { 0.55, 0.55, 0.55 }, gold = { 1, 0.82, 0 },
	conditionYellow = { 0.86, 0.86, 0.60 }, specGreen = { 0.31, 0.74, 0.66 }, operatorWhite = { 0.94, 0.94, 0.94 },
	comparatorBlue = { 0.61, 0.80, 0.91 }, definitionBlue = { 0.34, 0.62, 0.82 },
	accentEdge = { 0.13, 0.46, 0.31, 1 }, tooltipText = { 0.88, 0.9, 0.94 },
	danger = { 0.92, 0.48, 0.42 }, dangerHover = { 1, 0.45, 0.35 }, error = { 1, 0.3, 0.25 }, warning = { 1, 0.58, 0.54 }, warningOrange = { 1, 0.54, 0.12, 1 }, focusPurple = { 0.72, 0.42, 1, 1 },
	success = { 0.16, 0.78, 0.36 }, disabled = { 0.24, 0.24, 0.24 }, blockedFill = { 0.34, 0.075, 0.07, 1 }, blockedEdge = { 0.85, 0.22, 0.18, 1 },
	blockedText = { 1, 0.58, 0.54 }, serverLogText = { 0.94, 0.94, 0.94 },
	alpha = { opaque = 1, drag = 0.95 }, rowDragAlpha = 0.45,
}
local addonFolder = addonName
if type(addonFolder) ~= "string" or addonFolder == "" then addonFolder = "PrioCast" end
UITheme = _G.PrioCastModules.UITheme.new(THEME, addonFolder, WoWRuntimeAPI.createFrame, ClampNumber, WoWUIAPI.getTooltip)
ThemeFont, ThemeBackdrop = UITheme.ThemeFont, UITheme.ThemeBackdrop
ThemeColourMarkup = UITheme.ThemeColourMarkup
ThemeButton, SetThemeButtonActive = UITheme.ThemeButton, UITheme.SetThemeButtonActive
ThemeEditBox, AddHoverBorder = UITheme.ThemeEditBox, UITheme.AddHoverBorder
CreateFrame = UITheme.CreateFrame
