#!/usr/bin/env python3
"""重写 .deb 内的 control.tar.gz（用 layout/DEBIAN/control 的正式版），保留 data.tar 不动。

用法: python3 tools/fix_deb_control.py <in.deb> <out.deb> [arch]

关键：Architecture 必须按打包 scheme 强制注入。
  rootless  → iphoneos-arm64
  roothide  → iphoneos-arm64e
Sileo 靠这个字段判断包是否适配当前越狱环境；缺失或写错会直接拒绝安装并提示
「此插件包尚未适配 roothide」。模板里没有该行时也必须补上，不能静默丢掉。
"""
import io
import os
import sys
import tarfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read_ar(path):
    data = open(path, "rb").read()
    if data[:8] != b"!<arch>\n":
        raise SystemExit("BAD MAGIC: 不是 ar 归档")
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
    hdr = hdr.encode("ascii")
    pad = b"\n" if len(data) % 2 else b""
    return hdr + b"`\n" + data + pad


def _set_field(lines, key, value):
    """替换 key 行；不存在则追加（保证一定存在且只有一行）。"""
    out, done = [], False
    for ln in lines:
        if ln.startswith(key + ":"):
            if not done:
                out.append("%s: %s" % (key, value))
                done = True
        else:
            out.append(ln)
    if not done:
        out.append("%s: %s" % (key, value))
    return out


def build_control(arch=None):
    text = open(os.path.join(ROOT, "layout", "DEBIAN", "control"), encoding="utf-8").read()
    lines = [l for l in text.replace("\r", "").rstrip("\n").split("\n") if l.strip()]

    # Architecture 必须存在且与 scheme 一致
    arch = arch or "iphoneos-arm64"
    lines = _set_field(lines, "Architecture", arch)

    # 应用体积（dpkg/前端会展示，Installed-Size 单位 KB）
    try:
        total = 0
        for rel in ("layout/Applications/JiboMonitor.app", "layout/usr/bin/jibo-jmctl"):
            p = os.path.join(ROOT, rel)
            if os.path.isdir(p):
                for r, _, fs in os.walk(p):
                    for f in fs:
                        fp = os.path.join(r, f)
                        if os.path.isfile(fp) and not os.path.islink(fp):
                            total += os.path.getsize(fp)
            elif os.path.isfile(p):
                total += os.path.getsize(p)
        if total > 0:
            lines = _set_field(lines, "Installed-Size", str(max(1, total // 1024)))
    except Exception:
        pass

    text = "\n".join(lines) + "\n"

    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz", format=tarfile.GNU_FORMAT) as t:
        raw = text.encode("utf-8")
        ti = tarfile.TarInfo("./control")
        ti.size = len(raw)
        ti.mode = 0o644
        ti.mtime = int(time.time())
        ti.uid = ti.gid = 0
        ti.uname = ti.gname = "root"
        t.addfile(ti, io.BytesIO(raw))

        # 维护脚本必须一起进 control.tar，权限必须 0755
        # （dpkg 要求 0555–0775；0644 会让 internal-package 直接报错）
        debian_dir = os.path.join(ROOT, "layout", "DEBIAN")
        scripts = []
        if os.path.isdir(debian_dir):
            for fn in sorted(os.listdir(debian_dir)):
                if fn in ("preinst", "postinst", "prerm", "postrm", "extrainst_"):
                    p = os.path.join(debian_dir, fn)
                    if not os.path.isfile(p):
                        continue
                    sraw = open(p, "rb").read()
                    sti = tarfile.TarInfo("./" + fn)
                    sti.size = len(sraw)
                    sti.mode = 0o755
                    sti.mtime = int(time.time())
                    sti.uid = sti.gid = 0
                    sti.uname = sti.gname = "root"
                    t.addfile(sti, io.BytesIO(sraw))
                    scripts.append(fn)
    return buf.getvalue(), text, scripts


def main(inp, outp, arch=None):
    members = read_ar(inp)
    print("in members:", [m[0] for m in members])
    control, text, scripts = build_control(arch)
    print("维护脚本:", scripts if scripts else "（无）")
    keep = [[n, b] for n, b in members
            if not n.startswith("control.tar") and not n.startswith("debian-binary")]
    if not any(n.startswith("data.tar") for n, _ in keep):
        raise SystemExit("缺少 data.tar")

    out = b"!<arch>\n"
    out += ar_member("debian-binary", b"2.0\n")
    out += ar_member("control.tar.gz", control)
    for n, b in keep:
        out += ar_member(n, b)
    with open(outp, "wb") as f:
        f.write(out)
    print("wrote", outp, len(out), "bytes")
    print("---- control ----")
    print(text.strip())

    if "Architecture:" not in text:
        raise SystemExit("!! control 缺少 Architecture 字段")
    for ln in text.split("\n"):
        if ln.startswith("Architecture:"):
            print("Architecture 自检:", ln)
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 3:
        raise SystemExit("usage: fix_deb_control.py <in.deb> <out.deb> [arch]")
    sys.exit(main(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else None))