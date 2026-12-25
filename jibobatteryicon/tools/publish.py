#!/usr/bin/env python3
"""Publish isolated 0.1.4 crash-fix artifacts and verify every copied byte."""
import pathlib,shutil,zipfile,hashlib,json,urllib.parse,os,base64
from PIL import Image
P=pathlib.Path(__file__).resolve().parents[1]
B=pathlib.Path(os.environ.get('JB_BUILD','/tmp/jibo_battery_014_build'))
R=pathlib.Path('/var/minis/shared/jibo_battery_icon/release/0.1.4');R.mkdir(parents=True,exist_ok=True)
A=P/'audit';A.mkdir(exist_ok=True)
for name in ('build_report.json','verification.json','validator_controls.json','build.log'):
 shutil.copyfile(B/name,A/name);shutil.copyfile(B/name,R/name)
report=json.loads((B/'verification.json').read_text());assert report['result']=='STATIC_PASS'
for package in report['packages']:
 source=B/package['name'];assert hashlib.sha256(source.read_bytes()).hexdigest()==package['sha256']
 shutil.copyfile(source,R/source.name);assert (R/source.name).read_bytes()==source.read_bytes()
shutil.copyfile(P/'README_zh.md',R/'README_zh.md')
shutil.copyfile(P/'support.html',R/'support.html')
shutil.copyfile(P/'reference/wechat_sponsor_original.jpeg',R/'SponsorWeChat.jpeg')
assert (R/'support.html').read_bytes()==(P/'support.html').read_bytes()
assert (R/'SponsorWeChat.jpeg').read_bytes()==(P/'reference/wechat_sponsor_original.jpeg').read_bytes()
page=(P/'preview.html').read_text()
asset='layout/Library/PreferenceLoader/Preferences/JiboBatteryIcon@2x.png'
page=page.replace(asset,'data:image/png;base64,'+base64.b64encode((P/asset).read_bytes()).decode())
(R/'preview.html').write_text(page)
preview=pathlib.Path(os.environ.get('JB_PREVIEW_SCREENSHOT',str(P/'preview.png')))
with Image.open(preview) as image:
 image.thumbnail((1200,1200),Image.Resampling.LANCZOS);image.save(R/'preview.png')
for f in A.glob('*.json'):
 if f.name not in ('build_report.json','verification.json','validator_controls.json'):shutil.copyfile(f,R/f.name)
archive=R/'JiboBatteryIcon_0.1.4_source_and_audit.zip'
inputs=[f for f in sorted(P.rglob('*')) if f.is_file() and '__pycache__' not in f.parts]
with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
 for f in inputs:z.write(f,'JiboBatteryIcon/'+str(f.relative_to(P)))
with zipfile.ZipFile(archive) as z:
 assert z.testzip() is None and len(z.infolist())==len(inputs)
 for f in inputs:assert z.read('JiboBatteryIcon/'+str(f.relative_to(P)))==f.read_bytes()
manifest={'version':'0.1.4','runtime_tested':False,'independent_final_signoff':False,'scope':'STATIC_PACKAGE_AND_SOURCE_SNAPSHOT_ONLY','source_zip_members':len(inputs),'files':{}}
for f in sorted(R.iterdir()):
 if f.is_file() and f.name not in ('MANIFEST.json','SHA256SUMS'):
  manifest['files'][f.name]={'bytes':f.stat().st_size,'sha256':hashlib.sha256(f.read_bytes()).hexdigest()}
(R/'MANIFEST.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
files=[f for f in sorted(R.iterdir()) if f.is_file() and f.name!='SHA256SUMS']
(R/'SHA256SUMS').write_text(''.join(hashlib.sha256(f.read_bytes()).hexdigest()+'  '+f.name+'\n' for f in files))
for line in (R/'SHA256SUMS').read_text().splitlines():
 digest,name=line.split('  ',1);assert hashlib.sha256((R/name).read_bytes()).hexdigest()==digest
out=[{'name':f.name,'bytes':f.stat().st_size,'sha256':hashlib.sha256(f.read_bytes()).hexdigest(),'url':'aztut://shared/'+urllib.parse.quote(str(f.relative_to('/var/minis/shared')))} for f in sorted(R.iterdir()) if f.suffix in ('.deb','.zip','.html','.png','.jpeg')]
print(json.dumps({'published':out,'source_zip_members':len(inputs),'release_hashes_checked':len(files)},ensure_ascii=False,indent=2))
