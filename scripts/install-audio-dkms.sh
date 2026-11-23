#!/usr/bin/env bash
set -euo pipefail

target="${1:-odroid}"
pkg="meson-axg-audio"
ver="7.3"

ssh "$target" "rm -rf /tmp/${pkg}-${ver} && mkdir -p /tmp/${pkg}-${ver}"
scp -r kernel/meson-axg-audio-dkms/* "${target}:/tmp/${pkg}-${ver}/"

ssh -t "$target" "
	sudo pacman -S --needed dkms linux-aarch64-headers &&
	sudo dkms remove ${pkg}/${ver} --all 2>/dev/null || true;
	sudo rm -rf /usr/src/${pkg}-${ver} &&
	sudo cp -r /tmp/${pkg}-${ver} /usr/src/${pkg}-${ver} &&
	rm -rf /tmp/${pkg}-${ver} &&
	sudo dkms add ${pkg}/${ver} &&
	sudo dkms install ${pkg}/${ver} &&
	sudo modprobe reset-meson-aux &&
	sudo modprobe axg-audio &&
	cat /proc/asound/cards
"
