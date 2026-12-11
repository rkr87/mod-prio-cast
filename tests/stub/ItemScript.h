// Test stub for the ItemScript interface used by the offline server tests.
#pragma once
#include "../stubs.h"

class ItemScript {
public:
    explicit ItemScript(char const* /*name*/) { }
    virtual ~ItemScript() = default;
    // Called when a player uses an item; returning true suppresses the core cast.
    virtual bool OnUse(Player* /*player*/, Item* /*item*/, SpellCastTargets const& /*targets*/) { return false; }
};
