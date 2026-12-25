#!/usr/bin/env python3
# 把两个 thin 切片合成 fat（arm64 subtype 0，arm64e subtype 0x80000002）
import struct, sys

def slice_of(path, want_cpu=0x0100000c):
    d = open(path, 'rb').read()
    if struct.unpack('>I', d[:4])[0] != 0xcafebabe:
        return d
    n = struct.unpack('>I', d[4:8])[0]
    for i in range(n):
        cpu, sub, off, size, al = struct.unpack('>iiIII', d[8 + i * 20:28 + i * 20])
        if cpu & 0xffffffff == want_cpu:
            return d[off:off + size]
    raise SystemExit('slice not found: ' + path)

arm64_p, arm64e_p, out = sys.argv[1:4]
d64 = slice_of(arm64_p)
d64e = slice_of(arm64e_p)
align = 0x4000
hdr = struct.pack('>II', 0xcafebabe, 2)
off = align
entries = b''
body = b''
for d, sub in ((d64, 0), (d64e, 0x80000002)):
    entries += struct.pack('>IIIII', 0x0100000c, sub & 0xffffffff, off, len(d), 14)
    pad = (-len(d)) % align
    body += d + b'\0' * pad
    off += len(d) + pad
open(out, 'wb').write(hdr + entries + b'\0' * (align - 8 - 40) + body)
print('fat ok', out, len(d64), len(d64e))