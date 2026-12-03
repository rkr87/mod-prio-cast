#!/bin/sh
# Test runner for the server stub suite and addon wire-format checks.
set -e
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$SCRIPT_DIR"
python3 ../tools/generate_priocast_schema.py --check
g++ -std=c++20 -I stub -I . test.cpp ../mod-prio-cast/src/ConditionParser.cpp ../mod-prio-cast/src/ConditionWireParser.cpp ../mod-prio-cast/src/PrioCastConfig.cpp ../mod-prio-cast/src/PrioCastStorage.cpp ../mod-prio-cast/src/PrioCastUpload.cpp ../mod-prio-cast/src/PrioCastCommands.cpp ../mod-prio-cast/src/PrioCastProtocol.cpp ../mod-prio-cast/src/PrioCastDebug.cpp ../mod-prio-cast/src/PrioCastHooks.cpp -o /tmp/priotest-run
/tmp/priotest-run

# addon wire-format test (WotLK chat cannot contain raw '|'); needs lupa
if command -v python3 >/dev/null 2>&1 && python3 -c "import lupa" >/dev/null 2>&1; then
    echo
    python3 "$SCRIPT_DIR/test_addon.py"
else
    echo "SKIP: addon wire-format test (pip install lupa to enable)"
fi

python3 "$SCRIPT_DIR/test_release_versioning.py"
python3 "$SCRIPT_DIR/test_release_workflow.py"
