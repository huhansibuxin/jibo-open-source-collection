#!/bin/sh
set -eu
G=${JB_GLIBC:-/tmp/ml-glibc235}
U=${JB_TOOLCHAIN:-/tmp/jm-official-toolchain}
S=${JB_SWIFT_ROOT:-/tmp/jm-swift62/swift-6.2-RELEASE-ubuntu22.04-aarch64}
export LD_PRELOAD="$G/stat-compat.so"
LIBS="$G/lib/aarch64-linux-gnu:$G/usr/lib/aarch64-linux-gnu:$U/glibc/usr/lib/aarch64-linux-gnu:$U/glibc/lib/aarch64-linux-gnu:$U/glibc231/lib/aarch64-linux-gnu"
exec "$G/lib/aarch64-linux-gnu/ld-linux-aarch64-ish.so.1" --inhibit-cache --library-path "$LIBS" "$S/usr/bin/clang-17" -fintegrated-cc1 -resource-dir "$S/usr/lib/clang/17" "$@"
