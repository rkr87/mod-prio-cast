// Generated from data/sql/db-characters/prio_cast_config.sql; do not edit by hand.
#pragma once

namespace PrioCast::Server
{
    inline constexpr char const* PRIOCAST_SCHEMA_STATEMENTS[] = {
        R"PCSQL(CREATE TABLE IF NOT EXISTS `prio_cast_config` (
  `player_guid` BIGINT UNSIGNED NOT NULL,
  `payload` MEDIUMTEXT NOT NULL,
  `rotation_name` VARCHAR(24) NOT NULL DEFAULT '',
  `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`player_guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4)PCSQL",
        R"PCSQL(CREATE TABLE IF NOT EXISTS `prio_cast_config_parsed` (
  `player_guid` BIGINT UNSIGNED NOT NULL,
  `priority` TINYINT UNSIGNED NOT NULL,
  `spell_id` INT UNSIGNED NOT NULL,
  `item_id` INT UNSIGNED NOT NULL DEFAULT 0,
  `has_conditions` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `no_power_policy` TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `condition_ast` MEDIUMTEXT NOT NULL,
  `targets` MEDIUMTEXT NOT NULL,
  PRIMARY KEY (`player_guid`, `priority`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4)PCSQL",
        R"PCSQL(CREATE TABLE IF NOT EXISTS `prio_cast_config_meta` (
  `meta_key` VARCHAR(64) NOT NULL,
  `meta_value` MEDIUMTEXT NOT NULL,
  PRIMARY KEY (`meta_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4)PCSQL",
    };
}
