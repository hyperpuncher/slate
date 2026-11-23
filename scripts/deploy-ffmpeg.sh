#!/usr/bin/env bash
set -euo pipefail

target="${1:-odroid}"
stage=".cache/ffmpeg/stage"
le_dir="${LIBREELEC_DIR:-$HOME/docs/LibreELEC.tv}"
axg_patch="$le_dir/projects/Amlogic/patches/alsa-lib/0002-conf-cards-add-a-configuration-for-the-Amlogic-AXG-s.patch"

if [ ! -d "$stage/opt/ffmpeg-amlogic/lib" ]; then
	echo "error: staged ffmpeg-amlogic not found; run 'just build-ffmpeg' first" >&2
	exit 1
fi

# Extract axg-sound-card.conf from LibreELEC's alsa-lib patch if available
axg_tmp="/tmp/axg-sound-card.conf"
if [ -f "$axg_patch" ]; then
	awk '/^\+\+\+ b\/src\/conf\/cards\/axg-sound-card\.conf/{flag=1; next} flag && /^@@/{next} flag && /^\+/{print substr($0, 2)}' "$axg_patch" > "$axg_tmp"
fi

echo "uploading /opt/ffmpeg-amlogic to $target ..."
tar -C "$stage" -czf - opt | ssh "$target" 'rm -rf /tmp/slate-ffmpeg && mkdir -p /tmp/slate-ffmpeg && tar -xzf - -C /tmp/slate-ffmpeg'
if [ -s "$axg_tmp" ]; then
	scp "$axg_tmp" "$target:/tmp/slate-ffmpeg/axg-sound-card.conf"
	rm -f "$axg_tmp"
fi

ssh -t "$target" '
	set -euo pipefail
	sudo rm -rf /opt/ffmpeg-amlogic
	sudo mv /tmp/slate-ffmpeg/opt/ffmpeg-amlogic /opt/ffmpeg-amlogic
	if [ -f /tmp/slate-ffmpeg/axg-sound-card.conf ]; then
		sudo install -Dm644 /tmp/slate-ffmpeg/axg-sound-card.conf /usr/share/alsa/cards/axg-sound-card.conf
	fi
	rm -rf /tmp/slate-ffmpeg
	echo "installed /opt/ffmpeg-amlogic and axg-sound-card.conf"
'
