/*
 * Server module entry point for registration, configuration and player lifecycle handling.
 * This file is part of the PrioCast module.
 *
 * PrioCast provides priority conditional spell casting for AzerothCore (WotLK 3.3.5a).
 * The addon trigger spell asks the server to evaluate the player's parsed rotation;
 * one press casts at most one eligible spell.
 *
 * Condition atoms use the canonical language documented in the addon Guide:
 *
 *   hp(@target)<35, hp(@self)<50, exists(@target), moving(@target)
 *   aura(@target):Rend, aura(@target,@self):Rend
 *   auratime(@target,@self):Rend>3
 *   enemies(8,@target)>=2, harmers(@self)>=2
 *   distance(@target,@self)<10, distance3d(@target,@pet)<15
 *   isboss(@target), targeting(@target,@self), isplayer(@target)
 *   casting(@target), casting(@target):Fear
 *
 * Unit-bound checks accept explicit @-specs. Distance defaults to @target and
 * @self. Helpers/harmers count friendly/hostile units that target the specified
 * unit; they do not accept a radius. Unsupported or unavailable specs fail
 * closed. A leading ! negates a condition; skip and !skip are low-power row
 * policies, not conditions.
 *
 * Before casting, each candidate is probed with Spell::CheckCast(true) on a
 * throw-away Spell. The probe does not send errors or consume resources. The
 * first eligible spell that passes its conditions and castability check is
 * cast, then evaluation stops for that press.
 */

#include "Cell.h"
#include "CellImpl.h"
#include "Chat.h"
#include "CommandScript.h"
#include "ConditionParser.h"
#include "Creature.h"
#include "PrioCastInternal.h"
#include "PrioCastCommand.h"
#include "PrioCastHooks.h"
#include "Config.h"          // PrioCast.Enabled / PrioCast.DisabledConditions
#include "DatabaseEnv.h"     // CharacterDatabase — prio_cast_config lives with the character
#include "DBCStructure.h"    // MAX_SPELL_EFFECTS
#include "Duration.h"       // Milliseconds
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "Log.h"             // config load diagnostics
#include "ObjectAccessor.h"  // FindPlayer for deferred trigger evaluation
#include "ObjectGuid.h"
#include "Player.h"
#include "PlayerScript.h"    // Login and spell-cast hooks
#include "ScriptMgr.h"
#include "SharedDefines.h"
#include "Spell.h"
#include "SpellAuras.h"
#include "SpellDefines.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "TemporarySummon.h" // Minion/Guardian definitions
#include "Unit.h"
#include "UnitDefines.h"     // UNIT_STATE_STUNNED
#include "WorldScript.h"    // OnAfterConfigLoad reload hook
#include "WorldSession.h"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <ctime>
#include <cstring>
#include <list>
#include <iomanip>
#include <sstream>
#include <mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using namespace Acore::ChatCommands;

namespace PrioCast::Server
{
    namespace
    {
        // Mirrors NON_ROTATION_IDS in the addon's ProfessionSkills.lua.
        constexpr uint32 NON_ROTATION_SPELL_IDS[] = {
            2018, 3100, 3538, 9785, 29844, 51300,          // Blacksmithing
            2259, 3101, 3464, 11611, 28596, 28597, 51304,  // Alchemy
            2108, 3104, 3811, 10662, 32549, 51302,         // Leatherworking
            3908, 3909, 3910, 12180, 26790, 51309,         // Tailoring
            4036, 4037, 4038, 12656, 30350, 51306,         // Engineering
            7411, 7412, 7413, 13920, 28029, 51313,         // Enchanting
            2366, 2368, 3570, 11993, 28695, 50300,         // Herbalism
            2575, 2576, 3564, 10248, 29354, 50310,         // Mining
            8613, 8617, 8618, 10768, 32678, 50305,         // Skinning
            25229, 25230, 28894, 28895, 28897, 51311,      // Jewelcrafting
            45357, 45358, 45359, 45360, 45361, 45363,      // Inscription
            2550, 3102, 3413, 18260, 33359, 51296,         // Cooking
            3273, 3274, 7924, 10846, 27028, 45542,         // First Aid
            7620, 7731, 7732, 18248, 33095, 64484,         // Fishing
            2580, 2383, 43308,                             // Find Minerals, Find Herbs, Find Fish
            2656, 2657, 3569, 10097, 29356,                // Smelting
            13262, 51005, 31252, 55503,                    // Disenchant, Milling, Prospecting, Lifeblood
            818, 25535, 44437,                             // Campfires
        };
    }

    bool IsNonRotationSpellId(uint32_t spellId)
    {
        for (uint32 const id : NON_ROTATION_SPELL_IDS)
            if (id == spellId)
                return true;
        return false;
    }

    bool IsNonRotationSpellRow(uint32_t spellId)
    {
        if (!spellId || IsNonRotationSpellId(spellId))
            return true;
        if (uint32 const trigger = g_triggerSpellId.load(std::memory_order_relaxed))
            if (spellId == trigger)
                return true;
        if (!sSpellMgr)
            return false;
        if (SpellInfo const* info = sSpellMgr->GetSpellInfo(spellId))
            return info->IsPassive();
        return false;   // unknown ids are skipped at cast time, not a rotation-shape error
    }

    using PrioCast::Conditions::Atom;
    using PrioCast::Conditions::CmpOp;
    using PrioCast::Conditions::Entry;
    using PrioCast::Conditions::ParsedPayload;

    constexpr float ENEMY_COUNT_RADIUS = 8.0f;    // yd, used by [enemies>N]
    constexpr float ALLY_COUNT_RADIUS  = 10.0f;   // yd, used by [allies>N]

    // Stealth and Prowl aura IDs.
    const std::vector<uint32> STEALTH_AURAS = { 1784, 6783 };

    // stance:N numeric form (warrior) — matches [stance:1..3] semantics
    uint32 const STANCE_AURAS[4] = { 0, /*1 Battle*/ 2457, /*2 Defensive*/ 71, /*3 Berserker*/ 2458 };

    // stance/form aliases (lowercased name -> aura id)
    const std::unordered_map<std::string, uint32> STANCE_ALIASES = {
        { "battle", 2457 }, { "defensive", 71 }, { "berserker", 2458 },
        { "bear", 5487 }, { "direbear", 9634 }, { "cat", 768 },
        { "moonkin", 24858 }, { "shadow", 15473 }, { "tree", 33891 }, { "treeoflife", 33891 },
    };

    // aura name aliases for non-castable auras (lowercased name -> spell id). Extend freely.
    const std::unordered_map<std::string, uint32> AURA_ALIASES = {
        { "sudden death", 29725 },
        // { "enrage",        12880 },
        // { "unbridled wrath", 12880 },
    };


    // ------------------------------------------------------------------
    // small string helpers
    // ------------------------------------------------------------------
    std::string ToLower(std::string s)
    {
        for (char& c : s)
            c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        return s;
    }

    std::string Trim(std::string s)
    {
        size_t b = s.find_first_not_of(" \t\r\n");
        if (b == std::string::npos)
            return "";
        size_t e = s.find_last_not_of(" \t\r\n");
        return s.substr(b, e - b + 1);
    }

    char const* DebugLevelName(uint8 level)
    {
        switch (level)
        {
            case DEBUG_LEVEL_CASTS: return "casts";
            case DEBUG_LEVEL_ERRORS: return "errors";
            case DEBUG_LEVEL_ROWS: return "rows";
            case DEBUG_LEVEL_VERBOSE: return "verbose";
            default: return "off";
        }
    }

    bool ParseDebugLevel(std::string value, uint8& level)
    {
        value = ToLower(Trim(std::move(value)));
        if (value == "off") level = DEBUG_LEVEL_OFF;
        else if (value == "casts") level = DEBUG_LEVEL_CASTS;
        else if (value == "errors") level = DEBUG_LEVEL_ERRORS;
        else if (value == "rows") level = DEBUG_LEVEL_ROWS;
        else if (value == "verbose") level = DEBUG_LEVEL_VERBOSE;
        else return false;
        return true;
    }

    bool IsUInt(std::string const& s, uint32& out)
    {
        if (s.empty())
            return false;
        uint32 v = 0;
        for (unsigned char c : s)
        {
            if (!std::isdigit(c))
                return false;
            uint32 d = static_cast<uint32>(c - '0');
            if (v > (UINT32_MAX - d) / 10)
                return false;
            v = v * 10 + d;
        }
        out = v;
        return true;
    }

    bool IsNumber(std::string const& s, double& out)
    {
        if (s.empty())
            return false;
        char* end = nullptr;
        double v = std::strtod(s.c_str(), &end);
        if (end == s.c_str() || *end != '\0')
            return false;
        out = v;
        return true;
    }

    std::vector<std::string> Split(std::string const& s, char sep)
    {
        std::vector<std::string> out;
        size_t start = 0;
        while (true)
        {
            size_t pos = s.find(sep, start);
            if (pos == std::string::npos)
            {
                out.emplace_back(s.substr(start));
                break;
            }
            out.emplace_back(s.substr(start, pos - start));
            start = pos + 1;
        }
        return out;
    }

    std::vector<std::string> SplitConditionAtoms(std::string const& s)
    {
        std::vector<std::string> out;
        size_t start = 0;
        int depth = 0;
        for (size_t i = 0; i < s.size(); ++i)
        {
            if (s[i] == '(') ++depth;
            else if (s[i] == ')' && depth > 0) --depth;
            else if (s[i] == ',' && depth == 0)
            {
                out.emplace_back(s.substr(start, i - start));
                start = i + 1;
            }
        }
        out.emplace_back(s.substr(start));
        return out;
    }

    // Spatial queries, unit resolution, and spell probes live in PrioCastWorld.cpp.

    // Server-owned config is implemented in PrioCastConfig.cpp; the parser
    // consults its deny-list before accepting condition groups.
    bool IsPrioCastEnabled();
    bool IsConditionDisabled(std::string const& name);
    void LoadPrioCastConfig();

    // Adapt server-owned settings to the pure condition parser.
    std::vector<std::vector<Atom>> ParseGroups(std::string const& text, bool* valid = nullptr)
    {
        return PrioCast::Conditions::ParseGroups(text, [](std::string const& name)
        {
            return IsConditionDisabled(name);
        }, valid);
    }

    ParsedPayload ParseEntries(std::string const& payload)
    {
        uint32 limit = g_maxEntries.load(std::memory_order_relaxed);
        return PrioCast::Conditions::ParseEntries(payload, limit,
            [](std::string const& name) { return IsConditionDisabled(name); });
    }

    // resolve an @-spec to a live unit (server-side only). nullptr = unresolvable.
    Unit* ResolveTargetSpec(Player* player, std::string const& spec)
    {
        if (spec == "self" || spec == "player")
            return static_cast<Unit*>(player);
        if (spec.compare(0, 9, "unitguid(") == 0 && spec.size() > 10 && spec.back() == ')')
            return ResolveUnitGuid(player, spec.substr(9, spec.size() - 10));
        if (spec.compare(0, 5, "unit(") == 0 && spec.size() > 6 && spec.back() == ')')
            return ResolveUniqueUnitName(player, spec.substr(5, spec.size() - 6));
        Unit* sel = player->GetSelectedUnit();
        if (spec == "target")
            return sel;
        if (spec == "targettarget")
            return CurrentTargetForSpec(sel);
        if (spec == "targettargettarget")
            return CurrentTargetForSpec(CurrentTargetForSpec(sel));
        if (spec == "pet")
            return static_cast<Unit*>(player->GetGuardianPet());
        if (spec == "pettarget")
        {
            Unit* p = player->GetGuardianPet();
            return CurrentTargetForSpec(p);
        }
        return nullptr;   // unreachable: IsKnownTargetSpec gates this
    }

    SpellInfo const* ResolveSpellInfoRef(std::string const& reference);

    // resolve Ref (#id | id | alias | spell name)
    uint32 ResolveRef(std::string const& arg)
    {
        if (arg.empty())
            return 0;
        std::string a = arg;
        if (a[0] == '#')
            a = a.substr(1);
        uint32 id = 0;
        if (IsUInt(a, id))
            return id;
        auto it = AURA_ALIASES.find(ToLower(a));
        if (it != AURA_ALIASES.end()) return it->second;
        SpellInfo const* spellInfo = ResolveSpellInfoRef(a);
        return spellInfo ? spellInfo->Id : 0;
    }

    uint32 DispelMaskForSpell(SpellInfo const* spellInfo)
    {
        if (!spellInfo)
            return 0;
        uint32 dispelMask = spellInfo->GetDispelMask();
        for (auto const& effect : spellInfo->Effects)
            if (effect.Effect == SPELL_EFFECT_DISPEL)
                dispelMask |= SpellInfo::GetDispelMask(DispelType(effect.MiscValue));
        return dispelMask;
    }

    SpellInfo const* ResolveSpellInfoRef(std::string const& reference)
    {
        if (!sSpellMgr || reference.empty())
            return nullptr;
        std::string name = ToLower(Trim(reference));
        std::string numeric = name;
        if (!numeric.empty() && numeric.front() == '#')
            numeric.erase(numeric.begin());
        uint32 spellId = 0;
        if (IsUInt(numeric, spellId))
            return sSpellMgr->GetSpellInfo(spellId);

        static std::unordered_map<std::string, uint32> const spellIdsByName = []
        {
            std::unordered_map<std::string, uint32> names;
            if (!sSpellMgr)
                return names;
            for (uint32 id = 1; id < sSpellMgr->GetSpellInfoStoreSize(); ++id)
            {
                SpellInfo const* spellInfo = sSpellMgr->GetSpellInfo(id);
                if (!spellInfo)
                    continue;
                for (char const* spellName : spellInfo->SpellName)
                {
                    if (!spellName || !*spellName)
                        continue;
                    std::string key = ToLower(Trim(spellName));
                    auto [it, inserted] = names.emplace(std::move(key), id);
                    if (!inserted && id > it->second)
                        it->second = id;
                }
            }
            return names;
        }();
        auto it = spellIdsByName.find(name);
        return it != spellIdsByName.end() ? sSpellMgr->GetSpellInfo(it->second) : nullptr;
    }

    std::vector<uint32> ResolveNamedSpellIds(std::string const& reference)
    {
        std::string const wanted = ToLower(Trim(reference));
        if (wanted.empty() || !sSpellMgr) return {};
        std::vector<uint32> ids;
        for (uint32 id = 1; id < sSpellMgr->GetSpellInfoStoreSize(); ++id)
        {
            SpellInfo const* info = sSpellMgr->GetSpellInfo(id);
            if (!info) continue;
            for (char const* spellName : info->SpellName)
            {
                if (spellName && ToLower(Trim(spellName)) == wanted)
                {
                    ids.push_back(id);
                    break;
                }
            }
        }
        return ids;
    }

    std::vector<uint32> ResolveAuraSpellIds(std::string const& reference)
    {
        std::string name = ToLower(Trim(reference));
        if (name.empty()) return {};
        if (name.front() == '#') name.erase(name.begin());
        uint32 numericId = 0;
        if (IsUInt(name, numericId)) return numericId ? std::vector<uint32>{ numericId } : std::vector<uint32>{};
        auto alias = AURA_ALIASES.find(name);
        if (alias != AURA_ALIASES.end()) return { alias->second };
        if (!sSpellMgr) return {};
        std::vector<uint32> ids;
        for (uint32 id = 1; id < sSpellMgr->GetSpellInfoStoreSize(); ++id)
        {
            SpellInfo const* info = sSpellMgr->GetSpellInfo(id);
            if (!info) continue;
            for (char const* spellName : info->SpellName)
            {
                if (spellName && ToLower(Trim(spellName)) == name)
                {
                    ids.push_back(id);
                    break;
                }
            }
        }
        return ids;
    }

    // ------------------------------------------------------------------
    // evaluation context
    // ------------------------------------------------------------------
    bool Cmp(CmpOp op, double a, double b)
    {
        switch (op)
        {
            case CmpOp::GT: return a >  b;
            case CmpOp::LT: return a <  b;
            case CmpOp::GE: return a >= b;
            case CmpOp::LE: return a <= b;
            case CmpOp::EQ: return a == b;
            case CmpOp::NE: return a != b;
        }
        return false;
    }

    Unit* ResolveConditionUnit(Player* player, std::string const& spec)
    {
        return player && !spec.empty() ? ResolveTargetSpec(player, spec) : nullptr;
    }

    uint8 ClassIdForToken(std::string const& token)
    {
        std::string const name = ToLower(token);
        if (name == "warrior") return 1;
        if (name == "paladin") return 2;
        if (name == "hunter") return 3;
        if (name == "rogue") return 4;
        if (name == "priest") return 5;
        if (name == "deathknight" || name == "death_knight") return 6;
        if (name == "shaman") return 7;
        if (name == "mage") return 8;
        if (name == "warlock") return 9;
        if (name == "druid") return 11;
        return 0;
    }

    char const* ClassNameForId(uint8 classId)
    {
        switch (classId)
        {
            case 1: return "Warrior";
            case 2: return "Paladin";
            case 3: return "Hunter";
            case 4: return "Rogue";
            case 5: return "Priest";
            case 6: return "Death Knight";
            case 7: return "Shaman";
            case 8: return "Mage";
            case 9: return "Warlock";
            case 11: return "Druid";
            default: return nullptr;
        }
    }

    bool ActiveSpellMatches(Spell* spell, std::string const& requestedName)
    {
        if (!spell || !spell->m_spellInfo || requestedName.empty()) return false;
        std::string requested = ToLower(requestedName);
        for (std::size_t i = 0; i < 16; ++i)
        {
            char const* name = spell->m_spellInfo->SpellName[i];
            if (name && *name && ToLower(name) == requested) return true;
        }
        return false;
    }

    bool EvalField(Atom const& atom, EvalContext const& ctx)
    {
        Player* const player = ctx.player;
        Unit* const target   = ctx.target;

        std::string const& f = atom.field;

        if (atom.targetSpec)
            return true;    // resolved per-entry before evaluation; unresolvable specs skip the entry

        if (f == "combat")
            return player->IsInCombat();
        Unit* subject = ResolveConditionUnit(player, f == "candispel" ? (atom.hasArg2 ? atom.arg2 : "target") : (atom.hasArg ? atom.arg : "target"));
        if (f == "exists") return subject != nullptr;
        if (f == "dead") return subject && !subject->IsAlive();
        if (f == "help") return subject && subject->IsFriendlyTo(player);
        if (f == "harm") return subject && subject->IsHostileTo(player);
        if (f == "mounted") return subject && subject->IsMounted();
        if (f == "swimming") return subject && subject->IsInWater();
        if (f == "underwater") return subject && subject->IsUnderWater();
        if (f == "rooted") return subject && (subject->HasUnitState(UNIT_STATE_ROOT)
            || subject->HasAuraWithMechanic(1ULL << MECHANIC_ROOT));
        if (f == "casting")
        {
            if (!subject) return false;
            Spell* generic = subject->GetCurrentSpell(CURRENT_GENERIC_SPELL);
            Spell* channeled = subject->GetCurrentSpell(CURRENT_CHANNELED_SPELL);
            if (atom.spellName.empty()) return generic != nullptr || channeled != nullptr;
            return ActiveSpellMatches(generic, atom.spellName) || ActiveSpellMatches(channeled, atom.spellName);
        }
        if (f == "pvp") return subject && subject->IsPvP();
        if (f == "stealth")
        {
            for (uint32 id : STEALTH_AURAS) if (HasAuraSafe(player, id)) return true;
            return false;
        }
        if (f == "behind") return subject && FacingDot(subject, player) < 0.0;
        if (f == "infront") return subject && FacingDot(subject, player) > 0.0;
        if (f == "level") return subject && atom.hasNum && Cmp(atom.op, static_cast<double>(subject->GetLevel()), atom.num);
        if (f == "isplayer") return subject && subject->IsPlayer();
        if (f == "class")
        {
            Player* classPlayer = subject ? subject->ToPlayer() : nullptr;
            uint8 classId = ClassIdForToken(atom.spellName);
            return classPlayer && classId && classPlayer->getClass() == classId;
        }
        if (f == "isboss")
        {
            Creature* creature = subject ? subject->ToCreature() : nullptr;
            CreatureTemplate const* creatureTemplate = creature ? creature->GetCreatureTemplate() : nullptr;
            return creatureTemplate && (creatureTemplate->rank == CREATURE_ELITE_WORLDBOSS
                || (creatureTemplate->type_flags & CREATURE_TYPE_FLAG_BOSS_MOB) != 0);
        }
        if (f == "targeting")
        {
            Unit* unit = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "target");
            Unit* victim = ResolveConditionUnit(player, atom.hasArg2 ? atom.arg2 : "self");
            if (!unit || !victim) return false;
            Unit* currentTarget = CurrentTargetForSpec(unit);
            return currentTarget == victim;
        }

        // Distance compares two independently selected units; defaults preserve
        // historical distance-to-target behaviour.
        if (f == "distance" || f == "distance3d")
        {
            Unit* first = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "target");
            Unit* second = ResolveConditionUnit(player, atom.hasArg2 ? atom.arg2 : "self");
            if (!first || !second || !atom.hasNum) return false;
            double measured = f == "distance3d" ? Dist3D(first, second) : Dist2D(first, second);
            return Cmp(atom.op, measured, atom.num);
        }

        if (f == "enemies" || f == "allies")
        {
            if (!atom.hasNum) return false;
            Unit* centre = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "self");
            if (!centre) return false;
            float radius = atom.hasRange ? atom.range : (f == "enemies" ? ENEMY_COUNT_RADIUS : ALLY_COUNT_RADIUS);
            bool hostile = f == "enemies";
            return Cmp(atom.op, static_cast<double>(CountUnitsInRange(centre, centre, radius, hostile)), atom.num);
        }
        if (f == "enemiesinfront" || f == "alliesinfront")
        {
            if (!atom.hasNum) return false;
            Unit* centre = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "self");
            if (!centre) return false;
            float radius = atom.hasRange ? atom.range : ENEMY_COUNT_RADIUS;
            return Cmp(atom.op, static_cast<double>(CountUnitsInFront(centre, radius, f == "enemiesinfront")), atom.num);
        }
        if (f == "helpers" || f == "harmers")
        {
            if (!atom.hasNum) return false;
            Unit* centre = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "self");
            if (!centre) return false;
            bool hostile = f == "harmers";
            return Cmp(atom.op, static_cast<double>(CountUnitsTargeting(centre, hostile)), atom.num);
        }
        if (f == "hp")
            return subject && atom.hasNum && Cmp(atom.op, subject->GetHealthPct(), atom.num);
        if (f == "cp")
            return atom.hasNum && Cmp(atom.op, static_cast<double>(subject ? player->GetComboPoints(subject) : player->GetComboPoints()), atom.num);
        if (f == "moving") return subject && subject->isMoving();
        if (f == "slowed") return subject && subject->HasAuraWithMechanic((1ULL << MECHANIC_SNARE) | (1ULL << MECHANIC_DAZE));
        if (f == "stunned") return subject && (subject->HasUnitState(UNIT_STATE_STUNNED)
            || subject->HasAuraWithMechanic(1ULL << MECHANIC_STUN));
        if (f == "incapacitated") return subject && subject->HasAuraWithMechanic(
            (1ULL << MECHANIC_KNOCKOUT) | (1ULL << MECHANIC_POLYMORPH) | (1ULL << MECHANIC_SLEEP)
            | (1ULL << MECHANIC_FREEZE) | (1ULL << MECHANIC_SAPPED));
        if (f == "disoriented") return subject && subject->HasAuraWithMechanic(1ULL << MECHANIC_DISORIENTED);
        // Intimidating Shout's directly selected victim gets a separate
        // cowering aura (20511); nearby victims use the fear mechanic.
        if (f == "feared") return subject && (subject->HasAuraWithMechanic(1ULL << MECHANIC_FEAR)
            || HasAuraSafe(subject, 20511));
        if (f == "silenced") return subject && subject->HasAuraWithMechanic(1ULL << MECHANIC_SILENCE);
        if (f == "disarmed") return subject && subject->HasAuraWithMechanic(1ULL << MECHANIC_DISARM);
        if (f == "cycloned") return HasAuraSafe(subject, 33786);
        if (f == "horrored") return subject && subject->HasAuraWithMechanic(1ULL << MECHANIC_HORROR);
        if (f == "battleground") return player->GetMap() && player->GetMap()->IsBattlegroundOrArena();

        if (f == "candispel")
        {
            Unit* dispelTarget = subject;
            if (!dispelTarget || !atom.hasArg) return false;
            SpellInfo const* dispelSpell = ResolveSpellInfoRef(atom.spellName);
            if (!dispelSpell || dispelSpell->CheckExplicitTarget(player, dispelTarget) != SPELL_CAST_OK) return false;
            uint32 dispelMask = DispelMaskForSpell(dispelSpell);
            if (!dispelMask) return false;
            DispelChargesList list;
            dispelTarget->GetDispellableAuraList(player, dispelMask, list, dispelSpell);
            return !list.empty();
        }

        if (f == "aura" || f == "auratime")
        {
            Unit* owner = ResolveConditionUnit(player, atom.hasArg2 ? atom.arg2 : "target");
            std::vector<uint32> auraIds = ResolveAuraSpellIds(atom.arg);
            if (!owner || auraIds.empty()) return false;
            Unit* caster = atom.hasArg3 ? ResolveConditionUnit(player, atom.arg3) : nullptr;
            if (atom.hasArg3 && !caster) return false;
            double seconds = 0.0;
            uint32 stacks = 0;
            for (uint32 id : auraIds)
            {
                Aura const* aura = atom.hasArg3 ? owner->GetAura(id, caster->GetGUID())
                    : (f == "auratime" ? owner->GetAura(id) : nullptr);
                if (f == "auratime")
                {
                    double remaining = aura ? std::max<int32_t>(0, aura->GetDuration()) / 1000.0 : 0.0;
                    seconds = std::max(seconds, remaining);
                }
                else
                {
                    uint32 count = atom.hasArg3 ? 0 : owner->GetAuraCount(id);
                    if (aura) count = aura->GetStackAmount() ? aura->GetStackAmount() : 1;
                    stacks = std::max(stacks, count);
                }
            }
            if (f == "auratime") return atom.hasNum ? Cmp(atom.op, seconds, atom.num) : seconds > 0.0;
            if (!atom.hasNum) return stacks > 0;
            return Cmp(atom.op, static_cast<double>(stacks), atom.num);
        }

        // item count: item:#5512>=1 (default >=1)
        if (f == "isequipped")
        {
            if (!atom.hasArg)
                return false;
            std::string a = atom.arg;
            if (!a.empty() && a[0] == '#')
                a.erase(a.begin());
            uint32 id = 0;
            if (IsUInt(a, id))
                return id && IsEquippedItem(player, id);
            // Named form resolves only if the server knows the item template.
            // ItemIdForName returns 0 when nothing matches, so it needs no guard.
            if (uint32 named = ItemIdForName(a))
                return IsEquippedItem(player, named);
            return false;
        }
        if (f == "item")
        {
            if (!atom.hasArg)
                return false;
            uint32 id = 0;
            std::string a = atom.arg;
            if (a[0] == '#')
                a = a.substr(1);
            if (!IsUInt(a, id))
                return false;
            uint32 count = player->GetItemCount(id);
            if (!id) return false;
            if (!atom.stackCmp) return count >= 1;
            return Cmp(atom.op, static_cast<double>(count), atom.num);
        }

        // pet checks
        {
            Unit* pet = player->GetGuardianPet();
            if (f == "pet")
                return pet && pet->IsAlive();
        }


        // Resource conditions default to @self but may inspect another unit.
        if (f == "power" || f == "powerpct" || f == "mana" || f == "manapct")
        {
            Unit* resourceUnit = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "self");
            if (!resourceUnit || !atom.hasNum)
                return false;
            Powers type = (f == "mana" || f == "manapct") ? POWER_MANA : resourceUnit->getPowerType();
            if (f == "powerpct" || f == "manapct")
                return Cmp(atom.op, static_cast<double>(resourceUnit->GetPowerPct(type)), atom.num);
            double value = static_cast<double>(resourceUnit->GetPower(type));
            // Rage and runic power are core-stored in tenths; compare their
            // familiar displayed 0-100 values rather than the raw core units.
            if ((f == "power") && (type == POWER_RAGE || type == POWER_RUNIC_POWER))
                value /= 10.0;
            return Cmp(atom.op, value, atom.num);
        }

        if (f == "stance")
        {
            if (!atom.hasArg)
                return false;
            uint32 id = 0;
            if (IsUInt(atom.arg, id))
            {
                if (id >= (sizeof(STANCE_AURAS) / sizeof(STANCE_AURAS[0])) || STANCE_AURAS[id] == 0)
                    return false;
                return HasAuraSafe(player, STANCE_AURAS[id]);
            }
            auto it = STANCE_ALIASES.find(atom.arg);
            if (it == STANCE_ALIASES.end())
                return false;
            return HasAuraSafe(player, it->second);
        }

        // stack counting: bare ref = "at least 1 application" (historic behaviour);
        // Trailing comparisons compare stack counts; an explicit caster selects that caster's aura.
        auto passesStacks = [&atom](uint32 n) {
            CmpOp op = atom.stackCmp ? atom.op : CmpOp::GT;
            double threshold = atom.stackCmp ? atom.num : 0.0;   // >0 == present
            return Cmp(op, static_cast<double>(n), threshold);
        };
        if (f == "ready")
        {
            std::string reference = Trim(atom.arg);
            std::string numeric = reference;
            if (!numeric.empty() && numeric.front() == '#') numeric.erase(numeric.begin());
            uint32 id = 0;
            if (IsUInt(numeric, id)) return id && player->HasSpell(id) && !player->HasSpellCooldown(id);
            for (uint32 rankId : ResolveNamedSpellIds(reference))
                if (player->HasSpell(rankId) && !player->HasSpellCooldown(rankId)) return true;
            return false;
        }
        if (f == "usable")   // silent castability probe
        {
            uint32 id = ResolveRef(atom.arg);
            return id && IsCastable(player, CastTargetFor(player, target, id, ctx.explicitTarget), id);
        }
        DebugMsg(ctx, "unknown condition '" + atom.field + "' (treated as false)");
        return false;
    }

    bool EvalAtom(Atom const& atom, EvalContext const& ctx)
    {
        if ((atom.argIsSpec && !ResolveConditionUnit(ctx.player, atom.arg))
            || (atom.arg2IsSpec && !ResolveConditionUnit(ctx.player, atom.arg2))
            || (atom.arg3IsSpec && !ResolveConditionUnit(ctx.player, atom.arg3)))
        {
            if (ctx.debugLevel >= DEBUG_LEVEL_VERBOSE)
                DebugMsg(ctx, "    " + PrioCast::Conditions::FormatAtom(atom) + "  ->  FAIL (target unavailable)");
            return false;
        }
        bool r = EvalField(atom, ctx);
        bool result = atom.neg ? !r : r;
        if (ctx.debugLevel >= DEBUG_LEVEL_VERBOSE)
            DebugMsg(ctx, "    " + PrioCast::Conditions::FormatAtom(atom) + "  ->  " + (result ? "PASS" : "FAIL"));
        return result;
    }

    bool EvalGroups(std::vector<std::vector<Atom>> const& groups, EvalContext const& ctx)
    {
        for (auto const& atoms : groups)
        {
            bool all = true;
            for (auto const& atom : atoms)
            {
                if (!EvalAtom(atom, ctx)) { all = false; break; }
            }
            if (all)
                return true;   // groups are OR'd
        }
        return false;
    }

    static bool GetDebugNumericValue(Atom const& atom, Player* player, double& value)
    {
        if (!player || atom.neg) return false;
        std::string const& field = atom.field;
        if (field == "power" || field == "powerpct" || field == "mana" || field == "manapct")
        {
            Unit* unit = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "self");
            if (!unit) return false;
            Powers type = (field == "mana" || field == "manapct") ? POWER_MANA : unit->getPowerType();
            if (field == "powerpct" || field == "manapct") value = unit->GetPowerPct(type);
            else
            {
                value = unit->GetPower(type);
                if (field == "power" && (type == POWER_RAGE || type == POWER_RUNIC_POWER)) value /= 10.0;
            }
            return true;
        }
        if (field == "hp")
        {
            Unit* unit = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "target");
            if (!unit) return false;
            value = unit->GetHealthPct(); return true;
        }
        if (field == "distance" || field == "distance3d")
        {
            Unit* first = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "target");
            Unit* second = ResolveConditionUnit(player, atom.hasArg2 ? atom.arg2 : "self");
            if (!first || !second) return false;
            value = field == "distance3d" ? Dist3D(first, second) : Dist2D(first, second);
            return true;
        }
        if (field == "level")
        {
            Unit* unit = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "target");
            if (!unit) return false;
            value = unit->GetLevel(); return true;
        }
        if (field == "cp")
        {
            Unit* unit = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "target");
            value = unit ? player->GetComboPoints(unit) : player->GetComboPoints();
            return true;
        }
        if (field == "aura" || field == "auratime")
        {
            Unit* owner = ResolveConditionUnit(player, atom.hasArg2 ? atom.arg2 : "target");
            std::vector<uint32> auraIds = ResolveAuraSpellIds(atom.arg);
            if (!owner || auraIds.empty()) return false;
            Unit* caster = atom.hasArg3 ? ResolveConditionUnit(player, atom.arg3) : nullptr;
            if (atom.hasArg3 && !caster) return false;
            double measured = 0.0;
            for (uint32 id : auraIds)
            {
                Aura const* aura = atom.hasArg3 ? owner->GetAura(id, caster->GetGUID())
                    : (field == "auratime" ? owner->GetAura(id) : nullptr);
                if (field == "auratime") measured = std::max(measured, aura ? std::max<int32_t>(0, aura->GetDuration()) / 1000.0 : 0.0);
                else
                {
                    uint32 count = atom.hasArg3 ? 0 : owner->GetAuraCount(id);
                    if (aura) count = aura->GetStackAmount() ? aura->GetStackAmount() : 1;
                    measured = std::max(measured, static_cast<double>(count));
                }
            }
            value = measured;
            return true;
        }
        if (field == "enemies" || field == "allies")
        {
            Unit* centre = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "self");
            if (!centre) return false;
            float radius = atom.hasRange ? atom.range : (field == "enemies" ? ENEMY_COUNT_RADIUS : ALLY_COUNT_RADIUS);
            value = CountUnitsInRange(centre, centre, radius, field == "enemies");
            return true;
        }
        if (field == "enemiesinfront" || field == "alliesinfront")
        {
            Unit* centre = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "self");
            if (!centre) return false;
            float radius = atom.hasRange ? atom.range : ENEMY_COUNT_RADIUS;
            value = CountUnitsInFront(centre, radius, field == "enemiesinfront");
            return true;
        }
        if (field == "helpers" || field == "harmers")
        {
            Unit* unit = ResolveConditionUnit(player, atom.hasArg ? atom.arg : "self");
            if (!unit) return false;
            value = CountUnitsTargeting(unit, field == "harmers"); return true;
        }
        if (field == "item")
        {
            if (!atom.hasArg) return false;
            std::string item = atom.arg;
            if (!item.empty() && item[0] == '#') item.erase(0, 1);
            uint32 id = 0;
            if (!IsUInt(item, id) || !id) return false;
            value = player->GetItemCount(id); return true;
        }
        return false;
    }

    static std::string FormatDebugNumber(double number)
    {
        std::ostringstream value;
        if (std::isfinite(number) && std::floor(number) == number) value << static_cast<long long>(number);
        else value << std::fixed << std::setprecision(1) << number;
        return value.str();
    }

    std::string EvaluateConditionForDebug(Player* player, std::string const& rawCondition)
    {
        if (!player) return "unavailable";
        std::string condition = Trim(rawCondition);
        if (condition.empty() || condition.size() > 180) return "invalid condition";
        auto unitUnavailable = [](std::string const& spec)
        {
            return "(@" + spec + " unavailable)";
        };
        auto missingUnitResult = [&](std::string const& spec)
        {
            std::string wanted = "@" + ToLower(spec);
            return ToLower(condition).find(wanted) != std::string::npos ? unitUnavailable(spec) : "false " + unitUnavailable(spec);
        };
        auto isDisabledSpec = [&](std::string spec)
        {
            std::string kind = spec;
            if (kind.compare(0, 9, "unitguid(") == 0) kind = "unitguid";
            else if (kind.compare(0, 5, "unit(") == 0) kind = "unit";
            return IsConditionDisabled("spec:" + kind);
        };
        auto rotationDisabledFor = [&](std::vector<std::vector<Atom>> const& parsed)
        {
            for (auto const& group : parsed)
                for (Atom const& atom : group)
                    if (atom.targetSpec ? isDisabledSpec(atom.arg) : IsConditionDisabled(atom.field)) return true;
            return false;
        };
        auto withRotationDisabledNotice = [](std::string result, bool disabled)
        {
            return disabled ? result + " (disabled for rotation)" : result;
        };
        bool unitSpecValid = true;
        bool conditionIsBracketed = condition.front() == '[';
        std::string const conditionPayload = conditionIsBracketed ? condition : "[" + condition + "]";
        auto unitSpecQuery = PrioCast::Conditions::ParseGroups(conditionPayload, {}, &unitSpecValid);
        if (unitSpecValid && unitSpecQuery.size() == 1 && unitSpecQuery[0].size() == 1 && unitSpecQuery[0][0].targetSpec)
        {
            bool const disabled = rotationDisabledFor(unitSpecQuery);
            Unit* unit = ResolveTargetSpec(player, unitSpecQuery[0][0].arg);
            if (!unit) return withRotationDisabledNotice(unitUnavailable(unitSpecQuery[0][0].arg), disabled);
            std::string name = unit->GetName();
            return withRotationDisabledNotice(name.empty() ? unitUnavailable(unitSpecQuery[0][0].arg) : name, disabled);
        }

        std::string const lowerCondition = ToLower(condition);
        bool const rawClassQuery = lowerCondition == "class"
            || (lowerCondition.compare(0, 6, "class(") == 0 && lowerCondition.back() == ')');
        if (rawClassQuery)
        {
            std::string requestedSpec = "@target";
            if (lowerCondition != "class")
                requestedSpec = Trim(condition.substr(6, condition.size() - 7));
            bool classQueryValid = true;
            auto classQuery = PrioCast::Conditions::ParseGroups(
                "[class(" + requestedSpec + "):DRUID]", {}, &classQueryValid);
            if (!classQueryValid || classQuery.empty() || classQuery[0].empty()) return "invalid condition";
            Atom const& classAtom = classQuery[0][0];
            bool const disabled = rotationDisabledFor(classQuery);
            Unit* subject = ResolveTargetSpec(player, classAtom.arg);
            if (!subject) return withRotationDisabledNotice(unitUnavailable(classAtom.arg), disabled);
            Player* classPlayer = subject->ToPlayer();
            if (!classPlayer) return withRotationDisabledNotice("not a player (no class)", disabled);
            char const* className = ClassNameForId(classPlayer->getClass());
            return withRotationDisabledNotice(className ? className : "unknown class", disabled);
        }

        bool measurementValid = true;
        auto measurement = conditionIsBracketed ? std::vector<std::vector<Atom>>()
            : PrioCast::Conditions::ParseGroups("[" + condition + "<=1000000000]", {}, &measurementValid);
        if (measurementValid && measurement.size() == 1 && measurement[0].size() == 1
            && (measurement[0][0].field == "distance" || measurement[0][0].field == "distance3d"))
        {
            double distance = 0.0;
            if (!GetDebugNumericValue(measurement[0][0], player, distance)) return "unavailable (unit not resolved)";
            std::ostringstream value;
            value << std::fixed << std::setprecision(1) << distance << " yards (" << (measurement[0][0].field == "distance3d" ? "3D" : "2D") << ")";
            return withRotationDisabledNotice(value.str(), rotationDisabledFor(measurement));
        }

        // Bare numeric metrics are diagnostic queries, not boolean checks:
        // `.pc condition power` reports the current display value. Parse the
        // candidate with a harmless upper-bound comparator to reuse the exact
        // production tokenizer/field parser without inventing another grammar.
        bool rawQueryValid = true;
        auto rawQuery = conditionIsBracketed ? std::vector<std::vector<Atom>>()
            : PrioCast::Conditions::ParseGroups("[" + condition + "<=1000000000]", {}, &rawQueryValid);
        if (rawQueryValid && rawQuery.size() == 1 && rawQuery[0].size() == 1)
        {
            double rawValue = 0.0;
            if (GetDebugNumericValue(rawQuery[0][0], player, rawValue))
                return withRotationDisabledNotice(FormatDebugNumber(rawValue), rotationDisabledFor(rawQuery));
        }

        bool parseValid = true;
        auto groups = PrioCast::Conditions::ParseGroups(conditionPayload, {}, &parseValid);
        if (!parseValid || groups.empty()) return "invalid condition";
        bool const disabled = rotationDisabledFor(groups);
        for (auto const& group : groups)
            for (Atom const& atom : group)
            {
                if (atom.targetSpec && !ResolveTargetSpec(player, atom.arg)) return withRotationDisabledNotice(unitUnavailable(atom.arg), disabled);
                if (atom.argIsSpec && !ResolveConditionUnit(player, atom.arg)) return withRotationDisabledNotice(missingUnitResult(atom.arg), disabled);
                if (atom.arg2IsSpec && !ResolveConditionUnit(player, atom.arg2)) return withRotationDisabledNotice(missingUnitResult(atom.arg2), disabled);
                if (atom.arg3IsSpec && !ResolveConditionUnit(player, atom.arg3)) return withRotationDisabledNotice(missingUnitResult(atom.arg3), disabled);
            }
        EvalContext ctx;
        ctx.player = player;
        ctx.target = player->GetSelectedUnit();
        ctx.debugLevel = DEBUG_LEVEL_OFF;
        return withRotationDisabledNotice(EvalGroups(groups, ctx) ? "true" : "false", disabled);
    }

    // ------------------------------------------------------------------
    // per-player debug + chat echo
    // ------------------------------------------------------------------
    // best-effort human-readable spell name (empty when the DBC has none);
    // prefers enUS (locale 0 in the WotLK DBC) then any non-empty entry
    std::string SpellNameOf(uint32 id)
    {
        if (SpellInfo const* si = sSpellMgr->GetSpellInfo(id))
        {
            for (std::size_t i = 0; i < 16; ++i)
            {
                char const* n = si->SpellName[i];
                if (n && *n)
                    return std::string(n);
            }
        }
        return std::string();
    }

    // "Mortal Strike #12295" / "#12295" when unnamed
    std::string SpellTagOf(uint32 id)
    {
        std::string n = SpellNameOf(id);
        return (n.empty() ? std::string() : n + " ") + "#" + std::to_string(id);
    }

    // "entry 2 (Mortal Strike #12295)"
    std::string EntryLabel(int index, uint32 id)
    {
        return "entry " + std::to_string(index) + " (" + SpellTagOf(id) + ")";
    }

    std::string EntryLabel(Entry const& entry, size_t index)
    {
        if (!entry.isItem)
            return EntryLabel(static_cast<int>(index) + 1, entry.spellId);
        return "entry " + std::to_string(index + 1) + " (item #" + std::to_string(entry.itemId) + ")";
    }

    std::string NumToString(double v)
    {
        double whole = 0.0;
        if (std::modf(v, &whole) == 0.0 && std::fabs(v) < 1e15)
            return std::to_string(static_cast<long long>(whole));
        return std::to_string(v);
    }

    // NOTE: debug output is NOT rate-limited — hiding log lines the user asked
    // for is worse than chat spam. (The 15 evaluations/s flood cap below is a
    // CPU guard, not a log filter; it never hides anything.)
    std::unordered_map<uint32, std::pair<uint32, uint8>> g_evalRate;
    std::mutex g_evalRateMutex;
    constexpr uint8 EVAL_MAX_PER_WINDOW = 15;

    uint32 MilliNow()
    {
        return static_cast<uint32>(std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count());
    }


} // namespace PrioCast::Server

// ------------------------------------------------------------------
// Server configuration lives in PrioCastConfig.cpp.



// --------------------------------------------------------------------
// Database persistence and payload storage live in PrioCastStorage.cpp.



// notified-once gate for the "nothing saved yet" hint (10 s cooldown per player)
namespace PrioCast::Server
{
    std::unordered_map<uint32, uint32> g_notifyGate;
    std::mutex g_notifyGateMutex;

    void ClearPlayerEvaluationState(uint32 key)
    {
        {
            std::lock_guard<std::mutex> lock(g_evalRateMutex);
            g_evalRate.erase(key);
        }
        {
            std::lock_guard<std::mutex> lock(g_notifyGateMutex);
            g_notifyGate.erase(key);
        }
    }

    void CleanupPlayerTransientState(uint32 key)
    {
        ClearPlayerDebugState(key);
        ClearPlayerEvaluationState(key);
        ClearPlayerUploadState(key);
    }

    void NotifyOnce(Player* player, std::string const& msg)
    {
        uint32 key = player->GetGUID().GetCounter();
        uint32 now = MilliNow();
        {
            std::lock_guard<std::mutex> lock(g_notifyGateMutex);
            auto it = g_notifyGate.find(key);
            if (it != g_notifyGate.end() && now - it->second < 10000)
                return;
            g_notifyGate[key] = now;
        }
        SystemMsg(player, msg);
    }
} // namespace PrioCast::Server



// --------------------------------------------------------------------
// command: .pc
// --------------------------------------------------------------------
namespace PrioCast::Server
{


// --------------------------------------------------------------------
// evaluation core — shared by the trigger spell path (and the offline
// harness via a direct call)
// --------------------------------------------------------------------
static bool EvaluatePayload(Player* player, uint64 guid)
{
    EnsurePrioCastConfig();

    if (!IsPrioCastEnabled())
    {
        SystemMsg(player, "PrioCast is disabled on this server.");
        return true;
    }

    EvalContext base;
    base.player = player;
    base.target = nullptr;
    base.debugLevel = DebugLevel(player);

    // flood guard: drop evaluations beyond EVAL_MAX_PER_WINDOW per second
    {
        uint32 key = player->GetGUID().GetCounter();
        uint32 now = MilliNow();
        std::lock_guard<std::mutex> lock(g_evalRateMutex);
        auto& b = g_evalRate[key];
        if (now - b.first >= 1000) { b.first = now; b.second = 0; }
        if (++b.second > EVAL_MAX_PER_WINDOW)
        {
            DebugMsg(base, "evaluation rate-limited (15 evals/s CPU guard); press ignored");
            return true;
        }
    }

    // Trigger execution consumes only the validated parsed cache loaded from
    // prio_cast_config_parsed. Raw wire text is never fetched or parsed here.
    auto parsed = GetStoredParsedPayload(guid);
    if (!parsed || parsed->entries.empty())
    {
        NotifyOnce(player, "PrioCast: no rotation saved with a validated parsed entry is active. Server configuration may have changed; review your rotation for disabled or unsupported exceptions, then sync it again from the addon");
        return true;
    }
    std::vector<Entry> const& entries = parsed->entries;

    Unit* target = player->GetSelectedUnit();
    base.target = target;

        if (IsOwnCastInFlight(player))
        {
            DebugMsg(base, "a spell is casting or channeling — letting it finish; macro held");
            return true;
        }

        DebugMsg(base, "------------ press ------------");

        for (size_t i = 0; i < entries.size(); ++i)
        {
            Entry const& e = entries[i];
            EvalContext ctx = base;
            ctx.spellId = e.spellId;

            // Explicit targets were validated and extracted at sync/preload.
            {
                std::vector<std::string> const& specs = e.targets;
                if (!specs.empty())
                {
                    ctx.explicitTarget = true;
                    Unit* override_ = nullptr;
                    bool ok = true;
                    for (std::string const& spec : specs)
                    {
                        Unit* u = ResolveTargetSpec(player, spec);
                        if (!u)
                        {
                            CandidateRejectedMsg(ctx, EntryLabel(e, i) + ": [@" + spec + "] unresolvable (not set / out of world) — entry skipped");
                            ok = false;
                            break;
                        }
                        override_ = u;   // multiple specs in one entry: last wins
                    }
                    if (!ok)
                        continue;
                    ctx.target = override_;
                }
            }

            auto const& groups = e.groups;
            // Empty conditions pass; a non-empty but invalid/disabled AST fails closed.
            bool pass = !e.hasConditions ? true : (!groups.empty() && EvalGroups(groups, ctx));

            if (!pass)
            {
                DebugMsg(ctx, EntryLabel(i + 1, e.spellId) + ": conditions not met");
                continue;
            }
            if (e.isItem)
            {
                // Items are validated by possession/equipped state, never by
                // casting the on-use spell directly: that would bypass the
                // "do you own it" check the core applies to item use.
                if (!IsItemUsableBy(player, e.itemId))
                {
                    CandidateRejectedMsg(ctx, EntryLabel(e, i) + ": item not equipped or not in bags, skipped");
                    continue;
                }
                uint32 onUse = ItemOnUseSpell(player, e.itemId);
                if (!onUse)
                {
                    CandidateRejectedMsg(ctx, EntryLabel(e, i) + ": item has no on-use effect, skipped");
                    continue;
                }
                // Item cooldowns are keyed by the item as well as the spell.
                if (ItemSpellOnCooldown(player, onUse, e.itemId))
                {
                    CandidateRejectedMsg(ctx, EntryLabel(e, i) + ": item on cooldown, skipped");
                    continue;
                }
                if (sSpellMgr && sSpellMgr->GetSpellInfo(onUse))
                {
                    SpellCastResult itemProbe = ProbeCast(player, ctx.target, onUse);
                    if (itemProbe != SPELL_CAST_OK)
                    {
                        CandidateRejectedMsg(ctx, EntryLabel(e, i) + ": item not usable right now ("
                            + CastResultName(itemProbe) + "), skipped");
                        continue;
                    }
                }
                CastMsg(ctx, "PASS -> using item #" + std::to_string(e.itemId));
                UseItemResult used = UseOwnedItem(player, e.itemId, ctx.target);
                if (used != UseItemResult::Ok)
                {
                    CandidateRejectedMsg(ctx, EntryLabel(e, i) + ": item use failed (" + UseItemResultName(used) + "), trying next");
                    continue;
                }
                return true;
            }
            if (!player->HasSpell(e.spellId))
            {
                CandidateRejectedMsg(ctx, EntryLabel(i + 1, e.spellId) + ": spell not known, skipped");
                continue;
            }
            // Rotations stored before the filter existed can still hold one of these.
            if (IsNonRotationSpellRow(e.spellId))
            {
                CandidateRejectedMsg(ctx, EntryLabel(i + 1, e.spellId) + ": profession, passive or trigger spell, skipped");
                continue;
            }

            SpellInfo const* spellInfo = sSpellMgr->GetSpellInfo(e.spellId);
            if (!spellInfo)
            {
                CandidateRejectedMsg(ctx, EntryLabel(i + 1, e.spellId) + ": unknown spell id, skipped");
                continue;
            }
            Unit* castTarget = ResolveCastTarget(player, ctx.target, spellInfo, ctx.explicitTarget);
            // Silent probe: exactly what the core validates on a real cast.
            // No error text is sent to the client and nothing is consumed.
            SpellCastResult probe = ProbeCast(player, castTarget, e.spellId);
            if (probe != SPELL_CAST_OK)
            {
                if (probe == SPELL_FAILED_NO_POWER)
                {
                    std::string pol = std::string(" (policy: ") + NoPowerPolicyOrigin(e.hasNoPowerPolicy, 0) + ")";
                    if (ShouldStopOnPower(e.hasNoPowerPolicy, e.noPowerStop, 0))
                    {
                        PolicyDecisionMsg(ctx, EntryLabel(i + 1, e.spellId) + ": [!skip] / stop policy applied: not enough power — macro held" + pol);
                        return true;
                    }
                    CandidateRejectedMsg(ctx, EntryLabel(i + 1, e.spellId) + ": not enough power — skipping entry" + pol);
                    continue;
                }
                CandidateRejectedMsg(ctx, EntryLabel(i + 1, e.spellId)
                    + ": not castable right now (" + CastResultName(probe) + ")");
                continue;
            }
            if (TargetFullyImmune(player, castTarget, spellInfo))
            {
                CandidateRejectedMsg(ctx, EntryLabel(i + 1, e.spellId) + ": immune to every effect of this spell — entry skipped");
                continue;
            }

            CastMsg(ctx, "PASS -> casting " + SpellTagOf(e.spellId));
            SpellCastTargets targets;
            if (castTarget)
                targets.SetUnitTarget(castTarget);
            SpellCastResult result = player->CastSpell(targets, spellInfo, nullptr, TRIGGERED_NONE);
            if (result != SPELL_CAST_OK)
            {
                if (result == SPELL_FAILED_NO_POWER && ShouldStopOnPower(e.hasNoPowerPolicy, e.noPowerStop, 0))
                {
                    PolicyDecisionMsg(ctx, EntryLabel(i + 1, e.spellId) + ": [!skip] / stop policy applied: cast failed with NO_POWER — macro held (policy: "
                        + NoPowerPolicyOrigin(e.hasNoPowerPolicy, 0) + ")");
                    return true;
                }
                CandidateRejectedMsg(ctx, EntryLabel(i + 1, e.spellId) + ": cast failed ("
                    + CastResultName(result) + "), trying next");
                continue;
            }
            return true;
        }

        DebugMsg(base, "no entry passed; nothing cast");
        return true;
}


// config (re)load hook: fires on startup and on `.reload config`
void EvaluateStoredPayload(Player* player)
{
    uint64 guid = player->GetGUID().GetCounter();
    EvaluatePayload(player, guid);
}


class PrioCastWorldScript : public WorldScript
{
public:
    PrioCastWorldScript() : WorldScript("PrioCastWorldScript", { WORLDHOOK_ON_AFTER_CONFIG_LOAD, WORLDHOOK_ON_STARTUP }) { }

    void OnAfterConfigLoad(bool reload) override
    {
        LoadPrioCastConfig();
        if (reload)
        {
            if (DbCheckRotationCompatibility())
                DbPreload();
            else
                DbClearStoredRotationCache();
        }
    }

    void OnStartup() override
    {
        EnsurePrioCastConfig();
        if (DbEnsureSchema() && DbCheckRotationCompatibility())
            DbPreload();
        else
            DbClearStoredRotationCache();
    }
};

} // namespace PrioCast::Server

void AddPrioCastScripts()
{
    new PrioCast::Server::PrioCastCommand();
    new PrioCast::Server::PrioCastWorldScript();
    new PrioCast::Server::PrioCastPlayerScript();
}
