-- PrioCast — current per-character rotation schema.
-- The module creates missing tables at startup; existing tables must already match this schema.
-- The name is stored once with the raw wire payload, never repeated per parsed row.
CREATE TABLE IF NOT EXISTS `prio_cast_config` (
  `player_guid` BIGINT UNSIGNED NOT NULL,
  `payload` MEDIUMTEXT NOT NULL,
  `rotation_name` VARCHAR(24) NOT NULL DEFAULT '',
  `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`player_guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Validated, priority-ordered parsed entries. One row per rotation entry;
-- `condition_ast` stores compiled condition groups/atoms and `targets` stores
-- resolved target specs. No wire payload is stored in this table. Trigger
-- execution reads these rows only.
-- An entry is either a spell or an item: `spell_id` holds the spell id for spell
-- rows and 0 for item rows, which carry their id in `item_id`. Both are 0 only
-- for a malformed row, which is rejected on load.
CREATE TABLE IF NOT EXISTS `prio_cast_config_parsed` (
  `player_guid` BIGINT UNSIGNED NOT NULL,
  `priority` TINYINT UNSIGNED NOT NULL,
  `spell_id` INT UNSIGNED NOT NULL,
  `item_id` INT UNSIGNED NOT NULL DEFAULT 0,
  `has_conditions` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `no_power_policy` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `condition_ast` MEDIUMTEXT NOT NULL,
  `targets` MEDIUMTEXT NOT NULL,
  PRIMARY KEY (`player_guid`, `priority`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Records the protocol and effective execution settings used to validate stored rotations.
-- Missing or changed compatibility state clears both rotation tables before any data is loaded.
CREATE TABLE IF NOT EXISTS `prio_cast_config_meta` (
  `meta_key` VARCHAR(64) NOT NULL,
  `meta_value` MEDIUMTEXT NOT NULL,
  PRIMARY KEY (`meta_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

