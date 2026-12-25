#!/usr/bin/env python3
"""从 artifact zip 中挑出 deb 与校验文件，写入 packages_deb/ 并生成 SHA256SUMS。"""
import glob
import hashlib
import os
import shutil
import sys
import zipfile

src = sys.argv[1] if len(sys.argv) > 1 else "_dl/art.zip"
out_dir = "packages_deb"
os.makedirs(out_dir, exist_ok=True)

with zipfile.ZipFile(src) as z:
    names = z.namelist()
    print("zip entries:", names)
    z.extractall("_dl/out")

for f in glob.glob("_dl/out/**/*.deb", recursive=True):
    shutil.copy2(f, out_dir)
for f in glob.glob("_dl/out/**/SHA256SUMS.txt", recursive=True):
    shutil.copy2(f, out_dir)

lines = []
for f in sorted(glob.glob(os.path.join(out_dir, "*.deb"))):
    h = hashlib.sha256(open(f, "rb").read()).hexdigest()
    lines.append("%s  %s" % (h, os.path.basename(f)))
with open(os.path.join(out_dir, "SHA256SUMS.txt"), "w") as fp:
    fp.write("\n".join(lines) + "\n")
print("\n".join(lines))
print("files:", sorted(os.listdir(out_dir)))