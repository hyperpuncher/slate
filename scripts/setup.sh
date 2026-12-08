#!/usr/bin/env bash
set -euo pipefail

target="${1:-odroid}"

ssh -t "$target" 'su -c "
	pacman -D --asexplicit linux-firmware-other &&
	(pacman -Q linux-firmware &>/dev/null && pacman -Rdd --noconfirm linux-firmware || true) &&
	pacman -Rns --noconfirm \
		linux-firmware-amd linux-firmware-amdgpu linux-firmware-atheros \
		linux-firmware-broadcom linux-firmware-cirrus linux-firmware-intel \
		linux-firmware-mediatek linux-firmware-nvidia linux-firmware-radeon \
		linux-firmware-realtek linux-firmware-ti dhcpcd netctl 2>/dev/null || true;
	pacman -S --needed --noconfirm base-devel git &&
	usermod -aG wheel alarm &&
	echo \"%wheel ALL=(ALL:ALL) ALL\" > /etc/sudoers.d/wheel &&
	chmod 440 /etc/sudoers.d/wheel
"'

ssh -t "$target" '
	if ! command -v paru &>/dev/null; then
		rm -rf /tmp/paru-bin
		git clone https://aur.archlinux.org/paru-bin.git /tmp/paru-bin
		cd /tmp/paru-bin
		makepkg -si --noconfirm
	fi
'
