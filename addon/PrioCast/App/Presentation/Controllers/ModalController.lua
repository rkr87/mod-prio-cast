-- Presentation controller for modal windows and Escape-key handling.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function RegisterEscapeFrame(name)
	if name == "PrioCastConfigFrame" then
		if UpdateEscapeFrame then UpdateEscapeFrame() end
		return
	end
	if name:match("^PrioCast") then return end
	WoWUIAPI.registerEscapeFrameIfAbsent(name)
end

function RefreshModalBlocker()
	if not modalBlocker then return end
	local active = false
	for frame in pairs(modalFrames) do
		if frame and frame.IsShown and frame:IsShown() then active = true; break end
	end
	if active then modalBlocker:Show() else modalBlocker:Hide() end
	if globalModalBlocker then if active then globalModalBlocker:Show() else globalModalBlocker:Hide() end end
	if UpdateEscapeFrame then UpdateEscapeFrame() end
end
function MarkModalShown(frame)
	modalOrderSerial = modalOrderSerial + 1
	frame._pcModalOrder = modalOrderSerial
	local name = (frame.GetName and frame:GetName()) or frame._name
	if name then RegisterEscapeFrame(name) end
	RefreshModalBlocker()
	if name then
		local removeNames = { "PrioCastConfigFrame" }
		for modal in pairs(modalFrames) do
			local modalName = modal and ((modal.GetName and modal:GetName()) or modal._name)
			if modalName then removeNames[#removeNames + 1] = modalName end
		end
		WoWUIAPI.registerEscapeFrame(name, removeNames)
	end
end
function GetTopModal()
	local top, topOrder
	for frame in pairs(modalFrames) do
		if frame and frame.IsShown and frame:IsShown() then
			local order = frame._pcModalOrder or 0
			if not top or order >= topOrder then top, topOrder = frame, order end
		end
	end
	return top
end
function HideTopModal()
	local top = GetTopModal()
	if top and top.Hide then top:Hide() end
end
UpdateEscapeFrame = function(preferredTop)
	local removeNames = { "PrioCastConfigFrame" }
	for frame in pairs(modalFrames) do
		local name = frame and ((frame.GetName and frame:GetName()) or frame._name)
		if name then removeNames[#removeNames + 1] = name end
	end
	local top = preferredTop or GetTopModal()
	local name = top and ((top.GetName and top:GetName()) or top._name) or "PrioCastConfigFrame"
	WoWUIAPI.registerEscapeFrame(name, removeNames)
end

function RegisterModalFrame(frame)
	if not frame then return end
	modalFrames[frame] = true
	if testHooks then
		testHooks.getShownModalNames = function()
			local names = {}
			for modal in pairs(modalFrames) do
				if modal and modal.IsShown and modal:IsShown() then names[#names + 1] = (modal.GetName and modal:GetName()) or modal._name or tostring(modal) end
			end
			return names
		end
	end
	if frame.SetFrameStrata then frame:SetFrameStrata("DIALOG") end
	if cfgFrame and frame.SetFrameLevel and cfgFrame.GetFrameLevel then frame:SetFrameLevel(cfgFrame:GetFrameLevel() + 70) end
	if not frame._pcModalHooks then
		frame._pcModalHooks = true
		if frame.HookScript then
			frame:HookScript("OnShow", function(self) MarkModalShown(self) end); frame:HookScript("OnHide", RefreshModalBlocker)
		else
			frame:SetScript("OnShow", function(self) MarkModalShown(self) end); frame:SetScript("OnHide", RefreshModalBlocker)
		end
	end
	RefreshModalBlocker()
end
