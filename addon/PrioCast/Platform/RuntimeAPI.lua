-- Platform adapter for WoW clocks, input, frames and screen dimensions.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

WoWRuntimeAPI = {
	createFrame = BindWoWGlobal("CreateFrame"),
	getTime = BindWoWGlobal("GetTime"),
	getCursorPosition = BindWoWGlobal("GetCursorPosition"),
	getRootFrame = function() return _G.UIParent end,
}

function WoWRuntimeAPI.getScreenSize()
	local parent = _G.UIParent
	local width = parent and parent.GetWidth and parent:GetWidth()
	local height = parent and parent.GetHeight and parent:GetHeight()
	if not width and _G.GetScreenWidth then width = _G.GetScreenWidth() end
	if not height and _G.GetScreenHeight then height = _G.GetScreenHeight() end
	width, height = tonumber(width) or 1024, tonumber(height) or 768
	if width < 1 then width = 1024 end
	if height < 1 then height = 768 end
	return width, height
end

function WoWRuntimeAPI.after(seconds, callback)
	if not WoWRuntimeAPI.createFrame or type(callback) ~= "function" then return nil end
	local frame = WoWRuntimeAPI.createFrame("Frame")
	local elapsed = 0
	local handle = { frame = frame }
	function handle:Cancel()
		if self.frame and self.frame.SetScript then self.frame:SetScript("OnUpdate", nil) end
		self.frame = nil
	end
	frame:SetScript("OnUpdate", function(self, delta)
		elapsed = elapsed + (delta or 0)
		if elapsed >= (tonumber(seconds) or 0) then
			self:SetScript("OnUpdate", nil)
			handle.frame = nil
			callback()
		end
	end)
	return handle
end
