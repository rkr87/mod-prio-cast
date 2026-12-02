-- Wire-level command prefix and protocol constants for the PrioCast server.
local addonName, private = ...
local ns = type(private) == "table" and private or _G.PrioCastPrivate
setfenv(1, ns)

NETWORK_PROTOCOL_VERSION = 1
NETWORK_COMMAND_PREFIX = ".pc p" .. tostring(NETWORK_PROTOCOL_VERSION)
NETWORK_CHUNK_DATA_BYTES = 200
