-- Single source of truth for condition fields, autocomplete text, and debug examples.

local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

CONDITION_CATALOGUE = {
	{ field="combat", choice="combat", debug="combat" },
	{ field="exists", choice="exists(@target)", debug="exists(@target)" },
	{ field="dead", choice="dead(@target)", debug="dead(@target)" },
	{ field="help", choice="help(@target)", debug="help(@target)" },
	{ field="harm", choice="harm(@target)", debug="harm(@target)" },
	{ field="class", choice="class:", debug="class(@target):DRUID" },
	{ field="stance", choice="stance:", debug="stance:1" },
	{ field="mounted", choice="mounted", debug="mounted" },
	{ field="swimming", choice="swimming", debug="swimming" },
	{ field="underwater", choice="underwater", debug="underwater" },
	{ field="rooted", choice="rooted(@target)", debug="rooted(@target)" },
	{ field="casting", choice="casting(@target)", debug={ "casting(@target)", "casting(@target):Fear" } },
	{ field="pvp", choice="pvp", debug="pvp" },
	{ field="stealth", choice="stealth", debug="stealth" },
	{ field="hp", choice="hp(@target)", debug="hp(@target)<50" },
	{ field="power", choice="power(@self)", debug={ "power>10", "power(@target)>10" } },
	{ field="powerpct", choice="powerpct(@self)", debug={ "powerpct>50", "powerpct(@target)>50" } },
	{ field="mana", choice="mana(@target)", debug="mana(@target)>100" },
	{ field="manapct", choice="manapct(@target)", debug="manapct(@target)>50" },
	{ field="cp", choice="cp(@target)", debug="cp(@target)>=3" },
	{ field="enemies", choice="enemies(", debug="enemies(8)>0" },
	{ field="allies", choice="allies(", debug="allies(8)>0" },
	{ field="enemiesinfront", choice="enemiesinfront(", debug="enemiesinfront(8)>0" },
	{ field="alliesinfront", choice="alliesinfront(", debug="alliesinfront(8)>0" },
	{ field="helpers", choice="helpers(", debug="helpers(@self)>=1" },
	{ field="harmers", choice="harmers(", debug="harmers(@self)>=1" },
	{ field="distance", choice="distance(", debug={ "distance(@target,@self)<10", "distance(@focus,@self)<10" } },
	{ field="distance3d", choice="distance3d(", debug={ "distance3d(@target,@pet)<10", "distance3d(@focus,@self)<10" } },
	{ field="behind", choice="behind(@target)", debug="behind(@target)" },
	{ field="infront", choice="infront(@target)", debug="infront(@target)" },
	{ field="level", choice="level(@target)", debug="level(@target)<80" },
	{ field="aura", choice="aura(@target):", debug="aura(@target):Rend>=2" },
	{ field="auratime", choice="auratime(@target):", debug="auratime(@target):Rend>3" },
	{ field="ready", choice="ready:", debug="ready:#12294" },
	{ field="usable", choice="usable:", debug="usable:#12294" },
	{ field="candispel", choice="candispel(@target):Abolish Disease", debug={ "candispel(@target):Abolish Disease", "candispel(@target):Cleanse", "candispel(@focus):Purge" } },
	{ field="pet", choice="pet", debug="pet" },
	{ field="moving", choice="moving(@self)", debug="moving(@target)" },
	{ field="slowed", choice="slowed(@target)", debug="slowed(@target)" },
	{ field="stunned", choice="stunned(@target)", debug="stunned(@target)" },
	{ field="incapacitated", choice="incapacitated(@target)", debug="incapacitated(@target)" },
	{ field="disoriented", choice="disoriented(@target)", debug="disoriented(@target)" },
	{ field="feared", choice="feared(@target)", debug="feared(@target)" },
	{ field="silenced", choice="silenced(@target)", debug="silenced(@target)" },
	{ field="disarmed", choice="disarmed(@target)", debug="disarmed(@target)" },
	{ field="cycloned", choice="cycloned(@target)", debug="cycloned(@target)" },
	{ field="horrored", choice="horrored(@target)", debug="horrored(@target)" },
	{ field="targeting", choice="targeting(@target,@self)", debug="targeting(@target,@self)" },
	{ field="isplayer", choice="isplayer(@target)", debug="isplayer(@target)" },
	{ field="isboss", choice="isboss(@target)", debug="isboss(@target)" },
	{ field="battleground", choice="battleground", debug="battleground" },
	{ field="item", choice="item:", debug="item:#5512>=1" },
	{ field="isequipped", choice="isequipped:", debug="isequipped:#6948" },
}

CONDITION_CHOICES, DEBUG_CONDITION_CHOICES, KNOWN_CONDITION_FIELDS, CONDITION_DEBUG_SAMPLES = {}, {}, {}, {}
for _, entry in ipairs(CONDITION_CATALOGUE) do
	KNOWN_CONDITION_FIELDS[entry.field] = true
	CONDITION_CHOICES[#CONDITION_CHOICES + 1] = entry.choice
	if entry.debug then
		local examples = type(entry.debug) == "table" and entry.debug or { entry.debug }
		local example = examples[1]
		CONDITION_DEBUG_SAMPLES[entry.field] = example
		CONDITION_DEBUG_SAMPLES[entry.choice] = example
		DEBUG_CONDITION_CHOICES[#DEBUG_CONDITION_CHOICES + 1] = example
		CONDITION_DEBUG_SAMPLES[example] = example
	end
end
for _, spec in ipairs({ "@self", "@focus", "@target", "@pet", "@unit(Name)", "!skip", "skip" }) do
	CONDITION_CHOICES[#CONDITION_CHOICES + 1] = spec
end
