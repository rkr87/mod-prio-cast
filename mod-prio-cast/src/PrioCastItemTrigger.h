// Trigger-item identity: the item players use to fire a rotation.
#pragma once

#include <cstdint>
#include <string>

class Item;
class Player;

namespace PrioCast::Server
{
    // True when the item entry is the configured rotation trigger.
    bool IsTriggerItem(uint32_t itemId);

    // Grants one trigger item when the player has none. Returns true when an item was added.
    bool GrantTriggerItem(Player* player);

    // Localised item name from item_template, or empty when the template is missing.
    std::string GetTriggerItemName();

    // Boot-time check that the item exists and has PrioCastItemScript bound.
    void ValidateTriggerItemConfig();

    // Sync gate: the player must hold the trigger item. Grants it when auto-grant is
    // enabled; otherwise reports the requirement to the player and returns false.
    bool EnsureTriggerItemForSync(Player* player);

    // ItemScript::OnUse adapter: evaluates the stored rotation and swallows the cast.
    // Returns false for any item that is not the trigger.
    bool HandleTriggerItemUse(Player* player, Item* item);
}
