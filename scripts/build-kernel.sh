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

# 3. Extract and apply LibreELEC Amlogic patches
if [ ! -f "$src/.patched" ]; then
	rm -rf "$src"
	echo "extracting linux-$kver ..."
	tar -xf "$tarball" -C "$work"
	echo "applying LibreELEC Amlogic patches ..."
	for p in "$le_src"/projects/Amlogic/patches/linux/amlogic-*.patch; do
		patch -d "$src" -p1 -s --batch < "$p"
	done
	for p in config/patches/linux-*.patch; do
		[ -f "$p" ] && patch -d "$src" -p1 -s --batch < "$p"
	done
	touch "$src/.patched"
fi

# 4. Configure from LibreELEC's Amlogic aarch64 config (keep existing .config for fast incremental builds)
if [ ! -f "$src/.config" ]; then
	cp "$le_src/projects/Amlogic/linux/linux.aarch64.conf" "$src/.config"
	scripts_config="$src/scripts/config"
	"$scripts_config" --file "$src/.config" \
		--set-str LOCALVERSION "-amlogic" \
		--set-str INITRAMFS_SOURCE "" \
		--enable IKCONFIG_PROC \
		--enable MEDIA_CEC_RC \
		--enable AUTOFS_FS \
		--enable ZRAM \
		--enable SECURITY \
		--enable SECURITY_LANDLOCK \
		--disable MODULE_COMPRESS_GZIP \
		--disable MODULE_COMPRESS_XZ \
		--enable MODULE_COMPRESS_ZSTD

	make -C "$src" ARCH=arm64 LLVM=1 olddefconfig
fi

# 5. Cross-compile kernel Image, ODROID-N2 DTB, and modules
echo "building linux-$kver-amlogic on $(nproc) cores ..."
make -C "$src" -j"$(nproc)" ARCH=arm64 LLVM=1 \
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
