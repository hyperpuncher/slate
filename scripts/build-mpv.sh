#!/usr/bin/env bash
set -euo pipefail

ver="0.42.0"
work=".cache/mpv"
src="$work/mpv-$ver"
build_dir="$work/build"
ff_stage="$(realpath .cache/ffmpeg/stage)"
ff_prefix="$ff_stage/opt/ffmpeg-amlogic"
sysroot="$(realpath -m "${SYSROOT:-${ARM64_SYSROOT:-$HOME/.cache/arm64-sysroot}}")"

if [ ! -d "$ff_prefix/lib/pkgconfig" ]; then
	echo "error: staged ffmpeg-amlogic not found; run 'just build-ffmpeg' first" >&2
	exit 1
fi

mkdir -p "$work"

tarball="$work/mpv-$ver.tar.gz"
if [ ! -f "$tarball" ]; then
	echo "downloading mpv v$ver ..."
	curl -fL --progress-bar "https://github.com/mpv-player/mpv/archive/refs/tags/v$ver.tar.gz" -o "$tarball.part"
	mv "$tarball.part" "$tarball"
fi

patches=(
	config/patches/mpv-v4l2request.patch
	config/patches/mpv-dts-hd-resume.patch
	config/patches/mpv-spdif-switch-gap.patch
	config/patches/mpv-gpu-osd.patch
)
patch_hash="$(sha256sum "${patches[@]}" | sha256sum | awk '{print $1}')"

if [ ! -f "$src/.patched-hash" ] || [ "$(cat "$src/.patched-hash")" != "$patch_hash" ]; then
	rm -rf "$src"
	echo "extracting mpv ..."
	tar -xzf "$tarball" -C "$work"
	for p in "${patches[@]}"; do
		echo "applying $p ..."
		patch -d "$src" -p1 -s --batch <"$p"
	done
	printf '%s\n' "$patch_hash" >"$src/.patched-hash"
fi

# Patch staged ffmpeg .pc files' prefix copy in .cache/mpv/pc so pkg-config resolves to staged path
pc_dir="$(realpath "$work")/pc"
rm -rf "$pc_dir" && mkdir -p "$pc_dir"
for pc in "$ff_prefix"/lib/pkgconfig/*.pc; do
	sed "s|^prefix=/opt/ffmpeg-amlogic|prefix=$ff_prefix|" "$pc" >"$pc_dir/$(basename "$pc")"
done

pkgcfg="$(realpath "$work")/pkg-config-arm64"
cat >"$pkgcfg" <<EOF
#!/bin/sh
export PKG_CONFIG_SYSROOT_DIR="$sysroot"
export PKG_CONFIG_LIBDIR="$pc_dir:$sysroot/usr/lib/pkgconfig:$sysroot/usr/share/pkgconfig"
export PKG_CONFIG_PATH=""
# Strip double-sysroot prefix for our staged ffmpeg pc files
out="\$(pkg-config "\$@")"
rc=\$?
printf '%s\n' "\$out" | sed "s|$sysroot$ff_prefix|$ff_prefix|g"
exit \$rc
EOF
chmod +x "$pkgcfg"

cross_file="$(realpath "$work")/cross-arm64.ini"
cat >"$cross_file" <<EOF
[binaries]
c = 'clang'
cpp = 'clang++'
ar = 'llvm-ar'
strip = 'llvm-strip'
pkg-config = '$pkgcfg'
wayland-scanner = '$(which wayland-scanner)'

[built-in options]
c_args = ['--target=aarch64-unknown-linux-gnu', '--sysroot=$sysroot', '-I$ff_prefix/include']
c_link_args = ['--target=aarch64-unknown-linux-gnu', '-fuse-ld=lld', '--sysroot=$sysroot', '-L$ff_prefix/lib', '-L$sysroot/usr/lib', '-Wl,-rpath,/opt/ffmpeg-amlogic/lib', '-Wl,--allow-shlib-undefined']

[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'cortex-a73'
endian = 'little'
EOF

rm -rf "$build_dir"
meson setup "$build_dir" "$src" \
	--cross-file "$cross_file" \
	--prefix=/opt/ffmpeg-amlogic \
	--buildtype=release \
	-Dlibmpv=true \
	-Dcplayer=true \
	-Dmanpage-build=disabled \
	-Dhtml-build=disabled \
	-Dpdf-build=disabled \
	-Dlua=disabled \
	-Djavascript=disabled \
	-Dx11=disabled \
	-Dx11-clipboard=disabled \
	-Dsndio=disabled \
	-Dsixel=disabled \
	-Djpeg=disabled \
	-Ddvda=disabled \
	-Dvaapi=disabled \
	-Dvdpau=disabled \
	-Dvulkan=disabled \
	-Djack=disabled \
	-Dpulse=disabled \
	-Dopenal=disabled \
	-Dsdl2-audio=disabled \
	-Dsdl2-video=disabled \
	-Dsdl2-gamepad=disabled \
	-Dcdda=disabled \
	-Ddvdnav=disabled \
	-Dlibbluray=disabled \
	-Dlibarchive=disabled \
	-Drubberband=disabled \
	-Dvapoursynth=disabled \
	-Dwayland=enabled \
	-Ddmabuf-wayland=enabled \
	-Ddrm=enabled \
	-Degl-wayland=enabled \
	-Degl-drm=enabled \
	-Dgbm=enabled \
	-Dalsa=enabled \
	-Dpipewire=enabled \
	-Dzimg=enabled \
	-Dlcms2=enabled

jobs="$(nproc --ignore=2)"
nice -n 19 ionice -c3 ninja -C "$build_dir" -j"$jobs"
DESTDIR="$ff_stage" ninja -C "$build_dir" install

echo "staged mpv + libmpv -> $ff_prefix"
ls -lh "$ff_prefix/bin/mpv" "$ff_prefix/lib/libmpv.so"*
