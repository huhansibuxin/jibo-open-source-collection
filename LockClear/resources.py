#!/usr/bin/env python3
"""Install PreferenceLoader entry resources without mutating signed bundles."""
from __future__ import annotations
import os
from pathlib import Path
import shutil
import sys

PROJECT = Path(__file__).resolve().parent
RESOURCES = PROJECT / "Resources"
PREF = "JBLockClearPrefs.bundle"
ICONS = ("JBLockClearIcon.png", "JBLockClearIcon@2x.png", "JBLockClearIcon@3x.png")


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: resources.py THEOS_STAGING_DIR")
    stage = Path(sys.argv[1]).resolve()
    if not stage.is_dir():
        raise SystemExit(f"missing staging directory: {stage}")

    # THEOS_PACKAGE_INSTALL_PREFIX is /var/jb for both supported schemes.
    # Derive it from the staged tree; never bake rootless paths into the code.
    prefix = stage / "var" / "jb"
    if not prefix.is_dir():
        prefix = stage
    bundle = prefix / "Library" / "PreferenceBundles" / PREF
    if not (bundle / "JBLockClearPrefs").is_file():
        raise SystemExit(f"Theos preference bundle not staged at {bundle}")
    for name in ("Root.plist", "Info.plist", "SponsorQR.png", "Artwork.png", *ICONS):
        if not (bundle / name).is_file():
            raise SystemExit(f"required signed bundle resource missing: {name}")

    entry = prefix / "Library" / "PreferenceLoader" / "Preferences"
    entry.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(RESOURCES / "Entry.plist", entry / "LockClear.plist")
    for name in ICONS:
        shutil.copyfile(RESOURCES / name, entry / name)

    # Use conventional readable package modes; never change a signed binary's bytes.
    for parent, dirs, files in os.walk(stage):
        for d in dirs:
            os.chmod(Path(parent) / d, 0o755)
        for f in files:
            p = Path(parent) / f
            if p.name in ("LockClear.dylib", "JBLockClearPrefs"):
                os.chmod(p, 0o755)
            else:
                os.chmod(p, 0o644)
    print(f"staged {bundle} and PreferenceLoader resources under {prefix}")


if __name__ == "__main__":
    main()
