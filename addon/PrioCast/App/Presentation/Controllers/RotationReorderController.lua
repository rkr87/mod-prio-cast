-- Presentation drag-and-drop controller for rotation-row ordering.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function BindRotationReorderActions(handle, row, rowIndex, dragIndicator, formContent, rebuild)
	handle:SetScript("OnDragStart", function(self)
		self.dragFrom = rowIndex
		self._dragElapsed, self._lastDropSlot, self._dropSlot = 0, nil, nil
		if row.SetAlpha then row:SetAlpha(THEME.rowDragAlpha) end
		self:SetScript("OnUpdate", function(button, elapsed)
			button._dragElapsed = button._dragElapsed + (elapsed or 0)
			if button._dragElapsed < 0.04 then return end
			button._dragElapsed = 0
			if not WoWRuntimeAPI.getCursorPosition or not formContent.GetTop then return end
			local _, cursorY = WoWRuntimeAPI.getCursorPosition(); local top = formContent:GetTop()
			local scale = (formContent.GetEffectiveScale and formContent:GetEffectiveScale()) or 1
			if cursorY and top then
				local slot = ClampNumber(math.floor((top - cursorY / scale + 16) / 32) + 1, 1, GetRotationRowCount() + 1)
				button._dropSlot = slot
				if slot ~= button._lastDropSlot then
					dragIndicator:ClearAllPoints(); dragIndicator:SetPoint("TOPLEFT", formContent, "TOPLEFT", 2, -((slot - 1) * 32))
					dragIndicator:Show(); button._lastDropSlot = slot
				end
			end
		end)
	end)
	handle:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil); dragIndicator:Hide()
		if row.SetAlpha then row:SetAlpha(1) end
		local slot = self._dropSlot
		if not slot then return end
		local targetIndex = slot
		if targetIndex > rowIndex then targetIndex = targetIndex - 1 end
		targetIndex = ClampNumber(targetIndex, 1, GetRotationRowCount())
		if targetIndex ~= rowIndex and MoveRotationRow(rowIndex, targetIndex) then rebuild() end
	end)
end
