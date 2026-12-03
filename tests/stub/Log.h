// Test stub for the Log interface used by the offline server tests.
#pragma once
#include <string>
#include <vector>
struct LogStub {
    std::vector<std::string> warnings;
};
static LogStub g_logStub;
#define LOG_WARN(filterType, ...)  ((void)0)
#define LOG_INFO(filterType, ...)  ((void)0)
#define LOG_ERROR(filterType, ...) ((void)0)
#define LOG_DEBUG(filterType, ...) ((void)0)
