/*
 * Offline stub harness for mod-prio-cast. NOT a real AzerothCore build —
 * it mimics just enough of the core API (units, auras, world cells,
 * spells, the silent CheckCast probe) to exercise the module's logic.
 *
 * Build & run: ./tests/run-tests.sh
 */
#pragma once
#include <cstdint>
#include <string>
#include <vector>
#include <list>
#include <deque>
#include <unordered_map>
#include <unordered_set>
#include <cmath>
#include <functional>
#include <chrono>
#include <iostream>
typedef uint8_t uint8; typedef uint16_t uint16; typedef uint32_t uint32; typedef uint64_t uint64;
typedef int8_t int8; typedef int16_t int16; typedef int32_t int32; typedef int64_t int64;
using namespace std;

// ---------------- enums ----------------
enum Powers { POWER_MANA = 0, POWER_RAGE, POWER_FOCUS, POWER_ENERGY, POWER_RUNIC_POWER };
enum CurrentSpellTypes { CURRENT_MELEE_SPELL = 0, CURRENT_GENERIC_SPELL = 1, CURRENT_CHANNELED_SPELL = 2, CURRENT_AUTOREPEAT_SPELL = 3 };
enum SpellCastResult : uint8 {
    SPELL_CAST_OK = 255,
    SPELL_FAILED_SUCCESS = 0,
    SPELL_FAILED_NO_POWER = 85,            // AC SharedDefines.h:85 — the insufficient-power cast result
    SPELL_FAILED_AFFECTING_COMBAT = 1, SPELL_FAILED_BAD_TARGETS = 12, SPELL_FAILED_CASTER_AURASTATE = 22,
    SPELL_FAILED_CASTER_DEAD = 23, SPELL_FAILED_DONT_REPORT = 27, SPELL_FAILED_FLEEING = 34,
    SPELL_FAILED_LINE_OF_SIGHT = 47, SPELL_FAILED_MOVING = 51, SPELL_FAILED_NOT_BEHIND = 57,
    SPELL_FAILED_NOT_READY = 67, SPELL_FAILED_NO_PET = 84, SPELL_FAILED_OUT_OF_RANGE = 97,
    SPELL_FAILED_PACIFIED = 98, SPELL_FAILED_SILENCED = 104, SPELL_FAILED_SPELL_IN_PROGRESS = 105,
    SPELL_FAILED_SPELL_UNAVAILABLE = 107, SPELL_FAILED_STUNNED = 108, SPELL_FAILED_TOO_CLOSE = 128,
    SPELL_FAILED_UNIT_NOT_INFRONT = 134, SPELL_FAILED_UNKNOWN = 187
};
enum TriggerCastFlags : uint32 { TRIGGERED_NONE = 0x0, TRIGGERED_FULL_MASK = 0x7FFFF };
enum DispelType { DISPEL_NONE = 0, DISPEL_MAGIC = 1, DISPEL_CURSE = 2, DISPEL_DISEASE = 3, DISPEL_POISON = 4, DISPEL_STEALTH = 5, DISPEL_ENRAGE = 9 };
constexpr uint32 SPELL_EFFECT_DISPEL = 38;
#define DISPEL_ALL_MASK ((1 << DISPEL_MAGIC) | (1 << DISPEL_CURSE) | (1 << DISPEL_DISEASE) | (1 << DISPEL_POISON))
typedef std::list<std::pair<class Aura*, uint8>> DispelChargesList;
#define UNIT_STATE_STUNNED 0x00100000
#define UNIT_STATE_ROOT 0x00000400
// SpellAttr5 loss-of-control bits (mirrors SharedDefines.h).
constexpr uint32 SPELL_ATTR5_ALLOW_WHILE_STUNNED = 0x00000008;
constexpr uint32 SPELL_ATTR5_ALLOW_WHILE_FLEEING = 0x00020000;
constexpr uint32 SPELL_ATTR5_ALLOW_WHILE_CONFUSED = 0x00040000;
// SpellAttr6 caster-aura exemption (mirrors SharedDefines.h).
constexpr uint32 SPELL_ATTR6_NOT_AN_ATTACK = 0x00000004;
#define MECHANIC_DISORIENTED 2
#define MECHANIC_DISARM 3
#define MECHANIC_FEAR 5
#define MECHANIC_ROOT 7
#define MECHANIC_SILENCE 9
#define MECHANIC_SLEEP 10
#define MECHANIC_STUN 12
#define MECHANIC_SNARE 11
#define MECHANIC_DAZE 27
#define MECHANIC_FREEZE 13
#define MECHANIC_KNOCKOUT 14
#define MECHANIC_POLYMORPH 17
#define MECHANIC_BANISH 18
#define MECHANIC_HORROR 24
#define MECHANIC_SAPPED 29

// forward decls for shared state
class WorldObject;
class Unit;
class Player;
class Creature;
class Spell;
class SpellCastTargets;

// ---------------- shared state ----------------
struct ObjectGuid {
    uint64 raw = 0;
    ObjectGuid() = default;
    explicit ObjectGuid(uint64 v) : raw(v) {}
    uint32 GetCounter() const { return static_cast<uint32>(raw); }
    bool operator==(ObjectGuid const& o) const { return raw == o.raw; }
    static ObjectGuid Empty;
};
inline ObjectGuid ObjectGuid::Empty{};

static std::vector<uint32> g_casts;
inline std::vector<std::string> g_msgs;
static Unit* g_lastProbeTarget = nullptr;
static Unit* g_lastCastTarget  = nullptr;
static std::list<Unit*> g_worldUnits;   // what Cell::VisitObjects "sees"


// minimal aura with stack amount (mirrors WotLK stacking auras)
class Aura {
public:
    uint8 stackAmount = 1;
    int32_t duration = 0;
    uint8 GetStackAmount() const { return stackAmount; }
    int32_t GetDuration() const { return duration; }
};
// stub entry for the GetDispellableAuraList machinery
struct StubDispellableAura {
    bool passive = false;
    bool positive = true;    // harmless buff (target-side)
    uint8 dispelType = DISPEL_MAGIC;
    uint8 charges = 1;
    uint8 stacks = 1;
};
struct MapStub { bool bgArena = false; bool IsBattlegroundOrArena() const { return bgArena; } };

// ---------------- item registry (name <-> id) ----------------
inline std::unordered_map<std::string, uint32>& g_itemNamesById()
{
    static std::unordered_map<std::string, uint32> m;
    return m;
}
inline std::unordered_map<uint32, std::string>& g_itemIdByName()
{
    static std::unordered_map<uint32, std::string> m;
    return m;
}
inline std::string ToLowerStub(std::string s)
{
    for (char& c : s) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    return s;
}
inline void RegisterItem(uint32 id, std::string name)
{
    g_itemNamesById()[name] = id;
    g_itemIdByName()[id] = name;
}

// ---------------- geometry ----------------
class WorldObject {
public:
    float x = 0.0f, y = 0.0f, z = 0.0f, ori = 0.0f;
    float GetPositionX() const { return x; }
    float GetPositionY() const { return y; }
    float GetPositionZ() const { return z; }
    float GetOrientation() const { return ori; }
};

// ---------------- spell data registry ----------------
struct SpellEffectStub {
    uint32 Effect = 0;     // 0 == empty slot (IsEffect() semantics, like the core)
    uint32 Mechanic = 0;
    int32_t MiscValue = 0;
    bool IsEffect() const { return Effect != 0; }
};
class Item;
class SpellInfo {
public:
    uint32 Id = 0;
    bool selfCast = false;
    bool passive = false;   // mirrors SPELL_ATTR0_PASSIVE
    bool IsPassive() const { return passive; }
    bool canTargetFriendly = true;
    bool canTargetHostile = true;
    SpellCastResult CheckExplicitTarget(WorldObject const* caster, WorldObject const* target, Item const* itemTarget = nullptr) const;
    bool IsSelfCast() const { return selfCast; }
    SpellEffectStub Effects[3] = {};   // MAX_SPELL_EFFECTS
    char const* SpellName[16] = {};    // mirror of AC's locale-name array (enUS = 0)
    uint32 PowerType = 1;   // POWER_RAGE
    uint32 ManaCost = 0;
    uint32 SchoolMask = 2;
    uint32 AttributesEx5 = 0;
    uint32 AttributesEx6 = 0;
    uint32 DispelMask = 0;
    uint32 GetDispelMask() const { return DispelMask; }
    static uint32 GetDispelMask(DispelType type) { return 1u << static_cast<uint32>(type); }
    uint32 GetSchoolMask() const { return SchoolMask; }
    int CalcPowerCost(WorldObject const* /*caster*/, uint32 /*schoolMask*/, void* /*spell*/ = nullptr) const {
        return static_cast<int>(ManaCost);
    }
};
inline std::unordered_map<uint32, SpellInfo> g_spellInfos;
static std::unordered_map<uint32, SpellCastResult> g_probe;   // id -> forced CheckCast result
static std::unordered_map<uint32, SpellCastResult> g_forcedCast;   // id -> result the "real" CastSpell reports

class SpellMgrStub {
public:
    SpellInfo const* GetSpellInfo(uint32 id) const {
        auto it = g_spellInfos.find(id);
        return it == g_spellInfos.end() ? nullptr : &it->second;
    }
    uint32 GetSpellInfoStoreSize() const {
        uint32 size = 0;
        for (auto const& [id, spellInfo] : g_spellInfos) {
            (void)spellInfo;
            size = std::max(size, id + 1);
        }
        return size;
    }
};
static SpellMgrStub g_spellMgrInstance;
[[maybe_unused]] static SpellMgrStub* sSpellMgr = &g_spellMgrInstance;

// ---------------- object manager (item templates) ----------------
// Mirrors the real ItemTemplate shape closely enough to compile the module
// against it: on-use spells live in Spells[] tagged by SpellTrigger.
enum ItemSpelltriggerType : uint32
{
    ITEM_SPELLTRIGGER_ON_USE          = 0,
    ITEM_SPELLTRIGGER_ON_EQUIP        = 1,
    ITEM_SPELLTRIGGER_CHANCE_ON_HIT   = 2,
    ITEM_SPELLTRIGGER_SOULSTONE       = 4,
    ITEM_SPELLTRIGGER_ON_NO_DELAY_USE = 5,
    ITEM_SPELLTRIGGER_LEARN_SPELL_ID  = 6
};
static constexpr uint8 MAX_ITEM_PROTO_SPELLS = 5;

struct _Spell
{
    std::int32_t SpellId = 0;
    uint32 SpellTrigger = ITEM_SPELLTRIGGER_ON_USE;
    std::int32_t SpellCharges = 0;
    float SpellPPMRate = 0.0f;
    std::int32_t SpellCooldown = -1;
    uint32 SpellCategory = 0;
    std::int32_t SpellCategoryCooldown = -1;
};

enum ItemBondingStub : uint32
{
    NO_BIND = 0,
    BIND_WHEN_PICKED_UP = 1,
    BIND_WHEN_EQUIPPED = 2,
    BIND_WHEN_USE = 3,
};

struct ItemTemplate {
    uint32 ItemId = 0;
    std::string Name1;   // the real header calls it Name1
    uint32 Class = 15;   // ITEM_CLASS_MISC by default
    uint32 SubClass = 0;
    std::int32_t SoundOverrideSubclass = -1;
    uint32 DisplayInfoID = 0;
    uint32 Quality = 0;
    uint32 BuyCount = 1;
    std::int32_t BuyPrice = 0;
    uint32 SellPrice = 0;
    uint32 InventoryType = 0;
    uint32 AllowableClass = 0xFFFFFFFF;
    uint32 AllowableRace = 0xFFFFFFFF;
    uint32 ItemLevel = 1;
    uint32 RequiredLevel = 0;
    std::int32_t MaxCount = 0;
    std::int32_t Stackable = 1;
    uint32 Bonding = 0;
    std::string Description;
    uint32 ScriptId = 1; // mirrors item_template.ScriptName; 0 means no script bound
    _Spell Spells[MAX_ITEM_PROTO_SPELLS];
};

// A concrete Item so GetItemByEntry/IsEquipped/GetTemplate behave like the core.
// The core declares this in ItemTemplate.h, after the struct.
using ItemTemplateContainer = std::unordered_map<uint32, ItemTemplate>;

class Item {
    ItemTemplate const* proto_;
    uint8 slot_;
    bool inBag_;
public:
    Item() : proto_(nullptr), slot_(0), inBag_(true) {}
    Item(ItemTemplate const* proto, uint8 slot, bool inBag) : proto_(proto), slot_(slot), inBag_(inBag) {}
    ItemTemplate const* GetTemplate() const { return proto_; }
    uint32 GetEntry() const { return proto_ ? proto_->ItemId : 0; }
    uint8 GetSlot() const { return slot_; }
    bool IsEquipped() const { return !inBag_ && slot_ < 19; }
};
class ObjectMgrStub {
    mutable std::unordered_map<uint32, ItemTemplateContainer> store_;
    // The core keeps a vector indexed by entry; GetItemTemplate reads that, not the map.
    std::vector<ItemTemplate*> fastStore_;
    std::unordered_map<std::string, uint32> scriptIds_;
public:
    [[nodiscard]] uint32 GetScriptId(char const* name) const {
        auto it = scriptIds_.find(name ? name : "");
        return it == scriptIds_.end() ? 0 : it->second;
    }
    [[nodiscard]] std::vector<ItemTemplate*> const* GetItemTemplateStoreFast() const { return &fastStore_; }
    // Test-only: drop a template so a test can start from a server with no row.
    void EraseItemTemplate(uint32 id) { store_[0].erase(id); fastStore_.assign(1, nullptr); }
    // Test-only: mirror the store into the entry-indexed vector, as the core does.
    void RebuildFastStore() {
        fastStore_.assign(1, nullptr);
        for (auto const& entry : g_itemIdByName())
            if (entry.first + 1 > fastStore_.size()) fastStore_.resize(entry.first + 1, nullptr);
        for (auto const& store : store_)
            for (auto const& entry : store.second)
                if (entry.first < fastStore_.size()) fastStore_[entry.first] = const_cast<ItemTemplate*>(&entry.second);
    }
public:
    // The real ObjectMgr exposes the whole template map, not a name lookup.
    ItemTemplateContainer const* GetItemTemplateStore() const {
        ItemTemplateContainer& store = store_[0];
        for (auto const& entry : g_itemIdByName()) {
            auto [it, inserted] = store.try_emplace(entry.first);
            if (!inserted) continue;
            ItemTemplate& t = it->second;
            t.ItemId = entry.first;
            t.Name1 = entry.second;
            ApplyTrigger(t);
        }
        return &store;
    }
    ItemTemplate const* GetItemTemplate(uint32 id) const {
        // The core reads the entry-indexed vector, so a module-registered template is
        // visible here even though it never came from the item-name registry.
        if (id < fastStore_.size() && fastStore_[id]) return fastStore_[id];
        auto it = g_itemIdByName().find(id);
        if (it == g_itemIdByName().end()) return nullptr;
        ItemTemplateContainer* store = &store_[0];
        ItemTemplate& t = (*store)[id];
        t.ItemId = id;
        t.Name1 = it->second;
        ApplyTrigger(t);
        return &t;
    }
    // Test-only: give an item an on-use spell so the item-use path is exercised.
    // GetItemTemplateStore() rebuilds the store from the registry, so the trigger
    // is recorded separately and reapplied there; otherwise SetOnUseSpell would
    // be wiped by the next store rebuild.
    std::unordered_map<uint32, uint32> onUseSpells_;
    // Test-only: give a stored template a display id, like a stale SQL row.
    void SetDisplayInfo(uint32 id, uint32 displayId) {
        auto it = store_[0].find(id);
        if (it != store_[0].end()) it->second.DisplayInfoID = displayId;
    }
    void SetOnUseSpell(uint32 id, uint32 spellId) {
        onUseSpells_[id] = spellId;
        auto it = store_[0].find(id);
        if (it != store_[0].end()) ApplyTrigger(it->second);
    }
    void ApplyTrigger(ItemTemplate& t) const {
        auto it = onUseSpells_.find(t.ItemId);
        if (it == onUseSpells_.end()) return;
        t.Spells[0].SpellId = static_cast<std::int32_t>(it->second);
        t.Spells[0].SpellTrigger = ITEM_SPELLTRIGGER_ON_USE;
    }
};
static ObjectMgrStub g_objectMgrInstance;
[[maybe_unused]] static ObjectMgrStub* sObjectMgr = &g_objectMgrInstance;

// ---------------- units ----------------
class Unit : public WorldObject {
public:
    virtual ~Unit() = default;
    std::unordered_set<uint32> auras;
    uint64 auraMechanicMask = 0;
    std::unordered_map<uint32, uint64> auraCasters;   // auraId -> caster guid counter
    std::unordered_map<uint32, uint32> auraStacks;    // auraId -> total stacks (all casters), as GetAuraCount returns
    std::unordered_map<uint32, uint32> myAuraStacks;  // auraId -> stacks of OUR application
    std::unordered_map<uint32, int32_t> auraDurations; // auraId -> remaining milliseconds
    float hpPct = 80.0f;
    uint32 power = 500;   // core stores rage x10 (0-1000); module normalises to 0-100
    Powers powerType = POWER_RAGE;
    char const* name = "Testplayer";
    uint32 maxPower = 100;
    uint32 level = 80;
    uint8 classId = 1;
    bool inCombat = true;
    bool alive = true;
    bool mounted = false;
    bool inWater = false;
    bool underWater = false;
    bool rooted = false;
    bool hostile = true;
    bool pvpFlag = false;
    bool isCritter = false;
    Spell* currentSpell = nullptr;     // generic spell slot
    Spell* channeledSpell = nullptr;   // separate channeled-spell slot
    ObjectGuid guid{ 0 };
    uint32 unitState = 0;
    bool moving = false;
    bool isPlayerUnit = false;
    uint8 comboPoints = 0;
    Unit* comboTarget = nullptr;
    Unit* victim = nullptr;
    MapStub* map = nullptr;
    std::vector<StubDispellableAura> dispellableAuras;
    uint32 immuneEffectMask = 0;   // bit i set => immune to effect i (stub IsImmunedToSpellEffect)

    bool HasUnitState(uint32 flags) const { return (unitState & flags) != 0; }
    bool isMoving() const { return moving; }
    bool IsPlayer() const { return isPlayerUnit; }
    virtual Creature* ToCreature();
    virtual Player* ToPlayer() { return nullptr; }
    bool IsInMap(WorldObject const*) const { return true; }
    Unit* GetVictim() const { return victim; }
    MapStub* GetMap() const { return map; }
    uint8 GetComboPoints(Unit const* who = nullptr) const { return (!who || comboTarget == who) ? comboPoints : 0; }
    bool IsImmunedToSpellEffect(SpellInfo const*, uint32 index, WorldObject const*) const { return (immuneEffectMask & (1u << index)) != 0; }
    void GetDispellableAuraList(Unit* /*caster*/, uint32 dispelMask, DispelChargesList& out, SpellInfo const* /*dispelSpell*/) const {
        bool positive = !hostile;   // mirror of the reaction heuristic (hostile target => keep positive auras)
        for (auto const& a : dispellableAuras) {
            if (a.passive) continue;
            if (!((1u << a.dispelType) & dispelMask)) continue;
            if (a.dispelType == DISPEL_MAGIC && a.positive == positive) continue;
            out.push_back({ nullptr, (uint8)(a.charges ? a.charges : a.stacks) });
        }
    }

    bool IsInCombat() const { return inCombat; }
    bool IsMounted() const { return mounted; }
    bool IsRooted() const { return rooted; }
    bool IsInWater() const { return inWater; }
    bool IsUnderWater() const { return underWater; }
    bool IsAlive() const { return alive; }
    bool IsHostileTo(Unit const*) const { return hostile; }
    bool IsFriendlyTo(Unit const*) const { return !hostile; }
    float GetHealthPct() const { return hpPct; }
    uint32 GetLevel() const { return level; }
    uint8 getClass() const { return classId; }
    Powers getPowerType() const { return powerType; }
    uint32 GetPower(Powers) const { return power; }
    uint32 GetMaxPower(Powers) const { return maxPower; }
    float GetPowerPct(Powers) const { return maxPower ? 100.0f * power / maxPower : 0.0f; }
    bool HasAura(uint32 id) const { return auras.count(id) != 0; }
    bool HasAuraWithMechanic(uint64 mechanicMask) const { return (auraMechanicMask & mechanicMask) != 0; }
    bool HasAura(uint32 id, ObjectGuid caster) const {
        auto it = auraCasters.find(id);
        return it != auraCasters.end() && it->second == caster.GetCounter();
    }
    uint32 GetAuraCount(uint32 id) const {
        auto it = auraStacks.find(id);
        if (it != auraStacks.end()) return it->second;
        return auras.count(id) ? 1u : 0u;
    }
    Aura* GetAura(uint32 id, ObjectGuid caster = ObjectGuid::Empty, ObjectGuid = ObjectGuid::Empty, uint8 = 0) const {
        if (!caster.raw) { if (!auras.count(id)) return nullptr; }
        else { auto it = auraCasters.find(id); if (it == auraCasters.end() || it->second != caster.GetCounter()) return nullptr; }
        static Aura a;
        auto st = myAuraStacks.find(id);
        a.stackAmount = (uint8)(st == myAuraStacks.end() ? 1 : st->second);
        auto durationIt = auraDurations.find(id);
        a.duration = durationIt == auraDurations.end() ? 0 : durationIt->second;
        return &a;
    }
    Spell* GetCurrentSpell(CurrentSpellTypes type) const {
        return type == CURRENT_CHANNELED_SPELL ? channeledSpell : (type == CURRENT_GENERIC_SPELL ? currentSpell : nullptr);
    }
    // AC parity signature; the harness models either active non-melee slot as a cast bar.
    bool IsNonMeleeSpellCast(bool /*withDelayed*/, bool /*skipChanneled*/ = false, bool /*skipAutorepeat*/ = false,
                             bool /*isAutoshoot*/ = false, bool /*skipInstant*/ = true) const { return currentSpell != nullptr || channeledSpell != nullptr; }
    ObjectGuid GetGUID() const { return guid; }
    char const* GetName() const { return name; }
    bool IsPvP() const { return pvpFlag; }
};

inline SpellCastResult SpellInfo::CheckExplicitTarget(WorldObject const* caster, WorldObject const* target, Item const*) const {
    auto const* unitCaster = static_cast<Unit const*>(caster);
    auto const* unitTarget = static_cast<Unit const*>(target);
    return unitTarget->IsHostileTo(unitCaster) ? (canTargetHostile ? SPELL_CAST_OK : SPELL_FAILED_BAD_TARGETS)
        : (canTargetFriendly ? SPELL_CAST_OK : SPELL_FAILED_BAD_TARGETS);
}

struct CreatureTemplateStub { uint32 rank = 0; uint32 type_flags = 0; };
using CreatureTemplate = CreatureTemplateStub;
constexpr uint32 CREATURE_TYPE_FLAG_BOSS_MOB = 0x4;
class Creature : public Unit {
public:
    CreatureTemplateStub creatureTemplate;
    CreatureTemplateStub const* GetCreatureTemplate() const { return &creatureTemplate; }
    Creature* ToCreature() override { return this; }
};
inline Creature* Unit::ToCreature() { return dynamic_cast<Creature*>(this); }
inline constexpr uint32 CREATURE_ELITE_WORLDBOSS = 3;

// Inventory check results used by the item-use path; only OK matters here.
enum InventoryResult : uint8
{
    EQUIP_ERR_OK = 0,
    EQUIP_ERR_CANT_CARRY_MORE = 1,
    EQUIP_ERR_ITEM_NOT_FOUND  = 2
};

// real-ish SpellCastTargets
class SpellCastTargets {
public:
    Unit* unitTarget = nullptr;
    void SetUnitTarget(Unit* t) { if (t) unitTarget = t; }   // mirrors core: nullptr is a no-op
    Unit* GetUnitTarget() const { return unitTarget; }
};

class CustomSpellValues {};

struct StubCastResult { Player* player; uint32 spellId; uint8 count; SpellCastResult result; };
inline std::vector<StubCastResult> g_sentCastResults;

// Spell stub with scriptable probe result (mirrors core: no client packets, no state consumed)
class Spell {
public:
    Spell(Unit* caster, SpellInfo const* info, TriggerCastFlags, ObjectGuid)
        : m_caster(caster), m_spellInfo(info) {}
    static void SendCastResult(Player* player, SpellInfo const* info, uint8 count, SpellCastResult result) {
        g_sentCastResults.push_back({player, info ? info->Id : 0, count, result});
    }
    void InitExplicitTargets(SpellCastTargets const& t) { m_targets = t; g_lastProbeTarget = t.unitTarget; }
    void LoadScripts() {}
    SpellCastResult CheckCast(bool /*strict*/) const {
        auto it = g_probe.find(m_spellInfo ? m_spellInfo->Id : 0);
        return it == g_probe.end() ? SPELL_CAST_OK : it->second;
    }
public:
    Unit* m_caster;
    SpellInfo const* m_spellInfo;   // AC: public const member
private:
    SpellCastTargets m_targets;
};

// ---------------- world/cells ----------------
namespace Acore {
template <typename Check>
class UnitListSearcher {
public:
    UnitListSearcher(WorldObject const* obj, std::list<Unit*>& out, Check const& check)
        : m_obj(obj), m_out(out), m_check(check) {}
    void Collect(std::list<Unit*> const& units, float radius) {
        for (Unit* u : units) {
            if (!u) continue;
            float dx = u->GetPositionX() - m_obj->GetPositionX();
            float dy = u->GetPositionY() - m_obj->GetPositionY();
            if (dx * dx + dy * dy > radius * radius) continue;
            if (m_check(u)) m_out.push_back(u);
        }
    }
private:
    WorldObject const* m_obj;
    std::list<Unit*>& m_out;
    Check m_check;
};

class AnyUnfriendlyNoTotemUnitInObjectRangeCheck {
public:
    AnyUnfriendlyNoTotemUnitInObjectRangeCheck(WorldObject const*, Unit const*, float) {}
    bool operator()(Unit const* u) const { return u && u->alive && u->hostile && !u->isCritter; }
};
class AnyFriendlyNotSelfUnitInObjectRangeCheck {
public:
    AnyFriendlyNotSelfUnitInObjectRangeCheck(WorldObject const*, Unit const* ref, float, bool) : m_ref(ref) {}
    bool operator()(Unit const* u) const { return u && u->alive && !u->hostile && u != m_ref; }
private:
    Unit const* m_ref;
};
}

struct Cell {
    template <typename Searcher>
    static void VisitObjects(WorldObject const*, Searcher& searcher, float radius) {
        searcher.Collect(g_worldUnits, radius);
    }
};

// ---------------- group (minimal, faithful enough for allyhp) ----------------
class GroupReference {
public:
    explicit GroupReference(Player* src) : m_src(src) {}
    Player* GetSource() const { return m_src; }
    GroupReference* next() const { return m_next; }
private:
    Player* m_src;
    GroupReference* m_next = nullptr;
    friend class Group;
};
class Player;
class Group {
public:
    bool raid = false;
    bool isRaidGroup() const { return raid; }
    // std::deque keeps element addresses stable across push_back
    std::deque<GroupReference> refs;
    GroupReference* GetFirstMember() { return refs.empty() ? nullptr : &refs.front(); }
    void Add(Player* p) {
        refs.emplace_back(p);
        if (refs.size() > 1) { refs[refs.size() - 2].m_next = &refs.back(); }
        refs.back().m_next = nullptr;
    }
};

// GUID -> unit lookup for @-spec manifest resolution (stub ObjectAccessor)
static std::unordered_map<uint64, Unit*> g_guidRegistry;
namespace ObjectAccessor {
    inline Unit* GetUnit(WorldObject const&, ObjectGuid const& guid) {
        auto it = g_guidRegistry.find(guid.raw);
        return it == g_guidRegistry.end() ? nullptr : it->second;
    }
}

// ---------------- session / player ----------------
enum SecurityLevel { SEC_PLAYER = 0, SEC_MODERATOR, SEC_GAMEMASTER, SEC_ADMINISTRATOR };
class WorldSession { Player* p_ = nullptr; public: void SetPlayer(Player* p) { p_ = p; } Player* GetPlayer() const { return p_; } int securityLevel = SEC_PLAYER; int GetSecurity() const { return securityLevel; } };
// minimal deferred-event queue mirroring the core's public Object::m_Events
class EventProcessor {
public:
    struct Pending { std::function<void()> fn; };
    std::deque<Pending> pending;
    template<typename F> void AddEventAtOffset(F&& fn, std::chrono::milliseconds /*offset*/) {
        pending.push_back({ std::function<void()>(std::forward<F>(fn)) });
    }
    void RunAll() {
        std::deque<Pending> run;
        run.swap(pending);
        for (auto& p : run) p.fn();
    }
};
static std::vector<uint32> g_learnedSpells;

class Player : public Unit {
public:
    EventProcessor m_Events;
    Player() : spellHistory{ this } { guid.raw = 42; hostile = false; isPlayerUnit = true; }
    Player* ToPlayer() override { return this; }
    void learnSpell(uint32 id, bool = false, bool = false) { g_learnedSpells.push_back(id); known.insert(id); }
    WorldSession* GetSession() const { static WorldSession s; const_cast<WorldSession*>(&s)->SetPlayer(const_cast<Player*>(this)); return const_cast<WorldSession*>(&s); }
    Unit* sel = nullptr;
    Unit* GetSelectedUnit() const { return sel; }
    Unit* pet = nullptr;
    MapStub* petMap = nullptr;
    Unit* GetGuardianPet() const { return pet; }
    Group* groupPtr = nullptr;
    Group* GetGroup() const { return groupPtr; }
    uint8 subGroup = 0;
    uint8 GetSubGroup() const { return subGroup; }
    // Bag contents only; equipped items are tracked in equipped below so the
    // stub can mirror the core, where GetItemCount spans both.
    std::unordered_map<uint32, uint32> items;
    // Equipped items by inventory slot (EQUIPMENT_SLOT_* numbering).
    std::unordered_map<uint8, uint32> equipped;
    // Like the core: equipment slots, keyring and bags all count.
    uint32 GetItemCount(uint32 item, bool = false, Item* = nullptr) const {
        uint32 count = 0;
        auto it = items.find(item);
        if (it != items.end()) count += it->second;
        for (auto const& slot : equipped)
            if (slot.second == item) ++count;
        return count;
    }
    bool HasItemCount(uint32 item, uint32 count = 1, bool = false) const {
        return GetItemCount(item) >= count;
    }
    // Mirrors Player::AddItem: refuses when the template is unknown, otherwise
    // puts the stack in bags. Returns nullptr on refusal.
    Item* AddItem(uint32 itemId, uint32 count) {
        if (!sObjectMgr->GetItemTemplate(itemId)) return nullptr;
        items[itemId] += count;
        return ownedItem(itemId);
    }
    // The core finds a worn or carried item the same way and lets IsEquipped decide.
    Item* GetItemByEntry(uint32 entry) const {
        auto owned = ownedItem(entry);
        return owned ? owned : nullptr;
    }
    // Keyed by entry so a pointer stays valid for the life of the Player; the
    // callers hold it across a GetItemByEntry -> CanUseItem -> CastItemUseSpell
    // sequence and must not have it overwritten mid-way.
    mutable std::unordered_map<uint32, Item> itemObjects_;
    Item* ownedItem(uint32 entry) const {
        for (auto const& slot : equipped)
            if (slot.second == entry) {
                Item& item = itemObjects_[entry];
                item = Item(sObjectMgr->GetItemTemplate(entry), slot.first, false);
                return &item;
            }
        if (items.count(entry)) {
            Item& item = itemObjects_[entry];
            item = Item(sObjectMgr->GetItemTemplate(entry), 23, true);
            return &item;
        }
        return nullptr;
    }
    // Item on-use casts are tracked separately from spell casts so tests can
    // assert the module used the item rather than casting its spell directly.
    std::unordered_map<uint32, uint32> itemUseCasts;
    // Items the core would refuse to use, sending the client an error.
    std::unordered_set<uint32> itemUseError;
    // Items the core reports as unusable (equip/state refusal), keyed by entry.
    std::unordered_set<uint32> itemCannotUse;
    InventoryResult CanUseItem(Item* item, bool = true) const {
        if (item && itemCannotUse.count(item->GetEntry())) return EQUIP_ERR_CANT_CARRY_MORE;
        return EQUIP_ERR_OK;
    }
    // Mirrors Player::CastItemUseSpell: fires the template's ON_USE spells.
    // The core also reports a refusal to the client, which is what the player
    // hears as the "cannot use that yet" voice line.
    std::vector<uint32> itemErrorsShown;
    void CastItemUseSpell(Item* item, SpellCastTargets const&, uint8 = 0, uint32 = 0) {
        if (!item) return;
        if (itemUseError.count(item->GetEntry())) { itemErrorsShown.push_back(item->GetEntry()); return; }
        ItemTemplate const* proto = item->GetTemplate();
        if (!proto) return;
        bool fired = false;
        for (uint8 i = 0; i < MAX_ITEM_PROTO_SPELLS; ++i)
            if (proto->Spells[i].SpellId && proto->Spells[i].SpellTrigger == ITEM_SPELLTRIGGER_ON_USE) fired = true;
        if (fired) ++itemUseCasts[item->GetEntry()];
    }
    std::unordered_set<uint32> known = {5308, 12294, 34428, 7384, 13655, 2457, 9999, 47322};
    std::unordered_set<uint32> onCd;
    // Item cooldowns are keyed by spell AND item, as the core's SpellHistory does.
    // A check that ignores the item misses them.
    std::unordered_map<uint32, std::unordered_set<uint32>> onCdByItem;
    struct StubSpellHistory {
        bool HasCooldown(uint32 spellId, uint32 itemId = 0) const {
            if (itemId) {
                auto it = owner->onCdByItem.find(itemId);
                return it != owner->onCdByItem.end() && it->second.count(spellId) != 0;
            }
            return owner->onCd.count(spellId) != 0;
        }
        Player* owner = nullptr;
    } spellHistory;
    StubSpellHistory* GetSpellHistory() { return &spellHistory; }
    StubSpellHistory const* GetSpellHistory() const { return &spellHistory; }
    bool HasSpell(uint32 id) const { return known.count(id) != 0; }
    std::vector<uint32> removedSpells;
    void removeSpell(uint32 spellId, uint8, bool, bool = true) {
        removedSpells.push_back(spellId);
        known.erase(spellId);
    }
    bool HasSpellCooldown(uint32 id) const { return onCd.count(id) != 0; }
    // the module calls player->CastSpell(targets, info, nullptr, TRIGGERED_NONE)
    SpellCastResult CastSpell(SpellCastTargets const& t, SpellInfo const* info, CustomSpellValues const*, TriggerCastFlags) {
        g_casts.push_back(info ? info->Id : 0);
        g_lastCastTarget = t.unitTarget;
        auto it = g_forcedCast.find(info ? info->Id : 0);
        if (it != g_forcedCast.end())
            return it->second;
        return SPELL_CAST_OK;
    }
};

class ChatHandler {
    WorldSession* s_;
public:
    explicit ChatHandler(WorldSession* s = nullptr) : s_(s) {}
    WorldSession* GetSession() const { return s_; }
    void SendSysMessage(char const* m) const { g_msgs.emplace_back(m ? m : ""); }
    void SendSysMessage(std::string const& m) const { g_msgs.emplace_back(m); }
};

namespace Acore { namespace ChatCommands {
    enum class Console : bool { No = false, Yes = true };
    // reproduces Acore::ChatCommands::Tail from ChatCommandTags.h:
    // consumes the ENTIRE remainder of the command line
    struct Tail : std::string_view {
        using std::string_view::operator=;
        Tail() : std::string_view() {}
        Tail(char const* s) : std::string_view(s) {}
        Tail(std::string const& s) : std::string_view(s) {}
        Tail(std::string_view s) : std::string_view(s) {}
    };
    struct ChatCommandBuilder { template <typename... A> ChatCommandBuilder(A&&...) {} };
    using ChatCommandTable = std::vector<ChatCommandBuilder>;
} }
class ScriptObject { public: explicit ScriptObject(char const*) {} virtual ~ScriptObject() = default; };
class CommandScript : public ScriptObject {
public:
    explicit CommandScript(char const* name) : ScriptObject(name) {}
    virtual Acore::ChatCommands::ChatCommandTable GetCommands() const = 0;
protected:
    ~CommandScript() = default;
};
