-- PrioCast — the rotation trigger item.
-- Item 60010 fires the stored rotation through ItemScript::OnUse, which is the
-- only activation path the client never validates against caster auras. The
-- carrier spell (47322) never executes: the handler swallows it.
--
-- ScriptName must match the PrioCastItemScript instance exactly; the core only
-- calls OnUse for the script bound to the item's own ScriptId.
--
-- Class/subclass are Miscellaneous/Junk so the client appends no training-cost
-- text. The icon is substituted client-side by the addon, so DisplayInfoID only
-- needs to be a valid row.
DELETE FROM `item_template` WHERE `entry` = 60010;
INSERT INTO `item_template`
    (`entry`, `class`, `subclass`, `name`, `displayid`, `Quality`, `Flags`,
     `BuyCount`, `InventoryType`, `ItemLevel`, `RequiredLevel`, `stackable`,
     `spellid_1`, `spelltrigger_1`, `spellcharges_1`, `spellcooldown_1`,
     `spellcategory_1`, `spellcategorycooldown_1`, `bonding`, `description`,
     `ScriptName`)
VALUES
    (60010, 15, 0, 'PrioCast Rotation', 6333, 1, 0,
     1, 0, 1, 0, 1,
     47322, 0, 0, -1,
     0, -1, 1, 'Use to run your saved rotation.',
     'PrioCastItemScript');
