#!/usr/bin/env python3
"""Apply .payload/patch.NN (base64 + xz + unified diff), with legacy tar support."""
import base64, hashlib, lzma, os, subprocess, sys, tarfile, io
ROOT=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PD=os.path.join(ROOT,'.payload'); SHA=os.path.join(PD,'PAYLOAD_SHA256')
SCRIPTS=('preinst','postinst','prerm','postrm','extrainst_')
def fix_modes():
 d=os.path.join(ROOT,'layout','DEBIAN')
 if os.path.isdir(d):
  for n in os.listdir(d):
   if n in SCRIPTS: os.chmod(os.path.join(d,n),0o755)
def main():
 if not os.path.isdir(PD): fix_modes(); return 0
 files=sorted(x for x in os.listdir(PD) if x.startswith('patch.'))
 mode='patch'
 if not files:
  files=sorted(x for x in os.listdir(PD) if x.startswith('chunk.')); mode='tar'
 if not files: fix_modes(); return 0
 parts=[]
 for n in files:
  s=open(os.path.join(PD,n),encoding='ascii').read().strip()
  if mode=='patch':
   if not s.startswith('X'):
    print('bad patch sentinel:',n); return 1
   s=s[1:]
  parts.append(s)
 raw=base64.b64decode(''.join(parts)); digest=hashlib.sha256(raw).hexdigest()
 print('payload chunks:',len(files),'sha256:',digest)
 if os.path.isfile(SHA):
  expect=open(SHA,encoding='ascii').read().strip().split()[0]
  if digest!=expect: print('payload sha mismatch:',expect); return 1
 if mode=='patch':
  p=os.path.join(PD,'_apply.diff'); open(p,'wb').write(lzma.decompress(raw))
  r=subprocess.run(['patch','-p1','--dry-run','-f','-i',p],cwd=ROOT,capture_output=True)
  print(r.stdout.decode(errors='replace')[-3000:])
  if r.returncode: print(r.stderr.decode(errors='replace')[-2000:]); return 1
  r=subprocess.run(['patch','-p1','-f','-i',p],cwd=ROOT,capture_output=True)
  print(r.stdout.decode(errors='replace')[-3000:])
  if r.returncode: print(r.stderr.decode(errors='replace')[-2000:]); return 1
  os.unlink(p)
 else:
  tf=tarfile.open(fileobj=io.BytesIO(lzma.decompress(raw)))
  for m in tf.getmembers():
   if not m.isfile(): continue
   rel=m.name[4:] if m.name.startswith('src/') else m.name
   if not rel or rel.startswith('/') or '..' in rel.split('/'): continue
   dst=os.path.join(ROOT,rel); os.makedirs(os.path.dirname(dst),exist_ok=True)
   with open(dst,'wb') as f: f.write(tf.extractfile(m).read())
 fix_modes(); return 0
if __name__=='__main__': sys.exit(main())