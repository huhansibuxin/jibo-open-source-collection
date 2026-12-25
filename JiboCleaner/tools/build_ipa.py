#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""build_ipa.py —— 把 .app 打成 .ipa（TrollStore 用）
用法: python3 build_ipa.py <App路径> <输出路径>
"""
import os, sys, zipfile, plistlib, hashlib


def main():
    if len(sys.argv) < 3:
        print("用法: build_ipa.py <JiboCleaner.app> <out.ipa>")
        return 1
    app = sys.argv[1].rstrip("/")
    out = sys.argv[2]
    if not os.path.isdir(app):
        print("找不到 app: " + app)
        return 1

    ip = os.path.join(app, "Info.plist")
    if not os.path.exists(ip):
        print("缺 Info.plist")
        return 1
    with open(ip, "rb") as f:
        pl = plistlib.load(f)
    exe = pl.get("CFBundleExecutable")
    bid = pl.get("CFBundleIdentifier")
    ver = pl.get("CFBundleShortVersionString")
    print("App: %s v%s exe=%s" % (bid, ver, exe))

    if not os.path.exists(os.path.join(app, exe)):
        print("缺可执行文件 " + str(exe))
        return 1

    if os.path.exists(out):
        os.remove(out)

    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for dp, _, fns in os.walk(app):
            for f in fns:
                full = os.path.join(dp, f)
                rel = os.path.relpath(full, os.path.dirname(app))
                arc = "Payload/" + rel.replace(os.sep, "/")
                zi = zipfile.ZipInfo(arc)
                zi.external_attr = (os.stat(full).st_mode & 0xFFFF) << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(full, "rb") as fh:
                    z.writestr(zi, fh.read())

    size = os.path.getsize(out)
    h = hashlib.sha256()
    with open(out, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    print("输出 %s  %d B" % (out, size))
    print("SHA256 " + h.hexdigest())
    return 0


if __name__ == "__main__":
    sys.exit(main())