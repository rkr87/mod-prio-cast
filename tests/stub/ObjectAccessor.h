// Test stub for the ObjectAccessor interface used by the offline server tests.
#pragma once
// stub: the harness resolves @spec GUIDs through its own registry (see stubs.h)
#include "../stubs.h"
namespace ObjectAccessor {
    Unit* GetUnit(WorldObject const&, ObjectGuid const& guid);
    inline std::function<Player*(std::string const&, bool)>& FindPlayerByNameHook() {
        static std::function<Player*(std::string const&, bool)> hook;
        return hook;
    }
    inline Player* FindPlayerByName(std::string const& name, bool = true) {
        auto& h = FindPlayerByNameHook();
        return h ? h(name, true) : nullptr;
    }
    inline std::function<Player*(ObjectGuid const&)>& FindPlayerHook() {
        static std::function<Player*(ObjectGuid const&)> hook;
        return hook;
    }
    inline Player* FindPlayer(ObjectGuid const& guid) {
        auto& h = FindPlayerHook();
        return h ? h(guid) : nullptr;
    }
}
