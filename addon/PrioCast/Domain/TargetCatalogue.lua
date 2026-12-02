-- Domain vocabulary and examples for supported rotation targets.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

TARGETS = { "", "self", "target", "targettarget", "targettargettarget", "pet", "pettarget", "focus", "unit" }
DEBUG_UNIT_SPECS = { "@self", "@target", "@targettarget", "@targettargettarget", "@pet", "@pettarget", "@focus", "@unit(Name)" }
