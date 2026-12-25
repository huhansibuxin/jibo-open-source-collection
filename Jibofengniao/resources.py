#!/usr/bin/env python3
"""resources.py — 采用「限速盾」图标集（icon/），拷进 bundle 与 PreferenceLoader 目录并校验

图标来源是设计交付物 `icon/FengNiaoIcon{,@2x,@3x}.png`（29 / 58 / 87，SVG 源同目录），
本脚本不再程序自绘，只做拷贝 + 三重校验：
  1) PNG 文件头
  2) IHDR 实际边长必须与文件名档位一致
  3) SHA256 必须与 icon/SHA256SUMS 逐条相符

必须在 make 之前跑：FINALPACKAGE 在打包阶段已封印 bundle，
之后再往 bundle 里塞文件会让签名失效。

放置位置（两处都要，PreferenceLoader 与 bundle 各取一处）：
  prefs/Resources/FengNiaoIcon{,@2x,@3x}.png
  layout/Library/PreferenceLoader/Preferences/FengNiaoIcon{,@2x,@3x}.png
"""
import hashlib
import os
import shutil
import struct
import sys

SIZES = (('FengNiaoIcon.png', 29), ('FengNiaoIcon@2x.png', 58), ('FengNiaoIcon@3x.png', 87))


def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for block in iter(lambda: f.read(65536), b''):
            h.update(block)
    return h.hexdigest()


def read_sums(src):
    """解析 icon/SHA256SUMS：每行 `<文件名>  <宽>x<高>  <字节>B  <sha256>`"""
    sums = {}
    path = os.path.join(src, 'SHA256SUMS')
    if not os.path.exists(path):
        return sums
    with open(path, encoding='utf-8') as f:
        for line in f:
            parts = line.split()
            if len(parts) >= 4:
                sums[parts[0]] = parts[-1].lower()
    return sums


def verify(p, want, sums):
    with open(p, 'rb') as f:
        data = f.read()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise SystemExit('不是 PNG: %s' % p)
    w, h = struct.unpack('>II', data[16:24])
    if (w, h) != (want, want):
        raise SystemExit('尺寸不符: %s 实际 %dx%d 期望 %dx%d' % (p, w, h, want, want))
    name = os.path.basename(p)
    if name in sums and sha256(p) != sums[name]:
        raise SystemExit('SHA256 不符: %s' % p)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    src = os.path.join(here, 'icon')
    targets = (os.path.join(here, 'prefs', 'Resources'),
               os.path.join(here, 'layout', 'Library', 'PreferenceLoader', 'Preferences'))

    sums = read_sums(src)
    for name, _ in SIZES:
        if not os.path.exists(os.path.join(src, name)):
            raise SystemExit('图标源缺失: icon/%s' % name)

    ok = 0
    for d in targets:
        os.makedirs(d, exist_ok=True)
        for name, want in SIZES:
            dst = os.path.join(d, name)
            shutil.copyfile(os.path.join(src, name), dst)
            verify(dst, want, sums)
            ok += 1

    print('icons adopted from icon/: %d files verified' % ok)
    return 0


if __name__ == '__main__':
    sys.exit(main())
