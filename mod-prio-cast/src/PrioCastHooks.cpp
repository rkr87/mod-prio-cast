// AzerothCore player lifecycle and item-use hook adapters.
#include "PrioCastHooks.h"
#include "PrioCastInternal.h"
#include "PrioCastItemTrigger.h"

#include "Player.h"
#include "ItemTemplate.h"
#include "Spell.h"
#include "SpellMgr.h"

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

    bool PrioCastPlayerScript::OnPlayerCanCastItemUseSpell(Player* player, Item* item, SpellCastTargets const& /*targets*/, uint8 castCount, uint32 /*glyphIndex*/)
    {
        if (!player || !item || !IsTriggerItem(item->GetEntry())) return true;
        EnsurePrioCastConfig();
        if (ItemTemplate const* proto = item->GetTemplate())
            if (SpellInfo const* carrier = sSpellMgr->GetSpellInfo(proto->Spells[0].SpellId))
                Spell::SendCastResult(player, carrier, castCount, SPELL_FAILED_DONT_REPORT);
        HandleTriggerItemUse(player, item);
        return false;
    }

    PrioCastItemScript::PrioCastItemScript() : ItemScript("PrioCastItemScript") { }

    bool PrioCastItemScript::OnUse(Player* player, Item* item, SpellCastTargets const& /*targets*/)
    {
        (void)player;
        (void)item;
        return false;
    }
}
