#!/usr/bin/env python3
"""向 .deb 的 data.tar 里补齐 JiboMonitor.app/Info.plist（Theos 在 macOS 上会漏掉这一步）。"""
import gzip
import io
import lzma
import os
import sys
import tarfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read_ar(path):
    data = open(path, "rb").read()
    if data[:8] != b"!<arch>\n":
        raise SystemExit("BAD MAGIC")
    i = 8
    members = []
    while i + 60 <= len(data):
        hdr = data[i:i + 60]
        name = hdr[0:16].decode("ascii", "replace").strip().rstrip("/")
        size = int(hdr[48:58].decode("ascii").strip())
        members.append([name, data[i + 60:i + 60 + size]])
        i += 60 + size + (size % 2)
    return members


def ar_member(name, data):
    hdr = "%-16s%-12d%-6d%-6d%-8s%-10d" % (name, int(time.time()), 0, 0, "100644", len(data))
    pad = b"\n" if len(data) % 2 else b""
    return hdr.encode("ascii") + b"`\n" + data + pad


def decompress(blob, name):
    # 按扩展名判定：is_tarfile 会把 lzma 原始流误判为 plain
    if name.endswith(".lzma"):
        return lzma.decompress(blob, format=lzma.FORMAT_ALONE), "lzma"
    if name.endswith(".xz"):
        return lzma.decompress(blob, format=lzma.FORMAT_XZ), "xz"
    if name.endswith(".gz"):
        return gzip.decompress(blob), "gzip"
    return blob, "plain"


def compress(raw, kind):
    if kind == "lzma":
        return lzma.compress(raw, format=lzma.FORMAT_ALONE)
    if kind == "xz":
        return lzma.compress(raw, format=lzma.FORMAT_XZ)
    if kind == "gzip":
        return gzip.compress(raw, 9)
    return raw


def main(inp, outp, plist_path=None):
    plist_path = plist_path or os.path.join(ROOT, "JiboMonitor", "Info.plist")
    plist = open(plist_path, "rb").read()
    print("Info.plist:", plist_path, len(plist), "bytes")

    members = read_ar(inp)
    out_members = []
    added = []
    for name, blob in members:
        if not name.startswith("data.tar"):
            out_members.append([name, blob])
            continue
        raw, kind = decompress(blob, name)
        print("data.tar:", kind, len(raw), "bytes")
        src = tarfile.open(fileobj=io.BytesIO(raw), mode="r:")
        items = list(src.getmembers())
        app_dirs = {m.name.rstrip("/") for m in items if m.name.rstrip("/").endswith("JiboMonitor.app")}
        has_plist = any(m.name.endswith("JiboMonitor.app/Info.plist") for m in items)

        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode="w", format=tarfile.GNU_FORMAT) as dst:
            for m in items:
                dst.addfile(m, src.extractfile(m) if m.isfile() else None)
            if app_dirs and not has_plist:
                for appdir in sorted(app_dirs):
                    ti = tarfile.TarInfo(appdir + "/Info.plist")
                    ti.size = len(plist)
                    ti.mode = 0o644
                    ti.mtime = int(time.time())
                    ti.uid = ti.gid = 0
                    ti.uname = ti.gname = "root"
                    dst.addfile(ti, io.BytesIO(plist))
                    added.append(appdir + "/Info.plist")
        src.close()
        out_members.append([name, compress(buf.getvalue(), kind)])

    print("补入:", added if added else "（已存在，跳过）")
    out = b"!<arch>\n"
    for n, b in out_members:
        out += ar_member(n, b)
    with open(outp, "wb") as f:
        f.write(out)
    print("wrote", outp, len(out), "bytes")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        raise SystemExit("usage: inject_plist.py <in.deb> <out.deb> [plist]")
    main(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else None)