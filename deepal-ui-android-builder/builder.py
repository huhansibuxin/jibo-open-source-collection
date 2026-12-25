#!/usr/bin/env python3
"""Hash-checked encrypted build; no signing keys are used on this runner."""
import base64,hashlib,json,os,pathlib,subprocess,sys,urllib.request,zipfile,io
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
root=pathlib.Path.cwd();out=root/'output';out.mkdir(exist_ok=True);report={};code=1
try:
    key=base64.b64decode(os.environ['TRANSPORT_KEY'])
    data=urllib.request.urlopen(os.environ['PAYLOAD_URL'],timeout=180).read()
    assert hashlib.sha256(data).hexdigest()==os.environ['PAYLOAD_SHA256'],'payload hash mismatch'
    assert data[:10]==b'DEEPALENC1','bad encryption format'
    raw=AESGCM(key).decrypt(data[10:22],data[22:],None)
    work=root/'work';work.mkdir(exist_ok=True)
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        for n in z.namelist():
            assert not n.startswith('/') and '..' not in pathlib.PurePosixPath(n).parts
        z.extractall(work)
    report['payload_sha256']=hashlib.sha256(raw).hexdigest()
    code=subprocess.call([sys.executable,'remote_build.py',os.environ['OPERATION']],cwd=work)
    report['exit_code']=code
    result=io.BytesIO()
    with zipfile.ZipFile(result,'w',zipfile.ZIP_DEFLATED) as z:
        z.writestr('transport-report.json',json.dumps(report))
        for p in sorted((work/'result').rglob('*')):
            if p.is_file():z.write(p,str(p.relative_to(work/'result')))
    nonce=os.urandom(12);cipher=b'DEEPALENC1'+nonce+AESGCM(key).encrypt(nonce,result.getvalue(),None)
    (out/'android-result.enc').write_bytes(cipher)
    report['result_sha256']=hashlib.sha256(cipher).hexdigest();report['result_bytes']=len(cipher)
except Exception as e:report['error']=type(e).__name__+': '+str(e)
(out/'report.json').write_text(json.dumps(report,indent=2));print('BUILD_REPORT '+json.dumps(report),flush=True);sys.exit(code)
