// AzerothCore player-hook adapter declaration.
#pragma once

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

    // Removes the obsolete pre-item trigger spell from a logging-in player.
    void RemoveLegacyTriggerSpell(Player* player);

}
