#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""verify_theos.py —— Theos 双方案产物门禁。

用法: python3 tools/verify_theos.py <scheme> <arch> <prefix> <version>

  scheme : rootless | roothide
  arch   : iphoneos-arm64 | iphoneos-arm64e
  prefix : var/jb 或 none（roothide 无前缀）

校验点：
  * 包文件名、control 里的 Package / Architecture / Version
  * 载荷顶层路径是否带 /var/jb 前缀（rootless 有、roothide 没有）
  * .app 存在、Info.plist 版本正确、主二进制是 arm64 Mach-O
  * 二进制含全盘扫描 + 后台续扫的构建标记与 ObjC 符号
  * postinst / prerm 权限 0755
  * 输出 SHA256SUMS-<scheme>.txt

注意: dm.pl 写出的 tar 成员名不带 "./" 前缀，而 GNU tar 常带。
这里统一 normalize 后再比，两种写法都能过。
"""
from __future__ import annotations

import glob
import gzip
import hashlib
import io
import lzma
import plistlib
import sys
import tarfile
from pathlib import Path

MARKER = b"JIBOCLEANER-1.6.0-FULLDISK-BACKGROUND"
CAP = b"CAP:full-disk,background-resume,pause-resume,protected-paths,symlink-follow,orphan-container,zombie-tweak,apt-cache,dup-files,deep-ocean-ui,mem-guard,stream-dup,mascot-ambient,scan-mode,trash-undo,eta,home-button,scan-meta,mascot-busy,result-cache,export-report,auto-publish,plugin-residue,report-inapp,big-file,hash-cache,ellekit-dirs,app-residue,similar-photo,whitelist,clean-history,env-panel,trash-fix,restore-all,apt-skeleton,bundle-scan,filza-jump,vortex-icon,rename-qingdaofu,risk-precheck,trash-label,kind-ratio,incremental-scan,whats-new,ring-mascot,clean-particles,title-gap,idle-scroll,app-group-view,shared-split,tab-tap,per-app-picked,trash-index-guard,trash-rebuild,wechat-lock,cache-root-expand,single-sheet-route,trash-push-nav,trash-lazy-load,trash-overwrite"
SYMBOLS = [b"beginBackgroundTask", b"endBackgroundTask", b"ForegroundNotification", b"BackgroundNotification"]
FORBIDDEN = [b"shouldDescend", b"isSafePackagePath", b"canonicalMobilePath"]
APP = "Applications/JiboCleaner.app/"


def fail(msg: str) -> None:
    print("FAIL: " + msg)
    raise SystemExit(1)


def norm(name: str) -> str:
    """把 ./var/jb/... 与 var/jb/... 统一成同一种形式。"""
    n = name.replace("\\", "/")
    while n.startswith("./"):
        n = n[2:]
    return n.lstrip("/")


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def read_ar(blob: bytes) -> dict:
    if blob[:8] != b"!<arch>\n":
        fail("不是 ar 归档")
    p, out = 8, {}
    while p + 60 <= len(blob):
        h = blob[p:p + 60]
        name = h[:16].decode("ascii", "replace").strip().rstrip("/")
        try:
            size = int(h[48:58].decode("ascii").strip())
        except ValueError:
            fail("ar 头尺寸字段异常")
        out[name] = blob[p + 60:p + 60 + size]
        p += 60 + size + (size & 1)
    return out


def decompress_member(blob: bytes, name: str) -> bytes:
    if name.endswith(".xz") or name.endswith(".lzma"):
        return lzma.decompress(blob)
    if name.endswith(".gz"):
        return gzip.decompress(blob)
    return blob


def main() -> None:
    if len(sys.argv) < 5:
        fail("用法: verify_theos.py <scheme> <arch> <prefix> <version>")
    scheme, arch, prefix, version = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
    want_prefix = (prefix or "").strip().strip("/")
    if want_prefix == "none":
        want_prefix = ""

    debs = sorted(glob.glob("packages/*.deb")) or sorted(glob.glob("*.deb"))
    if not debs:
        fail("没找到 .deb 产物")
    deb = Path(debs[-1])
    raw = deb.read_bytes()
    print(f"DEB  {deb.name}  {len(raw)}B")

    # ---------- 文件名与架构 ----------
    if arch not in deb.name:
        fail(f"文件名架构不符: {deb.name} 期望 {arch}")
    print(f"  文件名含架构 {arch}")

    members = read_ar(raw)
    ctl_name = next((n for n in members if n.startswith("control.tar")), None)
    data_name = next((n for n in members if n.startswith("data.tar")), None)
    if not ctl_name or not data_name:
        fail(f"ar 成员缺失: {list(members)}")

    # ---------- control ----------
    with tarfile.open(fileobj=io.BytesIO(decompress_member(members[ctl_name], ctl_name))) as tf:
        ctl = next((m for m in tf.getmembers() if norm(m.name) == "control"), None)
        if ctl is None:
            fail("control.tar 缺 control")
        control = tf.extractfile(ctl).read().decode()
        print("  --- control ---")
        for line in control.strip().splitlines():
            print("  " + line)
        if "Package: com.zaka.jibocleaner" not in control:
            fail("control 的 Package 字段不对")
        if f"Architecture: {arch}" not in control:
            fail(f"control 的 Architecture 不是 {arch}")
        if f"Version: {version}" not in control:
            fail(f"control 的 Version 不是 {version}")
        if scheme == "roothide" and "iphoneos-arm64e" not in control:
            fail("roothide 包架构必须是 iphoneos-arm64e")
        if scheme == "rootless" and "iphoneos-arm64e" in control:
            fail("rootless 包架构不应是 iphoneos-arm64e")
        for s in ("postinst", "prerm"):
            m = next((x for x in tf.getmembers() if norm(x.name) == s), None)
            if m is not None and not (m.mode & 0o111):
                fail(f"{s} 权限不足 0755: {oct(m.mode)}")
    print("  control 字段与维护脚本权限 OK")

    # ---------- data.tar ----------
    with tarfile.open(fileobj=io.BytesIO(decompress_member(members[data_name], data_name))) as tf:
        idx = {}
        for m in tf.getmembers():
            idx[norm(m.name)] = m
        names = list(idx.keys())
        tops = sorted({n.split("/")[0] for n in names if n})
        print(f"  载荷顶层: {tops}")

        if want_prefix:
            app_info = f"{want_prefix}/{APP}Info.plist"
            if app_info not in idx:
                fail(f"rootless 载荷应位于 {want_prefix}/{APP}...")
        else:
            app_info = f"{APP}Info.plist"
            if app_info not in idx:
                fail(f"roothide 载荷应位于 {APP}...（无 /var/jb）")
            if any(n.startswith("var/jb/") for n in names):
                fail("roothide 载荷里不应出现 /var/jb 前缀")
        print(f"  载荷前缀符合 {scheme} 方案")
        app_dir = app_info[: -len("Info.plist")]

        # ---------- Info.plist ----------
        dpl = plistlib.loads(tf.extractfile(idx[app_info]).read())
        if str(dpl.get("CFBundleIdentifier") or "") != "com.zaka.jibocleaner":
            fail(f"BundleID 不符: {dpl.get('CFBundleIdentifier')}")
        got_ver = str(dpl.get("CFBundleShortVersionString") or "")
        if got_ver != version:
            fail(f"Info.plist 版本不符: {got_ver} != {version}")
        minos = str(dpl.get("MinimumOSVersion") or "")
        print(f"  Info.plist version={got_ver} MinimumOSVersion={minos}")

        # ---------- 主二进制 ----------
        exe = dpl.get("CFBundleExecutable")
        if not exe:
            fail("Info.plist 缺 CFBundleExecutable")
        exe_m = idx.get(app_dir + str(exe))
        if exe_m is None:
            fail(f"载荷里找不到主二进制 {app_dir}{exe}")
        bin_data = tf.extractfile(exe_m).read()
        if not bin_data.startswith(b"\xcf\xfa\xed\xfe"):
            fail("主二进制不是 64 位 Mach-O")
        cputype = int.from_bytes(bin_data[4:8], "little")
        subtype = int.from_bytes(bin_data[8:12], "little")
        if cputype != 0x0100000C:
            fail(f"不是 arm64 系列 Mach-O，cputype=0x{cputype:08x}")
        print(f"  Mach-O cputype=arm64 subtype=0x{subtype:08x} size={len(bin_data)}B")

        if MARKER not in bin_data:
            fail("缺少全盘+后台构建标记")
        if CAP not in bin_data:
            fail("缺少能力标记")
        missing = [s.decode() for s in SYMBOLS if s not in bin_data]
        if missing:
            fail(f"缺少后台 API 符号: {missing}")
        bad = [s.decode() for s in FORBIDDEN if s in bin_data]
        if bad:
            fail(f"残留旧白名单实现: {bad}")
        print("  构建标记 / 能力标记 / 后台符号 / 无旧实现 全部通过")

        # ---------- 维护脚本内容 ----------
        for s in ("postinst", "prerm"):
            key = next((k for k in names if k.split("/")[-1] == s and "DEBIAN" in k), None)
            if key:
                body = tf.extractfile(idx[key]).read().decode("utf-8", "replace")
                if "uicache" not in body:
                    print(f"  注意: {s} 里没有 uicache 调用")

    # ---------- 摘要 ----------
    h = sha256_file(deb)
    Path(f"SHA256SUMS-{scheme}.txt").write_text(f"{h}  {deb.name}\n", encoding="utf-8")
    print("")
    print(f"{deb.name}\t{len(raw)}B\tsha256={h}")
    print(f"门禁通过: {scheme} / {arch} / prefix='{want_prefix}'")
    # 供 CI 生成完整清单
    print("APP_BIN_SHA256=" + sha256_bytes(bin_data))


if __name__ == "__main__":
    main()