-- Presentation tooltip widget for reusable title and body content.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)
local GameTooltip = WoWUIAPI.getTooltip()

function PositionTooltipAboveOwner(tooltip, owner)
	if not tooltip or not owner then return end
	if tooltip.SetFrameStrata then tooltip:SetFrameStrata("TOOLTIP") end
	if tooltip.SetFrameLevel and owner.GetFrameLevel then
		local ownerLevel = owner:GetFrameLevel()
		if type(ownerLevel) == "number" then tooltip:SetFrameLevel(ownerLevel + 20) end
	end
end

SetTooltip = function(frame, titleText, body)
	if not frame then return end
	frame._pcTooltipTitle, frame._pcTooltipBody = titleText, body
	if frame._pcTooltipHooked then return end
	frame._pcTooltipHooked = true
	local function show(self)
		if not GameTooltip or not self._pcTooltipTitle then return end
		PositionTooltipAboveOwner(GameTooltip, self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if GameTooltip.ClearLines then GameTooltip:ClearLines() end
		GameTooltip:SetText(self._pcTooltipTitle, THEME.accent[1], THEME.accent[2], THEME.accent[3])
		GameTooltip:AddLine(self._pcTooltipBody or "", THEME.tooltipText[1], THEME.tooltipText[2], THEME.tooltipText[3], true)
		GameTooltip:Show()
	end
	local function hide() if GameTooltip then GameTooltip:Hide() end end
	if frame.HookScript then
		frame:HookScript("OnEnter", show); frame:HookScript("OnLeave", hide)
	else
		frame:SetScript("OnEnter", show); frame:SetScript("OnLeave", hide)
	end
end

