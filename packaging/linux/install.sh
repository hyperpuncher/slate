#!/bin/sh
set -eu
# Run from the source tree or extracted Linux archive.
dest=${1:?package root required}
package=${2:-slate}
bin=${3:-build/slate}
install -Dm755 "$bin" "$dest/usr/bin/slate"
licenses="$dest/usr/share/licenses/$package"
install -Dm644 assets/fonts/OFL.txt "$licenses/fonts.txt"
install -Dm644 vendor/clay/LICENSE.md "$licenses/clay.txt"
install -Dm644 vendor/lucide/LICENSE "$licenses/lucide.txt"
