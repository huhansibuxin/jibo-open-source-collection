#!/usr/bin/env python3
"""Build a rootless jailbreak Debian package containing JiboCleaner.app.

Version is taken from the app's Info.plist so the DEB control can never drift
from the binary it ships.
"""
from __future__ import annotations

import argparse
import io
import lzma
import plistlib
import shutil
import tarfile
import tempfile
from pathlib import Path

PACKAGE = "com.zaka.jibocleaner"
APP_NAME = "JiboCleaner.app"
INSTALL_REL = Path("var/jb/Applications") / APP_NAME

CONTROL_TMPL = """Package: {package}
Name: JiboCleaner
Version: {version}
Architecture: iphoneos-arm64
Description: Full-disk scan for IPA, DEB, cache, log and temp files, with background resume
Maintainer: Jibo
Author: Jibo
Section: Utilities
Depends: firmware (>= 15.0)

"""

POSTINST = b"""#!/bin/sh
set -e
# rootless -> /var/jb/Applications, roothide -> /Applications (no prefix)
for APP in /var/jb/Applications/JiboCleaner.app /Applications/JiboCleaner.app; do
    [ -d "$APP" ] || continue
    if command -v uicache >/dev/null 2>&1; then
        uicache -p "$APP" >/dev/null 2>&1 || uicache -a >/dev/null 2>&1 || true
    fi
    break
done
exit 0
"""

PRERM = b"""#!/bin/sh
for APP in /var/jb/Applications/JiboCleaner.app /Applications/JiboCleaner.app; do
    [ -d "$APP" ] || continue
    if command -v uicache >/dev/null 2>&1; then
        uicache -u "$APP" >/dev/null 2>&1 || true
    fi
    break
done
exit 0
"""


def tar_bytes(root: Path, top: str) -> bytes:
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.PAX_FORMAT) as tf:
        tf.add(root, arcname=top, recursive=True)
    return buf.getvalue()


def ar_member(name: str, payload: bytes) -> bytes:
    if len(name) > 15:
        raise ValueError(f"ar member name too long: {name}")
    header = (
        f"{name + '/':<16}{0:<12}{0:<6}{0:<6}"
        f"{0o100644:<8o}{len(payload):<10}`\n"
    ).encode("ascii")
    if len(header) != 60:
        raise AssertionError(f"bad ar header size: {len(header)}")
    return header + payload + (b"\n" if len(payload) & 1 else b"")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("app", type=Path)
    ap.add_argument("output", type=Path)
    args = ap.parse_args()

    app = args.app.resolve()
    if not app.is_dir() or app.name != APP_NAME:
        raise SystemExit(f"expected an existing {APP_NAME}: {app}")

    info = plistlib.loads((app / "Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != PACKAGE:
        raise SystemExit(f"unexpected bundle id: {info.get('CFBundleIdentifier')}")
    version = str(info.get("CFBundleShortVersionString") or "").strip()
    if not version:
        raise SystemExit("Info.plist has no CFBundleShortVersionString")

    executable = app / str(info.get("CFBundleExecutable", ""))
    if not executable.is_file():
        raise SystemExit(f"missing executable: {executable}")

    control_text = CONTROL_TMPL.format(package=PACKAGE, version=version)

    with tempfile.TemporaryDirectory(prefix="jibocleaner-deb-") as td:
        stage = Path(td)
        app_dst = stage / INSTALL_REL
        app_dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(app, app_dst, symlinks=True)

        control_dir = stage / "control"
        control_dir.mkdir()
        (control_dir / "control").write_text(control_text, encoding="utf-8")
        (control_dir / "postinst").write_bytes(POSTINST)
        (control_dir / "prerm").write_bytes(PRERM)
        (control_dir / "postinst").chmod(0o755)
        (control_dir / "prerm").chmod(0o755)

        control_tar = lzma.compress(
            tar_bytes(control_dir, "."), preset=6, format=lzma.FORMAT_XZ
        )
        data_tar = lzma.compress(
            tar_bytes(stage / "var", "./var"), preset=6, format=lzma.FORMAT_XZ
        )

        output = args.output.resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        with output.open("wb") as f:
            f.write(b"!<arch>\n")
            f.write(ar_member("debian-binary", b"2.0\n"))
            f.write(ar_member("control.tar.xz", control_tar))
            f.write(ar_member("data.tar.xz", data_tar))
        output.chmod(0o644)
        print(f"Created {output} ({output.stat().st_size} bytes) version={version}")


if __name__ == "__main__":
    main()