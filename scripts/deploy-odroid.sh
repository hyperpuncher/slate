#!/usr/bin/env bash
set -euo pipefail

target="${1:-all}"
host="${2:-odroid}"

./scripts/pkg-odroid.sh "$target"

case "$target" in
all) pkgs=(linux-amlogic ffmpeg-amlogic slate-odroid) ;;
linux-amlogic | ffmpeg-amlogic | slate-odroid) pkgs=("$target") ;;
*)
	echo "usage: $0 [all|linux-amlogic|ffmpeg-amlogic|slate-odroid] [host]" >&2
	exit 2
	;;
esac

files=()
for p in "${pkgs[@]}"; do
	matches=(build/odroid-pkg/"$p"-*.pkg.tar.*)
	[ -f "${matches[0]}" ] || {
		echo "error: missing package for $p" >&2
		exit 1
	}
	files+=("${matches[0]}")
done

echo "uploading ${#files[@]} package(s) to $host ..."
ssh "$host" 'rm -rf /tmp/slate-pkg && mkdir -p /tmp/slate-pkg'
scp "${files[@]}" "$host:/tmp/slate-pkg/"

overwrite="boot/Image-amlogic,boot/dtbs-amlogic/*,boot/extlinux/extlinux.conf,usr/lib/modules/7.3.4-amlogic/*,usr/lib/firmware/meson/vdec/*,opt/ffmpeg-amlogic/*,usr/share/alsa/cards/axg-sound-card.conf,usr/share/alsa/ucm2/Amlogic/odroid-n2/*,usr/share/alsa/ucm2/conf.d/axg-sound-card/ODROID-N2.conf,etc/systemd/system/getty@tty1.service.d/autologin.conf,etc/systemd/journald.conf.d/volatile.conf,etc/systemd/logind.conf.d/power-key.conf,etc/sudoers.d/zz-slate-power,etc/slate/*,etc/profile.d/slate.sh"

ssh -t "$host" "
	set -euo pipefail
	sudo pacman -U --noconfirm --overwrite '$overwrite' /tmp/slate-pkg/*.pkg.tar.*
	rm -rf /tmp/slate-pkg
	sync
"
