-- Wire-level command prefix and protocol constants for the PrioCast server.
local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

-- 2 adds the "~i<itemId>" row marker. A protocol 1 server reads that marker as
-- a spell name and drops the row, so the marker only travels on protocol 2.
NETWORK_PROTOCOL_VERSION = 2
NETWORK_COMMAND_PREFIX = ".pc p" .. tostring(NETWORK_PROTOCOL_VERSION)
NETWORK_CHUNK_DATA_BYTES = 200
