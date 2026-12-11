// Server configuration loading and validation for the PrioCast module.
#include "PrioCastInternal.h"
#include "ConditionCatalogue.h"

#include "Config.h"
#include "Log.h"
#include "SharedDefines.h"

#include <algorithm>
#include <cctype>
#include <string>
#include <sstream>
#include <unordered_set>
#include <vector>

namespace PrioCast::Server
{
    std::atomic<uint32_t> g_maxEntries{ MAX_ENTRIES_HARD };
    std::atomic<uint8_t> g_maxClientDebugLevel{ DEBUG_LEVEL_ERRORS };
    // Defaults mirror conf/mod-prio-cast.conf.dist.
    constexpr uint32_t TRIGGER_ITEM_ID_DEFAULT = 60010;
    constexpr uint32_t TRIGGER_CARRIER_SPELL_ID_DEFAULT = 42292;
    std::atomic<uint32_t> g_triggerItemId{ TRIGGER_ITEM_ID_DEFAULT };
    std::atomic<uint32_t> g_triggerCarrierSpellId{ TRIGGER_CARRIER_SPELL_ID_DEFAULT };
    std::atomic<bool> g_triggerItemAutoGrant{ true };

namespace
{

    struct PrioCastConfigState
    {
        bool enabled = true;
        std::unordered_set<std::string> disabled;   // lowercased atom names; "spec" disables all @-specs
        std::unordered_set<std::string> disabledTargets;
        std::string compatibilitySignature;
    };

    // Increment when code changes alter stored rotation semantics without a wire-protocol change.
    constexpr uint32_t ROTATION_COMPATIBILITY_REVISION = 5;
    PrioCastConfigState g_pcConfig;
    std::mutex g_pcConfigMutex;
    std::atomic<bool> g_pcConfigLoaded{ false };



}

    bool IsPrioCastEnabled()
    {
        std::lock_guard<std::mutex> lock(g_pcConfigMutex);
        return g_pcConfig.enabled;
    }

    bool ShouldStopOnPower(bool, bool policyStop, uint8)
    {
        return policyStop;
    }

    const char* NoPowerPolicyOrigin(bool, uint8)
    {
        return "row";
    }

    bool IsConditionDisabled(std::string const& name)
    {
        std::lock_guard<std::mutex> lock(g_pcConfigMutex);
        if (g_pcConfig.disabled.count(name) != 0) return true;
        if (name.compare(0, 5, "spec:") == 0)
            return g_pcConfig.disabled.count("spec") != 0 || g_pcConfig.disabledTargets.count(name.substr(5)) != 0;
        return false;
    }

    std::string GetDisabledTargetNames()
    {
        std::lock_guard<std::mutex> lock(g_pcConfigMutex);
        std::vector<std::string> names(g_pcConfig.disabledTargets.begin(), g_pcConfig.disabledTargets.end());
        std::sort(names.begin(), names.end());
        std::ostringstream result;
        for (size_t i = 0; i < names.size(); ++i) { if (i) result << ','; result << names[i]; }
        return names.empty() ? "none" : result.str();
    }

    std::string GetDisabledConditionNames()
    {
        std::lock_guard<std::mutex> lock(g_pcConfigMutex);
        std::vector<std::string> names(g_pcConfig.disabled.begin(), g_pcConfig.disabled.end());
        std::sort(names.begin(), names.end());
        std::ostringstream result;
        for (size_t i = 0; i < names.size(); ++i)
        {
            if (i) result << ',';
            result << names[i];
        }
        return result.str();
    }

    void LoadPrioCastConfig()
    {
        std::lock_guard<std::mutex> lock(g_pcConfigMutex);
        g_pcConfig.enabled = sConfigMgr->GetOption<bool>("PrioCast.Enabled", true);
        uint32 maxEntries = sConfigMgr->GetOption<uint32>("PrioCast.MaxEntries", MAX_ENTRIES_HARD);
        if (maxEntries == 0 || maxEntries > MAX_ENTRIES_HARD)
        {
            LOG_WARN("server.loading", "PrioCast: PrioCast.MaxEntries={} is outside 1..{} (using {})",
                maxEntries, MAX_ENTRIES_HARD, MAX_ENTRIES_HARD);
            maxEntries = MAX_ENTRIES_HARD;
        }
        g_maxEntries.store(maxEntries, std::memory_order_relaxed);
        std::string maxLogText = ToLower(Trim(sConfigMgr->GetOption<std::string>("PrioCast.MaxClientLogLevel", "errors")));
        uint8 maxClientLogLevel = DEBUG_LEVEL_ERRORS;
        if (!ParseDebugLevel(maxLogText, maxClientLogLevel))
        {
            LOG_WARN("server.loading", "PrioCast: PrioCast.MaxClientLogLevel='{}' is invalid (using 'errors')", maxLogText);
            maxClientLogLevel = DEBUG_LEVEL_ERRORS;
        }
        g_maxClientDebugLevel.store(maxClientLogLevel, std::memory_order_relaxed);
        g_pcConfig.disabled.clear();
        g_pcConfig.disabledTargets.clear();
        std::string targetList = sConfigMgr->GetOption<std::string>("PrioCast.DisabledTargets", "");
        for (std::string const& part : Split(targetList, ','))
        {
            std::string target = ToLower(Trim(part));
            if (target.empty()) continue;
            if (target[0] == '@') target.erase(0, 1);
            if (!Conditions::IsKnownTargetSpecType(target))
            { LOG_WARN("server.loading", "PrioCast: unknown target spec in PrioCast.DisabledTargets: '{}' (use the base spec name, e.g. 'unit')", target); continue; }
            g_pcConfig.disabledTargets.insert(target);
        }
        std::string list = sConfigMgr->GetOption<std::string>("PrioCast.DisabledConditions", "");
        for (std::string const& part : Split(list, ','))
        {
            std::string name = ToLower(Trim(part));
            if (name.empty())
                continue;
            std::string canonical(Conditions::CanonicalConditionName(name));
            if (canonical.empty() && name != "spec")
            {
                LOG_WARN("server.loading", "PrioCast: unknown condition name in PrioCast.DisabledConditions: '{}' (ignored)", name);
                continue;
            }
            g_pcConfig.disabled.insert(canonical.empty() ? name : canonical);
        }
        g_triggerItemId.store(static_cast<uint32>(sConfigMgr->GetOption<uint32>("PrioCast.TriggerItemId", TRIGGER_ITEM_ID_DEFAULT)));
        g_triggerCarrierSpellId.store(static_cast<uint32>(sConfigMgr->GetOption<uint32>("PrioCast.TriggerCarrierSpellId", TRIGGER_CARRIER_SPELL_ID_DEFAULT)));
        g_triggerItemAutoGrant.store(sConfigMgr->GetOption<bool>("PrioCast.TriggerItemAutoGrant", true));

        std::vector<std::string> disabledNames(g_pcConfig.disabled.begin(), g_pcConfig.disabled.end());
        std::sort(disabledNames.begin(), disabledNames.end());
        std::vector<std::string> disabledTargets(g_pcConfig.disabledTargets.begin(), g_pcConfig.disabledTargets.end());
        std::sort(disabledTargets.begin(), disabledTargets.end());
        std::ostringstream signature;
        signature << "rules=" << ROTATION_COMPATIBILITY_REVISION
            << ";protocol=" << PRIOCAST_PROTOCOL_VERSION
            << ";enabled=" << (g_pcConfig.enabled ? 1 : 0)
            << ";maxEntries=" << maxEntries
            << ";triggerItem=" << static_cast<uint32>(g_triggerItemId.load(std::memory_order_relaxed))
            << ";triggerCarrier=" << static_cast<uint32>(g_triggerCarrierSpellId.load(std::memory_order_relaxed))
            << ";triggerItemAutoGrant=" << (g_triggerItemAutoGrant.load(std::memory_order_relaxed) ? 1 : 0)
            << ";disabled=";
        for (size_t i = 0; i < disabledNames.size(); ++i)
        {
            if (i) signature << ',';
            signature << disabledNames[i];
        }
        signature << ";disabledTargets=";
        for (size_t i = 0; i < disabledTargets.size(); ++i)
        {
            if (i) signature << ',';
            signature << disabledTargets[i];
        }
        g_pcConfig.compatibilitySignature = signature.str();

        LOG_INFO("server.loading", "PrioCast: config loaded (enabled={}, maxEntries={}, maxClientLogLevel={}, disabledConditions={}, triggerItem={}, triggerCarrier={}, triggerItemAutoGrant={})",
            g_pcConfig.enabled ? 1 : 0, maxEntries, DebugLevelName(maxClientLogLevel), static_cast<int>(g_pcConfig.disabled.size()),
            static_cast<uint32>(g_triggerItemId.load(std::memory_order_relaxed)),
            static_cast<uint32>(g_triggerCarrierSpellId.load(std::memory_order_relaxed)),
            g_triggerItemAutoGrant.load(std::memory_order_relaxed) ? 1 : 0);
        g_pcConfigLoaded.store(true, std::memory_order_release);
    }

    std::string RotationCompatibilitySignature()
    {
        EnsurePrioCastConfig();
        std::lock_guard<std::mutex> lock(g_pcConfigMutex);
        return g_pcConfig.compatibilitySignature;
    }

    // belt & braces: initialise even if the config hook never ran (shouldn't happen)
    void EnsurePrioCastConfig()
    {
        if (!g_pcConfigLoaded.load(std::memory_order_acquire))
            LoadPrioCastConfig();
    }

} // namespace PrioCast::Server
