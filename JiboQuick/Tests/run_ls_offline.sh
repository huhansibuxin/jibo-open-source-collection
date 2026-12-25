#!/bin/sh
# run_ls_offline.sh — 长截图算法层离线回归（5 套 / 162 项）
#
# 为什么要有这一步：长截图的正确性（位移估计、周期歧义裁决、静止判定、
# 拼接画布、PNG 编码）全在纯 C 里，能用合成页面离线验完，不必上真机。
# 这里跑的是**项目里的移植版**（Sources/ls），不是上游原始目录，
# 所以参数改动（裁剪比例、画布上限、列抽样）也会被一并锁住。
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)
OUT=${1:-/tmp/ls_offline}
CC=${CC:-cc}
mkdir -p "$OUT"

CFLAGS="-O2 -std=c11 -ISources/ls -ITests/ls"
LIBS="-lz -lm"

build() {
    name=$1; shift
    printf "[build] %-14s ... " "$name"
    if $CC $CFLAGS -o "$OUT/$name" "$@" $LIBS 2>"$OUT/$name.log"; then
        echo ok
    else
        echo FAIL; cat "$OUT/$name.log"; return 1
    fi
}

SCENE="Tests/ls/scene.c Tests/ls/scene2.c"
ALGO="Sources/ls/JLSFrame.c Sources/ls/JLSTrack.c Sources/ls/JLStitch.c Sources/ls/JLSPng.c"

build test_core     Tests/ls/test_core.c $SCENE $ALGO
build test_periodic Tests/ls/test_periodic.c $SCENE $ALGO
build test_flow     Tests/ls/test_flow.c Sources/ls/JLSFlow.c
build test_queue    Tests/ls/test_queue.c Sources/ls/JLSQueue.c Sources/ls/JLSFrame.c
build test_e2e      Tests/ls/test_e2e.c $SCENE $ALGO Sources/ls/JLSFlow.c \
                    Sources/ls/JLSQueue.c Sources/ls/JLSStitchCore.c Tests/ls/host_stubs.c

FAILED=0
TOTAL=0
for t in test_core test_periodic test_flow test_queue test_e2e; do
    LINE=$("$OUT/$t" 2>&1 | grep RESULT || echo "RESULT: pass=0 fail=1")
    echo "$t  $LINE"
    P=$(echo "$LINE" | sed -n 's/.*pass=\([0-9]*\).*/\1/p')
    F=$(echo "$LINE" | sed -n 's/.*fail=\([0-9]*\).*/\1/p')
    TOTAL=$((TOTAL + ${P:-0}))
    [ "${F:-1}" -ne 0 ] && FAILED=$((FAILED+1)) && "$OUT/$t" 2>&1 | grep FAIL || true
done

echo "longshot offline: checks=$TOTAL suites_failed=$FAILED"
[ "$FAILED" -eq 0 ]
