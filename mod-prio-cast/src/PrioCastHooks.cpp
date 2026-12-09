// AzerothCore player lifecycle, spell-cast and item-use hook adapters.
#include "PrioCastHooks.h"
#include "PrioCastInternal.h"
#include "PrioCastItemTrigger.h"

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
        if (!g_triggerItemAutoGrant.load(std::memory_order_relaxed)) return;
        GrantTriggerItem(player);
    }

    void PrioCastPlayerScript::OnPlayerLogout(Player* player)
    {
        if (player) CleanupPlayerTransientState(player->GetGUID().GetCounter());
    }

    void PrioCastPlayerScript::OnPlayerSpellCast(Player* player, Spell* spell, bool /*skipCheck*/)
    {
        EnsurePrioCastConfig();
        if (!spell || !IsPrioCastEnabled()) return;
        // The trigger item is authoritative; a leftover carrier-spell macro must not
        // double-evaluate the rotation once the item has taken over.
        if (g_triggerItemId.load(std::memory_order_relaxed)) return;
        if (spell->m_spellInfo->Id != g_triggerCarrierSpellId.load(std::memory_order_relaxed)) return;

        ObjectGuid guid = player->GetGUID();
        player->m_Events.AddEventAtOffset([guid]()
        {
            if (Player* current = ObjectAccessor::FindPlayer(guid))
                EvaluateStoredPayload(current);
        }, Milliseconds(1));
    }

    PrioCastItemScript::PrioCastItemScript() : ItemScript("PrioCastItemScript") { }

    bool PrioCastItemScript::OnUse(Player* player, Item* item, SpellCastTargets const& /*targets*/)
    {
        EnsurePrioCastConfig();
        return HandleTriggerItemUse(player, item);
    }
}
