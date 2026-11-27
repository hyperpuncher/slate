#!/usr/bin/env bash
set -euo pipefail

target="${1:-odroid}"
stage=".cache/ffmpeg/stage"
axg_conf="config/alsa/axg-sound-card.conf"

if [ ! -d "$stage/opt/ffmpeg-amlogic/lib" ]; then
	echo "error: staged ffmpeg-amlogic not found; run 'just build-ffmpeg' first" >&2
	exit 1
fi

echo "uploading /opt/ffmpeg-amlogic to $target ..."
tar -C "$stage" -czf - opt | ssh "$target" 'rm -rf /tmp/slate-ffmpeg && mkdir -p /tmp/slate-ffmpeg && tar -xzf - -C /tmp/slate-ffmpeg'
scp "$axg_conf" "$target:/tmp/slate-ffmpeg/axg-sound-card.conf"

ssh -t "$target" '
	set -euo pipefail
	sudo rm -rf /opt/ffmpeg-amlogic
	sudo mv /tmp/slate-ffmpeg/opt/ffmpeg-amlogic /opt/ffmpeg-amlogic
	sudo install -Dm644 /tmp/slate-ffmpeg/axg-sound-card.conf /usr/share/alsa/cards/axg-sound-card.conf
	echo "/opt/ffmpeg-amlogic/lib" | sudo tee /etc/ld.so.conf.d/ffmpeg-amlogic.conf >/dev/null
	sudo ldconfig
	rm -rf /tmp/slate-ffmpeg
	echo "installed /opt/ffmpeg-amlogic and axg-sound-card.conf"
'
