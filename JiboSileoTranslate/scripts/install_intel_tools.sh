#!/bin/bash
# Disposable Intel GitHub macOS runner only. No brew invocation.
set -euo pipefail
[[ $(uname -s) == Darwin && $(uname -m) == x86_64 ]] || { echo 'Requires Intel macOS' >&2; exit 1; }
PYTHON=$(xcrun --find python3)
W=$(mktemp -d "${TMPDIR:-/tmp}/jibo-intel.XXXXXX")
cd "$W"
# Hashes: Homebrew/homebrew-core@d4d3052274b6f3b199fbfaba2108285c684e0e3f.
cat > bottles.tsv <<'BOTTLES'
dpkg 1.22.21 600f2217dce1fd62e49b82b253d81f4c86f322e05e46aea862e9363194c801f5
ldid 2.1.5_1 a2b4c79cc1cdc1cc91cd7a9474f5edbdd7ed299aad720c65a8e63bbb68d594b0
xz 5.8.1 87c3638621021437d470c7f650336da533fa41222dfe54b94473bbea2acf6bbd
gettext 0.26 87ac92958d68cfd4c000879302cc8237f9ab38aec9429c6970b31667c3d53870
libmd 1.1.0 92750c60e0d59b9f5e9fd48f80031c957ae8d2f833dca196f1dfa9a36504cf05
libplist 2.7.0 1ee2a67e37b9aa465a9ce313101ab32cd3bc4959c6613c6cf844d01ce078adc3
openssl@3 3.5.2 dcbc84c30251575424915590a347d12f89088e055a76da319422f887d9e71faf
gnu-tar 1.35 a9a0d278cd686a626b45cbfd43aa8f34adbf8347c1f58c3849e9dc7f78016b4b
BOTTLES
sudo mkdir -p /usr/local/Cellar /usr/local/opt
while read -r name ver hash; do
  repo=${name/@//}
  # QQ== is a public anonymous marker, not a user credential.
  /usr/bin/curl -fLsS --retry 3 -H 'Authorization: Bearer QQ==' \
    "https://ghcr.io/v2/homebrew/core/$repo/blobs/sha256:$hash" -o "$name.tgz"
  printf '%s  %s\n' "$hash" "$name.tgz" | shasum -a 256 -c -
  /usr/bin/tar -tzf "$name.tgz" | grep "^$name/$ver/" >/dev/null
  sudo /usr/bin/tar -xzf "$name.tgz" -C /usr/local/Cellar
done < bottles.tsv
# Only dpkg's hardcoded GNU tar executable needs an opt symlink. Never
# redirect shared OpenSSL/gettext/xz opt paths used by runner curl/git/python.
if [[ -e /usr/local/opt/gnu-tar && ! -L /usr/local/opt/gnu-tar ]]; then exit 1; fi
sudo ln -sfn /usr/local/Cellar/gnu-tar/1.35 /usr/local/opt/gnu-tar
sudo "$PYTHON" - <<'PY'
from pathlib import Path
import subprocess as s
versions=dict(line.split()[:2] for line in Path('bottles.tsv').read_text().splitlines())
files='''xz/5.8.1/lib/liblzma.5.dylib
gettext/0.26/lib/libintl.8.dylib
libmd/1.1.0/lib/libmd.0.dylib
libplist/2.7.0/lib/libplist-2.0.4.dylib
openssl@3/3.5.2/lib/libcrypto.3.dylib
xz/5.8.1/bin/xz
ldid/2.1.5_1/bin/ldid
dpkg/1.22.21/libexec/bin/dpkg-deb'''.splitlines()
def relocate(x):
 x=x.replace('@@HOMEBREW_PREFIX@@','/usr/local').replace('@@HOMEBREW_CELLAR@@','/usr/local/Cellar')
 for name,version in versions.items():
  x=x.replace('/usr/local/opt/'+name+'/', '/usr/local/Cellar/'+name+'/'+version+'/')
 return x
for rel in files:
 p=str(Path('/usr/local/Cellar')/rel)
 deps=s.check_output(['/usr/bin/otool','-L',p],text=True).splitlines()[1:]
 for line in deps:
  old=line.strip().split(' (compatibility version',1)[0]
  new=relocate(old)
  if new!=old:
   assert Path(new).exists(),new
   s.run(['/usr/bin/install_name_tool','-change',old,new,p],check=True)
 if p.endswith('.dylib'):
  for old in s.check_output(['/usr/bin/otool','-D',p],text=True).splitlines()[1:]:
   if relocate(old)!=old:s.run(['/usr/bin/install_name_tool','-id',relocate(old),p],check=True)
 s.run(['/usr/bin/codesign','--force','--sign','-','--timestamp=none',p],check=True)
 assert '@@HOMEBREW_' not in s.check_output(['/usr/bin/otool','-L',p],text=True),p
PY
TOOLPATH='/usr/local/Cellar/dpkg/1.22.21/libexec/bin:/usr/local/Cellar/ldid/2.1.5_1/bin:/usr/local/Cellar/xz/5.8.1/bin:/usr/local/Cellar/gnu-tar/1.35/bin'
export PATH="$TOOLPATH:$PATH"
dpkg-deb --version
T=$(mktemp -d "$W/check.XXXXXX")
mkdir -p "$T/in/DEBIAN" "$T/in/usr/share/jibo-check"
printf 'Package: jibo-tools-check\nVersion: 1.0\nArchitecture: iphoneos-arm64\nMaintainer: Test <test@example.invalid>\nName: 季伯 sileo 翻译\nDescription: real dpkg-deb smoke check\n' > "$T/in/DEBIAN/control"
printf 'payload\n' > "$T/in/usr/share/jibo-check/payload"
dpkg-deb --root-owner-group -Zgzip -b "$T/in" "$T/check.deb"
dpkg-deb -R "$T/check.deb" "$T/out"
cmp "$T/in/usr/share/jibo-check/payload" "$T/out/usr/share/jibo-check/payload"
[[ $(dpkg-deb -f "$T/check.deb" Name) == '季伯 sileo 翻译' ]]
[[ $(dpkg-deb -f "$T/check.deb" Architecture) == iphoneos-arm64 ]]
dpkg-deb --fsys-tarfile "$T/check.deb" | "$PYTHON" -c 'import sys,tarfile; t=tarfile.open(fileobj=sys.stdin.buffer,mode="r|"); seen=False
for m in t:
 assert m.uid==m.gid==0,m
 if m.name.endswith("usr/share/jibo-check/payload"):
  assert t.extractfile(m).read()==b"payload\n"; seen=True
assert seen'
cp /usr/bin/true "$T/true"
chmod u+w "$T/true"
ldid -S "$T/true"
if [[ -n ${GITHUB_PATH:-} ]]; then printf '%s\n' "${TOOLPATH//:/$'\n'}" >> "$GITHUB_PATH"; fi
printf 'PASS: real Intel dpkg-deb/ldid closure; cache %s\n' "$W"
