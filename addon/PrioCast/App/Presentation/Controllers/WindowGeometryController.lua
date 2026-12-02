-- Presentation controller for configuration-window placement and resizing.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WINDOW_DEFAULT_WIDTH, WINDOW_DEFAULT_HEIGHT = 900, 620
WINDOW_MIN_WIDTH, WINDOW_MIN_HEIGHT = 680, 460

function ScreenSize()
	return WoWRuntimeAPI.getScreenSize()
end

function ClampWindowSize(width, height)
	local screenW, screenH = ScreenSize()
	local maxW, maxH = math.max(WINDOW_MIN_WIDTH, screenW - 80), math.max(WINDOW_MIN_HEIGHT, screenH - 100)
	return ClampNumber(tonumber(width) or WINDOW_DEFAULT_WIDTH, WINDOW_MIN_WIDTH, maxW),
		ClampNumber(tonumber(height) or WINDOW_DEFAULT_HEIGHT, WINDOW_MIN_HEIGHT, maxH)
end

function ApplyWindowRect(left, bottom, width, height)
	if not cfgFrame then return end
	local screenW, screenH = ScreenSize()
	width, height = ClampWindowSize(width, height)
	left = ClampNumber(tonumber(left) or 12, 12, screenW - width - 12)
	bottom = ClampNumber(tonumber(bottom) or 12, 12, screenH - height - 12)
	local oldW = cfgFrame.GetWidth and cfgFrame:GetWidth() or 0
	local oldH = cfgFrame.GetHeight and cfgFrame:GetHeight() or 0
	if math.abs(oldW - width) > 0.5 or math.abs(oldH - height) > 0.5 then cfgFrame:SetSize(width, height) end
	local oldLeft = cfgFrame.GetLeft and cfgFrame:GetLeft()
	local oldBottom = cfgFrame.GetBottom and cfgFrame:GetBottom()
	if not oldLeft or not oldBottom or math.abs(oldLeft - left) > 0.5 or math.abs(oldBottom - bottom) > 0.5 then
		cfgFrame:ClearAllPoints()
		cfgFrame:SetPoint("BOTTOMLEFT", WoWRuntimeAPI.getRootFrame(), "BOTTOMLEFT", left, bottom)
	end
end

function ClampWindowPosition()
	if not cfgFrame then return end
	ApplyWindowRect(cfgFrame.GetLeft and cfgFrame:GetLeft(), cfgFrame.GetBottom and cfgFrame:GetBottom(),
		cfgFrame.GetWidth and cfgFrame:GetWidth(), cfgFrame.GetHeight and cfgFrame:GetHeight())
end

function SaveWindowGeometry()
	if not cfgFrame then return end
	if cfgFrame.GetWidth then SetAccountPreference("windowWidth", cfgFrame:GetWidth()) end
	if cfgFrame.GetHeight then SetAccountPreference("windowHeight", cfgFrame:GetHeight()) end
	if cfgFrame.GetLeft then SetAccountPreference("windowLeft", cfgFrame:GetLeft()) end
	if cfgFrame.GetBottom then SetAccountPreference("windowBottom", cfgFrame:GetBottom()) end
end

function ResetWindowGeometry()
	if not cfgFrame then return end
	local width, height = ClampWindowSize(WINDOW_DEFAULT_WIDTH, WINDOW_DEFAULT_HEIGHT)
	local screenW, screenH = ScreenSize()
	ApplyWindowRect((screenW - width) / 2, (screenH - height) / 2, width, height)
	SaveWindowGeometry()
	if cfgFrame._pcRefreshLayout then cfgFrame._pcRefreshLayout() end
	AddonLog("info", L.UI_WINDOW_SIZE_AND_POSITION_RESET)
end

function BindWindowResizeActions(handle, direction, lines, refreshLayout)
	local function highlight(show)
		for _, texture in ipairs(lines) do if show then texture:Show() else texture:Hide() end end
	end
	handle:SetScript("OnEnter", function() highlight(true) end)
	handle:SetScript("OnLeave", function(self) if not self._pcResizing then highlight(false) end end)
	handle:SetScript("OnDragStart", function(self)
		self._pcResizing = true
		highlight(true)
		if not WoWRuntimeAPI.getCursorPosition then return end
		local x, y = WoWRuntimeAPI.getCursorPosition(); local scale = (cfgFrame.GetEffectiveScale and cfgFrame:GetEffectiveScale()) or 1
		self._sx, self._sy = x / scale, y / scale
		self._left, self._bottom = cfgFrame:GetLeft(), cfgFrame:GetBottom()
		self._width, self._height = cfgFrame:GetWidth(), cfgFrame:GetHeight()
		self._right, self._top = self._left + self._width, self._bottom + self._height
		self._resizeElapsed = 0
		self:SetScript("OnUpdate", function(edge, elapsed)
			edge._resizeElapsed = edge._resizeElapsed + (elapsed or 0)
			if edge._resizeElapsed < 0.033 then return end
			edge._resizeElapsed = 0
			if not WoWRuntimeAPI.getCursorPosition then return end
			local cx, cy = WoWRuntimeAPI.getCursorPosition(); local currentScale = (cfgFrame.GetEffectiveScale and cfgFrame:GetEffectiveScale()) or 1
			local dx, dy = cx / currentScale - edge._sx, cy / currentScale - edge._sy
			local left, right = edge._left, edge._right
			local bottom, top = edge._bottom, edge._top
			if direction:find("W", 1, true) then left = left + dx end
			if direction:find("E", 1, true) then right = right + dx end
			if direction:find("S", 1, true) then bottom = bottom + dy end
			if direction:find("N", 1, true) then top = top + dy end
			local newW, newH = ClampWindowSize(right - left, top - bottom)
			if direction:find("W", 1, true) then left = right - newW else right = left + newW end
			if direction:find("S", 1, true) then bottom = top - newH else top = bottom + newH end
			ApplyWindowRect(left, bottom, newW, newH)
		end)
	end)
	handle:SetScript("OnDragStop", function(self)
		self._pcResizing = false
		self:SetScript("OnUpdate", nil)
		highlight(self.IsMouseOver and self:IsMouseOver() or false)
		ClampWindowPosition(); SaveWindowGeometry(); refreshLayout()
	end)
end

