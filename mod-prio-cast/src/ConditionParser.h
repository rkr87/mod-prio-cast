// Public declarations for the PrioCast condition parser.
#pragma once

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace PrioCast::Conditions
{
    enum class CmpOp { GT, LT, GE, LE, EQ, NE };

    struct Atom
    {
        bool neg = false;
        std::string field;
        CmpOp op = CmpOp::EQ;
        double num = 0.0;
        std::string arg;
        std::string arg2;
        std::string arg3;
        std::string spellName;
        float range = 0.0f;
        bool hasNum = false;
        bool hasArg = false;
        bool hasArg2 = false;
        bool hasArg3 = false;
        bool argIsSpec = false;
        bool arg2IsSpec = false;
        bool arg3IsSpec = false;
        bool hasRange = false;
        bool stackCmp = false;
        bool targetSpec = false;
    };

    struct Entry
    {
        std::string cond;
        uint32_t spellId = 0;          // spell rows
        uint32_t itemId = 0;           // item rows (~i<id>)
        bool isItem = false;
        std::vector<std::vector<Atom>> groups;
        std::vector<std::string> targets;
        bool hasConditions = false;
        bool hasNoPowerPolicy = false;
        bool noPowerStop = false;
    };

    struct ParsedPayload
    {
        std::vector<Entry> entries;
        bool tooManyEntries = false;
        uint32_t invalidConditionRows = 0;
    };

    using IsConditionDisabled = std::function<bool(std::string const&)>;

    std::vector<std::vector<Atom>> ParseGroups(std::string const& text, IsConditionDisabled const& isDisabled, bool* valid = nullptr);
    ParsedPayload ParseEntries(std::string const& payload, uint32_t maxEntries, IsConditionDisabled const& isDisabled = {});
    std::string FormatAtom(Atom const& atom);
}
