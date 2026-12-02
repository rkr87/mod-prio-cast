-- Presentation scroll-frame factory and shared scroll styling.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateScrollFrame(parent, name, step)
	local scroll = UI.CreateFrame("ScrollFrame", name, parent, "UIPanelScrollFrameTemplate")
	ThemeScrollBar(scroll)
	EnableWheelScroll(scroll, step)
	return scroll
end

function SetScrollChild(scroll, content, step)
	if not scroll or not content then return end
	scroll:SetScrollChild(content)
	EnableWheelScroll(scroll, step, content)
end
