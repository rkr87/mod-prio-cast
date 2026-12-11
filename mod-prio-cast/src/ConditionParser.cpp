// Parser and validator for PrioCast condition expressions.
#include "ConditionParser.h"
#include "ConditionCatalogue.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace PrioCast::Conditions
{
namespace
{
    std::string ToLower(std::string value)
    {
        for (char& character : value)
            character = static_cast<char>(std::tolower(static_cast<unsigned char>(character)));
        return value;
    }

    std::string Trim(std::string value)
    {
        size_t first = value.find_first_not_of(" \t\r\n");
        if (first == std::string::npos) return {};
        size_t last = value.find_last_not_of(" \t\r\n");
        return value.substr(first, last - first + 1);
    }

    bool IsKnownClassToken(std::string value)
    {
        value = ToLower(Trim(value));
        static constexpr char const* classes[] = {
            "warrior", "paladin", "hunter", "rogue", "priest", "deathknight",
            "death_knight", "shaman", "mage", "warlock", "druid"
        };
        for (char const* name : classes)
            if (value == name) return true;
        return false;
    }

    bool IsUInt(std::string const& value, uint32_t& output)
    {
        if (value.empty()) return false;
        uint32_t parsed = 0;
        for (unsigned char character : value)
        {
            if (!std::isdigit(character)) return false;
            uint32_t digit = static_cast<uint32_t>(character - '0');
            if (parsed > (UINT32_MAX - digit) / 10) return false;
            parsed = parsed * 10 + digit;
        }
        output = parsed;
        return true;
    }

    bool IsNumber(std::string const& value, double& output)
    {
        if (value.empty()) return false;
        char* end = nullptr;
        double parsed = std::strtod(value.c_str(), &end);
        if (end == value.c_str() || *end != '\0' || !std::isfinite(parsed)) return false;
        output = parsed;
        return true;
    }

    std::vector<std::string> Split(std::string const& value, char separator)
    {
        std::vector<std::string> parts;
        size_t start = 0;
        while (true)
        {
            size_t next = value.find(separator, start);
            if (next == std::string::npos)
            {
                parts.emplace_back(value.substr(start));
                return parts;
            }
            parts.emplace_back(value.substr(start, next - start));
            start = next + 1;
        }
    }

    std::vector<std::string> SplitConditionAtoms(std::string const& value)
    {
        std::vector<std::string> atoms;
        size_t start = 0;
        int depth = 0;
        for (size_t index = 0; index < value.size(); ++index)
        {
            if (value[index] == '(') ++depth;
            else if (value[index] == ')' && depth > 0) --depth;
            else if (value[index] == ',' && depth == 0)
            {
                atoms.emplace_back(value.substr(start, index - start));
                start = index + 1;
            }
        }
        atoms.emplace_back(value.substr(start));
        return atoms;
    }
    static bool ParseCmpOp(std::string const& s, CmpOp& op, size_t& len)
    {
        // longest first
        if (s.compare(0, 2, ">=") == 0) { op = CmpOp::GE; len = 2; return true; }
        if (s.compare(0, 2, "<=") == 0) { op = CmpOp::LE; len = 2; return true; }
        if (s.compare(0, 2, "==") == 0) { op = CmpOp::EQ; len = 2; return true; }
        if (s.compare(0, 2, "!=") == 0) { op = CmpOp::NE; len = 2; return true; }
        if (s.compare(0, 1, ">") == 0)  { op = CmpOp::GT; len = 1; return true; }
        if (s.compare(0, 1, "<") == 0)  { op = CmpOp::LT; len = 1; return true; }
        if (s.compare(0, 1, "=") == 0)  { op = CmpOp::EQ; len = 1; return true; }
        return false;
    }

    // A colon-form ref may carry a trailing comparison for stack counts:
    // aura(@target):Sunder Armor>=3 -> ref "sunder armor", GE, 3
    // aura(@self):#12345=1         -> ref "#12345", EQ, 1
    // Aura and item fields use this; item compares the actual inventory count.
    static bool ExtractTrailingComparison(std::string const& arg, std::string& ref, CmpOp& op, double& num)
    {
        struct OpEntry { char const* text; CmpOp op; };
        static OpEntry const OPS[] = {
            { ">=", CmpOp::GE }, { "<=", CmpOp::LE }, { "==", CmpOp::EQ }, { "!=", CmpOp::NE },
            { ">",  CmpOp::GT }, { "<",  CmpOp::LT }, { "=",  CmpOp::EQ },
        };
        for (OpEntry const& e : OPS)
        {
            size_t pos = arg.rfind(e.text);
            if (pos == std::string::npos || pos == 0)
                continue;
            size_t len = std::strlen(e.text);
            std::string numStr = arg.substr(pos + len);
            double v = 0.0;
            if (numStr.empty() || !IsNumber(numStr, v))
                continue;
            ref = arg.substr(0, pos);
            op  = e.op;
            num = v;
            return true;
        }
        return false;
    }

    // Known @-target specifiers: built-in server-resolved chains/pets, named
    // units, and exact GUIDs supplied by the addon for focus. GUIDs are looked
    // up at evaluation time and must still be in the player's map.
    static bool IsKnownTargetSpec(std::string const& spec)
    {
        // `unit` and `unitguid` are constructors, not standalone selectors.
        if (IsKnownTargetSpecType(spec) && spec != "unit" && spec != "unitguid")
            return true;
        if (spec.compare(0, 9, "unitguid(") == 0 && spec.size() > 10 && spec.back() == ')')
        {
            std::string hex = spec.substr(9, spec.size() - 10);
            if (hex.compare(0, 2, "0x") == 0 || hex.compare(0, 2, "0X") == 0) hex.erase(0, 2);
            return !hex.empty() && hex.size() <= 16
                && std::all_of(hex.begin(), hex.end(), [](unsigned char c) { return std::isxdigit(c); });
        }
        if (spec.compare(0, 5, "unit(") == 0 && spec.size() > 6 && spec.back() == ')')
        {
            std::string name = spec.substr(5, spec.size() - 6);
            return name.size() <= 64 && !name.empty();
        }
        return false;
    }


    static std::vector<std::string> SplitFunctionArgs(std::string const& value)
    {
        std::vector<std::string> args;
        size_t start = 0;
        int depth = 0;
        bool quoted = false;
        for (size_t i = 0; i < value.size(); ++i)
        {
            if (value[i] == '"') quoted = !quoted;
            if (quoted) continue;
            if (value[i] == '(') ++depth;
            else if (value[i] == ')' && depth > 0) --depth;
            else if (value[i] == ',' && depth == 0)
            {
                args.push_back(Trim(value.substr(start, i - start)));
                start = i + 1;
            }
        }
        args.push_back(Trim(value.substr(start)));
        return args;
    }

    static bool ParseSpecArgument(std::string text, std::string& spec)
    {
        text = Trim(std::move(text));
        if (text.empty() || text[0] != '@') return false;
        std::string rawSpec = text.substr(1);
        std::string lowerSpec = ToLower(rawSpec);
        if (lowerSpec.compare(0, 5, "unit(") == 0 && rawSpec.back() == ')')
        {
            std::string name = rawSpec.substr(5, rawSpec.size() - 6);
            if (name.size() >= 2 && name.front() == '"' && name.back() == '"') name = name.substr(1, name.size() - 2);
            if (name.empty() || name.size() > 64) return false;
            spec = "unit(" + name + ")";
            return true;
        }
        spec = std::move(lowerSpec);
        return IsKnownTargetSpec(spec);
    }

    static bool ParseAtomInner(std::string raw, Atom& out)
    {
        std::string a;
        a.reserve(raw.size());
        size_t colon = raw.find(':');
        std::string beforeColon = colon == std::string::npos ? std::string() : ToLower(Trim(raw.substr(0, colon)));
        while (!beforeColon.empty() && beforeColon[0] == '!') beforeColon.erase(beforeColon.begin());
        bool preserveSpellNameSpaces = beforeColon == "casting" || beforeColon.compare(0, 8, "casting(") == 0
            || beforeColon == "candispel" || beforeColon.compare(0, 10, "candispel(") == 0
            || beforeColon == "ready" || beforeColon.compare(0, 6, "ready(") == 0
            || beforeColon == "usable" || beforeColon.compare(0, 7, "usable(") == 0
            || beforeColon == "aura" || beforeColon.compare(0, 5, "aura(") == 0
            || beforeColon == "auratime" || beforeColon.compare(0, 9, "auratime(") == 0
            || beforeColon == "isequipped";
        bool inQuote = false;
        for (size_t index = 0; index < raw.size(); ++index)
        {
            char c = raw[index];
            if (c == '"') inQuote = !inQuote;
            if (inQuote || !std::isspace(static_cast<unsigned char>(c))
                || (preserveSpellNameSpaces && colon != std::string::npos && index > colon)) a += c;
        }
        if (a.empty())
            return false;

        // @-spec target specifier: [@pet] / [@targettarget] / ... — never negatable
        if (!a.empty() && a[0] == '@')
        {
            std::string rawSpec = a.substr(1);
            std::string spec = ToLower(rawSpec);
            if (spec.compare(0, 9, "unitguid(") == 0 && rawSpec.size() > 10 && rawSpec.back() == ')')
            {
                if (!IsKnownTargetSpec(spec)) return false;
                out.field = "@"; out.arg = spec; out.targetSpec = true; out.hasArg = true;
                return true;
            }
            if (spec.compare(0, 5, "unit(") == 0 && rawSpec.size() > 6 && rawSpec.back() == ')')
            {
                std::string unitName = rawSpec.substr(5, rawSpec.size() - 6);
                if (unitName.size() >= 2 && unitName.front() == '\"' && unitName.back() == '\"') unitName = unitName.substr(1, unitName.size() - 2);
                if (unitName.empty() || unitName.size() > 64) return false;
                out.field = "@"; out.arg = "unit(" + unitName + ")"; out.targetSpec = true; out.hasArg = true;
                return true;
            }
            if (!IsKnownTargetSpec(spec))
                return false;   // unknown spec: fail closed, never a free cast
            out.field = "@";
            out.arg = spec;
            out.targetSpec = true;
            out.hasArg = true;
            return true;
        }

        // Repeated exclamation marks toggle the canonical negation prefix.
        while (!a.empty())
        {
            if (a[0] == '!')
            {
                out.neg = !out.neg;
                a = a.substr(1);
                continue;
            }
            break;
        }
        if (a.empty())
            return false;   // "!" alone / only negation prefixes: fail closed

        size_t i = 0;
        if (!(std::isalpha(static_cast<unsigned char>(a[0])) || a[0] == '_'))
            return false;
        while (i < a.size() && (std::isalnum(static_cast<unsigned char>(a[i])) || a[i] == '_'))
            ++i;
        std::string field = ToLower(a.substr(0, i));
        if (!IsKnownConditionName(field)) return false;
        field = std::string(CanonicalConditionName(field));
        std::string rest = a.substr(i);

        auto supportsNumericComparison = [&]()
        {
            return field == "hp" || field == "power" || field == "powerpct" || field == "mana" || field == "manapct"
                || field == "cp" || field == "enemies" || field == "allies" || field == "enemiesinfront"
                || field == "alliesinfront" || field == "helpers" || field == "harmers" || field == "distance"
                || field == "distance3d" || field == "level";
        };
        auto supportsColonReference = [&]()
        {
            return field == "casting" || field == "candispel" || field == "aura" || field == "auratime"
                || field == "item" || field == "isequipped" || field == "stance" || field == "ready"
                || field == "usable" || field == "class";
        };
        auto supportsBareForm = [&]()
        {
            return field == "combat" || field == "exists" || field == "dead" || field == "help" || field == "harm"
                || field == "mounted" || field == "swimming" || field == "underwater" || field == "rooted"
                || field == "casting" || field == "pvp" || field == "stealth" || field == "behind" || field == "infront"
                || field == "isplayer" || field == "isboss" || field == "battleground" || field == "pet"
                || field == "moving" || field == "slowed" || field == "stunned" || field == "incapacitated"
                || field == "disoriented" || field == "feared" || field == "silenced" || field == "disarmed"
                || field == "cycloned" || field == "horrored"
                || (field == "targeting" && out.hasArg);
        };

        auto setSubject = [&](std::string const& subject)
        {
            out.arg = subject; out.hasArg = true; out.argIsSpec = true;
        };
        if (!rest.empty() && rest[0] == '(')
        {
            size_t close = std::string::npos; int depth = 0; bool quoted = false;
            for (size_t k = 0; k < rest.size(); ++k)
            {
                if (rest[k] == '"') quoted = !quoted;
                if (quoted) continue;
                if (rest[k] == '(') ++depth;
                else if (rest[k] == ')' && --depth == 0) { close = k; break; }
            }
            if (close == std::string::npos) return false;
            std::vector<std::string> args = SplitFunctionArgs(rest.substr(1, close - 1));
            if (args.size() == 1 && args[0].empty()) args.clear();

            auto setOptionalSubject = [&](size_t index, std::string& destination, bool& present, bool& isSpec)
            {
                if (index >= args.size() || Trim(args[index]).empty()) return true;
                if (!ParseSpecArgument(args[index], destination)) return false;
                present = true; isSpec = true;
                return true;
            };
            if (field == "enemies" || field == "allies" || field == "enemiesinfront" || field == "alliesinfront")
            {
                if (args.empty() || args.size() > 2 || !IsNumber(args[0], out.num)) return false;
                out.range = static_cast<float>(out.num); out.hasRange = true;
                if (out.range <= 0.0f || out.range > 50.0f) return false;
                if (args.size() == 2 && !ParseSpecArgument(args[1], out.arg)) return false;
                if (args.size() == 2) { out.hasArg = true; out.argIsSpec = true; }
            }
            else if (field == "distance" || field == "distance3d")
            {
                if (args.size() > 2) return false;
                if (!setOptionalSubject(0, out.arg, out.hasArg, out.argIsSpec)
                    || !setOptionalSubject(1, out.arg2, out.hasArg2, out.arg2IsSpec)) return false;
            }
            else if (field == "helpers" || field == "harmers")
            {
                if (args.size() > 1) return false;
                if (!args.empty() && !ParseSpecArgument(args[0], out.arg)) return false;
                if (!args.empty()) { out.hasArg = true; out.argIsSpec = true; }
            }
            else if (field == "aura" || field == "auratime")
            {
                if (args.size() > 2) return false;
                if (args.size() >= 1 && !args[0].empty())
                {
                    if (!ParseSpecArgument(args[0], out.arg2)) return false;
                    out.hasArg2 = true; out.arg2IsSpec = true;
                }
                if (args.size() == 2 && !args[1].empty())
                {
                    if (!ParseSpecArgument(args[1], out.arg3)) return false;
                    out.hasArg3 = true; out.arg3IsSpec = true;
                }
            }
            else if (field == "candispel")
            {
                if (args.size() > 1) return false;
                out.arg2 = "target"; out.hasArg2 = true; out.arg2IsSpec = true;
                if (!args.empty() && !ParseSpecArgument(args[0], out.arg2)) return false;
            }
            else if (field == "exists" || field == "dead" || field == "help" || field == "harm"
                || field == "hp" || field == "moving" || field == "slowed" || field == "casting" || field == "rooted" || field == "stunned" || field == "incapacitated" || field == "disoriented" || field == "feared" || field == "silenced" || field == "disarmed" || field == "cycloned" || field == "horrored"
                || field == "level" || field == "isplayer" || field == "behind" || field == "mounted" || field == "swimming" || field == "underwater" || field == "pvp"
                || field == "infront" || field == "cp" || field == "power" || field == "powerpct" || field == "mana" || field == "manapct"
                || field == "isboss" || field == "class")
            {
                if (args.size() > 1 || !setOptionalSubject(0, out.arg, out.hasArg, out.argIsSpec)) return false;
            }
            else if (field == "targeting")
            {
                if (args.empty() || args.size() > 2) return false;
                if (!ParseSpecArgument(args[0], out.arg)) return false;
                out.hasArg = true; out.argIsSpec = true;
                if (args.size() == 2 && !ParseSpecArgument(args[1], out.arg2)) return false;
                if (args.size() == 2) { out.hasArg2 = true; out.arg2IsSpec = true; }
            }
            else return false;
            rest = rest.substr(close + 1);
        }

        // Conditions with unit-bound defaults carry those defaults in the model;
        // explicit parenthesised specs above replace them.
        if (!out.hasArg)
        {
            if (field == "exists" || field == "dead" || field == "help" || field == "harm" || field == "hp"
                || field == "level" || field == "isplayer" || field == "behind" || field == "infront"
                || field == "cp" || field == "isboss"
                || field == "rooted" || field == "slowed" || field == "stunned" || field == "incapacitated" || field == "disoriented"
                || field == "feared" || field == "silenced" || field == "disarmed" || field == "cycloned" || field == "horrored"
                || field == "class")
                setSubject("target");
            else if (field == "moving" || field == "casting" || field == "mounted" || field == "swimming" || field == "underwater" || field == "pvp"
                || field == "helpers" || field == "harmers")
                setSubject("self");
        }
        if ((field == "aura" || field == "auratime") && !out.hasArg2)
        {
            out.arg2 = "target"; out.hasArg2 = true; out.arg2IsSpec = true;
        }
        out.field = field;

        // numeric comparison form: hp>35  enemies>=3  distance<10
        CmpOp op{};
        size_t opLen = 0;
        if (ParseCmpOp(rest, op, opLen))
        {
            if (!supportsNumericComparison()) return false;
            std::string numStr = rest.substr(opLen);
            double v = 0.0;
            if (IsNumber(numStr, v))
            {
                out.field = field;
                out.op = op;
                out.num = v;
                out.hasNum = true;
                return true;
            }
        }


        // Colon references identify aura, spell, item, or stance data.
        // Aura stack and time comparisons keep their numeric suffix after the reference.
        if (!rest.empty() && rest[0] == ':')
        {
            if (!supportsColonReference()) return false;
            std::string arg = ToLower(rest.substr(1));
            if (arg.empty())
                return false;
            if (field == "class")
            {
                std::string classToken = ToLower(Trim(rest.substr(1)));
                if (!IsKnownClassToken(classToken)) return false;
                out.spellName = classToken;
                return true;
            }
            if (field == "casting")
            {
                std::string spellName = Trim(rest.substr(1));
                if (spellName.size() >= 2 && spellName.front() == '"' && spellName.back() == '"')
                    spellName = spellName.substr(1, spellName.size() - 2);
                if (spellName.empty() || spellName.find(':') != std::string::npos) return false;
                out.spellName = spellName;
                return true;
            }
            if (field == "candispel")
            {
                std::string dispelRef = Trim(rest.substr(1));
                if (dispelRef.size() >= 2 && dispelRef.front() == '"' && dispelRef.back() == '"')
                    dispelRef = dispelRef.substr(1, dispelRef.size() - 2);
                if (dispelRef.empty() || dispelRef.find(':') != std::string::npos) return false;
                std::string normalized = ToLower(dispelRef);
                if (normalized == "magic" || normalized == "disease" || normalized == "curse"
                    || normalized == "poison" || normalized == "enrage") return false;
                out.spellName = dispelRef;
                out.hasArg = true;
                return true;
            }
            // isequipped takes a bare item reference only; a stack/count comparison
            // would be meaningless because a player holds at most one of an item.
            if (field == "isequipped")
            {
                out.field = field;
                out.arg = arg;
                out.hasArg = true;
                return true;
            }
            if (field == "aura" || field == "auratime" || field == "item")
            {
                std::string ref;
                CmpOp cmp{};
                double num = 0.0;
                if (ExtractTrailingComparison(arg, ref, cmp, num))
                {
                    if (ref.empty())
                        return false;
                    out.field    = field;
                    out.arg      = ref;
                    out.hasArg   = true;
                    out.stackCmp = true;
                    out.op       = cmp;
                    out.num      = num;
                    out.hasNum   = true;
                    return true;
                }
            }
            out.field = field;
            out.arg = arg;
            out.hasArg = true;
            return true;
        }

        // Bare form is reserved for boolean conditions and the filtered/unfiltered
        // casting and targeting forms. Numeric/ref conditions require their values.
        if (rest.empty())
        {
            if (!supportsBareForm()) return false;
            out.field = field;
            return true;
        }

        return false;
    }

    // single choke point for the admin deny-list (conf: PrioCast.DisabledConditions)
    static std::string TargetSpecClass(std::string spec)
    {
        spec = ToLower(std::move(spec));
        if (spec == "focus" || spec.compare(0, 9, "unitguid(") == 0) return "unitguid";
        if (spec.compare(0, 5, "unit(") == 0) return "unit";
        return spec;
    }

    static bool ParseAtom(std::string raw, Atom& out, IsConditionDisabled const& isDisabled)
    {
        Atom tmp;
        if (!ParseAtomInner(std::move(raw), tmp))
            return false;
        std::string key = tmp.field;
        if (tmp.targetSpec)
            key = "spec:" + TargetSpecClass(tmp.arg); // parameterized target specs are gated at spec level
        else if (!tmp.targetSpec)
            key = std::string(CanonicalConditionName(key));
        if ((isDisabled && isDisabled(key)))
            return false;             // disabled by admin: fail closed, looks exactly like unparseable
        out = tmp;
        return true;
    }

    // macro grammar: [a,b][c] => (a AND b) OR c
} // namespace

    std::vector<std::vector<Atom>> ParseGroups(std::string const& s, IsConditionDisabled const& isDisabled, bool* valid)
    {
        std::vector<std::vector<Atom>> groups;
        bool isValid = true;
        size_t pos = 0;
        while (pos < s.size())
        {
            size_t open = s.find('[', pos);
            if (open == std::string::npos)
            {
                if (!Trim(s.substr(pos)).empty()) isValid = false;
                break;
            }
            if (!Trim(s.substr(pos, open - pos)).empty()) isValid = false;
            size_t close = s.find(']', open + 1);
            if (close == std::string::npos)
            {
                isValid = false;
                break;
            }
            std::string inner = s.substr(open + 1, close - open - 1);
            std::vector<Atom> atoms;
            for (std::string const& part : SplitConditionAtoms(inner))
            {
                if (Trim(part).empty()) { isValid = false; break; }
                Atom atom;
                if (!ParseAtom(part, atom, isDisabled)) { isValid = false; break; }
                atoms.push_back(std::move(atom));
            }
            if (atoms.empty()) isValid = false;
            if (!isValid) break;
            groups.push_back(std::move(atoms));
            pos = close + 1;
        }
        if (!isValid) groups.clear();
        if (valid) *valid = isValid;
        return groups;
    }

    static char const* CmpOpName(CmpOp op)
    {
        switch (op)
        {
            case CmpOp::GT: return ">";
            case CmpOp::LT: return "<";
            case CmpOp::GE: return ">=";
            case CmpOp::LE: return "<=";
            case CmpOp::EQ: return "==";
            case CmpOp::NE: return "!=";
        }
        return "?";
    }

    static std::string NumToString(double value)
    {
        double whole = 0.0;
        if (std::modf(value, &whole) == 0.0 && std::fabs(value) < 1e15)
            return std::to_string(static_cast<long long>(whole));
        return std::to_string(value);
    }

    std::string FormatAtom(Atom const& atom)
    {
        std::string result;
        if (atom.neg) result += '!';
        if (atom.targetSpec) return result + "@" + atom.arg;
        result += atom.field;
        auto appendSpecArgs = [&](std::string const& first, bool hasFirst, std::string const& second, bool hasSecond)
        {
            if (!hasFirst && !hasSecond) return;
            result += '(';
            if (hasFirst) result += "@" + first;
            if (hasSecond) { if (hasFirst) result += ','; result += "@" + second; }
            result += ')';
        };
        if (atom.field == "distance" || atom.field == "distance3d")
            appendSpecArgs(atom.arg, atom.hasArg, atom.arg2, atom.hasArg2);
        else if (atom.field == "aura" || atom.field == "auratime")
        {
            appendSpecArgs(atom.arg2, atom.hasArg2, atom.arg3, atom.hasArg3);
            result += ":" + atom.arg;
            if (atom.stackCmp) result += CmpOpName(atom.op) + NumToString(atom.num);
        }
        else if (atom.field == "helpers" || atom.field == "harmers")
        {
            result += "(@" + (atom.hasArg ? atom.arg : "self") + ')';
        }
        else if (atom.field == "candispel")
        {
            result += "(@" + (atom.hasArg2 ? atom.arg2 : "target") + "):";
            result += atom.spellName;
        }
        else if (atom.field == "class")
        {
            appendSpecArgs(atom.arg, atom.hasArg, {}, false);
            result += ":" + atom.spellName;
        }
        else if (atom.field == "enemies" || atom.field == "allies" || atom.field == "enemiesinfront" || atom.field == "alliesinfront")
        {
            if (atom.hasRange)
            {
                result += '(' + NumToString(atom.range);
                if (atom.hasArg) result += ",@" + atom.arg;
                result += ')';
            }
        }
        else if (atom.hasArg && (atom.field == "exists" || atom.field == "dead" || atom.field == "help" || atom.field == "harm"
            || atom.field == "hp" || atom.field == "power" || atom.field == "powerpct" || atom.field == "mana" || atom.field == "manapct"
            || atom.field == "moving" || atom.field == "slowed" || atom.field == "casting" || atom.field == "mounted" || atom.field == "swimming" || atom.field == "underwater" || atom.field == "pvp" || atom.field == "rooted" || atom.field == "stunned" || atom.field == "incapacitated" || atom.field == "disoriented" || atom.field == "feared" || atom.field == "silenced" || atom.field == "disarmed" || atom.field == "cycloned" || atom.field == "horrored"
            || atom.field == "level" || atom.field == "isplayer" || atom.field == "isboss"
            || atom.field == "behind" || atom.field == "infront" || atom.field == "cp"))
            appendSpecArgs(atom.arg, atom.hasArg, {}, false);
        else if (atom.hasArg)
            result += ":" + atom.arg;

        if (atom.field == "casting" && !atom.spellName.empty())
            result += ":" + atom.spellName;

        if (atom.hasNum && !((atom.field == "aura" || atom.field == "auratime") && atom.stackCmp))
            result += CmpOpName(atom.op) + NumToString(atom.num);
        return result;
    }

}
