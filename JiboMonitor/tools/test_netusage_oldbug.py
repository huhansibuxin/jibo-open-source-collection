#!/usr/bin/env python3
"""反例：证明 1.0.3 初稿的 IfIndex 版本在真实 schema 上必然失败。"""
import sqlite3

DB = "/tmp/test_datausage.sqlite"
h = sqlite3.connect(DB)

# 旧版搜索条件：同一张表里同时有 bundle 列 + WifiIn + WifiOut
found = None
for (tn,) in h.execute("SELECT name FROM sqlite_master WHERE type='table'"):
    cols = [r[1].lower() for r in h.execute("PRAGMA table_info(%s)" % tn)]
    lb = any(c in ("procname", "bundlename", "bundleid") for c in cols)
    li = "wifiin" in cols
    lo = "wifiout" in cols
    if lb and li and lo:
        found = tn
        break

print("旧版匹配到的表:", found)
if found is None:
    print("结论: 旧写法在任何真实表上都匹配不到 → 必然退化为写死的 LiveUsage JOIN")
    print("      且旧代码 JOIN 用的是 p.BundleName（真实表没有此列）→ SQL 直接报错")
cols = [r[1] for r in h.execute("PRAGMA table_info(Process)")]
print("Process 表实际列:", cols)
print("旧 JOIN 引用的 BundleName 存在?", "BundleName" in cols)
h.close()