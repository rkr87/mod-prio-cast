#!/usr/bin/env python3
"""Generate the runtime schema header from the checked-in canonical SQL file."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
SQL = ROOT / "mod-prio-cast/data/sql/db-characters/prio_cast_config.sql"
HEADER = ROOT / "mod-prio-cast/src/PrioCastSchema.h"


def generated() -> str:
    lines = [line for line in SQL.read_text(encoding="utf-8").splitlines()
             if not line.lstrip().startswith("--")]
    statements = [part.strip() for part in "\n".join(lines).split(";") if part.strip()]
    output = ["// Generated from data/sql/db-characters/prio_cast_config.sql; do not edit by hand.",
              "#pragma once", "", "namespace PrioCast::Server", "{",
              "    inline constexpr char const* PRIOCAST_SCHEMA_STATEMENTS[] = {"]
    for statement in statements:
        # A raw-string delimiter avoids escaping backticks and quotes in DDL.
        output.append('        R"PCSQL(' + statement + ')PCSQL",')
    output += ["    };", "}", ""]
    return "\n".join(output)


result = generated()
if "--check" in sys.argv:
    if not HEADER.exists() or HEADER.read_text(encoding="utf-8") != result:
        print("PrioCast runtime schema header is stale; run tools/generate_priocast_schema.py", file=sys.stderr)
        sys.exit(1)
else:
    HEADER.write_text(result, encoding="utf-8")
