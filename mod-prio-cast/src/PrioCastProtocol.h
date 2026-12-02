// Pure parsing for the addon/server command envelope. No AzerothCore chat or auth dependencies.
#pragma once

#include <cstdint>
#include <string>
#include <string_view>

namespace PrioCast::Protocol
{
    enum class ParseStatus { Ok, InvalidMarker, VersionMismatch, MissingCommand };

    struct CommandEnvelope
    {
        ParseStatus status = ParseStatus::InvalidMarker;
        uint32_t clientVersion = 0;
        std::string command;
    };

    CommandEnvelope ParseCommandEnvelope(std::string_view wireText, uint32_t expectedVersion);
}
