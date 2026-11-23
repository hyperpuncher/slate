#!/usr/bin/env bash
set -euo pipefail

target="${1:-odroid}"
sysroot=".cache/sysroot-arm64"

mkdir -p "$sysroot/usr/lib" "$sysroot/usr/include"
ln -sfn usr/lib "$sysroot/lib"
ln -sfn usr/lib "$sysroot/lib64"

echo "syncing aarch64 sysroot from $target -> $sysroot ..."
ssh "$target" '
	cd /
	shopt -s nullglob
	tar -czf - \
		usr/lib/crt*.o \
		usr/lib/Scrt*.o \
		usr/lib/Mcrt*.o \
		usr/lib/gcrt*.o \
		usr/lib/libc.so* \
		usr/lib/libc_nonshared.a \
		usr/lib/libm.so* \
		usr/lib/libmvec.so* \
		usr/lib/libpthread.so* \
		usr/lib/libdl.so* \
		usr/lib/librt.so* \
		usr/lib/ld-linux-aarch64.so* \
		usr/lib/libgcc_s.so* \
		usr/lib/libSDL3.so* \
		usr/lib/libSDL3_image.so* \
		usr/lib/gcc/aarch64-unknown-linux-gnu/*/crt*.o \
		usr/lib/gcc/aarch64-unknown-linux-gnu/*/libgcc* \
		usr/include
' | tar -xzf - -C "$sysroot"

echo "done: $sysroot"
