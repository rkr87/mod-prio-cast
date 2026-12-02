-- Presentation facade for frame factories, styling and composed widgets.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

UI = {
	ThemeFont = ThemeFont,
	ThemeColourMarkup = ThemeColourMarkup,
	ThemeButton = ThemeButton,
	SetThemeButtonActive = SetThemeButtonActive,
	ThemeEditBox = ThemeEditBox,
	AddHoverBorder = AddHoverBorder,
	CreateFrame = CreateFrame,
	CreateButton = CreateButton,
	CreateFlatCloseButton = CreateFlatCloseButton,
	SetTooltip = SetTooltip,
	StylePanel = StylePanel,
	CreateScrollFrame = CreateScrollFrame,
	SetScrollChild = SetScrollChild,
	CreateConditionAutocompleteView = CreateConditionAutocompleteView,
	GetTextCursorPosition = function(editBox)
		return editBox and editBox.GetCursorPosition and editBox:GetCursorPosition()
	end,
	SetTextCursorPosition = function(editBox, position)
		if editBox and editBox.SetCursorPosition then editBox:SetCursorPosition(position) end
	end,
}

if testHooks then testHooks.themeScrollBar = function(...) return ThemeScrollBar(...) end end
