// Persistent storage operations for character rotations and server settings.
#include "PrioCastInternal.h"
#include "PrioCastSchema.h"

#include "DatabaseEnv.h"
#include "Log.h"
#include "QueryResult.h"

#include <cctype>
#include <cmath>
#include <cstdlib>
#include <iomanip>
#include <sstream>
#include <string>
#include <unordered_map>
#include <utility>

namespace PrioCast::Server
{
    using Conditions::ParsedPayload;
    using Conditions::Entry;


    std::unordered_map<uint64, std::string> g_storedConfig; // raw wire retained for addon login initialisation and upload acknowledgements
    std::unordered_map<uint64, std::shared_ptr<ParsedPayload const>> g_storedParsedConfig;
    std::unordered_map<uint64, std::string> g_rotationNames;
    std::mutex g_storedConfigMutex;

    void AppendCount(std::string& out, size_t value) { out += std::to_string(value); out += ';'; }
    void AppendString(std::string& out, std::string const& value) { AppendCount(out, value.size()); out += value; }
    std::string NumberText(double value)
    {
        std::ostringstream stream; stream << std::setprecision(17) << value; return stream.str();
    }
    std::string SerialiseGroups(std::vector<std::vector<Conditions::Atom>> const& groups)
    {
        std::string out; AppendCount(out, groups.size());
        for (auto const& group : groups)
        {
            AppendCount(out, group.size());
            for (Conditions::Atom const& atom : group)
            {
                unsigned flags = (atom.neg ? 1u : 0u) | (atom.hasNum ? 2u : 0u) | (atom.hasArg ? 4u : 0u)
                    | (atom.hasRange ? 8u : 0u) | (atom.stackCmp ? 16u : 0u) | (atom.targetSpec ? 32u : 0u)
                    | (atom.hasArg2 ? 64u : 0u) | (atom.hasArg3 ? 128u : 0u)
                    | (atom.argIsSpec ? 256u : 0u) | (atom.arg2IsSpec ? 512u : 0u) | (atom.arg3IsSpec ? 1024u : 0u);
                AppendCount(out, flags); AppendCount(out, static_cast<unsigned>(atom.op));
                AppendString(out, NumberText(atom.num)); AppendString(out, NumberText(atom.range));
                AppendString(out, atom.field); AppendString(out, atom.arg);
                AppendString(out, atom.arg2); AppendString(out, atom.arg3);
            }
        }
        return out;
    }
    bool ReadCount(std::string const& text, size_t& at, size_t& value)
    {
        size_t end = text.find(';', at); if (end == std::string::npos || end == at) return false;
        char* last = nullptr; unsigned long long n = std::strtoull(text.c_str() + at, &last, 10);
        if (!last || last != text.c_str() + end || n > 1000000) return false;
        value = static_cast<size_t>(n); at = end + 1; return true;
    }
    bool ReadString(std::string const& text, size_t& at, std::string& value)
    {
        size_t length = 0; if (!ReadCount(text, at, length) || length > text.size() - at) return false;
        value.assign(text, at, length); at += length; return true;
    }
    bool ParseDoubleToken(std::string const& token, double& value)
    {
        char* end = nullptr; value = std::strtod(token.c_str(), &end); return end && end == token.c_str() + token.size() && std::isfinite(value);
    }
    bool DeserialiseGroups(std::string const& text, std::vector<std::vector<Conditions::Atom>>& groups)
    {
        size_t at = 0, groupCount = 0; if (!ReadCount(text, at, groupCount) || groupCount > 256) return false;
        groups.clear(); groups.reserve(groupCount);
        for (size_t g = 0; g < groupCount; ++g)
        {
            size_t atomCount = 0; if (!ReadCount(text, at, atomCount) || atomCount > 256) return false;
            groups.emplace_back(); auto& group = groups.back(); group.reserve(atomCount);
            for (size_t i = 0; i < atomCount; ++i)
            {
                size_t flags = 0, op = 0; std::string num, range, field, arg, arg2, arg3;
                if (!ReadCount(text, at, flags) || !ReadCount(text, at, op) || op > 4
                    || !ReadString(text, at, num) || !ReadString(text, at, range)
                    || !ReadString(text, at, field) || !ReadString(text, at, arg)
                    || !ReadString(text, at, arg2) || !ReadString(text, at, arg3)) return false;
                Conditions::Atom atom;
                atom.neg = (flags & 1u) != 0; atom.hasNum = (flags & 2u) != 0; atom.hasArg = (flags & 4u) != 0;
                atom.hasRange = (flags & 8u) != 0; atom.stackCmp = (flags & 16u) != 0; atom.targetSpec = (flags & 32u) != 0;
                atom.hasArg2 = (flags & 64u) != 0; atom.hasArg3 = (flags & 128u) != 0;
                atom.argIsSpec = (flags & 256u) != 0; atom.arg2IsSpec = (flags & 512u) != 0; atom.arg3IsSpec = (flags & 1024u) != 0;
                atom.op = static_cast<Conditions::CmpOp>(op); atom.field = std::move(field); atom.arg = std::move(arg);
                atom.arg2 = std::move(arg2); atom.arg3 = std::move(arg3);
                double rangeValue = 0.0;
                if (!ParseDoubleToken(num, atom.num) || !ParseDoubleToken(range, rangeValue)) return false;
                atom.range = static_cast<float>(rangeValue);
                group.push_back(std::move(atom));
            }
        }
        return at == text.size();
    }
    std::string SerialiseTargets(std::vector<std::string> const& targets)
    {
        std::string out; AppendCount(out, targets.size()); for (auto const& target : targets) AppendString(out, target); return out;
    }
    bool DeserialiseTargets(std::string const& text, std::vector<std::string>& targets)
    {
        size_t at = 0, count = 0; if (!ReadCount(text, at, count) || count > 64) return false;
        targets.clear(); targets.reserve(count);
        for (size_t i = 0; i < count; ++i) { std::string target; if (!ReadString(text, at, target)) return false; targets.push_back(std::move(target)); }
        return at == text.size();
    }
    uint64 ReadDbNumber(Field const& field) { return std::strtoull(field.Get<std::string>().c_str(), nullptr, 10); }

    // MySQL treats a backslash as an escape character, so it needs doubling too.
    std::string DbEscape(std::string const& s)
    {
        std::string out;
        out.reserve(s.size() + 16);
        for (char c : s)
        {
            if (c == '\'' || c == '\\') out += c;
            out += c;
        }
        return out;
    }

    // Create the current schema at startup and verify that it is available.
    // Only additive upgrades are applied here; anything else is handled outside
    // the module, as breaking changes bump the protocol and clear stored rows.
    bool DbEnsureSchema()
    {
        for (char const* statement : PRIOCAST_SCHEMA_STATEMENTS)
            CharacterDatabase.DirectExecute(statement);

        auto HasColumn = [](char const* table, char const* column)
        {
            QueryResult result = CharacterDatabase.Query("SHOW COLUMNS FROM `" + std::string(table) + "` LIKE '" + column + "'");
            return result && result->GetRowCount() > 0;
        };

        // Additive upgrade for installs created before item rows were persisted.
        // CREATE TABLE IF NOT EXISTS cannot add a column, and without this the
        // parsed insert would fail on every sync after an upgrade. Existing rows
        // keep item_id = 0, which is exactly right for the spell rows they hold.
        if (!HasColumn("prio_cast_config_parsed", "item_id"))
        {
            CharacterDatabase.DirectExecute(
                "ALTER TABLE `prio_cast_config_parsed` ADD COLUMN `item_id` INT UNSIGNED NOT NULL DEFAULT 0 AFTER `spell_id`");
            LOG_INFO("server.loading", "PrioCast: added prio_cast_config_parsed.item_id for item rotation rows");
        }
        auto HasTable = [](char const* table)
        {
            QueryResult result = CharacterDatabase.Query("SHOW TABLES LIKE '" + std::string(table) + "'");
            return result && result->GetRowCount() > 0;
        };
        bool schemaValid = HasTable("prio_cast_config") && HasTable("prio_cast_config_parsed")
            && HasTable("prio_cast_config_meta");
        for (char const* column : { "player_guid", "payload", "rotation_name", "updated_at" })
            schemaValid = schemaValid && HasColumn("prio_cast_config", column);
        for (char const* column : { "player_guid", "priority", "spell_id", "item_id", "has_conditions", "no_power_policy", "condition_ast", "targets" })
            schemaValid = schemaValid && HasColumn("prio_cast_config_parsed", column);
        for (char const* column : { "meta_key", "meta_value" })
            schemaValid = schemaValid && HasColumn("prio_cast_config_meta", column);
        if (schemaValid)
        {
            LOG_INFO("server.loading", "PrioCast: rotation, parsed-rotation and compatibility schemas verified");
            return true;
        }
        LOG_ERROR("server.loading", "PrioCast: rotation or compatibility schema MISSING after auto-create attempt — stored rotations will NOT persist safely. "
            "Grant CREATE/SELECT/INSERT/UPDATE/DELETE on the characters schema DB user, or provision the current tables from data/sql/db-characters/prio_cast_config.sql");
        return false;
    }

    void DbClearStoredRotationCache()
    {
        std::lock_guard<std::mutex> lock(g_storedConfigMutex);
        g_storedConfig.clear();
        g_storedParsedConfig.clear();
        g_rotationNames.clear();
    }

    namespace
    {
        bool MatchesPreviousSignatureWithoutDebugCap(std::string previous, std::string const& current)
        {
            std::string const field = ";maxClientLogLevel=";
            size_t const start = previous.find(field);
            if (start == std::string::npos) return false;
            size_t const end = previous.find(';', start + field.size());
            if (end == std::string::npos) return false;
            previous.erase(start, end - start);
            return previous == current;
        }
    }

    bool DbCheckRotationCompatibility()
    {
        std::string const current = RotationCompatibilitySignature();
        QueryResult countResult = CharacterDatabase.Query(
            "SELECT CAST(COUNT(*) AS CHAR) FROM `prio_cast_config_meta` WHERE `meta_key` = 'rotation_compatibility'");
        Field* countFields = countResult && countResult->GetRowCount() == 1 ? countResult->Fetch() : nullptr;
        if (!countFields)
        {
            LOG_ERROR("server.loading", "PrioCast: could not read rotation compatibility metadata; refusing to preload stored rotations");
            DbClearStoredRotationCache();
            return false;
        }

        uint64 const markerCount = ReadDbNumber(countFields[0]);
        bool hasPrevious = markerCount == 1;
        std::string previous;
        if (hasPrevious)
        {
            QueryResult markerResult = CharacterDatabase.Query(
                "SELECT `meta_value` FROM `prio_cast_config_meta` WHERE `meta_key` = 'rotation_compatibility'");
            Field* markerFields = markerResult && markerResult->GetRowCount() == 1 ? markerResult->Fetch() : nullptr;
            if (!markerFields)
            {
                LOG_ERROR("server.loading", "PrioCast: rotation compatibility marker is unreadable; refusing to preload stored rotations");
                DbClearStoredRotationCache();
                return false;
            }
            previous = markerFields[0].Get<std::string>();
        }

        if (hasPrevious && previous == current)
        {
            LOG_INFO("server.loading", "PrioCast: rotation protocol and execution settings unchanged; preserving stored rotations");
            return true;
        }
        if (hasPrevious && MatchesPreviousSignatureWithoutDebugCap(previous, current))
        {
            auto markerUpdate = CharacterDatabase.BeginTransaction();
            if (!markerUpdate)
            {
                LOG_ERROR("server.loading", "PrioCast: could not update the compatibility marker after excluding MaxClientLogLevel; refusing to preload stored rotations");
                DbClearStoredRotationCache();
                return false;
            }
            markerUpdate->Append("REPLACE INTO `prio_cast_config_meta` (`meta_key`, `meta_value`) VALUES ('rotation_compatibility', '"
                + DbEscape(current) + "')");
            CharacterDatabase.CommitTransaction(markerUpdate);
            LOG_INFO("server.loading", "PrioCast: MaxClientLogLevel is no longer part of rotation compatibility; updating the marker without deleting rotations");
            return true;
        }

        auto transaction = CharacterDatabase.BeginTransaction();
        if (!transaction)
        {
            LOG_ERROR("server.loading", "PrioCast: could not begin compatibility-reset transaction; refusing to preload stored rotations");
            DbClearStoredRotationCache();
            return false;
        }
        transaction->Append("DELETE FROM `prio_cast_config`");
        transaction->Append("DELETE FROM `prio_cast_config_parsed`");
        transaction->Append("REPLACE INTO `prio_cast_config_meta` (`meta_key`, `meta_value`) VALUES ('rotation_compatibility', '"
            + DbEscape(current) + "')");
        // AzerothCore commits asynchronously: keep the runtime cache empty and do
        // not immediately preload rows that the queued deletes have not removed yet.
        CharacterDatabase.CommitTransaction(transaction);
        DbClearStoredRotationCache();

        if (!hasPrevious)
            LOG_WARN("server.loading", "PrioCast: no prior rotation compatibility marker; submitted a transaction to delete unversioned rotations and record current protocol/settings");
        else
            LOG_WARN("server.loading", "PrioCast: rotation protocol or execution settings changed; submitted a transaction to delete stored rotations and record the new compatibility state");
        return false;
    }

    void DbPreload()
    {
        std::unordered_map<uint64, std::string> loaded;
        std::unordered_map<uint64, std::string> loadedNames;
        std::unordered_map<uint64, ParsedPayload> parsedRowsLoaded;
        if (QueryResult result = CharacterDatabase.Query("SELECT `player_guid`, `payload`, `rotation_name` FROM `prio_cast_config`"))
        {
            do
            {
                Field* f = result->Fetch();
                uint64 guid = f[0].Get<uint64>();
                std::string payload = f[1].Get<std::string>();
                loaded[guid] = payload;
                loadedNames[guid] = f[2].Get<std::string>();
            } while (result->NextRow());
        }
        if (QueryResult parsedResult = CharacterDatabase.Query(
            "SELECT `player_guid`, CAST(`priority` AS CHAR), CAST(`spell_id` AS CHAR), CAST(`item_id` AS CHAR), "
            "CAST(`has_conditions` AS CHAR), CAST(`no_power_policy` AS CHAR), `condition_ast`, `targets` "
            "FROM `prio_cast_config_parsed` ORDER BY `player_guid`, `priority`"))
        {
            do
            {
                Field* f = parsedResult->Fetch(); if (!f) continue;
                uint64 guid = f[0].Get<uint64>();
                size_t priority = static_cast<size_t>(ReadDbNumber(f[1]));
                uint64 spellId = ReadDbNumber(f[2]);
                uint64 itemId = ReadDbNumber(f[3]);
                uint64 hasConditions = ReadDbNumber(f[4]);
                uint64 policy = ReadDbNumber(f[5]);
                // An entry must name a spell or an item; neither means a corrupt row.
                if (priority == 0 || priority > MAX_ENTRIES_HARD || (spellId == 0 && itemId == 0)
                    || policy < 1 || policy > 2) continue;
                Entry entry; entry.spellId = static_cast<uint32_t>(spellId);
                entry.itemId = static_cast<uint32_t>(itemId); entry.isItem = itemId != 0;
                entry.hasConditions = hasConditions != 0;
                entry.hasNoPowerPolicy = policy != 0; entry.noPowerStop = policy == 2;
                if (!DeserialiseGroups(f[6].Get<std::string>(), entry.groups)
                    || !DeserialiseTargets(f[7].Get<std::string>(), entry.targets)) continue;
                ParsedPayload& rotation = parsedRowsLoaded[guid];
                if (rotation.entries.size() < priority) rotation.entries.resize(priority);
                rotation.entries[priority - 1] = std::move(entry);
            } while (parsedResult->NextRow());
        }
        std::unordered_map<uint64, std::shared_ptr<ParsedPayload const>> parsedLoaded;
        for (auto& item : parsedRowsLoaded)
        {
            // An entry is valid when it names a spell or an item. Requiring a
            // spell id would discard every rotation containing an item row.
            bool valid = !item.second.entries.empty();
            for (Entry const& entry : item.second.entries)
                if (!entry.spellId && !(entry.isItem && entry.itemId)) valid = false;
            if (valid) parsedLoaded[item.first] = std::make_shared<ParsedPayload const>(std::move(item.second));
        }
        std::lock_guard<std::mutex> lock(g_storedConfigMutex);
        g_storedConfig = std::move(loaded);
        g_storedParsedConfig = std::move(parsedLoaded);
        g_rotationNames = std::move(loadedNames);
        LOG_INFO("server.loading", "PrioCast: preloaded {} raw rotation(s) and {} validated parsed rotation(s)",
            static_cast<uint32>(g_storedConfig.size()), static_cast<uint32>(g_storedParsedConfig.size()));
    }

    std::string DbSaveSql(uint64 guid, std::string const& payload, std::string const& name)
    {
        return "REPLACE INTO `prio_cast_config` (`player_guid`, `payload`, `rotation_name`) VALUES ("
            + std::to_string(guid) + ", '" + DbEscape(payload) + "', '" + DbEscape(name) + "')";
    }

    std::vector<std::string> DbSaveParsedSql(uint64 guid, ParsedPayload const& parsed)
    {
        std::vector<std::string> statements;
        statements.push_back("DELETE FROM `prio_cast_config_parsed` WHERE `player_guid` = " + std::to_string(guid));
        for (size_t i = 0; i < parsed.entries.size(); ++i)
        {
            Entry const& entry = parsed.entries[i];
            uint8_t policy = entry.hasNoPowerPolicy ? (entry.noPowerStop ? 2 : 1) : 0;
            // Item rows have no spell id; their identity lives in item_id, which
            // the trigger reads back. Dropping it here is what made items vanish
            // from the parsed table.
            statements.push_back(
                "INSERT INTO `prio_cast_config_parsed` (`player_guid`, `priority`, `spell_id`, `item_id`, `has_conditions`, `no_power_policy`, `condition_ast`, `targets`) VALUES ("
                + std::to_string(guid) + ", " + std::to_string(i + 1) + ", "
                + std::to_string(entry.isItem ? 0 : entry.spellId) + ", "
                + std::to_string(entry.isItem ? entry.itemId : 0) + ", "
                + (entry.hasConditions ? "1" : "0") + ", " + std::to_string(policy) + ", '"
                + DbEscape(SerialiseGroups(entry.groups)) + "', '" + DbEscape(SerialiseTargets(entry.targets)) + "')");
        }
        return statements;
    }

        bool StorePayload(uint64 guid, std::string const& payload, ParsedPayload const& parsed, std::string const& name)
    {
        // A single InnoDB transaction keeps raw wire, rotation name and compiled
        // rows in lockstep. Do not publish cache state if transaction setup fails.
        auto transaction = CharacterDatabase.BeginTransaction();
        if (!transaction) return false;
        transaction->Append(DbSaveSql(guid, payload, name));
        for (std::string const& sql : DbSaveParsedSql(guid, parsed))
            transaction->Append(sql);
        CharacterDatabase.CommitTransaction(transaction);
        {
            std::lock_guard<std::mutex> lock(g_storedConfigMutex);
            g_storedConfig[guid] = payload;
            g_storedParsedConfig[guid] = std::make_shared<ParsedPayload const>(parsed);
            g_rotationNames[guid] = name;
        }
        return true;
    }

    bool DbClear(uint64 guid)
    {
        auto transaction = CharacterDatabase.BeginTransaction();
        if (!transaction) return false;
        transaction->Append("DELETE FROM `prio_cast_config` WHERE `player_guid` = " + std::to_string(guid));
        transaction->Append("DELETE FROM `prio_cast_config_parsed` WHERE `player_guid` = " + std::to_string(guid));
        CharacterDatabase.CommitTransaction(transaction);
        return true;
    }

    // A quote is legal: aura names such as "Nature's Grasp" contain one.
    bool PayloadSafeForDb(std::string const& s)
    {
        for (unsigned char c : s)
            if (c < 0x20 || c == 0x7f)
                return false;
        return true;
    }

    // shared tail of `.pc set` and completed chunked uploads: validate and
    // persist the raw payload, parsed rows, and rotation name together.
    SaveResult SavePayloadFromWire(uint64 guidKey, std::string const& payload, std::string const& rotationName,
        size_t sizeCap, uint32& entriesOut, uint32& invalidRowsOut, uint32& nonRotationRowsOut)
    {
        entriesOut = 0;
        invalidRowsOut = 0;
        nonRotationRowsOut = 0;
        if (payload.empty())
            return SaveResult::Empty;
        if (payload.size() > sizeCap)
            return SaveResult::TooLong;
        if (!PayloadSafeForDb(payload))
            return SaveResult::InvalidChars;
        ParsedPayload parsed = ParseEntries(payload);
        // Rows the addon filters out of the picker.
        for (size_t i = parsed.entries.size(); i-- > 0;)
        {
            Entry const& entry = parsed.entries[i];
            if (entry.isItem || !IsNonRotationSpellRow(entry.spellId))
                continue;
            parsed.entries.erase(parsed.entries.begin() + static_cast<long>(i));
            ++nonRotationRowsOut;
        }
        invalidRowsOut = parsed.invalidConditionRows;
        if (parsed.tooManyEntries)
            return SaveResult::TooManyEntries;
        if (parsed.entries.empty())
            return SaveResult::NoEntries;
        if (!StorePayload(guidKey, payload, parsed, rotationName))
            return SaveResult::PersistenceFailure;
        entriesOut = static_cast<uint32>(parsed.entries.size());
        return SaveResult::Ok;
    }

    void ClearPayload(uint64 guid)
    {
        if (!DbClear(guid))
            return;
        std::lock_guard<std::mutex> lock(g_storedConfigMutex);
        g_storedConfig.erase(guid);
        g_storedParsedConfig.erase(guid);
        g_rotationNames.erase(guid);
    }

    std::string GetStoredPayload(uint64 guid)
    {
        std::lock_guard<std::mutex> lock(g_storedConfigMutex);
        auto it = g_storedConfig.find(guid);
        return it == g_storedConfig.end() ? std::string() : it->second;
    }

    std::shared_ptr<ParsedPayload const> GetStoredParsedPayload(uint64 guid)
    {
        std::lock_guard<std::mutex> lock(g_storedConfigMutex);
        auto it = g_storedParsedConfig.find(guid);
        return it == g_storedParsedConfig.end() ? nullptr : it->second;
    }

    std::string GetStoredRotationName(uint64 guid)
    {
        std::lock_guard<std::mutex> lock(g_storedConfigMutex);
        auto it = g_rotationNames.find(guid);
        return it == g_rotationNames.end() ? std::string() : it->second;
    }


} // namespace PrioCast::Server
