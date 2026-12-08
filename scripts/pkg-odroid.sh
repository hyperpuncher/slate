#!/usr/bin/env bash
set -euo pipefail

target="${1:-all}"
case "$target" in
all) pkgs="linux-amlogic ffmpeg-amlogic slate-odroid" ;;
linux-amlogic | ffmpeg-amlogic | slate-odroid) pkgs="$target" ;;
*)
	echo "usage: $0 [all|linux-amlogic|ffmpeg-amlogic|slate-odroid]" >&2
	exit 2
	;;
esac

root="$(pwd)"
out="$root/build/odroid-pkg"
work="$root/.cache/pkgbuild"
pkgver="$(date +%Y.%m.%d)"
pkgrel="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

mkdir -p "$out" "$work"
for p in $pkgs; do
	rm -f "$out/$p-"*.pkg.tar.*
done

(
	cd "$root/packaging/odroid"
	CARCH=aarch64 \
		SLATE_ROOT="$root" \
		SLATE_PKGS="$pkgs" \
		SLATE_PKGVER="$pkgver" \
		SLATE_PKGREL="$pkgrel" \
		PKGDEST="$out" \
		BUILDDIR="$work" \
		makepkg -f --nodeps --skipinteg
)

ls -lh "$out"/*.pkg.tar.*
