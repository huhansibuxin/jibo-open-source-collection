#!/usr/bin/env python3
"""不依赖 dpkg-deb，用 Python 手打 .deb（ar + control.tar.gz + data.tar.gz）。

用法：
  python3 tools/mkdeb.py <rootless|roothide> <输出的 .deb 路径>
前提：已完成 make（存在 .theos/_/ 暂存目录）。
"""
import io
import os
import subprocess
import sys
import tarfile
import time

PROJ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PKGNAME = "com.jibo.monitor"
VERSION = "1.0.2"


def find_staging(scheme):
    """定位 Theos 生成的暂存根目录（.theos/_ 或 .theos/_rootless 等）。"""
    cands = [
        os.path.join(PROJ, ".theos", "_"),
        os.path.join(PROJ, ".theos", "_rootless"),
        os.path.join(PROJ, ".theos", "_roothide"),
        os.path.join(PROJ, ".theos", "stage"),
    ]
    for c in cands:
        for sub in ("", os.path.join(c, scheme)):
            p = sub or c
            if os.path.isdir(p) and (os.path.isdir(os.path.join(p, "Applications"))
                                     or os.path.isdir(os.path.join(p, "usr"))):
                return p
    return None


def tar_bytes(root, extra_dirs):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz", format=tarfile.GNU_FORMAT) as t:
        for base in extra_dirs:
            full = os.path.join(root, base.lstrip("./")) if base != "./" else root
            if not os.path.isdir(full):
                continue
            for dirpath, dirnames, filenames in os.walk(full):
                rel = os.path.relpath(dirpath, root)
                if rel != ".":
                    ti = tarfile.TarInfo("./" + rel.replace(os.sep, "/") + "/")
                    ti.mode = 0o755
                    ti.mtime = int(time.time())
                    ti.type = tarfile.DIRTYPE
                    t.addfile(ti)
                for fn in filenames:
                    fp = os.path.join(dirpath, fn)
                    rp = os.path.relpath(fp, root).replace(os.sep, "/")
                    ti = tarfile.TarInfo("./" + rp)
                    st = os.stat(fp)
                    ti.size = st.st_size
                    ti.mtime = int(st.st_mtime)
                    ti.mode = st.st_mode & 0o7777
                    ti.uid = 0
                    ti.gid = 0
                    ti.uname = "root"
                    ti.gname = "root"
                    with open(fp, "rb") as f:
                        t.addfile(ti, f)
    return buf.getvalue()


def ar_member(name, data, mtime=None):
    mtime = int(mtime if mtime is not None else time.time())
    hdr = "%-16s%-12d%-6d%-6d%-8s%-10d" % (name, mtime, 0, 0, "100644", len(data))
    hdr = hdr.encode("ascii")
    assert len(hdr) == 60, len(hdr)
    return hdr + b"`\n" + data + (b"\n" if len(data) % 2 else b"")


def build(scheme, out):
    stage = find_staging(scheme)
    if not stage:
        print("ERROR: 找不到 Theos 暂存目录")
        return 2
    print("staging:", stage)

    rootless = scheme == "rootless"
    # roothide 会被 Theos 自动改写路径为 /var/jb（或 %2Fvar%2Fjb 变体），这里只调整 Depends
    ctrl = os.path.join(stage, "DEBIAN", "control")
    control_text = ""
    if os.path.isfile(ctrl):
        control_text = open(ctrl, encoding="utf-8").read()
    if not control_text.strip():
        control_text = (
            "Package: %s\n"
            "Name: 季伯监控\n"
            "Version: %s\n"
            "Architecture: iphoneos-arm64\n"
            "Description: 逐应用/逐插件查看发热、内存、存储、耗电、流量\n"
            "Maintainer: 季伯\n"
            "Author: 季伯\n"
            "Section: Applications\n"
            "Depends: firmware (>= 15.0)\n" % (PKGNAME, VERSION)
        )
    if rootless and "/var/jb" not in control_text:
        # rootless 包不需要额外字段，Theos 已注入
        pass

    # 组装 control.tar.gz
    cbuf = io.BytesIO()
    with tarfile.open(fileobj=cbuf, mode="w:gz", format=tarfile.GNU_FORMAT) as t:
        for fn in os.listdir(os.path.join(stage, "DEBIAN")) if os.path.isdir(os.path.join(stage, "DEBIAN")) else []:
            fp = os.path.join(stage, "DEBIAN", fn)
            if not os.path.isfile(fp):
                continue
            data = open(fp, "rb").read()
            ti = tarfile.TarInfo("./" + fn)
            ti.size = len(data)
            ti.mode = 0o755 if fn in ("postinst", "prerm", "postrm", "preinst") else 0o644
            ti.mtime = int(time.time())
            ti.uid = ti.gid = 0
            ti.uname = ti.gname = "root"
            t.addfile(ti, io.BytesIO(data))
        if not os.path.isdir(os.path.join(stage, "DEBIAN")):
            data = control_text.encode("utf-8")
            ti = tarfile.TarInfo("./control")
            ti.size = len(data)
            ti.mode = 0o644
            ti.mtime = int(time.time())
            ti.uid = ti.gid = 0
            ti.uname = ti.gname = "root"
            t.addfile(ti, io.BytesIO(data))
    control_tar = cbuf.getvalue()

    data_tar = tar_bytes(stage, ["Applications", "usr", "Library", var_jb()])
    if len(data_tar) < 200:
        print("ERROR: data.tar 为空")
        return 3

    deb = b"!<arch>\n"
    deb += ar_member("debian-binary", b"2.0\n")
    deb += ar_member("control.tar.gz", control_tar)
    deb += ar_member("data.tar.gz", data_tar)
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    with open(out, "wb") as f:
        f.write(deb)
    print("wrote", out, len(deb), "bytes")
    return 0


def var_jb():
    return "var/jb" if os.path.isdir(os.path.join(PROJ, ".theos", "_", "var", "jb")) else "none"


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("usage: mkdeb.py <rootless|roothide> <out.deb>")
        sys.exit(1)
    sys.exit(build(sys.argv[1], sys.argv[2]))