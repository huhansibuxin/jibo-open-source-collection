#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
CC=${CC:-clang}

# -Wno-newline-eof：文件末尾换行在经由 GitHub API 保存时可能被吞掉，
# 不该因此让 -Werror 把构建打掉。
CFLAGS="-std=c11 -Wall -Wextra -Werror -pedantic -Wno-newline-eof"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

echo '== ring geometry (optimized) =='
"$CC" $CFLAGS -O2 Tests/test_ring.c -lm -o "$TMP/ring"
"$TMP/ring"

echo '== ring geometry (UBSan) =='
"$CC" $CFLAGS -O1 -g -fsanitize=undefined -fno-sanitize-recover=all \
      Tests/test_ring.c -lm -o "$TMP/ring-ubsan"
"$TMP/ring-ubsan"

echo '== clip model (optimized) =='
"$CC" $CFLAGS -O2 Tests/test_clip.c -o "$TMP/clip"
"$TMP/clip"

echo '== clip model (UBSan) =='
"$CC" $CFLAGS -O1 -g -fsanitize=undefined -fno-sanitize-recover=all \
      Tests/test_clip.c -o "$TMP/clip-ubsan"
"$TMP/clip-ubsan"

# 下面三项是 python 层的静态契约检查，不需要 Apple SDK。
# icon 放最后，因为它是唯一一个真跑像素渲染的（iSH 上约 10 秒，CI 上秒级）。
echo '== preferences contract =='
python3 Tests/test_prefs_contract.py

echo '== live contract =='
python3 Tests/test_live_contract.py

echo '== metadata deployability =='
python3 Tests/test_deployment.py

echo '== icon pixels =='
python3 Tests/test_icon.py