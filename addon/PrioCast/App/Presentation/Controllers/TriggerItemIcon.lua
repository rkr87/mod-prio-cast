-- Renders the trigger item's icon in bags, banks and action bars and guides its tooltip.
-- Post-hooks replace textures after each frame's own update, keeping this taint-free.
local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

local TRIGGER_ITEM_ICON = [[Interface\Icons\INV_Misc_Book_08]]
local TRIGGER_ITEM_ID, TRIGGER_ITEM_NAME = nil, nil
local hookedFrames, hookedActionButtons, hookedLab = {}, false, {}

local function ItemIdFromLink(link)
	if type(link) ~= "string" then return nil end
	return tonumber(link:match("item:(%d+)"))
end

local function SlotIcon(bagID, slotID)
	if not TRIGGER_ITEM_ID then return nil end
	if not bagID or not slotID then return nil end
	local id = GetContainerItemID and GetContainerItemID(bagID, slotID)
	if not id and GetContainerItemLink then id = ItemIdFromLink(GetContainerItemLink(bagID, slotID)) end
	return id == TRIGGER_ITEM_ID and TRIGGER_ITEM_ICON or nil
end

local function ApplyIcon(button, icon)
	if not button or not icon then return end
	if SetItemButtonTexture then SetItemButtonTexture(button, icon) end
	local tex = button.iconTexture or button.icon
	if not tex and button.GetName and button:GetName() then tex = _G[button:GetName() .. "IconTexture"] end
	if tex and tex.SetTexture then tex:SetTexture(icon); tex:Show() end
end

-- Default Blizzard bags and bank. ContainerFrame_Update passes the container
-- frame; ContainerFrame_UpdateCooldown passes (bagID, button) on 3.3.5a.
local function UpdateContainerFrame(frame, button)
	if type(frame) == "number" then
		if type(button) == "table" and button.GetID then ApplyIcon(button, SlotIcon(frame, button:GetID())) end
		return
	end
	if type(frame) ~= "table" or not frame.size or not frame.GetID then return end
	local name = frame:GetName()
	local bag = frame:GetID()
	if not name then return end
	for i = 1, frame.size do
		local slotButton = _G[name .. "Item" .. i]
		if slotButton then ApplyIcon(slotButton, SlotIcon(bag, slotButton:GetID())) end
	end
end

local function HookBlizzardBags()
	if not hookedFrames.container and ContainerFrame_Update then
		hooksecurefunc("ContainerFrame_Update", UpdateContainerFrame)
		hookedFrames.container = true
	end
	if not hookedFrames.cooldown and ContainerFrame_UpdateCooldown then
		hooksecurefunc("ContainerFrame_UpdateCooldown", UpdateContainerFrame)
		hookedFrames.cooldown = true
	end
	if not hookedFrames.bank and BankFrameItemButton_Update then
		hookedFrames.bank = true
		hooksecurefunc("BankFrameItemButton_Update", function(button)
			if type(button) == "table" and not button.isBag then ApplyIcon(button, SlotIcon(BANK_CONTAINER, button:GetID())) end
		end)
	end
end

-- Refresh ElvUI 5.x and 6.x bag slots after their own updates.
local elvFrames = {}
local function UpdateElvSlot(frame, bag, slot)
	if type(frame) ~= "table" or type(frame.Bags) ~= "table" then return end
	local button = frame.Bags[bag] and frame.Bags[bag][slot]
	local icon = button and SlotIcon(bag, slot)
	if icon then ApplyIcon(button, icon); button.hasItem = 1 end
end

local function OnElvSlot(self, frame, bag, slot)
	if type(frame) == "table" and frame.Bags then UpdateElvSlot(frame, bag, slot)
	elseif type(self) == "table" and self.Bags then UpdateElvSlot(self, frame, bag) end
end

local function SweepElvFrame(frame)
	if type(frame) ~= "table" or type(frame.Bags) ~= "table" then return end
	if type(frame.UpdateSlot) == "function" and not elvFrames[frame] then
		hooksecurefunc(frame, "UpdateSlot", OnElvSlot)
		elvFrames[frame] = true
	end
	for bag, slots in pairs(frame.Bags) do
		if type(slots) == "table" then
			for slot in pairs(slots) do
				if type(slot) == "number" then UpdateElvSlot(frame, bag, slot) end
			end
		end
	end
end

local function SweepElvBags()
	SweepElvFrame(_G.ElvUI_ContainerFrame)
	SweepElvFrame(_G.ElvUI_BankContainerFrame)
	local engine = ElvUI and ElvUI[1]
	local bags = engine and engine.GetModule and engine:GetModule("Bags", true)
	if not bags then return end
	SweepElvFrame(bags.BagFrame)
	SweepElvFrame(bags.BankFrame)
	if type(bags.BagFrames) == "table" then
		for _, frame in pairs(bags.BagFrames) do SweepElvFrame(frame) end
	end
	if not hookedFrames.elvBags and type(bags.UpdateSlot) == "function" then
		hooksecurefunc(bags, "UpdateSlot", OnElvSlot)
		hookedFrames.elvBags = true
	end
	for _, method in ipairs({ "Layout", "OpenBags", "OpenBank" }) do
		local key = "elv" .. method
		if not hookedFrames[key] and type(bags[method]) == "function" then
			hooksecurefunc(bags, method, SweepElvBags)
			hookedFrames[key] = true
		end
	end
end

-- Match tooltip-driven macros that use this item without changing their actions.
local function IsTriggerMacro(index)
	local info = WoWMacroAPI and WoWMacroAPI.getMacroInfo and WoWMacroAPI.getMacroInfo(index)
	local body = info and info.body
	if type(body) ~= "string" or not body:lower():match("#showtooltip%s*[\r\n]") then return false end
	for line in body:gmatch("[^\r\n]+") do
		local value = line:match("^%s*/[uU][sS][eE]%s+(.+)$")
		if value then
			value = value:gsub("%b[]", ""):match("^%s*(.-)%s*$")
			if tonumber(value) == TRIGGER_ITEM_ID or value:lower() == ("item:" .. TRIGGER_ITEM_ID)
				or (TRIGGER_ITEM_NAME and value:lower() == TRIGGER_ITEM_NAME:lower()) then return true end
		end
	end
	return false
end

local function IsTriggerAction(actionType, id)
	return (actionType == "item" and tonumber(id) == TRIGGER_ITEM_ID)
		or (actionType == "macro" and IsTriggerMacro(id))
end

-- Default action bars: recompute the icon whenever the button's action changes.
local function UpdateActionButton(button)
	if not button or not button.action or not GetActionInfo or not TRIGGER_ITEM_ID then return end
	local actionType, id = GetActionInfo(button.action)
	if not IsTriggerAction(actionType, id) then return end
	local tex = button.icon or (button.GetName and _G[button:GetName() .. "Icon"])
	if tex and tex.SetTexture then tex:SetTexture(TRIGGER_ITEM_ICON); tex:Show() end
end

local function HookActionBars()
	if hookedActionButtons then return end
	if not ActionButton_Update then return end
	hookedActionButtons = true
	hooksecurefunc("ActionButton_Update", UpdateActionButton)
end

-- LibActionButton drives ElvUI, Bartender4 and Dominos action buttons.
local function UpdateLibActionButton(_, button)
	if type(button) ~= "table" or not button.icon or not TRIGGER_ITEM_ID or not GetActionInfo then return end
	local icon
	if button._state_type == "action" and button._state_action then
		local actionType, id = GetActionInfo(button._state_action)
		if IsTriggerAction(actionType, id) then icon = TRIGGER_ITEM_ICON end
	elseif button._state_type == "item" and button._state_action then
		if (tonumber(button._state_action) or ItemIdFromLink(button._state_action)) == TRIGGER_ITEM_ID then icon = TRIGGER_ITEM_ICON end
	elseif button._state_type == "macro" and button._state_action then
		if IsTriggerMacro(button._state_action) then icon = TRIGGER_ITEM_ICON end
	end
	if icon then button.icon:SetTexture(icon); button.icon:Show() end
end

local function HookLibActionButtons()
	if not LibStub then return end
	for _, libName in ipairs({ "LibActionButton-1.0-ElvUI", "LibActionButton-1.0" }) do
		local lab = LibStub(libName, true)
		if lab and lab.RegisterCallback and not hookedLab[libName] then
			hookedLab[libName] = true
			local owner = "PrioCastTriggerItem_" .. libName
			lab.RegisterCallback(owner, "OnButtonUpdate", UpdateLibActionButton)
			lab.RegisterCallback(owner, "OnButtonCreated", UpdateLibActionButton)
			lab.RegisterCallback(owner, "OnButtonContentsChanged", UpdateLibActionButton)
		end
		if lab and type(lab.buttonRegistry) == "table" then
			for button in pairs(lab.buttonRegistry) do UpdateLibActionButton(nil, button) end
		end
	end
end

-- Tooltip cleanup: the carrier spell leaks a generic "Use:" line.
local function FixTriggerTooltip(tt)
	if not tt or not tt.GetItem or not TRIGGER_ITEM_ID then return end
	local _, link = tt:GetItem()
	if ItemIdFromLink(link) ~= TRIGGER_ITEM_ID then return end
	local ttName = tt:GetName()
	if not ttName then return end
	local prefix = ITEM_SPELL_TRIGGER_ONUSE or "Use:"
	for i = 2, tt:NumLines() do
		local line = _G[ttName .. "TextLeft" .. i]
		local text = line and line:GetText()
		if text and text:sub(1, #prefix) == prefix then
			line:SetText(prefix .. " " .. PrioCastLocalise("UI_TRIGGER_ITEM_USE_HINT", { addon = ADDON_NAME }))
			if tt.Show then tt:Show() end
			return
		end
	end
	if tt.AddLine then
		tt:AddLine(prefix .. " " .. PrioCastLocalise("UI_TRIGGER_ITEM_USE_HINT", { addon = ADDON_NAME }))
		if tt.Show then tt:Show() end
	end
end

local function HookTooltips()
	if hookedFrames.tooltip then return end
	hookedFrames.tooltip = true
	local tooltips = { WoWUIAPI.getTooltip() }
	for _, name in ipairs({ "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2" }) do
		tooltips[#tooltips + 1] = _G[name]
	end
	for _, tt in ipairs(tooltips) do
		if tt and tt.HookScript then tt:HookScript("OnTooltipSetItem", FixTriggerTooltip) end
	end
end

function GetTriggerItemIcon() return TRIGGER_ITEM_ICON end

function RefreshTriggerItemIcons()
	if not TRIGGER_ITEM_ID then return end
	HookBlizzardBags()
	SweepElvBags()
	HookActionBars()
	HookLibActionButtons()
	HookTooltips()
	for i = 1, 13 do
		local frame = _G["ContainerFrame" .. i]
		if frame and frame.IsShown and frame:IsShown() then UpdateContainerFrame(frame) end
	end
	for _, prefix in ipairs({ "ActionButton", "MultiBarBottomLeftButton", "MultiBarBottomRightButton", "MultiBarRightButton", "MultiBarLeftButton" }) do
		for i = 1, 12 do UpdateActionButton(_G[prefix .. i]) end
	end
end

local events = WoWRuntimeAPI.createFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("BAG_UPDATE")
events:RegisterEvent("BANKFRAME_OPENED")
events:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
events:RegisterEvent("UPDATE_MACROS")
events:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
events:SetScript("OnEvent", function() RefreshTriggerItemIcons() end)

-- Configured identity arrives on the shared bus; data services never call Presentation.
SubscribePrioCastEvent("server/details-configuration-received", function(details)
	if not details or not details.triggerItemId then return end
	TRIGGER_ITEM_ID = tonumber(details.triggerItemId)
	TRIGGER_ITEM_NAME = details.triggerItemName
	RefreshTriggerItemIcons()
end)
