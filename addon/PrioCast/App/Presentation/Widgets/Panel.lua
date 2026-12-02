-- Presentation panel factory and shared panel styling.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function StylePanel(frame, alpha)
	ThemeBackdrop(frame, { THEME.bg[1], THEME.bg[2], THEME.bg[3], alpha or THEME.bg[4] }, THEME.border)
end

