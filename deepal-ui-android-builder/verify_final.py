#!/usr/bin/env python3
"""Reconstruct and verify the existing signed release; never build or sign."""
import base64,hashlib,io,json,os,pathlib,re,subprocess,zipfile
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
R=pathlib.Path.cwd(); M=json.loads((R/'encrypted-results/final-verification-manifest.json').read_text()); O=R/'final-verification';O.mkdir(exist_ok=True)
def digest(b):return hashlib.sha256(b).hexdigest()
def decrypt(b):
    assert b[:10]==b'DEEPALENC1','bad encrypted header'
    return AESGCM(base64.b64decode(os.environ['TRANSPORT_KEY'],validate=True)).decrypt(b[10:22],b[22:],None)
base=(R/M['base_file']).read_bytes();assert digest(base)==M['base_encrypted_sha256'],'encrypted base hash mismatch'
with zipfile.ZipFile(io.BytesIO(decrypt(base))) as z:old=z.read(M['base_apk'])
assert digest(old)==M['base_apk_sha256'],'unsigned base APK hash mismatch'
enc=base64.b64decode(''.join((R/n).read_text().strip() for n in M['delta_files']),validate=True)
assert len(enc)==M['delta_encrypted_bytes'] and digest(enc)==M['delta_encrypted_sha256'],'encrypted delta mismatch'
delta=decrypt(enc);assert len(delta)==M['delta_bytes'] and digest(delta)==M['delta_sha256'],'delta mismatch'
work=R/'verify-work';work.mkdir(exist_ok=True);(work/'base.apk').write_bytes(old);(work/'final.xdelta').write_bytes(delta)
subprocess.run(['xdelta3','-d','-s',str(work/'base.apk'),str(work/'final.xdelta'),str(work/'verify.apk')],check=True)
apk=work/'verify.apk';signed=apk.read_bytes();assert len(signed)==M['final_bytes'] and digest(signed)==M['final_sha256'],'final signed APK mismatch'
sdk=pathlib.Path(os.environ.get('ANDROID_HOME',os.environ.get('ANDROID_SDK_ROOT','/usr/local/lib/android/sdk')))
tools=sorted((p for p in (sdk/'build-tools').iterdir() if (p/'apksigner').exists()),key=lambda p:[int(x) for x in re.findall(r'\d+',p.name)])[-1]
def run(args,name):
    p=subprocess.run([str(a) for a in args],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    (O/(name+'.log')).write_text(p.stdout);print(p.stdout,flush=True);assert p.returncode==0,name+' failed';return p.stdout
signature=run([tools/'apksigner','verify','--verbose','--print-certs','--min-sdk-version','23',apk],'apksigner-verify')
assert re.search(r'Verified using v1 scheme[^\n]*true',signature) and re.search(r'Verified using v2 scheme[^\n]*true',signature),'v1 and v2 required'
run([tools/'zipalign','-c','-p','-v','4',apk],'zipalign-check')
cert=re.search(r'(?:Signer #1|V2 Signer):? certificate SHA-256 digest:\s*([0-9a-fA-F]{64})',signature);assert cert,'certificate digest missing in SDK output'
assert cert.group(1).lower()=='9dee4ae6e83e646e7ef28eb03a80bb15c867d4825daeff6facfb839e1fcce7bc'
permissions=run([tools/'aapt','dump','permissions',apk],'aapt-permissions');assert 'android.permission.INTERNET' not in permissions
run([tools/'aapt','dump','badging',apk],'aapt-badging')
report={'success':True,'verified_existing_local_copy':True,'sha256':digest(signed),'bytes':len(signed),'certificate_sha256':cert.group(1).lower(),'signature_v1':True,'signature_v2':True,'zipalign':True,'no_network_permission':True,'min_sdk':23,'build_tools':tools.name,'workflow_run_id':os.environ.get('GITHUB_RUN_ID'),'no_runtime_test':True}
(O/'final-verification.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2),flush=True)
