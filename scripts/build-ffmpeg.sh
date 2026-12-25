#!/usr/bin/env bash
set -euo pipefail

rev="ad8c2e36ee2d5a30442f6e4ca0e82df2622f8958"
work=".cache/ffmpeg"
src="$work/FFmpeg-$rev"
build_dir="$work/build"
stage="$work/stage"
sysroot="$(realpath -m "${SYSROOT:-${ARM64_SYSROOT:-$HOME/.cache/arm64-sysroot}}")"

if [ ! -d "$sysroot/usr/lib/pkgconfig" ]; then
	echo "error: sysroot missing pkgconfig; run 'just sysroot-arm64' first" >&2
	exit 1
fi

mkdir -p "$work"

tarball="$work/ffmpeg-$rev.tar.gz"
if [ ! -f "$tarball" ]; then
	echo "downloading chewitt/ffmpeg (armsoc-9.0.2) ..."
	curl -fL --progress-bar "https://github.com/chewitt/ffmpeg/archive/$rev.tar.gz" -o "$tarball.part"
	mv "$tarball.part" "$tarball"
fi

shopt -s nullglob
patches=(config/patches/ffmpeg-*.patch)
shopt -u nullglob
patch_hash=""
if [ ${#patches[@]} -gt 0 ]; then
	patch_hash="$(sha256sum "${patches[@]}" | sha256sum | awk '{print $1}')"
fi

if [ ! -d "$src" ] || [ ! -f "$src/.patched-hash" ] || [ "$(cat "$src/.patched-hash")" != "$patch_hash" ]; then
	rm -rf "$src"
	echo "extracting ffmpeg ..."
	tar -xzf "$tarball" -C "$work"
	for p in "${patches[@]}"; do
		echo "applying $p ..."
		patch -d "$src" -p1 -s --batch <"$p"
	done
	printf '%s\n' "$patch_hash" >"$src/.patched-hash"
fi

# Wrapper script so FFmpeg's configure calls pkg-config against the arm64 sysroot
pkgcfg="$work/pkg-config-arm64"
cat >"$pkgcfg" <<EOF
#!/bin/sh
export PKG_CONFIG_SYSROOT_DIR="$sysroot"
export PKG_CONFIG_LIBDIR="$sysroot/usr/lib/pkgconfig:$sysroot/usr/share/pkgconfig"
export PKG_CONFIG_PATH=""
exec pkg-config "\$@"
EOF
chmod +x "$pkgcfg"

# Install updated kernel UAPI headers (for V4L2_PIX_FMT_AM21C etc.) into a temporary include overlay
uapi_inc="$work/uapi-inc"
if [ ! -d "$uapi_inc/linux" ] && [ -d ".cache/kernel/linux-7.3.4" ]; then
	make -C ".cache/kernel/linux-7.3.4" ARCH=arm64 INSTALL_HDR_PATH="$(realpath "$uapi_inc")" headers_install >/dev/null
fi

extra_cflags="--target=aarch64-unknown-linux-gnu --sysroot=$sysroot -I$(realpath "$uapi_inc")/include"
extra_ldflags="--target=aarch64-unknown-linux-gnu -fuse-ld=lld --sysroot=$sysroot -L$sysroot/usr/lib -Wl,-rpath,/opt/ffmpeg-amlogic/lib"

src_abs="$(realpath "$src")"
pkgcfg_abs="$(realpath "$pkgcfg")"
stage_abs="$(realpath "$stage")"

configure_args=(
	--prefix=/opt/ffmpeg-amlogic
	--enable-cross-compile
	--arch=aarch64
	--target-os=linux
	--cc="clang"
	--cxx="clang++"
	--ld="clang"
	--ar="llvm-ar"
	--nm="llvm-nm"
	--ranlib="llvm-ranlib"
	--strip="llvm-strip"
	--pkg-config="$pkgcfg_abs"
	--extra-cflags="$extra_cflags"
	--extra-ldflags="$extra_ldflags"
	--enable-gpl
	--enable-version3
	--enable-shared
	--disable-static
	--disable-doc
	--disable-debug
	--enable-neon
	--enable-pic
	--enable-libdrm
	--enable-libudev
	--enable-v4l2-request
	--enable-v4l2_m2m
	--enable-libdav1d
	--enable-openssl
	--enable-zlib
	--enable-bzlib
)

cfg_hash="$(printf '%s\n' "$rev" "${configure_args[@]}" | sha256sum | awk '{print $1}')"

if [ ! -f "$build_dir/.configure-hash" ] || [ "$(cat "$build_dir/.configure-hash")" != "$cfg_hash" ]; then
	rm -rf "$build_dir"
	mkdir -p "$build_dir"
	pushd "$build_dir" >/dev/null
	"$src_abs/configure" "${configure_args[@]}"
	popd >/dev/null
	printf '%s\n' "$cfg_hash" >"$build_dir/.configure-hash"
fi

rm -rf "$stage"
mkdir -p "$stage"
pushd "$build_dir" >/dev/null
jobs="$(nproc --ignore=2)"
nice -n 19 ionice -c3 make -j"$jobs"
make DESTDIR="$stage_abs" install
popd >/dev/null

echo "staged ffmpeg-amlogic -> $stage/opt/ffmpeg-amlogic"
du -sh "$stage/opt/ffmpeg-amlogic"
