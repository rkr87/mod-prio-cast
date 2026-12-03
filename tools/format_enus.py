#!/usr/bin/env python3
"""Format the enUS catalogue as stable, alphabetised semantic sections.

The formatter preserves every Lua value verbatim, moves legacy appended
``L.KEY = value`` entries into the main table, and emits exactly one blank line
between semantic groups (none between entries).
"""
from __future__ import annotations

import re
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOCALE = ROOT / "addon/PrioCast/App/Presentation/Localisation/enUS.lua"
HEADER = "-- English (United States) localisation strings for user-facing interface content."


def long_bracket_open(source: str, index: int) -> tuple[int, str] | None:
    match = re.match(r"\[(=*)\[", source[index:])
    if not match:
        return None
    equals = match.group(1)
    return len(match.group(0)), "]" + equals + "]"


def skip_quoted(source: str, index: int) -> int:
    quote = source[index]
    index += 1
    while index < len(source):
        if source[index] == "\\":
            index += 2
        elif source[index] == quote:
            return index + 1
        else:
            index += 1
    raise ValueError("Unterminated quoted string")


def skip_long(source: str, index: int, closing: str) -> int:
    end = source.find(closing, index)
    if end < 0:
        raise ValueError("Unterminated long-bracket string or comment")
    return end + len(closing)


def skip_comment(source: str, index: int) -> int:
    long_open = long_bracket_open(source, index + 2)
    if long_open:
        return skip_long(source, index + 2 + long_open[0], long_open[1])
    newline = source.find("\n", index + 2)
    return len(source) if newline < 0 else newline + 1


def matching_brace(source: str, opening: int) -> int:
    depth = 0
    index = opening
    while index < len(source):
        if source.startswith("--", index):
            index = skip_comment(source, index)
            continue
        if source[index] in "\"'":
            index = skip_quoted(source, index)
            continue
        long_open = long_bracket_open(source, index)
        if long_open:
            index = skip_long(source, index + long_open[0], long_open[1])
            continue
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return index
        index += 1
    raise ValueError("Unmatched Lua table brace")


def strip_leading_comments(item: str) -> str:
    lines = item.splitlines()
    while lines and (not lines[0].strip() or lines[0].lstrip().startswith("--")):
        lines.pop(0)
    return "\n".join(lines).strip()


def split_table_items(body: str) -> list[str]:
    items: list[str] = []
    depth = 0
    start = 0
    index = 0
    while index < len(body):
        if body.startswith("--", index):
            index = skip_comment(body, index)
            continue
        if body[index] in "\"'":
            index = skip_quoted(body, index)
            continue
        long_open = long_bracket_open(body, index)
        if long_open:
            index = skip_long(body, index + long_open[0], long_open[1])
            continue
        if body[index] == "{":
            depth += 1
        elif body[index] == "}":
            depth -= 1
        elif body[index] == "," and depth == 0:
            item = strip_leading_comments(body[start:index])
            if item:
                items.append(item)
            start = index + 1
        index += 1
    tail = strip_leading_comments(body[start:])
    if tail:
        items.append(tail)
    return items


def extract_key(item: str) -> str:
    match = re.match(r'(?:\["([^"]+)"\]|([A-Z][A-Z0-9_]*))\s*=\s*', item)
    if not match:
        raise ValueError(f"Cannot parse localisation key from: {item[:100]!r}")
    return match.group(1) or match.group(2)


def extract_assignment_value(source: str, value_start: int) -> str:
    while value_start < len(source) and source[value_start] in " \t":
        value_start += 1
    if value_start >= len(source):
        raise ValueError("Missing localisation value")
    if source[value_start] in "\"'":
        value_end = skip_quoted(source, value_start)
    elif source[value_start] == "{":
        value_end = matching_brace(source, value_start) + 1
    else:
        long_open = long_bracket_open(source, value_start)
        if long_open:
            value_end = skip_long(source, value_start + long_open[0], long_open[1])
        else:
            newline = source.find("\n", value_start)
            value_end = len(source) if newline < 0 else newline
    return source[value_start:value_end].strip()


def section_for(key: str) -> str:
    if key.startswith("UI_"):
        return "Interface, controls, and notices"
    if key.startswith("CONDITION_"):
        return "Condition language and explanations"
    if key.startswith("TARGET_"):
        return "Target labels and help"
    if key.startswith("IMPORT_"):
        return "Import validation messages"
    if key.startswith("NPO_") or key in {"BOOLEAN_LABELS", "LOG_LEVEL_LABELS"}:
        return "Rotation policies and option labels"
    if key == "TAB_LABELS":
        return "Navigation labels"
    if key in {"GUIDE_TOPICS", "GUIDE_TOPIC_TOOLTIPS", "GUIDE_CONDITION_REFERENCE_TITLE", "GUIDE_CONDITION_SECTION_LABELS"}:
        return "In-addon guide"
    raise ValueError(f"Localisation key has no section: {key}")


def format_catalogue(source: str) -> str:
    table_start = source.index("L = {")
    table_open = source.index("{", table_start)
    table_close = matching_brace(source, table_open)
    entries: dict[str, str] = {}
    for item in split_table_items(source[table_open + 1:table_close]):
        key = extract_key(item)
        if key in entries:
            raise ValueError(f"Duplicate localisation key: {key}")
        entries[key] = item

    remainder = source[table_close + 1:]
    assignments = list(re.finditer(r"(?m)^L\.([A-Z][A-Z0-9_]*)\s*=\s*", remainder))
    for assignment in assignments:
        key = assignment.group(1)
        if key == "enUS":
            continue
        value = extract_assignment_value(remainder, assignment.end())
        if key in entries:
            raise ValueError(f"Duplicate localisation key: {key}")
        entries[key] = f"{key} = {value}"

    groups: dict[str, list[tuple[str, str]]] = defaultdict(list)
    for key, entry in entries.items():
        groups[section_for(key)].append((key, entry))

    ordered_sections = [
        "Interface, controls, and notices",
        "Navigation labels",
        "Condition language and explanations",
        "Target labels and help",
        "Rotation policies and option labels",
        "Import validation messages",
        "In-addon guide",
    ]
    lines = [HEADER, "", "L = {"]
    for section_index, section in enumerate(ordered_sections):
        if section_index:
            lines.append("")
        lines.append(f"\t-- {section}.")
        for _, entry in sorted(groups.get(section, [])):
            lines.extend("\t" + line if index == 0 else line for index, line in enumerate(entry.splitlines()))
            lines[-1] += ","
    lines.extend(["}", "", "-- Keep the English table explicitly available as the fallback for any locale", "-- that does not yet provide its own translations.", "L.enUS = L", ""])
    return "\n".join(lines)


def main() -> None:
    source = LOCALE.read_text(encoding="utf-8")
    formatted = format_catalogue(source)
    LOCALE.write_text(formatted, encoding="utf-8")
    print(f"Formatted {LOCALE.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
