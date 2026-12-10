// AzerothCore player-hook adapter declaration.
#pragma once

#include "ItemScript.h"
#include "PlayerScript.h"

class Item;
class Player;
class Spell;
class SpellCastTargets;

namespace PrioCast::Server
{
    class PrioCastPlayerScript : public PlayerScript
    {
    public:
        PrioCastPlayerScript();
        void OnPlayerLogin(Player* player) override;
        void OnPlayerLogout(Player* player) override;
        bool OnPlayerCanCastItemUseSpell(Player* player, Item* item, SpellCastTargets const& targets, uint8 castCount, uint32 glyphIndex) override;
    };

    // Routes use of the configured trigger item into the evaluator.
    class PrioCastItemScript : public ItemScript
    {
    public:
        PrioCastItemScript();
        bool OnUse(Player* player, Item* item, SpellCastTargets const& targets) override;
    };
}
