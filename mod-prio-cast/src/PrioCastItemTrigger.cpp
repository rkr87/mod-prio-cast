// Trigger-item identity and grant logic for the rotation item.
#include "PrioCastItemTrigger.h"
#include "PrioCastInternal.h"

#include "ItemTemplate.h"
#include "ObjectMgr.h"
#include "Log.h"
#include "Chat.h"
#include "Player.h"
#include "ObjectAccessor.h"
#include "Duration.h"

namespace PrioCast::Server
{
    namespace ItemClass
    {
        constexpr uint32 Weapon = 2;
        constexpr uint32 Armor = 4;
        constexpr uint32 Consumable = 0;
        constexpr uint32 Recipe = 9;
    }

    namespace
    {
        bool HasTrainingText(ItemTemplate const* proto)
        {
            uint32 const classId = proto->Class;
            return classId == ItemClass::Weapon || classId == ItemClass::Armor
                || classId == ItemClass::Consumable || classId == ItemClass::Recipe;
        }
    }

    bool IsTriggerItem(uint32_t itemId)
    {
        uint32 const configured = g_triggerItemId.load(std::memory_order_relaxed);
        return itemId && configured && itemId == configured;
    }

    // Startup self-check: a missing row or a script not bound by name both fail
    // silently in game, so say which one it is once, at boot.
    void ValidateTriggerItemConfig()
    {
        uint32 const itemId = g_triggerItemId.load(std::memory_order_relaxed);
        if (!itemId)
            return;
        ItemTemplate const* proto = sObjectMgr->GetItemTemplate(itemId);
        if (!proto)
        {
            LOG_ERROR("server.loading", "PrioCast: trigger item {} is not in item_template; import data/sql/db-world/priocast_trigger_item.sql into the world database and restart", itemId);
            return;
        }
        if (!proto->ScriptId)
            LOG_ERROR("server.loading", "PrioCast: trigger item {} has no ScriptName set to PrioCastItemScript; presses will do nothing", itemId);
        else
            LOG_INFO("server.loading", "PrioCast: trigger item {} ({}) is ready", itemId, GetTriggerItemName());
    }

    bool GrantTriggerItem(Player* player)
    {
        if (!player)
            return false;
        uint32 const itemId = g_triggerItemId.load(std::memory_order_relaxed);
        if (!itemId)
            return false;
        if (player->GetItemCount(itemId) > 0)
            return false;

        // A missing item template makes AddItem log and drop the grant; fail loudly instead.
        ItemTemplate const* proto = sObjectMgr->GetItemTemplate(itemId);
        if (!proto)
        {
            LOG_ERROR("server.loading", "PrioCast: trigger item {} has no item_template row; cannot grant it", itemId);
            return false;
        }
        // Training-cost text would be appended to the tooltip for these classes only.
        if (HasTrainingText(proto))
            LOG_WARN("server.loading", "PrioCast: trigger item {} uses class {}; the tooltip may show training text", itemId, proto->Class);
        // The core only calls OnUse for the script bound to the item's ScriptId, so an
        // item without ScriptName is inert however correct everything else is.
        if (!proto->ScriptId)
            LOG_ERROR("server.loading", "PrioCast: trigger item {} has no ScriptName; set it to PrioCastItemScript or presses will do nothing", itemId);

        if (!player->AddItem(itemId, 1))
        {
            LOG_ERROR("server.loading", "PrioCast: could not add trigger item {} to player {}", itemId, player->GetName());
            return false;
        }
        return true;
    }

    std::string GetTriggerItemName()
    {
        ItemTemplate const* proto = sObjectMgr->GetItemTemplate(g_triggerItemId.load(std::memory_order_relaxed));
        if (!proto)
            return {};
        // AzerothCore renamed the display name to Name1; accept either spelling.
        if constexpr (requires { proto->Name1; })
            return proto->Name1;
        else
            return std::string{};
    }

    bool EnsureTriggerItemForSync(Player* player)
    {
        if (!player)
            return false;
        uint32 const itemId = g_triggerItemId.load(std::memory_order_relaxed);
        if (!itemId)
            return true;    // no trigger item configured: nothing to require
        if (player->GetItemCount(itemId) > 0)
            return true;
        if (g_triggerItemAutoGrant.load(std::memory_order_relaxed) && GrantTriggerItem(player))
            return true;

        SystemMsg(player, "you must carry the PrioCast trigger item (ID " + std::to_string(itemId) + ") before syncing a rotation");
        return false;
    }

    bool HandleTriggerItemUse(Player* player, Item* item)
    {
        if (!player || !item || !IsTriggerItem(item->GetEntry()))
            return false;
        if (!IsPrioCastEnabled())
            return true;
        // Returning true stops the core's CastItemUseSpell, so the carrier spell
        // is never validated against caster auras and never executes.
        // Deferred like the spell path: never cast from inside the item handler.
        ObjectGuid guid = player->GetGUID();
        player->m_Events.AddEventAtOffset([guid]()
        {
            if (Player* current = ObjectAccessor::FindPlayer(guid))
                EvaluateStoredPayload(current);
        }, Milliseconds(1));
        return true;
    }
}
