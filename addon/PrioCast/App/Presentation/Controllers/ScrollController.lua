-- Presentation controller for scrolling and scroll-bar interaction.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function HideScrollArrow(scroll, bar, arrow)
	if not arrow then return end
	if arrow.EnableMouse then arrow:EnableMouse(false) end
	if arrow.SetAlpha then arrow:SetAlpha(0) end
	if arrow.Hide then arrow:Hide() end
	if arrow.GetRegions then
		for _, region in ipairs({ arrow:GetRegions() }) do
			if region and region.SetAlpha then region:SetAlpha(0) end
			if region and region.Hide then region:Hide() end
		end
	end
	if arrow.HookScript and not arrow._pcHideScrollButtonHook then
		arrow._pcHideScrollButtonHook = true
		arrow:HookScript("OnShow", function(self)
			if self.EnableMouse then self:EnableMouse(false) end
			if self.SetAlpha then self:SetAlpha(0) end
			self:Hide()
		end)
	end
end
function HideScrollArrows(scroll, bar, thumb)
	if not scroll then return end
	local name = scroll.GetName and scroll:GetName()
	local barName = bar and bar.GetName and bar:GetName() or (name and (name .. "ScrollBar"))
	for _, base in ipairs({ name or "", barName or "" }) do
		for _, suffix in ipairs({ "ScrollUpButton", "ScrollDownButton", "UpButton", "DownButton" }) do
			HideScrollArrow(scroll, bar, _G[base .. suffix])
		end
	end
	local seen = {}
	local function scan(parent, depth)
		if not parent or depth > 6 or seen[parent] or not parent.GetChildren then return end
		seen[parent] = true
		for _, child in ipairs({ parent:GetChildren() }) do
			local childName = child.GetName and child:GetName() or ""
			local objectType = child.GetObjectType and child:GetObjectType() or ""
			if objectType == "Button" or childName:find("ScrollUpButton", 1, true) or childName:find("ScrollDownButton", 1, true) then
				HideScrollArrow(scroll, bar, child)
			end
			scan(child, depth + 1)
		end
	end
	-- The ScrollFrame also owns its scroll-child content (spell rows/cards); do
	-- not recurse through it. Hide only named direct controls there, then fully
	-- recurse through the scrollbar slider where arrow buttons are nested.
	if scroll.GetChildren then
		for _, child in ipairs({ scroll:GetChildren() }) do
			local childName = child.GetName and child:GetName() or ""
			if childName:find("ScrollUpButton", 1, true) or childName:find("ScrollDownButton", 1, true) then HideScrollArrow(scroll, bar, child) end
		end
	end
	scan(bar, 0)
	-- Template versions sometimes draw arrow glyphs directly as textures on the
	-- slider rather than inside button frames. Preserve only the plain thumb.
	if bar and bar.GetRegions then
		for _, region in ipairs({ bar:GetRegions() }) do
			if region ~= thumb and region and region.GetObjectType and region:GetObjectType() == "Texture" then
				if region.SetAlpha then region:SetAlpha(0) end
				if region.Hide then region:Hide() end
			end
		end
	end
end
function ThemeScrollBar(scroll)
	if not scroll or not scroll.GetName then return end
	local name = scroll:GetName()
	local bar = name and _G[name .. "ScrollBar"]
	if not bar then
		HideScrollArrows(scroll, nil, nil)
		if scroll.HookScript then scroll:HookScript("OnShow", function() HideScrollArrows(scroll, nil, nil) end) end
		return
	end
	if bar.SetWidth then bar:SetWidth(10) end
	if bar.ClearAllPoints then bar:ClearAllPoints() end
	if bar.SetPoint then
		bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 8, 0)
		bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 8, 0)
	end
	ThemeBackdrop(bar, THEME.bg2, THEME.border)
	local thumb = (bar.GetName and _G[(bar:GetName() or "") .. "ThumbTexture"]) or (bar.GetThumbTexture and bar:GetThumbTexture())
	if not thumb and bar.GetRegions then
		for _, region in ipairs({ bar:GetRegions() }) do
			local rname = region and region.GetName and region:GetName() or ""
			if rname:lower():find("thumb", 1, true) then thumb = region; break end
		end
	end
	if thumb then
		if thumb.SetTexture then thumb:SetTexture("Interface\\Buttons\\WHITE8x8") end
		if thumb.SetVertexColor then thumb:SetVertexColor(THEME.accent[1], THEME.accent[2], THEME.accent[3], THEME.alpha.opaque) end
	end
	HideScrollArrows(scroll, bar, thumb)
	if scroll.HookScript then scroll:HookScript("OnShow", function() HideScrollArrows(scroll, bar, thumb) end) end
	if bar.HookScript then bar:HookScript("OnShow", function() HideScrollArrows(scroll, bar, thumb) end) end
end

function UpdateScrollBarVisibility(scroll)
	if not scroll then return end
	if ScrollFrame_UpdateScrollChildRect then ScrollFrame_UpdateScrollChildRect(scroll) end
	local name = scroll.GetName and scroll:GetName()
	local bar = name and _G[name .. "ScrollBar"]
	if not bar then return end
	local range = scroll.GetVerticalScrollRange and scroll:GetVerticalScrollRange() or 0
	if range and range > 1 then bar:Show() else bar:Hide() end
end

function EnableWheelScroll(scroll, step, content)
	if not scroll or not scroll.EnableMouseWheel then return end
	scroll:EnableMouseWheel(true)
	local function move(delta)
		if not scroll.GetVerticalScrollRange or not scroll.SetVerticalScroll then return end
		local range = scroll:GetVerticalScrollRange() or 0
		local current = scroll.GetVerticalScroll and scroll:GetVerticalScroll() or 0
		scroll:SetVerticalScroll(ClampNumber(current - delta * (step or 44), 0, range))
	end
	scroll:SetScript("OnMouseWheel", function(_, delta) move(delta) end)
	if content and content.EnableMouseWheel then
		content:EnableMouseWheel(true)
		content:SetScript("OnMouseWheel", function(_, delta) move(delta) end)
	end
end
