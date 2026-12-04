// Wire-entry parsing and rotation-policy compilation, separated from condition grammar.
#include "ConditionParser.h"
#include "ConditionCatalogue.h"

#include <algorithm>
#include <cctype>
#include <utility>

namespace PrioCast::Conditions
{
namespace
{
    std::string TrimWire(std::string value)
    {
        size_t first = value.find_first_not_of(" \t\r\n");
        if (first == std::string::npos) return {};
        size_t last = value.find_last_not_of(" \t\r\n");
        return value.substr(first, last - first + 1);
    }

    std::string LowerWire(std::string value)
    {
        std::transform(value.begin(), value.end(), value.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
        return value;
    }

    bool ParseUIntWire(std::string const& value, uint32_t& result)
    {
        if (value.empty()) return false;
        uint64_t parsed = 0;
        for (unsigned char c : value)
        {
            if (!std::isdigit(c)) return false;
            parsed = parsed * 10 + (c - '0');
            if (parsed > UINT32_MAX) return false;
        }
        result = static_cast<uint32_t>(parsed);
        return true;
    }

    std::vector<std::string> SplitWireAtoms(std::string const& value)
    {
        std::vector<std::string> parts;
        size_t start = 0;
        int depth = 0;
        bool quoted = false;
        for (size_t i = 0; i < value.size(); ++i)
        {
            if (value[i] == '"') quoted = !quoted;
            if (quoted) continue;
            if (value[i] == '(') ++depth;
            else if (value[i] == ')') --depth;
            else if (value[i] == ',' && depth == 0)
            {
                parts.push_back(value.substr(start, i - start));
                start = i + 1;
            }
        }
        parts.push_back(value.substr(start));
        return parts;
    }

    std::string TargetClass(std::string spec)
    {
        spec = LowerWire(std::move(spec));
        if (spec == "focus" || spec.compare(0, 9, "unitguid(") == 0) return "unitguid";
        if (spec.compare(0, 5, "unit(") == 0) return "unit";
        return spec;
    }

    void StripPolicyAtoms(std::string& condition, bool& hasPolicy, bool& policyStop)
    {
        hasPolicy = false;
        policyStop = false;
        std::string filtered;
        bool sawBracket = false;
        size_t pos = 0;
        while (true)
        {
            size_t open = condition.find('[', pos);
            if (open == std::string::npos) break;
            sawBracket = true;
            size_t close = condition.find(']', open + 1);
            if (close == std::string::npos) break;
            std::vector<std::string> keep;
            for (std::string const& part : SplitWireAtoms(condition.substr(open + 1, close - open - 1)))
            {
                std::string atom = LowerWire(TrimWire(part));
                if (atom == "skip") { hasPolicy = true; policyStop = false; continue; }
                if (atom == "!skip") { hasPolicy = true; policyStop = true; continue; }
                if (!TrimWire(part).empty()) keep.push_back(TrimWire(part));
            }
            if (!keep.empty())
            {
                filtered += '[';
                for (size_t i = 0; i < keep.size(); ++i) { if (i) filtered += ','; filtered += keep[i]; }
                filtered += ']';
            }
            pos = close + 1;
        }
        if (sawBracket) condition = std::move(filtered);
    }
}

ParsedPayload ParseEntries(std::string const& payload, uint32_t maxEntries, IsConditionDisabled const& isDisabled)
{
    ParsedPayload parsed;
    uint8_t defaultPolicy = 1;
    size_t start = 0;
    while (start <= payload.size())
    {
        size_t end = payload.find('|', start);
        std::string entryText = TrimWire(payload.substr(start, end == std::string::npos ? std::string::npos : end - start));
        if (end == std::string::npos) start = payload.size() + 1;
        else start = end + 1;
        if (entryText.empty()) continue;

        if (entryText[0] == '$')
        {
            size_t equals = entryText.find('=');
            std::string key = LowerWire(TrimWire(entryText.substr(1, equals == std::string::npos ? std::string::npos : equals - 1)));
            std::string value = equals == std::string::npos ? "" : LowerWire(TrimWire(entryText.substr(equals + 1)));
            if (key == "npo" && (value == "skip" || value == "stop")) defaultPolicy = value == "stop" ? 2 : 1;
            continue;
        }

        size_t lastTilde = entryText.rfind('~');
        if (lastTilde == std::string::npos || (lastTilde > 0 && entryText.rfind('~', lastTilde - 1) != std::string::npos)) continue;
        std::string tail = entryText.substr(lastTilde + 1);
        // "~i<itemId>" marks an item row; plain "~<spellId>" stays a spell.
        bool isItem = !tail.empty() && (tail[0] == 'i' || tail[0] == 'I');
        uint32_t rowId = 0;
        if (!ParseUIntWire(isItem ? tail.substr(1) : tail, rowId)) continue;
        std::string condition = entryText.substr(0, lastTilde);
        if (!rowId) continue;

        Entry compiled;
        StripPolicyAtoms(condition, compiled.hasNoPowerPolicy, compiled.noPowerStop);
        bool disabledHit = false;
        auto disabled = [&](std::string const& name)
        {
            if (!isDisabled) return false;
            if (name.compare(0, 5, "spec:") == 0)
                return isDisabled(name) || isDisabled("spec");
            return isDisabled(name);
        };
        bool conditionsValid = true;
        compiled.groups = ParseGroups(condition, [&](std::string const& name)
        {
            bool hit = disabled(name);
            disabledHit = disabledHit || hit;
            return hit;
        }, &conditionsValid);
        if (!conditionsValid)
        {
            if (!disabledHit) ++parsed.invalidConditionRows;
            continue;
        }
        bool nestedTargetDisabled = false;
        for (auto const& group : compiled.groups)
            for (Atom const& atom : group)
            {
                if (atom.targetSpec) compiled.targets.push_back(atom.arg);
                if (atom.argIsSpec && disabled("spec:" + TargetClass(atom.arg))) nestedTargetDisabled = true;
                if (atom.arg2IsSpec && disabled("spec:" + TargetClass(atom.arg2))) nestedTargetDisabled = true;
                if (atom.arg3IsSpec && disabled("spec:" + TargetClass(atom.arg3))) nestedTargetDisabled = true;
            }
        if (nestedTargetDisabled) continue;
        compiled.hasConditions = !TrimWire(condition).empty();
        compiled.isItem = isItem;
        if (isItem) compiled.itemId = rowId;
        else compiled.spellId = rowId;
        compiled.cond.clear(); // store the compiled model, not duplicated wire text
        if (parsed.entries.size() >= maxEntries) parsed.tooManyEntries = true;
        else parsed.entries.push_back(std::move(compiled));
    }
    for (Entry& entry : parsed.entries)
        if (!entry.hasNoPowerPolicy)
        {
            entry.hasNoPowerPolicy = true;
            entry.noPowerStop = defaultPolicy == 2;
        }
    return parsed;
}

} // namespace PrioCast::Conditions
