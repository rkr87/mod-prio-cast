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

    namespace
    {
        constexpr uint32 TRIGGER_ITEM_DISPLAY_ID = 6333;   // INV_Misc_Book_08, replaced client-side
        constexpr uint32 ITEM_CLASS_MISC = 15;
    }

    // Builds the template the module registers itself, so no SQL import is needed.
    // Only what the use path and the client packet actually read is set; the rest
    // keeps ItemTemplate's zero defaults.
    void FillTriggerItemTemplate(ItemTemplate& proto, uint32 itemId, uint32 carrierSpellId, uint32 scriptId)
    {
        proto = ItemTemplate{};
        proto.ItemId = itemId;
        proto.Class = ITEM_CLASS_MISC;
        proto.SubClass = 0;
        proto.SoundOverrideSubclass = -1;
        proto.Name1 = "PrioCast Rotation";
        proto.DisplayInfoID = TRIGGER_ITEM_DISPLAY_ID;
        proto.Quality = 1;
        proto.BuyCount = 1;
        proto.BuyPrice = 0;
        proto.InventoryType = 0;            // INVTYPE_NON_EQUIP: usable straight from bags
        proto.AllowableClass = 0xFFFFFFFF;  // any class
        proto.AllowableRace = 0xFFFFFFFF;   // any race
        proto.ItemLevel = 1;
        proto.RequiredLevel = 0;
        proto.MaxCount = 0;
        proto.Stackable = 1;                // one per player; auto-grant never duplicates
        proto.Bonding = BIND_WHEN_PICKED_UP;   // soulbound, so it cannot be traded away
        proto.Description = "Use to run your saved rotation.";
        proto.ScriptId = scriptId;
        // The carrier spell gives the client something concrete to send. It never
        // executes: OnUse swallows the cast before CastItemUseSpell runs.
        proto.Spells[0].SpellId = static_cast<int32>(carrierSpellId);
        proto.Spells[0].SpellTrigger = ITEM_SPELLTRIGGER_ON_USE;
        proto.Spells[0].SpellCharges = 0;
        proto.Spells[0].SpellCooldown = -1;
        proto.Spells[0].SpellCategory = 0;
        proto.Spells[0].SpellCategoryCooldown = -1;
    }

    // Registers the trigger item in memory at startup, following the configured
    // entry. Existing rows keep their other properties and use the configured carrier.
    bool RegisterTriggerItem()
    {
        uint32 const itemId = g_triggerItemId.load(std::memory_order_relaxed);
        if (!itemId)
        {
            LOG_WARN("server.loading", "PrioCast: TriggerItemId is 0; rotations cannot be triggered");
            return false;
        }

        uint32 const scriptId = sObjectMgr->GetScriptId("PrioCastItemScript");
        if (!scriptId)
        {
            LOG_ERROR("server.loading", "PrioCast: script name PrioCastItemScript is unregistered; the trigger item cannot fire");
            return false;
        }

        uint32 const carrierSpellId = g_triggerCarrierSpellId.load(std::memory_order_relaxed);
        ItemTemplateContainer* store = const_cast<ItemTemplateContainer*>(sObjectMgr->GetItemTemplateStore());
        auto it = store->find(itemId);
        if (it != store->end() && it->second.ItemId == itemId && !it->second.Name1.empty())
        {
            // The module owns the trigger script and its on-use carrier.
            if (it->second.ScriptId != scriptId)
            {
                it->second.ScriptId = scriptId;
                LOG_INFO("server.loading", "PrioCast: bound PrioCastItemScript to existing trigger item {}", itemId);
            }
            it->second.Spells[0].SpellId = static_cast<int32>(carrierSpellId);
            it->second.Spells[0].SpellTrigger = ITEM_SPELLTRIGGER_ON_USE;
            LOG_INFO("server.loading", "PrioCast: trigger item {} uses configured carrier spell {} (existing template)", itemId, carrierSpellId);
            return true;
        }

        ItemTemplate& proto = (*store)[itemId];
        FillTriggerItemTemplate(proto, itemId, carrierSpellId, scriptId);

        // The core resolves item entries through a vector indexed by entry, not the
        // map, so both stores have to hold the template or AddItem cannot find it.
        auto* fast = const_cast<std::vector<ItemTemplate*>*>(sObjectMgr->GetItemTemplateStoreFast());
        if (fast->size() <= itemId)
            fast->resize(itemId + 1, nullptr);
        (*fast)[itemId] = &proto;

        LOG_INFO("server.loading", "PrioCast: registered trigger item {} ({}), carrier spell {}",
            itemId, proto.Name1, proto.Spells[0].SpellId);
        return true;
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
        ItemTemplate const* proto = sObjectMgr->GetItemTemplate(itemId);   // reads the fast store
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
        // Read the store directly: GetItemTemplate only sees rows the DB loader added.
        ItemTemplateContainer const* store = sObjectMgr->GetItemTemplateStore();
        auto it = store->find(g_triggerItemId.load(std::memory_order_relaxed));
        if (it == store->end())
            return {};
        // AzerothCore renamed the display name to Name1; accept either spelling.
        if constexpr (requires { it->second.Name1; })
            return it->second.Name1;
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
        // The player hook prevents the carrier spell from executing.
        // Evaluate on the next tick rather than inside the item handler.
        ObjectGuid guid = player->GetGUID();
        player->m_Events.AddEventAtOffset([guid]()
        {
            if (Player* current = ObjectAccessor::FindPlayer(guid))
                EvaluateStoredPayload(current);
        }, Milliseconds(1));
        return true;
    }
}
