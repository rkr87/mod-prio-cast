#!/usr/bin/env python3
"""Static regression checks for release gating and release-intent policy."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
release = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
prepare = (ROOT / ".github/workflows/prepare-release.yml").read_text(encoding="utf-8")


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


# Release publication is driven by master updates: every push (a merged staging
# squash) plus an explicit manual dispatch escape hatch.
require("push:\n    branches:\n      - master" in release, "release workflow must listen to pushes to master")
require("workflow_dispatch" in release, "release workflow must support manual dispatch")
require("type: choice" in release and "default: major" in release, "dispatch must select a release kind explicitly")
require("pull_request:" not in release, "release workflow must not key on PR lifecycle events")

# Push runs validate the squash against the pre-push master tip; dispatch runs
# validate against the previous published release.
require("github.event.before" in release, "push runs must validate against the pre-push master tip")
require("refs/tags/" in release, "dispatch runs must validate against the previous release tag")

# The merged staging PR supplies the release intent; its label discipline is
# unchanged.
require('pr["base"]["ref"] != "master"' in release, "release must target master")
require('pr["head"]["ref"] != "staging"' in release, "release must originate from staging")
require('pr["head"]["repo"]["full_name"] != repo' in release, "only same-repository staging PRs may publish")
require("len(intents) != 1" in release, "release intent must be exactly one label")
require('release = "false" if kind == "none" else "true"' in release, "release:none must not publish package assets")
for label in ("release:patch", "release:minor", "release:major", "release:none"):
    require(label in prepare and label in release, f"missing required release intent {label}")

# Validation gates packaging, and release:none merges are still validated.
require("--check-prepared" in release, "release workflow must validate that automated versions match the selected bump")
require(release.index("Validate prepared release versions") < release.index("Build separate installable ZIPs"),
        "validation must run before packaging")
require("Validate prepared release versions\n        if:" not in release,
        "release:none merges must still be validated as package-free")
require(release.index("Run regression tests") < release.index("Build separate installable ZIPs"),
        "tests must gate packaging")
require("sh tests/run-tests.sh" in release and "sh tests/run-tests.sh" in prepare,
        "both workflows must run the regression suite")
require('"Instructions/" in name' in release, "packaging must reject Instructions/ content anywhere in the archive")

# After a release merge, staging is rebased onto master so the next release PR
# starts clean; dispatch runs never rewrite staging.
require("git rebase origin/master" in release, "staging must be rebased onto master after a release merge")
require("git push --force-with-lease origin HEAD:staging" in release, "the rebase must be pushed to staging only")
require("Rebase staging onto master\n        if: github.event_name == 'push'" in release,
        "only master pushes may realign staging")

# Tests run on the PR before the version-prep commit; the prep commit must not
# carry a skip directive or a default squash body would suppress the release.
require(prepare.index("Run regression tests") < prepare.index("Prepare versions and commit to staging"),
        "tests must gate version preparation")
require("[skip ci]" not in prepare, "the prep commit must not carry a skip directive")
require("github.actor != 'github-actions[bot]'" in prepare, "the bot's own pushes must not re-run preparation")
require("types: [reopened, synchronize, labeled]" in prepare, "PR creation must not double-run preparation")
require("Add exactly one release intent label before merging" in prepare, "a PR without a release intent must not pass its check")

# Version preparation is limited to same-repository staging -> master PRs and
# writes only to the staging branch, never to master.
require("branches:\n      - master" in prepare, "preparation workflow must target PRs to master")
require("github.event.pull_request.head.ref == 'staging'" in prepare, "preparation workflow must only prepare staging PRs")
require("git push origin HEAD:refs/heads/staging" in prepare, "version automation must update staging, not master")
require("origin/staging" in prepare and "attempt" in prepare, "concurrent staging pushes must converge within one run")
require("--release-kind \"$RELEASE_KIND\"" in prepare, "preparation must apply explicit selected release intent")

require("Protocol change" in (ROOT / "tools/prepare_release_versions.py").read_text(encoding="utf-8"),
        "protocol change handling must be explicit")
require("exactly once" in (ROOT / "tools/prepare_release_versions.py").read_text(encoding="utf-8"),
        "protocol increments must be validated")

# Release-suite assumptions that keep the published tree consistent.
versioning = (ROOT / "tools/prepare_release_versions.py").read_text(encoding="utf-8")
require("update_protocol_table" in versioning, "release automation must refresh the README protocol table")
require("MAX_ADDON_VERSION" in versioning and "LATEST_SERVER_MODULE_VERSION" in versioning,
        "compatibility metadata must be bumped")
runner = (ROOT / "tests/run-tests.sh").read_text(encoding="utf-8")
require("test_release_versioning.py" in runner and "test_release_workflow.py" in runner,
        "release tests must run in the regression suite")
engine_test = (ROOT / "tests/test.cpp").read_text(encoding="utf-8")
widget_test = (ROOT / "tests/test_addon.py").read_text(encoding="utf-8")
require("PRIOCAST_MODULE_VERSION" in engine_test and "MAX_ADDON_VERSION" in engine_test,
        "engine tests must read live versions, not hardcoded literals")
require("LIVE_ADDON_VERSION" in widget_test and "LIVE_PROTOCOL" in widget_test,
        "addon tests must read live versions, not hardcoded literals")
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

# Release notes list what changed: the staging release PR body indexes the
# individual PRs merged into staging, and each number and title ships as a line.
require("release-details.md" in release, "the intent step must stage per-PR release details")
require('r"(?<![\\w/])#(\\d+)"' in release, "release details must resolve PR references from the release PR body")
require('f"repos/{repo}/pulls/{ref}"' in release, "referenced PRs must be fetched for their titles")
require("Referenced PR #{ref} is not merged" in release, "release notes must refuse unmerged referenced PRs")
require("### Changes" in release, "release notes must present the change list under a Changes heading")
require("- #{ref} {item['title']}" in release, "each referenced PR ships as its number and title")
require('item.get("body")' not in release, "release notes must list PR numbers and titles, not bodies")
require('--notes-file release-notes.md' in release, "the release must publish the composed notes file")
require('elif [ -n "$PR_TITLE" ]' in release, "releases without PR details still name the staging PR")
require("Released from staging PR #%s" in release and "Assets are separate installable archives" in release,
        "release notes must keep provenance and asset guidance")

print("RELEASE WORKFLOW TESTS PASSED")
