#!/usr/bin/env python3
"""校验手打的 .deb 结构：ar 成员、control、维护脚本、Architecture、data 内容。"""
import io
import lzma
import sys
import tarfile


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
        members.append((name, data[i + 60:i + 60 + size]))
        i += 60 + size + (size % 2)
    return members, len(data)


def open_tar(blob):
    if tarfile.is_tarfile(io.BytesIO(blob)):
        return tarfile.open(fileobj=io.BytesIO(blob), mode="r:*")
    return tarfile.open(fileobj=io.BytesIO(lzma.decompress(blob)), mode="r:")


def main(path):
    members, total = read_ar(path)
    print("size:", total, "bytes")
    print("members:", [(n, len(b)) for n, b in members])

    ok = True
    control = data_tar = None
    for n, b in members:
        if n.startswith("control.tar"):
            control = b
        elif n.startswith("data.tar"):
            data_tar = b
    if control is None or data_tar is None:
        print("MISSING: control.tar 或 data.tar")
        return 1

    try:
        t = open_tar(control)
        names = t.getnames()
        print("control files:", names)
        ctrl = [n for n in names if n.endswith("control")]
        ctrl_text = t.extractfile(ctrl[0]).read().decode("utf-8", "replace")
        print("---- control ----")
        print(ctrl_text.strip())
        print("-----------------")

        # 维护脚本必须存在且可执行；否则 setuid 助手权限不会被设置
        need = [n for n in names if n.rstrip("/").lstrip("./") in
                ("postinst", "preinst", "prerm", "postrm")]
        problems = []
        if not need:
            problems.append("缺少 postinst（setuid 权限与 uicache 都不会执行）")
        for n in need:
            m = t.getmember(n)
            script = n.rstrip("/").lstrip("./")
            if script == "postinst":
                if m.mode & 0o111 == 0:
                    problems.append("postinst 权限 %o 不可执行" % m.mode)
                if m.size == 0:
                    problems.append("postinst 内容为空")

        # Architecture 必须存在且合法，否则 Sileo 会拒绝安装
        arch_line = [l for l in ctrl_text.split("\n") if l.startswith("Architecture:")]
        if not arch_line:
            problems.append("control 缺少 Architecture 字段（Sileo 会报未适配 roothide）")
        else:
            val = arch_line[0].split(":", 1)[1].strip()
            if val not in ("iphoneos-arm64", "iphoneos-arm64e", "iphoneos-arm"):
                problems.append("Architecture 值异常: %r" % val)
            print("Architecture:", val)

        if problems:
            for p in problems:
                print("  FAIL:", p)
            ok = False
        else:
            print("control 校验通过：", [n.rstrip('/').lstrip('./') for n in need],
                  "权限", ["%o" % t.getmember(n).mode for n in need])
        t.close()
    except Exception as e:
        print("control 解析异常:", e)
        ok = False

    try:
        t = open_tar(data_tar)
        names = t.getnames()
        print("data entries:", len(names))
        hits = [n for n in names if n.endswith("JiboMonitor")
                or n.endswith("jibo-jmctl") or n.endswith("Info.plist")
                or "AppIcon60" in n]
        for h in hits:
            print("  KEY:", h)
        if not hits:
            print("WARN: 未匹配到关键文件（可能路径前缀不同）")
            for n in names[:15]:
                print("   ", n)
            ok = False
        t.close()
    except Exception as e:
        print("data 解析异常:", e)
        ok = False

    if ok:
        print("OK")
    else:
        print("校验失败")
    return 0 if ok else 1


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit("usage: verify_deb.py <file.deb>")
    sys.exit(main(sys.argv[1]))