#!/usr/bin/env python3
"""Repack without byte mutations; static Apple signature/architecture/path checks only."""
import hashlib,io,json,plistlib,re,subprocess,sys,tarfile,tempfile
from pathlib import Path
scheme=sys.argv[1]
assert scheme in ('rootless','roothide')
def run(*args):
 print('$',' '.join(map(str,args)),flush=True)
 r=subprocess.run(list(map(str,args)),text=True,capture_output=True)
 print(r.stdout+r.stderr,end='',flush=True)
 r.check_returncode()
 return r.stdout
def verify_bundle(root):
 bundle=root/'Library/PreferenceBundles/JBSTPrefs.bundle'
 exe=bundle/'JBSTPrefs'
 run('/usr/bin/codesign','--verify','--strict','--all-architectures','--verbose=2',bundle)
 assert set(run('xcrun','lipo','-archs',exe).split())=={'arm64','arm64e'}
 assert '/System/Library/PrivateFrameworks/Preferences.framework/Preferences' in run('xcrun','otool','-L',exe)
 symbols=run('xcrun','nm','-m',exe)
 assert '_OBJC_CLASS_$_JBSTPrefsController' in symbols
 assert '_OBJC_CLASS_$_PSListController' in symbols
 info=plistlib.loads((bundle/'Info.plist').read_bytes())
 assert info['NSPrincipalClass']=='JBSTPrefsController'
 assert info['CFBundleExecutable']=='JBSTPrefs'
 entrydir=root/'Library/PreferenceLoader/Preferences'
 entry=plistlib.loads((entrydir/'JBSTPrefs.plist').read_bytes())['entry']
 assert entry['bundle']=='JBSTPrefs' and entry['detail']=='JBSTPrefsController'
 assert entry['icon']=='JBSTIcon-v2.png'
 spec=plistlib.loads((bundle/'Root.plist').read_bytes())
 switch=[s for s in spec['items'] if s.get('cell')=='PSSwitchCell']
 assert len(switch)==3
 assert {s.get('key') for s in switch}=={'Enabled','ProviderBing','ProviderMyMemory'}
 assert not [s for s in spec['items'] if s.get('cell')=='PSButtonCell'],'no key editors may ship'
 for name,size in [('JBSTIcon-v2.png',29),('JBSTIcon-v2@2x.png',58),('JBSTIcon-v2@3x.png',87)]:
  icon=(bundle/name).read_bytes()
  assert icon==(entrydir/name).read_bytes()==(Path('Prefs/Resources')/name).read_bytes()
  assert icon[:8]==b'\x89PNG\r\n\x1a\n' and int.from_bytes(icon[16:20],'big')==size and int.from_bytes(icon[20:24],'big')==size
 assert not list(root.rglob('Preferences.framework')),'declaration stub must not ship'
packages=list(Path('packages').glob('*.deb')); assert len(packages)==1,packages
out=Path('dist')/f'JiboSileoTranslate_0.1.0-beta7_{scheme}.deb';out.parent.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory() as td:
 run('dpkg-deb','-R',packages[0],td)
 root=Path(td)/('var/jb' if scheme=='rootless' else '')
 lib=root/'Library/MobileSubstrate/DynamicLibraries/JiboSileoTranslate.dylib'
 assert lib.is_file()
 verify_bundle(root)
 run('/usr/bin/codesign','--verify','--strict','--all-architectures','--verbose=2',lib)
 before={str(p.relative_to(Path(td))):hashlib.sha256(p.read_bytes()).hexdigest() for p in Path(td).rglob('*') if p.is_file()}
 for d in Path(td).rglob('*'):
  if d.is_dir(): d.chmod(0o755)
 run('dpkg-deb','--root-owner-group','-Zgzip','-b',td,out)
 with tempfile.TemporaryDirectory() as verify:
  run('dpkg-deb','-R',out,verify)
  after={str(p.relative_to(Path(verify))):hashlib.sha256(p.read_bytes()).hexdigest() for p in Path(verify).rglob('*') if p.is_file()}
  assert before==after,'repacking changed a signed file'
  verify_bundle(Path(verify)/('var/jb' if scheme=='rootless' else ''))
  lib=Path(verify)/('var/jb' if scheme=='rootless' else '')/'Library/MobileSubstrate/DynamicLibraries/JiboSileoTranslate.dylib'
  run('/usr/bin/codesign','--verify','--strict','--all-architectures','--verbose=2',lib)
  arches=run('xcrun','lipo','-archs',lib).split(); assert set(arches)=={'arm64','arm64e'}
  cmds=run('xcrun','otool','-l',lib)
  mins=re.findall(r'(?m)^\s*minos\s+(\S+)\s*$',cmds)
  assert len(mins)==2 and all(tuple(map(int,m.split('.'))) in [(15,0),(15,0,0)] for m in mins),mins
  platforms=re.findall(r'(?m)^\s*platform\s+(\S+)\s*$',cmds);assert platforms==['2','2'],platforms
  deps=run('xcrun','otool','-L',lib)
  assert 'UIKit.framework' in deps and 'Foundation.framework' in deps
  f=lib.with_suffix('.plist');assert plistlib.loads(f.read_bytes())=={'Filter':{'Bundles':['org.coolstar.SileoStore']}}
 assert run('dpkg-deb','-f',out,'Architecture').strip()=={'rootless':'iphoneos-arm64','roothide':'iphoneos-arm64e'}[scheme]
 assert run('dpkg-deb','-f',out,'Name').strip()=='季伯 sileo 翻译'
 assert run('dpkg-deb','-f',out,'Package').strip()=='com.jiboteng.sileotranslate'
 assert run('dpkg-deb','-f',out,'Version').strip()=='0.1.0-beta7'
 data=subprocess.check_output(['dpkg-deb','--fsys-tarfile',out])
 with tarfile.open(fileobj=io.BytesIO(data),mode='r:') as tar:
  for member in tar:
   assert member.uid==0 and member.gid==0
   assert not (member.name.startswith('/') or '..' in Path(member.name).parts or member.issym() or member.islnk())
report={'scheme':scheme,'architectures':arches,'min_ios':'15.0','target_upper_ios':'17.3.1','device_tested':False,'runtime_compatibility_proven':False,'sha256':hashlib.sha256(out.read_bytes()).hexdigest(),'bytes':out.stat().st_size,'apple_strict_signature':True}
out.with_suffix('.verification.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
print(json.dumps(report,ensure_ascii=False))
