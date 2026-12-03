// Test stub for the Config interface used by the offline server tests.
#pragma once
// stub: controllable module-config registry for the harness
#include <string>
#include <unordered_map>
#include <algorithm>
#include <cstdlib>
struct ConfigMgrStub
{
    std::unordered_map<std::string, std::string> values;
    template<typename T> T GetOption(std::string const& name, T const& def) const;
};
inline ConfigMgrStub* g_configMgrStub = nullptr;
struct ConfigBootstrap { ConfigBootstrap(); };
inline ConfigBootstrap::ConfigBootstrap() { if (!g_configMgrStub) g_configMgrStub = new ConfigMgrStub(); }
[[maybe_unused]] static ConfigMgrStub*& stubConfig() { static ConfigBootstrap b; return g_configMgrStub; }
template<> inline bool ConfigMgrStub::GetOption<bool>(std::string const& name, bool const& def) const {
    auto it = values.find(name);
    if (it == values.end()) return def;
    std::string v = it->second;
    std::transform(v.begin(), v.end(), v.begin(), [](unsigned char c){ return (char)tolower(c); });
    return v == "1" || v == "true" || v == "on" || v == "yes";
}
template<> inline std::string ConfigMgrStub::GetOption<std::string>(std::string const& name, std::string const& def) const {
    auto it = values.find(name);
    return it == values.end() ? def : it->second;
}
template<> inline uint32_t ConfigMgrStub::GetOption<uint32_t>(std::string const& name, uint32_t const& def) const {
    auto it = values.find(name);
    if (it == values.end()) return def;
    try { return (uint32_t)std::stoul(it->second); } catch (...) { return def; }
}
#define sConfigMgr (stubConfig())
