#!/usr/bin/env python3
"""Build the installable addon ZIP directly from the addon source tree.

The archive preserves each file byte-for-byte under the ``PrioCast/`` prefix;
there is no release-only source rewriting or test-hook stripping.
"""
from __future__ import annotations

import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADDON_SOURCE = ROOT / "addon"
DEFAULT_OUTPUT = ROOT / "PrioCast-LATEST-Addon.zip"


def build_addon_zip(output: Path = DEFAULT_OUTPUT) -> Path:
    output = Path(output)
    addon_directory = ADDON_SOURCE / "PrioCast"
    if not addon_directory.is_dir():
        raise FileNotFoundError(addon_directory)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(prefix=".priocast-addon-", suffix=".zip", dir=output.parent, delete=False) as handle:
        temporary_zip = Path(handle.name)
    try:
        with zipfile.ZipFile(temporary_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
            for path in sorted(addon_directory.rglob("*")):
                if path.is_file():
                    archive.write(path, path.relative_to(ADDON_SOURCE).as_posix())
        temporary_zip.replace(output)
        output.chmod(0o644)
    finally:
        temporary_zip.unlink(missing_ok=True)
    return output


if __name__ == "__main__":
    print(f"Built {build_addon_zip()}")
