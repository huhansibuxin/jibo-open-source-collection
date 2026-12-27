#!/usr/bin/env python3
"""Minimal dpkg-deb replacement for CI (no Homebrew Intel bottles needed).

Subcommands:
  x <deb> <dir>            extract data archive into <dir>
  e <deb> <dir>            extract control archive into <dir>
  I <deb>                  print control fields (dpkg-deb -I style)
  f <deb> <field> [...]    print field values, one per line
  b <dir> <deb>            build gzip-compressed deb from <dir> (DEBIAN/control required)

Supports reading control.tar / data.tar compressed with gzip, xz, lzma, bzip2 or none.
"""
import bz2
import gzip
import io
import lzma
import os
import stat
import sys
import tarfile
import time

AR_MAGIC = b"!<arch>\n"


def _decode_archive(name, data):
    if name.endswith(".gz"):
        return gzip.decompress(data)
    if name.endswith(".xz"):
        return lzma.decompress(data, format=lzma.FORMAT_XZ)
    if name.endswith(".lzma"):
        return lzma.decompress(data, format=lzma.FORMAT_ALONE)
    if name.endswith(".bz2"):
        return bz2.decompress(data)
    return data


def read_ar(path):
    with open(path, "rb") as f:
        raw = f.read()
    if not raw.startswith(AR_MAGIC):
        raise SystemExit("not an ar/deb archive: %s" % path)
    pos = len(AR_MAGIC)
    members = []
    while pos + 60 <= len(raw):
        hdr = raw[pos:pos + 60]
        if hdr[58:60] != b"`\n":
            raise SystemExit("bad ar header at offset %d" % pos)
        name = hdr[0:16].decode("ascii", "replace").rstrip()
        if name.endswith("/"):
            name = name[:-1]
        size = int(hdr[48:58].decode("ascii").strip())
        pos += 60
        data = raw[pos:pos + size]
        members.append((name, data))
        pos += size + (size & 1)
    return members


def extract_member(members, prefix, outdir):
    for name, data in members:
        if name.startswith(prefix + ".tar"):
            tar_bytes = _decode_archive(name, data)
            outdir = os.path.abspath(outdir)
            os.makedirs(outdir, exist_ok=True)
            with tarfile.open(fileobj=io.BytesIO(tar_bytes), mode="r:") as tf:
                for m in tf.getmembers():
                    rel = m.name.lstrip("./")
                    if m.name in (".", "./", ""):
                        continue
                    if rel.startswith("/") or ".." in rel.split("/"):
                        raise SystemExit("unsafe tar path: %s" % m.name)
                    target = os.path.join(outdir, rel)
                    if m.isdir():
                        os.makedirs(target, exist_ok=True)
                        os.chmod(target, stat.S_IMODE(m.mode) or 0o755)
                    elif m.isfile():
                        os.makedirs(os.path.dirname(target), exist_ok=True)
                        src = tf.extractfile(m)
                        with open(target, "wb") as out:
                            out.write(src.read())
                        os.chmod(target, stat.S_IMODE(m.mode) or 0o644)
                    elif m.issym():
                        os.makedirs(os.path.dirname(target), exist_ok=True)
                        if os.path.lexists(target):
                            os.unlink(target)
                        os.symlink(m.linkname, target)
                    elif m.islnk():
                        os.makedirs(os.path.dirname(target), exist_ok=True)
                        src = os.path.join(outdir, m.linkname.lstrip("./"))
                        if os.path.lexists(target):
                            os.unlink(target)
                        os.link(src, target)
            return name
    raise SystemExit("archive %s.tar* not found in deb" % prefix)


def read_control_text(path):
    txt = ""
    for name, data in read_ar(path):
        if name.startswith("control.tar"):
            tar_bytes = _decode_archive(name, data)
            with tarfile.open(fileobj=io.BytesIO(tar_bytes), mode="r:") as tf:
                for m in tf.getmembers():
                    if m.name.lstrip("./") == "control":
                        txt = tf.extractfile(m).read().decode("utf-8", "replace")
    if not txt:
        raise SystemExit("control file not found in %s" % path)
    return txt


def parse_control_fields(txt):
    fields = []
    key = None
    for line in txt.splitlines():
        if line[:1] in (" ", "\t") and key:
            fields[-1][1] += "\n" + line
            continue
        if ":" in line:
            key, val = line.split(":", 1)
            key = key.strip()
            fields.append([key, val.strip()])
        else:
            key = None
    return fields


def _tar_bytes(root, include_debian):
    buf = io.BytesIO()
    now = int(time.time())
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.GNU_FORMAT) as tf:
        def add(path, arcname):
            st = os.lstat(path)
            ti = tarfile.TarInfo(arcname)
            ti.uid = 0
            ti.gid = 0
            ti.uname = "root"
            ti.gname = "root"
            ti.mtime = int(st.st_mtime) if st.st_mtime else now
            if stat.S_ISDIR(st.st_mode):
                ti.type = tarfile.DIRTYPE
                ti.mode = stat.S_IMODE(st.st_mode) or 0o755
                tf.addfile(ti)
                for entry in sorted(os.listdir(path)):
                    add(os.path.join(path, entry), arcname.rstrip("/") + "/" + entry)
            elif stat.S_ISLNK(st.st_mode):
                ti.type = tarfile.SYMTYPE
                ti.linkname = os.readlink(path)
                ti.mode = 0o777
                tf.addfile(ti)
            elif stat.S_ISREG(st.st_mode):
                ti.type = tarfile.REGTYPE
                ti.mode = stat.S_IMODE(st.st_mode) or 0o644
                ti.size = st.st_size
                with open(path, "rb") as f:
                    tf.addfile(ti, f)
        debian_dir = os.path.join(root, "DEBIAN")
        if include_debian:
            add(debian_dir, "./")
        else:
            for entry in sorted(os.listdir(root)):
                if entry == "DEBIAN":
                    continue
                add(os.path.join(root, entry), "./" + entry)
    return buf.getvalue()


def _ar_member(out, name, data):
    hdr = "%-16s%-12s%-6s%-6s%-8s%-10s`\n" % (
        name + "/", int(time.time()), 0, 0, "100644", len(data)
    )
    out.write(hdr.encode("ascii"))
    out.write(data)
    if len(data) & 1:
        out.write(b"\n")


def build(root, outpath):
    control = os.path.join(root, "DEBIAN", "control")
    if not os.path.isfile(control):
        raise SystemExit("missing %s" % control)
    control_tar = gzip.compress(_tar_bytes(root, True), compresslevel=9, mtime=0)
    data_tar = gzip.compress(_tar_bytes(root, False), compresslevel=9, mtime=0)
    os.makedirs(os.path.dirname(os.path.abspath(outpath)), exist_ok=True)
    with open(outpath, "wb") as out:
        out.write(AR_MAGIC)
        _ar_member(out, "debian-binary", b"2.0\n")
        _ar_member(out, "control.tar.gz", control_tar)
        _ar_member(out, "data.tar.gz", data_tar)


def main(argv):
    if len(argv) < 3:
        raise SystemExit(__doc__)
    cmd = argv[1]
    if cmd == "x":
        extract_member(read_ar(argv[2]), "data", argv[3])
    elif cmd == "e":
        extract_member(read_ar(argv[2]), "control", argv[3])
    elif cmd == "I":
        sys.stdout.write(read_control_text(argv[2]))
    elif cmd == "f":
        txt = read_control_text(argv[2])
        fields = parse_control_fields(txt)
        for want in argv[3:]:
            found = [v for k, v in fields if k.lower() == want.lower()]
            if found:
                print(found[0])
    elif cmd == "b":
        build(argv[2], argv[3])
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
