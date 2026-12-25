#!/usr/bin/env python3
"""Build iOS 27 WeChat tweak binaries and rootless/roothide DEB packages on macOS."""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / ".build"
PACKAGES = ROOT / "packages"
MIN_IOS = "27.0"
TWEAK = "WXLiquidGlass"
SOURCE = ROOT / "Sources" / "Tweak.m"
FILTER = ROOT / f"{TWEAK}.plist"
CONTROL = ROOT / "control"

SCHEMES = {
    "rootless": {
        "install_name": f"@rpath/{TWEAK}.dylib",
        "package_arch": "iphoneos-arm64",
        "library_root": Path("var/jb/Library"),
    },
    "roothide": {
        "install_name": f"@loader_path/.jbroot/Library/MobileSubstrate/DynamicLibraries/{TWEAK}.dylib",
        "package_arch": "iphoneos-arm64e",
        "library_root": Path("Library"),
    },
}


def run(command: list[str]) -> str:
    print("+", " ".join(command), flush=True)
    result = subprocess.run(command, check=True, text=True, capture_output=True)
    if result.stdout:
        print(result.stdout, end="")
    if result.stderr:
        print(result.stderr, end="")
    return result.stdout.strip()


def build_binary(scheme: str, sdk: Path, clang: str, lipo: str, ldid: str) -> Path:
    scheme_info = SCHEMES[scheme]
    output_dir = BUILD / scheme
    output_dir.mkdir(parents=True, exist_ok=True)
    slices: list[Path] = []

    for arch in ("arm64", "arm64e"):
        obj = output_dir / f"{TWEAK}-{arch}.o"
        thin = output_dir / f"{TWEAK}-{arch}.dylib"
        target = f"{arch}-apple-ios{MIN_IOS}"
        run([
            clang, "-target", target, "-isysroot", str(sdk), "-fobjc-arc", "-fblocks",
            "-O2", "-Wall", "-Wextra", "-Wno-deprecated-declarations",
            "-c", str(SOURCE), "-o", str(obj),
        ])
        run([
            clang, "-target", target, "-isysroot", str(sdk), "-dynamiclib",
            "-install_name", scheme_info["install_name"], "-o", str(thin), str(obj),
            "-framework", "UIKit", "-framework", "Foundation", "-lobjc",
        ])
        slices.append(thin)

    universal = output_dir / f"{TWEAK}.dylib"
    run([lipo, "-create", *(str(item) for item in slices), "-output", str(universal)])
    architectures = set(run([lipo, "-archs", str(universal)]).split())
    if not {"arm64", "arm64e"}.issubset(architectures):
        raise RuntimeError(f"Universal binary is missing an expected architecture: {architectures}")
    run([ldid, "-S", str(universal)])
    return universal


def package_scheme(scheme: str, dylib: Path, dpkg_deb: str) -> Path:
    scheme_info = SCHEMES[scheme]
    stage = BUILD / f"package-{scheme}"
    if stage.exists():
        shutil.rmtree(stage)

    dynamic_libraries = stage / scheme_info["library_root"] / "MobileSubstrate" / "DynamicLibraries"
    dynamic_libraries.mkdir(parents=True, exist_ok=True)
    shutil.copy2(dylib, dynamic_libraries / f"{TWEAK}.dylib")
    (dynamic_libraries / f"{TWEAK}.dylib").chmod(0o755)
    shutil.copy2(FILTER, dynamic_libraries / f"{TWEAK}.plist")

    control_dir = stage / "DEBIAN"
    control_dir.mkdir(parents=True, exist_ok=True)
    lines = [line for line in CONTROL.read_text(encoding="utf-8").splitlines() if not line.lower().startswith("architecture:")]
    lines.append(f"Architecture: {scheme_info['package_arch']}")
    (control_dir / "control").write_text("\n".join(lines) + "\n", encoding="utf-8")

    package_dir = PACKAGES
    package_dir.mkdir(parents=True, exist_ok=True)
    package = package_dir / f"com.xiaohuoche1.wxliquidglass_0.1.0_{scheme_info['package_arch']}.deb"
    run([dpkg_deb, "--root-owner-group", "-Zgzip", "-z9", "-b", str(stage), str(package)])
    architecture = run([dpkg_deb, "--field", str(package), "Architecture:"]).strip()
    if architecture != scheme_info["package_arch"]:
        raise RuntimeError(f"Wrong package architecture for {scheme}: {architecture}")
    listing = run([dpkg_deb, "--contents", str(package)])
    expected_path = f"{scheme_info['library_root']}/MobileSubstrate/DynamicLibraries"
    if expected_path not in listing:
        raise RuntimeError(f"Unexpected install path in {scheme} package")
    return package


def main() -> None:
    if not SOURCE.is_file() or not FILTER.is_file() or not CONTROL.is_file():
        raise FileNotFoundError("Project source, injection filter, or DEB control file is missing")

    sdk_version = run(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"])
    sdk_major = int(sdk_version.split(".", 1)[0])
    if sdk_major < 27:
        raise RuntimeError(f"An iOS 27 SDK is required; Xcode provides iOS {sdk_version}")
    sdk = Path(run(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"]))
    clang = run(["xcrun", "--sdk", "iphoneos", "--find", "clang"])
    lipo = run(["xcrun", "--sdk", "iphoneos", "--find", "lipo"])
    ldid = shutil.which("ldid")
    dpkg_deb = shutil.which("dpkg-deb")
    if not ldid or not dpkg_deb:
        raise RuntimeError("Install ldid and dpkg before building (for example: brew install ldid dpkg)")

    if BUILD.exists():
        shutil.rmtree(BUILD)
    if PACKAGES.exists():
        shutil.rmtree(PACKAGES)

    for scheme in SCHEMES:
        binary = build_binary(scheme, sdk, clang, lipo, ldid)
        package = package_scheme(scheme, binary, dpkg_deb)
        print(f"Built {scheme}: {package}")


if __name__ == "__main__":
    main()
