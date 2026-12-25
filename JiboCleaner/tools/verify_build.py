#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""verify_build.py —— JiboCleaner 产物门禁。

用法: python3 tools/verify_build.py <version>

Release 构建会 strip Swift 内部符号，私有方法名不保证留在二进制里，
所以只校验两类稳定存在的东西：
  1) 字符串字面量（构建标记 / 能力标记 / 根目录）
  2) UIKit 后台 API 的导出符号（ObjC 常量名与选择器名）

校验 IPA / TIPA / rootless DEB 三件套；任何一项不符 -> 退出码 1。
"""
from __future__ import annotations

import hashlib
import io
import lzma
import plistlib
import sys
import tarfile
import zipfile
from pathlib import Path

BUILD_MARKER = b"JIBOCLEANER-1.6.0-FULLDISK-BACKGROUND"
CAP_MARKER = b"CAP:full-disk,background-resume,pause-resume,protected-paths,symlink-follow,orphan-container,zombie-tweak,apt-cache,dup-files,deep-ocean-ui,mem-guard,stream-dup,mascot-ambient,scan-mode,trash-undo,eta,home-button,scan-meta,mascot-busy,result-cache,export-report,auto-publish,plugin-residue,report-inapp,big-file,hash-cache,ellekit-dirs,app-residue,similar-photo,whitelist,clean-history,env-panel,trash-fix,restore-all,apt-skeleton,bundle-scan,filza-jump,vortex-icon,rename-qingdaofu,risk-precheck,trash-label,kind-ratio,incremental-scan,whats-new,ring-mascot,clean-particles,title-gap,idle-scroll,app-group-view,shared-split,tab-tap,per-app-picked,trash-index-guard,trash-rebuild,wechat-lock,cache-root-expand,single-sheet-route,trash-push-nav,trash-lazy-load,trash-overwrite"

# 字符串字面量：全盘根 + 关键路径
REQUIRED_STRINGS = [
    BUILD_MARKER,
    CAP_MARKER,
    b"/private/var/mobile",
    b"/var/jb",
    b"/var/minis/shared",
    b"/Applications",
]

# UIKit 后台 API 符号。Swift 的 UIApplication.willEnterForegroundNotification
# 在二进制里落地成 ObjC 常量 UIApplicationWillEnterForegroundNotification，
# 因此用不区分写法的关键片段做断言。
REQUIRED_SYMBOLS = [
    b"beginBackgroundTask",
    b"endBackgroundTask",
    b"ForegroundNotification",
    b"BackgroundNotification",
]

# 旧白名单实现痕迹（类名与路径白名单函数）
FORBIDDEN = [
    b"shouldDescend",
    b"isSafePackagePath",
    b"canonicalMobilePath",
]

EXPECTED_AR = {"debian-binary", "control.tar.xz", "data.tar.xz"}


def fail(msg: str) -> None:
    print("FAIL: " + msg)
    raise SystemExit(1)


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def sha256_from_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_ar(blob: bytes) -> dict:
    if blob[:8] != b"!<arch>\n":
        fail("不是 ar 归档")
    p = 8
    out = {}
    while p + 60 <= len(blob):
        header = blob[p:p + 60]
        name = header[:16].decode("ascii", "replace").strip().rstrip("/")
        try:
            size = int(header[48:58].decode("ascii").strip())
        except ValueError:
            fail("ar 头部尺寸字段异常")
        out[name] = blob[p + 60:p + 60 + size]
        p += 60 + size + (size & 1)
    return out


def main() -> None:
    version = sys.argv[1] if len(sys.argv) > 1 else "1.6.0"
    ipa = Path(f"JiboCleaner_{version}.ipa")
    tipa = Path(f"JiboCleaner_{version}.tipa")
    deb = Path(f"JiboCleaner_{version}_rootless.deb")

    for p in (ipa, tipa, deb):
        if not p.is_file():
            fail(f"缺产物 {p}")

    # ---------- IPA ----------
    with zipfile.ZipFile(ipa) as z:
        names = z.namelist()
        base = "Payload/JiboCleaner.app/"
        if base + "Info.plist" not in names:
            fail("IPA 缺 Info.plist")
        pl = plistlib.loads(z.read(base + "Info.plist"))
        if pl.get("CFBundleIdentifier") != "com.zaka.jibocleaner":
            fail(f"BundleID 不符: {pl.get('CFBundleIdentifier')}")
        got = str(pl.get("CFBundleShortVersionString") or "")
        if got != version:
            fail(f"版本号不符: plist={got} expect={version}")
        exe = pl.get("CFBundleExecutable")
        if not exe:
            fail("Info.plist 缺 CFBundleExecutable")
        binary = z.read(base + exe)
        if not any(n.endswith(".png") for n in names):
            fail("IPA 内无图标 PNG")
        if base + "_CodeSignature/CodeResources" not in names:
            fail("IPA 未签名（缺 CodeResources）")
    print(f"IPA  OK  version={got} members={len(names)} binary={len(binary)}B")

    # ---------- 字符串字面量 ----------
    missing = [n.decode() for n in REQUIRED_STRINGS if n not in binary]
    if missing:
        fail(f"二进制缺少字符串标记: {missing}")
    print(f"  OK {len(REQUIRED_STRINGS)} 项字符串标记齐备")

    # ---------- 后台 API 符号 ----------
    missing = [n.decode() for n in REQUIRED_SYMBOLS if n not in binary]
    if missing:
        fail(f"二进制缺少后台 API 符号: {missing}")
    print(f"  OK {len(REQUIRED_SYMBOLS)} 项后台 API 符号齐备")

    bad = [n.decode() for n in FORBIDDEN if n in binary]
    if bad:
        fail(f"二进制残留旧白名单实现: {bad}")
    print("  OK 无旧白名单实现残留")

    # ---------- TIPA ----------
    if sha256(tipa) != sha256(ipa):
        fail("TIPA 与 IPA 不一致（两者必须逐字节相同）")
    print("TIPA OK  与 IPA 逐字节一致")

    # ---------- DEB ----------
    raw = deb.read_bytes()
    members = read_ar(raw)
    if set(members) != EXPECTED_AR:
        fail(f"DEB 成员不符: {set(members)}")
    if members["debian-binary"] != b"2.0\n":
        fail("debian-binary 内容异常")

    with tarfile.open(fileobj=io.BytesIO(lzma.decompress(members["control.tar.xz"]))) as tf:
        ctl = next((m for m in tf.getmembers() if m.name.lstrip("./") == "control"), None)
        if ctl is None:
            fail("control.tar 缺 control")
        control = tf.extractfile(ctl).read().decode()
        if "Architecture: iphoneos-arm64" not in control:
            fail("control 缺 Architecture: iphoneos-arm64")
        if f"Version: {version}\n" not in control:
            fail("control 版本号不符")
        for script in ("postinst", "prerm"):
            m = next((x for x in tf.getmembers() if x.name.lstrip("./") == script), None)
            if m is None:
                fail(f"control.tar 缺 {script}")
            if not (m.mode & 0o111):
                fail(f"{script} 权限不足 0755: {oct(m.mode)}")
    print("DEB  OK  control 字段与维护脚本权限")

    with tarfile.open(fileobj=io.BytesIO(lzma.decompress(members["data.tar.xz"]))) as tf:
        tnames = tf.getnames()
        appdir = "./var/jb/Applications/JiboCleaner.app/"
        for need in (appdir + "Info.plist", appdir + "JiboCleaner"):
            if need not in tnames:
                fail(f"DEB 载荷缺 {need}")
        dpl = plistlib.loads(tf.extractfile(appdir + "Info.plist").read())
        if str(dpl.get("CFBundleShortVersionString") or "") != version:
            fail("DEB 内 Info.plist 版本号不符")
        dbinary = tf.extractfile(appdir + "JiboCleaner").read()
        if BUILD_MARKER not in dbinary:
            fail("DEB 内二进制不是全盘+后台版本")
        if CAP_MARKER not in dbinary:
            fail("DEB 内二进制缺能力标记")
        if b"beginBackgroundTask" not in dbinary:
            fail("DEB 内二进制缺后台执行调用")
        if sha256_from_bytes(dbinary) != sha256_from_bytes(binary):
            print("  注意: DEB 内二进制与 IPA 内字节不同（重签名会改写，属正常）")
    print(f"DEB  载荷版本 {dpl.get('CFBundleShortVersionString')} arch=iphoneos-arm64")

    # ---------- 摘要 ----------
    print("")
    print("===== 产物摘要 =====")
    lines = []
    for p in (ipa, tipa, deb):
        h = sha256(p)
        size = p.stat().st_size
        print(f"{p.name}\t{size}B\tsha256={h}")
        lines.append(f"{h}  {p.name}")
    Path("SHA256SUMS.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("")
    print("门禁全部通过")


if __name__ == "__main__":
    main()