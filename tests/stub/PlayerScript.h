// Test stub for the PlayerScript interface used by the offline server tests.
#pragma once
#include "../stubs.h"
class PlayerScript {
public:
    explicit PlayerScript(char const* /*name*/) { }
    virtual ~PlayerScript() = default;
    virtual void OnPlayerLogin(Player* /*player*/) { }
    virtual void OnPlayerLogout(Player* /*player*/) { }
    virtual bool OnPlayerCanCastItemUseSpell(Player*, Item*, SpellCastTargets const&, uint8, uint32) { return true; }
    virtual void OnPlayerSpellCast(Player* /*player*/, Spell* /*spell*/, bool /*skipCheck*/) { }
};
