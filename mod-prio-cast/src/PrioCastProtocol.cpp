// Pure addon/server command-envelope parser.
#include "PrioCastProtocol.h"

#include <cctype>
#include <limits>

namespace PrioCast::Protocol
{
namespace
{
    std::string_view TrimView(std::string_view value)
    {
        while (!value.empty() && std::isspace(static_cast<unsigned char>(value.front()))) value.remove_prefix(1);
        while (!value.empty() && std::isspace(static_cast<unsigned char>(value.back()))) value.remove_suffix(1);
        return value;
    }

    bool ParseVersion(std::string_view value, uint32_t& result)
    {
        if (value.empty()) return false;
        uint64_t parsed = 0;
        for (unsigned char c : value)
        {
            if (!std::isdigit(c)) return false;
            parsed = parsed * 10 + (c - '0');
            if (parsed > std::numeric_limits<uint32_t>::max()) return false;
        }
        result = static_cast<uint32_t>(parsed);
        return true;
    }
}

CommandEnvelope ParseCommandEnvelope(std::string_view wireText, uint32_t expectedVersion)
{
    CommandEnvelope parsed;
    wireText = TrimView(wireText);
    size_t markerEnd = wireText.find(' ');
    std::string_view marker = wireText.substr(0, markerEnd);
    if (marker.size() < 2 || marker.front() != 'p' || !ParseVersion(marker.substr(1), parsed.clientVersion))
    {
        parsed.status = ParseStatus::InvalidMarker;
        return parsed;
    }
    if (parsed.clientVersion != expectedVersion)
    {
        parsed.status = ParseStatus::VersionMismatch;
        return parsed;
    }
    if (markerEnd == std::string_view::npos)
    {
        parsed.status = ParseStatus::MissingCommand;
        return parsed;
    }
    parsed.command.assign(TrimView(wireText.substr(markerEnd + 1)));
    if (parsed.command.empty())
    {
        parsed.status = ParseStatus::MissingCommand;
        return parsed;
    }
    parsed.status = ParseStatus::Ok;
    return parsed;
}
}
