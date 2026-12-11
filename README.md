# PrioCast

PrioCast lets players build and run priority spell rotations in-game through a single macro. The addon is highly configurable by players, while an AzerothCore server module remains authoritative for validation, restrictions, and casts.

## Background

PrioCast began after I set up a local server so I could play with my partner and nephews. We often play on controllers, where comfortable button bindings are in short supply. My nephew kept asking why Overpower, Execute, and Victory Rush could not share one button; standard macros stop when a global cooldown is active. I started building a priority-based, one-button rotation system to solve that problem. It grew into this highly client-configurable addon and server-authoritative AzerothCore module.

The trigger design was inspired by **[mod-rotation](https://github.com/Maddnes95/mod-rotation)** by **[Maddnes95](https://github.com/Maddnes95)**. Its use of a server-side test spell as the trigger, rather than server messages, offered a neat way to avoid latency and message-backlog problems; PrioCast now uses a module-owned trigger item on the same principle, using an item-use hook to intercept the carrier. Thank you for the idea.

## Screenshots

**Rotation**

![rotation](https://raw.githubusercontent.com/rkr87/mod-prio-cast/refs/heads/master/.docs/.assets/rotation.jpg)

**Auto-Suggest**

![auto-suggest](https://raw.githubusercontent.com/rkr87/mod-prio-cast/refs/heads/master/.docs/.assets/auto-suggest.png)

**Condition Explanations**

![condition-explainer](https://raw.githubusercontent.com/rkr87/mod-prio-cast/refs/heads/master/.docs/.assets/condition-explainer.png)

**Rotation List**

![rotation-list](https://raw.githubusercontent.com/rkr87/mod-prio-cast/refs/heads/master/.docs/.assets/rotation-list.jpg)

**Guide**

![guide](https://raw.githubusercontent.com/rkr87/mod-prio-cast/refs/heads/master/.docs/.assets/guide.png)

## Players

### Install and open the addon

1. Copy `addon/PrioCast/` into the 3.3.5a client's `Interface/AddOns/PrioCast/` folder.
2. Enable **PrioCast** at the character selection screen.
3. Log in and open the window with `/pcconfig`, `/pcc`, or the PrioCast minimap button. The realm must also be running `mod-prio-cast`.

### Build, save, and run a rotation

1. In **Rotation**, add spells in priority order. Use the spell picker, optional per-row **Conditions**, and a target override if needed. Unknown spells can remain disabled in local lists; only eligible rows are synced.
2. Save the rotation as a named list, then use **Lists → Sync** to send it to the server for this character. Sync is available only while you carry the realm's trigger item; without it, rotations can still be built and saved locally.
3. Put the character's **PrioCast** trigger macro on the action bar and press it to evaluate the synced rotation.

For example, a simple priority list might be:

| Priority | Spell | Conditions |
|---:|---|---|
| 1 | Rend | `!aura(@target,@self):Rend` |
| 2 | Execute | *(none)* |
| 3 | Overpower | *(none)* |
| 4 | Sweeping Strikes | `enemies(10)>=2` |
| 5 | Mortal Strike | *(none)* |

The editor offers condition suggestions. 

Combine checks with `AND`, `OR`, and parentheses; negate checks with `!`; leave the field blank for an unconditional row. 

Some checks can use unit specs—for example, measure distance from focus or a named unit, or count enemies around your pet: `distance(@focus,@self)<10`, `distance(@unit(ExactName),@self)<10`, or `enemies(8,@pet)>0`. 

If a row's target or any condition refers to `@focus`, that entire row is omitted while focus is unset. Active-list rows automatically re-sync when focus changes or a higher spell rank is learned, so stale focus references are cleared and spell ranks stay current.

The addon’s **Guide** tab helps players build rotations, choose conditions, and understand how the trigger evaluates rows.

### Saved lists

- Named rotation lists and the active list are stored locally **per character**. The server stores one current rotation per character.
- Rows that use a condition or target spec disabled by the realm are not synced. Realm restrictions and row/log limits are loaded automatically when you log in.
- Use **Import/Export** in the addon to transfer rotation text.

## Realm administrators

### Install the server module

1. Copy `mod-prio-cast/` into the AzerothCore checkout's `modules/` directory:

   ```text
   <azerothcore>/modules/mod-prio-cast/
   ```

2. Re-run CMake and rebuild `worldserver` using the normal AzerothCore build process.
3. Install the module's current character-database schema (see **Database schema** below), then restart `worldserver`.
4. Confirm the startup log reports that the rotation and parsed-rotation tables are ready. The addon sends `.pc p2 init` automatically on login to receive rotation metadata, realm restrictions, limits, and debug access. Every `.pc` message must carry the protocol envelope (`p2` for protocol 2); a bare `.pc init` is rejected as `protocol-mismatch: client=missing`.

The configuration template is located at `mod-prio-cast/conf/mod-prio-cast.conf.dist`. During the build process, AzerothCore copies this file to `configs/modules/mod-prio-cast.conf.dist`. To override the default settings, duplicate that copied file in the same directory and rename it to `configs/modules/mod-prio-cast.conf`.

### Database schema

The current schema is documented in `mod-prio-cast/data/sql/db-characters/prio_cast_config.sql`. It contains:

- `prio_cast_config`: the per-character raw rotation and its name.
- `prio_cast_config_parsed`: validated, structured, priority-ordered entries used during trigger execution.
- `prio_cast_config_meta`: the last-seen protocol and effective server settings used to validate stored rotations.

The module creates and verifies the required tables at startup. It compares a compatibility marker and submits one database transaction to clear both rotation tables whenever the marker is missing or the protocol, rotation-rule revision, or effective server settings change. The SQL file is also available for administrators who prefer to provision the schema themselves.

The trigger executes the validated parsed representation, not the raw upload text; raw text remains available for addon synchronization. On login, the addon syncs the active local saved list after requesting server details only when the character carries the trigger item, even if the server already reports a rotation.

### Security controls

PrioCast is server-authoritative: the addon edits and transmits a rotation, but the module validates it, applies realm policy, checks spell availability and castability, and performs the cast. Available administrator controls include:

- **Master switch:** `PrioCast.Enabled = 0` disables the trigger and PrioCast protocol operations.
- **Control who can use rotations:** set `PrioCast.TriggerItemAutoGrant = 0` to stop handing out the trigger item automatically. The server rejects rotation sync uploads from characters that do not carry `PrioCast.TriggerItemId`; the addon keeps local build/save available but disables **Lists → Sync** until the item is held.
- **Limit accepted rotation size:** `PrioCast.MaxEntries` can lower the row cap from the hard maximum of 32.
- **Trigger under crowd control:** the module registers the item at startup without a SQL import. `PrioCast.TriggerCarrierSpellId` chooses the carrier the item-use hook intercepts: **42292** (PvP trinket) lets rotations trigger while feared, stunned or confused, **47322** (the old trigger spell) only allows triggering while free to act. No client patch is required; restart after changing it. An existing `item_template` row keeps its other properties; the module sets its script, carrier and display in memory.
- **Disable unwanted conditions:** `PrioCast.DisabledConditions` rejects any row using a listed condition. `PrioCast.DisabledTargets` rejects rows using selected target-spec types; `spec` in the condition deny-list disables explicit `@` target specs.
- **Cap client-requested server logging:** `PrioCast.MaxClientLogLevel` limits ordinary players' debug detail (`off`, `casts`, `errors`, `rows`, `verbose`). Keep production logging low to reduce server messages. GMs and administrators may select higher detail.
- **Restrict diagnostics by privilege:** the addon's GM-only **Debug** tab sends a condition diagnostic operation that requires GM-level access. It tests up to six conditions without casting: enter one per line for separate results, or combine checks with `AND` and `OR` for one result. For example, `power` reports the current resource value, while `power>=50` returns true or false.
- **Validate and throttle uploads:** incoming rotations are checked before storage; chunked uploads have size/count limits and upload cooldowns. A per-player evaluation flood guard also limits excessive trigger processing.

Disabled checks fail closed at the row level: if a row contains a realm-disabled condition or target spec, that row is rejected rather than silently running with the restriction removed. Review the full option descriptions and defaults in `mod-prio-cast/conf/mod-prio-cast.conf.dist`.


### Addon/server protocol and release tracking

The addon and server must use the same protocol to communicate. Addon release numbers do not block communication when the protocol matches; the server's maximum addon release is only used to show an update notice. The footer in the addon window shows the installed module/client releases and protocols. A protocol mismatch prevents communication and requires installing matching releases from the repository.

| Protocol | Latest server release | Latest addon release | Status |
| --- | --- | --- | --- |
| 2 | 2.0.0 | 2.0.0 | Current |
| 1 | 1.0.11 | 1.0.6 | Legacy |
