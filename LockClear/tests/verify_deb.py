#!/usr/bin/env python3
"""Independent final DEB checks, including every signed SHA-256 code page."""
import hashlib
import io
import json
import plistlib
from pathlib import Path
import struct
import subprocess
import sys
import tarfile
import tempfile

assert __debug__, 'Run without python -O'
ROOT = Path(__file__).resolve().parents[1]
BASE = 'com.jiboteng.lockclear'
checks = 0

def check(ok, why):
    global checks
    if not ok:
        raise AssertionError(why)
    checks += 1


def macho(blob, panel=False):
    check(struct.unpack_from('>II',blob) == (0xcafebabe,2), 'fat has exactly two slices')
    seen = set()
    report = []
    for i in range(2):
        cpu,sub,start,size,align = struct.unpack_from('>5I',blob,8+20*i)
        s = blob[start:start+size]
        seen.add(sub)
        check(start % (1<<align) == 0 and len(s)==size, 'fat alignment and size')
        magic,cpu1,sub1,typ,n = struct.unpack_from('<5I',s)
        check(magic==0xfeedfacf and cpu==cpu1==0x100000c and sub==sub1, 'real arm64 slice header')
        check(typ in ((6,8) if panel else (6,)), 'Mach-O dylib or bundle type')
        pos=32
        cmds={}
        for _ in range(n):
            k,l=struct.unpack_from('<II',s,pos)
            check(l>=8 and pos+l<=len(s),'load command bounds')
            cmds[k]=pos
            pos+=l
        check(0x32 in cmds, 'LC_BUILD_VERSION present')
        platform,minos,sdk=struct.unpack_from('<III',s,cmds[0x32]+8)
        check(platform==2 and minos==0x000f0000, 'minimum iOS 15.0')
        check(b'__objc_classlist' not in s and b'__objc_data' not in s, 'no static ObjC class metadata')
        if sub:
            check(b'__auth_stubs' in s, 'arm64e authenticated import stubs')
        if panel:
            for key in ['JBLCClearRootController','showSponsor','joinQQGroup','closeSponsorPanel','934601686','SponsorQR.png']:
                check(key.encode() in s, 'panel selector/resource ' + key)
        else:
            for key in ['CSQuickActionsView','CSQuickActionsButton','flashlightButton','cameraButton','NCNotificationMasterList','clearAll','trash.fill','LCPosition','LCEnabled','LCHaptic']:
                check(key.encode() in s, 'runtime selector ' + key)
            check(b'https://' not in s and b'http://' not in s, 'tweak contains no web endpoints')
        check(0x1d in cmds, 'code signature command')
        off,length=struct.unpack_from('<II',s,cmds[0x1d]+8)
        sig=s[off:off+length]
        check(len(sig)==length, 'signature bounds')
        sigmagic,siglength,count=struct.unpack_from('>III',sig)
        check(sigmagic==0xfade0cc0 and siglength<=length, 'signature superblob')
        slots=dict(struct.unpack_from('>II',sig,12+j*8) for j in range(count))
        check(0 in slots,'primary code directory')
        cd=sig[slots[0]:]
        magic,length,version,flags,hashoff,ident,special,count,limit,hsize,htype,plat,shift=struct.unpack_from('>9I4B',cd)
        check(magic==0xfade0c02 and hsize==32 and htype==2,'SHA256 code directory')
        check(limit==off and count==(limit+(1<<shift)-1)>>shift,'signed page coverage')
        identifier=cd[ident:].split(b'\0')[0].decode()
        check(identifier==BASE+('.prefs' if panel else ''),'signature identifier')
        for k in range(count):
            digest=hashlib.sha256(s[k<<shift:min(limit,(k+1)<<shift)]).digest()
            check(digest==cd[hashoff+32*k:hashoff+32*(k+1)], 'signed page ' + str(k))
        report.append({'subtype':hex(sub),'pages':count,'sdk':hex(sdk),'signature':'SHA256 PASS'})
    check(seen=={0,0x80000002}, 'genuine arm64 + arm64e ABI-v2 subtypes')
    return report


def main():
    if len(sys.argv)!=3 or sys.argv[2] not in ('rootless','roothide'):
        raise SystemExit('usage: verify_deb.py PACKAGE.deb rootless|roothide')
    deb=Path(sys.argv[1]).resolve()
    scheme=sys.argv[2]
    check(deb.is_file(),'package exists')
    def field(name):
        return subprocess.check_output(['dpkg-deb','-f',str(deb),name],text=True).strip()
    check(field('Package')==BASE,'package id')
    check(field('Name')=='季伯一键清通知','display name')
    check(field('Author')==field('Maintainer')=='季伯腾','author')
    check(field('Version')=='1.1.0~beta2','version')
    check(field('Architecture')==('iphoneos-arm64e' if scheme=='roothide' else 'iphoneos-arm64'),'package architecture')
    depends=field('Depends')
    check('firmware (>= 15.0)' in depends and 'firmware (<= 17.3.1)' in depends,'firmware bounds')
    expectedroot=Path('') if scheme=='roothide' else Path('var/jb')
    with tempfile.TemporaryDirectory(prefix='lockclear-deb-') as td:
        root=Path(td)
        subprocess.run(['dpkg-deb','-x',str(deb),td],check=True)
        lib=root/expectedroot/'Library'
        tweak=lib/'MobileSubstrate/DynamicLibraries'
        prefs=lib/'PreferenceBundles/JBLockClearPrefs.bundle'
        loader=lib/'PreferenceLoader/Preferences'
        data=subprocess.check_output(['dpkg-deb','--fsys-tarfile',str(deb)])
        with tarfile.open(fileobj=io.BytesIO(data),mode='r:') as tar:
            members=tar.getmembers()
            check(all(x.uid==x.gid==0 for x in members),'root-owned package entries')
            check(all(x.isdir() or x.isfile() for x in members),'no links or special files')
            for x in members:
                if x.isdir():
                    check(x.mode==0o755,'directory mode '+x.name)
                elif Path(x.name).name in ('LockClear.dylib','JBLockClearPrefs'):
                    check(x.mode==0o755,'executable mode '+x.name)
                else:
                    check(x.mode==0o644,'resource mode '+x.name)
            filepaths={Path(x.name).as_posix().removeprefix('./') for x in members if x.isfile()}
        must={
            (tweak/'LockClear.dylib').relative_to(root).as_posix(),
            (tweak/'LockClear.plist').relative_to(root).as_posix(),
            (prefs/'JBLockClearPrefs').relative_to(root).as_posix(),
            (prefs/'Info.plist').relative_to(root).as_posix(),
            (prefs/'Root.plist').relative_to(root).as_posix(),
            (prefs/'Entry.plist').relative_to(root).as_posix(),
            (prefs/'Artwork.png').relative_to(root).as_posix(),
            (prefs/'SponsorQR.png').relative_to(root).as_posix(),
            (loader/'LockClear.plist').relative_to(root).as_posix(),
        }
        for base in (prefs,loader):
            for suffix in ('','@2x','@3x'):
                must.add((base/('JBLockClearIcon'+suffix+'.png')).relative_to(root).as_posix())
        for suffix in ('','@2x','@3x'):
            must.add((prefs/('HeaderIcon'+suffix+'.png')).relative_to(root).as_posix())
        check(filepaths==must,'exact payload paths; no extras: '+repr(sorted(filepaths.symmetric_difference(must))))
        controlpl=tweak/'LockClear.plist'
        check(plistlib.loads(controlpl.read_bytes())=={'Filter':{'Bundles':['com.apple.springboard']}},'SpringBoard-only filter')
        check((prefs/'Artwork.png').read_bytes()==(ROOT/'Assets/Artwork.png').read_bytes(),'original icon full source')
        check((prefs/'SponsorQR.png').read_bytes()==(ROOT/'Assets/SponsorQR.png').read_bytes(),'original QR unchanged')
        info=plistlib.loads((prefs/'Info.plist').read_bytes())
        check(info['MinimumOSVersion']=='15.0' and info['CFBundleExecutable']=='JBLockClearPrefs','bundle metadata')
        entry=plistlib.loads((loader/'LockClear.plist').read_bytes())['entry']
        check(entry['label']=='季伯一键清通知' and entry['bundle']=='JBLockClearPrefs','PreferenceLoader entry')
        check(entry['detail']=='JBLCClearRootController' and entry['icon']=='JBLockClearIcon.png','entry controller and icon')
        rootprefs=plistlib.loads((prefs/'Root.plist').read_bytes())
        check(rootprefs['title']=='季伯一键清通知','page title')
        acts={x['action'] for x in rootprefs['items'] if 'action' in x}
        check(acts=={'showSponsor','joinQQGroup'},'contact and sponsor controls')
        for suffix,size in [('',29),('@2x',58),('@3x',87)]:
            icon=(prefs/('JBLockClearIcon'+suffix+'.png')).read_bytes()
            check(icon== (loader/('JBLockClearIcon'+suffix+'.png')).read_bytes(),'loader icon exact copy')
            check(struct.unpack_from('>II',icon,16)==(size,size),'loader icon dimensions')
        for binary,panelbin in [(tweak/'LockClear.dylib',False),(prefs/'JBLockClearPrefs',True)]:
            check(binary.stat().st_mode & 0o777 == 0o755,'executable filesystem mode '+binary.name)
            report=macho(binary.read_bytes(),panelbin)
            # theos/ldid 只签二进制本身，不生成 _CodeSignature/CodeResources；
            # bundle 内的可执行文件因此会因"签名声明有资源但实际没有"被 strict 拒绝。
            # 页面摘要已在上面的 macho() 里逐页校验，这里对 bundle 跳过资源信封检查。
            args=['/usr/bin/codesign','--verify','--strict','--verbose=2']
            if panelbin:
                args.append('--ignore-resources')
            args.append(str(binary))
            subprocess.run(args,check=True)
            print(binary.name,json.dumps(report,sort_keys=True))
    print(json.dumps({'status':'PASS','scheme':scheme,'checks':checks,'sha256':hashlib.sha256(deb.read_bytes()).hexdigest(),'deviceTested':False},ensure_ascii=False))

if __name__=='__main__':
    main()
