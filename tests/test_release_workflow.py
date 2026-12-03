#!/usr/bin/env python3
"""Static regression checks for release gating and release-intent policy."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
release = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
prepare = (ROOT / ".github/workflows/prepare-release.yml").read_text(encoding="utf-8")
policy = (ROOT / "README.md").read_text(encoding="utf-8")


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


# Release publication is exclusively a merged staging -> master PR event.
require("pull_request:\n    types: [closed]\n    branches:\n      - master" in release, "release workflow must listen to closed PRs targeting master")
require("github.event.pull_request.merged == true" in release, "release workflow must require a merged PR")
require("github.event.pull_request.base.ref == 'master'" in release, "release must target master")
require("github.event.pull_request.head.ref == 'staging'" in release, "release must originate from staging")
require("github.event.pull_request.head.repo.full_name == github.repository" in release, "only same-repository staging PRs may publish")
require("workflow_dispatch" not in release and "push:" not in release, "no manual or push release trigger")
require("release:none" in release and 'release = "false" if intent == "release:none" else "true"' in release, "release:none must not publish package assets")
require("--check-prepared" in release, "release workflow must validate that automated versions match the selected bump")
require(release.index("Validate prepared release versions") < release.index("Build separate installable ZIPs"), "validation must run before packaging")
require("id: merged" in release and "git merge-base --is-ancestor" in release, "release must resolve the real merged master commit for squash/rebase merges")
require("github.event.pull_request.merge_commit_sha }}" not in release.replace('MERGE_SHA: ${{ github.event.pull_request.merge_commit_sha }}', ''), "release must not publish against an unverified PR head SHA")
require("Validate prepared release versions\n        if:" not in release, "release:none merges must still be validated as package-free")

# Version preparation is limited to same-repository staging -> master PRs and
# writes only to the staging branch, never to master.
require("branches:\n      - master" in prepare, "preparation workflow must target PRs to master")
require("github.event.pull_request.head.ref == 'staging'" in prepare, "preparation workflow must only prepare staging PRs")
require("git push origin HEAD:refs/heads/staging" in prepare, "version automation must update staging, not master")
require("origin/staging" in prepare and "rebase" in prepare, "concurrent staging pushes must be retried safely")
require("--release-kind \"$RELEASE_KIND\"" in prepare, "preparation must apply explicit selected release intent")
for label in ("release:patch", "release:minor", "release:major", "release:none"):
    require(label in prepare and label in release, f"missing required release intent {label}")

require("Protocol change" in (ROOT / "tools/prepare_release_versions.py").read_text(encoding="utf-8"), "protocol change handling must be explicit")
require("exactly once" in (ROOT / "tools/prepare_release_versions.py").read_text(encoding="utf-8"), "protocol increments must be validated")
require("Release version policy" in policy, "README must document release version policy")

# Release-suite assumptions that keep the published tree consistent.
versioning = (ROOT / "tools/prepare_release_versions.py").read_text(encoding="utf-8")
require("update_protocol_table" in versioning, "release automation must refresh the README protocol table")
require("MAX_ADDON_VERSION" in versioning and "LATEST_SERVER_MODULE_VERSION" in versioning, "compatibility metadata must be bumped")
runner = (ROOT / "tests/run-tests.sh").read_text(encoding="utf-8")
require("test_release_versioning.py" in runner and "test_release_workflow.py" in runner, "release tests must run in the regression suite")
engine_test = (ROOT / "tests/test.cpp").read_text(encoding="utf-8")
widget_test = (ROOT / "tests/test_addon.py").read_text(encoding="utf-8")
require("PRIOCAST_MODULE_VERSION" in engine_test and "MAX_ADDON_VERSION" in engine_test, "engine tests must read live versions, not hardcoded literals")
require("LIVE_ADDON_VERSION" in widget_test and "LIVE_PROTOCOL" in widget_test, "addon tests must read live versions, not hardcoded literals")
require('"1.0.6"' not in widget_test and '"1.0.11"' not in widget_test, "addon tests must not pin release numbers")

# CI depends on tracked versions of the suite and tooling; a bare /tests/ or
# /tools/ ignore rule would ship a repo whose release runs cannot execute.
ignore = (ROOT / ".gitignore").read_text(encoding="utf-8")
for needed in ("/tests/run-tests.sh", "/tests/test.cpp", "/tests/test_addon.py",
               "/tests/test_release_versioning.py", "/tests/test_release_workflow.py",
               "/tests/stub/", "/tests/stubs.h",
               "/tools/generate_priocast_schema.py", "/tools/build_addon_zip.py",
               "/tools/format_enus.py", "/tools/prepare_release_versions.py"):
    require(f"!{needed}" in ignore, f"{needed} must be tracked for the release workflows")
require("/tests/" not in ignore.splitlines(), "tests must be ignored per-file, not as a whole directory")
require("/tools/" not in ignore.splitlines(), "tools must be ignored per-file, not as a whole directory")

print("RELEASE WORKFLOW TESTS PASSED")
