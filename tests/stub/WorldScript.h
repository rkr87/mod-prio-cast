// Test stub for the WorldScript interface used by the offline server tests.
#pragma once
#include <vector>
#include <cstdint>
enum WorldHook { WORLDHOOK_ON_AFTER_CONFIG_LOAD = 3, WORLDHOOK_ON_STARTUP = 9 };
class WorldScript
{
protected:
    WorldScript(char const* /*name*/, std::vector<uint16> /*enabledHooks*/ = {}) { }
public:
    virtual ~WorldScript() = default;
    virtual void OnAfterConfigLoad(bool /*reload*/) { }
    virtual void OnStartup() { }
};
