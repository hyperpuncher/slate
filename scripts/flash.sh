#!/usr/bin/env bash
set -euo pipefail

device="${1:?usage: flash.sh /dev/sdX}"

if [[ ! -b "$device" ]]; then
	echo "error: $device is not a block device"
	exit 1
fi

lsblk -o NAME,SIZE,RM,TYPE,FSTYPE,LABEL,MOUNTPOINT,MODEL "$device"
read -rp "wipe $device and flash arch linux arm for odroid-n2? [y/N] " confirm
[[ "$confirm" == "y" || "$confirm" == "Y" ]] || exit 1

part="${device}1"
[[ "$device" == *mmcblk* || "$device" == *nvme* ]] && part="${device}p1"

work="/tmp/alarm-n2"
sudo mkdir -p "$work/root"
cd "$work"

for p in "${device}"*; do
	[[ "$p" == "$device" ]] && continue
	sudo umount "$p" 2>/dev/null || true
done

sudo dd if=/dev/zero of="$device" bs=1M count=8 status=progress
printf 'label: dos\n4096,,L\n' | sudo sfdisk "$device"
sudo mkfs.ext4 -F "$part"
sudo mount "$part" "$work/root"

wget -c http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
sudo bsdtar -xpf ArchLinuxARM-aarch64-latest.tar.gz -C "$work/root"

sudo mkdir -p "$work/root/boot/extlinux"
sudo wget -O "$work/root/boot/extlinux/extlinux.conf" \
	http://os.archlinuxarm.org/os/amlogic/boot/odroid-n2/extlinux.conf

sync
sudo umount "$work/root"

wget -O u-boot.bin.sd.bin \
	http://os.archlinuxarm.org/os/amlogic/boot/odroid-n2/u-boot.bin.sd.bin
sudo dd if=u-boot.bin.sd.bin of="$device" conv=fsync,notrunc bs=512 skip=1 seek=1
sudo dd if=u-boot.bin.sd.bin of="$device" conv=fsync,notrunc bs=1 count=440
sync

echo "done. set boot switch to mmc, insert card, and power on."
