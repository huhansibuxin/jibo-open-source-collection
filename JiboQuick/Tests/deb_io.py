#!/usr/bin/env python3
"""纯 Python 读写 .deb，不依赖 dpkg-deb。

为什么要有这个：GitHub 的 macos-15-intel 托管机在 Homebrew 属 Tier 3，
dpkg 没有 bottle，`brew install dpkg` 每次要源码编 16 分钟，直接把 30 分钟的
job 预算吃光（两次历史运行都是这么超时的）。.deb 就是个 ar 包，里面三段——
debian-binary、control.tar.*、data.tar.*——用 ar + tar 就能自己拼，格式稳、
零依赖、跑完不到 1 秒。

只支持读 gzip / xz / 未压缩三种成员（Theos 自己出的包是 xz 或 gzip）。
"""
import gzip
import io
import lzma
import os
import tarfile
from pathlib import Path

AR_MAGIC = b'!<arch>\n'
DEBIAN_BINARY = b'2.0\n'


# ---------------------------------------------------------------- ar 读写

def _ar_members(blob):
    """按顺序产出 (name, payload)。"""
    if not blob.startswith(AR_MAGIC):
        raise SystemExit('not an ar archive (missing !<arch>)')
    pos = len(AR_MAGIC)
    while pos + 60 <= len(blob):
        header = blob[pos:pos + 60]
        name = header[0:16].decode('utf-8', 'replace').strip()
        try:
            size = int(header[48:58].decode('ascii').strip())
        except ValueError:
            raise SystemExit(f'bad ar header size field: {header!r}')
        if name.endswith('/'):
            name = name[:-1]
        start = pos + 60
        yield name, blob[start:start + size]
        pos = start + size + (size % 2)


def _ar_write(members):
    out = bytearray(AR_MAGIC)
    for name, payload in members:
        if len(name) > 15:
            raise SystemExit(f'ar member name too long: {name}')
        header = '{:<16}{:<12}{:<6}{:<6}{:<8}{:<10}`\n'.format(
            name, 0, 0, 0, 100644, len(payload))
        out += header.encode('ascii')
        out += payload
        if len(payload) % 2:
            out += b'\n'
    return bytes(out)


# ---------------------------------------------------------------- 压缩

def _decompress(name, payload):
    if name.endswith('.gz'):
        return gzip.decompress(payload)
    if name.endswith('.xz') or name.endswith('.lzma'):
        return lzma.decompress(payload)
    if name.endswith('.zst'):
        try:
            import zstandard  # 可选
        except ImportError:
            raise SystemExit('this deb uses zstd compression and zstandard is not installed')
        return zstandard.ZstdDecompressor().decompress(payload)
    return payload  # 未压缩


def _compress_gz(raw, level=9):
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode='wb', compresslevel=level, mtime=0) as f:
        f.write(raw)
    return buf.getvalue()


# ---------------------------------------------------------------- 读

def members(deb):
    """{'debian-binary': b'2.0\\n', 'control': ('control.tar.gz', bytes), ...}"""
    blob = Path(deb).read_bytes()
    out = {}
    for name, payload in _ar_members(blob):
        if name.startswith('control.tar'):
            out['control'] = (name, payload)
        elif name.startswith('data.tar'):
            out['data'] = (name, payload)
        else:
            out[name] = payload
    if 'control' not in out or 'data' not in out:
        raise SystemExit(f'{deb}: missing control.tar.* or data.tar.* member')
    return out


def control_text(deb):
    _, payload = members(deb)['control']
    raw = _decompress('control.tar.gz', payload)
    with tarfile.open(fileobj=io.BytesIO(raw), mode='r:') as tar:
        for m in tar.getmembers():
            if m.name.lstrip('./') == 'control':
                return tar.extractfile(m).read().decode('utf-8')
    raise SystemExit(f'{deb}: control file not found in control.tar')


def control_field(deb, key):
    text = control_text(deb)
    for line in text.splitlines():
        if line.startswith(key + ':'):
            return line.split(':', 1)[1].strip()
    raise SystemExit(f'{deb}: control has no {key} field')


def data_tar_bytes(deb):
    name, payload = members(deb)['data']
    return _decompress(name, payload)


def fsys_tar_bytes(deb):
    """等价 dpkg-deb --fsys-tarfile：未压缩的 data tar 流。"""
    return data_tar_bytes(deb)


def _extract_tar(raw, dest, prefix=''):
    with tarfile.open(fileobj=io.BytesIO(raw), mode='r:') as tar:
        members_list = tar.getmembers()
        for m in members_list:
            target = Path(dest) / prefix / m.name
            # 防路径穿越
            resolved = target.resolve()
            base = (Path(dest) / prefix).resolve()
            if base != resolved and base not in resolved.parents:
                raise SystemExit(f'unsafe path in archive: {m.name}')
        tar.extractall(Path(dest) / prefix, members=members_list)
    return members_list


def extract(deb, dest):
    """等价 dpkg-deb -R：data 解到 dest/，control 解到 dest/DEBIAN/。"""
    dest = Path(dest)
    dest.mkdir(parents=True, exist_ok=True)
    _extract_tar(data_tar_bytes(deb), dest)
    ctrl_name, ctrl_payload = members(deb)['control']
    _extract_tar(_decompress(ctrl_name, ctrl_payload), dest, prefix='DEBIAN')
    return dest


# ---------------------------------------------------------------- 写

def build(root, out, compression='gz'):
    """等价 dpkg-deb --root-owner-group -Zgzip -b root out。"""
    root = Path(root)
    data_members = []
    for path in sorted(root.rglob('*')):
        rel = path.relative_to(root).as_posix()
        if rel.split('/')[0] == 'DEBIAN':
            continue
        data_members.append((path, rel))
    control_dir = root / 'DEBIAN'
    if not (control_dir / 'control').is_file():
        raise SystemExit('DEBIAN/control missing — cannot build package')

    def pack(members_iter, base):
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode='w', format=tarfile.GNU_FORMAT) as tar:
            for path, rel in members_iter:
                info = tarfile.TarInfo(rel)
                info.uid = info.gid = 0
                info.uname = info.gname = 'root'
                info.mtime = 0
                if path.is_dir():
                    info.type = tarfile.DIRTYPE
                    info.mode = 0o755
                    tar.addfile(info)
                elif path.is_symlink():
                    info.type = tarfile.SYMTYPE
                    info.linkname = os.readlink(path)
                    info.mode = 0o777
                    tar.addfile(info)
                else:
                    info.type = tarfile.REGTYPE
                    info.mode = 0o755 if os.stat(path).st_mode & 0o111 else 0o644
                    info.size = path.stat().st_size
                    with open(path, 'rb') as fh:
                        tar.addfile(info, fh)
        return buf.getvalue()

    ctrl_members = [(path, path.relative_to(control_dir).as_posix())
                    for path in sorted(control_dir.rglob('*'))]
    data_raw = pack(data_members, root)
    ctrl_raw = pack(ctrl_members, control_dir)

    suffix = {'gz': '.gz', 'xz': '.xz'}[compression]
    if compression == 'gz':
        ctrl_blob, data_blob = _compress_gz(ctrl_raw), _compress_gz(data_raw)
    else:
        ctrl_blob = lzma.compress(ctrl_raw)
        data_blob = lzma.compress(data_raw)

    out = Path(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(_ar_write([
        ('debian-binary', DEBIAN_BINARY),
        ('control.tar' + suffix, ctrl_blob),
        ('data.tar' + suffix, data_blob),
    ]))
    return out
