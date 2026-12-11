// Test stub for the DatabaseEnv interface used by the offline server tests.
#pragma once
// stub: records Character DB calls instead of executing SQL
#include "../stubs.h"

struct QueryResultFieldMetadata;
class Field {
public:
    uint64 u64 = 0;
    std::string str;
    template<typename T> T Get() const;
};
template<> inline uint64 Field::Get<uint64>() const { return u64; }
template<> inline std::string Field::Get<std::string>() const { return str; }

struct StubQueryResult {
    // AC ResultSet contract: Fetch() returns a POINTER INTO AN ARRAY OF FIELDS
    // for the current row (module indexes f[0], f[1], ...), positioned on row 0;
    // NextRow() advances and reports whether another row exists.
    std::vector<std::vector<Field>> rows;
    size_t index = 0;
    bool NextRow() {
        if (rows.empty()) return false;
        if (index + 1 < rows.size()) { ++index; return true; }
        return false;
    }
    Field* Fetch() { return rows.empty() || index >= rows.size() ? nullptr : rows[index].data(); }
    uint64 GetRowCount() const { return rows.size(); }
};
using QueryResult = std::shared_ptr<StubQueryResult>;
struct StubSqlTransaction { std::vector<std::string> statements; void Append(std::string const& sql) { statements.push_back(sql); } };
using SQLTransaction = std::shared_ptr<StubSqlTransaction>;

struct StubParsedRotationRow {
    uint64 guid = 0;
    std::string priority = "1";
    std::string spellId = "5308";
    std::string itemId = "0";
    std::string hasConditions = "0";
    std::string noPowerPolicy = "0";
    std::string conditionAst = "0;";
    std::string targets = "0;";
};

class StubCharacterDatabase {
public:
    std::vector<std::string> execCalls;
    std::vector<std::pair<uint64, std::string>> preloadRows;
    std::vector<StubParsedRotationRow> preloadParsedRows;
    std::unordered_map<uint64, std::string> preloadRotationNames;
    bool schemaReady = false;
    bool rotationNameColumnReady = false;
    bool parsedSchemaReady = false;
    bool metaSchemaReady = false;
    bool metaMarkerPresent = false;
    std::string metaMarkerValue;
    void seedMetaMarker(std::string value) { metaMarkerPresent = true; metaMarkerValue = std::move(value); }
    bool simulateSchemaCreationFailure = false;  // when set, the DDL "fails" -> verification query returns nullptr
    std::unordered_set<std::string> missingSchemaColumns;
    void Execute(std::string const& sql) { trackSchema(sql); execCalls.push_back(sql); }
    void DirectExecute(std::string const& sql) { trackSchema(sql); execCalls.push_back(sql); }
    SQLTransaction BeginTransaction() { return failBeginTransaction ? nullptr : std::make_shared<StubSqlTransaction>(); }
    void CommitTransaction(SQLTransaction const& transaction) {
        if (!transaction) return;
        committedTransactions.push_back(transaction->statements);
        for (std::string const& sql : transaction->statements) {
            execCalls.push_back(sql);
            if (sql == "DELETE FROM `prio_cast_config`") {
                preloadRows.clear();
                preloadRotationNames.clear();
            } else if (sql == "DELETE FROM `prio_cast_config_parsed`") {
                preloadParsedRows.clear();
            }
            auto marker = sql.find("VALUES ('rotation_compatibility', '");
            if (marker != std::string::npos) {
                marker += std::string("VALUES ('rotation_compatibility', '").size();
                auto end = sql.rfind("')");
                if (end != std::string::npos && end >= marker) {
                    metaMarkerValue = sql.substr(marker, end - marker);
                    metaMarkerPresent = true;
                }
            }
        }
    }
    std::vector<std::vector<std::string>> committedTransactions;
    bool failBeginTransaction = false;
    QueryResult Query(std::string const& sql) {
        if (sql.find("SHOW COLUMNS") != std::string::npos) {
            bool ready = !simulateSchemaCreationFailure;
            bool meta = sql.find("prio_cast_config_meta") != std::string::npos;
            bool parsed = sql.find("prio_cast_config_parsed") != std::string::npos;
            if (meta) ready = ready && metaSchemaReady;
            else if (parsed) ready = ready && parsedSchemaReady;
            else ready = ready && schemaReady;
            if (sql.find("rotation_name") != std::string::npos) ready = ready && rotationNameColumnReady;
            auto like = sql.rfind("LIKE '");
            if (like != std::string::npos) {
                std::string column = sql.substr(like + 6);
                auto end = column.find(static_cast<char>(39)); if (end != std::string::npos) column.resize(end);
                if (missingSchemaColumns.count(column)) ready = false;
            }
            if (!ready) return nullptr;
            auto res = std::make_shared<StubQueryResult>(); Field column;
            column.str = "present"; res->rows.push_back({ std::move(column) }); return res;
        }
        if (sql.find("SHOW TABLES") != std::string::npos) {
            bool isMeta = sql.find("prio_cast_config_meta") != std::string::npos;
            bool isParsed = sql.find("prio_cast_config_parsed") != std::string::npos;
            bool ready = isMeta ? metaSchemaReady : (isParsed ? parsedSchemaReady : schemaReady);
            if (!ready) return nullptr;
            auto res = std::make_shared<StubQueryResult>(); Field marker;
            marker.str = isMeta ? "prio_cast_config_meta" : (isParsed ? "prio_cast_config_parsed" : "prio_cast_config");
            res->rows.push_back({ std::move(marker) }); return res;
        }
        if (sql.find("COUNT(*)") != std::string::npos && sql.find("prio_cast_config_meta") != std::string::npos) {
            if (!metaSchemaReady || simulateSchemaCreationFailure) return nullptr;
            auto res = std::make_shared<StubQueryResult>(); Field count;
            count.str = metaMarkerPresent ? "1" : "0"; res->rows.push_back({ std::move(count) }); return res;
        }
        if (sql.find("SELECT `meta_value` FROM `prio_cast_config_meta`") != std::string::npos) {
            if (!metaSchemaReady || simulateSchemaCreationFailure || !metaMarkerPresent) return nullptr;
            auto res = std::make_shared<StubQueryResult>(); Field value;
            value.str = metaMarkerValue; res->rows.push_back({ std::move(value) }); return res;
        }
        if (sql.find("FROM `prio_cast_config_parsed`") != std::string::npos) {
            if (preloadParsedRows.empty()) return nullptr;
            auto res = std::make_shared<StubQueryResult>();
            for (auto const& r : preloadParsedRows) {
                Field guid; guid.u64 = r.guid;
                auto text = [](std::string const& value) { Field f; f.str = value; return f; };
                res->rows.push_back({ std::move(guid), text(r.priority), text(r.spellId), text(r.itemId), text(r.hasConditions),
                    text(r.noPowerPolicy), text(r.conditionAst), text(r.targets) });
            }
            return res;
        }
        if (preloadRows.empty()) return nullptr;
        auto res = std::make_shared<StubQueryResult>();
        for (auto const& r : preloadRows) {
            Field guid; guid.u64 = r.first;
            Field payload; payload.str = r.second;
            Field name; auto nameIt = preloadRotationNames.find(r.first); name.str = nameIt == preloadRotationNames.end() ? "" : nameIt->second;
            res->rows.push_back({ std::move(guid), std::move(payload), std::move(name) });
        }
        return res;
    }
    void reset() { execCalls.clear(); committedTransactions.clear(); preloadRows.clear(); preloadParsedRows.clear(); preloadRotationNames.clear(); schemaReady = false; rotationNameColumnReady = false; parsedSchemaReady = false; metaSchemaReady = false; metaMarkerPresent = false; metaMarkerValue.clear(); simulateSchemaCreationFailure = false; missingSchemaColumns.clear(); failBeginTransaction = false; }
private:
    void trackSchema(std::string const& sql) {
        // mirrors MySQL semantics: DDL fails silently when the user lacks CREATE rights
        if (sql.find("CREATE TABLE") != std::string::npos && sql.find("`prio_cast_config_meta`") != std::string::npos)
            metaSchemaReady = !simulateSchemaCreationFailure;
        else if (sql.find("CREATE TABLE") != std::string::npos && sql.find("`prio_cast_config_parsed`") != std::string::npos)
            parsedSchemaReady = !simulateSchemaCreationFailure;
        else if (sql.find("CREATE TABLE") != std::string::npos && sql.find("`prio_cast_config`") != std::string::npos) {
            schemaReady = !simulateSchemaCreationFailure;
            if (sql.find("`rotation_name`") != std::string::npos) rotationNameColumnReady = !simulateSchemaCreationFailure;
        }
    }
};
extern StubCharacterDatabase CharacterDatabase;
