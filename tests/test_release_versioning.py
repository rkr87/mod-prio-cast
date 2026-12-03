#!/usr/bin/env python3
"""Unit tests for release labels, version files, and protocol-major detection."""
from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from prepare_release_versions import prepare, validate_prepared  # noqa: E402


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


def run(*args: str, cwd: Path) -> str:
    return subprocess.check_output(args, cwd=cwd, text=True).strip()


def fixture() -> tuple[tempfile.TemporaryDirectory[str], Path, str]:
    temporary = tempfile.TemporaryDirectory(prefix="priocast-release-test-")
    root = Path(temporary.name)
    files = {
        "addon/PrioCast/PrioCast.toc": "## Version: 1.0.6\n",
        "addon/PrioCast/Init.lua": 'ADDON_VERSION = (metadata and metadata()) or "1.0.6"\n',
        "addon/PrioCast/App/UseCases/ServerStatus.lua": 'local APPLICATION_PROTOCOL_VERSION = 1\nlocal LATEST_SERVER_MODULE_VERSION = "1.0.11"\n',
        "addon/PrioCast/Data/Remote/ProtocolContract.lua": "NETWORK_PROTOCOL_VERSION = 1\n",
        "mod-prio-cast/src/PrioCastInternal.h": (
            '    inline constexpr uint32_t PRIOCAST_PROTOCOL_VERSION = 1;\n'
            '    inline constexpr char PRIOCAST_MODULE_VERSION[] = "1.0.11";\n'
            '    inline constexpr char MAX_ADDON_VERSION[] = "1.0.6";\n'
        ),
        "README.md": (
            "# PrioCast\n\n| Protocol | Latest server release | Latest addon release | Status |\n"
            "| --- | --- | --- | --- |\n| 1 | 1.0.11 | 1.0.6 | Current |\n"
        ),
    }
    for relative, content in files.items():
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
    run("git", "init", "-q", cwd=root)
    run("git", "config", "user.email", "release-test@example.invalid", cwd=root)
    run("git", "config", "user.name", "Release Test", cwd=root)
    run("git", "add", ".", cwd=root)
    run("git", "commit", "-qm", "baseline", cwd=root)
    base = run("git", "rev-parse", "HEAD", cwd=root)
    return temporary, root, base


def commit_head(root: Path, message: str) -> str:
    run("git", "add", ".", cwd=root)
    run("git", "commit", "-qm", message, cwd=root)
    return run("git", "rev-parse", "HEAD", cwd=root)


def test_minor_and_patch() -> None:
    temporary, root, base = fixture()
    try:
        (root / "addon/PrioCast/NewFeature.lua").write_text("-- feature\n", encoding="utf-8")
        head = commit_head(root, "feature")
        require(prepare(root, base, head, "minor"), "minor release should update version files")
        require("## Version: 1.1.0" in (root / "addon/PrioCast/PrioCast.toc").read_text(), "addon minor bump")
        header = (root / "mod-prio-cast/src/PrioCastInternal.h").read_text()
        require('PRIOCAST_MODULE_VERSION[] = "1.1.0"' in header, "module minor bump")
        require('MAX_ADDON_VERSION[] = "1.1.0"' in header, "module addon compatibility bump")
        require('LATEST_SERVER_MODULE_VERSION = "1.1.0"' in (root / "addon/PrioCast/App/UseCases/ServerStatus.lua").read_text(), "latest module metadata bump")
        require("| 1 | 1.1.0 | 1.1.0 | Current |" in (root / "README.md").read_text(), "README release row bump")
        # The workflow commits its edits with the bot identity; a rerun is idempotent.
        run("git", "config", "user.email", "41898282+github-actions[bot]@users.noreply.github.com", cwd=root)
        run("git", "config", "user.name", "github-actions[bot]", cwd=root)
        run("git", "add", ".", cwd=root)
        run("git", "commit", "-qm", "chore(release): prepare minor versions [skip ci]", cwd=root)
        head = run("git", "rev-parse", "HEAD", cwd=root)
        prepare(root, base, head, "minor")
        require(validate_prepared(root, base, head, "minor"), "prepared minor release should validate")
        require((root / "addon/PrioCast/PrioCast.toc").read_text().count("1.1.0") == 1, "repeat prepare remains idempotent")
    finally:
        temporary.cleanup()

    temporary, root, base = fixture()
    try:
        (root / "mod-prio-cast/src/Feature.cpp").write_text("// fix\n", encoding="utf-8")
        head = commit_head(root, "fix")
        prepare(root, base, head, "patch")
        require("## Version: 1.0.7" in (root / "addon/PrioCast/PrioCast.toc").read_text(), "addon patch bump")
        require('PRIOCAST_MODULE_VERSION[] = "1.0.12"' in (root / "mod-prio-cast/src/PrioCastInternal.h").read_text(), "module patch bump")
    finally:
        temporary.cleanup()


def test_protocol_major_and_validation() -> None:
    temporary, root, base = fixture()
    try:
        (root / "addon/PrioCast/Data/Remote/ProtocolContract.lua").write_text("NETWORK_PROTOCOL_VERSION = 2\n", encoding="utf-8")
        (root / "addon/PrioCast/App/UseCases/ServerStatus.lua").write_text('local APPLICATION_PROTOCOL_VERSION = 2\nlocal LATEST_SERVER_MODULE_VERSION = "1.0.11"\n', encoding="utf-8")
        header = root / "mod-prio-cast/src/PrioCastInternal.h"
        header.write_text(header.read_text().replace("PROTOCOL_VERSION = 1;", "PROTOCOL_VERSION = 2;"), encoding="utf-8")
        head = commit_head(root, "protocol v2")
        prepare(root, base, head, "patch")
        require("## Version: 2.0.0" in (root / "addon/PrioCast/PrioCast.toc").read_text(), "protocol change forces addon major")
        require('PRIOCAST_MODULE_VERSION[] = "2.0.0"' in header.read_text(), "protocol change forces module major")
        readme = (root / "README.md").read_text()
        require("| 1 | 1.0.11 | 1.0.6 | Legacy |" in readme, "old protocol row is retained")
        require("| 2 | 2.0.0 | 2.0.0 | Current |" in readme, "new protocol row is added")
    finally:
        temporary.cleanup()

    temporary, root, base = fixture()
    try:
        (root / "addon/PrioCast/Data/Remote/ProtocolContract.lua").write_text("NETWORK_PROTOCOL_VERSION = 2\n", encoding="utf-8")
        (root / "addon/PrioCast/App/UseCases/ServerStatus.lua").write_text('local APPLICATION_PROTOCOL_VERSION = 1\nlocal LATEST_SERVER_MODULE_VERSION = "1.0.11"\n', encoding="utf-8")
        head = commit_head(root, "mismatched protocol")
        try:
            prepare(root, base, head, "minor")
        except SystemExit as error:
            require("Protocol constants disagree" in str(error), "mismatched protocols rejected")
        else:
            raise AssertionError("mismatched protocol constants should fail")
    finally:
        temporary.cleanup()


def test_release_none_and_manual_bump_rejected() -> None:
    temporary, root, base = fixture()
    try:
        (root / "README.md").write_text((root / "README.md").read_text() + "\nDocs only.\n", encoding="utf-8")
        head = commit_head(root, "docs")
        require(not prepare(root, base, head, "none"), "docs-only release:none should not alter versions")
    finally:
        temporary.cleanup()

    temporary, root, base = fixture()
    try:
        (root / "addon/PrioCast/Feature.lua").write_text("-- change\n", encoding="utf-8")
        toc = root / "addon/PrioCast/PrioCast.toc"
        toc.write_text("## Version: 1.0.99\n", encoding="utf-8")
        head = commit_head(root, "manual version edit")
        try:
            prepare(root, base, head, "patch")
        except SystemExit as error:
            require("Unexpected manually changed addon TOC version" in str(error) and "restore it" in str(error), "manual release bump rejected with guidance")
        else:
            raise AssertionError("unexpected manual version bumps should fail")
    finally:
        temporary.cleanup()

    temporary, root, base = fixture()
    try:
        (root / "addon/PrioCast/Feature.lua").write_text("-- feature\n", encoding="utf-8")
        toc = root / "addon/PrioCast/PrioCast.toc"
        toc.write_text("## Version: 1.0.7\n", encoding="utf-8")
        head = commit_head(root, "manual expected version")
        try:
            prepare(root, base, head, "patch")
        except SystemExit as error:
            require("Manually prepared addon TOC version" in str(error), "manual exact-next-version bump rejected")
        else:
            raise AssertionError("manual exact-next-version bump should be rejected")
    finally:
        temporary.cleanup()


def test_relabel_rebaselines_from_master() -> None:
    """Switching patch -> minor must recompute from master, not stack bumps."""
    temporary, root, base = fixture()
    try:
        (root / "addon/PrioCast/Feature.lua").write_text("-- feature\n", encoding="utf-8")
        head = commit_head(root, "feature")
        prepare(root, base, head, "patch")
        run("git", "config", "user.email", "41898282+github-actions[bot]@users.noreply.github.com", cwd=root)
        run("git", "config", "user.name", "github-actions[bot]", cwd=root)
        run("git", "add", ".", cwd=root)
        run("git", "commit", "-qm", "chore(release): prepare patch versions [skip ci]", cwd=root)
        head = run("git", "rev-parse", "HEAD", cwd=root)
        require("## Version: 1.0.7" in (root / "addon/PrioCast/PrioCast.toc").read_text(), "patch prepared first")
        prepare(root, base, head, "minor")
        require("## Version: 1.1.0" in (root / "addon/PrioCast/PrioCast.toc").read_text(), "relabel recomputes from master")
        require("1.0.7" not in (root / "addon/PrioCast/Init.lua").read_text(), "relabel clears the earlier patch bump")
    finally:
        temporary.cleanup()


if __name__ == "__main__":

    test_minor_and_patch()
    test_protocol_major_and_validation()
    test_release_none_and_manual_bump_rejected()
    test_relabel_rebaselines_from_master()
    print("RELEASE VERSIONING TESTS PASSED")
