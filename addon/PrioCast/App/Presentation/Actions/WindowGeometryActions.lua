-- One-shot actions for layout refresh scheduling.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

function CreateLayoutThrottleAction(state, refreshLayout)
	return function(_, elapsed)
		if not state.pending then return end
		state.elapsed = state.elapsed + (elapsed or 0)
		if state.elapsed >= 0.4 then
			state.pending, state.elapsed = false, 0
			refreshLayout()
		end
	end
end

function RequestLayoutRefreshAction(state)
	return function()
		-- Trailing-edge debounce: defer expensive relayout until resize events
		-- stop arriving, instead of reflowing text several times per drag.
		state.elapsed = 0
		state.pending = true
	end
end
