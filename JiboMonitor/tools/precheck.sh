#!/bin/sh
# 本地/CI 通用快速校验：语法 + 流量 schema 逻辑 + 关键缺陷回归
set -u
cd "$(dirname "$0")/.." || exit 1
FAIL=0

echo "=== 1. 助手语法检查 ==="
# 优先级：Theos 链好的 iOS SDK > 本地 stub 头 > 跳过
# 绝不能用 macOS 主机头去检查 iOS 私有头（sys/proc.h、libproc.h 字段不同，必然误报）
SDK=""
if command -v xcrun >/dev/null 2>&1; then
  SDK=$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null)
fi
if [ -z "$SDK" ] && [ -d "$(dirname "$0")/../theos/sdks" ]; then
  SDK=$(ls -d "$(dirname "$0")"/../theos/sdks/iPhoneOS*.sdk 2>/dev/null | head -1)
fi

if command -v clang >/dev/null 2>&1 && [ -n "$SDK" ] && [ -d "$SDK" ]; then
  clang -fsyntax-only -target arm64-apple-ios15.0 -isysroot "$SDK" \
        -Wall -Wextra -Wno-unused-parameter -include stdbool.h \
        -Iinclude -IJiboMonitor -I. jmctl/main.c \
    && echo "OK  jmctl/main.c (iOS SDK: $SDK)" \
    || { echo "FAIL jmctl/main.c"; FAIL=1; }
elif command -v clang >/dev/null 2>&1 && [ -d /tmp/stub ]; then
  clang -fsyntax-only -I/tmp/stub -include stdbool.h -Iinclude -IJiboMonitor -I. jmctl/main.c \
    && echo "OK  jmctl/main.c (stub 头)" \
    || { echo "FAIL jmctl/main.c"; FAIL=1; }
else
  echo "SKIP 无 iOS SDK 也无 stub 头，跳过语法检查（交由 make 编译验证）"
fi

echo "=== 2. 流量 schema 逻辑 ==="
python3 tools/test_netusage_schema.py >/tmp/_t1.log 2>&1 \
  && echo "OK  真实 LiveUsage/Process JOIN" || { echo "FAIL 流量 JOIN"; cat /tmp/_t1.log; FAIL=1; }

echo "=== 3. 关键缺陷回归检查 ==="
check() {
  desc="$1"; pattern="$2"; file="$3"; want="$4"
  if [ "$want" = "absent" ]; then
    if grep -q "$pattern" "$file" 2>/dev/null; then
      echo "FAIL $desc ($file 仍含 $pattern)"; FAIL=1
    else
      echo "OK   $desc"
    fi
  else
    if grep -q "$pattern" "$file" 2>/dev/null; then
      echo "OK   $desc"
    else
      echo "FAIL $desc ($file 缺少 $pattern)"; FAIL=1
    fi
  fi
}

check "root CPU 使用独立基线" "_prevCpuRoot" "JiboMonitor/JMCollector.m" "present"
check "已移除死字典 _prevNet" "_prevNet\[" "JiboMonitor/JMCollector.m" "absent"
check "已移除死字典声明 _prevNet;" "_prevNet;" "JiboMonitor/JMCollector.m" "absent"
check "磁盘用累计字节差" "_prevDiskReadCum" "JiboMonitor/JMCollector.m" "present"
check "setuid 助手优先直连" "denied = YES" "JiboMonitor/JMAudit.m" "present"
check "助手用 CF 解析 Info.plist" "plist_bundle_id" "jmctl/main.c" "present"
check "已移除 strstr 找 bundle" "strstr(buf, bundle)" "jmctl/main.c" "absent"
check "IOMasterPort 未被调用(Collector)" "dlsym(iokit, \"IOMasterPort\")" "JiboMonitor/JMCollector.m" "absent"
check "IOMasterPort 未被调用(助手)" "dlsym(iokit, \"IOMasterPort\")" "jmctl/main.c" "absent"
check "kIOMasterPortDefault 直接用" "mach_port_t port = 0;" "JiboMonitor/JMCollector.m" "present"
check "流量失效清空" "invalidateNetUsage" "JiboMonitor/JMCollector.m" "present"

echo
if [ "$FAIL" = "0" ]; then echo "全部通过"; else echo "有失败项"; fi
exit $FAIL