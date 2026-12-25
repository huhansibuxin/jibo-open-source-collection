#!/usr/bin/env python3
"""用真实 iOS DataUsage.sqlite 表结构验证 jmctl/netusage 的 schema 探测与 JOIN 逻辑。"""
import os, sqlite3, sys

DB = "/tmp/test_datausage.sqlite"
if os.path.exists(DB):
    os.remove(DB)

# 按 iOS 15-17 的真实结构建库
c = sqlite3.connect(DB)
c.executescript("""
CREATE TABLE Process (Id INTEGER PRIMARY KEY, ProcName TEXT, FirstTime INTEGER, LastTime INTEGER);
CREATE TABLE LiveUsage (
  Id INTEGER PRIMARY KEY, ProcId INTEGER, Timestamp REAL,
  WifiIn INTEGER, WifiOut INTEGER, WwanIn INTEGER, WwanOut INTEGER,
  WifiExpensiveIn INTEGER, WifiExpensiveOut INTEGER
);
CREATE TABLE Bundle (Id INTEGER PRIMARY KEY, BundleName TEXT);
""")
procs = [(1, "com.tencent.xin"), (2, "com.apple.mobilesafari"), (3, "com.jibo.monitor")]
for pid, name in procs:
    c.execute("INSERT INTO Process (Id, ProcName) VALUES (?,?)", (pid, name))

rows = [
    (1, 1, 1000.0, 5_000_000, 2_000_000, 900_000, 300_000),
    (2, 1, 2000.0, 1_000_000,   400_000,  50_000,  10_000),
    (3, 2, 3000.0, 8_000_000, 3_000_000,       0,       0),
    (4, 3, 4000.0,   200_000,    80_000,       0,       0),
]
for r in rows:
    c.execute("INSERT INTO LiveUsage (Id,ProcId,Timestamp,WifiIn,WifiOut,WwanIn,WwanOut) "
              "VALUES (?,?,?,?,?,?,?)", r)
c.commit()
c.close()

expected = {
    "com.tencent.xin":       (6_000_000, 2_400_000, 950_000, 310_000),
    "com.apple.mobilesafari": (8_000_000, 3_000_000, 0, 0),
    "com.jibo.monitor":     (200_000, 80_000, 0, 0),
}

# ---- 复刻 jmctl 的探测逻辑 ----
h = sqlite3.connect(DB)
tblBytes = cBund = cProcId = None
cWiIn = cWiOut = cWwIn = cWwOut = None
tblProc = cProcName = None

for (tn,) in h.execute("SELECT name FROM sqlite_master WHERE type='table'"):
    if not all(ch.isalnum() or ch == "_" for ch in tn):
        continue
    cols = [r[1] for r in h.execute("PRAGMA table_info(%s)" % tn)]
    lb = lpid = li = lo = ci = co = None
    for cn in cols:
        low = cn.lower()
        if lb is None and low in ("procname", "bundlename", "bundleid"): lb = cn
        if lpid is None and low == "procid": lpid = cn
        if li is None and low in ("wifiin",): li = cn
        if lo is None and low in ("wifiout",): lo = cn
        if ci is None and low == "wwanin": ci = cn
        if co is None and low == "wwanout": co = cn
    if tblProc is None and lb:
        tblProc, cProcName = tn, lb
    if tblBytes is None and li and lo:
        tblBytes, cWiIn, cWiOut = tn, li, lo
        cWwIn, cWwOut = ci, co
        cBund = lb
        cProcId = lpid

print("探测结果: tblBytes=%s cBund=%s cProcId=%s" % (tblBytes, cBund, cProcId))
print("          tblProc=%s cProcName=%s" % (tblProc, cProcName))

if cBund:
    nameExpr = "%s.%s" % (tblBytes, cBund)
    sql = ("SELECT %s, SUM(%s), SUM(%s), SUM(%s), SUM(%s) FROM %s GROUP BY %s"
           % (nameExpr, cWiIn, cWiOut, cWwIn or "0", cWwOut or "0", tblBytes, nameExpr))
else:
    nameExpr = "p.%s" % cProcName
    sql = ("SELECT %s, SUM(u.%s), SUM(u.%s), SUM(u.%s), SUM(u.%s) "
           "FROM %s u JOIN %s p ON u.%s = p.%s GROUP BY %s"
           % (nameExpr, cWiIn, cWiOut, cWwIn or "0", cWwOut or "0",
              tblBytes, tblProc, cProcId, "Id", nameExpr))

print("SQL:", sql)
got = {}
for bid, wi, wo, ci, co in h.execute(sql):
    got[bid] = (wi or 0, wo or 0, ci or 0, co or 0)
h.close()

ok = True
for bid, exp in expected.items():
    act = got.get(bid)
    mark = "OK " if act == exp else "FAIL"
    if act != exp:
        ok = False
    print("%s %-24s 期望=%s 实际=%s" % (mark, bid, exp, act))

print("\n结论:", "JOIN 逻辑正确" if ok else "JOIN 逻辑错误")
sys.exit(0 if ok else 1)