// Server chat-command handlers for rotation and diagnostic operations.
#include "PrioCastCommand.h"
#include "PrioCastInternal.h"
#include "PrioCastItemTrigger.h"
#include "PrioCastProtocol.h"

#include "Config.h"
#include "Player.h"
#include "SharedDefines.h"
#include "WorldSession.h"

#include <algorithm>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace PrioCast::Server
{
    using Conditions::ParsedPayload;

namespace
{
    std::mutex g_stateMutex;
    std::unordered_map<uint32, uint8> g_playerDebug;
}

    void ClearPlayerDebugState(uint32 key)
    {
        std::lock_guard<std::mutex> lock(g_stateMutex);
        g_playerDebug.erase(key);
    }

    uint8 DebugLevel(Player* player)
    {
        if (!player) return DEBUG_LEVEL_OFF;
        uint8 level = DEBUG_LEVEL_OFF;
        {
            std::lock_guard<std::mutex> lock(g_stateMutex);
            auto it = g_playerDebug.find(player->GetGUID().GetCounter());
            if (it != g_playerDebug.end()) level = it->second;
        }
        WorldSession* session = player ? player->GetSession() : nullptr;
        if (session && session->GetSecurity() >= SEC_GAMEMASTER)
            return level;
        return std::min(level, g_maxClientDebugLevel.load(std::memory_order_relaxed));
    }


namespace
{

    bool IsDebugPrivileged(ChatHandler* handler)
    {
        WorldSession* session = handler ? handler->GetSession() : nullptr;
        return session && session->GetSecurity() >= SEC_GAMEMASTER;
    }

    std::string DroppedRowsSuffix(uint32 invalidConditionRows, uint32 nonRotationRows)
    {
        std::string out;
        if (invalidConditionRows)
            out += "; invalid-condition rows rejected: " + std::to_string(invalidConditionRows) + "; reason: invalid-condition";
        if (nonRotationRows)
            out += "; non-rotation rows rejected: " + std::to_string(nonRotationRows) + "; reason: profession, passive or trigger spell";
        return out;
    }

    bool IsValidRotationName(std::string const& name)
    {
        if (name.empty() || name.size() > 24) return false;
        for (unsigned char c : name)
            if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_')) return false;
        return true;
    }

    uint8 CallerLogMaximum(ChatHandler* handler)
    {
        return IsDebugPrivileged(handler) ? DEBUG_LEVEL_VERBOSE : g_maxClientDebugLevel.load(std::memory_order_relaxed);
    }

    bool HandleDebugCommand(ChatHandler* handler, Player* player, std::string const& command)
    {
        if (command.compare(0, 6, "debug ") != 0)
            return false;
        bool privileged = IsDebugPrivileged(handler);
        std::string requestedText = command.substr(6);
        if (requestedText == "on")
            requestedText = "verbose";
        if (requestedText != Trim(requestedText))
            return false;
        uint8 requested = DEBUG_LEVEL_OFF;
        if (!ParseDebugLevel(requestedText, requested))
            return false;

        uint8 maximum = g_maxClientDebugLevel.load(std::memory_order_relaxed);
        uint8 level = privileged ? requested : std::min(requested, maximum);
        {
            std::lock_guard<std::mutex> lock(g_stateMutex);
            g_playerDebug[player->GetGUID().GetCounter()] = level;
        }
        std::string response = std::string("debug: ") + DebugLevelName(level);
        if (!privileged && requested > maximum)
            response += " (requested " + std::string(DebugLevelName(requested)) + " capped by server)";
        SystemMsg(player, response);
        return true;
    }

    std::string SanitiseWireEcho(std::string_view raw)
    {
        std::string out;
        for (char c : raw)
        {
            if (out.size() >= 24) { out += "..."; break; }
            out += (c >= 32 && c < 127 && c != '"' && c != ';') ? c : '.';
        }
        return out;
    }

    void RejectProtocol(Player* player, std::string const& clientProtocol, std::string_view rawArgs = {})
    {
        std::string reply = "protocol-mismatch: client=" + (clientProtocol.empty() ? std::string("missing") : clientProtocol)
            + "; server=" + std::to_string(PRIOCAST_PROTOCOL_VERSION)
            + "; module-version=" + PRIOCAST_MODULE_VERSION
            + "; latest-addon-version=" + MAX_ADDON_VERSION;
        reply += clientProtocol.empty()
            ? "; expected the .pc p" + std::to_string(PRIOCAST_PROTOCOL_VERSION) + " envelope"
                + "; raw=\"" + SanitiseWireEcho(rawArgs) + "\""
            : "; install an addon release that uses protocol " + std::to_string(PRIOCAST_PROTOCOL_VERSION);
        SystemMsg(player, reply);
    }

    void HandleInitCommand(ChatHandler* handler, Player* player)
    {
        {
            std::lock_guard<std::mutex> lock(g_stateMutex);
            g_playerDebug[player->GetGUID().GetCounter()] = DEBUG_LEVEL_OFF;
        }
        uint64 guid = player->GetGUID().GetCounter();
        std::string stored = GetStoredPayload(guid);
        std::string name = GetStoredRotationName(guid);
        constexpr size_t detailChunkBytes = 140;
        size_t parts = stored.empty() ? 0 : (stored.size() + detailChunkBytes - 1) / detailChunkBytes;
        SystemMsg(player, "details: name=" + name + "; bytes=" + std::to_string(stored.size()) + "; parts=" + std::to_string(parts));
        for (size_t i = 0; i < parts; ++i)
            SystemMsg(player, "rotation-part " + std::to_string(i + 1) + "/" + std::to_string(parts) + ":" + stored.substr(i * detailChunkBytes, detailChunkBytes));
        SystemMsg(player, "disabled-conditions: " + GetDisabledConditionNames());
        SystemMsg(player, std::string("disabled-targets: ") + GetDisabledTargetNames());
        SystemMsg(player, std::string("debug-access: ") + (IsDebugPrivileged(handler) ? "yes" : "no"));
        SystemMsg(player, "debug: off");
        SystemMsg(player, "max-log-level: " + std::string(DebugLevelName(CallerLogMaximum(handler))));
        SystemMsg(player, "max-entries: " + std::to_string(g_maxEntries.load(std::memory_order_relaxed)));
        SystemMsg(player, "protocol-version: " + std::to_string(PRIOCAST_PROTOCOL_VERSION));
        SystemMsg(player, "module-version: " + std::string(PRIOCAST_MODULE_VERSION));
        SystemMsg(player, "max-addon-version: " + std::string(MAX_ADDON_VERSION));
        uint32 const triggerItem = g_triggerItemId.load(std::memory_order_relaxed);
        SystemMsg(player, "trigger-item-id: " + std::to_string(triggerItem));
        // The name drives the client's /use macro; the item is custom, so the client
        // cache cannot be relied on to know it.
        SystemMsg(player, "trigger-item-name: " + GetTriggerItemName());
        SystemMsg(player, std::string("trigger-carrier-spell-id: ")
            + std::to_string(g_triggerCarrierSpellId.load(std::memory_order_relaxed))
            + "; auto-grant=" + (g_triggerItemAutoGrant.load(std::memory_order_relaxed) ? "1" : "0")
            + "; held=" + (player->GetItemCount(triggerItem) > 0 ? "yes" : "no"));
        SystemMsg(player, "details-end");
    }

    bool ParseRotationNameHeader(std::string& data, std::string& name)
    {
        if (data.empty() || data[0] != 'N') return false;
        size_t colon = data.find(':', 1);
        if (colon == std::string::npos) return false;
        uint32 nameBytes = 0;
        if (!IsUInt(data.substr(1, colon - 1), nameBytes) || nameBytes > 24) return false;
        size_t nameStart = colon + 1;
        size_t nameEnd = nameStart + nameBytes;
        if (nameEnd >= data.size() || data[nameEnd] != ':') return false;
        name.assign(data, nameStart, nameBytes);
        if (nameBytes && !IsValidRotationName(name)) return false;
        data.erase(0, nameEnd + 1);
        return true;
    }

} // namespace

    PrioCastCommand::PrioCastCommand() : CommandScript("PrioCastCommand") { }

    ChatCommandTable PrioCastCommand::GetCommands() const
    {
        static ChatCommandTable pcTable =
        {
            { "pc", HandlePrioCastCommand, SEC_PLAYER, Console::No },
        };
        return pcTable;
        }

    bool PrioCastCommand::HandlePrioCastCommand(ChatHandler* handler, Tail args)
    {
        if (!handler)
            return false;

        Player* player = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!player)
            return false;

        // Parse the wire envelope before touching any player-specific command state.
        PrioCast::Protocol::CommandEnvelope envelope = PrioCast::Protocol::ParseCommandEnvelope(
            std::string_view(args), PRIOCAST_PROTOCOL_VERSION);
        if (envelope.status == PrioCast::Protocol::ParseStatus::InvalidMarker
            || envelope.status == PrioCast::Protocol::ParseStatus::VersionMismatch)
        {
            bool const versionSkew = envelope.status == PrioCast::Protocol::ParseStatus::VersionMismatch;
            RejectProtocol(player, versionSkew ? std::to_string(envelope.clientVersion) : std::string(),
                versionSkew ? std::string_view() : std::string_view(args));
            return true;
        }
        if (envelope.status == PrioCast::Protocol::ParseStatus::MissingCommand)
        {
            SystemMsg(player, "protocol command missing");
            return true;
        }
        std::string const a = envelope.command;
        std::string const al = ToLower(a);
        EnsurePrioCastConfig();

        if (al == "init")
        {
            HandleInitCommand(handler, player);
            return true;
        }
        if (al == "condition" || al.compare(0, 10, "condition ") == 0)
        {
            if (!IsDebugPrivileged(handler))
            {
                SystemMsg(player, "gm required");
                return true;
            }
            std::string conditionBatch = al == "condition" ? std::string() : Trim(a.substr(10));
            if (conditionBatch.empty())
            {
                SystemMsg(player, "condition required");
                return true;
            }
            std::vector<std::string> conditions;
            size_t start = 0;
            while (start <= conditionBatch.size())
            {
                size_t separator = conditionBatch.find(';', start);
                std::string item = Trim(conditionBatch.substr(start, separator == std::string::npos ? std::string::npos : separator - start));
                if (item.empty())
                {
                    SystemMsg(player, "condition batch contains an empty line");
                    return true;
                }
                conditions.push_back(item);
                if (conditions.size() > 6)
                {
                    SystemMsg(player, "condition batch exceeds 6 checks");
                    return true;
                }
                if (separator == std::string::npos) break;
                start = separator + 1;
            }
            for (std::string const& item : conditions)
                SystemMsg(player, "Condition(" + item + "): " + EvaluateConditionForDebug(player, item));
            return true;
        }
        // Debug-level setters are used by the addon Log page. Login initialisation
        // resets the level and returns the effective level and caps in one reply.
        if (HandleDebugCommand(handler, player, al))
            return true;

        uint64 guidKey = player->GetGUID().GetCounter();
        // The remaining player operation is a clear request from the addon UI
        // (or its automatic stale-focus handling).
        if (al == "clear")
        {
            ClearPayload(guidKey);
            SystemMsg(player, "saved rotation cleared");
            return true;
        }
        if (al.compare(0, 4, "set ") == 0 || al.compare(0, 6, "chunk ") == 0)
        {
            if (!EnsureTriggerItemForSync(player))
                return true;
        }
        if (al.compare(0, 4, "set ") == 0)
        {
            std::string rest = Trim(a.substr(4));
            size_t separator = rest.find(' ');
            if (separator == std::string::npos)
            {
                SystemMsg(player, "rotation upload is incomplete");
                return true;
            }
            std::string nameToken = rest.substr(0, separator);
            std::string rotationName;
            if (nameToken != "-")
            {
                if (!IsValidRotationName(nameToken))
                {
                    SystemMsg(player, "rotation name is invalid");
                    return true;
                }
                rotationName = nameToken;
            }
            std::string payload = Trim(rest.substr(separator + 1));
            if (!payload.empty() && payload == GetStoredPayload(guidKey)
                && rotationName == GetStoredRotationName(guidKey))
            {
                auto current = GetStoredParsedPayload(guidKey);
                if (current && !current->entries.empty())
                {
                    SystemMsg(player, "rotation already current (" + std::to_string(current->entries.size()) + " entries)");
                    return true;
                }
            }
            uint32 waitMs = 0;
            if (!TryStartUpload(guidKey, MilliNow(), waitMs))
            {
                SystemMsg(player, "sync cooldown — wait " + std::to_string((waitMs + 999) / 1000) + "s before uploading another rotation");
                return true;
            }
            uint32 entries = 0, invalidRows = 0, nonRotationRows = 0;
            switch (SavePayloadFromWire(guidKey, payload, rotationName, MAX_SET_UPLOAD, entries, invalidRows, nonRotationRows))
            {
            case SaveResult::Empty:
                SystemMsg(player, "rotation upload is empty");
                return true;
            case SaveResult::TooLong:
                SystemMsg(player, "rotation upload is too long for one message — retry through the addon");
                return true;
            case SaveResult::InvalidChars:
                SystemMsg(player, "rotation upload contains invalid characters");
                return true;
            case SaveResult::NoEntries:
                SystemMsg(player, "rotation upload contains no valid entries" + DroppedRowsSuffix(invalidRows, nonRotationRows));
                return true;
            case SaveResult::TooManyEntries:
                SystemMsg(player, "rotation has more than " + std::to_string(g_maxEntries.load(std::memory_order_relaxed)) + " entries — rejected");
                return true;
            case SaveResult::PersistenceFailure:
                SystemMsg(player, "rotation could not be saved because the database transaction failed to start; existing rotation was left unchanged");
                return true;
            case SaveResult::Ok:
                SystemMsg(player, "rotation saved (" + std::to_string(entries) + " entries" + DroppedRowsSuffix(invalidRows, nonRotationRows) + ")");
                return true;
            }
            return true;
        }
        if (al.compare(0, 6, "chunk ") == 0)
        {
            // Chunk 1 carries a length-prefixed rotation name before its wire data.
            // The addon doubles pipes before splitting; preserve the remaining bytes.
            std::string rest = Trim(a.substr(6));
            size_t s1 = rest.find(' ');
            size_t s2 = (s1 == std::string::npos) ? std::string::npos : rest.find(' ', s1 + 1);
            size_t s3 = (s2 == std::string::npos) ? std::string::npos : rest.find(' ', s2 + 1);
            if (s1 == std::string::npos || s2 == std::string::npos || s3 == std::string::npos || s2 <= s1 + 1 || s3 <= s2 + 1)
            {
                SystemMsg(player, "usage: .pc chunk <transferId> <index> <total> <data>");
                return true;
            }
            uint32 transferId = 0, idx = 0, total = 0;
            if (!IsUInt(Trim(rest.substr(0, s1)), transferId) || !IsUInt(Trim(rest.substr(s1 + 1, s2 - s1 - 1)), idx)
                || !IsUInt(Trim(rest.substr(s2 + 1, s3 - s2 - 1)), total) || transferId == 0)
            {
                SystemMsg(player, "chunk: transferId, index and total must be positive numbers");
                return true;
            }
            std::string data = rest.substr(s3 + 1);  // preserve bytes exactly; chunk boundaries may include whitespace
            uint32 key = guidKey;
            if (total < 1 || total > CHUNK_MAX_PIECES || idx < 1 || idx > total)
            {
                SystemMsg(player, "chunk: <index> and <total> must be in [1.." + std::to_string(CHUNK_MAX_PIECES) + "]");
                return true;
            }
            if (data.empty() || data.size() > CHUNK_MAX_BYTES)
            {
                SystemMsg(player, "chunk: data empty or larger than " + std::to_string(CHUNK_MAX_BYTES) + " bytes — discarded");
                ResetChunkUpload(key);
                return true;
            }
            std::string chunkRotationName;
            if (idx == 1 && !data.empty() && data[0] == 'N' && !ParseRotationNameHeader(data, chunkRotationName))
            {
                SystemMsg(player, "chunk: invalid rotation-name header — transfer discarded");
                ResetChunkUpload(key);
                return true;
            }
            uint32 nowMs = MilliNow();
            std::string assembled;
            std::string assembledRotationName;
            uint8 completedChunks = 0;
            uint8 receivedNow = 0;
            bool tooLarge = false, conflict = false, capacity = false;
            {
                std::lock_guard<std::mutex> lock(g_chunkUploadsMutex);
                // bounded opportunistic expiry sweep; uploads are per player and
                // disappear after 15s even if the player never sends another chunk
                for (auto it = g_chunkUploads.begin(); it != g_chunkUploads.end(); )
                    if (nowMs - it->second.startedMs > CHUNK_TIMEOUT_MS) it = g_chunkUploads.erase(it);
                    else ++it;
                auto found = g_chunkUploads.find(key);
                if (found == g_chunkUploads.end())
                {
                    if (g_chunkUploads.size() >= CHUNK_MAX_ACTIVE)
                        capacity = true;
                    else
                    {
                        ChunkUpload fresh;
                        fresh.total = static_cast<uint8>(total);
                        fresh.startedMs = nowMs;
                        found = g_chunkUploads.emplace(key, std::move(fresh)).first;
                    }
                }
                if (!capacity)
                {
                    ChunkUpload& st = found->second;
                    if (st.transferId != transferId || st.total != total)
                    {
                        // Assemble first, then apply the upload cooldown only if
                        // the completed payload actually changes the stored list.
                        // An identical re-sync must still receive a success ack.
                        st = ChunkUpload{}; // new transfer/total: discard old partial, start fresh
                        st.transferId = transferId;
                        st.total = static_cast<uint8>(total);
                        st.startedMs = nowMs;
                    }
                    if (!capacity)
                    {
                    ChunkUpload& active = g_chunkUploads[key];
                    if (idx == 1)
                    {
                        if (active.hasRotationNameHeader && active.rotationName != chunkRotationName)
                            conflict = true;
                        else
                        {
                            active.hasRotationNameHeader = true;
                            active.rotationName = chunkRotationName;
                        }
                    }
                    std::string& prior = active.pieces[idx - 1];
                    if (!conflict && !prior.empty() && prior != data)
                        conflict = true; // conflicting duplicate: fail closed
                    else if (!conflict && prior.empty())
                    {
                        prior = data;
                        ++active.received;
                        active.bytes += static_cast<uint32>(data.size());
                    }
                    if (!conflict && active.bytes > CHUNK_ASSEMBLED_MAX)
                    {
                        g_chunkUploads.erase(key);
                        tooLarge = true;
                    }
                    else if (!conflict && active.received == active.total)
                    {
                        assembled.reserve(active.bytes);
                        for (size_t i2 = 0; i2 < active.total; ++i2)
                            assembled += active.pieces[i2];
                        completedChunks = active.total;
                        assembledRotationName = active.rotationName;
                        g_chunkUploads.erase(key);
                    }
                    else if (!conflict)
                        receivedNow = active.received;
                    }
                }
            }
            if (capacity)
            {
                SystemMsg(player, "too many active chunked uploads — retry in a few seconds");
                return true;
            }
            if (conflict)
            {
                ResetChunkUpload(key);
                SystemMsg(player, "conflicting duplicate chunk — partial upload discarded");
                return true;
            }
            if (tooLarge)
            {
                SystemMsg(player, "chunked upload too large — discarded");
                return true;
            }
            if (completedChunks)
            {
                if (!assembled.empty() && assembled == GetStoredPayload(guidKey)
                    && assembledRotationName == GetStoredRotationName(guidKey))
                {
                    auto current = GetStoredParsedPayload(guidKey);
                    if (current && !current->entries.empty())
                    {
                        SystemMsg(player, "rotation already current (" + std::to_string(current->entries.size()) + " entries)");
                        return true;
                    }
                }
                uint32 waitMs = 0;
                if (!TryStartUpload(guidKey, MilliNow(), waitMs))
                {
                    SystemMsg(player, "sync cooldown — wait " + std::to_string((waitMs + 999) / 1000) + "s before uploading another rotation");
                    return true;
                }
                uint32 entries = 0, invalidRows = 0, nonRotationRows = 0;
                switch (SavePayloadFromWire(guidKey, assembled, assembledRotationName, MAX_PAYLOAD, entries, invalidRows, nonRotationRows))
                {
                case SaveResult::Ok:
                    SystemMsg(player, "rotation saved (" + std::to_string(entries) + " entries" + DroppedRowsSuffix(invalidRows, nonRotationRows) + ", " + std::to_string(completedChunks)
                        + " chunks) — run it with the PrioCast action-bar macro; trigger item " + std::to_string(g_triggerItemId.load(std::memory_order_relaxed)) + " is used by the action-bar macro");
                    return true;
                case SaveResult::NoEntries:
                    SystemMsg(player, "assembled payload has no valid entries" + DroppedRowsSuffix(invalidRows, nonRotationRows) + " — discarded");
                    return true;
                case SaveResult::TooLong:
                    SystemMsg(player, "assembled payload still too long — trim the list");
                    return true;
                case SaveResult::InvalidChars:
                    SystemMsg(player, "assembled payload contains invalid characters");
                    return true;
                case SaveResult::TooManyEntries:
                    SystemMsg(player, "assembled payload has more than " + std::to_string(g_maxEntries.load(std::memory_order_relaxed)) + " entries — discarded");
                    return true;
                case SaveResult::PersistenceFailure:
                    SystemMsg(player, "rotation could not be saved because the database transaction failed to start; existing rotation was left unchanged");
                    return true;
                default:
                    SystemMsg(player, "assembled payload has no valid entries — discarded");
                    return true;
                }
            }
            SystemMsg(player, "chunk " + std::to_string(idx) + "/" + std::to_string(total) + " received ("
                + std::to_string(receivedNow) + "/" + std::to_string(total) + ")");
            return true;
        }

        SystemMsg(player, "unknown PrioCast server command");
        return true;
        }

} // namespace PrioCast::Server
