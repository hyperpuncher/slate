#!/usr/bin/env bash
set -euo pipefail

target="${1:-odroid}"
sysroot="${SYSROOT:-${ARM64_SYSROOT:-$HOME/.cache/arm64-sysroot}}"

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
		usr/lib/libpthread.a \
		usr/lib/libdl.so* \
		usr/lib/librt.so* \
		usr/lib/ld-linux-aarch64.so* \
		usr/lib/libgcc_s.so* \
		usr/lib/libSDL3.so* \
		usr/lib/libSDL3_image.so* \
		usr/lib/libSDL3_ttf.so* \
		usr/lib/libturbojpeg.so* \
		usr/lib/libdrm.so* \
		usr/lib/libdisplay-info.so* \
		usr/lib/libcurl.so* \
		usr/lib/libudev.so* \
		usr/lib/libdav1d.so* \
		usr/lib/libssl.so* \
		usr/lib/libcrypto.so* \
		usr/lib/libz.so* \
		usr/lib/libbz2.so* \
		usr/lib/liblzma.so* \
		usr/lib/libnfs.so* \
		usr/lib/libass.so* \
		opt/ffmpeg-amlogic/lib/libmpv.so* \
		opt/ffmpeg-amlogic/include \
		usr/lib/libplacebo.so* \
		usr/lib/libwayland-*.so* \
		usr/lib/libEGL*.so* \
		usr/lib/libGLESv2*.so* \
		usr/lib/libGLdispatch*.so* \
		usr/lib/libgbm.so* \
		usr/lib/libasound.so* \
		usr/lib/libpipewire-0.3.so* \
		usr/lib/libxkbcommon.so* \
		usr/lib/liblcms2.so* \
		usr/lib/libuchardet.so* \
		usr/lib/libzimg.so* \
		usr/lib/libfreetype.so* \
		usr/lib/libharfbuzz.so* \
		usr/lib/libfribidi.so* \
		usr/lib/libfontconfig.so* \
		usr/lib/libvulkan.so* \
		usr/lib/libexpat.so* \
		usr/lib/libffi.so* \
		usr/lib/libpng*.so* \
		usr/lib/libbrotli*.so* \
		usr/lib/libglib-2.0.so* \
		usr/lib/libgraphite2.so* \
		usr/lib/libunibreak.so* \
		usr/lib/libshaderc_shared.so* \
		usr/lib/libSPIRV-Tools*.so* \
		usr/lib/libdovi.so* \
		usr/lib/libxxhash.so* \
		usr/lib/libstdc++.so* \
		usr/lib/pkgconfig \
		usr/share/pkgconfig \
		usr/share/wayland-protocols \
		usr/lib/gcc/aarch64-unknown-linux-gnu/*/crt*.o \
		usr/lib/gcc/aarch64-unknown-linux-gnu/*/libgcc* \
		usr/include
' | tar -xzf - -C "$sysroot"

echo "done: $sysroot"
