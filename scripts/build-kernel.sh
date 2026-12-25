#!/usr/bin/env bash
set -euo pipefail

kver="7.3.4"
le_rev="b0e660509ef0891be53599838be8ea71590b2b59"
fw_rev="d77a42f064e57b9f7a0460f3dc1ae4e1c859568f"
work=".cache/kernel"
src="$work/linux-$kver"
le_src="$work/LibreELEC.tv-$le_rev"
stage="$work/stage"

mkdir -p "$work"

# 1. Fetch pinned LibreELEC Amlogic patches and kernel config
le_tar="$work/LibreELEC.tv-$le_rev.tar.gz"
if [ ! -d "$le_src/projects/Amlogic/patches/linux" ]; then
	if [ ! -f "$le_tar" ]; then
		echo "downloading LibreELEC.tv @ ${le_rev:0:12} ..."
		curl -fL --progress-bar "https://github.com/LibreELEC/LibreELEC.tv/archive/$le_rev.tar.gz" -o "$le_tar.part"
		mv "$le_tar.part" "$le_tar"
	fi
	echo "extracting LibreELEC Amlogic patches and config ..."
	tar -xzf "$le_tar" -C "$work" \
		"LibreELEC.tv-$le_rev/projects/Amlogic/patches/linux" \
		"LibreELEC.tv-$le_rev/projects/Amlogic/linux/linux.aarch64.conf"
fi

# 2. Download mainline Linux tarball
tarball="$work/linux-$kver.tar.xz"
if [ ! -f "$tarball" ]; then
	echo "downloading linux-$kver.tar.xz ..."
	curl -fL --progress-bar "https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-$kver.tar.xz" -o "$tarball.part"
	mv "$tarball.part" "$tarball"
fi

# 3. Extract and apply LibreELEC + local patches whenever patch set changes
shopt -s nullglob
local_patches=(config/patches/linux-*.patch)
shopt -u nullglob
patch_hash="$(sha256sum "$le_src"/projects/Amlogic/patches/linux/amlogic-*.patch "${local_patches[@]}" | sha256sum | awk '{print $1}')"

if [ ! -f "$src/.patched-hash" ] || [ "$(cat "$src/.patched-hash")" != "$patch_hash" ]; then
	rm -rf "$src"
	echo "extracting linux-$kver ..."
	tar -xf "$tarball" -C "$work"
	echo "applying LibreELEC Amlogic patches ..."
	for p in "$le_src"/projects/Amlogic/patches/linux/amlogic-*.patch; do
		patch -d "$src" -p1 -s --batch <"$p"
	done
	for p in "${local_patches[@]}"; do
		echo "applying $p ..."
		patch -d "$src" -p1 -s --batch <"$p"
	done
	printf '%s\n' "$patch_hash" >"$src/.patched-hash"
fi

# 4. Configure from LibreELEC's Amlogic aarch64 config (re-apply when config flags change)
config_flags=(
	--set-str LOCALVERSION "-amlogic"
	--set-str INITRAMFS_SOURCE ""
	--enable IKCONFIG_PROC
	--enable MEDIA_CEC_RC
	--enable SECURITY
	--enable SECURITY_LANDLOCK
	--disable ZRAM
	--enable AUTOFS_FS
	--disable WLAN
	--disable CFG80211
	--disable BT
	--disable BTRFS_FS
	--disable XFS_FS
	--disable JFS_FS
	--disable F2FS_FS
	--disable NTFS3_FS
	--disable HFSPLUS_FS
	--disable HFS_FS
	--disable MODULE_COMPRESS_GZIP
	--disable MODULE_COMPRESS_XZ
	--enable MODULE_COMPRESS_ZSTD
)
config_hash="$(
	{
		sha256sum "$le_src/projects/Amlogic/linux/linux.aarch64.conf"
		printf '%s\n' "${config_flags[@]}"
	} | sha256sum | awk '{print $1}'
)"

if [ ! -f "$src/.config" ] || [ ! -f "$src/.config-hash" ] || [ "$(cat "$src/.config-hash")" != "$config_hash" ]; then
	cp "$le_src/projects/Amlogic/linux/linux.aarch64.conf" "$src/.config"
	"$src/scripts/config" --file "$src/.config" "${config_flags[@]}"
	make -C "$src" ARCH=arm64 LLVM=1 olddefconfig
	printf '%s\n' "$config_hash" >"$src/.config-hash"
fi

# 5. Cross-compile kernel Image, ODROID-N2 DTB, and modules
jobs="$(nproc --ignore=2)"
echo "building linux-$kver-amlogic on $jobs cores (low priority) ..."
nice -n 19 ionice -c3 make -C "$src" -j"$jobs" ARCH=arm64 LLVM=1 \
	Image \
	amlogic/meson-g12b-odroid-n2.dtb \
	modules

# 6. Stage output into .cache/kernel/stage
rm -rf "$stage"
mkdir -p "$stage/boot/dtbs-amlogic/amlogic" "$stage/usr/lib/firmware/meson/vdec"
cp "$src/arch/arm64/boot/Image" "$stage/boot/Image-amlogic"
cp "$src/arch/arm64/boot/dts/amlogic/meson-g12b-odroid-n2.dtb" "$stage/boot/dtbs-amlogic/amlogic/"
make -C "$src" ARCH=arm64 LLVM=1 INSTALL_MOD_PATH="$(realpath "$stage")/usr" INSTALL_MOD_STRIP=1 modules_install

# Remove build/source symlinks that point to PC paths
krel="$(make -s -C "$src" ARCH=arm64 LLVM=1 kernelrelease)"
rm -f "$stage/usr/lib/modules/$krel/build" "$stage/usr/lib/modules/$krel/source"

# 7. Fetch LibreELEC meson-firmware blobs (needed by amvdec: g12a_h264_multi.bin, etc.)
fw_tar="$work/meson-firmware-$fw_rev.tar.gz"
if [ ! -f "$fw_tar" ]; then
	echo "downloading meson-firmware ..."
	curl -fL "https://github.com/LibreELEC/meson-firmware/archive/$fw_rev.tar.gz" -o "$fw_tar.part"
	mv "$fw_tar.part" "$fw_tar"
fi
fw_tmp="$work/fw-extract"
rm -rf "$fw_tmp" && mkdir -p "$fw_tmp"
tar -xzf "$fw_tar" -C "$fw_tmp" --strip-components=1
cp "$fw_tmp"/meson/vdec/*.bin "$stage/usr/lib/firmware/meson/vdec/"
rm -rf "$fw_tmp"

echo "staged kernel $krel -> $stage"
du -sh "$stage/boot/Image-amlogic" "$stage/usr/lib/modules/$krel" "$stage/usr/lib/firmware/meson/vdec"
