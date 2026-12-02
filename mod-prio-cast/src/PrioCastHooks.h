// AzerothCore player-hook adapter declaration.
#pragma once

#include "PlayerScript.h"

class Player;
class Spell;

namespace PrioCast::Server
{
    class PrioCastPlayerScript : public PlayerScript
    {
    public:
        PrioCastPlayerScript();
        void OnPlayerLogin(Player* player) override;
        void OnPlayerLogout(Player* player) override;
        void OnPlayerSpellCast(Player* player, Spell* spell, bool skipCheck) override;
    };
}
