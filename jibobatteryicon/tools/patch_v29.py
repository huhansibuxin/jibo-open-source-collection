# -*- coding: utf-8 -*-
# 修复㉙：把五款外卖车旧数组整体替换为热门电摩新数组，并同步 RGB/FitBox/CenterX/CenterY/ShapeCenterY。
# 幂等：每个 old 串必须恰好出现一次；数组区间按起止标记整体替换。
import io, sys, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORE = os.path.join(ROOT, "src", "JBIconCore.c")
NEW_ARRAYS = os.path.join(ROOT, "tools", "bike_arrays_new.c")

s = io.open(CORE, encoding="utf-8").read()
new_arr = io.open(NEW_ARRAYS, encoding="utf-8").read().rstrip("\n")

def rep(old, new, count=1):
    global s
    n = s.count(old)
    assert n == count, "期望 %d 次，实际 %d 次：\n%s" % (count, n, old[:80])
    s = s.replace(old, new)

# ---------- 1) 五款数组整体替换（BK 定义起点 → JBIconShapeSteps 定义前） ----------
start_marker = "static const JBPathStep JBBlackKnightSteps[] = {"
end_marker = "const JBPathStep *JBIconShapeSteps(int shape, size_t *count) {"
i0 = s.index(start_marker)
i1 = s.index(end_marker)
assert i0 < i1
s = s[:i0] + new_arr + "\n\n" + s[i1:]

# ---------- 2) RGB：九号注释电自→电摩；单车军绿→雅迪冠能蓝 ----------
rep(
 'if(shape==JB_SHAPE_JIUHAO){*red=0.360;*green=0.400;*blue=0.440;return 1;}      /* 九号：枪灰（电自） */',
 'if(shape==JB_SHAPE_JIUHAO){*red=0.360;*green=0.400;*blue=0.440;return 1;}      /* 九号：枪灰（电摩） */')
rep(
 'if(shape==JB_SHAPE_BIKE){*red=0.330;*green=0.470;*blue=0.360;return 1;}        /* 单车：军绿 */',
 'if(shape==JB_SHAPE_BIKE){*red=0.200;*green=0.430;*blue=0.720;return 1;}        /* 雅迪：冠能蓝 */')

# ---------- 3) FitBox：按新 bbox + 约0.3~0.4 描边余量 ----------
rep(
 """ if(shape==JB_SHAPE_BLACKKNIGHT){*w=28.50;*h=14.30;return;}
 if(shape==JB_SHAPE_JIUHAO){*w=26.00;*h=13.50;return;}
 if(shape==JB_SHAPE_NIU){*w=26.30;*h=13.15;return;}
 if(shape==JB_SHAPE_ZEEHO){*w=29.30;*h=13.65;return;}
 if(shape==JB_SHAPE_BIKE){*w=30.40;*h=14.40;return;}""",
 """ if(shape==JB_SHAPE_BLACKKNIGHT){*w=29.00;*h=15.50;return;}
 if(shape==JB_SHAPE_JIUHAO){*w=28.00;*h=15.30;return;}
 if(shape==JB_SHAPE_NIU){*w=28.00;*h=15.00;return;}
 if(shape==JB_SHAPE_ZEEHO){*w=29.60;*h=14.80;return;}
 if(shape==JB_SHAPE_BIKE){*w=28.40;*h=15.00;return;}""")

# ---------- 4) TextCenterX：统一 16.80（实心下车身中部；充电态 +3.2 由调用处处理） ----------
rep(
 """ if(shape==JB_SHAPE_BLACKKNIGHT) return 18.60;
 if(shape==JB_SHAPE_JIUHAO) return 17.50;
 if(shape==JB_SHAPE_NIU) return 18.60;
 if(shape==JB_SHAPE_ZEEHO) return 18.70;
 if(shape==JB_SHAPE_BIKE) return 17.80;""",
 """ if(shape==JB_SHAPE_BLACKKNIGHT) return 16.80;
 if(shape==JB_SHAPE_JIUHAO) return 16.80;
 if(shape==JB_SHAPE_NIU) return 16.80;
 if(shape==JB_SHAPE_ZEEHO) return 16.80;
 if(shape==JB_SHAPE_BIKE) return 16.80;""")

# ---------- 5) TextCenterY：统一 11.20（PIL 预览落在实心下车身） ----------
rep(
 """ if(shape==JB_SHAPE_BLACKKNIGHT) return 9.60;
 if(shape==JB_SHAPE_JIUHAO) return 10.40;
 if(shape==JB_SHAPE_NIU) return 9.28;
 if(shape==JB_SHAPE_ZEEHO) return 9.62;
 if(shape==JB_SHAPE_BIKE) return 10.60;""",
 """ if(shape==JB_SHAPE_BLACKKNIGHT) return 11.20;
 if(shape==JB_SHAPE_JIUHAO) return 11.20;
 if(shape==JB_SHAPE_NIU) return 11.20;
 if(shape==JB_SHAPE_ZEEHO) return 11.20;
 if(shape==JB_SHAPE_BIKE) return 11.20;""")

# ---------- 6) ShapeCenterY：按各车 bbox 中心居中（相对文字对齐会抵消，不影响数字） ----------
rep(
 """ if(shape==JB_SHAPE_TYPE022) return 9.00;
 return 10.0;
}
JBIconGeometry JBIconCalculateShape""",
 """ if(shape==JB_SHAPE_TYPE022) return 9.00;
 if(shape==JB_SHAPE_BLACKKNIGHT) return 9.52;
 if(shape==JB_SHAPE_JIUHAO) return 9.51;
 if(shape==JB_SHAPE_NIU) return 9.57;
 if(shape==JB_SHAPE_ZEEHO) return 9.77;
 if(shape==JB_SHAPE_BIKE) return 9.66;
 return 10.0;
}
JBIconGeometry JBIconCalculateShape""")

io.open(CORE, "w", encoding="utf-8").write(s)
print("JBIconCore.c patched OK, new size", len(s))
