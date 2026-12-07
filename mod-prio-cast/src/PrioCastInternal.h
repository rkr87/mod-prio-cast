// Internal server interfaces and state shared across PrioCast implementation files.
#pragma once

#include "ConditionParser.h"
#include "SharedDefines.h"
#include "SpellDefines.h"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

class ChatHandler;
class Player;
class Unit;
class WorldObject;
class SpellInfo;

namespace PrioCast::Server
{
    // Wire compatibility is exact-match. Increment this whenever addon/server
    // command or response formats change incompatibly. For every addon release
    // that keeps this protocol, update MAX_ADDON_VERSION to advertise the latest.
    // Protocol 2 adds the "~i<itemId>" row marker, which protocol 1 servers
    // cannot parse: they read "~i22829" as a spell and reject the row. Older
    // addons send protocol 1 and are refused here rather than half-understood,
    // so an outdated server can never silently drop an item row.
    inline constexpr uint32_t PRIOCAST_PROTOCOL_VERSION = 2;
    inline constexpr char PRIOCAST_MODULE_VERSION[] = "1.0.11";
    inline constexpr char MAX_ADDON_VERSION[] = "1.0.6";
    inline constexpr uint32_t MAX_ENTRIES_HARD = 32;
    inline constexpr uint8_t DEBUG_LEVEL_OFF = 0;
    inline constexpr uint8_t DEBUG_LEVEL_CASTS = 1;
    inline constexpr uint8_t DEBUG_LEVEL_ERRORS = 2;
    inline constexpr uint8_t DEBUG_LEVEL_ROWS = 3;
    inline constexpr uint8_t DEBUG_LEVEL_VERBOSE = 4;
    inline constexpr size_t CHUNK_MAX_PIECES = 8;
    inline constexpr size_t CHUNK_MAX_BYTES = 210;
    inline constexpr size_t CHUNK_ASSEMBLED_MAX = CHUNK_MAX_PIECES * CHUNK_MAX_BYTES;
    inline constexpr uint32_t CHUNK_TIMEOUT_MS = 15000;
    inline constexpr size_t CHUNK_MAX_ACTIVE = 256;
    inline constexpr size_t MAX_PAYLOAD = 4096;
    inline constexpr size_t MAX_SET_UPLOAD = 250;

    extern std::atomic<uint32_t> g_maxEntries;
    extern std::atomic<uint8_t> g_maxClientDebugLevel;
    extern std::atomic<uint32_t> g_triggerSpellId;
    extern std::atomic<bool> g_triggerAutoLearn;

    std::string ToLower(std::string value);
    std::string Trim(std::string value);
    std::vector<std::string> Split(std::string const& value, char separator);
    char const* DebugLevelName(uint8_t level);
    bool ParseDebugLevel(std::string value, uint8_t& level);
    bool IsUInt(std::string const& value, uint32_t& output);
    uint32_t MilliNow();

    struct EvalContext
    {
        Player* player = nullptr;
        Unit* target = nullptr;
        uint32_t spellId = 0;
        uint8_t debugLevel = 0;
        bool explicitTarget = false;
    };
    void DebugMsg(EvalContext const& context, std::string const& message);
    void CastMsg(EvalContext const& context, std::string const& message);
    void ErrorMsg(EvalContext const& context, std::string const& message);
    void CandidateRejectedMsg(EvalContext const& context, std::string const& message);
    void PolicyDecisionMsg(EvalContext const& context, std::string const& message);
    void SystemMsg(Player* player, std::string const& message);

    bool IsPrioCastEnabled();
    uint8_t DebugLevel(Player* player);
    void SystemMsg(Player* player, std::string const& message);
    float Dist2D(WorldObject const* first, WorldObject const* second);
    float Dist3D(WorldObject const* first, WorldObject const* second);
    double FacingDot(Unit const* target, WorldObject const* other);
    bool HasAuraSafe(Unit* unit, uint32_t spellId);
    Unit* ResolveCastTarget(Player* player, Unit* target, SpellInfo const* spellInfo, bool explicitTarget);
    bool IsOwnCastInFlight(Player* player);
    Unit* CastTargetFor(Player* player, Unit* selectedTarget, uint32_t spellId, bool explicitTarget = false);
    SpellCastResult ProbeCast(Player* player, Unit* castTarget, uint32_t spellId);
    bool TargetFullyImmune(Player* player, Unit* castTarget, SpellInfo const* spellInfo);
    bool IsCastable(Player* player, Unit* castTarget, uint32_t spellId);
    // Equipment / item probes used by the isequipped condition and item rows.
    // A worn copy of the item, as opposed to one sitting in a bag. Resolved
    // through GetItemByEntry, since Player has no public IsEquippedItem.
    bool IsEquippedItem(Player* player, uint32_t itemId);
    uint32_t ItemIdForName(std::string const& name);
    // Item rows: possession gate plus the actual use attempt.
    enum class UseItemResult { Ok, NotOwned, UseFailed };
    bool IsItemUsableBy(Player* player, uint32_t itemId);
    // The item's first on-use spell, or 0 when it has none. Lets the caller
    // check cooldowns and report a reason before the core takes over.
    uint32_t ItemOnUseSpell(Player* player, uint32_t itemId);
    // Works with either Player::HasSpellCooldown or SpellHistory::HasCooldown.
    bool ItemSpellOnCooldown(Player* player, uint32_t spellId, uint32_t itemId);
    UseItemResult UseOwnedItem(Player* player, uint32_t itemId, Unit* target);
    char const* UseItemResultName(UseItemResult result);
    char const* CastResultName(SpellCastResult result);
    uint32_t CountUnitsInRange(WorldObject const* object, Unit const* reference, float radius, bool hostile);
    uint32_t CountUnitsInFront(Unit* centre, float radius, bool hostile);
    Unit* ResolveUnitGuid(Player* requester, std::string const& encoded);
    Unit* CurrentTargetForSpec(Unit* unit);
    Unit* ResolveTargetSpec(Player* player, std::string const& spec);
    Unit* ResolveUniqueUnitName(Player* requester, std::string const& name);
    uint32_t CountUnitsTargeting(Unit* victim, bool harmful);
    bool StopOnNoPower();
    bool ShouldStopOnPower(bool hasPolicy, bool policyStop, uint8_t payloadOverride);
    char const* NoPowerPolicyOrigin(bool hasPolicy, uint8_t payloadOverride);
    bool IsConditionDisabled(std::string const& name);
    std::string GetDisabledConditionNames();
    std::string GetDisabledTargetNames();
    void LoadPrioCastConfig();
    void EnsurePrioCastConfig();
    std::string RotationCompatibilitySignature();

    Conditions::ParsedPayload ParseEntries(std::string const& payload);
    void EvaluateStoredPayload(Player* player);
    std::string EvaluateConditionForDebug(Player* player, std::string const& condition);

    bool DbEnsureSchema();
    // True only when the stored marker matches and DbPreload is safe; false on reset or failure.
    bool DbCheckRotationCompatibility();
    void DbClearStoredRotationCache();
    void DbPreload();
    void ClearPayload(uint64_t guid);
    std::string GetStoredPayload(uint64_t guid);
    std::shared_ptr<Conditions::ParsedPayload const> GetStoredParsedPayload(uint64_t guid);
    std::string GetStoredRotationName(uint64_t guid);

    enum class SaveResult { Ok, Empty, TooLong, InvalidChars, NoEntries, TooManyEntries, PersistenceFailure };
    bool IsNonRotationSpellId(uint32_t spellId);
    bool IsNonRotationSpellRow(uint32_t spellId);
    SaveResult SavePayloadFromWire(uint64_t guidKey, std::string const& payload, std::string const& rotationName, size_t sizeCap, uint32_t& entriesOut, uint32_t& invalidRowsOut, uint32_t& nonRotationRowsOut);

    struct ChunkUpload
    {
        uint32_t transferId = 0;
        uint8_t total = 0;
        uint8_t received = 0;
        uint32_t bytes = 0;
        uint32_t startedMs = 0;
        bool hasRotationNameHeader = false;
        std::string rotationName;
        std::string pieces[CHUNK_MAX_PIECES];
    };
    extern std::unordered_map<uint32_t, ChunkUpload> g_chunkUploads;
    extern std::mutex g_chunkUploadsMutex;
    extern std::unordered_map<uint32_t, uint32_t> g_lastUploadStartMs;
    extern std::mutex g_lastUploadStartMutex;
    bool TryStartUpload(uint32_t key, uint32_t nowMs, uint32_t& waitMs);
    void ResetChunkUpload(uint32_t key);
    void ClearPlayerUploadState(uint32_t key);
    void ClearPlayerDebugState(uint32_t key);
    void ClearPlayerEvaluationState(uint32_t key);
    void CleanupPlayerTransientState(uint32_t key);

    extern std::unordered_map<uint64_t, std::string> g_storedConfig;
    extern std::unordered_map<uint64_t, std::shared_ptr<Conditions::ParsedPayload const>> g_storedParsedConfig;
    extern std::unordered_map<uint64_t, std::string> g_rotationNames;
    extern std::mutex g_storedConfigMutex;
}
