-- Presentation theme primitives for colours, fonts, frames and widget styling.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

_G.PrioCastModules = _G.PrioCastModules or {}

local UITheme = {}

function UITheme.new(theme, addonFolder, createFrame, clampNumber, getTooltip)
	local boldFont = "Interface\\AddOns\\" .. addonFolder .. "\\App\\Presentation\\Fonts\\PTSansNarrow-Bold.ttf"
	local regularFont = boldFont
	local helpText = {
		[L.TAB_LABELS.Rotation] = L.UI_OPEN_THE_PRIORITY_EDITOR_ROWS_ARE,
		[L.TAB_LABELS.Lists] = L.UI_VIEW_EDIT_SAVE_AND_SYNC_THIS,
		[L.TAB_LABELS.Log] = L.UI_VIEW_CAPTURED_ADDON_AND_SERVER_STATUS,
		[L.TAB_LABELS.Guide] = L.UI_OPEN_THE_IN_ADDON_HELP_TOPICS,
		[L.UI_ADD_ROTATION_ROW_BUTTON] = L.UI_ADD_A_PRIORITY_ROW_AND_CHOOSE,
		[L.UI_SAVE] = L.UI_SAVE_THE_CURRENT_ROTATION_AS_A,
		[L.UI_CLEAR] = L.UI_CLEAR_THE_CURRENT_SERVER_SIDE_SAVED,
		[L.UI_EXPORT] = L.UI_COPY_THE_CURRENT_ROTATION_TEXT_FOR,
		[L.UI_IMPORT] = L.UI_PASTE_AND_VALIDATE_ROTATION_TEXT_BEFORE,
		[L.UI_EDIT_MACRO] = L.UI_CHOOSE_THE_ROTATION_MACRO_AND_LIST,
		[L.UI_MAKE_SYNC_MACRO] = L.UI_CREATE_OR_UPDATE_THE_SINGLE_MACRO,
		[L.UI_DUPLICATE] = L.UI_COPY_THIS_LIST_AND_ITS_MACRO,
		[L.UI_SYNC] = L.UI_UPLOAD_THIS_SAVED_LIST_TO_THE,
		[L.UI_EDIT] = L.UI_LOAD_THIS_SAVED_LIST_INTO_THE,
		[L.UI_DELETE] = L.UI_REMOVE_THIS_SAVED_LIST_FROM_THIS,
		[L.UI_CLEAR_LOG] = L.UI_CLEAR_THE_CAPTURED_SESSION_TRANSCRIPT_FROM,
		[L.UI_COPY_LOG] = L.UI_OPEN_A_SELECTABLE_COPY_OF_THE,
		[L.UI_SELECT_ALL] = L.UI_SELECT_THE_ENTIRE_TRANSCRIPT_SO_IT,
		[L.UI_DONE] = L.UI_CLOSE_THIS_DIALOGUE,
		[L.UI_CHOOSE] = L.UI_OPEN_THE_BUILT_IN_ICON_PICKER,
		[L.UI_SAVE_SETTINGS] = L.UI_SAVE_THESE_MACRO_SETTINGS_TO_THE,
		[L.UI_CANCEL] = L.UI_DISCARD_UNSAVED_CHANGES_AND_CLOSE_THIS,
		[L.UI_USE_SPELL_ID] = L.UI_USE_THE_NUMERIC_SPELL_ID_ENTERED,
		[L.UI_USE_TARGET] = L.UI_APPLY_THE_ENTERED_PLAYER_OR_NPC,
	}

	local service = {}

	function service.ThemeColourMarkup(colourName, text)
		local colour = theme[colourName]
		if not colour then return tostring(text or "") end
		local function channel(value) return math.floor(clampNumber(value or 0, 0, 1) * 255 + 0.5) end
		return string.format("|cff%02x%02x%02x%s|r", channel(colour[1]), channel(colour[2]), channel(colour[3]), tostring(text or ""))
	end

	function service.ThemeFont(object, size, bold)
		if not object or not object.SetFont then return end
		local ok = pcall(object.SetFont, object, bold and boldFont or regularFont, size or 14, "")
		if not ok and GameFontNormal and object.SetFontObject then pcall(object.SetFontObject, object, GameFontNormal) end
	end

	function service.ThemeBackdrop(frame, colour, edge)
		if not frame or not frame.SetBackdrop then return end
		pcall(function()
			frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1,
				insets = { left = 1, right = 1, top = 1, bottom = 1 } })
			local fill = colour or theme.bg
			local border = edge or theme.border
			frame:SetBackdropColor(fill[1], fill[2], fill[3], fill[4] or theme.alpha.opaque)
			frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or theme.alpha.opaque)
		end)
	end

	local function HookDefaultButtonTooltip(button)
		if not button or button._pcDefaultTooltipHooked or not button.HookScript then return end
		button._pcDefaultTooltipHooked = true
		button:HookScript("OnEnter", function(self)
			local tooltip = getTooltip and getTooltip()
			if self._pcTooltipTitle or not tooltip then return end
			local label = self.GetText and tostring(self:GetText() or "") or ""
			label = label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			if label == "" then return end
			local body = helpText[label]
			if not body and label:match("^Addon log:") then body = L.UI_CYCLE_LOCAL_ADDON_DIAGNOSTIC_DETAIL_OFF end
			if not body and label:match("^Server:") then body = L.UI_SERVER_LOG_TOOLTIP_REALM_POLICY end
			if not body and label:match("^Target:") then body = L.UI_CHOOSE_A_UNIT_OVERRIDE_FOR_THIS end
			if not body and label:match("^Auto%-scroll:") then body = L.UI_OBSOLETE_LOG_OPTION end
			if not body then body = PrioCastLocalise("UI_MACRO_ICON_TOOLTIP", { control = label:lower() }) end
			if PositionTooltipAboveOwner then PositionTooltipAboveOwner(tooltip, self) end
			tooltip:SetOwner(self, "ANCHOR_RIGHT"); tooltip:SetText(label, theme.accent[1], theme.accent[2], theme.accent[3])
			tooltip:AddLine(body, theme.tooltipText[1], theme.tooltipText[2], theme.tooltipText[3], true); tooltip:Show()
		end)
		button:HookScript("OnLeave", function(self) local tooltip = getTooltip and getTooltip(); if not self._pcTooltipTitle and tooltip then tooltip:Hide() end end)
	end

	function service.ThemeButton(button, active)
		if not button then return end
		HookDefaultButtonTooltip(button)
		button._pcActive = active and true or false
		pcall(function()
			if button.SetNormalTexture then button:SetNormalTexture("") end
			if button.SetPushedTexture then button:SetPushedTexture("") end
			if button.SetHighlightTexture then button:SetHighlightTexture("") end
			if button.SetDisabledTexture then button:SetDisabledTexture("") end
			if button.Left then button.Left:Hide() end
			if button.Middle then button.Middle:Hide() end
			if button.Right then button.Right:Hide() end
			service.ThemeBackdrop(button, button._pcActive and theme.accent or theme.bg2,
				button._pcActive and theme.accentEdge or theme.border)
			local font = button.GetFontString and button:GetFontString()
			if font then service.ThemeFont(font, 14, true); if font.SetTextColor then font:SetTextColor(theme.white[1], theme.white[2], theme.white[3]) end end
		end)
		if button.HookScript then
			button:HookScript("OnEnter", function(self)
				if self._pcNoHoverHighlight then return end
				if self._pcDanger then
					if self.SetBackdropColor then self:SetBackdropColor(theme.dangerHover[1], theme.dangerHover[2], theme.dangerHover[3], theme.alpha.opaque) end
					if self.SetBackdropBorderColor then self:SetBackdropBorderColor(theme.dangerHover[1], theme.dangerHover[2], theme.dangerHover[3], theme.alpha.opaque) end
					return
				end
				local hoverFill = self._pcActive and theme.success or theme.accent
				local hoverEdge = self._pcWarningBorder or self._pcFocusWarningBorder or theme.accentHover or theme.accent
				if self.SetBackdropColor then self:SetBackdropColor(hoverFill[1], hoverFill[2], hoverFill[3], theme.alpha.opaque) end
				if self.SetBackdropBorderColor then self:SetBackdropBorderColor(hoverEdge[1], hoverEdge[2], hoverEdge[3], hoverEdge[4] or theme.alpha.opaque) end
			end)
			button:HookScript("OnLeave", function(self)
				if self.SetBackdropColor then
					local fill = self._pcDanger and theme.blockedFill or (self._pcActive and theme.accent or theme.bg2)
					self:SetBackdropColor(fill[1], fill[2], fill[3], theme.alpha.opaque)
				end
				if self.SetBackdropBorderColor then
					local border = self._pcWarningBorder or self._pcFocusWarningBorder or (self._pcDanger and theme.blockedEdge or (self._pcActive and theme.accentEdge or theme.border))
					self:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or theme.alpha.opaque)
				end
			end)
		end
	end

	function service.SetThemeButtonActive(button, active)
		if not button then return end
		button._pcActive = active and true or false
		local fill = button._pcActive and theme.accent or theme.bg2
		local edge = button._pcActive and theme.accentEdge or theme.border
		if button.SetBackdropColor then button:SetBackdropColor(fill[1], fill[2], fill[3], theme.alpha.opaque) end
		if button.SetBackdropBorderColor then button:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4] or theme.alpha.opaque) end
	end

	function service.ThemeEditBox(edit)
		if not edit then return end
		service.ThemeBackdrop(edit, theme.bg3, theme.border)
		service.ThemeFont(edit, 14, false)
		if edit.SetTextColor then edit:SetTextColor(theme.text[1], theme.text[2], theme.text[3]) end
		if edit.SetTextInsets then edit:SetTextInsets(6, 6, 2, 2) end
	end

	function service.AddHoverBorder(frame)
		if not frame or frame._pcHoverBorder or not frame.CreateTexture then return end
		local colour, pieces = theme.accent, {}
		local overlay = createFrame("Frame", nil, frame)
		if overlay.SetAllPoints then overlay:SetAllPoints(frame)
		else overlay:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0); overlay:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0) end
		if overlay.SetFrameLevel and frame.GetFrameLevel then overlay:SetFrameLevel(frame:GetFrameLevel() + 8) end
		if overlay.EnableMouse then overlay:EnableMouse(false) end
		overlay:Hide()
		local function strip(width, height, anchor, relative, x, y)
			local texture = overlay:CreateTexture(nil, "OVERLAY", nil, 7)
			texture:SetTexture("Interface\\Buttons\\WHITE8x8"); texture:SetVertexColor(colour[1], colour[2], colour[3], theme.alpha.opaque)
			if width then texture:SetWidth(width) end; if height then texture:SetHeight(height) end
			texture:SetPoint(anchor, overlay, relative, x, y); texture:Hide(); pieces[#pieces + 1] = texture
			return texture
		end
		strip(nil, 2, "TOPLEFT", "TOPLEFT", -1, 1):SetPoint("TOPRIGHT", overlay, "TOPRIGHT", 1, 1)
		strip(nil, 2, "BOTTOMLEFT", "BOTTOMLEFT", -1, -1):SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", 1, -1)
		strip(2, nil, "TOPLEFT", "TOPLEFT", -1, 1):SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", -1, -1)
		strip(2, nil, "TOPRIGHT", "TOPRIGHT", 1, 1):SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", 1, -1)
		frame._pcHoverBorder, frame._pcHoverOverlay = pieces, overlay
		local function show(self)
			overlay:Show(); for _, texture in ipairs(pieces) do texture:Show() end
			if self and self.SetBackdropBorderColor then self:SetBackdropBorderColor(colour[1], colour[2], colour[3], theme.alpha.opaque) end
		end
		local function hide(self)
			if self._pcHasFocus then return end
			for _, texture in ipairs(pieces) do texture:Hide() end
			overlay:Hide()
			if self.SetBackdropBorderColor then
				local edge = self._pcInvalidConditionBorder or self._pcWarningBorder or self._pcFocusWarningBorder or (self._pcActive and theme.accentEdge or theme.border)
				self:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4] or theme.alpha.opaque)
			end
		end
		local function safeHook(script, callback)
			if frame.HookScript then pcall(frame.HookScript, frame, script, callback) end
		end
		safeHook("OnEnter", show); safeHook("OnLeave", hide)
		if frame.GetObjectType and frame:GetObjectType() == "EditBox" then
			safeHook("OnEditFocusGained", function(self) self._pcHasFocus = true; show(self) end)
			safeHook("OnEditFocusLost", function(self) self._pcHasFocus = false; hide(self) end)
		end
	end

	function service.CreateFrame(kind, name, parent, template)
		local frame = createFrame(kind, name, parent, template)
		if kind == "Button" and template == "UIPanelButtonTemplate" then service.ThemeButton(frame, false)
		elseif kind == "EditBox" then service.ThemeEditBox(frame) end
		return frame
	end

	return service
end

_G.PrioCastModules.UITheme = UITheme

-- Border precedence, most severe first:
--   red    - an invalid condition, which blocks the sync outright
--   purple - a focus reference with no focus, which silently disables the row
--   orange - a warning that does not block anything: unlearnt spell, item not
--            carried, server-disabled rule
-- Purple sits above orange because a missing focus is a state the player must
-- fix to make the row work, while orange rows still sync and still cast.
local function RefreshWarningBorder(frame)
	if not frame or not frame.SetBackdropBorderColor then return end
	local edge = frame._pcInvalidConditionBorder or frame._pcFocusWarningBorder
		or frame._pcWarningBorder or (frame._pcActive and THEME.accentEdge or THEME.border)
	frame:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4] or THEME.alpha.opaque)
end

function SetServerRuleWarningBorder(frame, warned)
	if not frame then return end
	frame._pcWarningBorder = warned and THEME.warningOrange or nil
	RefreshWarningBorder(frame)
end

function SetInvalidConditionBorder(frame, warned)
	if not frame then return end
	frame._pcInvalidConditionBorder = warned and THEME.error or nil
	RefreshWarningBorder(frame)
end

-- `serverPriority` is retained for call sites that suppressed purple behind a
-- warning. Precedence now lives in one place, so the flag is ignored there and
-- purple wins whenever focus is genuinely missing.
function SetFocusWarningBorder(frame, warned)
	if not frame then return end
	frame._pcFocusWarningBorder = warned and THEME.focusPurple or nil
	RefreshWarningBorder(frame)
end
