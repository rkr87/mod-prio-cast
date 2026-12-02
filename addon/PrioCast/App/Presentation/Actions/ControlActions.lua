-- Presentation actions shared by interactive UI controls.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)
local GameTooltip = WoWUIAPI.getTooltip()

function HideFrameAction(frame)
	return function() if frame and frame.Hide then frame:Hide() end end
end

function HideParentFrameAction(button)
	local parent = button and button.GetParent and button:GetParent()
	if parent and parent.Hide then parent:Hide() end
end

function ClearEditFocusAction(editBox)
	if editBox and editBox.ClearFocus then editBox:ClearFocus() end
end

function SelectAllEditTextAction(editBox)
	return function()
		if editBox and editBox.SetFocus then editBox:SetFocus() end
		if editBox and editBox.HighlightText then editBox:HighlightText() end
	end
end

function HideGameTooltipAction()
	if GameTooltip then GameTooltip:Hide() end
end

function CreateConfigCloseAction(frame)
	return function()
		SaveRotationDraft()
		SaveWindowGeometry()
		frame:Hide()
	end
end

function CreateSelectConfigTabAction(name)
	return function() if SelectConfigTab then SelectConfigTab(name) end end
end

function StartConfigWindowDragAction()
	if cfgFrame then cfgFrame:StartMoving() end
end

function StopConfigWindowDragAction()
	if not cfgFrame then return end
	cfgFrame:StopMovingOrSizing()
	ClampWindowPosition()
	SaveWindowGeometry()
end

function HideTopModalAction()
	HideTopModal()
end

function CloseModalOnEscapeAction(editBox)
	if editBox and editBox.ClearFocus then editBox:ClearFocus() end
	HideTopModal()
end

function OpenGuideTopicAction(topic, renderTopic)
	return function() renderTopic(topic) end
end
