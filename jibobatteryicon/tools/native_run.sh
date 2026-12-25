#!/bin/sh
set -eu
TOOL=$1; shift
G=${JB_GLIBC:-/tmp/ml-glibc235}
U=${JB_TOOLCHAIN:-/tmp/jm-official-toolchain}
export LD_PRELOAD="$G/stat-compat.so"
LIBS="$U/linux/iphone/lib:$G/lib/aarch64-linux-gnu:$G/usr/lib/aarch64-linux-gnu:$U/glibc/usr/lib/aarch64-linux-gnu:$U/glibc/lib/aarch64-linux-gnu:$U/glibc231/lib/aarch64-linux-gnu"
exec "$G/lib/aarch64-linux-gnu/ld-linux-aarch64-ish.so.1" --inhibit-cache --library-path "$LIBS" "$U/linux/iphone/bin/$TOOL" "$@"
