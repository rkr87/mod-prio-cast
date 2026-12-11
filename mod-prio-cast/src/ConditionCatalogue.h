// Canonical names for the server condition language; obsolete field spellings are rejected.
#pragma once

#include <string_view>

namespace PrioCast::Conditions
{
    inline constexpr std::string_view CONDITION_NAMES[] = {
        "combat", "exists", "dead", "help", "harm", "stance", "mounted", "swimming", "underwater", "rooted",
        "casting", "pvp", "stealth", "hp", "power", "powerpct", "mana", "manapct", "cp", "enemies", "allies",
        "enemiesinfront", "alliesinfront", "helpers", "harmers", "distance", "distance3d", "behind", "infront", "level",
        "aura", "auratime", "ready", "usable", "candispel", "pet", "moving", "slowed", "stunned",
        "incapacitated", "disoriented", "feared", "silenced", "disarmed", "cycloned", "horrored", "targeting",
        "isplayer", "isboss", "battleground", "item", "isequipped", "class"
    };

    inline constexpr std::string_view TARGET_SPEC_TYPES[] = {
        "self", "target", "targettarget", "targettargettarget", "pet", "pettarget", "unit", "unitguid"
    };

    inline constexpr std::string_view CanonicalConditionName(std::string_view name)
    {
        for (std::string_view item : CONDITION_NAMES)
            if (item == name) return item;
        return {};
    }

    inline constexpr bool IsKnownConditionName(std::string_view name)
    {
        return !CanonicalConditionName(name).empty();
    }

    inline constexpr bool IsKnownTargetSpecType(std::string_view name)
    {
        for (std::string_view type : TARGET_SPEC_TYPES)
            if (type == name) return true;
        return false;
    }
}
