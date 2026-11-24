#!/usr/bin/env bash
set -euo pipefail

target="${1:-odroid}"
stage=".cache/kernel/stage"

if [ ! -f "$stage/boot/Image-amlogic" ]; then
	echo "error: staged kernel not found; run 'just build-kernel' first" >&2
	exit 1
fi

echo "uploading staged kernel + modules + firmware to $target ..."
tar -C "$stage" -czf - boot usr | ssh "$target" 'rm -rf /tmp/slate-kernel && mkdir -p /tmp/slate-kernel && tar -xzf - -C /tmp/slate-kernel'

ssh -t "$target" '
	set -euo pipefail
	sudo cp -a /tmp/slate-kernel/boot/* /boot/
	sudo cp -a /tmp/slate-kernel/usr/lib/modules/* /usr/lib/modules/
	sudo mkdir -p /usr/lib/firmware/meson/vdec
	sudo cp -a /tmp/slate-kernel/usr/lib/firmware/meson/vdec/* /usr/lib/firmware/meson/vdec/
	sudo tee /boot/extlinux/extlinux.conf >/dev/null <<EOF
default amlogic
menu title U-Boot menu
prompt 20
timeout 10

label amlogic
  menu label Arch Linux ARM 7.3.4-amlogic (amvdec + HDR10 + HBR)
  linux /boot/Image-amlogic
  fdtdir /boot/dtbs-amlogic/
  append root=/dev/mmcblk0p1 console=ttyAML0,115200n8 loglevel=6 rw earlycon consoleblank=0 cma=640M

label arch
  menu label Arch Linux ARM linux-aarch64 (fallback)
  linux /boot/Image
  initrd /boot/initramfs-linux.img
  fdtdir /boot/dtbs/
  append root=/dev/mmcblk0p1 console=ttyAML0,115200n8 loglevel=6 rw earlycon consoleblank=0
EOF
	rm -rf /tmp/slate-kernel
	sync
	echo "installed linux-7.3.4-amlogic (default in extlinux.conf, stock arch kept as fallback)."
'
