-- Presentation view for the minimap configuration launcher.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)
local UIParent = WoWUIAPI.getRootFrame()
local GameTooltip = WoWUIAPI.getTooltip()

local DEFAULT_ANGLE = 220
local button

local function atan2(y, x)
	if math.atan2 then return math.atan2(y, x) end
	if x > 0 then return math.atan(y / x) end
	if x < 0 then return math.atan(y / x) + (y >= 0 and math.pi or -math.pi) end
	if y > 0 then return math.pi / 2 end
	if y < 0 then return -math.pi / 2 end
	return 0
end

local function PositionButton(angle)
	if not button or not Minimap then return end
	angle = tonumber(angle) or DEFAULT_ANGLE
	local radians = math.rad(angle)
	local radius = ((Minimap.GetWidth and Minimap:GetWidth()) or 140) / 2 + 4
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(radians) * radius, math.sin(radians) * radius)
end

local function ToggleMinimapButton(self, mouseButton)
	if self._pcJustDragged then self._pcJustDragged = false; return end
	if mouseButton == "LeftButton" and ToggleConfigFrame then ToggleConfigFrame() end
end

local function DragButton(self)
	if not Minimap or not Minimap.GetCenter or not WoWRuntimeAPI.getCursorPosition then return end
	local scale = UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
	if scale == 0 then scale = 1 end
	local cursorX, cursorY = WoWRuntimeAPI.getCursorPosition()
	local centreX, centreY = Minimap:GetCenter()
	local angle = math.deg(atan2(cursorY / scale - centreY, cursorX / scale - centreX))
	SetAccountPreference("minimapAngle", angle)
	PositionButton(angle)
end

function CreateMinimapButton()
	if button or not Minimap or not UI.CreateFrame then return button end
	button = UI.CreateFrame("Button", "PrioCastMinimapButton", Minimap)
	button:SetSize(32, 32)
	button:SetFrameStrata("MEDIUM")
	button:EnableMouse(true)
	button:RegisterForClicks("LeftButtonUp")
	button:RegisterForDrag("LeftButton")

	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetTexture("Interface\\Icons\\INV_Misc_Book_08")
	icon:SetSize(20, 20)
	icon:SetPoint("CENTER", button, "CENTER", 0, 0)
	button.icon = icon
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(54, 54)
	border:SetPoint("CENTER", button, "CENTER", 0, 0)
	button.border = border

	button:SetScript("OnClick", ToggleMinimapButton)
	button:SetScript("OnDragStart", function(self)
		self._pcJustDragged = false
		self:SetScript("OnUpdate", DragButton)
	end)
	button:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
		self._pcJustDragged = true
		PositionButton(GetAccountPreference("minimapAngle"))
	end)
	button:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:ClearLines()
		GameTooltip:SetText(ADDON_NAME)
		GameTooltip:AddLine(L.UI_MINIMAP_OPEN)
		GameTooltip:AddLine(L.UI_MINIMAP_DRAG)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	PositionButton(GetAccountPreference("minimapAngle") or DEFAULT_ANGLE)
	if testHooks then testHooks.minimapButton = button end
	return button
end
