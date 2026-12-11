-- Data service for resolving and listing macro icon choices.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
local UNKNOWN_SPELL_ICON = _G.PrioCastModules and _G.PrioCastModules.UnknownSpellIcon
setfenv(1, ns)

QUESTION_ICON = "INV_Misc_QuestionMark"
macroUpdatePending = nil
function MacroIconFileName(icon)
	icon = tostring(icon or QUESTION_ICON):gsub("/", "\\")
	local name = icon:match("([^\\]+)$") or icon
	return name:gsub("%.[Bb][Ll][Pp]$", "")
end

function MacroIcon(icon)
	icon = tostring(icon or QUESTION_ICON)
	if icon == "" or icon == "?" then icon = QUESTION_ICON end
	local id = tonumber(icon)
	if id and WoWSpellAPI.getSpellInfo then
		local info = WoWSpellAPI.getSpellInfo(id)
		if info and info.icon then return info.icon end
	end
	if not icon:find("[/\\]") then
		local name = MacroIconFileName(icon):lower()
		for _, item in ipairs(MacroIconList()) do
			if MacroIconFileName(item.texture):lower() == name then return item.texture end
		end
		return "Interface\\Icons\\" .. MacroIconFileName(icon)
	end
	return icon
end
function MacroIconList()
	local icons = {}
	if type(WoWMacroAPI.getMacroIcons) == "function" then
		local ok, values = pcall(function() return { WoWMacroAPI.getMacroIcons() } end)
		if ok and #values == 1 and type(values[1]) == "table" then values = values[1] end
		if ok then
			for index, item in pairs(values) do
				local texture = type(item) == "table" and item.texture or item
				local iconIndex = type(item) == "table" and item.index or tonumber(index)
				if type(texture) == "string" and texture ~= "" then icons[#icons + 1] = ClientResponseModels.macroIcon(iconIndex, texture, type(item) == "table" and item.name) end
			end
		end
	end
	-- WotLK 3.3.5 uses the indexed GetNumMacroIcons/GetMacroIconInfo API;
	-- GetMacroIcons() is a newer table-returning replacement and may not exist.
	if #icons == 0 and type(WoWMacroAPI.getNumMacroIcons) == "function" and type(WoWMacroAPI.getMacroIconInfo) == "function" then
		local ok, count = pcall(WoWMacroAPI.getNumMacroIcons)
		if ok then
			for index = 1, tonumber(count) or 0 do
				local got, item = pcall(WoWMacroAPI.getMacroIconInfo, index)
				local texture = type(item) == "table" and item.texture or item
				if got and type(texture) == "string" and texture ~= "" then icons[#icons + 1] = type(item) == "table" and item or ClientResponseModels.macroIcon(index, texture) end
			end
		end
	end
	table.sort(icons, function(a, b) return (a.index or 0) < (b.index or 0) end)
		return icons
end
function MacroIconIndex(icon)
	local target = tostring(MacroIcon(icon)):gsub("/", "\\")
	target = (target:match("([^\\]+)$") or target):lower()
	local icons = MacroIconList()
	local questionIndex
	for _, item in ipairs(icons) do
		local key = tostring(item.texture):gsub("/", "\\")
		key = (key:match("([^\\]+)$") or key):lower()
		if key == target then return item.index or 1 end
		if key == QUESTION_ICON:lower() or key == (QUESTION_ICON .. "\\") then questionIndex = item.index end
	end
	-- WotLK requires a numeric macro icon index; prefer the built-in question mark.
	return questionIndex or 1
end
function IsQuestionIcon(icon)
	icon = tostring(icon or "")
	if icon == "" or icon == "?" then return true end
	local normalised = icon:gsub("/", "\\")
	local basename = normalised:match("([^\\]+)$") or normalised
	return basename:lower() == QUESTION_ICON:lower()
end
function ListDisplayIcon(data)
	local icon = tostring((data and data.icon) or QUESTION_ICON)
	if icon == "" or icon == "?" then icon = QUESTION_ICON end
	if IsQuestionIcon(icon) and data then
		local tooltipSpell
		for _, macroPart in ipairs({ tostring(data.prefix or ""), tostring(data.suffix or "") }) do
			for line in macroPart:gmatch("[^\r\n]+") do
				tooltipSpell = line:match("^%s*#[Ss][Hh][Oo][Ww][Tt][Oo][Oo][Ll][Tt][Ii][Pp]%s+(.+)$")
				if tooltipSpell then tooltipSpell = TrimText(tooltipSpell); break end
			end
			if tooltipSpell then break end
		end
		if tooltipSpell and tooltipSpell ~= "" then
			-- GetSpellInfo carries no icon on 3.3.5a, so the shared resolution (which
			-- falls back to the texture lookup) is the only reliable answer here.
			local iconPath = SpellDisplayIcon(tooltipSpell)
			if iconPath and iconPath ~= UNKNOWN_SPELL_ICON then return iconPath end
		end
	end
	return MacroIcon(icon)
end

