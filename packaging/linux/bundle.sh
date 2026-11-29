#!/bin/sh
set -eu
out=${1:?output .tar.zst path required}
arch=amd64
if [ "$(uname -m)" = "aarch64" ]; then arch=arm64; fi
bin=build/linux-$arch/release/slate
mkdir -p "$(dirname "$out")"
tar --zstd -cf "$out" \
	"$bin" \
	packaging/linux/install.sh \
	assets/fonts/OFL.txt \
	vendor/clay/LICENSE.md \
	vendor/lucide/LICENSE
