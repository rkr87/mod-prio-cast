/*
 * Offline stub tests for mod-prio-cast. Build & run:  ./tests/run-tests.sh
 */
#include <concepts>
#include "stubs.h"
#include "../mod-prio-cast/src/ConditionCatalogue.h"
#include "../mod-prio-cast/src/PrioCast.cpp"
#include "../mod-prio-cast/src/PrioCastWorld.cpp"
#include "../mod-prio-cast/src/PrioCastItemTrigger.cpp"
#include <cstdio>
#include <fstream>
#include <iterator>

using namespace PrioCast::Server;

StubCharacterDatabase CharacterDatabase;

static int failures = 0;
static void check(const char* name, bool ok) { std::printf("  [%s] %s\n", ok ? "PASS" : "FAIL", name); if (!ok) ++failures; }

// simulate a full user flow: save the criteria, then use the trigger item.
// Tests assert on the state AFTER the press, so both steps happen inside this helper.
static void simulateTrigger(Player& p) {
    uint32 const itemId = g_triggerItemId.load(std::memory_order_relaxed);
    if (!itemId || p.GetItemCount(itemId) == 0) return;
    if (!p.ownedItem(itemId)) return;
    // Resolve through the player so the Item points at the real template.
    Item* item = p.GetItemByEntry(itemId);
    SpellCastTargets targets;
    PrioCastPlayerScript playerScript;
    playerScript.OnPlayerCanCastItemUseSpell(&p, item, targets, 1, 0);
    p.m_Events.RunAll();   // the 1 ms deferral fires here
}
static std::string GetStoredForTest(Player& p) { return GetStoredPayload(p.GetGUID().GetCounter()); }

static bool SendTaggedPCCommand(PrioCastCommand& command, ChatHandler* handler, std::string const& arguments) {
    std::string wire = "p" + std::to_string(PRIOCAST_PROTOCOL_VERSION) + " " + arguments;
    return command.HandlePrioCastCommand(handler, wire.c_str());
}

static void press(ChatHandler& h, Player& p, char const* payload) {
    PrioCastCommand cmd;
    std::string line = "set - ";
    line += payload;
    SendTaggedPCCommand(cmd, &h, line.c_str());
    g_msgs.clear();              // the save confirmation is not part of what the press produces
    simulateTrigger(p);
}

static uint64 g_guidCounter = 1000;

static void seedSpellNames() {
    auto set = [](uint32 id, char const* n) {
        auto it = g_spellInfos.find(id);
        if (it == g_spellInfos.end()) { SpellInfo si; si.Id = id; g_spellInfos[id] = si; it = g_spellInfos.find(id); }
        it->second.SpellName[0] = n;
    };
    set(5308, "Overpower"); set(7384, "Overpower");
    set(12294, "Mortal Strike"); set(12295, "Mortal Strike");
    set(13655, "Rend"); set(34428, "Victory Rush"); set(20662, "Execute"); set(11605, "Slam");
    set(2893, "Abolish Disease");
    set(17941, "Shadow Trance");
    g_spellInfos[2893].DispelMask = 1u << DISPEL_DISEASE;
    set(370, "Purge");
    g_spellInfos[370].DispelMask = 1u << DISPEL_MAGIC;
    g_spellInfos[370].canTargetFriendly = false;
    set(527, "Dispel Magic");
    g_spellInfos[527].DispelMask = 1u << DISPEL_MAGIC;
    set(4987, "Cleanse");
    g_spellInfos[4987].canTargetHostile = false;
    g_spellInfos[4987].Effects[0] = { SPELL_EFFECT_DISPEL, 0, DISPEL_POISON };
    g_spellInfos[4987].Effects[1] = { SPELL_EFFECT_DISPEL, 0, DISPEL_DISEASE };
    g_spellInfos[4987].Effects[2] = { SPELL_EFFECT_DISPEL, 0, DISPEL_MAGIC };
}

static void resetWorld() {
    g_casts.clear();
    g_msgs.clear();
    g_probe.clear();
    g_evalRate.clear();
    g_chunkUploads.clear();
    g_lastUploadStartMs.clear();
    g_forcedCast.clear();
    g_worldUnits.clear();
    g_guidRegistry.clear();
    g_storedConfig.clear();      // the raw inspection mirror — fresh realm per test
    g_storedParsedConfig.clear();
    g_rotationNames.clear();
    g_notifyGate.clear();
    CharacterDatabase.reset();   // drop recorded SQL + any seeded preload rows
    CharacterDatabase.seedMetaMarker(RotationCompatibilitySignature()); // most tests exercise a previously initialised server
    g_learnedSpells.clear();
    g_lastProbeTarget = nullptr;
    g_lastCastTarget  = nullptr;
}

static void resetPlayer(Player& p) {
    p.sel = nullptr;
    p.auras.clear();
    p.auraMechanicMask = 0;
    p.auraCasters.clear();
    p.auraStacks.clear();
    p.myAuraStacks.clear();
    p.hpPct = 80.0f;
    p.power = 500; p.maxPower = 1000; p.powerType = POWER_RAGE;  // raw x10, module normalises to display scale
    p.level = 80; p.classId = 1;
    p.inCombat = true; p.alive = true; p.mounted = false;
    p.inWater = false; p.underWater = false; p.rooted = false;
    p.hostile = false; p.pvpFlag = false;
    p.known = {5308, 12294, 34428, 7384, 13655, 20662, 2457, 9999, 7777, 8888, 47322};
    p.onCd.clear();
    p.onCdByItem.clear();
    p.itemUseError.clear();
    p.itemErrorsShown.clear();
    p.pet = nullptr; p.items.clear(); p.equipped.clear(); p.itemUseCasts.clear();
    p.items[60010] = 1;   // the auto-granted trigger item, as on login
    p.unitState = 0; p.moving = false; p.comboPoints = 0; p.comboTarget = nullptr; p.victim = nullptr; p.map = nullptr;
    p.currentSpell = nullptr; p.channeledSpell = nullptr;
    p.dispellableAuras.clear();
}

static void regSpell(uint32 id, bool selfCast = false, std::vector<uint32> effects = {}) {
    SpellInfo i; i.Id = id; i.selfCast = selfCast;
    for (size_t k = 0; k < effects.size() && k < 3; ++k) i.Effects[k].Effect = effects[k];
    g_spellInfos[id] = i;
}

static Unit* mkUnit(bool hostile, float x, float y, bool alive = true) {
    Unit* u = new Unit();
    u->hostile = hostile; u->x = x; u->y = y; u->alive = alive;
    u->guid.raw = g_guidCounter++;
    g_guidRegistry[u->guid.raw] = u;
    g_worldUnits.push_back(u);
    return u;
}
static void freeWorld() { for (Unit* u : g_worldUnits) delete u; g_worldUnits.clear(); }

int main()
{
    std::printf("PrioCast runtime tests\n");
    regSpell(5308); regSpell(12294); regSpell(34428); regSpell(7384); regSpell(13655); regSpell(2457, true); regSpell(9999, true);
    regSpell(47322);
    regSpell(42292);   // experimental item carrier
    regSpell(7777, false, {6});        // one-effect "Rend-like"
    regSpell(8888, false, {6, 10});    // two-effect spell
    seedSpellNames();
    RegisterItem(18834, "Insignia of the Horde");
    RegisterItem(6948, "Hearthstone");
    RegisterItem(5512, "Healthstone");
    RegisterItem(40483, "Gnomish Lightning Generator");
    RegisterItem(42643, "Titanium Earthguard Chain");
    RegisterItem(22829, "Super Healing Potion");
    RegisterItem(60010, "PrioCast Rotation");   // the trigger item; see conf TriggerItemId
    // On-use spells make these items usable; 5512's Healthstone has none, which
    // is what renders it a "no on-use effect" case below.
    sObjectMgr->SetOnUseSpell(6948, 8690);
    sObjectMgr->SetOnUseSpell(42643, 67670);
    sObjectMgr->SetOnUseSpell(40483, 67826);
    sObjectMgr->SetOnUseSpell(22829, 27235);
    sObjectMgr->SetOnUseSpell(60010, 42292);    // carrier spell; never cast

    PrioCastCommand cmd;
    Player player;
    WorldSession ses; ses.SetPlayer(&player);
    ChatHandler h(&ses);
    // Keep detailed verbosity assertions explicit; production cap default is `errors`.
    stubConfig()->values["PrioCast.MaxClientLogLevel"] = "verbose";
    LoadPrioCastConfig();
    ObjectAccessor::FindPlayerHook() = [&player](ObjectGuid const&) -> Player* { return &player; };
    Player* namedTank = nullptr;
    ObjectAccessor::FindPlayerByNameHook() = [&namedTank](std::string const& name, bool) -> Player* {
        return name == "Tank" ? namedTank : nullptr;
    };

    // Uploads are gated by possession of the configured trigger, independently of client checks.
    resetWorld(); resetPlayer(player);
    stubConfig()->values["PrioCast.TriggerItemAutoGrant"] = "0";   // possession really is required
    LoadPrioCastConfig();
    player.items.clear();
    SendTaggedPCCommand(cmd, &h, "set - ~5308");
    bool rejectedSingleWithoutTrigger = false;
    for (auto const& message : g_msgs)
        if (message.find("must carry the PrioCast trigger item") != std::string::npos) rejectedSingleWithoutTrigger = true;
    check("server rejects a single-message sync when the player does not carry the trigger item",
        rejectedSingleWithoutTrigger && GetStoredForTest(player).empty());
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "chunk 101 1 2 N0::~5308");
    bool rejectedChunkWithoutTrigger = false;
    for (auto const& message : g_msgs)
        if (message.find("must carry the PrioCast trigger item") != std::string::npos) rejectedChunkWithoutTrigger = true;
    check("server rejects chunked sync before staging data when the player does not carry the trigger item",
        rejectedChunkWithoutTrigger && g_chunkUploads.empty() && GetStoredForTest(player).empty());
    stubConfig()->values.erase("PrioCast.TriggerItemAutoGrant");
    LoadPrioCastConfig();

    // --- Test 1: Execute follows the core cast probe, without a module-side proc/health rule
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    press(h, player, "~20662|~12294");
    check("Execute cast when the core probe accepts it, regardless of module-side health policy", g_casts.size() == 1 && g_casts[0] == 20662);
    delete player.sel; player.sel = nullptr;

    // --- Test 2: the core probe rejects Execute, allowing the next row
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    g_probe[20662] = SPELL_FAILED_CASTER_AURASTATE;
    press(h, player, "~20662|[!aura(@target):13657,hp>35]~13655|~12294");
    check("Execute rejected by core probe -> Rend fallback", g_casts.size() == 1 && g_casts[0] == 13655);
    delete player.sel; player.sel = nullptr;

    // --- Test 3: debuff present -> rend skipped, fallback Mortal Strike
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true; player.sel->auras.insert(13657);
    g_probe[20662] = SPELL_FAILED_CASTER_AURASTATE;
    press(h, player, "~20662|[!aura(@target):13657,hp>35]~13655|~12294");
    check("Rend present -> MS cast", g_casts.size() == 1 && g_casts[0] == 12294);
    delete player.sel; player.sel = nullptr;

    // --- Test 4: low target health does not bypass or replace the core probe
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 15.0f; player.sel->hostile = true;
    press(h, player, "~20662|~12294");
    check("Execute cast when core probe succeeds at low target health", g_casts.size() == 1 && g_casts[0] == 20662);
    delete player.sel; player.sel = nullptr;

    // --- Test 5: negated aura check fails at low health when aura is absent
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 30.0f; player.sel->hostile = true;
    press(h, player, "[!aura(@target):13657,hp>35]~13655|~12294");
    check("hp<=35 -> rend skipped, MS cast", g_casts.size() == 1 && g_casts[0] == 12294);
    delete player.sel; player.sel = nullptr;

    // --- Test 6: Victory Rush blocked by core -> fallback (probe returns CASTER_AURASTATE)
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    g_probe[34428] = SPELL_FAILED_CASTER_AURASTATE;
    press(h, player, "~34428|~12294");
    check("VR probe fails -> fallback, no cast of 34428", g_casts.size() == 1 && g_casts[0] == 12294);
    check("probe failure sends NO error messages to client", g_msgs.empty());
    delete player.sel; player.sel = nullptr;

    // --- Test 7: Victory Rush castable (victorious aura active) -> casts
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    g_probe[34428] = SPELL_CAST_OK;
    press(h, player, "~34428|~12294");
    check("VR probe passes -> Victory Rush cast", g_casts.size() == 1 && g_casts[0] == 34428);
    delete player.sel; player.sel = nullptr;

    // --- Test 8/9: Overpower probe gate
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    g_probe[7384] = SPELL_FAILED_CASTER_AURASTATE;
    press(h, player, "[usable:#7384]~7384|~7384|~12294");
    check("overpower not procced -> fallback MS", g_casts.size() == 1 && g_casts[0] == 12294);
    g_probe[7384] = SPELL_CAST_OK;
    resetWorld();
    press(h, player, "[usable:#7384]~7384|~7384|~12294");
    check("overpower procced -> Overpower cast", g_casts.size() == 1 && g_casts[0] == 7384);
    delete player.sel; player.sel = nullptr;

    // --- Test 10: usable with unknown ref
    resetWorld(); resetPlayer(player);
    press(h, player, "[usable:#99999]~99999|~12294");
    check("usable unknown id -> skip -> fallback", g_casts.size() == 1 && g_casts[0] == 12294);

    // --- Test 11: self-cast spell probes and casts on SELF even with enemy selected
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    press(h, player, "[usable:#9999]~9999");
    check("self-cast spell probes on self", g_lastProbeTarget == &player);
    check("self-cast spell casts on self", g_lastCastTarget == &player);
    check("self-cast spell id cast", g_casts.size() == 1 && g_casts[0] == 9999);
    delete player.sel; player.sel = nullptr;

    // --- Test 12: enemy-cast spell probes on selected target
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    press(h, player, "[usable:#12294]~12294");
    check("enemy spell probes on selected target", g_lastProbeTarget == player.sel);
    check("enemy spell casts on selected target", g_lastCastTarget == player.sel);
    delete player.sel; player.sel = nullptr;

    // --- Test 13: untargeted AoE with no selection -> cast proceeds with empty targets
    resetWorld(); resetPlayer(player);
    player.sel = nullptr;
    press(h, player, "~12294");
    check("no target -> cast proceeds with empty targets", g_casts.size() == 1 && g_casts[0] == 12294 && g_lastCastTarget == nullptr);

    // --- Test 14: enemies within radius counted (8 yd), critters excluded
    auto setupEnemyWorld = [&]() {
        resetWorld(); resetPlayer(player); freeWorld();
        mkUnit(true, 1.0f, 1.0f); mkUnit(true, 3.0f, 0.0f); mkUnit(true, -2.0f, 2.0f); mkUnit(true, 0.0f, 7.9f);  // 4 in range
        mkUnit(true, 20.0f, 0.0f);                                                                               // out of range
        Unit* critter = mkUnit(true, 2.0f, 2.0f); critter->isCritter = true;                                     // excluded
    };
    setupEnemyWorld();
    press(h, player, "[enemies>=4]~5308");
    check("enemies>=4 passes with 4 in range", g_casts.size() == 1 && g_casts[0] == 5308);
    setupEnemyWorld();
    press(h, player, "[enemies>=5]~5308");
    check("enemies>=5 fails with 4 in range", g_casts.empty());
    // allies excludes self
    setupEnemyWorld(); freeWorld();
    mkUnit(false, 1.0f, 0.0f); mkUnit(false, -1.0f, 0.0f);
    press(h, player, "[allies>=2]~5308");
    check("allies>=2 passes (two friendly others)", g_casts.size() == 1 && g_casts[0] == 5308);
    setupEnemyWorld(); freeWorld();
    mkUnit(false, 1.0f, 0.0f); mkUnit(false, -1.0f, 0.0f);   // only 2 friendly others besides ourselves
    press(h, player, "[allies>=3]~5308");
    check("allies>=3 fails (self excluded)", g_casts.empty());

    // Front counts use the player's forward half-plane, within the supplied radius.
    resetWorld(); resetPlayer(player); freeWorld(); player.ori = 0.0f;
    mkUnit(true, 3.0f, 2.0f); mkUnit(true, 4.0f, -1.0f); mkUnit(true, -2.0f, 0.0f);
    press(h, player, "[enemiesinfront(8)>=2]~5308");
    check("enemiesinfront counts only hostiles in the forward half-plane", g_casts.size() == 1);
    resetWorld(); resetPlayer(player); freeWorld(); player.ori = 0.0f;
    mkUnit(false, 3.0f, 2.0f); mkUnit(false, -2.0f, 0.0f);
    press(h, player, "[alliesinfront(8)>=1]~5308");
    check("alliesinfront is the friendly counterpart", g_casts.size() == 1);

    // Named-player proximity and target override use a case-sensitive online player name.
    resetWorld(); resetPlayer(player); freeWorld();
    Player tank; tank.name = "Tank"; tank.hostile = false; tank.x = 20.0f; tank.y = 20.0f; tank.map = player.map;
    namedTank = &tank;
    mkUnit(true, 21.0f, 20.0f); mkUnit(true, 22.0f, 20.0f); mkUnit(true, 40.0f, 40.0f);
    press(h, player, "[enemies(8,@unit(Tank))>=2]~5308");
    check("enemies counts hostiles around a named player spec", g_casts.size() == 1);
    resetWorld(); resetPlayer(player); freeWorld();
    tank.x = 20.0f; tank.y = 20.0f; namedTank = &tank;
    mkUnit(true, 21.0f, 20.0f); mkUnit(true, 22.0f, 20.0f); mkUnit(false, 23.0f, 20.0f);
    press(h, player, "[allies(8,@unit(Tank))>=1]~5308");
    check("allies counts friendly units around the selected unit", g_casts.size() == 1);
    resetWorld(); resetPlayer(player); freeWorld();
    press(h, player, "[@unit(Testplayer)]~9999");
    check("@unit(PlayerName) resolves the player themself", g_lastCastTarget == &player);
    resetWorld(); resetPlayer(player); freeWorld();
    Unit* hostileAttackingTarget = mkUnit(true, 1.0f, 0.0f); hostileAttackingTarget->victim = &player;
    Unit* friendlyAttackingTarget = mkUnit(false, 2.0f, 0.0f); friendlyAttackingTarget->victim = hostileAttackingTarget;
    player.sel = hostileAttackingTarget;
    press(h, player, "[harmers(@self)>=1,helpers(@target)>=1]~5308");
    check("helpers and harmers count units relative to their specified subjects", g_casts.size() == 1);
    // GUID-based resolution supports NPCs, avoids duplicate-name ambiguity, and handles names with spaces in manual forms.
    resetWorld(); resetPlayer(player); freeWorld();
    Unit npcCentre; npcCentre.name = "Stormwind Guard"; npcCentre.hostile = false; npcCentre.x = 30.0f; npcCentre.y = 30.0f; npcCentre.map = player.map; npcCentre.guid.raw = 0xF13000000000ABCDULL;
    g_guidRegistry[npcCentre.guid.raw] = &npcCentre;
    mkUnit(true, 31.0f, 30.0f); mkUnit(true, 32.0f, 30.0f);
    press(h, player, "[enemies(8,@unitguid(0xF13000000000ABCD))>=2]~5308");
    check("enemies resolves an NPC centre by exact GUID", g_casts.size() == 1);
    auto prepareDistanceCentre = [&](float height)
    {
        resetWorld(); resetPlayer(player); freeWorld();
        npcCentre.name = "ExactName"; npcCentre.x = 30.0f; npcCentre.y = 30.0f; npcCentre.z = height; npcCentre.map = player.map; npcCentre.guid.raw = 0xF13000000000ABCDULL;
        g_guidRegistry[npcCentre.guid.raw] = &npcCentre;
        g_worldUnits.push_back(&npcCentre);
    };
    prepareDistanceCentre(0.0f);
    press(h, player, "[distance(@unitguid(F13000000000ABCD),@self)>40]~5308");
    check("distance compares selected specs", g_casts.size() == 1);
    { auto formatted = PrioCast::Conditions::ParseGroups("[distance(@unitguid(F13000000000ABCD),@self)>40]", {});
      check("distance formatter preserves both selected specs", formatted.size() == 1 && formatted[0].size() == 1
          && PrioCast::Conditions::FormatAtom(formatted[0][0]) == "distance(@unitguid(f13000000000abcd),@self)>40"); }
    prepareDistanceCentre(0.0f);
    press(h, player, "[distance(@unit(ExactName),@self)>40]~5308");
    check("distance resolves an exact named unit spec", g_casts.size() == 1);
    prepareDistanceCentre(0.0f);
    press(h, player, "[distance3d(@unitguid(F13000000000ABCD),@self)>40]~5308");
    check("distance3d parses and evaluates 3D distance", g_casts.size() == 1);
    prepareDistanceCentre(20.0f);
    press(h, player, "[distance3d(@unitguid(F13000000000ABCD),@self)>45]~12294|~5308");
    check("distance3d includes height", g_casts.size() == 1 && g_casts[0] == 12294);
    prepareDistanceCentre(20.0f);
    press(h, player, "[distance(@unitguid(F13000000000ABCD),@self)>45]~12294|~5308");
    check("distance remains horizontal while distance3d includes height", g_casts.size() == 1 && g_casts[0] == 5308);
    prepareDistanceCentre(0.0f);
    mkUnit(true, 31.0f, 30.0f); mkUnit(true, 32.0f, 30.0f);
    press(h, player, "[enemies(8,@unitguid(F13000000000ABCD))>=2]~5308");
    check("enemies accepts a selected-unit spec centre", g_casts.size() == 1);
    resetWorld(); resetPlayer(player); freeWorld();
    Unit spacedNpc; spacedNpc.name = "Stormwind Guard"; spacedNpc.hostile = false; spacedNpc.x = 30.0f; spacedNpc.y = 30.0f; spacedNpc.map = player.map; spacedNpc.guid.raw = 0xF13000000000ABCEULL;
    g_worldUnits.push_back(&spacedNpc); g_guidRegistry[spacedNpc.guid.raw] = &spacedNpc;
    mkUnit(true, 31.0f, 30.0f);
    press(h, player, R"([enemies(8,@unit("Stormwind Guard"))>=1]~5308)");
    check("quoted NPC names with spaces parse in named-unit conditions", g_casts.size() == 1);
    resetWorld(); resetPlayer(player); freeWorld();
    Unit duplicateA; duplicateA.name = "Guard Captain"; duplicateA.x = 20.0f; duplicateA.y = 20.0f; duplicateA.guid.raw = 0xF13000000000ABCFULL;
    Unit duplicateB; duplicateB.name = "Guard Captain"; duplicateB.x = 25.0f; duplicateB.y = 25.0f; duplicateB.guid.raw = 0xF13000000000ABD0ULL;
    g_worldUnits.push_back(&duplicateA); g_worldUnits.push_back(&duplicateB);
    press(h, player, R"([enemies(8,@unit("Guard Captain"))<2]~12294|~5308)");
    check("ambiguous named NPC condition fails closed rather than treating count as zero", g_casts.size() == 1 && g_casts[0] == 5308);
    g_worldUnits.clear(); g_guidRegistry.clear();
    resetWorld(); resetPlayer(player); freeWorld();
    npcCentre.x = 30.0f; npcCentre.y = 30.0f; g_guidRegistry[npcCentre.guid.raw] = &npcCentre;
    press(h, player, "[@unitguid(0xF13000000000ABCD)]~9999");
    check("@unitguid exact target resolves NPC GUIDs", g_lastCastTarget == &npcCentre);
    // Resolve @unit(Tank) and prove the explicit cast target is the named player.
    resetWorld(); resetPlayer(player); freeWorld(); tank.x = 20.0f; tank.y = 20.0f; namedTank = &tank;
    press(h, player, "[@unit(Tank)]~9999");
    check("@unit(Name) resolves the named player as an explicit target", g_lastCastTarget == &tank);
    // Friendly count variants include target-centred counts and helpers.
    resetWorld(); resetPlayer(player); freeWorld();
    player.sel = mkUnit(true, 20.0f, 20.0f); mkUnit(false, 21.0f, 20.0f);
    press(h, player, "[allies(8,@target)>=1]~5308");
    check("allies counts friendly units around the selected target", g_casts.size() == 1);
    resetWorld(); resetPlayer(player); freeWorld();
    Unit* allyAttackingMe = mkUnit(false, 1.0f, 0.0f); allyAttackingMe->victim = &player;
    press(h, player, "[helpers(@self)>=1]~5308");
    check("helpers count friendly units targeting the selected unit", g_casts.size() == 1);

    // Player units select targets even outside combat; helpers/harmers must
    // not rely exclusively on GetVictim() for player attackers.
    resetWorld(); resetPlayer(player); freeWorld();
    Unit* helperTarget = mkUnit(true, 2.0f, 0.0f);
    Player allyAttacker; allyAttacker.x = 1.0f; allyAttacker.y = 0.0f; allyAttacker.map = player.map;
    allyAttacker.sel = helperTarget;
    g_worldUnits.push_back(&allyAttacker);
    player.sel = helperTarget;
    press(h, player, "[helpers(@target)>=1]~12294|~5308");
    check("helpers count a friendly player selecting the target outside combat", g_casts.size() == 1 && g_casts[0] == 12294);
    g_worldUnits.remove(&allyAttacker); // stack-owned player is not freed by freeWorld()

    resetWorld(); resetPlayer(player); freeWorld();
    Player hostileAttacker; hostileAttacker.hostile = true; hostileAttacker.x = 1.0f; hostileAttacker.y = 0.0f; hostileAttacker.map = player.map;
    hostileAttacker.sel = &player;
    g_worldUnits.push_back(&hostileAttacker);
    press(h, player, "[harmers(@self)>=1]~12294|~5308");
    check("harmers count a hostile player selecting the player outside combat", g_casts.size() == 1 && g_casts[0] == 12294);
    g_worldUnits.remove(&hostileAttacker); // stack-owned player is not freed by freeWorld()
    namedTank = nullptr;
    freeWorld();

    // --- Test 15: distance condition
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hostile = true; player.sel->hpPct = 80.0f; player.sel->x = 30.0f;
    press(h, player, "[distance>25]~12294|~5308");
    check("distance>25 passes for 30yd target", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->x = 5.0f;
    press(h, player, "[distance>25]~12294|~5308");
    check("distance>25 fails for 5yd target", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr;

    // --- Test 16: negation works (nocombat / noexists)
    resetWorld(); resetPlayer(player);
    player.inCombat = false;
    press(h, player, "[!combat]~12294");
    check("nocombat when out of combat", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player);
    player.inCombat = true;
    press(h, player, "[!combat]~12294|~5308");
    check("combat blocks [!combat], next passes", g_casts.size() == 1 && g_casts[0] == 5308);

    // --- Test 17: malformed entries are skipped gracefully
    resetWorld(); resetPlayer(player);
    press(h, player, "garbage|~abc|~5308");
    check("malformed skipped, last valid passes", g_casts.size() == 1 && g_casts[0] == 5308);

    // --- Test 18: power and powerpct conditions
    resetWorld(); resetPlayer(player);
    player.power = 100;   // 10 rage
    press(h, player, "[power>20]~12294|~5308");
    check("power too low -> skip", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld(); resetPlayer(player);
    player.power = 800;   // 80 rage
    press(h, player, "[powerpct>70]~12294|~5308");
    check("powerpct high -> MS", g_casts.size() == 1 && g_casts[0] == 12294);

    // --- Test 19: stance alias + numeric
    resetWorld(); resetPlayer(player);
    player.auras = {2457}; // battle stance
    press(h, player, "[stance:1]~12294|~5308");
    check("stance:1 (battle) passes", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player);
    player.auras = {2458};
    press(h, player, "[stance:battle]~12294|~5308");
    check("stance:battle fails in berserker", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[stance:berserker]~12294|~5308");
    check("stance:berserker passes", g_casts.size() == 1 && g_casts[0] == 12294);

    // --- Test 20: debug level setter remains for the addon Log UI; status query is removed.
    resetWorld(); resetPlayer(player);
    press(h, player, "~12294");
    check("unconditional entry casts", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    SendTaggedPCCommand(cmd, &h, "debug on");
    check("debug on -> verbose (back-compat)", g_msgs.size() == 1 && g_msgs[0].find("debug: verbose") != std::string::npos);
    resetWorld();
    SendTaggedPCCommand(cmd, &h, "debug casts");
    check("debug casts returns only the effective level", g_msgs.size() == 1
        && g_msgs[0].find("debug: casts") != std::string::npos
        && g_msgs[0].find("max-entries") == std::string::npos
        && g_msgs[0].find("max-log-level") == std::string::npos);
    resetWorld();
    SendTaggedPCCommand(cmd, &h, "debug off");
    check("debug off -> off", g_msgs.size() == 1 && g_msgs[0].find("debug: off") != std::string::npos);
    resetWorld();
    SendTaggedPCCommand(cmd, &h, "debug");
    check("bare debug status query is removed", g_msgs.size() == 1 && g_msgs[0].find("unknown") != std::string::npos);
    resetWorld();
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    SendTaggedPCCommand(cmd, &h, "debug off");
    check("debug verbose then off setters both handled", g_msgs.size() == 2);

    SendTaggedPCCommand(cmd, &h, "debug errors");
    resetWorld(); resetPlayer(player);
    press(h, player, "[dead]~5308");
    check("errors mode does not print condition-failed rows", g_msgs.empty());
    resetWorld(); resetPlayer(player); g_probe[12294] = SPELL_FAILED_CASTER_AURASTATE;
    press(h, player, "[dead]~5308|~12294");
    check("errors mode reports only a candidate rejected by the server, not failed conditions or successful casts",
        g_msgs.size() == 1 && g_msgs[0].find("not castable right now") != std::string::npos
        && g_msgs[0].find("conditions not met") == std::string::npos && g_msgs[0].find("PASS -> casting") == std::string::npos);
    SendTaggedPCCommand(cmd, &h, "debug off");
    resetWorld(); resetPlayer(player);

    resetWorld(); resetPlayer(player);
    SendTaggedPCCommand(cmd, &h, "condition combat");
    check(".pc condition refuses non-GM callers", g_msgs.size() == 1 && g_msgs[0].find("gm required") != std::string::npos);
    ses.securityLevel = SEC_GAMEMASTER;
    resetWorld(); resetPlayer(player); freeWorld();
    Unit* debugPet = mkUnit(false, 3.0f, 4.0f); player.pet = debugPet;
    SendTaggedPCCommand(cmd, &h, "condition distance(@pet,@self)");
    check("GM .pc condition reports raw 2D distance for a bare measurement", g_msgs.size() == 1
        && g_msgs[0].find("Condition(distance(@pet,@self)): 5.0 yards (2D)") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition distance(@pet,@self)>6");
    check("GM .pc condition evaluates comparator conditions without casting", g_msgs.size() == 1
        && g_msgs[0].find("Condition(distance(@pet,@self)>6): false") != std::string::npos && g_casts.empty());
    ses.securityLevel = SEC_ADMINISTRATOR;
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition hp<50");
    check("admin is also allowed to run the individual condition test", g_msgs.size() == 1
        && g_msgs[0].find("Condition(hp<50): false") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition power");
    check("bare numeric resource query returns current rage rather than false", g_msgs.size() == 1
        && g_msgs[0].find("Condition(power): 50") != std::string::npos);
    Unit* debugPowerTarget = mkUnit(false, 0.0f, 0.0f);
    debugPowerTarget->name = "Training Dummy";
    debugPowerTarget->powerType = POWER_MANA; debugPowerTarget->power = 37; player.sel = debugPowerTarget;
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition @target");
    check("bare unit-spec diagnostic returns the resolved unit name", g_msgs.size() == 1
        && g_msgs[0].find("Condition(@target): Training Dummy") != std::string::npos);
    debugPowerTarget->victim = &player;
    player.victim = nullptr; // player's selected target must be used even without a combat victim
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition @targettarget");
    check("Debug resolves @targettarget on the server when the selected target targets the player", g_msgs.size() == 1
        && g_msgs[0].find("Condition(@targettarget): Testplayer") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition @targettargettarget");
    check("Debug resolves @targettargettarget on the server through the player's target", g_msgs.size() == 1
        && g_msgs[0].find("Condition(@targettargettarget): Training Dummy") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition exists(@targettarget)");
    check("Debug evaluates targettarget conditions against the server-resolved player", g_msgs.size() == 1
        && g_msgs[0].find("Condition(exists(@targettarget)): true") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition exists(@targettargettarget)");
    check("Debug evaluates targettargettarget conditions against the server-resolved unit", g_msgs.size() == 1
        && g_msgs[0].find("Condition(exists(@targettargettarget)): true") != std::string::npos);
    player.victim = nullptr;
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition power(@target)");
    check("bare numeric power query accepts an optional selected unit", g_msgs.size() == 1
        && g_msgs[0].find("Condition(power(@target)): 37") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition power(@target)>36");
    check("numeric power comparison accepts the same optional unit", g_msgs.size() == 1
        && g_msgs[0].find("Condition(power(@target)>36): true") != std::string::npos);
    debugPowerTarget->auras.erase(13655);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition auratime(@target):Rend<2");
    check("debug treats a missing named aura as zero seconds for a less-than threshold", g_msgs.size() == 1
        && g_msgs[0].find("Condition(auratime(@target):Rend<2): true") != std::string::npos);
    debugPowerTarget->auras.insert(13655);
    debugPowerTarget->auraDurations[13655] = 3000;
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition auratime(@target):Rend<2");
    check("debug resolves named auras and compares their remaining duration", g_msgs.size() == 1
        && g_msgs[0].find("Condition(auratime(@target):Rend<2): false") != std::string::npos);
    debugPowerTarget->auras.erase(13655);
    player.auras.insert(2457);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition stance:1");
    check("debug detects Battle Stance directly", g_msgs.size() == 1
        && g_msgs[0].find("Condition(stance:1): true") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition [stance:1][mounted]");
    check("debug evaluates OR groups with a true first condition", g_msgs.size() == 1
        && g_msgs[0].find("Condition([stance:1][mounted]): true") != std::string::npos);
    debugPowerTarget->auras.erase(2457);
    player.sel = nullptr;
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition @target");
    check("bare unavailable unit-spec diagnostic names the queried spec", g_msgs.size() == 1
        && g_msgs[0].find("Condition(@target): (@target unavailable)") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition exists(@target)");
    check("unit-relative diagnostic reports the missing input spec", g_msgs.size() == 1
        && g_msgs[0].find("Condition(exists(@target)): (@target unavailable)") != std::string::npos);
    mkUnit(true, 2.0f, 0.0f);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition enemies(8,@self)");
    check("bare enemy-count query returns a value with an optional centre unit", g_msgs.size() == 1
        && g_msgs[0].find("Condition(enemies(8,@self)): 1") != std::string::npos);
    player.items[117] = 3;
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition item:#117");
    check("bare item debug query returns actual inventory count", g_msgs.size() == 1
        && g_msgs[0].find("Condition(item:#117): 3") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition item:#117>2");
    check("debug item greater-than uses actual count", g_msgs.size() == 1
        && g_msgs[0].find("Condition(item:#117>2): true") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition item:#117==2");
    check("debug item equality rejects a mismatched count", g_msgs.size() == 1
        && g_msgs[0].find("Condition(item:#117==2): false") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition item:#117=3");
    check("debug item single-equals means exact equality", g_msgs.size() == 1
        && g_msgs[0].find("Condition(item:#117=3): true") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "condition power;item:#117;enemies(8,@self)");
    check("one condition request independently evaluates and returns every semicolon-separated check",
        g_msgs.size() == 3
        && g_msgs[0].find("Condition(power): 50") != std::string::npos
        && g_msgs[1].find("Condition(item:#117): 3") != std::string::npos
        && g_msgs[2].find("Condition(enemies(8,@self)): 1") != std::string::npos);
    ses.securityLevel = SEC_PLAYER;

    resetWorld();
    SendTaggedPCCommand(cmd, &h, "help");
    check("chat help command is removed", g_msgs.size() == 1 && g_msgs[0].find("unknown") != std::string::npos);

    // --- Test 20b: verbose trace explains conditions; casts mode is silent but for the cast
    // verbose: per-atom PASS/FAIL lines + entry labels with spell names
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    resetWorld(); resetPlayer(player);
    press(h, player, "[dead]~5308|~12294");
    bool sawEntry1Fail = false, sawAtomTrace = false, sawEntry2Cast = false, sawName = false;
    for (auto& m : g_msgs) {
        if (m.find("entry 1 (Overpower #5308)") != std::string::npos) sawEntry1Fail = true;
        if (m.find("->  FAIL") != std::string::npos) sawAtomTrace = true;
        if (m.find("PASS -> casting Mortal Strike #12294") != std::string::npos) sawEntry2Cast = true;
        if (m.find("Mortal Strike") != std::string::npos) sawName = true;
    }
    check("verbose: failing atom printed with PASS/FAIL", sawAtomTrace);
    check("verbose: entry header carries spell name + id", sawEntry1Fail);
    check("verbose: cast line carries spell name + id", sawEntry2Cast);
    check("verbose: spell names appear in output", sawName);

    // rows mode reports each row's result/reason but omits per-condition PASS/FAIL.
    stubConfig()->values["PrioCast.MaxClientLogLevel"] = "rows";
    LoadPrioCastConfig();
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    check("ordinary client is capped at the configured rows log level",
        !g_msgs.empty() && g_msgs.back().find("debug: rows") != std::string::npos
        && g_msgs.back().find("capped by server") != std::string::npos);
    resetWorld(); resetPlayer(player);
    press(h, player, "[dead]~5308|~12294");
    bool rowsSawReason = false, rowsSawAtom = false;
    for (auto const& m : g_msgs) {
        if (m.find("entry 1 (Overpower #5308): conditions not met") != std::string::npos) rowsSawReason = true;
        if (m.find("->  FAIL") != std::string::npos) rowsSawAtom = true;
    }
    check("rows mode includes per-row reasons but no individual condition results", rowsSawReason && !rowsSawAtom);

    // GMs retain access beyond the configured client cap.
    stubConfig()->values["PrioCast.MaxClientLogLevel"] = "off";
    LoadPrioCastConfig();
    ses.securityLevel = SEC_GAMEMASTER;
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    check("GM may select verbose even when the client cap is off",
        !g_msgs.empty() && g_msgs.back().find("debug: verbose") != std::string::npos
        && g_msgs.back().find("capped by server") == std::string::npos);
    player.GetSession()->securityLevel = SEC_GAMEMASTER;
    resetWorld(); resetPlayer(player);
    press(h, player, "[dead]~5308|~12294");
    check("GM verbose mode emits atom traces despite the client cap",
        std::any_of(g_msgs.begin(), g_msgs.end(), [](std::string const& m) { return m.find("->  FAIL") != std::string::npos; }));
    ses.securityLevel = SEC_PLAYER;
    player.GetSession()->securityLevel = SEC_PLAYER;
    check("existing client verbosity is clipped after the server cap is lowered", DebugLevel(&player) == DEBUG_LEVEL_OFF);
    stubConfig()->values["PrioCast.MaxClientLogLevel"] = "bogus";
    LoadPrioCastConfig();
    check("invalid max client log config falls back safely to errors", g_maxClientDebugLevel.load() == DEBUG_LEVEL_ERRORS);
    stubConfig()->values["PrioCast.MaxClientLogLevel"] = "verbose";
    LoadPrioCastConfig();

    // casts-only: exactly one line, the successful cast, nothing else
    SendTaggedPCCommand(cmd, &h, "debug casts");
    resetWorld(); resetPlayer(player);
    press(h, player, "[dead]~5308|~12294");
    check("casts-only: exactly one message printed", g_msgs.size() == 1);
    check("casts-only: it is the cast line with spell name",
          g_msgs.size() == 1 && g_msgs[0].find("PASS -> casting Mortal Strike #12294") != std::string::npos);
    check("casts-only: no atom trace leaks", g_msgs.size() == 1 && g_msgs[0].find("FAIL") == std::string::npos);

    // debug off: nothing at all, but the cast still happens
    SendTaggedPCCommand(cmd, &h, "debug off");
    resetWorld(); resetPlayer(player);
    press(h, player, "[dead]~5308|~12294");
    check("debug off: no messages, cast still happens", g_msgs.empty() && g_casts.size() == 1 && g_casts[0] == 12294);

    // --- Test 21: an aura can be restricted to a selected caster
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    player.sel->auras.insert(13657);
    player.sel->auraCasters[13657] = 42;   // us (player guid counter)
    press(h, player, "[aura(@target,@self):13657]~12294|~5308");
    check("aura check passes when the selected caster applied it", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->auraCasters[13657] = 999;
    press(h, player, "[aura:#13657]~12294|~5308");
    check("aura without specs defaults to target and matches applications from any caster", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->auraCasters[13657] = 999;  // someone else applied it
    press(h, player, "[aura(@target,@self):13657]~12294|~5308");
    check("aura check fails when a different caster applied it", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.sel->auras.clear(); player.sel->auraCasters.clear();
    press(h, player, "[!aura(@target):13657]~13655|~12294");
    check("negated aura passes when absent", g_casts.size() == 1 && g_casts[0] == 13655);
    delete player.sel; player.sel = nullptr;

    // --- Test 22: two bracket groups are OR'd
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 50.0f; player.sel->hostile = true; player.auras = {29725};
    press(h, player, "[hp<10][aura(@self):#29725]~5308");
    check("group OR: applies with only second group true", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr;

    // --- Test 23: [ready] respects cooldowns
    resetWorld(); resetPlayer(player);
    player.onCd.insert(7384);
    press(h, player, "[ready:7384]~7384|~12294");
    check("on cooldown -> ready fails -> fallback", g_casts.size() == 1 && g_casts[0] == 12294);

    // --- Test 24: behind / infront (target facing away = behind)
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hostile = true;
    player.sel->x = 1.0f; player.sel->y = 0.0f; player.sel->ori = 0.0f;   // faces +x => facing away from player at origin
    press(h, player, "[behind]~12294|~5308");
    check("behind detected when target faces away", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->ori = 3.14159f;                                            // faces -x => toward the player
    press(h, player, "[behind]~12294|~5308");
    check("not behind when target faces us", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr;

    // --- Test 25: negated player-cast aura check
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    player.sel->auras.insert(13657); player.sel->auraCasters[13657] = 42;
    press(h, player, "[!aura(@target,@self):13657]~12294|~5308");
    check("negated caster-specific aura fails when present", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.sel->auras.clear(); player.sel->auraCasters.clear();
    press(h, player, "[!aura(@target,@self):13657]~12294|~5308");
    check("negated caster-specific aura passes when absent", g_casts.size() == 1 && g_casts[0] == 12294);
    delete player.sel; player.sel = nullptr;

    // --- Test 26: custom radius syntax enemies(15)>3 / allies(15)>=2
    auto setupFifteen = [&]() {
        resetWorld(); resetPlayer(player); freeWorld();
        mkUnit(true, 12.0f, 0.0f); mkUnit(true, 13.0f, 1.0f); mkUnit(true, 14.0f, -1.0f); mkUnit(true, 9.0f, 3.0f); // 4 within 15, none within 8
    };
    setupFifteen();
    press(h, player, "[enemies(15)>3]~12294|~5308");
    check("enemies(15)>3 counts 4 within 15 yd", g_casts.size() == 1 && g_casts[0] == 12294);
    setupFifteen();
    press(h, player, "[enemies>3]~12294|~5308");
    check("default range (8 yd) sees none of them", g_casts.size() == 1 && g_casts[0] == 5308);
    setupFifteen();
    press(h, player, "[enemies(15)>=4]~12294|~5308");
    check("enemies(15)>=4 passes with exactly 4", g_casts.size() == 1 && g_casts[0] == 12294);
    setupFifteen();
    press(h, player, "[enemies(0)>3]~12294|~5308");
    check("enemies(0)>3 invalid radius -> skip -> fallback", g_casts.size() == 1 && g_casts[0] == 5308);
    setupFifteen();
    press(h, player, "[enemies(abc)>3]~12294|~5308");
    check("enemies(abc)>3 invalid radius -> skip -> fallback", g_casts.size() == 1 && g_casts[0] == 5308);
    setupFifteen(); freeWorld();
    mkUnit(false, 9.5f, 0.0f); mkUnit(false, 12.0f, 2.0f);  // 2 friends, outside 8, inside 15
    press(h, player, "[allies(15)>=2]~12294|~5308");
    check("allies(15)>=2 passes with 2 friendly in 15 yd", g_casts.size() == 1 && g_casts[0] == 12294);
    setupFifteen(); freeWorld();
    press(h, player, "[allies>=2]~12294|~5308");
    check("allies (default 10 yd) sees nobody here -> fallback", g_casts.size() == 1 && g_casts[0] == 5308);
    freeWorld();

    // --- Test 27: unparseable condition string is SAFE (not unconditional)
    resetWorld(); resetPlayer(player);
    press(h, player, "[garbage]~12294|~5308");
    check("[garbage] skips entry instead of casting unconditionally", g_casts.size() == 1 && g_casts[0] == 5308);

    // --- Test 28: stack comparisons on aura conditions (e.g. Sunder Armor)
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 80.0f; player.sel->hostile = true;
    player.sel->auras.insert(11597);          // Sunder Armor
    player.sel->auraStacks[11597] = 3;        // 3 stacks on target, mixed casters
    player.sel->auraCasters[11597] = 999;     // not ours
    player.sel->myAuraStacks[11597] = 1;
    press(h, player, "[aura(@target):#11597>=3]~12294|~5308");
    check("aura(@target):#11597>=3 passes with 3 stacks", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[aura(@target):#11597>=4]~12294|~5308");
    check("aura(@target):#11597>=4 fails with 3 stacks", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[aura(@target,@self):#11597]~12294|~5308");
    check("caster-specific aura fails for another caster", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.sel->auraCasters[11597] = 42;      // now the debuff is ours
    player.sel->myAuraStacks[11597] = 5;
    press(h, player, "[aura(@target,@self):#11597>=4]~12294|~5308");
    check("aura(@target,@self):#11597>=4 passes with our 5 stacks", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[aura(@target,@self):#11597>=6]~12294|~5308");
    check("aura(@target,@self):#11597>=6 fails with 5 stacks", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[!aura(@target,@self):#11597>=6]~12294|~5308");
    check("!aura(@target,@self):#11597>=6 negation passes", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[!aura(@target,@self):#11597>=4]~12294|~5308");
    check("!aura(@target,@self):#11597>=4 negation fails at 5 stacks", g_casts.size() == 1 && g_casts[0] == 5308);
    // buff stacks on ourselves
    resetWorld();
    player.auras.insert(51210); player.auraStacks[51210] = 2;   // dummy stacking buff id
    press(h, player, "[aura(@self):#51210>=2]~12294|~5308");
    check("aura(@self):#51210>=2 passes with 2 stacks on self", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[aura(@self):#51210>=3]~12294|~5308");
    check("aura(@self):#51210>=3 fails with 2 stacks", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[aura(@self):#51210]~12294|~5308");
    check("bare aura stays a boolean check (at least one application)", g_casts.size() == 1 && g_casts[0] == 12294);
    // Name-based aura refs are spell names and must retain internal spaces during parsing.
    resetWorld(); resetPlayer(player);
    player.auras.insert(17941); player.auraStacks[17941] = 1; player.auraDurations[17941] = 7000;
    check("aura(@self):Shadow Trance resolves the named multi-word aura", EvaluateConditionForDebug(&player, "aura(@self):Shadow Trance>0") == "true");
    check("auratime(@self):Shadow Trance resolves a multi-word name and duration", EvaluateConditionForDebug(&player, "auratime(@self):Shadow Trance>5") == "true");
    press(h, player, "[aura(@self):Shadow Trance]~12294");
    check("rotation conditions match Shadow Trance by name as well as numeric ID", g_casts.size() == 1 && g_casts[0] == 12294);
    // Aura time-left accepts an optional caster unit spec and compares seconds.
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hostile = true;
    player.sel->auras.insert(11597); player.sel->auraCasters[11597] = 42; player.sel->auraDurations[11597] = 5000;
    press(h, player, "[auratime(@target):#11597>4]~12294|~5308");
    check("auratime defaults to any caster and compares remaining seconds", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[auratime(@target,@self):#11597>4]~12294|~5308");
    check("auratime can restrict the aura to a selected caster", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[auratime(@target,@pet):#11597>4]~12294|~5308");
    check("auratime with a different caster does not match", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr;

    // --- Test C1: conf PrioCast.DisabledConditions rejects those atoms (fail closed)
    auto resetAll = [&]() { resetWorld(); resetPlayer(player); };
    resetAll();
    player.sel = new Unit(); player.sel->hostile = true; player.sel->hpPct = 80.0f;
    player.comboTarget = player.sel; player.comboPoints = 5;
    stubConfig()->values["PrioCast.DisabledConditions"] = "cp";
    LoadPrioCastConfig();
    g_msgs.clear();
    PrioCastCommand disabledConditionDebug;
    ses.securityLevel = SEC_GAMEMASTER;
    SendTaggedPCCommand(disabledConditionDebug, &h, "condition cp>=4");
    check("Debug evaluates a server-disabled condition but labels it unavailable to rotations", g_msgs.size() == 1
        && g_msgs[0].find("Condition(cp>=4): true (disabled for rotation)") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(disabledConditionDebug, &h, "condition cp");
    check("bare numeric diagnostics also label disabled fields for rotation use", g_msgs.size() == 1
        && g_msgs[0].find("Condition(cp): 5 (disabled for rotation)") != std::string::npos);
    Unit* disabledPet = mkUnit(false, 0.0f, 0.0f);
    disabledPet->name = "Disabled Pet";
    player.pet = disabledPet;
    stubConfig()->values["PrioCast.DisabledTargets"] = "pet";
    LoadPrioCastConfig();
    g_msgs.clear();
    SendTaggedPCCommand(disabledConditionDebug, &h, "condition @pet");
    check("Debug labels a disabled target selector while still resolving it server-side", g_msgs.size() == 1
        && g_msgs[0].find("Condition(@pet): Disabled Pet (disabled for rotation)") != std::string::npos);
    stubConfig()->values.erase("PrioCast.DisabledTargets");
    stubConfig()->values["PrioCast.DisabledConditions"] = "spec";
    LoadPrioCastConfig();
    g_msgs.clear();
    SendTaggedPCCommand(disabledConditionDebug, &h, "condition @pet");
    check("Debug labels a globally disabled spec while still resolving it server-side", g_msgs.size() == 1
        && g_msgs[0].find("Condition(@pet): Disabled Pet (disabled for rotation)") != std::string::npos);
    stubConfig()->values["PrioCast.DisabledConditions"] = "cp";
    LoadPrioCastConfig();
    ses.securityLevel = SEC_PLAYER;
    press(h, player, "[cp>=4]~12294|~5308");
    check("disabled cp -> entry skipped, fallback cast", g_casts.size() == 1 && g_casts[0] == 5308);
    resetAll(); player.sel = new Unit(); player.sel->hostile = true; player.sel->hpPct = 80.0f;
    player.comboTarget = player.sel; player.comboPoints = 5;
    press(h, player, "[cp>=4,hp>1]~12294|~5308");
    check("one disabled atom drops the complete server row even when its other checks pass", g_casts.size() == 1 && g_casts[0] == 5308);
    resetAll();
    stubConfig()->values["PrioCast.DisabledConditions"] = "banana";   // unknown configuration name is ignored
    LoadPrioCastConfig();
    press(h, player, "~12294|~5308");
    check("legacy  is ignored; castability is always enforced by the server", g_casts.size() == 1 && g_casts[0] == 12294);
    resetAll();
    press(h, player, "[hp(@self)<=100]~12294|~5308");
    check("unknown disabled name 'banana' ignored; other conditions unaffected", g_casts.size() == 1 && g_casts[0] == 12294);
    resetAll();
    stubConfig()->values.erase("PrioCast.DisabledConditions");
    LoadPrioCastConfig();
    player.sel = nullptr; delete player.sel; player.sel = new Unit(); player.sel->hostile = true; player.sel->hpPct = 80.0f;
    player.comboTarget = player.sel; player.comboPoints = 5;
    press(h, player, "[cp>=4]~12294|~5308");
    check("disabled list cleared -> cp works again", g_casts.size() == 1 && g_casts[0] == 12294);
    delete player.sel; player.sel = nullptr;

    // --- Test C2: disabling 'spec' blocks all [@...] overrides
    resetAll(); freeWorld();
    Unit* petU2 = mkUnit(false, 0.0f, 0.0f); player.pet = petU2;
    stubConfig()->values["PrioCast.DisabledConditions"] = "spec";
    LoadPrioCastConfig();
    press(h, player, "[@pet]~12294|~5308");
    check("disabled spec -> [@pet] entry skipped (fail closed)", g_casts.size() == 1 && g_casts[0] == 5308);
    resetAll();
    petU2 = mkUnit(false, 0.0f, 0.0f); player.pet = petU2;
    stubConfig()->values.erase("PrioCast.DisabledConditions");
    LoadPrioCastConfig();
    press(h, player, "[@pet]~12294|~5308");
    check("spec re-enabled -> [@pet] casts on pet", g_casts.size() == 1 && g_casts[0] == 12294 && g_lastCastTarget == petU2);
    resetAll(); freeWorld();
    Unit* targetDisabledPet = mkUnit(false, 0.0f, 0.0f); player.pet = targetDisabledPet;
    stubConfig()->values["PrioCast.DisabledTargets"] = "pet";
    LoadPrioCastConfig();
    press(h, player, "[@pet]~12294|~5308");
    check("individual disabled target spec drops the entire row", g_casts.size() == 1 && g_casts[0] == 5308);
    resetAll(); freeWorld();
    Unit* unitDistancePet = mkUnit(false, 0.0f, 0.0f); player.pet = unitDistancePet;
    stubConfig()->values["PrioCast.DisabledTargets"] = "pet";
    LoadPrioCastConfig();
    press(h, player, "[distance(@pet,@self)<10]~12294|~5308");
    check("disabled @spec inside distance makes the complete row inactive", g_casts.size() == 1 && g_casts[0] == 5308);
    resetAll();
    stubConfig()->values["PrioCast.DisabledTargets"] = "unit";
    LoadPrioCastConfig();
    press(h, player, "[@unit(ExactName)]~12294|~5308");
    check("disabling unit spec rejects all named unit targets, not individual names", g_casts.size() == 1 && g_casts[0] == 5308);
    stubConfig()->values["PrioCast.DisabledTargets"] = "unit(ExactName),unitguid(0123ABCD)";
    LoadPrioCastConfig();
    check("named units and GUIDs are not accepted as target-disable config values", GetDisabledTargetNames() == "none");
    stubConfig()->values.erase("PrioCast.DisabledTargets"); LoadPrioCastConfig();
    freeWorld();

    // --- Test C3: master switch PrioCast.Enabled=false refuses everything
    resetAll();
    stubConfig()->values["PrioCast.Enabled"] = "0";
    LoadPrioCastConfig();
    press(h, player, "~12294");   // unconditional, normally always casts
    check("disabled module -> NOTHING casts", g_casts.empty());
    check("disabled module -> completely inert (no casts, no output)", g_casts.empty() && g_msgs.empty());
    resetAll();
    stubConfig()->values.erase("PrioCast.Enabled");
    LoadPrioCastConfig();
    press(h, player, "~12294");
    check("re-enabled -> unconditional cast works again", g_casts.size() == 1 && g_casts[0] == 12294);

    // --- Test 29: named-spell dispel checks use the spell's dispel mask and target rules
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hostile = false;
    player.sel->dispellableAuras = { { false, false, DISPEL_DISEASE, 1, 1 } };
    press(h, player, "[candispel(@target):Abolish Disease]~12294|~5308");
    check("candispel checks the explicitly named spell instead of the rotation row spell", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->dispellableAuras = { { false, false, DISPEL_MAGIC, 1, 1 } };
    press(h, player, "[candispel(@target):#2893]~12294|~5308");
    check("candispel accepts a spell ID and rejects an aura outside that spell's dispel mask", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.sel->hostile = true;
    player.sel->dispellableAuras = { { false, true, DISPEL_MAGIC, 1, 1 } };
    press(h, player, "[candispel(@target):Purge]~12294|~5308");
    check("Purge checks a hostile target's positive Magic aura", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->hostile = false;
    player.sel->dispellableAuras = { { false, false, DISPEL_MAGIC, 1, 1 } };
    press(h, player, "[candispel(@target):Purge]~12294|~5308");
    check("Purge rejects a friendly target even when a Magic aura is present", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.sel->dispellableAuras = { { false, false, DISPEL_MAGIC, 1, 1 } };
    press(h, player, "[candispel(@target):Dispel Magic]~12294|~5308");
    check("Dispel Magic accepts a friendly target with a dispellable harmful Magic aura", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->hostile = true;
    player.sel->dispellableAuras = { { false, true, DISPEL_MAGIC, 1, 1 } };
    press(h, player, "[candispel(@target):Dispel Magic]~12294|~5308");
    check("Dispel Magic accepts an enemy target with a dispellable positive Magic aura", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->hostile = false;
    player.sel->dispellableAuras = { { false, false, DISPEL_MAGIC, 1, 1 } };
    press(h, player, "[candispel(@target):Cleanse]~12294|~5308");
    check("Cleanse detects its Magic dispel effect", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->dispellableAuras = { { false, false, DISPEL_DISEASE, 1, 1 } };
    press(h, player, "[candispel(@target):Cleanse]~12294|~5308");
    check("Cleanse detects its Disease dispel effect", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->dispellableAuras = { { false, false, DISPEL_POISON, 1, 1 } };
    press(h, player, "[candispel(@target):Cleanse]~12294|~5308");
    check("Cleanse detects its Poison dispel effect", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->dispellableAuras = { { false, false, DISPEL_CURSE, 1, 1 } };
    press(h, player, "[candispel(@target):Cleanse]~12294|~5308");
    check("Cleanse does not claim to dispel Curse", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr;
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hostile = true;
    Unit* petTarget = new Unit(); petTarget->hostile = false;
    petTarget->dispellableAuras = { { false, false, DISPEL_POISON, 1, 1 } };
    player.pet = petTarget;
    press(h, player, "[candispel(@pet):Cleanse]~12294|~5308");
    check("candispel resolves its explicit unit spec", g_casts.size() == 1 && g_casts[0] == 12294);
    delete petTarget; delete player.sel; player.sel = nullptr;

    // --- Test 30: combo points (rogue/druid)
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hostile = true;
    player.comboTarget = player.sel; player.comboPoints = 5;
    press(h, player, "[cp>=4]~12294|~5308");
    check("cp>=4 passes with 5 combo points", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.comboPoints = 3;
    press(h, player, "[cp>=4]~12294|~5308");
    check("cp>=4 fails with 3 combo points", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.comboPoints = 5;
    press(h, player, "[cp=5]~12294|~5308");
    check("cp=5 exact match passes", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.comboTarget = nullptr;   // combo points bound to a different target => ignored
    press(h, player, "[cp>=4]~12294|~5308");
    check("cp reports 0 when combo target is someone else", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr;

    // --- Test 31: pet conditions
    resetWorld(); resetPlayer(player);
    Unit petUnit; petUnit.hpPct = 30.0f; petUnit.alive = true;
    player.pet = &petUnit;
    press(h, player, "[pet]~12294|~5308");
    check("pet passes with a living pet", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[hp(@pet)<50]~12294|~5308");
    check("hp(@pet)<50 passes at 30%", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    petUnit.hpPct = 75.0f;
    press(h, player, "[hp(@pet)<50]~12294|~5308");
    check("hp(@pet)<50 fails at 75%", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.pet = nullptr;
    press(h, player, "[pet]~12294|~5308");
    check("pet false without a pet", g_casts.size() == 1 && g_casts[0] == 5308);
    petUnit.hpPct = 30.0f;

    // --- Test 32: harmers counts hostiles targeting you
    auto setupAggroWorld = [&]() {
        resetWorld(); resetPlayer(player); freeWorld();
        mkUnit(true, 2.0f, 0.0f)->victim = &player;
        mkUnit(true, -3.0f, 1.0f)->victim = &player;
        mkUnit(true, 15.0f, 0.0f)->victim = &player;   // out of default 8yd
        mkUnit(true, 1.0f, 1.0f);                       // hostile, but attacking nobody in particular
    };
    setupAggroWorld();
    press(h, player, "[harmers(@self)>=2]~12294|~5308");
    check("harmers(@self)>=2 passes with two attackers in range", g_casts.size() == 1 && g_casts[0] == 12294);
    setupAggroWorld();
    press(h, player, "[harmers(@self)>=3]~12294|~5308");
    check("harmers has no radius argument and counts the distant hostile", g_casts.size() == 1 && g_casts[0] == 12294);
    setupAggroWorld();
    press(h, player, "[harmers(@self)>=3]~12294|~5308");
    check("harmers(@self)>=3 counts the 15yd attacker", g_casts.size() == 1 && g_casts[0] == 12294);
    freeWorld();

    // --- Test 33: enemies around the selected target
    auto setupAoeWorld = [&]() {
        resetWorld(); resetPlayer(player); freeWorld();
        player.sel = new Unit(); player.sel->hostile = true; player.sel->x = 50.0f; player.sel->y = 50.0f;
        mkUnit(true, 52.0f, 50.0f);
        mkUnit(true, 54.0f, 49.0f);
        mkUnit(true, 53.0f, 52.0f);
        mkUnit(true, 0.0f, 0.0f);                               // far, not near the target
    };
    setupAoeWorld();
    press(h, player, "[enemies(6,@target)>=3]~12294|~5308");
    check("enemies(6,@target)>=3 passes with 3 mobs on the target", g_casts.size() == 1 && g_casts[0] == 12294);
    delete player.sel; player.sel = nullptr; freeWorld();
    setupAoeWorld();
    press(h, player, "[enemies(1.5,@target)>=2]~12294|~5308");
    check("enemies(1.5,@target)>=2 fails with nobody that close", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr; freeWorld();

    // --- Test 34: targeting(@target,@self)
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hostile = true; player.sel->victim = &player;
    press(h, player, "[targeting(@target,@self)]~12294|~5308");
    check("targeting(@target,@self) passes when it attacks us", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel->victim = nullptr;
    press(h, player, "[targeting(@target,@self)]~12294|~5308");
    check("targeting(@target,@self) fails otherwise", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr;

    // A selected target is the player's current target even before combat/GetVictim is set.
    resetWorld(); resetPlayer(player);
    player.sel = new Unit();
    press(h, player, "[targeting(@self,@target)]~12294|~5308");
    check("targeting(@self,@target) passes for the selected target before combat starts", g_casts.size() == 1 && g_casts[0] == 12294);
    delete player.sel; player.sel = nullptr;
    g_casts.clear();
    press(h, player, "[targeting(@self,@target)]~12294|~5308");
    check("targeting(@self,@target) fails when no target is selected", g_casts.size() == 1 && g_casts[0] == 5308);

    // Named/GUID-resolved player specs must use the player's selection, not
    // its combat victim, whether the player is the source or expected target.
    resetWorld(); resetPlayer(player);
    Unit* namedPlayerSelection = new Unit();
    player.sel = namedPlayerSelection;
    Player remoteTarget; remoteTarget.name = "Tank"; remoteTarget.map = player.map;
    remoteTarget.sel = namedPlayerSelection;
    namedTank = &remoteTarget;
    namedPlayerSelection->victim = &remoteTarget;
    press(h, player, "[targeting(@unit(Tank),@target)]~12294|~5308");
    check("targeting resolves a named player's selected target outside combat", g_casts.size() == 1 && g_casts[0] == 12294);
    g_casts.clear();
    press(h, player, "[targeting(@targettarget,@target)]~12294|~5308");
    check("targeting follows a target chain that reaches a player's selected target", g_casts.size() == 1 && g_casts[0] == 12294);
    g_casts.clear();
    remoteTarget.guid.raw = 0xF13000000000ABCEULL;
    g_guidRegistry[remoteTarget.guid.raw] = &remoteTarget;
    press(h, player, "[targeting(@target,@unitguid(F13000000000ABCE))]~12294|~5308");
    check("targeting resolves a GUID-selected player as the expected victim", g_casts.size() == 1 && g_casts[0] == 12294);
    namedTank = nullptr;
    player.sel = nullptr;
    delete namedPlayerSelection;

    // The pet and pet-target selectors participate in the same relationship check.
    resetWorld(); resetPlayer(player);
    Unit* targetingPet = new Unit(); targetingPet->victim = &player; player.pet = targetingPet;
    press(h, player, "[targeting(@pet,@self)]~12294|~5308");
    check("targeting resolves the pet's combat victim", g_casts.size() == 1 && g_casts[0] == 12294);
    Unit* targetingPetVictim = new Unit(); targetingPet->victim = targetingPetVictim; targetingPetVictim->victim = &player;
    resetWorld(); resetPlayer(player); player.pet = targetingPet;
    press(h, player, "[targeting(@pettarget,@self)]~12294|~5308");
    check("targeting resolves the pet-target selector and its current victim", g_casts.size() == 1 && g_casts[0] == 12294);
    delete targetingPet; delete targetingPetVictim; player.pet = nullptr;

    // --- Test 36: battleground flag
    resetWorld(); resetPlayer(player);
    MapStub bgMap; bgMap.bgArena = true; player.map = &bgMap;
    press(h, player, "[battleground]~12294|~5308");
    check("battleground passes on a pvp map", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    bgMap.bgArena = false;
    press(h, player, "[battleground]~12294|~5308");
    check("battleground fails on a normal map", g_casts.size() == 1 && g_casts[0] == 5308);
    player.map = nullptr;

    // Unit-relative world-state checks default to @self and accept an explicit spec.
    resetWorld(); resetPlayer(player);
    player.sel = new Unit();
    player.sel->mounted = true; player.sel->inWater = true; player.sel->underWater = true; player.sel->pvpFlag = true;
    press(h, player, "[mounted(@target),swimming(@target),underwater(@target),pvp(@target)]~12294|~5308");
    check("mounted, swimming, underwater, and pvp inspect the explicit unit spec", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.mounted = true;
    press(h, player, "[mounted,swimming(@target)]~12294|~5308");
    check("mounted defaults to @self while swimming can inspect @target", g_casts.size() == 1 && g_casts[0] == 12294);
    delete player.sel; player.sel = nullptr;

    // --- Test 39: @pettarget — pet's victim as explicit target (Mend Pet style macro)
    resetWorld(); resetPlayer(player); freeWorld();
    Unit* petU = mkUnit(true, 0.0f, 0.0f); player.pet = petU;
    Unit* petVictim = mkUnit(true, 3.0f, 0.0f); petU->victim = petVictim;
    press(h, player, "[@pettarget]~12294|~5308");
    check("[@pettarget] casts on the pet's victim", g_casts.size() == 1 && g_casts[0] == 12294 && g_lastCastTarget == petVictim);
    // pet exists but has NO victim -> fail closed to the fallback
    resetWorld(); resetPlayer(player); freeWorld();
    petU = mkUnit(true, 0.0f, 0.0f); player.pet = petU;
    press(h, player, "[@pettarget]~12294|~5308");
    check("[@pettarget] unresolvable -> entry skipped (fallback)", g_casts.size() == 1 && g_casts[0] == 5308);
    freeWorld();

    // --- Test 40: [@pet] override beats the selected target
    resetWorld(); resetPlayer(player); freeWorld();
    petU = mkUnit(false, 0.0f, 0.0f); player.pet = petU;
    player.sel = new Unit(); player.sel->hostile = true;   // we are selecting an ENEMY
    press(h, player, "[@pet]~12294|~5308");
    check("[@pet] casts on the pet, not the selected enemy", g_casts.size() == 1 && g_casts[0] == 12294 && g_lastCastTarget == petU);
    delete player.sel; player.sel = nullptr; freeWorld();
    // [@targettarget] casts on the selection's victim (victim chain, server-resolved)
    resetWorld(); resetPlayer(player);
    Unit* enemySel = mkUnit(true, 4.0f, 0.0f);
    Unit* victim   = mkUnit(true, 4.0f, 0.0f);
    enemySel->victim = victim; player.sel = enemySel; g_guidRegistry[victim->guid.raw] = victim;
    press(h, player, "[@targettarget]~12294|~5308");
    check("[@targettarget] casts on the selection's victim", g_casts.size() == 1 && g_casts[0] == 12294 && g_lastCastTarget == victim);
    g_worldUnits.clear(); g_guidRegistry.clear(); player.sel = nullptr;
    delete enemySel; delete victim;

    // --- Test 42: bleed/mechanic immunity — fully-immune target skips the entry, never a wasted cast
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hostile = true; player.sel->hpPct = 80.0f;
    player.sel->immuneEffectMask = 1;                     // immune to the ONLY effect of spell 7777
    player.comboTarget = player.sel; player.comboPoints = 5;
    press(h, player, "[cp>=4]~7777|~5308");
    check("fully immune target -> entry skipped (no wasted cast), fallback cast", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.sel->immuneEffectMask = 0;                     // not immune anymore
    press(h, player, "[cp>=4]~7777|~5308");
    check("immunity gone -> entry casts normally", g_casts.size() == 1 && g_casts[0] == 7777 && g_lastCastTarget == player.sel);
    resetWorld();
    // two-effect spell, immune to ONE effect only: the other still applies -> cast proceeds
    player.sel->immuneEffectMask = 0b001;
    press(h, player, "[cp>=4]~8888|~5308");
    check("partially immune (1 of 2 effects) -> cast proceeds", g_casts.size() == 1 && g_casts[0] == 8888);
    resetWorld();
    // both effects immune -> skip
    player.sel->immuneEffectMask = 0b011;
    press(h, player, "[cp>=4]~8888|~5308");
    check("immune to BOTH effects -> entry skipped, fallback cast", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    // proc gate path also honors immunity
    player.sel->immuneEffectMask = 1;
    press(h, player, "~7777|~5308");
    check(" with fully-immune spell-on-target -> skipped, fallback cast", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr;

    // --- Test 44: "!" negation prefix (macro-length friendly); toggles; never negates @
    resetWorld(); resetPlayer(player);
    player.sel = new Unit(); player.sel->hpPct = 20.0f; player.sel->hostile = true;
    player.sel->auras.insert(13657); player.sel->auraCasters[13657] = 42;
    press(h, player, "[!hp>35]~12294|~5308");   // hp 20: !hp>35 -> true
    check("!hp>35 negates the comparison", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[!aura(@target,@self):13657]~12294|~5308");  // our aura present -> negated caster-specific aura is false
    check("negated caster-specific aura is false when present", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.sel->auras.clear(); player.sel->auraCasters.clear();
    press(h, player, "[!aura(@target,@self):13657]~12294|~5308");
    check("negated caster-specific aura is true when absent", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); player.inCombat = false;
    press(h, player, "[!aura(@target,@self):13657,!combat]~12294|~5308");  // compound group, both negated
    check("dual ! atoms in one AND group", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); player.inCombat = true;
    press(h, player, "[!aura(@target,@self):13657,!combat]~12294|~5308");
    check("!combat blocks while in combat", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld(); player.inCombat = true;
    player.sel->auras.insert(13657); player.sel->auraCasters[13657] = 42;
    press(h, player, "[!!aura(@target):13657]~12294|~5308");  // two negations restore the positive aura check
    check("toggling negation returns to positive aura check", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[!]~12294|~5308");                 // "!" alone: fail closed
    check("bare '!' fails closed, falls back", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[!@target]~12294|~5308");          // "!" never negates @spec
    check("!@target fails closed, falls back", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.sel->auras.clear(); player.sel->auraCasters.clear();           // debuff absent for the next two
    press(h, player, "[nodebuff:#13657]~12294|~5308");   // obsolete syntax must fail closed
    check("obsolete nodebuff spelling is rejected (row fails closed)", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[!!aura(@target):#13657]~12294|~5308");  // aura absent, double negation remains false
    check("! with aura-id arg works too", g_casts.size() == 1 && g_casts[0] == 5308);
    delete player.sel; player.sel = nullptr;

    // --- Test 45: rage power is normalised to display scale (core stores x10)
    resetWorld(); resetPlayer(player);                           // default: 500 raw = 50 rage
    press(h, player, "[power>=50]~12294|~5308");
    check("power>=50 at exactly 50 rage -> passes", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[power==50]~12294|~5308");
    check("non-item numeric conditions use exact equality comparator", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[power=49]~12294|~5308");
    check("single-equals is exact equality for non-item numeric conditions too", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.power = 499;                                          // 49.9 rage
    press(h, player, "[power>=50]~12294|~5308");
    check("power>=50 at 49.9 rage -> falls back", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.power = 300;                                          // 30 rage
    press(h, player, "[power>=30]~12294|~5308");
    check("power normalised for the warrior pool (30 rage)", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.power = 300;
    press(h, player, "[powerpct>=30]~12294|~5308");
    check("powerpct still percent (30% of 1000 raw)", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player);
    Unit resourceTarget; resourceTarget.hostile = true; resourceTarget.power = 300; resourceTarget.maxPower = 1000; resourceTarget.powerType = POWER_RAGE; player.sel = &resourceTarget;
    press(h, player, "[power(@target)>=30,powerpct(@target)=30]~12294|~5308");
    check("power and powerpct accept a selected unit spec", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player);
    resourceTarget.power = 300; resourceTarget.maxPower = 1000; resourceTarget.powerType = POWER_MANA; player.sel = &resourceTarget;
    press(h, player, "[mana(@target)=300,manapct(@target)=30]~12294|~5308");
    check("mana and manapct inspect another unit's mana amount and percentage", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player);
    player.powerType = POWER_MANA; player.power = 400; player.maxPower = 800;
    press(h, player, "[manapct>=50]~12294|~5308");
    check("manapct defaults to the player and compares percent", g_casts.size() == 1 && g_casts[0] == 12294);

    // --- Test 46: insufficient power — skip (default) vs stop, rotation vs per-entry policy
    // Rotation default is skip: an unaffordable entry falls through.
    resetWorld(); resetPlayer(player);
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "~12294|~5308");
    check("no-power default: unaffordable entry skipped, fallback casts", g_casts.size() == 1 && g_casts[0] == 5308);
    // Realm defaults no longer control policy; the rotation-level directive does.
    resetWorld();
    stubConfig()->values["PrioCast.NoPowerBehaviour"] = "stop";
    LoadPrioCastConfig();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "~12294|~5308");
    check("removed realm no-power option is ignored (default skip)", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$npo=skip|~12294|~5308");
    check("rotation skip policy falls through on no power", g_casts.size() == 1 && g_casts[0] == 5308);
    // Per-row [skip] mixed with real atoms: policy atom is stripped; conditions still apply
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "[power>=1,skip]~12294|~5308");
    check("[power>=1,skip] with power ok but probe NO_POWER: strips policy atom, skips", g_casts.size() == 1 && g_casts[0] == 5308);
    // Per-row [!skip] overrides rotation default: hold on no power
    resetWorld();
    stubConfig()->values.erase("PrioCast.NoPowerBehaviour");
    LoadPrioCastConfig();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "[!skip]~12294|~5308");
    check("default skip + [!skip]: hold wins, nothing cast", g_casts.empty());
    resetWorld();
    g_probe[12294] = SPELL_FAILED_CASTER_AURASTATE;
    press(h, player, "[!skip]~12294|~5308");
    check("[!skip] does not hold on a non-power failure such as missing proc", g_casts.size() == 1 && g_casts[0] == 5308);
    // row policy does not prevent a cast when the spell is castable
    resetWorld();
    press(h, player, "[!skip]~12294|~5308");
    check("[!skip] + castable: cast proceeds", g_casts.size() == 1 && g_casts[0] == 12294);
    // verbose trace names the reason and the decision
    resetWorld(); resetPlayer(player);
    stubConfig()->values.erase("PrioCast.NoPowerBehaviour");
    LoadPrioCastConfig();
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "[!skip]~12294|~5308");
    bool sawSkipMsg = false;
    for (auto const& m : g_msgs)
        if (m.find("not enough power — macro held") != std::string::npos) sawSkipMsg = true;
    check("verbose: no-power hold line printed", sawSkipMsg);
    SendTaggedPCCommand(cmd, &h, "debug casts");
    resetWorld(); g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "[!skip]~12294|~5308");
    bool sawHoldMsg = false;
    for (auto const& m : g_msgs) if (m.find("[!skip]") != std::string::npos && m.find("macro held") != std::string::npos) sawHoldMsg = true;
    check("casts debug shows the row and [!skip] hold decision", sawHoldMsg);
    SendTaggedPCCommand(cmd, &h, "debug off");
    SendTaggedPCCommand(cmd, &h, "debug off");
    // The removed realm option has no effect; default remains skip
    resetWorld();
    stubConfig()->values["PrioCast.NoPowerBehaviour"] = "banana";
    LoadPrioCastConfig();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "~12294|~5308");
    check("obsolete realm policy option is ignored", g_casts.size() == 1 && g_casts[0] == 5308);
    // policy atoms never leak into parsed conditions (bare [skip] casts unconditionally when affordable)
    resetWorld();
    stubConfig()->values.erase("PrioCast.NoPowerBehaviour");
    LoadPrioCastConfig();
    press(h, player, "[skip]~12294|~5308");
    check("[skip] alone = no conditions; casts when castable", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "skip~12294|~5308");
    check("bare 'skip' (no brackets) fails closed, fallback casts", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();

    // --- Test 47: $npo=skip|stop macro-scoped directive (beats conf, loses to per-entry atoms)
    resetWorld(); resetPlayer(player);
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$npo=stop|~12294|~5308");
    check("$npo=stop: macro held, nothing cast", g_casts.empty());
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$npo=skip|~12294|~5308");
    check("$npo=skip: falls through", g_casts.size() == 1 && g_casts[0] == 5308);
    // Explicit rotation policy is honored; no realm policy option is consulted
    resetWorld();
    stubConfig()->values["PrioCast.NoPowerBehaviour"] = "stop";
    LoadPrioCastConfig();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$npo=skip|~12294|~5308");
    check("$npo=skip falls through regardless of obsolete realm option", g_casts.size() == 1 && g_casts[0] == 5308);
    // Entry atom overrides the rotation directive
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$npo=skip|[!skip]~12294|~5308");
    check("per-entry [!skip] beats $npo=skip", g_casts.empty());
    resetWorld();
    stubConfig()->values["PrioCast.NoPowerBehaviour"] = "stop";
    LoadPrioCastConfig();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$npo=stop|[skip]~12294|~5308");
    check("per-entry [skip] beats $npo=stop", g_casts.size() == 1 && g_casts[0] == 5308);
    stubConfig()->values.erase("PrioCast.NoPowerBehaviour");
    LoadPrioCastConfig();
    // Unknown directive value/key are ignored; default rotation policy is skip
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$npo=banana|~12294|~5308");
    check("unknown $npo value ignored (default skip)", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$bogus=skip|~12294|~5308");
    check("unknown $ directive ignored (default skip)", g_casts.size() == 1 && g_casts[0] == 5308);
    // case/whitespace tolerant + last one wins
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$npo=stop|$npo=skip|~12294|~5308");
    check("last $npo wins", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "  $NPO = STOP |~12294|~5308");
    check("case/space tolerant $npo", g_casts.empty());
    // verbose reports the policy origin on the hold/skip line
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    resetWorld();
    g_probe[12294] = SPELL_FAILED_NO_POWER;
    press(h, player, "$npo=stop|~12294|~5308");
    bool sawOrigin = false;
    for (auto const& m : g_msgs)
        if (m.find("policy: row") != std::string::npos) sawOrigin = true;
    check("verbose: parsed row policy is reported", sawOrigin);
    SendTaggedPCCommand(cmd, &h, "debug off");
    resetWorld();

    // --- Test 48: mid-cast presses are ignored (let the cast finish); verbose explains
    resetWorld(); resetPlayer(player);
    player.currentSpell = new Spell(&player, &g_spellInfos[11605], TRIGGERED_NONE, player.GetGUID());   // Slam in flight
    press(h, player, "~12294|~5308");
    check("cast in flight -> macro held, nothing cast", g_casts.empty());
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    g_msgs.clear();
    press(h, player, "[power>=1]~12294|~5308");
    bool sawHold = false, sawCast = false;
    for (auto const& m : g_msgs) {
        if (m.find("letting it finish") != std::string::npos) sawHold = true;
        if (m.find("PASS -> casting") != std::string::npos) sawCast = true;
    }
    check("verbose: hold reason printed, no cast announced", sawHold && !sawCast);
    SendTaggedPCCommand(cmd, &h, "debug off");
    delete player.currentSpell; player.currentSpell = nullptr;   // cast finished
    press(h, player, "~12294|~5308");
    check("cast finished -> macro acts again", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player); player.currentSpell = nullptr;

    // --- Test 49: press separator + debug spam guard
    resetWorld(); resetPlayer(player);
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    resetWorld();
    press(h, player, "[dead]~12294|~5308");
    bool sawSep = false;
    for (auto const& m : g_msgs)
        if (m.find("------------ press ------------") != std::string::npos) sawSep = true;
    check("verbose: press separator printed", sawSep);
    // quiet mode: no separator, no atom lines, still casts
    SendTaggedPCCommand(cmd, &h, "debug casts");
    resetWorld();
    press(h, player, "[dead]~12294|~5308");
    bool sawQuiet = true;
    for (auto const& m : g_msgs)
        if (m.find("press ------------") != std::string::npos || m.find("dead") != std::string::npos) sawQuiet = false;
    check("casts mode: separator suppressed, cast line only", sawQuiet && g_casts.size() == 1 && g_casts[0] == 5308);
    // no debug spam guard: rapid verbose presses print EVERY line (nothing is hidden)
    resetWorld();
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    resetWorld();
    SendTaggedPCCommand(cmd, &h, "set - [dead]~12294|[dead]~5308");
    g_msgs.clear();
    for (int n = 0; n < 12; ++n)
        simulateTrigger(player);
    bool sawGuard = false;
    for (auto const& m : g_msgs)
        if (m.find("suppressed") != std::string::npos) sawGuard = true;
    check("verbose output is never suppressed (no spam-guard lines)", !sawGuard);
    SendTaggedPCCommand(cmd, &h, "debug off");
    resetWorld();

    // --- Test 50: server-side evaluation flood guard (15/s hard cap)
    resetWorld(); resetPlayer(player);
    for (int n = 0; n < 20; ++n)
        press(h, player, "~5308");
    check("server flood guard caps evaluations at 15/s", g_casts.size() == 15);
    resetWorld();

    // --- Test 51: trigger path — press with NOTHING saved -> hint, no cast (10 s gate)
    resetWorld(); resetPlayer(player);
    simulateTrigger(player);
    check("press with no saved rotation casts nothing", g_casts.empty());
    check("press with no saved rotation notifies once", g_msgs.size() == 1 && g_msgs[0].find("no rotation saved") != std::string::npos);
    simulateTrigger(player);
    check("the nothing-saved hint is rate-gated (no second line)", g_msgs.size() == 1);
    resetWorld();

    // --- Test 51b: rotation name is saved with upload and init returns rotation + server rules.
    resetWorld(); resetPlayer(player);
    SendTaggedPCCommand(cmd, &h, "set Warrior_Main ~5308");
    check("set saves the rotation name with the payload", GetStoredRotationName(player.GetGUID().GetCounter()) == "Warrior_Main");
    sConfigMgr->values["PrioCast.DisabledConditions"] = "spec,cp";
    sConfigMgr->values["PrioCast.TriggerItemId"] = "60010";
    LoadPrioCastConfig();
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "init");
    bool sawInitMaxEntries = false, sawInitMaxLevel = false, sawInitLogOff = false, sawProtocol = false, sawModuleVersion = false, sawMaxAddonVersion = false, sawTriggerItem = false, sawTriggerName = false, sawCarrier = false;
    for (auto const& m : g_msgs)
    {
        if (m.find("max-entries: 32") != std::string::npos) sawInitMaxEntries = true;
        if (m.find("max-log-level: verbose") != std::string::npos) sawInitMaxLevel = true;
        if (m.find("debug: off") != std::string::npos) sawInitLogOff = true;
        if (m.find("protocol-version: " + std::to_string(PRIOCAST_PROTOCOL_VERSION)) != std::string::npos) sawProtocol = true;
        if (m.find(std::string("module-version: ") + PRIOCAST_MODULE_VERSION) != std::string::npos) sawModuleVersion = true;
        if (m.find(std::string("max-addon-version: ") + MAX_ADDON_VERSION) != std::string::npos) sawMaxAddonVersion = true;
        if (m.find("trigger-item-id: 60010") != std::string::npos) sawTriggerItem = true;
        if (m.find("trigger-item-name: PrioCast Rotation") != std::string::npos) sawTriggerName = true;
        if (m.find("trigger-carrier-spell-id: 42292") != std::string::npos) sawCarrier = true;
    }
    check("init returns the saved name and raw rotation", g_msgs.size() >= 7
        && g_msgs[0].find("details: name=Warrior_Main; bytes=5; parts=1") != std::string::npos
        && g_msgs[1].find("rotation-part 1/1:~5308") != std::string::npos);
    check("init reports protocol, module/addon releases, configured trigger item, server rules, and limits", sawInitMaxEntries && sawInitMaxLevel && sawInitLogOff && sawProtocol && sawModuleVersion && sawMaxAddonVersion && sawTriggerItem && sawTriggerName && sawCarrier
        && std::any_of(g_msgs.begin(), g_msgs.end(), [](std::string const& m) { return m.find("disabled-conditions: cp,spec") != std::string::npos; })
        && std::any_of(g_msgs.begin(), g_msgs.end(), [](std::string const& m) { return m.find("debug-access: no") != std::string::npos; })
        && g_msgs.back().find("details-end") != std::string::npos);
    sConfigMgr->values.erase("PrioCast.DisabledConditions");
    sConfigMgr->values.erase("PrioCast.TriggerItemId");
    LoadPrioCastConfig();
    g_msgs.clear();
    auto payloadBeforeWrongProtocol = GetStoredPayload(player.GetGUID().GetCounter());
    cmd.HandlePrioCastCommand(&h, "p0 clear");
    check("server rejects an outdated protocol before it can clear rotation data",
        !g_msgs.empty() && g_msgs[0].find("protocol-mismatch: client=0; server=" + std::to_string(PRIOCAST_PROTOCOL_VERSION)) != std::string::npos
        && GetStoredPayload(player.GetGUID().GetCounter()) == payloadBeforeWrongProtocol);
    g_msgs.clear();
    std::string nextProtocol = "p" + std::to_string(PRIOCAST_PROTOCOL_VERSION + 1) + " clear";
    cmd.HandlePrioCastCommand(&h, nextProtocol.c_str());
    check("server rejects a future protocol while the module uses its current protocol",
        !g_msgs.empty() && g_msgs[0].find("protocol-mismatch: client=" + std::to_string(PRIOCAST_PROTOCOL_VERSION + 1) + "; server=" + std::to_string(PRIOCAST_PROTOCOL_VERSION)) != std::string::npos
        && GetStoredPayload(player.GetGUID().GetCounter()) == payloadBeforeWrongProtocol);
    g_msgs.clear();
    cmd.HandlePrioCastCommand(&h, "init");
    check("bare commands get the expected envelope and an echo of what arrived",
        !g_msgs.empty() && g_msgs[0].find("protocol-mismatch: client=missing") != std::string::npos
        && g_msgs[0].find("expected the .pc p" + std::to_string(PRIOCAST_PROTOCOL_VERSION) + " envelope") != std::string::npos
        && g_msgs[0].find("raw=\"init\"") != std::string::npos
        && g_msgs[0].find("install an addon release") == std::string::npos);
    g_msgs.clear();
    cmd.HandlePrioCastCommand(&h, "se\"t;x y");
    check("the raw echo sanitises quotes and separators",
        !g_msgs.empty() && g_msgs[0].find("raw=\"se.t.x y\"") != std::string::npos);
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h, "clear");
    check(".pc clear confirms", g_msgs.back().find("cleared") != std::string::npos);
    simulateTrigger(player);
    check("after .pc clear the press casts nothing", g_casts.empty());
    resetWorld();

    // --- Test 51c: .pc set validates and rejects garbage without storing
    resetWorld(); resetPlayer(player);
    SendTaggedPCCommand(cmd, &h, "set - $$$");
    check(".pc set with no valid entries refuses to store", g_msgs.back().find("no valid entries") != std::string::npos);
    check("nothing was stored (press casts nothing)", (simulateTrigger(player), g_casts.empty()));
    g_spellInfos[5308].Id = 5308;
    g_lastUploadStartMs[player.GetGUID().GetCounter()] = MilliNow() - 2001;
    g_msgs.clear();
    SendTaggedPCCommand(cmd, &h,
        // the addon sends DNF, not the readable expression
        "set - [aura:Nature's Grasp][class:MAGE][distance<10,enemies(10)>1,!rooted(@self)]~5308");
    check("a rotation whose aura name contains an apostrophe syncs",
          g_msgs.back().find("invalid characters") == std::string::npos
          && g_msgs.back().find("rotation saved (1 entries") != std::string::npos);
    bool quoteDoubled = false;
    for (std::string const& sql : CharacterDatabase.execCalls)
        if (sql.find("Nature''s Grasp") != std::string::npos) quoteDoubled = true;
    check("the apostrophe is doubled in the SQL literal, so it cannot end the string",
          quoteDoubled);
    check("the apostrophe alone does not make a row invalid",
          g_msgs.back().find("invalid-condition") == std::string::npos);
    g_msgs.clear();
    g_lastUploadStartMs[player.GetGUID().GetCounter()] = MilliNow() - 2001;
    SendTaggedPCCommand(cmd, &h, "set - [aura(@self):Mana\\Burn]~5308");
    bool backslashDoubled = false;
    for (std::string const& sql : CharacterDatabase.execCalls)
        if (sql.find("Mana\\\\Burn") != std::string::npos) backslashDoubled = true;
    check("a backslash is doubled too, so it cannot neutralise the quote after it",
          backslashDoubled);
    g_lastUploadStartMs[player.GetGUID().GetCounter()] = MilliNow() - 2001;
    check("control characters are still refused outright",
          (SendTaggedPCCommand(cmd, &h, std::string("set - ~5308") + char(1) + "x"),
           g_msgs.back().find("invalid characters") != std::string::npos));
    resetWorld();

    // --- Test 51e: profession, passive, campfire and trigger rows never store
    {
        resetWorld(); resetPlayer(player);
        g_spellInfos[2018].Id = 2018;                  // Blacksmithing
        g_spellInfos[818].Id = 818;                    // Basic Campfire
        g_spellInfos[42292].Id = 42292;                // the item carrier
        g_spellInfos[5308].Id = 5308;                  // a real rotation spell
        g_spellInfos[12345].Id = 12345;
        g_spellInfos[12345].passive = true;            // unlearnt passive
        g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "set - ~2018|~818|~42292|~12345|~5308");
        check("profession, campfire, trigger and passive rows are dropped, the real spell is kept",
              GetStoredParsedPayload(player.GetGUID().GetCounter())
              && GetStoredParsedPayload(player.GetGUID().GetCounter())->entries.size() == 1
              && GetStoredParsedPayload(player.GetGUID().GetCounter())->entries[0].spellId == 5308);
        check("the saved message names how many rows were dropped and why",
              g_msgs.back().find("rotation saved (1 entries") != std::string::npos
              && g_msgs.back().find("non-rotation rows rejected: 4") != std::string::npos
              && g_msgs.back().find("profession, passive or trigger spell") != std::string::npos);
        resetWorld(); resetPlayer(player);
        g_spellInfos[2018].Id = 2018;
        g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "set - ~2018|~818");
        check("a payload of nothing but non-rotation rows stores nothing",
              GetStoredForTest(player).empty() && g_msgs.back().find("no valid entries") != std::string::npos
              && g_msgs.back().find("non-rotation rows rejected: 2") != std::string::npos);
        check("nothing was stored, so a press casts nothing", (simulateTrigger(player), g_casts.empty()));
        resetWorld(); resetPlayer(player);
        g_spellInfos[2018].Id = 2018;
        g_msgs.clear();
        std::string full = "~5308|~2018|~5308";
        SendTaggedPCCommand(cmd, &h, ("chunk 202 1 1 " + full).c_str());
        check("a chunked upload drops non-rotation rows on assembly and says so",
              GetStoredParsedPayload(player.GetGUID().GetCounter())
              && GetStoredParsedPayload(player.GetGUID().GetCounter())->entries.size() == 2
              && g_msgs.back().find("non-rotation rows rejected: 1") != std::string::npos);
        resetWorld(); resetPlayer(player);
        g_spellInfos[2018].Id = 2018;
        g_spellInfos[5308].Id = 5308;
        {
            PrioCast::Conditions::ParsedPayload legacy;
            PrioCast::Conditions::Entry row{};
            row.spellId = 2018;
            legacy.entries.push_back(row);
            PrioCast::Conditions::Entry real{};
            real.spellId = 5308;
            legacy.entries.push_back(real);
            std::lock_guard<std::mutex> lock(g_storedConfigMutex);
            g_storedConfig[player.GetGUID().GetCounter()] = "~2018|~5308";
            g_storedParsedConfig[player.GetGUID().GetCounter()] = std::make_shared<PrioCast::Conditions::ParsedPayload const>(legacy);
        }
        // Without these the row is skipped for the wrong reason and proves nothing.
        player.learnSpell(2018);
        player.learnSpell(5308);
        simulateTrigger(player);
        check("a rotation stored before the filter never casts a profession spell",
              g_casts.size() == 1 && g_casts[0] == 5308);
        resetWorld();
    }

    // --- Test 54: chunked upload (.pc chunk) — out-of-order, guards, completion
    {
        resetWorld(); resetPlayer(player);
        g_msgs.clear();
        std::string full = "[dead]~5308|~5308|~5308|[hp<50]~5308|~5308|~12294|~5308|~5308";
        std::string half1 = full.substr(0, full.size() / 2);
        std::string half2 = full.substr(full.size() / 2);
        SendTaggedPCCommand(cmd, &h, ("chunk 101 1 2 " + half1).c_str());
        check("chunk 1/2 acknowledged, not yet saved",
              g_msgs.size() == 1 && g_msgs[0].find("1/2") != std::string::npos && GetStoredForTest(player).empty());
        SendTaggedPCCommand(cmd, &h, ("chunk 101 2 2 " + half2).c_str());
        bool savedLine = false;
        for (auto const& m : g_msgs)
            if (m.find("rotation saved") != std::string::npos && m.find("2 chunks") != std::string::npos) savedLine = true;
        check("chunk 2/2 completes the upload and reports success", savedLine);
        check("assembled payload stored verbatim", GetStoredForTest(player) == full);
        auto parsedSync = GetStoredParsedPayload(player.GetGUID().GetCounter());
        check("sync stores an immutable parsed priority-ordered rotation for trigger reuse", parsedSync && parsedSync->entries.size() == 8
            && parsedSync->entries[0].spellId != 0 && !parsedSync->entries[0].groups.empty()
            && parsedSync->entries[1].spellId != 0);
        g_storedConfig.erase(player.GetGUID().GetCounter());
        simulateTrigger(player);
        check("trigger executes the parsed cache even when the raw payload mirror is absent",
            g_casts.size() == 1 && g_casts[0] == 5308);
        g_msgs.clear(); g_casts.clear();
        g_storedConfig[player.GetGUID().GetCounter()] = full;
        g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, ("chunk 102 1 2 " + half1).c_str());
        SendTaggedPCCommand(cmd, &h, ("chunk 102 2 2 " + half2).c_str());
        bool duplicateAck = false;
        for (auto const& m : g_msgs) if (m.find("rotation already current") != std::string::npos) duplicateAck = true;
        check("identical chunked re-sync gets a success acknowledgement inside the cooldown", duplicateAck
              && GetStoredForTest(player) == full);

        // pipe doubling: the wire carries '||' for raw pipes, exactly like `.pc set`
        resetWorld(); resetPlayer(player); g_msgs.clear();
        std::string raw2 = "[dead]~5308|~5308";                 // raw single pipe
        auto doublePipes = [](std::string const& in) {              // what the addon sends
            std::string out;
            for (char c : in) { if (c == '|') out += '|'; out += c; }
            return out;
        };
        std::string wire = doublePipes(raw2);
        std::string c1 = wire.substr(0, wire.size() / 2), c2 = wire.substr(wire.size() / 2);
        SendTaggedPCCommand(cmd, &h, ("chunk 101 1 2 " + c1).c_str());
        SendTaggedPCCommand(cmd, &h, ("chunk 101 2 2 " + c2).c_str());
        check("chunked upload reassembles doubled pipes verbatim", GetStoredForTest(player) == wire);

        // Rotation name metadata travels in chunk one and commits with the payload.
        resetWorld(); resetPlayer(player); g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "chunk 201 1 2 N12:Warrior_Main:~53");
        SendTaggedPCCommand(cmd, &h, "chunk 201 2 2 08");
        check("chunk transfer stores its name with the completed payload",
            GetStoredForTest(player) == "~5308"
            && GetStoredRotationName(player.GetGUID().GetCounter()) == "Warrior_Main"
            && std::any_of(CharacterDatabase.execCalls.begin(), CharacterDatabase.execCalls.end(), [](std::string const& q) {
                return q.find("REPLACE INTO `prio_cast_config`") != std::string::npos
                    && q.find("'~5308'") != std::string::npos && q.find("'Warrior_Main'") != std::string::npos;
            }));

        // re-sending an existing piece does not double-count it
        resetWorld(); resetPlayer(player); g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, ("chunk 101 1 2 " + half1).c_str());
        SendTaggedPCCommand(cmd, &h, ("chunk 101 1 2 " + half1).c_str());
        check("duplicate chunk is acknowledged without completing",
              GetStoredForTest(player).empty() && g_msgs.size() == 2);
        SendTaggedPCCommand(cmd, &h, ("chunk 101 2 2 " + half2).c_str());
        check("after duplicate re-send the upload still completes", GetStoredForTest(player) == full);

        // partial replacements and conflicting duplicate data never touch the old stored value
        resetWorld(); resetPlayer(player); g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "set - ~5308");
        const std::string beforePartial = GetStoredForTest(player);
        g_lastUploadStartMs[player.GetGUID().GetCounter()] = MilliNow() - 2001;
        SendTaggedPCCommand(cmd, &h, "chunk 101 1 2 ~12294");
        check("incomplete chunk leaves existing server rotation unchanged", GetStoredForTest(player) == beforePartial);
        SendTaggedPCCommand(cmd, &h, "chunk 101 1 2 ~9999");
        bool sawConflict = false;
        for (auto const& m : g_msgs) if (m.find("conflicting duplicate") != std::string::npos) sawConflict = true;
        check("conflicting duplicate chunk rejects and discards partial upload", sawConflict);
        check("conflicting chunk does not replace old server rotation", GetStoredForTest(player) == beforePartial);

        // mismatched total mid-upload starts a fresh session (old pieces dropped)
        resetWorld(); resetPlayer(player); g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, ("chunk 101 1 2 " + half1).c_str());
        check("new transfer ID is blocked by server's 2s upload guard", GetStoredForTest(player).empty());
        g_lastUploadStartMs[player.GetGUID().GetCounter()] = MilliNow() - 2001;
        SendTaggedPCCommand(cmd, &h, "chunk 102 1 3 ~12294");
        SendTaggedPCCommand(cmd, &h, "chunk 102 2 3 |~12294");
        SendTaggedPCCommand(cmd, &h, "chunk 102 3 3 |~12294");
        check("restarting with a different total stores only the new session",
              GetStoredForTest(player) == "~12294|~12294|~12294");

        // guards: bad index / bad total / oversized piece
        resetWorld(); resetPlayer(player); g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "chunk 101 0 2 ~5308");
        bool sawIdxErr = false;
        for (auto const& m : g_msgs) if (m.find("<index> and <total>") != std::string::npos) sawIdxErr = true;
        check("chunk index 0 rejected", sawIdxErr);
        g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "chunk 101 1 9 ~5308");
        bool sawTotalErr = false;
        for (auto const& m : g_msgs) if (m.find("<index> and <total>") != std::string::npos) sawTotalErr = true;
        check("chunk total > 8 rejected", sawTotalErr);
        g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, ("chunk 101 1 2 " + std::string(241, 'x')).c_str());
        bool sawSizeErr = false;
        for (auto const& m : g_msgs) if (m.find("210 bytes") != std::string::npos) sawSizeErr = true;
        check("chunk larger than 240 bytes rejected and session reset", sawSizeErr);
        check("oversized chunk leaves nothing stored", GetStoredForTest(player).empty());

        // garbage reassembles to nothing usable -> discarded, nothing stored
        resetWorld(); resetPlayer(player); g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "chunk 101 1 2 !!!");
        SendTaggedPCCommand(cmd, &h, "chunk 101 2 2 ???");
        check("assembled garbage is discarded", GetStoredForTest(player).empty());

        // chunked payload exceeding the entry ceiling is rejected atomically
        resetWorld(); resetPlayer(player); g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "set - ~5308");
        const std::string oldStored = GetStoredForTest(player);
        g_lastUploadStartMs[player.GetGUID().GetCounter()] = MilliNow() - 2001;
        std::string tooMany;
        for (int n = 0; n < 33; ++n) { if (n) tooMany += "||"; tooMany += "~5308"; }
        SendTaggedPCCommand(cmd, &h, ("chunk 101 1 2 " + tooMany.substr(0, 200)).c_str());
        SendTaggedPCCommand(cmd, &h, ("chunk 101 2 2 " + tooMany.substr(200)).c_str());
        bool sawTooMany = false;
        for (auto const& m : g_msgs) if (m.find("more than 32 entries") != std::string::npos) sawTooMany = true;
        check("chunked upload over 32 entries is rejected", sawTooMany);
        check("over-limit chunk upload leaves old server rotation untouched", GetStoredForTest(player) == oldStored);

        resetWorld(); resetPlayer(player); g_msgs.clear();
        stubConfig()->values["PrioCast.MaxEntries"] = "2";
        LoadPrioCastConfig();
        SendTaggedPCCommand(cmd, &h, "set - ~5308|~5308|~5308");
        bool sawConfiguredLimit = false;
        for (auto const& m : g_msgs) if (m.find("more than 2 entries") != std::string::npos) sawConfiguredLimit = true;
        check("server-configured row cap rejects rotations above the configured count", sawConfiguredLimit
              && GetStoredForTest(player).empty());
        stubConfig()->values.erase("PrioCast.MaxEntries");
        LoadPrioCastConfig();

        // server-side flood guard: no new rotation upload inside the 2s window
        resetWorld(); resetPlayer(player); g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "set - ~5308");
        g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "set - ~5308");
        bool sawAlreadyCurrent = false;
        for (auto const& m : g_msgs) if (m.find("rotation already current (1 entries)") != std::string::npos) sawAlreadyCurrent = true;
        check("re-uploading the already-applied rotation confirms success without a new write", sawAlreadyCurrent
              && GetStoredForTest(player) == "~5308");
        g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, "set - ~12294");
        bool sawServerCooldown = false;
        for (auto const& m : g_msgs) if (m.find("sync cooldown") != std::string::npos) sawServerCooldown = true;
        check("server rejects a second rotation upload inside 2 seconds", sawServerCooldown);
        check("server flood rejection leaves the original rotation intact", GetStoredForTest(player) == "~5308");
        g_lastUploadStartMs[player.GetGUID().GetCounter()] = MilliNow() - 2001;
        SendTaggedPCCommand(cmd, &h, "set - ~12294");
        check("server accepts a new rotation after the 2s cooldown", GetStoredForTest(player) == "~12294");

        // `.pc set` now points at chunking for big payloads; single-set path unchanged
        resetWorld(); resetPlayer(player); g_msgs.clear();
        SendTaggedPCCommand(cmd, &h, ("set - " + std::string(251, 'x')).c_str());
        bool sawLengthError = false;
        for (auto const& m : g_msgs) if (m.find("too long for one message") != std::string::npos) sawLengthError = true;
        check("oversized single-message upload is rejected", sawLengthError);
        resetWorld();
    }

    // --- Test 51d: set issues the Character DB upsert; clear issues the delete
    resetWorld(); resetPlayer(player);
    SendTaggedPCCommand(cmd, &h, "set Test_List ~5308");
    bool sawUpsert = false;
    for (auto const& q : CharacterDatabase.execCalls)
        if (q.find("REPLACE INTO `prio_cast_config`") != std::string::npos
            && q.find("'~5308'") != std::string::npos && q.find("'Test_List'") != std::string::npos) sawUpsert = true;
    check("set writes payload and rotation name together to prio_cast_config", sawUpsert);
    bool sawParsedRows = false;
    for (auto const& q : CharacterDatabase.execCalls)
        if (q.find("INSERT INTO `prio_cast_config_parsed`") != std::string::npos
            && q.find("`condition_ast`") != std::string::npos && q.find("'Test_List'") == std::string::npos) sawParsedRows = true;
    check("sync writes structured priority-ordered parsed rows, not a payload string", sawParsedRows);
    bool nameStoredOnRawRow = false;
    for (auto const& q : CharacterDatabase.execCalls)
        if (q.find("REPLACE INTO `prio_cast_config`") != std::string::npos
            && q.find("'~5308'") != std::string::npos && q.find("'Test_List'") != std::string::npos) nameStoredOnRawRow = true;
    check("rotation name is stored atomically once on prio_cast_config, not repeated in parsed rows",
        GetStoredRotationName(player.GetGUID().GetCounter()) == "Test_List" && nameStoredOnRawRow);
    bool pairedTransaction = false;
    for (auto const& transaction : CharacterDatabase.committedTransactions)
    {
        bool raw = false, parsed = false;
        for (std::string const& statement : transaction)
        {
            raw = raw || statement.find("REPLACE INTO `prio_cast_config`") != std::string::npos;
            parsed = parsed || statement.find("INSERT INTO `prio_cast_config_parsed`") != std::string::npos;
        }
        pairedTransaction = pairedTransaction || (raw && parsed);
    }
    check("raw payload, name and compiled rows are submitted as one database transaction", pairedTransaction);
    // --- Test 51d2: an item row must keep its id in the parsed table. Saving it
    // as spell_id = 0 loses the item, and the trigger then has nothing to use.
    resetWorld(); resetPlayer(player);
    SendTaggedPCCommand(cmd, &h, "set Item_List ~i22829");
    bool itemRowStored = false;
    for (auto const& q : CharacterDatabase.execCalls)
        if (q.find("INSERT INTO `prio_cast_config_parsed`") != std::string::npos
            && q.find("`item_id`") != std::string::npos && q.find(", 22829,") != std::string::npos) itemRowStored = true;
    check("an item row persists its item id in the parsed table", itemRowStored);

    // The trigger must read it back from the parsed table, never the raw payload.
    // OnStartup establishes the compatibility marker; the reload path then
    // preloads. Without the marker the module refuses to preload at all.
    resetWorld();
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    CharacterDatabase.preloadRows = {{42, "~i22829"}};
    CharacterDatabase.preloadParsedRows = {{42, "1", "0", "22829", "0", "1", "0;", "0;"}};
    { PrioCastWorldScript worldScript; worldScript.OnAfterConfigLoad(true); }
    resetPlayer(player);
    player.items[22829] = 1;   // carried, so the row may fire
    simulateTrigger(player);
    check("a reloaded item row reaches the trigger from the parsed table",
          g_casts.empty() && player.itemUseCasts[22829] == 1);
    SendTaggedPCCommand(cmd, &h, "clear");
    bool sawDelete = false;
    for (auto const& q : CharacterDatabase.execCalls)
        if (q.find("DELETE FROM `prio_cast_config`") != std::string::npos) sawDelete = true;
    check("clear writes DELETE FROM prio_cast_config", sawDelete);
    resetWorld();

    // --- Test 51e: startup preload repopulates the mirror from the DB
    resetWorld();
    CharacterDatabase.preloadRows = {{424242, "~5308"}};
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    resetPlayer(player);
    simulateTrigger(player);   // player guid is 42 — not the preloaded row; expect nothing
    check("preloaded row for another character does not leak into this player's press", g_casts.empty());
    resetWorld();

    // --- Test 53: startup schema auto-create is issued at OnStartup and verified via SHOW TABLES
    CharacterDatabase.execCalls.clear();
    { PrioCastWorldScript worldScript; worldScript.OnAfterConfigLoad(false); }
    check("cold-start config hook does not touch the DB (create happens at OnStartup)",
          CharacterDatabase.execCalls.empty());
    CharacterDatabase.preloadRows = {{42, "~5308"}};
    CharacterDatabase.preloadParsedRows = {{42, "1", "5308", "0", "0", "1", "0;", "0;"}};
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    check("startup with a matching compatibility marker preserves current-format stored rotations",
          !CharacterDatabase.preloadRows.empty() && !CharacterDatabase.preloadParsedRows.empty());
    bool sawCreate = false;
    for (auto const& q : CharacterDatabase.execCalls)
        if (q.find("CREATE TABLE IF NOT EXISTS `prio_cast_config`") != std::string::npos) sawCreate = true;
    check("startup DDL issued for prio_cast_config", sawCreate);
    bool sawParsedCreate = false;
    for (auto const& q : CharacterDatabase.execCalls)
        if (q.find("CREATE TABLE IF NOT EXISTS `prio_cast_config_parsed`") != std::string::npos) sawParsedCreate = true;
    check("startup DDL issued for current structured parsed rows", sawParsedCreate);
    check("schema marked ready only after the verification query", CharacterDatabase.schemaReady);
    // reload path: preload happens again, DDL does NOT re-run, and the mirror is repopulated
    resetWorld();                          // fresh realm, table must be created at startup again
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    CharacterDatabase.execCalls.clear();   // everything from here on is the reload path
    CharacterDatabase.preloadRows = {{42, "~5308"}};   // retained raw view for .pc init
    CharacterDatabase.preloadRotationNames[42] = "Recovered_List";
    CharacterDatabase.preloadParsedRows = {{42, "1", "5308", "0", "0", "1", "0;", "0;"}};
    { PrioCastWorldScript worldScript; worldScript.OnAfterConfigLoad(true); }
    size_t createCount = 0;
    for (auto const& q : CharacterDatabase.execCalls)
        if (q.find("CREATE TABLE") != std::string::npos) ++createCount;
    check("reload re-preloads without re-running the DDL", createCount == 0);
    resetPlayer(player);                   // mirror was repopulated from preloadRows -> press works without a save
    simulateTrigger(player);
    check("reload preload repopulates the stored rotation (press evaluates it)",
          g_casts.size() == 1 && g_casts[0] == 5308);
    check("rotation name reloads from the raw configuration row", GetStoredRotationName(player.GetGUID().GetCounter()) == "Recovered_List");
    resetWorld();
    CharacterDatabase.preloadRows = {{42, "~5308"}}; // deliberately no parsed-table row
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    resetPlayer(player); simulateTrigger(player);
    check("raw-only database rows cannot run a rotation when the parsed row is absent",
        g_casts.empty() && !g_msgs.empty() && g_msgs[0].find("validated parsed entry") != std::string::npos);
    resetWorld();
    // failure path: CREATE denied (permissions) -> module keeps running, schema NOT marked ready
    CharacterDatabase.simulateSchemaCreationFailure = true;
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    check("auto-create failure leaves schema unverified (module still runs, nothing marked ready)",
          !CharacterDatabase.schemaReady);
    resetWorld();
    CharacterDatabase.missingSchemaColumns.insert("targets");
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    check("schema verification rejects a parsed table missing a required column", !DbEnsureSchema());
    resetWorld();

    // Compatibility metadata clears unknown or incompatible stored rotations, then preserves matching ones.
    stubConfig()->values.erase("PrioCast.Enabled");
    stubConfig()->values.erase("PrioCast.TriggerItemId");
    stubConfig()->values.erase("PrioCast.TriggerCarrierSpellId");
    stubConfig()->values.erase("PrioCast.TriggerItemAutoGrant");
    stubConfig()->values.erase("PrioCast.MaxEntries");
    stubConfig()->values.erase("PrioCast.MaxClientLogLevel");
    stubConfig()->values.erase("PrioCast.DisabledConditions");
    stubConfig()->values.erase("PrioCast.DisabledTargets");
    LoadPrioCastConfig();
    std::string const currentCompatibility = RotationCompatibilitySignature();
    check("rotation compatibility signature covers rule revision, protocol and every effective server setting",
        currentCompatibility.find("rules=") == 0
        && currentCompatibility.find(";protocol=" + std::to_string(PRIOCAST_PROTOCOL_VERSION)) != std::string::npos
        && currentCompatibility.find(";enabled=") != std::string::npos
        && currentCompatibility.find(";maxEntries=") != std::string::npos
        && currentCompatibility.find("maxClientLogLevel") == std::string::npos
        && currentCompatibility.find(";triggerItem=") != std::string::npos
        && currentCompatibility.find(";triggerCarrier=") != std::string::npos
        && currentCompatibility.find(";triggerItemAutoGrant=") != std::string::npos
        && currentCompatibility.find(";disabled=") != std::string::npos
        && currentCompatibility.find(";disabledTargets=") != std::string::npos);
    bool allSettingsChangeSignature = true;
    for (auto const& setting : std::vector<std::pair<std::string, std::string>>{
        { "PrioCast.Enabled", "0" }, { "PrioCast.MaxEntries", "7" },
        { "PrioCast.TriggerItemId", "60123" }, { "PrioCast.TriggerCarrierSpellId", "47322" },
        { "PrioCast.TriggerItemAutoGrant", "0" },
        { "PrioCast.DisabledConditions", "cp" },
        { "PrioCast.DisabledTargets", "pet" } })
    {
        stubConfig()->values[setting.first] = setting.second;
        LoadPrioCastConfig();
        allSettingsChangeSignature = allSettingsChangeSignature && RotationCompatibilitySignature() != currentCompatibility;
        stubConfig()->values.erase(setting.first);
        LoadPrioCastConfig();
    }
    check("each included effective server setting change alters the compatibility signature", allSettingsChangeSignature);
    stubConfig()->values["PrioCast.MaxClientLogLevel"] = "off";
    LoadPrioCastConfig();
    bool debugCapIgnored = RotationCompatibilitySignature() == currentCompatibility;
    stubConfig()->values.erase("PrioCast.MaxClientLogLevel");
    LoadPrioCastConfig();
    check("changing MaxClientLogLevel leaves the rotation compatibility signature unchanged", debugCapIgnored);

    std::string legacyLogMarker = currentCompatibility;
    size_t maxEntriesStart = legacyLogMarker.find(";maxEntries=");
    size_t maxEntriesEnd = legacyLogMarker.find(';', maxEntriesStart + 1);
    if (maxEntriesEnd != std::string::npos) legacyLogMarker.insert(maxEntriesEnd, ";maxClientLogLevel=2");
    resetWorld();
    CharacterDatabase.seedMetaMarker(legacyLogMarker);
    CharacterDatabase.preloadRows = {{42, "~5308"}};
    CharacterDatabase.preloadParsedRows = {{42, "1", "5308", "0", "0", "1", "0;", "0;"}};
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    bool oldDebugCapMarkerPreserved = !CharacterDatabase.preloadRows.empty()
        && GetStoredPayload(42) == "~5308" && CharacterDatabase.metaMarkerValue == currentCompatibility;
    for (auto const& transaction : CharacterDatabase.committedTransactions)
        for (auto const& statement : transaction)
            if (statement == "DELETE FROM `prio_cast_config`" || statement == "DELETE FROM `prio_cast_config_parsed`")
                oldDebugCapMarkerPreserved = false;
    check("removing the old MaxClientLogLevel fingerprint field updates the marker without wiping rotations", oldDebugCapMarkerPreserved);

    resetWorld();
    CharacterDatabase.metaMarkerPresent = false;
    CharacterDatabase.preloadRows = {{42, "~5308"}};
    CharacterDatabase.preloadParsedRows = {{42, "1", "5308", "0", "0", "1", "0;", "0;"}};
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    check("first startup without a marker submits deletion of unversioned raw and parsed rotations",
        CharacterDatabase.preloadRows.empty() && CharacterDatabase.preloadParsedRows.empty()
        && GetStoredPayload(42).empty() && CharacterDatabase.metaMarkerPresent
        && CharacterDatabase.metaMarkerValue == currentCompatibility);
    bool metaCreated = false, resetTransaction = false;
    for (auto const& q : CharacterDatabase.execCalls)
        if (q.find("CREATE TABLE IF NOT EXISTS `prio_cast_config_meta`") != std::string::npos) metaCreated = true;
    for (auto const& transaction : CharacterDatabase.committedTransactions)
    {
        bool raw = false, parsed = false, marker = false;
        for (auto const& statement : transaction)
        {
            raw = raw || statement == "DELETE FROM `prio_cast_config`";
            parsed = parsed || statement == "DELETE FROM `prio_cast_config_parsed`";
            marker = marker || statement.find("REPLACE INTO `prio_cast_config_meta`") != std::string::npos;
        }
        resetTransaction = resetTransaction || (raw && parsed && marker);
    }
    check("initial compatibility wipe and marker update are atomic and metadata schema is provisioned", metaCreated && resetTransaction);

    resetWorld();
    CharacterDatabase.metaMarkerPresent = false;
    CharacterDatabase.failBeginTransaction = true;
    CharacterDatabase.preloadRows = {{42, "~5308"}};
    CharacterDatabase.preloadParsedRows = {{42, "1", "5308", "0", "0", "1", "0;", "0;"}};
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    check("failed compatibility-reset transaction fails closed and does not preload old rotations",
        !CharacterDatabase.metaMarkerPresent && !CharacterDatabase.preloadRows.empty()
        && GetStoredPayload(42).empty() && !GetStoredParsedPayload(42));

    resetWorld();
    CharacterDatabase.preloadRows = {{42, "~5308"}};
    CharacterDatabase.preloadParsedRows = {{42, "1", "5308", "0", "0", "1", "0;", "0;"}};
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    check("matching protocol and execution settings preserve stored rotations", !CharacterDatabase.preloadRows.empty()
        && !CharacterDatabase.preloadParsedRows.empty() && GetStoredPayload(42) == "~5308");

    resetWorld();
    std::string olderProtocol = currentCompatibility;
    size_t protocolAt = olderProtocol.find(";protocol=");
    size_t protocolEnd = olderProtocol.find(';', protocolAt + 1);
    if (protocolAt != std::string::npos && protocolEnd != std::string::npos)
        olderProtocol.replace(protocolAt + 10, protocolEnd - (protocolAt + 10), "999");
    CharacterDatabase.seedMetaMarker(olderProtocol);
    CharacterDatabase.preloadRows = {{42, "~5308"}};
    CharacterDatabase.preloadParsedRows = {{42, "1", "5308", "0", "0", "1", "0;", "0;"}};
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    check("protocol change after module upgrade clears raw and parsed rotations", CharacterDatabase.preloadRows.empty()
        && CharacterDatabase.preloadParsedRows.empty() && CharacterDatabase.metaMarkerValue == currentCompatibility);

    resetWorld();
    CharacterDatabase.preloadRows = {{42, "~5308"}};
    CharacterDatabase.preloadParsedRows = {{42, "1", "5308", "0", "0", "1", "0;", "0;"}};
    { PrioCastWorldScript worldScript; worldScript.OnStartup(); }
    stubConfig()->values["PrioCast.DisabledConditions"] = "cp";
    LoadPrioCastConfig();
    { PrioCastWorldScript worldScript; worldScript.OnAfterConfigLoad(true); }
    check("rotation-affecting config reload submits a wipe and leaves the runtime cache empty",
        CharacterDatabase.preloadRows.empty() && CharacterDatabase.preloadParsedRows.empty()
        && GetStoredPayload(42).empty() && CharacterDatabase.metaMarkerValue == RotationCompatibilitySignature());
    resetWorld();
    stubConfig()->values.erase("PrioCast.Enabled");
    stubConfig()->values.erase("PrioCast.TriggerItemId");
    stubConfig()->values.erase("PrioCast.TriggerItemAutoGrant");
    stubConfig()->values.erase("PrioCast.MaxEntries");
    stubConfig()->values.erase("PrioCast.MaxClientLogLevel");
    stubConfig()->values.erase("PrioCast.DisabledConditions");
    stubConfig()->values.erase("PrioCast.DisabledTargets");
    LoadPrioCastConfig();

    // --- Test 52: probe passes but the real cast reports NO_POWER -> forensic dump path, falls through
    resetWorld(); resetPlayer(player);
    g_forcedCast[7384] = SPELL_FAILED_NO_POWER;
    regSpell(20662);
    player.known.insert(20662);
    SendTaggedPCCommand(cmd, &h, "debug verbose");
    g_msgs.clear();
    press(h, player, "~7384||~5308");
    check("no-power cast failure falls through to next entry", g_casts.size() == 2 && g_casts[0] == 7384 && g_casts[1] == 5308);
    check("fall-through after cast failure is not silent about why",
          std::any_of(g_msgs.begin(), g_msgs.end(), [](std::string const& m) { return m.find("cast failed (NO_POWER)") != std::string::npos; }));
    resetWorld();

    // --- Test 41: client-only specs (focus etc.) are removed -> fail closed; unknown spec -> fail closed
    resetWorld(); resetPlayer(player);
    press(h, player, "[@focus]~12294|~5308");
    check("removed client spec [@focus] -> entry skipped (fail closed)", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[@mouseover]~12294|~5308");
    check("removed client spec [@mouseover] -> entry skipped (fail closed)", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[@arena2]~12294|~5308");
    check("removed client spec [@arena2] -> entry skipped (fail closed)", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[@focus]~12294");
    check("removed client spec, no fallback -> nothing cast", g_casts.empty());
    resetWorld();
    press(h, player, "[@dudspec]~12294|~5308");
    check("unknown @spec -> entry skipped (fail closed)", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[@banana]~12294");
    check("unknown @spec, no fallback -> nothing cast", g_casts.empty());
    resetWorld();
    press(h, player, "[no@pet]~12294|~5308");
    check("[no@pet] is not valid (no negated specs) -> fallback", g_casts.size() == 1 && g_casts[0] == 5308);

    // --- Test 37: item count
    resetWorld(); resetPlayer(player);
    player.items[5512] = 3;    // healthstone x3
    press(h, player, "[item:#5512>=2]~12294|~5308");
    check("item:#5512>=2 passes with 3 stones", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[item:#5512>=4]~12294|~5308");
    check("item:#5512>=4 fails with 3 stones", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[item:#5512]~12294|~5308");
    check("bare item ref means >=1", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[item:#5512>2]~12294|~5308");
    check("item greater-than comparator compares the actual count", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[item:#5512<3]~12294|~5308");
    check("item less-than comparator rejects a count equal to the threshold", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[item:#5512<=3]~12294|~5308");
    check("item less-than-or-equal comparator compares the actual count", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[item:#5512==3]~12294|~5308");
    check("item double-equals comparator checks exact count", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    press(h, player, "[item:#5512=1]~12294|~5308");
    check("item equals comparator does not treat the threshold as a minimum", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    press(h, player, "[item:#5512==1]~12294|~5308");
    check("item double-equals comparator does not treat the threshold as a minimum", g_casts.size() == 1 && g_casts[0] == 5308);

    // --- Test 38: unit-state checks default to @target, with explicit @self available.
    Unit rootedTarget; rootedTarget.hostile = true;
    resetWorld(); resetPlayer(player);
    rootedTarget.unitState = UNIT_STATE_STUNNED; player.sel = &rootedTarget;
    press(h, player, "[stunned]~12294|~5308");
    check("stunned defaults to the target", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player);
    player.unitState = UNIT_STATE_STUNNED;
    press(h, player, "[stunned(@self)]~12294|~5308");
    check("stunned(@self) inspects the player", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player); rootedTarget.unitState = 0; player.sel = &rootedTarget;
    resetWorld();
    player.sel->unitState = 0; player.sel->isPlayerUnit = true;
    press(h, player, "[isplayer(@target)]~12294|~5308");
    check("isplayer(@target) passes on a player target", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.moving = true;
    press(h, player, "[moving]~12294|~5308");
    check("moving passes while moving", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.moving = false; player.sel->moving = true;
    press(h, player, "[moving(@target)]~12294|~5308");
    check("moving(@target) passes when target moves", g_casts.size() == 1 && g_casts[0] == 12294);
    player.sel = nullptr;

    // Rooted and all crowd-control checks default to the selected target.
    resetWorld(); resetPlayer(player); rootedTarget.unitState = UNIT_STATE_ROOT; player.sel = &rootedTarget;
    press(h, player, "[rooted]~12294|~5308");
    check("rooted defaults to @target", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player); rootedTarget.unitState = 0; player.unitState = UNIT_STATE_ROOT;
    press(h, player, "[rooted(@self)]~12294|~5308");
    check("rooted accepts an explicit @self spec", g_casts.size() == 1 && g_casts[0] == 12294);
    struct MechanicCheck { char const* expression; uint64 mechanic; };
    MechanicCheck const mechanicChecks[] = {
        { "slowed(@target)", 1ULL << MECHANIC_SNARE },
        { "slowed(@target)", 1ULL << MECHANIC_DAZE },
        { "incapacitated(@target)", 1ULL << MECHANIC_POLYMORPH },
        { "incapacitated(@target)", 1ULL << MECHANIC_FREEZE },
        { "disoriented(@target)", 1ULL << MECHANIC_DISORIENTED },
        { "feared(@target)", 1ULL << MECHANIC_FEAR },
        { "silenced(@target)", 1ULL << MECHANIC_SILENCE },
        { "disarmed(@target)", 1ULL << MECHANIC_DISARM },
        { "horrored(@target)", 1ULL << MECHANIC_HORROR },
    };
    for (MechanicCheck const& checkCase : mechanicChecks)
    {
        resetWorld(); resetPlayer(player); rootedTarget.hostile = true;
        rootedTarget.auraMechanicMask = checkCase.mechanic; player.sel = &rootedTarget;
        std::string rotation = "[" + std::string(checkCase.expression) + "]~12294|~5308";
        press(h, player, rotation.c_str());
        std::string checkName = std::string(checkCase.expression) + " detects its matching aura mechanic";
        check(checkName.c_str(), g_casts.size() == 1 && g_casts[0] == 12294);
    }
    resetWorld(); resetPlayer(player); rootedTarget.hostile = true; rootedTarget.auraMechanicMask = 0;
    rootedTarget.auras.clear(); rootedTarget.auras.insert(20511); player.sel = &rootedTarget;
    press(h, player, "[feared(@target)]~12294|~5308");
    check("feared detects Intimidating Shout's directly targeted cowering aura", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player); player.auraMechanicMask = 1ULL << MECHANIC_SNARE; rootedTarget.hostile = true; player.sel = &rootedTarget;
    press(h, player, "[slowed(@self)]~12294|~5308");
    check("slowed accepts an explicit @self unit", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld(); resetPlayer(player); rootedTarget.hostile = true; player.sel = &rootedTarget;
    press(h, player, "[slowed(@target)]~12294|~5308");
    check("slowed is false without a snare or daze mechanic", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld(); resetPlayer(player); rootedTarget.hostile = true; rootedTarget.auras.insert(33786); player.sel = &rootedTarget;
    press(h, player, "[cycloned(@target)]~12294|~5308");
    check("cycloned detects the Cyclone aura", g_casts.size() == 1 && g_casts[0] == 12294);

    // Raid bosses can be marked with BOSS_MOB even when the rank is not WORLDBOSS.
    resetWorld(); resetPlayer(player);
    Creature raidBoss; raidBoss.creatureTemplate.type_flags = CREATURE_TYPE_FLAG_BOSS_MOB;
    player.sel = &raidBoss;
    press(h, player, "[isboss(@target)]~12294|~5308");
    check("isboss detects raid bosses marked as BOSS_MOB", g_casts.size() == 1 && g_casts[0] == 12294);
    player.sel = nullptr;
    resetWorld(); resetPlayer(player);
    Creature worldBoss; worldBoss.creatureTemplate.rank = CREATURE_ELITE_WORLDBOSS;
    player.sel = &worldBoss;
    press(h, player, "[isboss(@target)]~12294|~5308");
    check("isboss detects world-boss rank", g_casts.size() == 1 && g_casts[0] == 12294);
    player.sel = nullptr;

    // casting is the unified active-spell check for both spell slots, with an optional case-insensitive name filter.
    resetWorld(); resetPlayer(player);
    SpellInfo fearInfo; fearInfo.Id = 990001; fearInfo.SpellName[0] = "Fear"; g_spellInfos[fearInfo.Id] = fearInfo;
    Unit castingTarget; player.sel = &castingTarget;
    Spell genericFear(&castingTarget, &g_spellInfos[fearInfo.Id], TRIGGERED_NONE, ObjectGuid::Empty);
    castingTarget.currentSpell = &genericFear;
    press(h, player, "[casting(@target):Fear]~12294|~5308");
    check("casting spell-name filter matches a generic cast", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel = &castingTarget; castingTarget.currentSpell = &genericFear;
    press(h, player, "[casting(@target):fEaR]~12294|~5308");
    check("casting spell-name matching is case-insensitive", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel = &castingTarget; castingTarget.currentSpell = &genericFear;
    press(h, player, "[casting(@target):Shadow Bolt]~12294|~5308");
    check("casting name filter rejects a different active spell", g_casts.size() == 1 && g_casts[0] == 5308);
    resetWorld();
    player.sel = &castingTarget; castingTarget.currentSpell = &genericFear;
    press(h, player, "[casting(@target)]~12294|~5308");
    check("unfiltered casting matches a generic cast", g_casts.size() == 1 && g_casts[0] == 12294);
    Spell channeledFear(&castingTarget, &g_spellInfos[fearInfo.Id], TRIGGERED_NONE, ObjectGuid::Empty);
    resetWorld();
    player.sel = &castingTarget; castingTarget.currentSpell = nullptr; castingTarget.channeledSpell = &channeledFear;
    press(h, player, "[casting(@target):Fear]~12294|~5308");
    check("casting spell-name filter matches a channeled spell", g_casts.size() == 1 && g_casts[0] == 12294);
    resetWorld();
    player.sel = &castingTarget; castingTarget.channeledSpell = &channeledFear;
    press(h, player, "[casting(@target)]~12294|~5308");
    check("unfiltered casting includes channeled spells", g_casts.size() == 1 && g_casts[0] == 12294);
    castingTarget.currentSpell = nullptr; castingTarget.channeledSpell = nullptr; player.sel = nullptr;

    {
        bool valid = true;
        auto groups = PrioCast::Conditions::ParseGroups("[hp<50,bad]", {}, &valid);
        check("condition parser rejects a partially valid group rather than dropping unknown atoms", !valid && groups.empty());
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[hp>1e999]", {}, &valid);
        check("condition parser rejects non-finite numeric values", !valid && groups.empty());
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[hp<50]", {}, &valid);
        check("valid condition group remains accepted", valid && groups.size() == 1);
        for (std::string const& malformed : { "combat>1", "stealth:extra", "exists:target", "hp", "distance", "aura(@target)", "item", "ready", "targeting", "battleground(@self)", "@unit", "@unitguid", "exists(@unit)", "exists(@unitguid)" })
        {
            valid = true;
            groups = PrioCast::Conditions::ParseGroups("[" + malformed + "]", {}, &valid);
            std::string checkName = "condition parser rejects malformed shape: " + malformed;
            check(checkName.c_str(), !valid && groups.empty());
        }
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[mounted(@pet),swimming(@target),underwater,pvp(@self)]", {}, &valid);
        check("world-state conditions accept optional unit specs and default to self", valid && groups.size() == 1
            && PrioCast::Conditions::FormatAtom(groups[0][0]) == "mounted(@pet)"
            && PrioCast::Conditions::FormatAtom(groups[0][1]) == "swimming(@target)"
            && PrioCast::Conditions::FormatAtom(groups[0][2]) == "underwater(@self)"
            && PrioCast::Conditions::FormatAtom(groups[0][3]) == "pvp(@self)");
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[distance(@target,@self)<10]", {}, &valid);
        check("distance accepts ordered explicit unit arguments", valid && groups.size() == 1);
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[distance(,@self)<10,aura(,@self):Rend>=1]", {}, &valid);
        check("optional second unit arguments can be supplied while the first slot uses its default", valid && groups.size() == 1
            && groups[0][0].hasArg2 && groups[0][1].hasArg3);
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[nocombat]", {}, &valid);
        check("removed no-prefix condition aliases are rejected", !valid && groups.empty());
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[unitdistance(@target)<10]", {}, &valid);
        check("removed unitdistance spelling is rejected", !valid && groups.empty());
        for (std::string const& removed : { "aurastacks(@target):Rend", "auratimeleft(@target):Rend", "dispel(@target)", "cleanse(@target)", "purge(@target)", "melee(@target)", "rage>10", "energy>10", "focus>10", "runicpower>10", "channeling", "@player", "targeters(hostile,@self)>=1", "targeters(friendly,@self)>=1" })
        {
            valid = true;
            groups = PrioCast::Conditions::ParseGroups("[" + removed + "]", {}, &valid);
            std::string checkName = "removed spelling is rejected: " + removed;
            check(checkName.c_str(), !valid && groups.empty());
        }
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[aura(@target):Rend,power(@target)>10,powerpct<50,mana(@target)>100,manapct(@target)<30,rooted(@target),incapacitated(@self),disoriented,feared(@target),silenced,disarmed,cycloned,horrored]", {}, &valid);
        check("canonical aura-stack, resource-spec, and optional unit-state syntax parses", valid && groups.size() == 1);
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[slowed]", {}, &valid);
        check("slowed defaults to the selected target", valid && groups.size() == 1
            && PrioCast::Conditions::FormatAtom(groups[0][0]) == "slowed(@target)");
        bool diagnosticQueriesParse = true;
        for (std::string const& query : { "power", "power(@target)", "hp", "distance(@unitguid(ABCD),@self)", "enemies(8)", "alliesinfront(8,@pet)", "harmers(@self)", "helpers(@self)", "aura(@target):Rend", "auratime(@target):Rend", "item:#5512" })
        {
            bool queryValid = true;
            auto queryGroups = PrioCast::Conditions::ParseGroups("[" + query + "<=1000000000]", {}, &queryValid);
            diagnosticQueriesParse = diagnosticQueriesParse && queryValid && queryGroups.size() == 1 && queryGroups[0].size() == 1;
        }
        check("bare numeric diagnostic queries parse with optional unit specs", diagnosticQueriesParse);
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[candispel(@target):Abolish Disease,candispel(@pet):Cleanse,candispel:Purge]", {}, &valid);
        check("candispel accepts named spells with optional unit specs and target defaults", valid && groups.size() == 1
            && PrioCast::Conditions::FormatAtom(groups[0][0]) == "candispel(@target):Abolish Disease"
            && PrioCast::Conditions::FormatAtom(groups[0][1]) == "candispel(@pet):Cleanse"
            && PrioCast::Conditions::FormatAtom(groups[0][2]) == "candispel(@target):Purge");
        for (std::string const& removedType : { "Magic", "Disease", "Curse", "Poison", "Enrage" })
        {
            valid = true;
            groups = PrioCast::Conditions::ParseGroups("[candispel(@target):" + removedType + "]", {}, &valid);
            std::string checkName = "candispel rejects removed type argument: " + removedType;
            check(checkName.c_str(), !valid && groups.empty());
        }
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[aura(@self):Shadow Trance,auratime(@self):Shadow Trance>1]", {}, &valid);
        check("aura and auratime preserve multi-word aura names", valid && groups.size() == 1 && groups[0].size() == 2
            && PrioCast::Conditions::FormatAtom(groups[0][0]) == "aura(@self):shadow trance"
            && PrioCast::Conditions::FormatAtom(groups[0][1]) == "auratime(@self):shadow trance>1");
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[candispel(@target):Abolish Disease]", {}, &valid);
        check("candispel accepts and preserves a specific multi-word dispel spell", valid && groups.size() == 1
            && PrioCast::Conditions::FormatAtom(groups[0][0]) == "candispel(@target):Abolish Disease");
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[candispel(@target):]", {}, &valid);
        check("candispel rejects an empty spell reference", !valid && groups.empty());
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[casting(@target):Fear]", {}, &valid);
        check("casting accepts a selected-unit spell-name filter", valid && groups.size() == 1
            && PrioCast::Conditions::FormatAtom(groups[0][0]) == "casting(@target):Fear");
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[casting(@target):Fear Ward]", {}, &valid);
        check("casting accepts multi-word spell names", valid && groups.size() == 1
            && PrioCast::Conditions::FormatAtom(groups[0][0]) == "casting(@target):Fear Ward");
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[casting(@target):]", {}, &valid);
        check("casting rejects an empty spell-name filter", !valid && groups.empty());
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[helpers(@self,8)>=2]", {}, &valid);
        check("helpers rejects a second unit argument", !valid && groups.empty());
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[targeters(harm,@self)>=2]", {}, &valid);
        check("removed targeters field is rejected", !valid && groups.empty());
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[enemies(50)>0,alliesinfront(50)>=1]", {}, &valid);
        check("unit-count radii accept the new 50-yard maximum", valid && groups.size() == 1);
        valid = true;
        groups = PrioCast::Conditions::ParseGroups("[enemies(51)>0]", {}, &valid);
        check("unit-count radii above 50 yards are rejected", !valid && groups.empty());
        uint32 entries = 0, invalidRows = 0, nonRotationRows = 0;
        uint64 guid = 900002;
        auto result = SavePayloadFromWire(guid, "[hp<50,bad]~5308|~12294", "Strict", MAX_PAYLOAD, entries, invalidRows, nonRotationRows);
        check("wire save drops the full malformed row but retains later valid rows",
            result == SaveResult::Ok && entries == 1 && invalidRows == 1
            && GetStoredParsedPayload(guid) && GetStoredParsedPayload(guid)->entries.size() == 1);
        ClearPayload(guid);
    }
    {
        uint32 entries = 0, invalidRows = 0, nonRotationRows = 0;
        uint64 guid = 900001;
        auto saved = SavePayloadFromWire(guid, "~5308", "Previous", MAX_PAYLOAD, entries, invalidRows, nonRotationRows);
        CharacterDatabase.failBeginTransaction = true;
        auto failed = SavePayloadFromWire(guid, "~12294", "Replacement", MAX_PAYLOAD, entries, invalidRows, nonRotationRows);
        ClearPayload(guid);
        check("database transaction setup failure leaves the previous rotation cache intact",
            saved == SaveResult::Ok && failed == SaveResult::PersistenceFailure
            && GetStoredPayload(guid) == "~5308" && GetStoredRotationName(guid) == "Previous");
        CharacterDatabase.failBeginTransaction = false;
        ClearPayload(guid);
    }
    {
        uint32 key = player.GetGUID().GetCounter();
        g_chunkUploads[key] = ChunkUpload{};
        g_lastUploadStartMs[key] = MilliNow();
        g_evalRate[key] = { MilliNow(), 1 };
        g_notifyGate[key] = MilliNow();
        CleanupPlayerTransientState(key);
        check("logout cleanup removes upload, cooldown, evaluation, and notification transient state",
            !g_chunkUploads.count(key) && !g_lastUploadStartMs.count(key) && !g_evalRate.count(key) && !g_notifyGate.count(key));
    }

    // Exercise every documented condition field through the debug evaluator against a controlled world.
    freeWorld(); resetWorld(); resetPlayer(player);
    player.maxPower = 100; player.power = 80; player.powerType = POWER_RAGE;
    player.mounted = true; player.inWater = true; player.underWater = true; player.pvpFlag = true;
    player.auras.insert(2457); player.auras.insert(1784);
    player.comboPoints = 4;
    MapStub debugMap; debugMap.bgArena = true; player.map = &debugMap;
    auto* matrixTarget = new Creature();
    matrixTarget->guid.raw = 0xF13000000000ABCDULL; g_guidRegistry[matrixTarget->guid.raw] = matrixTarget; g_worldUnits.push_back(matrixTarget);
    matrixTarget->name = "Matrix Target"; matrixTarget->hostile = true; matrixTarget->alive = true;
    matrixTarget->isPlayerUnit = true; matrixTarget->x = 3.0f; matrixTarget->y = 4.0f; matrixTarget->z = 12.0f;
    matrixTarget->ori = 0.0f; matrixTarget->hpPct = 80.0f; matrixTarget->level = 80;
    matrixTarget->powerType = POWER_MANA; matrixTarget->power = 75; matrixTarget->maxPower = 100;
    matrixTarget->creatureTemplate.rank = CREATURE_ELITE_WORLDBOSS;
    matrixTarget->victim = &player;
    matrixTarget->unitState = UNIT_STATE_ROOT | UNIT_STATE_STUNNED;
    matrixTarget->auraMechanicMask = (1ULL << MECHANIC_SNARE) | (1ULL << MECHANIC_DAZE)
        | (1ULL << MECHANIC_KNOCKOUT) | (1ULL << MECHANIC_POLYMORPH) | (1ULL << MECHANIC_SLEEP)
        | (1ULL << MECHANIC_FREEZE) | (1ULL << MECHANIC_SAPPED) | (1ULL << MECHANIC_DISORIENTED)
        | (1ULL << MECHANIC_FEAR) | (1ULL << MECHANIC_SILENCE) | (1ULL << MECHANIC_DISARM)
        | (1ULL << MECHANIC_HORROR);
    matrixTarget->moving = true;
    matrixTarget->auras.insert(13655); matrixTarget->auras.insert(33786);
    matrixTarget->auraStacks[13655] = 3; matrixTarget->myAuraStacks[13655] = 3;
    matrixTarget->auraDurations[13655] = 3000; matrixTarget->auraCasters[13655] = player.GetGUID().GetCounter();
    player.sel = matrixTarget; player.comboTarget = matrixTarget;
    Unit* matrixEnemy = mkUnit(true, 2.0f, 0.0f); matrixEnemy->victim = matrixTarget;
    Unit* matrixAlly = mkUnit(false, 1.0f, 0.0f); matrixAlly->victim = &player;
    Unit* deadDummy = mkUnit(false, 100.0f, 100.0f, false); deadDummy->name = "DeadDummy";
    Unit* matrixPet = mkUnit(false, 100.0f, 0.0f); player.pet = matrixPet;
    // Hearthstone is worn, so it counts once through the equipment slot. It is
    // not also duplicated into the bags: the real GetItemCount spans both, and a
    // worn unique item has no bag copy.
    player.equipped[13] = 6948;          // trinket slot
    player.dispellableAuras.push_back({ false, false, DISPEL_DISEASE, 1, 1 });
    Spell matrixCast(matrixTarget, sSpellMgr->GetSpellInfo(13655), TRIGGERED_NONE, ObjectGuid::Empty);
    matrixTarget->currentSpell = &matrixCast;
    struct DebugSignatureCase { char const* expression; char const* expected; };
    std::vector<DebugSignatureCase> debugSignatures = {
        {"combat", "true"}, {"mounted(@self)", "true"}, {"swimming(@self)", "true"}, {"underwater(@self)", "true"},
        {"pvp(@self)", "true"}, {"stealth", "true"}, {"pet", "true"}, {"battleground", "true"},
        {"exists(@target)", "true"}, {"dead(@unit(DeadDummy))", "true"}, {"help(@self)", "true"}, {"help(@target)", "false"},
        {"harm(@target)", "true"}, {"moving(@target)", "true"}, {"class:DRUID", "false"}, {"isplayer(@target)", "true"}, {"isboss(@target)", "true"},
        {"level(@target)>=80", "true"}, {"stance:1", "true"}, {"stance:battle", "true"},
        {"rooted(@target)", "true"}, {"slowed(@target)", "true"}, {"stunned(@target)", "true"},
        {"incapacitated(@target)", "true"}, {"disoriented(@target)", "true"}, {"feared(@target)", "true"},
        {"silenced(@target)", "true"}, {"disarmed(@target)", "true"}, {"cycloned(@target)", "true"}, {"horrored(@target)", "true"},
        {"hp(@target)<90", "true"}, {"power(@self)>7", "true"}, {"power(@target)>=75", "true"},
        {"powerpct(@target)>=75", "true"}, {"mana(@target)>70", "true"}, {"manapct(@target)>=75", "true"}, {"cp(@target)>=4", "true"},
        {"distance(@target,@self)=5", "true"}, {"distance3d(@target,@self)>12", "true"},
        {"behind(@target)", "true"}, {"infront(@self)", "true"}, {"infront(@target)", "false"},
        {"enemies(8)>0", "true"}, {"enemies(8,@target)>0", "true"}, {"allies(8)>0", "true"}, {"allies(8,@self)>0", "true"},
        {"enemiesinfront(8)>0", "true"}, {"alliesinfront(8)>0", "true"},
        {"harmers(@self)>0", "true"}, {"helpers(@self)>0", "true"},
        {"targeting(@target,@self)", "true"}, {"targeting(@self,@target)", "true"},
        {"targeting(@targettarget,@target)", "true"}, {"targeting(@targettargettarget,@self)", "true"},
        {R"(targeting(@unit("Matrix Target"),@self))", "true"}, {"targeting(@unitguid(F13000000000ABCD),@self)", "true"},
        {"casting(@target)", "true"}, {"casting(@target):Rend", "true"},
        {"aura:Rend>=2", "true"}, {"aura(@target,@self):Rend>=3", "true"},
        {"auratime:Rend>2", "true"}, {"auratime(@target,@self):Rend>=3", "true"},
        {"ready:Mortal Strike", "true"}, {"usable:Mortal Strike", "true"},
        {"candispel(@self):Abolish Disease", "true"}, {"item:6948>=1", "true"},
        {"isequipped:#6948", "true"}, {"isequipped:Not Equipped", "false"},
    };
    for (DebugSignatureCase const& test : debugSignatures)
    {
        std::string const result = EvaluateConditionForDebug(&player, test.expression);
        std::string const label = std::string("debug expected result: ") + test.expression + " (got " + result + ", expected " + test.expected + ")";
        check(label.c_str(), result == test.expected);
        std::string const negatedExpression = "!" + std::string(test.expression);
        std::string const negatedResult = EvaluateConditionForDebug(&player, negatedExpression);
        std::string const expectedNegated = std::string(test.expected) == "true" ? "false" : "true";
        std::string const negatedLabel = "debug negation result: " + negatedExpression + " (got " + negatedResult + ", expected " + expectedNegated + ")";
        check(negatedLabel.c_str(), negatedResult == expectedNegated);
    }
    Player classTarget;
    classTarget.classId = 11; classTarget.name = "Druid Target"; player.sel = &classTarget;
    check("raw class diagnostic returns the selected target's class by default", EvaluateConditionForDebug(&player, "class") == "Druid");
    check("raw class diagnostic accepts an explicit @target selector", EvaluateConditionForDebug(&player, "class(@target)") == "Druid");
    check("raw class diagnostic accepts an explicit @self selector", EvaluateConditionForDebug(&player, "class(@self)") == "Warrior");
    check("class:DRUID defaults to and matches the selected player", EvaluateConditionForDebug(&player, "class:DRUID") == "true");
    check("class(@target):DRUID accepts an explicit unit spec", EvaluateConditionForDebug(&player, "class(@target):DRUID") == "true");
    check("class(@self):WARRIOR checks the caster when explicitly selected", EvaluateConditionForDebug(&player, "class(@self):WARRIOR") == "true");
    struct ClassTokenCase { char const* token; uint8 classId; };
    ClassTokenCase const classTokens[] = {
        { "WARRIOR", 1 }, { "PALADIN", 2 }, { "HUNTER", 3 }, { "ROGUE", 4 }, { "PRIEST", 5 },
        { "DEATHKNIGHT", 6 }, { "SHAMAN", 7 }, { "MAGE", 8 }, { "WARLOCK", 9 }, { "DRUID", 11 },
    };
    bool allClassTokensMatch = true;
    for (ClassTokenCase const& classCase : classTokens)
    {
        classTarget.classId = classCase.classId;
        allClassTokensMatch = allClassTokensMatch
            && EvaluateConditionForDebug(&player, std::string("class:") + classCase.token) == "true";
    }
    check("class condition maps all ten WotLK class tokens to their player class IDs", allClassTokensMatch);
    classTarget.classId = 6;
    check("raw class diagnostic returns the Death Knight display name", EvaluateConditionForDebug(&player, "class") == "Death Knight");
    check("class condition accepts the DEATHKNIGHT class token", EvaluateConditionForDebug(&player, "class:DEATHKNIGHT") == "true");
    check("class condition accepts the DEATH_KNIGHT alias", EvaluateConditionForDebug(&player, "class:DEATH_KNIGHT") == "true");
    Player classTargetTarget, classTargetTargetTarget, classPet, classPetTarget, classGuidTarget, classNamedTarget;
    for (Player* unit : { &classTarget, &classTargetTarget, &classTargetTargetTarget, &classPet, &classPetTarget, &classGuidTarget, &classNamedTarget })
        unit->classId = 11;
    classTarget.sel = &classTargetTarget;
    classTargetTarget.sel = &classTargetTargetTarget;
    Unit* savedClassTestPet = player.pet;
    player.pet = &classPet; classPet.sel = &classPetTarget;
    classNamedTarget.name = "Tank";
    classGuidTarget.guid.raw = 0xF13000000000ABCEULL;
    g_guidRegistry[classGuidTarget.guid.raw] = &classGuidTarget;
    Player* savedNamedTank = namedTank; namedTank = &classNamedTarget;
    player.sel = &classTarget;
    struct ClassSpecCase { char const* spec; char const* token; };
    ClassSpecCase const classSpecCases[] = {
        { "@self", "WARRIOR" }, { "@target", "DRUID" }, { "@targettarget", "DRUID" },
        { "@targettargettarget", "DRUID" }, { "@pet", "DRUID" }, { "@pettarget", "DRUID" },
        { "@unit(Tank)", "DRUID" }, { "@unitguid(F13000000000ABCE)", "DRUID" },
    };
    bool everyClassSpecPasses = true;
    for (ClassSpecCase const& specCase : classSpecCases)
        everyClassSpecPasses = everyClassSpecPasses
            && EvaluateConditionForDebug(&player, std::string("class(") + specCase.spec + "):" + specCase.token) == "true";
    check("class condition resolves all eight documented server-side @spec selectors", everyClassSpecPasses);
    namedTank = savedNamedTank;
    player.pet = savedClassTestPet;
    classTarget.classId = 3;
    check("class condition returns false when the selected player's class differs", EvaluateConditionForDebug(&player, "class:DRUID") == "false");
    classTarget.classId = 11; player.sel = &classTarget; g_casts.clear();
    press(h, player, "[class:DRUID]~12294|~5308");
    check("rotation class:DRUID passes for the selected druid", g_casts.size() == 1 && g_casts[0] == 12294);
    classTarget.classId = 3; g_casts.clear();
    press(h, player, "[class:DRUID]~12294|~5308");
    check("rotation class:DRUID skips a selected non-druid", g_casts.size() == 1 && g_casts[0] == 5308);
    classTarget.classId = 11;
    player.sel = matrixTarget;
    check("class condition returns false for a creature rather than a player", EvaluateConditionForDebug(&player, "class:DRUID") == "false");
    check("raw class diagnostic clearly reports when the resolved subject is not a player", EvaluateConditionForDebug(&player, "class") == "not a player (no class)");
    Unit* savedCreatureVictim = matrixTarget->victim;
    matrixTarget->victim = &classTarget;
    check("class condition returns false when an explicit spec resolves to a creature", EvaluateConditionForDebug(&player, "class(@target):DRUID") == "false");
    matrixTarget->victim = savedCreatureVictim;
    bool invalidClassValid = true;
    PrioCast::Conditions::ParseGroups("[class:EVOKER]", {}, &invalidClassValid);
    check("unknown class tokens are rejected by the condition parser", !invalidClassValid);
    bool classFormatValid = false;
    auto classFormatGroups = PrioCast::Conditions::ParseGroups("[class:DRUID]", {}, &classFormatValid);
    check("class condition serialisation preserves its default @target selector and class token",
        classFormatValid && !classFormatGroups.empty() && !classFormatGroups[0].empty()
        && PrioCast::Conditions::FormatAtom(classFormatGroups[0][0]) == "class(@target):druid");
    std::unordered_set<std::string> coveredConditionFields;
    for (DebugSignatureCase const& test : debugSignatures)
    {
        bool signatureValid = false;
        auto signatureGroups = PrioCast::Conditions::ParseGroups("[" + std::string(test.expression) + "]", {}, &signatureValid);
        if (signatureValid)
            for (PrioCast::Conditions::Atom const& atom : signatureGroups[0])
                coveredConditionFields.insert(atom.field);
    }
    bool coversEveryCondition = true;
    for (std::string_view name : PrioCast::Conditions::CONDITION_NAMES)
        if (!coveredConditionFields.count(std::string(name))) coversEveryCondition = false;
    check("debug signature matrix includes every one of the canonical condition fields", coversEveryCondition);
    check("debug OR serialization evaluates true when stance is true even if mounted is false",
        EvaluateConditionForDebug(&player, "[stance:1][mounted]") == "true");
    check("debug target-spec query returns its resolved dummy name", EvaluateConditionForDebug(&player, "@target") == "Matrix Target");

    // Compare each numeric signature's actual dummy value against thresholds on both sides and at equality.
    auto checkComparators = [&](std::string const& prefix, double actual)
    {
        char const* operators[] = { ">", ">=", "<", "<=", "=", "==", "!=" };
        for (double threshold : { actual - 1.0, actual, actual + 1.0 })
            for (char const* op : operators)
            {
                bool expected = false;
                if (std::strcmp(op, ">") == 0) expected = actual > threshold;
                else if (std::strcmp(op, ">=") == 0) expected = actual >= threshold;
                else if (std::strcmp(op, "<") == 0) expected = actual < threshold;
                else if (std::strcmp(op, "<=") == 0) expected = actual <= threshold;
                else if (std::strcmp(op, "=") == 0 || std::strcmp(op, "==") == 0) expected = actual == threshold;
                else expected = actual != threshold;
                std::ostringstream condition;
                condition << prefix << op << std::setprecision(8) << threshold;
                std::string const result = EvaluateConditionForDebug(&player, condition.str());
                std::string const label = "debug numeric signature comparator: " + condition.str();
                check(label.c_str(), result == (expected ? "true" : "false"));
            }
    };
    checkComparators("hp(@target)", 80.0);
    checkComparators("level(@target)", 80.0);
    checkComparators("power(@target)", 75.0);
    checkComparators("powerpct(@target)", 75.0);
    checkComparators("mana(@target)", 75.0);
    checkComparators("manapct(@target)", 75.0);
    checkComparators("cp(@target)", 4.0);
    checkComparators("distance(@target,@self)", 5.0);
    checkComparators("distance3d(@target,@self)", 13.0);
    checkComparators("enemies(8,@self)", 2.0);
    checkComparators("allies(8,@self)", 1.0);
    checkComparators("enemiesinfront(8,@self)", 2.0);
    checkComparators("alliesinfront(8,@self)", 1.0);
    checkComparators("harmers(@self)", 1.0);
    checkComparators("helpers(@self)", 1.0);
    checkComparators("aura(@target):Rend", 3.0);
    checkComparators("auratime(@target):Rend", 3.0);
    checkComparators("item:#6948", 1.0);

    // Exhaustive selector/signature matrix: every server-side @spec in every
    // unit-bearing signature, including all ordered targeting() selector pairs.
    freeWorld(); resetWorld(); resetPlayer(player);
    player.maxPower = 100; player.power = 80; player.powerType = POWER_MANA;
    player.hpPct = 100; player.level = 80; player.comboPoints = 4;
    player.x = 0; player.y = 0; player.z = 0; player.ori = 0;
    player.mounted = true; player.inWater = true; player.underWater = true; player.pvpFlag = true; player.moving = true;
    player.unitState = UNIT_STATE_ROOT | UNIT_STATE_STUNNED;
    player.auraMechanicMask = (1ULL << MECHANIC_SNARE) | (1ULL << MECHANIC_DAZE) | (1ULL << MECHANIC_KNOCKOUT)
        | (1ULL << MECHANIC_POLYMORPH) | (1ULL << MECHANIC_SLEEP) | (1ULL << MECHANIC_FREEZE)
        | (1ULL << MECHANIC_SAPPED) | (1ULL << MECHANIC_DISORIENTED) | (1ULL << MECHANIC_FEAR)
        | (1ULL << MECHANIC_SILENCE) | (1ULL << MECHANIC_DISARM) | (1ULL << MECHANIC_HORROR);
    player.auras.insert(33786); player.auras.insert(13655); player.auraStacks[13655] = 3;
    player.auraDurations[13655] = 3000;
    player.dispellableAuras = { { false, false, DISPEL_DISEASE, 1, 1 } };
    auto makeSpecCreature = [&](char const* name, uint64 rawGuid, float x, float y, float z) -> Creature* {
        Creature* unit = new Creature();
        unit->name = name; unit->guid.raw = rawGuid; unit->x = x; unit->y = y; unit->z = z;
        unit->hostile = false; unit->alive = true; unit->mounted = true; unit->inWater = true; unit->underWater = true;
        unit->pvpFlag = true; unit->moving = true; unit->hpPct = 100; unit->level = 80;
        unit->powerType = POWER_MANA; unit->power = 80; unit->maxPower = 100; unit->comboPoints = 4;
        unit->unitState = UNIT_STATE_ROOT | UNIT_STATE_STUNNED;
        unit->auraMechanicMask = player.auraMechanicMask;
        unit->auras.insert(33786); unit->auras.insert(13655); unit->auraStacks[13655] = 3;
        unit->auraDurations[13655] = 3000;
        unit->creatureTemplate.rank = CREATURE_ELITE_WORLDBOSS;
        unit->dispellableAuras = { { false, false, DISPEL_DISEASE, 1, 1 } };
        g_worldUnits.push_back(unit); g_guidRegistry[rawGuid] = unit;
        return unit;
    };
    Creature* specTarget = makeSpecCreature("Spec Target", 0xF13000000000B001ULL, 3, 4, 0);
    Creature* specTarget2 = makeSpecCreature("Spec Target Two", 0xF13000000000B002ULL, 6, 8, 12);
    Creature* specTarget3 = makeSpecCreature("Spec Target Three", 0xF13000000000B003ULL, 0, 5, 0);
    Creature* specPet = makeSpecCreature("Spec Pet", 0xF13000000000B004ULL, 5, 0, 0);
    Creature* specPetVictim = makeSpecCreature("Spec Pet Victim", 0xF13000000000B005ULL, 0, 0, 7);
    Creature* specGuidUnit = makeSpecCreature("Spec GUID Unit", 0xF13000000000B006ULL, 10, 0, 0);
    Player namedSpecPlayer; namedSpecPlayer.name = "Tank"; namedSpecPlayer.guid.raw = 0x123456789ULL;
    namedSpecPlayer.hostile = false; namedSpecPlayer.hpPct = 100; namedSpecPlayer.level = 80; namedSpecPlayer.powerType = POWER_MANA;
    namedSpecPlayer.power = 80; namedSpecPlayer.maxPower = 100; namedSpecPlayer.mounted = true;
    namedSpecPlayer.inWater = true; namedSpecPlayer.underWater = true; namedSpecPlayer.pvpFlag = true; namedSpecPlayer.moving = true;
    namedSpecPlayer.unitState = UNIT_STATE_ROOT | UNIT_STATE_STUNNED; namedSpecPlayer.auraMechanicMask = player.auraMechanicMask;
    namedSpecPlayer.auras.insert(33786); namedSpecPlayer.auras.insert(13655); namedSpecPlayer.auraStacks[13655] = 3;
    namedSpecPlayer.auraDurations[13655] = 3000; namedSpecPlayer.dispellableAuras = { { false, false, DISPEL_DISEASE, 1, 1 } };
    namedTank = &namedSpecPlayer;
    player.sel = specTarget; player.pet = specPet;
    specTarget->victim = specTarget2; specTarget2->victim = specTarget3; specTarget3->victim = &player;
    specPet->victim = specPetVictim; specPetVictim->victim = &namedSpecPlayer; namedSpecPlayer.sel = specGuidUnit;
    specGuidUnit->victim = specTarget;
    Spell specMatrixCast(&player, sSpellMgr->GetSpellInfo(13655), TRIGGERED_NONE, ObjectGuid::Empty);
    player.currentSpell = &specMatrixCast; namedSpecPlayer.currentSpell = &specMatrixCast;
    specTarget->currentSpell = &specMatrixCast; specTarget2->currentSpell = &specMatrixCast;
    specTarget3->currentSpell = &specMatrixCast; specPet->currentSpell = &specMatrixCast;
    specPetVictim->currentSpell = &specMatrixCast; specGuidUnit->currentSpell = &specMatrixCast;
    MapStub specMap; specMap.bgArena = true; player.map = &specMap;
    struct SpecCase { std::string spec; Unit* unit; Unit* currentTarget; };
    std::vector<SpecCase> specCases = {
        { "@self", &player, specTarget }, { "@target", specTarget, specTarget2 },
        { "@targettarget", specTarget2, specTarget3 }, { "@targettargettarget", specTarget3, &player },
        { "@pet", specPet, specPetVictim }, { "@pettarget", specPetVictim, &namedSpecPlayer },
        { "@unit(Tank)", &namedSpecPlayer, specGuidUnit }, { "@unitguid(F13000000000B006)", specGuidUnit, specTarget },
    };
    namedSpecPlayer.x = namedSpecPlayer.y = namedSpecPlayer.z = namedSpecPlayer.ori = 0;
    for (SpecCase const& specCase : specCases)
    {
        specCase.unit->x = specCase.unit->y = specCase.unit->z = specCase.unit->ori = 0;
    }
    bool allSelectorsResolved = true;
    for (SpecCase const& specCase : specCases)
        allSelectorsResolved = allSelectorsResolved && ResolveTargetSpec(&player, specCase.spec.substr(1)) == specCase.unit;
    check("all eight server-side unit selector forms resolve to the expected distinct unit", allSelectorsResolved);

    size_t targetingPairsPassed = 0;
    for (SpecCase const& actor : specCases)
        for (SpecCase const& victim : specCases)
        {
            std::string expression = "targeting(" + actor.spec + "," + victim.spec + ")";
            bool expected = actor.currentTarget == victim.unit;
            targetingPairsPassed += EvaluateConditionForDebug(&player, expression) == (expected ? "true" : "false");
        }
    check("all 64 ordered targeting(@spec,@spec) combinations return the expected relationship", targetingPairsPassed == 64);
    size_t targetingDefaultPassed = 0;
    for (SpecCase const& actor : specCases)
    {
        std::string expression = "targeting(" + actor.spec + ")";
        bool expected = actor.currentTarget == &player;
        targetingDefaultPassed += EvaluateConditionForDebug(&player, expression) == (expected ? "true" : "false");
    }
    check("targeting(@spec) applies the documented @self victim default for all eight selectors", targetingDefaultPassed == 8);

    size_t distancePairsPassed = 0;
    for (SpecCase const& first : specCases)
        for (SpecCase const& second : specCases)
        {
            std::string twoD = "distance(" + first.spec + "," + second.spec + ")>=0";
            std::string threeD = "distance3d(" + first.spec + "," + second.spec + ")>=0";
            distancePairsPassed += EvaluateConditionForDebug(&player, twoD) == "true";
            distancePairsPassed += EvaluateConditionForDebug(&player, threeD) == "true";
        }
    check("all 128 ordered 2D/3D distance selector pairs resolve and compare", distancePairsPassed == 128);
    size_t distanceDefaultSlotsPassed = 0;
    for (SpecCase const& specCase : specCases)
    {
        distanceDefaultSlotsPassed += EvaluateConditionForDebug(&player, "distance(" + specCase.spec + ")>=0") == "true";
        distanceDefaultSlotsPassed += EvaluateConditionForDebug(&player, "distance(," + specCase.spec + ")>=0") == "true";
        distanceDefaultSlotsPassed += EvaluateConditionForDebug(&player, "distance3d(" + specCase.spec + ")>=0") == "true";
        distanceDefaultSlotsPassed += EvaluateConditionForDebug(&player, "distance3d(," + specCase.spec + ")>=0") == "true";
    }
    check("all 32 2D/3D distance default-slot variants resolve correctly", distanceDefaultSlotsPassed == 32);

    size_t auraPairsPassed = 0;
    for (SpecCase const& owner : specCases)
        for (SpecCase const& caster : specCases)
        {
            owner.unit->auras.insert(13655); owner.unit->auraCasters[13655] = caster.unit->GetGUID().GetCounter();
            owner.unit->myAuraStacks[13655] = 3; owner.unit->auraDurations[13655] = 3000;
            std::string aura = "aura(" + owner.spec + "," + caster.spec + "):Rend>=3";
            std::string auratime = "auratime(" + owner.spec + "," + caster.spec + "):Rend>=3";
            auraPairsPassed += EvaluateConditionForDebug(&player, aura) == "true";
            auraPairsPassed += EvaluateConditionForDebug(&player, auratime) == "true";
        }
    check("all 128 ordered aura owner/caster selector combinations return the expected result", auraPairsPassed == 128);
    size_t auraDefaultSlotsPassed = 0;
    for (SpecCase const& specCase : specCases)
    {
        specCase.unit->auraCasters.erase(13655);
        std::string auraOwnerOnly = "aura(" + specCase.spec + "):Rend>=3";
        std::string auraCasterOnly = "aura(," + specCase.spec + "):Rend>=3";
        auraDefaultSlotsPassed += EvaluateConditionForDebug(&player, auraOwnerOnly) == "true";
        specTarget->auraCasters[13655] = specCase.unit->GetGUID().GetCounter();
        specTarget->auras.insert(13655); specTarget->myAuraStacks[13655] = 3;
        auraDefaultSlotsPassed += EvaluateConditionForDebug(&player, auraCasterOnly) == "true";
        std::string timeOwnerOnly = "auratime(" + specCase.spec + "):Rend>=3";
        std::string timeCasterOnly = "auratime(," + specCase.spec + "):Rend>=3";
        auraDefaultSlotsPassed += EvaluateConditionForDebug(&player, timeOwnerOnly) == "true";
        auraDefaultSlotsPassed += EvaluateConditionForDebug(&player, timeCasterOnly) == "true";
    }
    check("all 32 aura/auratime owner-only and caster-only default-slot variants resolve", auraDefaultSlotsPassed == 32);

    std::vector<std::pair<std::string, std::string>> unarySpecSignatures = {
        { "exists", "(@S)" }, { "dead", "(@S)" }, { "help", "(@S)" }, { "harm", "(@S)" },
        { "mounted", "(@S)" }, { "swimming", "(@S)" }, { "underwater", "(@S)" }, { "rooted", "(@S)" },
        { "casting", "(@S)" }, { "pvp", "(@S)" }, { "hp", "(@S)>=0" }, { "power", "(@S)>=0" },
        { "powerpct", "(@S)>=0" }, { "mana", "(@S)>=0" }, { "manapct", "(@S)>=0" }, { "cp", "(@S)>=0" },
        { "behind", "(@S)" }, { "infront", "(@S)" }, { "level", "(@S)>=0" }, { "isplayer", "(@S)" },
        { "isboss", "(@S)" }, { "moving", "(@S)" }, { "slowed", "(@S)" }, { "stunned", "(@S)" },
        { "incapacitated", "(@S)" }, { "disoriented", "(@S)" }, { "feared", "(@S)" }, { "silenced", "(@S)" },
        { "disarmed", "(@S)" }, { "cycloned", "(@S)" }, { "horrored", "(@S)" },
    };
    size_t unarySpecCasesPassed = 0;
    size_t unarySpecCasesExpected = 0;
    for (auto const& signature : unarySpecSignatures)
        for (SpecCase const& specCase : specCases)
        {
            player.comboTarget = specCase.unit;
            std::string expression = signature.first + signature.second;
            size_t marker = expression.find("@S"); expression.replace(marker, 2, specCase.spec);
            bool expected = true;
            if (signature.first == "dead" || signature.first == "harm" || signature.first == "behind") expected = false;
            if (signature.first == "isplayer") expected = specCase.unit->IsPlayer();
            if (signature.first == "isboss") expected = specCase.unit->ToCreature() != nullptr;
            if (signature.first == "infront") expected = true;
            ++unarySpecCasesExpected;
            unarySpecCasesPassed += EvaluateConditionForDebug(&player, expression) == (expected ? "true" : "false");
        }
    check("all 248 single-unit signatures evaluate every @spec in the proper unit position", unarySpecCasesPassed == unarySpecCasesExpected && unarySpecCasesExpected == 248);
    size_t castingFilterCasesPassed = 0;
    for (SpecCase const& specCase : specCases)
        castingFilterCasesPassed += EvaluateConditionForDebug(&player, "casting(" + specCase.spec + "):Rend") == "true";
    check("casting(@spec):SPELL resolves every selector with the named-spell filter", castingFilterCasesPassed == 8);

    size_t centeredSignatureCasesPassed = 0;
    for (SpecCase const& centre : specCases)
    {
        player.comboTarget = centre.unit;
        for (std::string const& expression : {
            "enemies(50," + centre.spec + ")>=0", "allies(50," + centre.spec + ")>=0",
            "enemiesinfront(50," + centre.spec + ")>=0", "alliesinfront(50," + centre.spec + ")>=0",
            "helpers(" + centre.spec + ")>=0", "harmers(" + centre.spec + ")>=0",
            "candispel(" + centre.spec + "):Abolish Disease" })
        {
            std::string const result = EvaluateConditionForDebug(&player, expression);
            if (result == "true") ++centeredSignatureCasesPassed;
            else std::printf("  [FAIL DETAIL] unit-argument case %s -> %s\\n", expression.c_str(), result.c_str());
        }
    }
    check("all 56 count-centre and dispel-target signature substitutions resolve and evaluate", centeredSignatureCasesPassed == 56);

    // --- Stub fidelity guard ---------------------------------------------------
    // The module compiles against AzerothCore, not against tests/stubs.h. These
    // compile-time probes fail the build if the stub drifts from the real API
    // that PrioCastWorld.cpp actually calls, which is how an invented
    // Player::IsEquippedItem previously slipped through a green test run.
    {
        static_assert(requires(Player& p, uint32 id, Item* item) {
            { p.GetItemCount(id) } -> std::convertible_to<uint32>;
            { p.GetItemByEntry(id) } -> std::convertible_to<Item*>;
            { p.CanUseItem(item) };
            { item->IsEquipped() } -> std::convertible_to<bool>;
            { item->GetTemplate() } -> std::convertible_to<ItemTemplate const*>;
        }, "stub Player/Item shape must match the AzerothCore API the module uses");
        // The item template must expose Spells[] with a SpellTrigger field.
        static_assert(requires(ItemTemplate const& t) {
            { t.Spells[0].SpellId } -> std::convertible_to<std::int32_t>;
            { t.Spells[0].SpellTrigger } -> std::convertible_to<uint32>;
        }, "stub ItemTemplate must expose the on-use spell table");
        // At least one cooldown API must exist for the compat probe to bind.
        static_assert(requires(Player& p, uint32 id) {
            p.HasSpellCooldown(id);
        }, "stub must provide a cooldown query the module can call");
        check("test stubs expose the same item API surface the module compiles against", true);
    }

    // --- Item rows and the isequipped condition (additive, protocol unchanged) ---
    resetWorld(); resetPlayer(player);
    {
        // An equipped on-use trinket casts through the item, never its spell.
        player.equipped[13] = 6948;
        press(h, player, "~i6948");
        check("item row uses the equipped item instead of casting a spell",
              g_casts.empty() && player.itemUseCasts[6948] == 1);

        resetWorld(); resetPlayer(player);
        player.items[40483] = 1;   // an on-use item carried in a bag
        press(h, player, "~i40483");
        check("item row uses a bag item when it is not equipped",
              g_casts.empty() && player.itemUseCasts[40483] == 1);

        // Healthstone has no on-use spell in this fixture, so the row must fall
        // through rather than fire a use the item cannot perform.
        resetWorld(); resetPlayer(player);
        player.items[5512] = 2;
        press(h, player, "~i5512|~5308");
        check("an item with no on-use effect falls through to the next row",
              player.itemUseCasts.empty() && g_casts.size() == 1 && g_casts[0] == 5308);

        resetWorld(); resetPlayer(player);
        press(h, player, "~i6948");
        check("item row is skipped when the item is neither equipped nor carried",
              g_casts.empty() && player.itemUseCasts.empty());

        // isequipped gates the row: not equipped -> fall through to the next entry.
        resetWorld(); resetPlayer(player);
        press(h, player, "[isequipped:#6948]~i6948|~5308");
        check("isequipped blocks an item row when the item is not worn",
              player.itemUseCasts.empty() && g_casts.size() == 1 && g_casts[0] == 5308);

        resetWorld(); resetPlayer(player);
        player.equipped[13] = 6948;
        press(h, player, "[isequipped:#6948]~i6948");
        check("isequipped permits the row once the item is equipped",
              player.itemUseCasts[6948] == 1 && g_casts.empty());

        // isequipped means worn: a carried-but-unworn item must not pass. Bag
        // items need no isequipped guard, the possession check covers them.
        resetWorld(); resetPlayer(player);
        player.items[5512] = 1;
        press(h, player, "[isequipped:#5512]~i5512|~5308");
        check("isequipped rejects a carried but unworn item",
              player.itemUseCasts.empty() && g_casts.size() == 1 && g_casts[0] == 5308);

        resetWorld(); resetPlayer(player);
        player.items[40483] = 1;
        press(h, player, "~i40483");
        check("bag items need no isequipped guard", player.itemUseCasts[40483] == 1);

        // Named form resolves through the item template registry.
        resetWorld(); resetPlayer(player);
        player.equipped[13] = 6948;
        press(h, player, "[isequipped:Hearthstone]~i6948");
        check("isequipped resolves an item name", player.itemUseCasts[6948] == 1);

        // Unknown names fail closed rather than matching something else.
        resetWorld(); resetPlayer(player);
        player.equipped[13] = 6948;
        press(h, player, "[isequipped:No Such Item]~i6948|~5308");
        check("an unknown isequipped name fails closed",
              player.itemUseCasts.empty() && g_casts.size() == 1 && g_casts[0] == 5308);

        // Negation works like every other atom.
        resetWorld(); resetPlayer(player);
        press(h, player, "[!isequipped:#6948]~5308");
        check("negated isequipped passes when the item is not equipped",
              g_casts.size() == 1 && g_casts[0] == 5308);

        // Equipment slots other than the trinket slots are handled identically:
        // a jewelcrafting necklace worn in the neck slot is an equipped item.
        resetWorld(); resetPlayer(player);
        player.equipped[2] = 42643;
        press(h, player, "[isequipped:Titanium Earthguard Chain]~i42643");
        check("a worn necklace satisfies isequipped and uses through its slot",
              player.itemUseCasts[42643] == 1 && g_casts.empty());

        resetWorld(); resetPlayer(player);
        player.equipped[2] = 42643;
        press(h, player, "[isequipped:#42643]~i42643");
        check("isequipped accepts a necklace by item id", player.itemUseCasts[42643] == 1);

        // The on-use spell id must not be usable as a forged equipment reference.
        resetWorld(); resetPlayer(player);
        player.equipped[2] = 42643;
        press(h, player, "[isequipped:#67670]~i42643|~5308");
        check("isequipped matches the item id, not the on-use spell id",
              player.itemUseCasts.empty() && g_casts.size() == 1 && g_casts[0] == 5308);

        // An item on cooldown must not consume the press: report it and let a
        // later row act instead.
        resetWorld(); resetPlayer(player);
        player.equipped[13] = 6948;
        player.onCd.insert(8690);   // the item's on-use spell is cooling down
        press(h, player, "~i6948|~5308");
        check("an item on cooldown falls through to the next row",
              player.itemUseCasts.empty() && g_casts.size() == 1 && g_casts[0] == 5308);

        // Items key their cooldown by spell AND item entry. A check that asks by
        // spell alone misses it and leaves the row looking ready, so the macro
        // retries the same item every press.
        resetWorld(); resetPlayer(player);
        player.equipped[13] = 6948;
        player.onCdByItem[6948].insert(8690);
        press(h, player, "~i6948|~5308");
        check("an item cooldown keyed by the item is not retried forever",
              player.itemUseCasts.empty() && g_casts.size() == 1 && g_casts[0] == 5308);

        // An item the core would refuse must not be handed to it: the core sends
        // the client an error, which the player hears as the "cannot use that
        // yet" voice line. Probe silently first, exactly as spell rows do.
        resetWorld(); resetPlayer(player);
        player.equipped[13] = 6948;
        player.itemUseError.insert(6948);
        // The on-use spell must exist in the store for the probe to have an
        // opinion; a spell the store never heard of is not a refusal.
        g_spellInfos[8690].Id = 8690;
        g_probe[8690] = SPELL_FAILED_NOT_READY;
        press(h, player, "~i6948|~5308");
        check("an item the core would refuse never reaches the item-use path",
              player.itemErrorsShown.empty() && player.itemUseCasts.empty());
        check("a refused item falls through to the next row",
              g_casts.size() == 1 && g_casts[0] == 5308);

        // A usable item is still probed clear and used as before.
        resetWorld(); resetPlayer(player);
        player.equipped[13] = 6948;
        press(h, player, "~i6948|~5308");
        check("an item that probes clean is still used",
              player.itemUseCasts[6948] == 1 && g_casts.empty());

        // The same cooldown must not block a different item.
        resetWorld(); resetPlayer(player);
        player.equipped[13] = 6948;
        player.items[42643] = 1;
        sObjectMgr->SetOnUseSpell(42643, 67670);
        player.onCdByItem[6948].insert(8690);
        press(h, player, "~i42643|~5308");
        check("one item's cooldown does not block another item",
              player.itemUseCasts[42643] == 1);



        // A spell row is unaffected: still cast as a spell, item path untouched.
        resetWorld(); resetPlayer(player);
        press(h, player, "~5308");
        check("plain spell rows still cast the spell", g_casts.size() == 1 && player.itemUseCasts.empty());
    }

    // --- Test 60: the trigger item runs the stored rotation through the player hook.
    {
        resetWorld(); resetPlayer(player);

        // The carrier spell must never be offered by the picker as a rotation row.
        regSpell(42292);
        check("the carrier spell is rejected as a non-rotation row",
              PrioCast::Server::IsNonRotationSpellRow(42292));
        check("an ordinary rotation spell is still a rotation row",
              !PrioCast::Server::IsNonRotationSpellRow(5308));

        resetWorld(); resetPlayer(player);
        {
            PrioCastPlayerScript playerScript;
            SpellCastTargets targets;
            Item* item = player.GetItemByEntry(60010);
            g_sentCastResults.clear();
            check("trigger hook prevents the real carrier cast", !playerScript.OnPlayerCanCastItemUseSpell(&player, item, targets, 37, 0));
            check("trigger replies silently with the actual carrier and cast count",
                  g_sentCastResults.size() == 1 && g_sentCastResults[0].player == &player
                  && g_sentCastResults[0].spellId == 42292 && g_sentCastResults[0].count == 37
                  && g_sentCastResults[0].result == SPELL_FAILED_DONT_REPORT);
            player.m_Events.RunAll();
            player.items[18834] = 1;
            Item* other = player.GetItemByEntry(18834);
            check("other items pass through without a synthetic failure",
                  other && playerScript.OnPlayerCanCastItemUseSpell(&player, other, targets, 38, 0)
                  && g_sentCastResults.size() == 1);
        }

        // Using the trigger item runs the stored rotation through the item path.
        resetWorld(); resetPlayer(player);
        SendTaggedPCCommand(cmd, &h, "set Warrior_Main ~7384");
        g_msgs.clear();
        player.items[60010] = 1;
        Item* trigger = player.GetItemByEntry(60010);
        check("the trigger item is recognisable by entry", PrioCast::Server::IsTriggerItem(trigger->GetEntry()));
        check("another item entry is not the trigger", !PrioCast::Server::IsTriggerItem(22829));
        check("using the trigger item fires the stored rotation",
              PrioCast::Server::HandleTriggerItemUse(&player, trigger));
        check("the item handler never casts from inside the item-use callback",
              g_casts.empty() && player.itemUseCasts.find(60010) == player.itemUseCasts.end());
        player.m_Events.RunAll();   // the 1 ms deferral fires here
        check("the rotation runs on the next server tick after the item use",
              g_casts.size() == 1 && g_casts[0] == 7384);
        check("a zero entry is never the trigger", !PrioCast::Server::IsTriggerItem(0));

        // The module registers the template itself, so no SQL import is needed.
        {
            resetWorld(); resetPlayer(player);
            sObjectMgr->SetOnUseSpell(60010, 47322);
            sObjectMgr->GetItemTemplateStore();
            sObjectMgr->RebuildFastStore();
            sObjectMgr->SetDisplayInfo(60010, 8026);   // stale display copied from a healthstone row
            check("existing template initially has the old carrier",
                  sObjectMgr->GetItemTemplate(60010)->Spells[0].SpellId == 47322);
            check("registration updates an existing trigger template", PrioCast::Server::RegisterTriggerItem());
            check("existing template uses the configured carrier through the core lookup",
                  sObjectMgr->GetItemTemplate(60010)->Spells[0].SpellId == 42292
                  && sObjectMgr->GetItemTemplate(60010)->Spells[0].SpellTrigger == ITEM_SPELLTRIGGER_ON_USE);
            check("registration rewrites a stale display to the book display info",
                  sObjectMgr->GetItemTemplate(60010)->DisplayInfoID == 2757);
            sObjectMgr->SetOnUseSpell(60010, 42292);
            g_itemIdByName().erase(60010);
            sObjectMgr->EraseItemTemplate(60010);   // start from a server with no row
            g_spellInfos[42292].AttributesEx5 = 0;
            check("the module registers the trigger item without any database script name", PrioCast::Server::RegisterTriggerItem());
            check("registration does not alter the real trinket spell", g_spellInfos[42292].AttributesEx5 == 0);
            ItemTemplate const* proto = sObjectMgr->GetItemTemplate(60010);
            check("the registered item is visible through the core's entry lookup",
                  proto && proto->ItemId == 60010 && proto->Name1 == "PrioCast Rotation");
            check("the registered item needs no item script and uses the carrier spell",
                  proto && proto->ScriptId == 0 && proto->Spells[0].SpellId == 42292
                  && proto->Spells[0].SpellTrigger == ITEM_SPELLTRIGGER_ON_USE);
            check("the registered item is usable by every class and level",
                  proto && proto->AllowableClass == 0xFFFFFFFF && proto->RequiredLevel == 0
                  && proto->InventoryType == 0);
            check("the registered item uses the book display info",
                  proto && proto->DisplayInfoID == 2757);
            check("registration is idempotent", PrioCast::Server::RegisterTriggerItem()
                  && sObjectMgr->GetItemTemplate(60010)->ItemId == 60010);

            // A different configured entry registers under that id instead.
            sConfigMgr->values["PrioCast.TriggerItemId"] = "60123";
            LoadPrioCastConfig();
            check("registration follows the configured item id",
                  PrioCast::Server::RegisterTriggerItem()
                  && sObjectMgr->GetItemTemplate(60123)
                  && sObjectMgr->GetItemTemplate(60123)->ItemId == 60123);
            sConfigMgr->values.erase("PrioCast.TriggerItemId");
            LoadPrioCastConfig();
            sObjectMgr->EraseItemTemplate(60123);
            g_itemIdByName()[60010] = "PrioCast Rotation";
        }

        // Auto-grant gives the item, and never duplicates one already carried.
        resetWorld(); resetPlayer(player);
        player.items.clear();                    // start without the trigger item
        check("granting the trigger item succeeds when the template exists",
              PrioCast::Server::GrantTriggerItem(&player));
        check("the granted item is carried once", player.GetItemCount(60010) == 1);
        check("syncing with the item carried needs no re-grant",
              PrioCast::Server::EnsureTriggerItemForSync(&player));

        // Login unlearns the obsolete pre-item trigger spell.
        resetWorld(); resetPlayer(player);
        check("the test player still knows the legacy trigger spell", player.HasSpell(47322));
        PrioCastPlayerScript loginScript;
        loginScript.OnPlayerLogin(&player);
        check("login removes the obsolete trigger spell from the spellbook",
              !player.HasSpell(47322)
              && std::any_of(player.removedSpells.begin(), player.removedSpells.end(),
                             [](uint32 s) { return s == 47322; }));

        // Sync refuses when the item is missing and auto-grant is off.
        resetPlayer(player); player.items.clear();
        sConfigMgr->values["PrioCast.TriggerItemAutoGrant"] = "0";
        LoadPrioCastConfig();
        g_msgs.clear();
        check("sync without the trigger item is refused when auto-grant is off",
              !PrioCast::Server::EnsureTriggerItemForSync(&player));
        check("the refusal tells the player which item is required",
              std::any_of(g_msgs.begin(), g_msgs.end(), [](std::string const& m) { return m.find("trigger item (ID 60010)") != std::string::npos; }));
        sConfigMgr->values.erase("PrioCast.TriggerItemAutoGrant");
        LoadPrioCastConfig();
        resetWorld(); resetPlayer(player);


        // The rejected-use debug line must name the reason, never a raw zero.
        resetWorld(); resetPlayer(player);
        SendTaggedPCCommand(cmd, &h, "debug errors");
        resetWorld();
        player.items[22829] = 1;                 // carried, has an on-use spell
        player.itemCannotUse.insert(22829);      // but the core refuses to use it
        press(h, player, "~i22829|~5308");
        check("a refused item use falls through to the next row",
              g_casts.size() == 1 && g_casts[0] == 5308 && player.itemUseCasts.empty());
        std::string joinMsgs;
        for (auto const& m : g_msgs) joinMsgs += m + "\n";
        check("the refused-use line names USE_FAILED rather than a bare zero",
              joinMsgs.find("item use failed (USE_FAILED)") != std::string::npos
              && joinMsgs.find("item use failed (0)") == std::string::npos);
        player.itemCannotUse.clear();
        SendTaggedPCCommand(cmd, &h, "debug off");
        resetWorld();
    }

    namedTank = nullptr;
    std::printf("\n%s (failures=%d)\n", failures == 0 ? "ALL TESTS PASSED" : "SOME TESTS FAILED", failures);
    return failures;

}
