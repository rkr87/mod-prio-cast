// AzerothCore player lifecycle and trigger-spell hook adapter.
#include "PrioCastHooks.h"
#include "PrioCastInternal.h"

#include "Duration.h"
#include "ObjectAccessor.h"
#include "Player.h"
#include "Spell.h"
#include "SpellInfo.h"

namespace PrioCast::Server
{
    PrioCastPlayerScript::PrioCastPlayerScript() : PlayerScript("PrioCastPlayerScript") { }

    void PrioCastPlayerScript::OnPlayerLogin(Player* player)
    {
        EnsurePrioCastConfig();
        if (!g_triggerAutoLearn.load(std::memory_order_relaxed)) return;
        uint32 const id = g_triggerSpellId.load(std::memory_order_relaxed);
        if (id && !player->HasSpell(id)) player->learnSpell(id);
    }

    void PrioCastPlayerScript::OnPlayerLogout(Player* player)
    {
        if (player) CleanupPlayerTransientState(player->GetGUID().GetCounter());
    }

    void PrioCastPlayerScript::OnPlayerSpellCast(Player* player, Spell* spell, bool /*skipCheck*/)
    {
        EnsurePrioCastConfig();
        if (!spell || !IsPrioCastEnabled()) return;
        if (spell->m_spellInfo->Id != g_triggerSpellId.load(std::memory_order_relaxed)) return;

        ObjectGuid guid = player->GetGUID();
        player->m_Events.AddEventAtOffset([guid]()
        {
            if (Player* current = ObjectAccessor::FindPlayer(guid))
                EvaluateStoredPayload(current);
        }, Milliseconds(1));
    }
}
