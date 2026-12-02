-- Presentation button factory and shared button styling.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

-- Standard button factory: default to Blizzard's skinned panel button; pass
-- false as template for custom hit targets that draw their own visuals.
function CreateButton(parent, name, text, template)
	if template == nil then template = "UIPanelButtonTemplate" end
	if template == false then template = nil end
	local button = UI.CreateFrame("Button", name, parent, template)
	if text ~= nil and button.SetText then button:SetText(text) end
	return button
end

function CreateFlatCloseButton(parent, name)
	local button = UI.CreateFrame("Button", name, parent)
	button:SetSize(22, 22)
	button:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -7, -3)
	if button.SetFrameLevel and parent.GetFrameLevel then button:SetFrameLevel(parent:GetFrameLevel() + 30) end
	local icon = button:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	icon:SetPoint("CENTER", 0, 1); icon:SetText("X"); icon:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3]); ThemeFont(icon, 16, true)
	button:SetScript("OnEnter", function() icon:SetTextColor(THEME.dangerHover[1], THEME.dangerHover[2], THEME.dangerHover[3]) end)
	button:SetScript("OnLeave", function() icon:SetTextColor(THEME.accent[1], THEME.accent[2], THEME.accent[3]) end)
	button._pcIcon = icon
	if SetTooltip then SetTooltip(button, L.UI_CLOSE, L.UI_CLOSE_THIS_PANEL) end
	return button
end

function SetButtonAccent(button, text)
	button:SetText(text)
end
