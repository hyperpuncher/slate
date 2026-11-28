#!/bin/sh
set -eu
out=${1:?output .tar.zst path required}
mkdir -p "$(dirname "$out")"
tar --zstd -cf "$out" \
	build/slate \
	packaging/linux/install.sh \
	assets/fonts/OFL.txt \
	vendor/clay/LICENSE.md \
	vendor/lucide/LICENSE
