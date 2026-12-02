// Per-player chunk assembly and upload-start cooldown state.
#include "PrioCastInternal.h"

namespace PrioCast::Server
{
    // chunked upload (.pc chunk transferId i n data) — reassemble a long payload from
    // whisper-sized pieces; per-player, 15 s timeout, in-memory only
    std::unordered_map<uint32, ChunkUpload> g_chunkUploads;
    std::mutex g_chunkUploadsMutex;
    std::unordered_map<uint32, uint32> g_lastUploadStartMs;
    std::mutex g_lastUploadStartMutex;

    bool TryStartUpload(uint32 key, uint32 nowMs, uint32& waitMs)
    {
        std::lock_guard<std::mutex> lock(g_lastUploadStartMutex);
        for (auto it = g_lastUploadStartMs.begin(); it != g_lastUploadStartMs.end(); )
            if (nowMs - it->second > 60000) it = g_lastUploadStartMs.erase(it);
            else ++it;
        auto it = g_lastUploadStartMs.find(key);
        if (it != g_lastUploadStartMs.end() && nowMs - it->second < 2000)
        {
            waitMs = 2000 - (nowMs - it->second);
            return false;
        }
        g_lastUploadStartMs[key] = nowMs;
        waitMs = 0;
        return true;
    }

    void ResetChunkUpload(uint32 key)
    {
        std::lock_guard<std::mutex> lock(g_chunkUploadsMutex);
        g_chunkUploads.erase(key);
    }

    void ClearPlayerUploadState(uint32 key)
    {
        ResetChunkUpload(key);
        std::lock_guard<std::mutex> lock(g_lastUploadStartMutex);
        g_lastUploadStartMs.erase(key);
    }


} // namespace PrioCast::Server
