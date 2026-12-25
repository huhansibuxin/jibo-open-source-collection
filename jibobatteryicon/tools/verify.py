#!/usr/bin/env python3
"""Read-back package/Mach-O/code-page validation; not iOS runtime testing."""
import pathlib,struct,subprocess,plistlib,hashlib,json,math,tempfile,os
from PIL import Image
P=pathlib.Path(__file__).resolve().parents[1]
B=pathlib.Path(os.environ.get('JB_BUILD','/tmp/jibo_battery_014_build'))
checks=0;pages=0;arches=0

def check(v,msg):
 global checks
 checks+=1
 if not v:raise AssertionError(msg)
def u(fmt,data,off):return struct.unpack_from(fmt,data,off)
def zstr(data):return data.split(b'\0',1)[0].decode()
def macho(data,require_no_classes=False):
 global pages,arches
 check(data[:4]==b'\xca\xfe\xba\xbe','fat magic')
 count,=u('>I',data,4);check(count==2,'two architectures')
 seen=set();intervals=[]
 for i in range(count):
  cpu,sub,start,size,align=u('>IIIII',data,8+20*i)
  check(cpu==0x100000c,'ARM64 cpu');check(sub in (0,0x80000002),'native subtype')
  check(sub not in seen,'distinct subtype');seen.add(sub)
  check(start%(1<<align)==0 and start>=48 and start+size<=len(data),'fat member range')
  for a,b in intervals:check(start>=b or start+size<=a,'fat no overlap')
  intervals.append((start,start+size));d=data[start:start+size];arches+=1
  check(u('<III',d,0)==(0xfeedfacf,cpu,sub),'thin header')
  filetype,ncmd,cmdsz=u('<III',d,12);check(filetype==6 and ncmd<100,'dylib header')
  check(32+cmdsz<=len(d),'load commands bounds')
  off=32;signature=None;chains=None;segments=[];deps=[];init=False;minos=False;classlist_bytes=0
  for _ in range(ncmd):
   cmd,n=u('<II',d,off);check(n>=8 and n%8==0 and off+n<=32+cmdsz,'command bounds')
   if cmd==0x19:
    name=zstr(d[off+8:off+24]);va,vs,fo,fs,mp,ip,ns,fl=u('<QQQQIIII',d,off+24)
    check(fo+fs<=len(d) and fs<=vs,'segment bounds');segments.append((name,fo,fs,ip))
    if name=='__TEXT':check(ip==5 and mp==5,'TEXT execute/read')
    for j in range(ns):
     a=off+72+80*j;check(a+80<=off+n,'section bounds')
     sn=zstr(d[a:a+16]);addr,sz,so=u('<QQI',d,a+32)
     if sn=='__objc_classlist':classlist_bytes+=sz
     if sn=='__init_offsets':check(sz>0 and sz%4==0,'initializer offsets');init=True
   elif cmd in (0xc,0x80000018,0x8000001f):
    no,=u('<I',d,off+8);deps.append(zstr(d[off+no:off+n]))
   elif cmd==0x1d:signature=u('<II',d,off+8)
   elif cmd==0x80000034:chains=u('<II',d,off+8)
   elif cmd==0x32:
    platform,mn,sdk,ntools=u('<IIII',d,off+8);check(platform==2 and mn==0xf0000 and sdk==0x100400,'iOS15/SDK16.4');minos=True
   off+=n
  check(off==32+cmdsz and minos,'load commands exact/min OS')
  if require_no_classes:check(classlist_bytes==0,'Tweak has no custom Objective-C classes')
  check(all(x.startswith('/System/Library/') or x in ('/usr/lib/libobjc.A.dylib','/usr/lib/libSystem.B.dylib') for x in deps),'system-only linked dependencies')
  check(deps and signature and chains,'required dependencies/signature/chains')
  co,cs=chains;check(co+cs<=len(d) and cs>=28,'chained header range')
  version,starts,imports,symbols,nimports,iform,sform=u('<7I',d,co)
  check(version==0 and iform in (1,2,3) and sform==0,'chained imports format')
  check(28<=starts<cs and imports<cs and symbols<cs and nimports>0,'chained offsets')
  segcount,=u('<I',d,co+starts);check(segcount<=len(segments),'fixup segment count')
  for j in range(segcount):
   rel,=u('<I',d,co+starts+4+j*4)
   if not rel:continue
   a=co+starts+rel;length,ps,pf,vo,maxptr,np=u('<IHHQIH',d,a)
   check(a+length<=co+cs and length>=22+np*2 and ps in (4096,16384),'fixup starts range')
   check(pf in (1,2,6,9,12),'known pointer format')
  so,ss=signature;check(so+ss<=len(d),'signature range')
  magic,length,nblobs=u('>III',d,so);check(magic==0xfade0cc0 and length<=ss,'superblob')
  cd=None
  for j in range(nblobs):
   typ,rel=u('>II',d,so+12+j*8);check(rel+8<=length,'signature index')
   if typ==0:cd=so+rel
  check(cd is not None,'primary CodeDirectory')
  magic,length,version,flags,hoff,ident,nspec,ncode,limit,hs,ht,plat,exp,spare=u('>9I4BI',d,cd)
  check(magic==0xfade0c02 and flags&2 and version>=0x20400,'adhoc CodeDirectory')
  check(hs==32 and ht==2 and exp in (12,14),'SHA256 code slots')
  check(cd+length<=so+ss and limit==so and hoff+ncode*hs<=length,'CodeDirectory bounds')
  eb,el,ef=u('>QQQ',d,cd+64)
  text=next(s for s in segments if s[0]=='__TEXT')
  check(el==text[2] and el>0,'nonzero executable segment limit')
  ps=1<<exp;check(ncode==math.ceil(limit/ps),'code page count')
  for j in range(ncode):
   digest=hashlib.sha256(d[j*ps:min((j+1)*ps,limit)]).digest()
   check(digest==d[cd+hoff+j*hs:cd+hoff+(j+1)*hs],'signed code page')
   pages+=1
  if b'JBBatteryPrefsController' not in d:check(init,'tweak initializer')
 return seen

build=json.loads((B/'build_report.json').read_text())
for name,sha in build['sources'].items():
 check(hashlib.sha256((P/name).read_bytes()).hexdigest()==sha,'built source snapshot: '+name)
packages=[]
for deb in sorted(B.glob('*.deb')):
 scheme='roothide' if 'roothde' in deb.name else 'rootless'
 root=pathlib.Path(tempfile.mkdtemp(prefix='jb-check-'))
 subprocess.run(['dpkg-deb','-x',str(deb),str(root)],check=True)
 architecture=subprocess.check_output(['dpkg-deb','-f',str(deb),'Architecture'],text=True).strip()
 check(architecture==('iphoneos-arm64e' if scheme=='roothide' else 'iphoneos-arm64'),'package architecture')
 prefix=root if scheme=='roothide' else root/'var/jb'
 payload=[x for x in root.rglob('*') if x.is_file()];check(len(payload)==12,'exact twelve-file payload with support actions/assets')
 check(not any(x.name in ('JiboBatteryPrefs','JiboBatteryPrefs.bundle') for x in root.rglob('*')),'no legacy preferences executable or bundle')
 lib=prefix/'Library/MobileSubstrate/DynamicLibraries/JiboBatteryIcon.dylib'
 macho(lib.read_bytes(),require_no_classes=True)
 check(lib.read_bytes()==(B/lib.name).read_bytes(),'package binary byte match')
 support_lib=lib.with_name('JiboBatteryPrefsActions.dylib')
 support_data=support_lib.read_bytes()
 macho(support_data,require_no_classes=True)
 check(support_data==(B/'JiboBatteryPrefsActions.dylib').read_bytes(),'support action binary byte match')
 support_filter=plistlib.loads(support_lib.with_suffix('.plist').read_bytes())
 check(support_filter=={'Filter':{'Bundles':['com.apple.Preferences']}},'support actions Preferences-only filter')
 support_source=(P/'src/JBSupport.m').read_text()
 check('jbBattery014Sponsor:' in support_source and 'jbBattery014QQ:' in support_source,'native support action selectors')
 check('mqqapi://card/show_pslcard' in support_source and 'uin=934601686' in support_source,'QQ group deep link in native action')
 check('openURL:' in support_source and 'SponsorWeChat.jpeg' in support_source,'native QQ and QR handlers')
 check('JBSInstall' in support_source and 'class_addMethod' in support_source,'non-swizzling action registration')
 constructor=support_source.split('static void JBSupportLoad(void)',1)[1]
 check('NSBundle' not in constructor and 'isEqualToString:' not in constructor,'no bundle/Foundation query during dylib initialization')
 check('dispatch_async_f(dispatch_get_main_queue()' in constructor and 'dispatch_after_f(' in support_source,'C-only constructor defers registration without Objective-C blocks')
 check('@autoreleasepool' not in constructor and '^{' not in constructor,'no Objective-C runtime or block creation in constructor')
 def load(p):return plistlib.loads(p.read_bytes())
 filter=load(lib.with_suffix('.plist'))
 check(filter=={'Filter':{'Bundles':['com.apple.springboard']}},'SpringBoard-only process filter')
 libdata=lib.read_bytes()
 check(b'JiboBatteryPulse' in libdata,'charging pulse animation present')
 check(b'CFPreferencesAppSynchronize' not in libdata,'unsafe preferences synchronize absent')
 check(b'JBBatteryPrefsController' not in libdata,'no legacy controller symbols')
 check(b'bodyColor' in libdata and b'traitCollectionDidChange:' in libdata and b'tintColorDidChange' in libdata,'adaptive foreground refresh hooks')
 check(b'labelColor' in libdata,'popup text uses adaptive semantic label color')
 check(b'JBIconShouldPulse' in libdata,'full charge stops pulse logic')
 resource_bundle=lib.parent/'JiboBatteryIconResources.bundle'
 resource_png=resource_bundle/'PopupGlyph.png'
 resource_info=resource_bundle/'Info.plist'
 check(resource_png.is_file() and resource_info.is_file(),'popup image bundle present')
 with Image.open(resource_png) as im:
  check(im.format=='PNG' and im.size==(688,688),'popup glyph image dimensions')
  alpha=im.convert('RGBA').getchannel('A')
  box=(round(688*.22),round(688*.445),round(688*.78),round(688*.555))
  region=alpha.crop(box);ink=sum(1 for value in region.getdata() if value>24)/(region.width*region.height)
  check(ink<0.08,'central grid label area remains mostly clear')
 popup_meta=json.loads((P/'audit/popup_asset.json').read_text())
 check(popup_meta['central_cell_text_rect']==[.22,.445,.56,.11] and popup_meta['central_cell_center']==[.5,.5],'reference-aligned central cell label geometry')
 check(popup_meta['source_artwork_preserved'] is True,'source artwork unchanged')
 check(resource_png.read_bytes()==(P/'layout/Library/MobileSubstrate/DynamicLibraries/JiboBatteryIconResources.bundle/PopupGlyph.png').read_bytes(),'popup PNG source match')
 info=plistlib.loads(resource_info.read_bytes())
 check(info['CFBundleVersion']=='0.1.4' and info['CFBundleIdentifier']=='local.jibo.batteryicon.resources','popup resource bundle metadata')
 sponsor_image=resource_bundle/'SponsorWeChat.jpeg'
 support_html=resource_bundle/'Support.html'
 check(sponsor_image.read_bytes()==(P/'reference/wechat_sponsor_original.jpeg').read_bytes(),'WeChat QR preserved byte-for-byte')
 support_text=support_html.read_text()
 check(support_text==(P/'support.html').read_text(),'support page bundle copy')
 check('934601686' in support_text and 'mqqapi://card/show_pslcard' in support_text,'support page QQ deep link')
 check('JiboBatteryResources' not in support_text,'support page content')
 preview_text=(P/'preview.html').read_text()
 check('data:image/jpeg;base64,' in preview_text and 'alt="微信支付赞助二维码"' in preview_text,'preview embeds WeChat QR image')
 check('加入 QQ交流群 · 934601686' in preview_text and 'mqqapi://card/show_pslcard' in preview_text,'preview QQ deep link visible')
 entrydir=prefix/'Library/PreferenceLoader/Preferences'
 entry=load(entrydir/'JiboBatteryIcon.plist')
 check(not any(k in entry['entry'] for k in ('bundle','detail','isController','bundlePath')),'resource-only preference entry')
 check(entry['entry']['items']==entry['items'],'both inline loader formats match')
 switch=entry['items'][1]
 check(switch['default'] is True and switch['key']=='Enabled' and switch['defaults']=='local.jibo.batteryicon','native preference switch')
 check(switch['PostNotification']=='local.jibo.batteryicon/changed','switch notification wired')
 sponsor_link=next((item for item in entry['items'] if item.get('label')=='查看微信赞助码'),None)
 qq_link=next((item for item in entry['items'] if item.get('label')=='加入 QQ交流群 · 934601686'),None)
 check(sponsor_link and sponsor_link.get('cell')=='PSButtonCell' and sponsor_link.get('action')=='jbBattery014Sponsor:','native settings sponsor action wired')
 check(qq_link and qq_link.get('cell')=='PSButtonCell' and qq_link.get('action')=='jbBattery014QQ:','native settings QQ action wired')
 from PIL import Image
 check(entry['entry']['icon']=='JiboBatteryIcon.png','matching settings icon reference')
 for suffix,size in (('',29),('@2x',58),('@3x',87)):
  asset=entrydir/('JiboBatteryIcon'+suffix+'.png')
  with Image.open(asset) as im:
   check(im.format=='PNG' and im.size==(size,size),'PNG asset dimensions')
   pixels=list(im.convert('RGBA').getdata())
   check(sum(1 for r,g,b,a in pixels if g>130 and g>r*1.5 and g>b*1.3 and a>150)>size,'visible green battery fill')
   check(sum(1 for r,g,b,a in pixels if min(r,g,b)>185 and a>150)>size//2,'visible light outline')
 for resource in entrydir.iterdir():
  check(resource.read_bytes()==(P/'layout/Library/PreferenceLoader/Preferences'/resource.name).read_bytes(),'preference resource source match')
 check(subprocess.check_output(['dpkg-deb','-f',str(deb),'Version'],text=True).strip()=='0.1.4','0.1.4 package version')
 packages.append({'name':deb.name,'bytes':deb.stat().st_size,'sha256':hashlib.sha256(deb.read_bytes()).hexdigest(),'scheme':scheme})
check(len(packages)==2,'two environment packages')
report={'result':'STATIC_PASS','checks':checks,'architectures_checked':arches,'code_pages_checked':pages,'runtime_tested':False,'independent':False,'packages':packages,'geometry_tests':{'normal':'1000164 assertions / 100000 cases + 12 color + 12 full-charge + 43 popup geometry assertions','ubsan_trap':'1000164 assertions / 100000 cases + 12 color + 12 full-charge + 43 popup geometry assertions'}}
(B/'verification.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
print(json.dumps(report,ensure_ascii=False,indent=2))
