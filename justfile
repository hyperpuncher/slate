host := "odroid"

# list available recipes
default:
	@just --list

# compile clay static library for host (linux_amd64) when missing or stale
clay:
	@if [ ! -f vendor/clay/linux-amd64/clay.a ] || [ src/native/clay.c -nt vendor/clay/linux-amd64/clay.a ] || [ vendor/clay/clay.h -nt vendor/clay/linux-amd64/clay.a ]; then \
		mkdir -p build vendor/clay/linux-amd64; \
		cc -c src/native/clay.c -std=c11 -O2 -o build/clay-amd64.o; \
		ar rcs vendor/clay/linux-amd64/clay.a build/clay-amd64.o; \
	fi

# format odin source files
fmt:
	odinfmt src -w

# type-check slate
check:
	odin check src -vet

# run unit tests
test: clay
	mkdir -p build
	odin test src -vet -out:build/slate-test

# build slate for local linux_amd64
build: clay
	mkdir -p build
	odin build src -vet -out:build/slate

# preview slate in a window on this pc
dev: build
	./build/slate --windowed

# sync minimal aarch64 sysroot from odroid for cross-compilation
sysroot-arm64 target=host:
	./scripts/sync-sysroot.sh "{{target}}"

# compile clay and stb_truetype static libraries for odroid (linux_arm64) when missing or stale
deps-arm64:
	@if [ ! -f vendor/clay/linux-arm64/clay.a ] || [ src/native/clay.c -nt vendor/clay/linux-arm64/clay.a ] || [ vendor/clay/clay.h -nt vendor/clay/linux-arm64/clay.a ]; then \
		mkdir -p build vendor/clay/linux-arm64; \
		clang --target=aarch64-unknown-linux-gnu --sysroot=.cache/sysroot-arm64 -c src/native/clay.c -std=c11 -O2 -o build/clay-arm64.o; \
		llvm-ar rcs vendor/clay/linux-arm64/clay.a build/clay-arm64.o; \
	fi
	@if [ ! -f .cache/sysroot-arm64/stb_truetype.a ]; then \
		mkdir -p build; \
		clang --target=aarch64-unknown-linux-gnu --sysroot=.cache/sysroot-arm64 -c "$(odin root)/vendor/stb/src/stb_truetype.c" -O2 -o build/stb_truetype-arm64.o; \
		llvm-ar rcs .cache/sysroot-arm64/stb_truetype.a build/stb_truetype-arm64.o; \
	fi

# cross-compile slate for odroid (linux_arm64) on this pc
build-odroid: deps-arm64
	mkdir -p build
	odin build src -vet -target:linux_arm64 -use-single-module -build-mode:obj -o:speed -out:build/slate-arm64.o
	clang --target=aarch64-unknown-linux-gnu -fuse-ld=lld --sysroot=.cache/sysroot-arm64 \
		build/slate-arm64.o vendor/clay/linux-arm64/clay.a .cache/sysroot-arm64/stb_truetype.a \
		-L.cache/sysroot-arm64/usr/lib -lSDL3 -lSDL3_image -lm \
		-o build/slate-arm64

# build and deploy slate binary to odroid
deploy target=host: build-odroid
	scp build/slate-arm64 "{{target}}:/tmp/slate.new"
	ssh -t "{{target}}" 'sudo install -m 755 /tmp/slate.new /usr/local/bin/slate && rm -f /tmp/slate.new /tmp/slate'

# flash arch linux arm to an sd card or emmc (example: just flash /dev/sdb)
flash device:
	./scripts/flash.sh "{{device}}"

# copy ssh key to the odroid
ssh-copy target=host:
	ssh-copy-id "{{target}}"

# first boot: init pacman keys and full system update
bootstrap target=host:
	ssh -t "{{target}}" 'su -c "pacman-key --init && pacman-key --populate archlinuxarm && pacman -Syu && reboot"'

# post-reboot: trim unused firmware, install base-devel + git, configure sudo, install paru-bin
setup target=host:
	./scripts/setup.sh "{{target}}"

# install display, audio, and media packages
install-stack target=host:
	ssh -t "{{target}}" 'sudo pacman -S --needed \
		mesa labwc \
		pipewire pipewire-alsa pipewire-pulse wireplumber \
		sdl3 sdl3_image ffmpeg libass libnfs libjpeg-turbo'

# deploy labwc, autologin, journald, and ucm2 configs to the odroid
deploy-config target=host:
	./scripts/deploy-config.sh "{{target}}"

# build and install missing amlogic axg audio clock/reset modules via dkms
install-audio-dkms target=host:
	./scripts/install-audio-dkms.sh "{{target}}"

# cross-compile linux 7.3.4 with libreelec amlogic patches (amvdec + hdr10 + hbr audio)
build-kernel:
	./scripts/build-kernel.sh

# install cross-compiled amlogic kernel alongside stock linux-aarch64 on odroid
deploy-kernel target=host:
	./scripts/deploy-kernel.sh "{{target}}"

# cross-compile chewitt/ffmpeg (armsoc-9.0.2 with v4l2-request) for odroid
build-ffmpeg:
	./scripts/build-ffmpeg.sh

# cross-compile mpv + libmpv linked against /opt/ffmpeg-amlogic (immune to pacman updates)
build-mpv:
	./scripts/build-mpv.sh

# install /opt/ffmpeg-amlogic (ffmpeg + mpv + libmpv) and axg-sound-card.conf on odroid
deploy-ffmpeg target=host:
	./scripts/deploy-ffmpeg.sh "{{target}}"
