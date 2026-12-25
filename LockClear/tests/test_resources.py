#!/usr/bin/env python3
"""Verify beta2 assets/plists without iOS frameworks or external Python packages."""
import hashlib
import json
from pathlib import Path
import plistlib
import struct

ROOT = Path(__file__).resolve().parents[1]
checks = 0

def check(ok, label):
    global checks
    if not ok:
        raise AssertionError(label)
    checks += 1


def pl(name):
    return plistlib.loads((ROOT / 'Resources' / name).read_bytes())

for path in sorted((ROOT / 'Resources').glob('*.plist')):
    check(isinstance(plistlib.loads(path.read_bytes()), dict), path.name)
entry = pl('Entry.plist')['entry']
info = pl('Info.plist')
root = pl('Root.plist')
check(entry['label'] == root['title'] == info['CFBundleDisplayName'] == '季伯一键清通知', 'display names')
check(entry['detail'] == info['NSPrincipalClass'] == 'JBLCClearRootController', 'page class')
check(entry['bundle'] == info['CFBundleExecutable'] == 'JBLockClearPrefs', 'bundle entry')
check(info['MinimumOSVersion'] == '15.0', 'minimum system')
check(info['CFBundleVersion'] == '11002', 'build version')
opts = {x['key']: x for x in root['items'] if 'key' in x}
check(set(opts) == {'LCEnabled', 'LCHaptic', 'LCPosition'}, 'preference names')
for key, value in opts.items():
    check(value['defaults'] == 'com.jiboteng.lockclear', key + ' domain')
    check(value['PostNotification'] == 'com.jiboteng.lockclear/ReloadPrefs', key + ' notification')
check(opts['LCPosition']['validValues'] == [0, 1, 2], 'side values')
check(opts['LCPosition']['default'] == 2, 'default both')
check(opts['LCEnabled']['default'] is True and opts['LCHaptic']['default'] is True, 'default enabled haptic')
actions = [x['action'] for x in root['items'] if 'action' in x]
check(set(actions) == {'showSponsor', 'joinQQGroup'}, 'button actions')
source = (ROOT / 'Prefs.m').read_text()
for action in actions + ['closeSponsorPanel']:
    check(f'sel_registerName("{action}")' in source, 'registered action ' + action)
check('934601686' in source and 'mqqapi://card/show_pslcard' in source and 'https://qun.qq.com/' in source, 'QQ fallback')
check('UIModalPresentationOverFullScreen' in source and 'alpha:0.55' in source, 'sponsor modal')
for name, expected in [('Artwork.png', '4846868d7773319ccd2879a30fdd4ba7546aa4191f8e43ac8ac60242b8c65852'), ('SponsorQR.png', 'e0f5c95af514409c69dd0fff1b7a8d48cf5d522ba1b72099744ac1c660772c88')]:
    a = (ROOT / 'Assets' / name).read_bytes()
    r = (ROOT / 'Resources' / name).read_bytes()
    check(a == r and hashlib.sha256(a).hexdigest() == expected, 'untouched original ' + name)
for suffix, size in [('',29),('@2x',58),('@3x',87)]:
    name = 'JBLockClearIcon' + suffix + '.png'
    data = (ROOT / 'Resources' / name).read_bytes()
    check(data[:8] == b'\x89PNG\r\n\x1a\n', name + ' signature')
    check(struct.unpack_from('>II', data, 16) == (size, size), name + ' size')
    check(data == (ROOT / 'Assets' / name).read_bytes(), name + ' source equality')
check(plistlib.loads((ROOT / 'LockClear.plist').read_bytes()) == {'Filter': {'Bundles': ['com.apple.springboard']}}, 'SpringBoard only')
print(json.dumps({'status':'PASS','checks':checks,'scope':'offline resources and preferences; no device UI test'}, ensure_ascii=False))
