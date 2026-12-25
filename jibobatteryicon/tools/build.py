#!/usr/bin/env python3
"""Native Apple clang/ld64/ldid build. No architecture header editing."""
import os, pathlib, subprocess, plistlib, shutil, hashlib, json, struct
P=pathlib.Path(__file__).resolve().parents[1]
B=pathlib.Path(os.environ.get('JB_BUILD','/tmp/jibo_battery_014_build'))
SDK=pathlib.Path(os.environ.get('JB_SDK','/tmp/sdkroot'))
THEOS=pathlib.Path(os.environ.get('THEOS','/tmp/em-native-theos/theos-master'))
B.mkdir(parents=True,exist_ok=True)
log=B/'build.log'; log.write_text('Native dual architecture build. Runtime untested.\n')
commands=[]
def run(args):
 args=list(map(str,args)); commands.append(args)
 r=subprocess.run(args,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
 with log.open('a') as f: f.write('$ '+' '.join(args)+'\n'+r.stdout)
 if r.returncode or 'warning:' in r.stdout: raise RuntimeError(r.stdout[-6000:])
 return r.stdout

def plist(path,value):
 path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(plistlib.dumps(value,sort_keys=False))

objects={}
sources=['src/JBTweak.m','src/JBIconCore.c','src/JBSupport.m']
for arch in ('arm64','arm64e'):
 d=B/'objects'/arch;d.mkdir(parents=True,exist_ok=True)
 for s in sources:
  dst=d/(pathlib.Path(s).stem+'.o')
  args=['sh',P/'tools/apple_clang.sh','-target',arch+'-apple-ios15.0','-isysroot',SDK,'-Os','-Wall','-Wextra','-Werror','-Wno-deprecated-declarations','-I'+str(P/'src'),'-I'+str(THEOS/'vendor/include'),'-I'+str(THEOS/'include')]
  if s.endswith('.m'):args+=['-fobjc-arc','-fblocks']
  args+=['-c',P/s,'-o',dst];run(args)
  assert struct.unpack_from('<I',dst.read_bytes(),8)[0]==(0x80000002 if arch=='arm64e' else 0)
  objects[(arch,s)]=dst

linked={}
plans=[('JiboBatteryIcon.dylib',['src/JBTweak.m','src/JBIconCore.c'],['Foundation','UIKit','QuartzCore','CoreFoundation','CoreGraphics']),('JiboBatteryPrefsActions.dylib',['src/JBSupport.m'],['Foundation','UIKit'])]
for binary,inputs,frameworks in plans:
 thin=[]
 for arch in ('arm64','arm64e'):
  dst=B/'linked'/arch/binary;dst.parent.mkdir(parents=True,exist_ok=True)
  args=['sh',P/'tools/native_run.sh','ld','-dylib','-arch',arch,'-platform_version','ios','15.0','16.4','-syslibroot',SDK,'-install_name','@rpath/'+binary,'-fixup_chains','-no_adhoc_codesign','-fatal_warnings','-lobjc','-lSystem','-F'+str(SDK/'System/Library/PrivateFrameworks')]
  for fw in frameworks:args+=['-framework',fw]
  args+=['-o',dst]+[objects[(arch,s)] for s in inputs];run(args)
  assert struct.unpack_from('<I',dst.read_bytes(),8)[0]==(0x80000002 if arch=='arm64e' else 0)
  run(['sh',P/'tools/native_run.sh','ldid','-Cadhoc','-S',dst]);thin.append(dst)
 fat=B/binary;run(['llvm-lipo','-create',*thin,'-output',fat]);linked[binary]=fat

packages=[]
for scheme,label,architecture,prefix in [('rootless','rootless无根','iphoneos-arm64','var/jb'),('roothide','roothde隐根','iphoneos-arm64e','')]:
 stage=B/'stage'/scheme
 if stage.exists():shutil.rmtree(stage)
 root=stage/prefix;debian=stage/'DEBIAN';debian.mkdir(parents=True)
 (debian/'control').write_text((P/'control').read_text().replace('Architecture: iphoneos-arm64','Architecture: '+architecture))
 lib=root/'Library/MobileSubstrate/DynamicLibraries';lib.mkdir(parents=True)
 shutil.copyfile(linked['JiboBatteryIcon.dylib'],lib/'JiboBatteryIcon.dylib')
 shutil.copyfile(P/'JiboBatteryIcon.plist',lib/'JiboBatteryIcon.plist')
 shutil.copyfile(linked['JiboBatteryPrefsActions.dylib'],lib/'JiboBatteryPrefsActions.dylib')
 plist(lib/'JiboBatteryPrefsActions.plist',{'Filter':{'Bundles':['com.apple.Preferences']}})
 shutil.copytree(P/'layout/Library/MobileSubstrate/DynamicLibraries/JiboBatteryIconResources.bundle',lib/'JiboBatteryIconResources.bundle')
 entry=root/'Library/PreferenceLoader/Preferences/JiboBatteryIcon.plist';entry.parent.mkdir(parents=True)
 for resource in (P/'layout/Library/PreferenceLoader/Preferences').iterdir():
  if resource.is_file():shutil.copyfile(resource,entry.parent/resource.name)
 for d in [stage,*stage.rglob('*')]:os.chmod(d,0o755 if d.is_dir() or d.suffix=='.dylib' else 0o644)
 dst=B/f'季伯电池图标_0.1.4_{label}测试版.deb'
 run(['dpkg-deb','--root-owner-group','-Zgzip','-z9','-b',stage,dst])
 packages.append({'scheme':scheme,'file':dst.name,'path':str(dst),'sha256':hashlib.sha256(dst.read_bytes()).hexdigest(),'bytes':dst.stat().st_size})
report={'version':'0.1.4','runtime_tested':False,'architecture_relabeling':False,'commands':commands,'sources':{s:hashlib.sha256((P/s).read_bytes()).hexdigest() for s in sources+['src/JBIconCore.h','src/JBTapTarget.inc']},'packages':packages}
(B/'build_report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
print(json.dumps(report['packages'],ensure_ascii=False,indent=2))
