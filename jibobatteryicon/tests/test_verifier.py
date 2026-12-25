#!/usr/bin/env python3
import contextlib,io,runpy,pathlib,struct,json,hashlib
P=pathlib.Path(__file__).resolve().parents[1]
with contextlib.redirect_stdout(io.StringIO()):v=runpy.run_path(str(P/'tools/verify.py'))
checks=[]
def reject(raw,label,name,mutate):
 b=bytearray(raw);mutate(b)
 try:v['macho'](bytes(b),require_no_classes=True)
 except (AssertionError,ValueError,struct.error) as e:checks.append({'binary':label,'case':name,'rejected':True,'reason':str(e)})
 else:raise AssertionError('validator accepted '+label+' '+name)
def controls(path,label):
 raw=(v['B']/path).read_bytes();start=struct.unpack_from('>I',raw,16)[0]
 reject(raw,label,'fat subtype changed to old ABI',lambda b:struct.pack_into('>I',b,32,2))
 reject(raw,label,'TEXT code bit changed',lambda b:b.__setitem__(start+16384,b[start+16384]^1))
 o=start+32;signature=None
 for _ in range(struct.unpack_from('<I',raw,start+16)[0]):
  c,n=struct.unpack_from('<II',raw,o)
  if c==0x1d:signature=struct.unpack_from('<I',raw,o+8)[0]
  o+=n
 so=start+signature;nb=struct.unpack_from('>I',raw,so+8)[0]
 for i in range(nb):
  typ,rel=struct.unpack_from('>II',raw,so+12+8*i)
  if typ==0:cd=so+rel
 hoff=struct.unpack_from('>I',raw,cd+16)[0]
 reject(raw,label,'signed page hash changed',lambda b:b.__setitem__(cd+hoff,b[cd+hoff]^1))
 reject(raw,label,'execSegLimit zero',lambda b:struct.pack_into('<Q',b,cd+72,0))
controls('JiboBatteryIcon.dylib','battery')
controls('JiboBatteryPrefsActions.dylib','support_actions')
report={'result':'PASS','controls':checks,'verifier_sha256':hashlib.sha256((P/'tools/verify.py').read_bytes()).hexdigest(),'runtime_tested':False}
(v['B']/'validator_controls.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps(report,indent=2))
