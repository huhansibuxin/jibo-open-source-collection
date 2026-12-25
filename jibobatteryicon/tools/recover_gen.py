# -*- coding: utf-8 -*-
# 从 trajectory.jsonl 重放 Write/Edit，还原 gen_new_shapes.py / gen_bikes.py / text_check.py，
# 然后执行生成五款电摩 C 数组到 tools/bike_arrays_new.c（持久化，避免 /tmp 被清）。
import json, os, sys

TRAJ = "/home/user/.doubao/agent_mode/workspace/.sessions/38458233331562498/agents/m_0cwGSuxH6Lo/system/trajectory.jsonl"
OUTDIR = "/home/user/Doubao/chats/38458233331562498/JiboBatteryIcon/tools"
os.makedirs(OUTDIR, exist_ok=True)

rows = [json.loads(l) for l in open(TRAJ, encoding="utf-8") if l.strip()]
targets = {"gen_new_shapes.py": None, "gen_bikes.py": None, "text_check.py": None}
ops = {k: [] for k in targets}
for i, o in enumerate(rows):
    for tc in (o.get("tool_calls") or []):
        fn = tc.get("function", {})
        name = fn.get("name")
        if name not in ("Write", "Edit", "MultiEdit"):
            continue
        a = fn.get("arguments")
        if isinstance(a, str):
            try:
                a = json.loads(a)
            except Exception:
                continue
        if not isinstance(a, dict):
            continue
        base = a.get("file_path", "").split("/")[-1]
        if base in targets:
            ops[base].append((i, name, a))

def replay(base):
    content = None
    for i, name, a in ops[base]:
        if name == "Write":
            content = a.get("content", "")
        elif name == "Edit":
            old = a.get("old_string", ""); new = a.get("new_string", "")
            ra = a.get("replace_all", False)
            if content is None:
                continue
            if old not in content:
                print(f"  !! {base} row{i} old_string NOT FOUND")
                continue
            content = content.replace(old, new) if ra else content.replace(old, new, 1)
        elif name == "MultiEdit":
            for e in a.get("edits", []):
                old = e.get("old_string", ""); new = e.get("new_string", "")
                if content is not None and old in content:
                    content = content.replace(old, new, 1)
    return content

for base in targets:
    c = replay(base)
    if c is None:
        print("MISSING", base); continue
    p = os.path.join(OUTDIR, "rec_" + base)
    open(p, "w", encoding="utf-8").write(c)
    print("RECOVERED", base, len(c), "->", p)

# 执行 gen_bikes：它会 open('/tmp/gen_new_shapes.py')，所以把恢复的库放到 /tmp（同一次进程内有效）
gns = replay("gen_new_shapes.py")
gb = replay("gen_bikes.py")
open("/tmp/gen_new_shapes.py", "w", encoding="utf-8").write(gns)
open("/tmp/gen_bikes.py", "w", encoding="utf-8").write(gb)

# 拦截 gen_bikes 的输出路径：直接 exec 后把 /tmp/bike_arrays.c 复制到 OUTDIR
ns = {"__name__": "__main__"}
try:
    exec(compile(gb, "/tmp/gen_bikes.py", "exec"), ns)
except SystemExit:
    pass
src = "/tmp/bike_arrays.c"
if os.path.exists(src):
    data = open(src, encoding="utf-8").read()
    open(os.path.join(OUTDIR, "bike_arrays_new.c"), "w", encoding="utf-8").write(data)
    print("BIKE ARRAYS bytes", len(data), "lines", data.count("\n") + 1)
else:
    print("!! /tmp/bike_arrays.c not produced")

# 打印 text_check.py 供核对模型
tc = replay("text_check.py")
if tc:
    print("===== text_check.py =====")
    print(tc)
