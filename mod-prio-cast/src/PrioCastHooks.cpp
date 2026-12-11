// AzerothCore player lifecycle and item-use hook adapters.
#include "PrioCastHooks.h"
#include "PrioCastInternal.h"
#include "PrioCastItemTrigger.h"

#include "Player.h"
#include "ItemTemplate.h"
#include "Spell.h"
#include "SpellMgr.h"

#include <type_traits>

namespace PrioCast::Server
{
    namespace
    {
        constexpr uint32 LEGACY_TRIGGER_SPELL_ID = 47322;   // Dragonblight Test Spell 02
        constexpr uint8 ALL_SPEC_MASKS = 255;               // the core's SPEC_MASK_ALL
    }

    PrioCastPlayerScript::PrioCastPlayerScript() : PlayerScript("PrioCastPlayerScript") { }

    void RemoveLegacyTriggerSpell(Player* player)
    {
        if (!player) return;
        // Old AC: (spell, disabled, learnLowRank, specMask); current AC: (spell, specMask, onlyTemporary, send).
        if constexpr (std::is_same_v<decltype(&Player::removeSpell), void (Player::*)(uint32, uint8, bool, bool)>)
            player->removeSpell(LEGACY_TRIGGER_SPELL_ID, ALL_SPEC_MASKS, false);
        else
            player->removeSpell(LEGACY_TRIGGER_SPELL_ID, false, true, ALL_SPEC_MASKS);
    }

    void PrioCastPlayerScript::OnPlayerLogin(Player* player)
    {
        EnsurePrioCastConfig();
        RemoveLegacyTriggerSpell(player);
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

}
