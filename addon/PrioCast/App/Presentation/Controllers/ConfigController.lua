-- Presentation controller for configuration visibility and tab navigation.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function ToggleConfigFrame()
	CreateConfigFrame()
	if cfgFrame:IsShown() then
		SaveRotationDraft(); SaveWindowGeometry(); cfgFrame:Hide(); return
	end
	LoadRotationIntoForm(GetCharacterPreference("criteriaText") or "", GetCharacterPreference("draftRows"), GetCharacterPreference("draftMode"))
	cfgFrame:Show()
	SelectConfigTab("Rotation")
end
SubscribePrioCastEvent("presentation/config-toggle-requested", ToggleConfigFrame)

function CreateConfigNavigation(names, pages, tabs, setTabVisual)
	local navigation = { activeTab = nil }
	navigation.Select = function(name)
		if navigation.activeTab == "Rotation" then SaveRotationDraft() end
		navigation.activeTab = name
		for pageName, page in pairs(pages) do
			if pageName == name then page:Show() else page:Hide() end
		end
		for index, tabButton in ipairs(tabs) do setTabVisual(tabButton, names[index] == name) end
		if name == "Lists" and UpdateListPanel then UpdateListPanel() end
	end
	return navigation
end
