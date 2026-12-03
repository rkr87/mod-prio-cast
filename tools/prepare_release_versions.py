#!/usr/bin/env python3
"""Prepare version metadata on staging for a staging -> master release PR.

Policy: release:patch for fixes, release:minor for compatible features,
release:major for breaking changes, and release:none for docs/tests-only work.
A protocol constant change always forces a major package-version bump and must
increment all three protocol constants together by exactly one.

The script compares the PR with master and edits metadata in the staging PR.
The release workflow itself never commits to master.
"""
from __future__ import annotations

import argparse
import re
import subprocess
from pathlib import Path

PROTOCOL_FILES = {
    "addon/PrioCast/App/UseCases/ServerStatus.lua": (
        r"^local APPLICATION_PROTOCOL_VERSION = (\d+)$", "application protocol"
    ),
    "addon/PrioCast/Data/Remote/ProtocolContract.lua": (
        r"^NETWORK_PROTOCOL_VERSION = (\d+)$", "network protocol"
    ),
    "mod-prio-cast/src/PrioCastInternal.h": (
        r"^    inline constexpr uint32_t PRIOCAST_PROTOCOL_VERSION = (\d+);$", "server protocol"
    ),
}
VERSION_RE = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")
BOT_EMAIL = "41898282+github-actions[bot]@users.noreply.github.com"
BOT_SUBJECT_PREFIX = "chore(release): prepare "


def git(*args: str, cwd: Path) -> str:
    return subprocess.check_output(["git", *args], cwd=cwd, text=True).rstrip("\n")


def git_file(ref: str, relative: str, root: Path) -> str:
    return git("show", f"{ref}:{relative}", cwd=root)


def one_match(text: str, pattern: str, label: str) -> re.Match[str]:
    matches = list(re.finditer(pattern, text, re.MULTILINE))
    if len(matches) != 1:
        raise SystemExit(f"Expected exactly one {label} marker, found {len(matches)}")
    return matches[0]


def semver(text: str, label: str) -> tuple[int, int, int]:
    match = VERSION_RE.fullmatch(text.strip())
    if not match:
        raise SystemExit(f"{label} must be a stable MAJOR.MINOR.PATCH version; found {text!r}")
    return tuple(map(int, match.groups()))


def bump(version: str, kind: str, label: str) -> str:
    major, minor, patch = semver(version, label)
    if kind == "major":
        return f"{major + 1}.0.0"
    if kind == "minor":
        return f"{major}.{minor + 1}.0"
    return f"{major}.{minor}.{patch + 1}"


def read_value(text: str, pattern: str, label: str) -> str:
    return one_match(text, pattern, label).group(1)


def replace_value(text: str, pattern: str, value: str, label: str) -> str:
    match = one_match(text, pattern, label)
    return text[:match.start(1)] + value + text[match.end(1):]


def protocol_values(ref: str, root: Path) -> dict[str, int]:
    values: dict[str, int] = {}
    for path, (pattern, label) in PROTOCOL_FILES.items():
        values[label] = int(read_value(git_file(ref, path, root), pattern, label))
    return values


def is_automation_version(root: Path, path: str, text: str, pattern: str) -> bool:
    """Only accept an already-bumped value when its exact line came from our bot."""
    match = one_match(text, pattern, path)
    line_number = text.count("\n", 0, match.start()) + 1
    blame = git("blame", "--line-porcelain", f"-L{line_number},{line_number}", "--", path, cwd=root)
    return f"author-mail <{BOT_EMAIL}>" in blame and f"summary {BOT_SUBJECT_PREFIX}" in blame


def update_protocol_table(readme: str, protocol: int, module_version: str, addon_version: str) -> str:
    """Point the release table at the newest release for this protocol.

    Rows stay ordered newest protocol first; a superseded protocol keeps its
    last-known releases and is marked Legacy.
    """
    lines = readme.splitlines()
    header = "| Protocol | Latest server release | Latest addon release | Status |"
    try:
        header_index = lines.index(header)
    except ValueError as error:
        raise SystemExit("README is missing the four-column protocol release table") from error

    table: list[list[str]] = []
    end_index = header_index + 2
    while end_index < len(lines) and lines[end_index].startswith("|"):
        cells = [cell.strip() for cell in lines[end_index].strip().strip("|").split("|")]
        if len(cells) == 4 and cells[0].isdigit():
            table.append(cells)
        end_index += 1
    if not table:
        raise SystemExit("README protocol release table has no protocol rows")

    table = [row for row in table if int(row[0]) != protocol]
    table = [row[:3] + ["Legacy"] for row in table]
    table.append([str(protocol), module_version, addon_version, "Current"])
    table.sort(key=lambda row: int(row[0]), reverse=True)
    rendered = ["| " + " | ".join(row) + " |" for row in table]
    return "\n".join(lines[: header_index + 2] + rendered + lines[end_index:]) + "\n"


def prepare(root: Path, base_ref: str, head_ref: str, release_kind: str) -> bool:
    if release_kind not in {"patch", "minor", "major", "none"}:
        raise SystemExit(f"Unsupported release kind: {release_kind}")

    changed = set(git("diff", "--name-only", f"{base_ref}...{head_ref}", cwd=root).splitlines())
    package_changes = any(path.startswith(("addon/PrioCast/", "mod-prio-cast/")) for path in changed)
    if release_kind == "none":
        if package_changes:
            raise SystemExit("release:none is only valid when no addon or server-module files changed")
        print("No package changes; release:none leaves version metadata unchanged.")
        return False
    if not package_changes:
        raise SystemExit("A release label was selected, but no addon or server-module files changed")

    base_header = git_file(base_ref, "mod-prio-cast/src/PrioCastInternal.h", root)
    base_toc = git_file(base_ref, "addon/PrioCast/PrioCast.toc", root)
    base_addon = read_value(base_toc, r"^## Version: (\S+)$", "addon TOC version")
    base_module = read_value(base_header, r'^    inline constexpr char PRIOCAST_MODULE_VERSION\[\] = "([^\"]+)";$', "server module version")
    base_max_addon = read_value(base_header, r'^    inline constexpr char MAX_ADDON_VERSION\[\] = "([^\"]+)";$', "maximum addon version")
    semver(base_addon, "base addon version")
    semver(base_module, "base server-module version")
    if base_max_addon != base_addon:
        raise SystemExit(f"Base server maximum addon version ({base_max_addon}) does not match addon version ({base_addon})")

    base_protocols = protocol_values(base_ref, root)
    head_protocols = protocol_values(head_ref, root)
    protocol_changed = base_protocols != head_protocols
    if len(set(head_protocols.values())) != 1:
        raise SystemExit(f"Protocol constants disagree in the PR: {head_protocols}")
    if protocol_changed:
        if len(set(base_protocols.values())) != 1:
            raise SystemExit(f"Protocol constants already disagree on master: {base_protocols}")
        previous = next(iter(base_protocols.values()))
        current = next(iter(head_protocols.values()))
        if current != previous + 1:
            raise SystemExit(f"A protocol change must increment all protocol constants exactly once ({previous} -> {previous + 1}); got {current}")
        effective_kind = "major"
        print(f"Protocol changed {previous} -> {current}; forcing a major version bump.")
    else:
        effective_kind = release_kind

    next_addon = bump(base_addon, effective_kind, "addon version")
    next_module = bump(base_module, effective_kind, "server module version")
    current_files = {
        "addon/PrioCast/PrioCast.toc": (r"^## Version: (\S+)$", next_addon, base_addon, "addon TOC version"),
        "addon/PrioCast/Init.lua": (r'ADDON_VERSION = .* or "([^\"]+)"$', next_addon, base_addon, "addon fallback version"),
        "addon/PrioCast/App/UseCases/ServerStatus.lua": (r'^local LATEST_SERVER_MODULE_VERSION = "([^\"]+)"$', next_module, base_module, "latest server module version"),
        "mod-prio-cast/src/PrioCastInternal.h": (r'^    inline constexpr char PRIOCAST_MODULE_VERSION\[\] = "([^\"]+)";$', next_module, base_module, "server module version"),
    }

    # Validate every marker before writing anything, so a rejected PR never
    # leaves a partially bumped working tree behind.
    edits: dict[Path, list[tuple[str, str, str, str]]] = {}
    checks: list[tuple[Path, str, str, str, str]] = []
    for path, (pattern, wanted, baseline, label) in current_files.items():
        checks.append((root / path, path, pattern, wanted, baseline, label))
    header_rel = "mod-prio-cast/src/PrioCastInternal.h"
    checks.append((
        root / header_rel,
        header_rel,
        r'^    inline constexpr char MAX_ADDON_VERSION\[\] = "([^\"]+)";$',
        next_addon,
        base_addon,
        "maximum addon version",
    ))

    for file_path, relative, pattern, wanted, baseline, label in checks:
        text = file_path.read_text(encoding="utf-8")
        existing = read_value(text, pattern, label)
        if existing != baseline and not is_automation_version(root, relative, text, pattern):
            if existing == wanted:
                raise SystemExit(f"Manually prepared {label} is not allowed; release versioning is owned by GitHub Actions")
            raise SystemExit(f"Unexpected manually changed {label}: {existing}; restore it and let the release workflow set the version")
        if existing != wanted:
            edits.setdefault(file_path, []).append((pattern, wanted, label))

    for file_path, replacements in edits.items():
        text = file_path.read_text(encoding="utf-8")
        for pattern, wanted, label in replacements:
            text = replace_value(text, pattern, wanted, label)
        file_path.write_text(text, encoding="utf-8")

    readme_path = root / "README.md"
    readme_path.write_text(update_protocol_table(readme_path.read_text(encoding="utf-8"), next(iter(head_protocols.values())), next_module, next_addon), encoding="utf-8")
    print(f"Prepared {effective_kind} versions: addon {next_addon}, server module {next_module}.")
    return True


def validate_prepared(root: Path, base_ref: str, head_ref: str, release_kind: str) -> bool:
    """Fail unless the merged tree contains exactly the automated release bump."""
    changed = set(git("diff", "--name-only", f"{base_ref}...{head_ref}", cwd=root).splitlines())
    package_changes = any(path.startswith(("addon/PrioCast/", "mod-prio-cast/")) for path in changed)
    if release_kind == "none":
        if package_changes:
            raise SystemExit("release:none is only valid when no addon or server-module files changed")
        print("Validated docs/tests-only merge; no package release expected.")
        return False
    if not package_changes:
        raise SystemExit("A package release was selected, but no addon or server-module files changed")

    base_header = git_file(base_ref, "mod-prio-cast/src/PrioCastInternal.h", root)
    base_toc = git_file(base_ref, "addon/PrioCast/PrioCast.toc", root)
    base_addon = read_value(base_toc, r"^## Version: (\S+)$", "base addon version")
    base_module = read_value(base_header, r'^    inline constexpr char PRIOCAST_MODULE_VERSION\[\] = "([^\"]+)";$', "base server module version")
    protocols = protocol_values(base_ref, root)
    current_protocols = protocol_values(head_ref, root)
    if len(set(protocols.values())) != 1 or len(set(current_protocols.values())) != 1:
        raise SystemExit("Protocol constants must agree in both master and the merged release")
    kind = release_kind
    if protocols != current_protocols:
        previous = next(iter(protocols.values()))
        current = next(iter(current_protocols.values()))
        if current != previous + 1:
            raise SystemExit(f"A protocol change must increment all protocol constants exactly once ({previous} -> {previous + 1}); got {current}")
        kind = "major"
    expected_addon = bump(base_addon, kind, "base addon version")
    expected_module = bump(base_module, kind, "base server module version")

    header = (root / "mod-prio-cast/src/PrioCastInternal.h").read_text(encoding="utf-8")
    toc = (root / "addon/PrioCast/PrioCast.toc").read_text(encoding="utf-8")
    init = (root / "addon/PrioCast/Init.lua").read_text(encoding="utf-8")
    status = (root / "addon/PrioCast/App/UseCases/ServerStatus.lua").read_text(encoding="utf-8")
    actual = {
        "addon TOC version": read_value(toc, r"^## Version: (\S+)$", "addon TOC version"),
        "addon fallback version": read_value(init, r'ADDON_VERSION = .* or "([^\"]+)"$', "addon fallback version"),
        "server module version": read_value(header, r'^    inline constexpr char PRIOCAST_MODULE_VERSION\[\] = "([^\"]+)";$', "server module version"),
        "maximum addon version": read_value(header, r'^    inline constexpr char MAX_ADDON_VERSION\[\] = "([^\"]+)";$', "maximum addon version"),
        "latest server module version": read_value(status, r'^local LATEST_SERVER_MODULE_VERSION = "([^\"]+)"$', "latest server module version"),
    }
    expected = {
        "addon TOC version": expected_addon,
        "addon fallback version": expected_addon,
        "server module version": expected_module,
        "maximum addon version": expected_addon,
        "latest server module version": expected_module,
    }
    if actual != expected:
        raise SystemExit(f"Release versions are not the expected automated {kind} bump: expected {expected}; found {actual}")
    readme = (root / "README.md").read_text(encoding="utf-8")
    expected_row = f"| {next(iter(current_protocols.values()))} | {expected_module} | {expected_addon} | Current |"
    if expected_row not in readme:
        raise SystemExit(f"README release table is missing expected current row: {expected_row}")
    print(f"Validated prepared {kind} versions: addon {expected_addon}, server module {expected_module}.")
    return True


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path.cwd())
    parser.add_argument("--base-ref", required=True)
    parser.add_argument("--head-ref", required=True)
    parser.add_argument("--release-kind", required=True, choices=("patch", "minor", "major", "none"))
    parser.add_argument("--check-prepared", action="store_true", help="validate only; do not edit version files")
    args = parser.parse_args()
    if args.check_prepared:
        validate_prepared(args.root.resolve(), args.base_ref, args.head_ref, args.release_kind)
    else:
        prepare(args.root.resolve(), args.base_ref, args.head_ref, args.release_kind)


if __name__ == "__main__":
    main()
