// World queries and evaluation support for PrioCast rotation conditions.
#include "PrioCastInternal.h"

#include <cctype>

#include "Cell.h"
#include "CellImpl.h"
#include "DBCStructure.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "ObjectAccessor.h"
#include "ObjectGuid.h"
#include "Player.h"
#include "Spell.h"
#include "SpellAuras.h"
#include "SpellDefines.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "TemporarySummon.h"
#include "Unit.h"

#include <type_traits>

#include "UnitDefines.h"

#include <algorithm>
#include <cmath>
#include <list>
#include <string>
#include <vector>

// AzerothCore renamed ItemTemplate's display name to Name1. Accept either so a
// module build does not depend on one core revision.
template <typename Template>
std::string PrioCastItemName(Template const& proto)
{
    if constexpr (requires { proto.Name1; })
        return proto.Name1;
    else if constexpr (requires { proto.Name; })
        return proto.Name;
    else
        return {};
}

namespace PrioCast::Server
{
    using Conditions::Atom;
    using Conditions::CmpOp;
    using Conditions::Entry;
    using Conditions::ParsedPayload;

    // Player selections define their current target outside combat; combat
    // victims define it for creatures and other non-player units.
    Unit* CurrentTargetForSpec(Unit* unit)
    {
        if (!unit) return nullptr;
        if (Player* targetPlayer = unit->ToPlayer()) return targetPlayer->GetSelectedUnit();
        return unit->GetVictim();
    }

    // ------------------------------------------------------------------
    // distance helpers (2D / 3D yards)
    // ------------------------------------------------------------------
    float Dist2D(WorldObject const* a, WorldObject const* b)
    {
        float dx = a->GetPositionX() - b->GetPositionX();
        float dy = a->GetPositionY() - b->GetPositionY();
        return std::sqrt(dx * dx + dy * dy);
    }

    float Dist3D(WorldObject const* a, WorldObject const* b)
    {
        float dx = a->GetPositionX() - b->GetPositionX();
        float dy = a->GetPositionY() - b->GetPositionY();
        float dz = a->GetPositionZ() - b->GetPositionZ();
        return std::sqrt(dx * dx + dy * dy + dz * dz);
    }

    // +1 = target facing you, -1 = target facing away (player is behind target)
    double FacingDot(Unit const* target, WorldObject const* other)
    {
        float dx = other->GetPositionX() - target->GetPositionX();
        float dy = other->GetPositionY() - target->GetPositionY();
        float len = std::sqrt(dx * dx + dy * dy);
        if (len < 0.01f)
            return 1.0;   // on top of each other: treat as in front
        float ox = std::cos(target->GetOrientation());
        float oy = std::sin(target->GetOrientation());
        return (dx * ox + dy * oy) / len;
    }

    // ------------------------------------------------------------------
    // aura / unit helpers
    // ------------------------------------------------------------------
    bool HasAuraSafe(Unit* unit, uint32 spellId)
    {
        return unit && spellId && unit->HasAura(spellId);
    }

    // ------------------------------------------------------------------
    // target selection — mirror what the client would do for a bare /cast.
    // Self-target spells (Bloodrage, Sweeping Strikes, ...) go on the
    // player even with an enemy selected; other spells go on the
    // selected target, or (no selection) on nothing, which makes
    // CheckExplicitTarget fail for spells that need an explicit target
    // and pass for untargeted/AoE spells.
    // ------------------------------------------------------------------
    Unit* ResolveCastTarget(Player* player, Unit* target, SpellInfo const* spellInfo, bool explicitTarget)
    {
        if (explicitTarget && target)
            return target;   // player-declared override ([@pet] etc.) wins
        if (spellInfo && spellInfo->IsSelfCast())
            return static_cast<Unit*>(player);
        if (target)
            return target;
        return nullptr;   // spell needs no explicit target (e.g. cleave) or can't cast
    }

    // A spell cast or channel of ours is in flight (the cast bar is running).
    // 3.3.5a has no client-side cast queue — starting another spell cancels the
    // bar — so the macro must not fire while this returns true.
    // Use the core's own predicate (same one the AI uses): an unfinished
    // GENERIC-type spell with GetCastTime() != 0, or any channel in flight.
    // NOT "m_currentSpells[CURRENT_GENERIC_SPELL] != nullptr": a finished or
    // delayed/queued instant stays in that slot for the rest of the GCD, which
    // would hold the macro forever while combat-spamming — GetCurrentSpell
    // alone is NOT a cast-bar check.
    // Melee swings and auto-repeats (wands / Auto Shot) don't block.
    bool IsOwnCastInFlight(Player* player)
    {
        return player->IsNonMeleeSpellCast(/*withDelayed=*/false, /*skipChanneled=*/false, /*skipAutorepeat=*/true);
    }

    // ------------------------------------------------------------------
    // castability probe — the silent heart of the module.
    //
    // Spell::CheckCast(true) sends NOTHING to the client and consumes
    // nothing (no power, no cooldown, no charges, no GCD). It runs the
    // exact validation prepare() runs: cooldowns, GCD, stance/form
    // requirements, caster aura-state requirements (such as those for
    // Overpower, Revenge, or Victory Rush), stun /
    // silence checks, range, LoS, pet presence, and more. The one edge
    // case worth noting: none — the probe loads the spell's scripts first,
    // exactly like prepare() does, so even SpellScript CheckCast hooks
    // are honoured. The probe sends NO client errors and consumes nothing.
    //
    // Note: during the global cooldown the probe reports NOT_READY —
    // which is the truth: a spell on GCD cannot be cast right now. This
    // also means a macro press swallowed by the GCD casts nothing extra.
    // ------------------------------------------------------------------
    // resolve the cast target for any spell id (used by probe + real cast)
    Unit* CastTargetFor(Player* player, Unit* selectedTarget, uint32 spellId, bool explicitTarget)
    {
        SpellInfo const* spellInfo = sSpellMgr ? sSpellMgr->GetSpellInfo(spellId) : nullptr;
        return ResolveCastTarget(player, selectedTarget, spellInfo, explicitTarget);
    }

    SpellCastResult ProbeCast(Player* player, Unit* castTarget, uint32 spellId)
    {
        SpellInfo const* spellInfo = sSpellMgr ? sSpellMgr->GetSpellInfo(spellId) : nullptr;
        if (!spellInfo)
            return SPELL_FAILED_SPELL_UNAVAILABLE;

        Spell spell(player, spellInfo, TRIGGERED_NONE, ObjectGuid::Empty);
        SpellCastTargets targets;
        if (castTarget)
            targets.SetUnitTarget(castTarget);
        spell.InitExplicitTargets(targets);
        // prepare() loads the spell's scripts BEFORE CheckCast; mirror that so
        // script-driven CheckCast hooks are honoured too. The probe Spell is
        // destroyed right after, which unloads them again.
        spell.LoadScripts();
        return spell.CheckCast(true);
    }

    // if every ACTUAL effect of the spell is immune for the resolved target, the cast is
    // pure waste (GCD, cooldown, no effect) — skip it exactly as if the core had refused.
    // This is what stops macros spamming Rend/Rupture/Exorcism/... into targets immune to
    // the effect's mechanic (boss mechanic-immunity auras), school (Ice Block vs damage)
    // or effect type. Note: NOT the same as CheckCast — CheckCast does NOT verify target
    // immunities; this runs before the probe. Creature-type spell restrictions (Exorcism
    // vs non-undead/demons) are already enforced by the core's CheckTarget via CheckCast.
    bool TargetFullyImmune(Player* player, Unit* castTarget, SpellInfo const* spellInfo)
    {
        if (!castTarget)
            return false;
        uint32 realEffects = 0;
        uint32 immuned = 0;
        for (uint32 i = 0; i < MAX_SPELL_EFFECTS; ++i)
        {
            if (!spellInfo->Effects[i].IsEffect())
                continue;
            ++realEffects;
            if (castTarget->IsImmunedToSpellEffect(spellInfo, i, player))
                ++immuned;
        }
        return realEffects > 0 && immuned == realEffects;
    }

    bool IsCastable(Player* player, Unit* castTarget, uint32 spellId)
    {
        SpellCastResult probe = ProbeCast(player, castTarget, spellId);
        if (probe != SPELL_CAST_OK)
            return false;
        SpellInfo const* spellInfo = sSpellMgr ? sSpellMgr->GetSpellInfo(spellId) : nullptr;
        return !spellInfo || !TargetFullyImmune(player, castTarget, spellInfo);
    }

    bool IsEquippedItem(Player* player, uint32 itemId)
    {
        if (!player || !itemId)
            return false;
        // Player exposes no IsEquippedItem in 3.3.5; GetItemByEntry searches
        // inventory, bags and equipment slots, so the slot decides.
        Item* item = player->GetItemByEntry(itemId);
        return item && item->IsEquipped();
    }

    uint32 ItemIdForName(std::string const& name)
    {
        std::string key;
        key.reserve(name.size());
        for (char c : name)
        {
            if (c == ' ' || c == '\t') continue;   // tolerate spacing in item names
            key.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
        }
        if (key.empty())
            return 0;
        // ObjectMgr has no item-name lookup, so match against the template store.
        // Names are only known when the world database is loaded; without it the
        // named form cannot resolve and stays false rather than matching wrongly.
        if (!sObjectMgr)
            return 0;
        ItemTemplateContainer const* store = sObjectMgr->GetItemTemplateStore();
        if (!store)
            return 0;
        for (auto const& entry : *store)
        {
            std::string const name = PrioCastItemName(entry.second);
            std::string normalised;
            normalised.reserve(name.size());
            for (char c : name)
            {
                if (c == ' ' || c == '\t') continue;
                normalised.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
            }
            if (normalised == key)
                return entry.second.ItemId;
        }
        return 0;
    }

    bool IsItemUsableBy(Player* player, uint32 itemId)
    {
        if (!player || !itemId)
            return false;
        // GetItemCount already spans equipment, inventory and bag slots, so one
        // check covers worn and carried copies alike. It runs before every use
        // attempt so a foreign item id can never reach the core's item-use path.
        return player->GetItemCount(itemId) > 0;
    }

    uint32 ItemOnUseSpell(Player* player, uint32 itemId)
    {
        if (!player || !itemId)
            return 0;
        Item* item = player->GetItemByEntry(itemId);
        if (!item)
            return 0;
        ItemTemplate const* proto = item->GetTemplate();
        if (!proto)
            return 0;
        for (uint8 i = 0; i < MAX_ITEM_PROTO_SPELLS; ++i)
            if (proto->Spells[i].SpellId && proto->Spells[i].SpellTrigger == ITEM_SPELLTRIGGER_ON_USE)
                return uint32(proto->Spells[i].SpellId);
        return 0;
    }

    // Works across core generations: older cores answer Player::HasSpellCooldown,
    // current AzerothCore routes the query through SpellHistory. This has to be a
    // template so the unused branch is discarded rather than compiled.
    // Items key their cooldown by the spell AND the item entry. SpellHistory looks
    // up the item's template category when given the item, so a spell-only query
    // misses it and leaves the row looking ready while the core refuses the use.
    template <typename PlayerT>
    bool CooldownProbe(PlayerT* player, uint32 spellId, uint32 itemId)
    {
        if constexpr (requires { player->GetSpellHistory()->HasCooldown(spellId, itemId); })
            // Cores differ on whether an item's cooldown is stored against the
            // item entry or the spell alone, so both keys have to be asked.
            return player->GetSpellHistory()->HasCooldown(spellId, itemId)
                || player->GetSpellHistory()->HasCooldown(spellId, 0);
        else if constexpr (requires { player->HasSpellCooldown(spellId); })
            return player->HasSpellCooldown(spellId);
        else
            return false;   // no cooldown API: the core still enforces it on use
    }

    bool ItemSpellOnCooldown(Player* player, uint32 spellId, uint32 itemId)
    {
        if (!player || !spellId)
            return false;
        return CooldownProbe(player, spellId, itemId);
    }

    UseItemResult UseOwnedItem(Player* player, uint32 itemId, Unit* target)
    {
        if (!IsItemUsableBy(player, itemId))
            return UseItemResult::NotOwned;
        Item* item = player->GetItemByEntry(itemId);
        if (!item)
            return UseItemResult::NotOwned;
        // Only items with an on-use spell are worth retrying later in the
        // rotation; anything else has no action to perform.
        if (!ItemOnUseSpell(player, itemId))
            return UseItemResult::UseFailed;
        // CanUseItem succeeds with EQUIP_ERR_OK, which is zero: compare the
        // result rather than negating it.
        if (player->CanUseItem(item) != EQUIP_ERR_OK)
            return UseItemResult::UseFailed;
        // Hand the item to the core's own use path: it walks the template's
        // ON_USE spells, applies the item cooldown and charges, and re-checks
        // possession and usability against the item itself.
        SpellCastTargets targets;
        if (target)
            targets.SetUnitTarget(target);
        player->CastItemUseSpell(item, targets, 0, 0);
        return UseItemResult::Ok;
    }

    char const* UseItemResultName(UseItemResult result)
    {
        switch (result)
        {
            case UseItemResult::Ok:         return "OK";
            case UseItemResult::NotOwned:   return "NOT_OWNED";
            case UseItemResult::UseFailed:  return "USE_FAILED";
        }
        return "UNKNOWN";
    }

    char const* CastResultName(SpellCastResult result)
    {
        switch (result)
        {
            case SPELL_CAST_OK:                     return "OK";
            case SPELL_FAILED_SUCCESS:              return "OK";
            case SPELL_FAILED_NO_POWER:             return "NO_POWER";
            case SPELL_FAILED_AFFECTING_COMBAT:     return "AFFECTING_COMBAT";
            case SPELL_FAILED_BAD_TARGETS:          return "BAD_TARGETS";
            case SPELL_FAILED_CASTER_AURASTATE:     return "CASTER_AURASTATE";   // e.g. required aura state (Overpower/Revenge/...) missing
            case SPELL_FAILED_CASTER_DEAD:          return "CASTER_DEAD";
            case SPELL_FAILED_DONT_REPORT:          return "DONT_REPORT";
            case SPELL_FAILED_FLEEING:              return "FLEEING";
            case SPELL_FAILED_LINE_OF_SIGHT:        return "LINE_OF_SIGHT";
            case SPELL_FAILED_MOVING:               return "MOVING";
            case SPELL_FAILED_NOT_BEHIND:           return "NOT_BEHIND";
            case SPELL_FAILED_NOT_READY:            return "NOT_READY (cooldown/GCD/DR)";
            case SPELL_FAILED_NO_PET:               return "NO_PET";
            case SPELL_FAILED_OUT_OF_RANGE:         return "OUT_OF_RANGE";
            case SPELL_FAILED_PACIFIED:             return "PACIFIED";
            case SPELL_FAILED_SILENCED:             return "SILENCED";
            case SPELL_FAILED_SPELL_IN_PROGRESS:    return "SPELL_IN_PROGRESS";
            case SPELL_FAILED_SPELL_UNAVAILABLE:    return "SPELL_UNAVAILABLE";
            case SPELL_FAILED_STUNNED:              return "STUNNED";
            case SPELL_FAILED_TOO_CLOSE:            return "TOO_CLOSE";
            case SPELL_FAILED_UNIT_NOT_INFRONT:     return "UNIT_NOT_INFRONT";
            case SPELL_FAILED_UNKNOWN:              return "UNKNOWN";
            default:                                return "error";
        }
    }

    // ------------------------------------------------------------------
    // count units of a side within radius (uses the same Grid visitor
    // machinery the AI uses). Hostile: alive, targetable for attack, no
    // totems/triggers/critters; friendly: alive, excludes self.
    // ------------------------------------------------------------------
    std::list<Unit*> CollectUnitsInRange(WorldObject const* obj, Unit const* reference, float radius, bool hostile)
    {
        std::list<Unit*> found;
        if (hostile)
        {
            Acore::AnyUnfriendlyNoTotemUnitInObjectRangeCheck check(obj, reference, radius);
            Acore::UnitListSearcher<Acore::AnyUnfriendlyNoTotemUnitInObjectRangeCheck> searcher(obj, found, check);
            Cell::VisitObjects(obj, searcher, radius);
        }
        else
        {
            Acore::AnyFriendlyNotSelfUnitInObjectRangeCheck check(obj, reference, radius, false);
            Acore::UnitListSearcher<Acore::AnyFriendlyNotSelfUnitInObjectRangeCheck> searcher(obj, found, check);
            Cell::VisitObjects(obj, searcher, radius);
        }
        return found;
    }

    uint32 CountUnitsInRange(WorldObject const* obj, Unit const* reference, float radius, bool hostile)
    {
        return static_cast<uint32>(CollectUnitsInRange(obj, reference, radius, hostile).size());
    }

    // Counts living targetable units in the forward half-plane of centre.
    // The dot test uses a 180-degree front hemisphere (strictly in front).
    uint32 CountUnitsInFront(Unit* centre, float radius, bool hostile)
    {
        if (!centre) return 0;
        auto units = CollectUnitsInRange(centre, centre, radius, hostile);
        uint32 count = 0;
        for (Unit* unit : units)
            if (FacingDot(centre, unit) > 0.0) ++count;
        return count;
    }

    Unit* ResolveUnitGuid(Player* requester, std::string const& encoded)
    {
        if (!requester || encoded.empty()) return nullptr;
        std::string hex = encoded;
        if (hex.compare(0, 2, "0x") == 0 || hex.compare(0, 2, "0X") == 0) hex.erase(0, 2);
        if (hex.empty() || hex.size() > 16
            || !std::all_of(hex.begin(), hex.end(), [](unsigned char c) { return std::isxdigit(c); })) return nullptr;
        uint64 raw = 0;
        try { raw = std::stoull(hex, nullptr, 16); } catch (...) { return nullptr; }
        if (!raw) return nullptr;
        Unit* unit = ObjectAccessor::GetUnit(*requester, ObjectGuid(raw));
        return unit && unit->IsInMap(requester) ? unit : nullptr;
    }

    struct ExactUnitNameCheck
    {
        std::string name;
        bool operator()(Unit* unit) const { return unit && ToLower(unit->GetName()) == name; }
    };

    Unit* ResolveUniqueUnitName(Player* requester, std::string const& rawName)
    {
        if (!requester) return nullptr;
        std::string const name = ToLower(Trim(rawName));
        if (name.empty()) return nullptr;
        if (ToLower(requester->GetName()) == name) return static_cast<Unit*>(requester);

        // Prefer the online-player index when the match shares the requester's
        // map. If it is elsewhere, keep searching the local grid rather than
        // treating an out-of-map player with the same name as a final miss.
        if (Player* namedPlayer = ObjectAccessor::FindPlayerByName(rawName, true))
            if (namedPlayer->IsInMap(requester)) return static_cast<Unit*>(namedPlayer);

        std::list<Unit*> found;
        ExactUnitNameCheck check{ name };
        Acore::UnitListSearcher<ExactUnitNameCheck> searcher(requester, found, check);
        Cell::VisitObjects(requester, searcher, 500.0f);
        Unit* match = nullptr;
        for (Unit* unit : found)
        {
            if (!unit || !unit->IsInMap(requester)) continue;
            if (match && match->GetGUID() != unit->GetGUID()) return nullptr; // ambiguous local exact-name match
            match = unit;
        }
        return match;
    }

    // The harm/help side is relative to the selected victim, not the requesting player.
    uint32 CountUnitsTargeting(Unit* victim, bool harmful)
    {
        if (!victim) return 0;
        // Unit targets are resolved within one map's loaded grid. This broad
        // traversal bound is internal to the visitor and is not a condition radius.
        auto units = CollectUnitsInRange(victim, victim, 500.0f, harmful);
        uint32 count = 0;
        for (Unit* unit : units)
        {
            if (CurrentTargetForSpec(unit) == victim) ++count;
        }
        return count;
    }



} // namespace PrioCast::Server
