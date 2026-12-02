-- Presentation controller for condition autocomplete suggestions.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateConditionSuggestionController(view)
	local controller = { owner = nil, choices = {}, selected = 1 }

	controller.Hide = function()
		controller.owner, controller.choices = nil, {}
		view:Hide()
	end

	function controller:Update(editBox)
		local text = editBox:GetText() or ""
		local cursor = UI.GetTextCursorPosition(editBox) or #text
		cursor = ClampNumber(tonumber(cursor) or #text, 0, #text)
		local query = text:sub(1, cursor):match("([%w_@]+)$") or ""
		local matches = {}
		if query ~= "" then
			for _, choice in ipairs(CONDITION_CHOICES) do
				if choice:lower():find(query:lower(), 1, true) == 1 then
					matches[#matches + 1] = choice
					if #matches >= 6 then break end
				end
			end
		end
		local suffix = text:sub(cursor + 1)
		local hasTokenContinuation = suffix:match("^[%w_]") ~= nil
		if #matches == 0 or (#matches == 1 and matches[1]:lower() == query:lower() and not hasTokenContinuation) then self:Hide(); return end
		while #matches > 6 do table.remove(matches) end
		self.owner, self.choices, self.selected = editBox, matches, 1
		view:Render(editBox, matches, self.selected, self.OnSuggestionClick)
	end

	function controller:Move(editBox, delta)
		if self.owner ~= editBox or #self.choices == 0 then return false end
		self.selected = ((self.selected - 1 + delta) % #self.choices) + 1
		view:Render(editBox, self.choices, self.selected, self.OnSuggestionClick)
		return true
	end

	function controller:Accept(editBox, index)
		if self.owner ~= editBox then return false end
		local choice = self.choices[index or self.selected]
		if not choice then return false end
		self:InsertChoice(editBox, choice)
		return true
	end

	function controller:InsertChoice(editBox, choice)
		local value = editBox:GetText() or ""
		local position = UI.GetTextCursorPosition(editBox) or #value
		position = ClampNumber(tonumber(position) or #value, 0, #value)
		local partial = value:sub(1, position):match("([%w_@]+)$") or ""
		local start = position - #partial
		editBox:SetText(value:sub(1, start) .. choice .. value:sub(position + 1))
		UI.SetTextCursorPosition(editBox, start + #choice)
		editBox:SetFocus()
		self:Update(editBox)
	end

	controller.OnSuggestionClick = function(button)
		local editBox, choice = button._pcOwner, button._pcChoice
		if editBox and choice then controller:InsertChoice(editBox, choice) end
	end

	function controller:Attach(editBox)
		editBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
		editBox:SetScript("OnTextChanged", function(self)
			if self._pcOnConditionChanged then self._pcOnConditionChanged(self:GetText() or "") end
			controller:Update(self)
		end)
		editBox:SetScript("OnEditFocusGained", function(self) controller:Update(self) end)
		editBox:SetScript("OnTabPressed", function(self) controller:Accept(self) end)
		editBox:SetScript("OnEnterPressed", function(self) controller:Accept(self) end)
		editBox:EnableKeyboard(true)
		if editBox.SetPropagateKeyboardInput then editBox:SetPropagateKeyboardInput(true) end
		editBox:SetScript("OnKeyDown", function(self, key)
			local direction, canonical = ConditionArrowDirection(key)
			local moved = direction and controller:Move(self, direction) or false
			self._pcArrowHandledOnDown = moved and canonical or nil
			if self.SetPropagateKeyboardInput then self:SetPropagateKeyboardInput(not moved) end
		end)
		if editBox.SetScript then
			pcall(editBox.SetScript, editBox, "OnKeyUp", function(self, key)
				local direction, canonical = ConditionArrowDirection(key)
				if not direction then return end
				if self._pcArrowHandledOnDown == canonical then self._pcArrowHandledOnDown = nil; return end
				local moved = controller:Move(self, direction)
				if self.SetPropagateKeyboardInput then self:SetPropagateKeyboardInput(not moved) end
			end)
		end
		editBox:SetScript("OnEditFocusLost", function(self)
			Deferred(0.12, function()
				if controller.owner == self and not view:IsMouseOver() then controller:Hide() end
			end)
		end)
	end

	if testHooks then
		testHooks.updateConditionSuggestions = function(editBox) return controller:Update(editBox) end
		testHooks.acceptConditionSuggestion = function(editBox, index) return controller:Accept(editBox, index) end
		testHooks.moveConditionSuggestion = function(editBox, delta) return controller:Move(editBox, delta) end
		testHooks.getConditionSuggestionSelection = function() return controller.selected end
	end
	return controller
end

function ConditionArrowDirection(key)
	key = tostring(key or ""):upper()
	if key == "UP" or key == "UPARROW" or key == "ARROWUP" then return -1, "UP" end
	if key == "DOWN" or key == "DOWNARROW" or key == "ARROWDOWN" then return 1, "DOWN" end
end

function CreateConditionChangeHandler(rowIndex)
	return function(text)
		if not SetRotationRowConditions(text, rowIndex) then return end
		if RefreshRotationServerRuleHighlights then RefreshRotationServerRuleHighlights() end
	end
end
