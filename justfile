set shell := ["bash", "-euo", "pipefail", "-c"]

host := "odroid"
sysroot := env_var_or_default("SYSROOT", env_var_or_default("ARM64_SYSROOT", home_directory() / ".cache/arm64-sysroot"))
clay_dir := if arch() == "aarch64" { "vendor/clay/linux-arm64" } else { "vendor/clay/linux" }
clay_cflags := if arch() == "aarch64" { "-fPIC -O3" } else { "-march=x86-64 -mtune=generic -fPIC -O3" }
linux_arch := if arch() == "aarch64" { "arm64" } else { "amd64" }
release_arch := if arch() == "aarch64" { "arm64" } else { "x64" }
vet_flags := "-vet -vet-cast -vet-style -vet-semicolon -vet-tabs"

# list available recipes
default:
	@just --list

# compile clay static library for host when missing or stale
clay:
	@if [ ! -f {{clay_dir}}/clay.a ] || [ src/native/clay.c -nt {{clay_dir}}/clay.a ] || [ vendor/clay/clay.h -nt {{clay_dir}}/clay.a ]; then \
		mkdir -p build {{clay_dir}}; \
		cc -c src/native/clay.c -std=c11 {{clay_cflags}} -o build/clay-host.o; \
		ar rcs {{clay_dir}}/clay.a build/clay-host.o; \
	fi

# format odin and shell source files
fmt:
	odinfmt src -w
	shfmt -w scripts packaging config/home/.local/bin/slate-cec

# type-check slate for host and arm64
check:
	odin check src {{vet_flags}} -vet-packages=main
	odin check src {{vet_flags}} -vet-packages=main -target:linux_arm64

# run unit tests
test: clay
	mkdir -p build
	odin test src {{vet_flags}} -vet-packages=main -out:build/slate-test -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true

# Build an artifact without accessing a device.
build platform="linux" profile="dev":
	#!/usr/bin/env bash
	set -euo pipefail
	case {{quote(profile)}} in dev|release) ;; *) echo 'expected dev or release' >&2; exit 2 ;; esac
	case {{quote(platform)}} in
		linux|{{linux_arch}}) just _build-native {{quote(profile)}} ;;
		arm64) just _build-arm64 {{quote(profile)}} ;;
		*) echo 'expected linux, amd64, or arm64 (amd64 requires an amd64 host)' >&2; exit 2 ;;
	esac

[private]
_build-native profile: clay
	#!/usr/bin/env bash
	set -euo pipefail
	flags=(-no-rpath)
	if [[ {{quote(profile)}} == release ]]; then
		flags+=(-o:speed -source-code-locations:filename -extra-linker-flags:-s)
	else
		flags+=(-debug)
	fi
	out=build/linux-{{linux_arch}}/{{profile}}
	mkdir -p "$out"
	odin build src {{vet_flags}} -vet-packages=main "${flags[@]}" -out:"$out/slate"

# Build the native Linux release archive.
bundle: (build "linux" "release")
	sh packaging/linux/bundle.sh build/release/slate-linux-{{release_arch}}.tar.zst

check-packaging:
	shellcheck packaging/linux/*.sh scripts/sync-sysroot.sh scripts/install-odroid.sh config/home/.local/bin/slate-cec
	shellcheck --shell=bash --exclude=SC2034,SC2154 packaging/aur/slate-bin/PKGBUILD.in packaging/aur/slate-git/PKGBUILD

# preview slate in a window on this pc
dev: build
	./build/linux-{{linux_arch}}/dev/slate --windowed

# sync minimal aarch64 sysroot from odroid for cross-compilation
sysroot-arm64 target=host:
	./scripts/sync-sysroot.sh "{{target}}"

# compile clay and stb_truetype static libraries for odroid (linux_arm64) when missing or stale
deps-arm64:
	@if [ ! -f vendor/clay/linux-arm64/clay.a ] || [ src/native/clay.c -nt vendor/clay/linux-arm64/clay.a ] || [ vendor/clay/clay.h -nt vendor/clay/linux-arm64/clay.a ]; then \
		mkdir -p build vendor/clay/linux-arm64; \
		clang --target=aarch64-unknown-linux-gnu --sysroot={{quote(sysroot)}} -c src/native/clay.c -std=c11 -O2 -o build/clay-arm64.o; \
		llvm-ar rcs vendor/clay/linux-arm64/clay.a build/clay-arm64.o; \
	fi
	@stb_dir="$(odin root)/vendor/stb/src"; \
	if [ ! -f build/stb_truetype-arm64.a ] || [ "$stb_dir/stb_truetype.c" -nt build/stb_truetype-arm64.a ] || [ "$stb_dir/stb_truetype.h" -nt build/stb_truetype-arm64.a ]; then \
		mkdir -p build; \
		clang --target=aarch64-unknown-linux-gnu --sysroot={{quote(sysroot)}} -c "$stb_dir/stb_truetype.c" -O2 -o build/stb_truetype-arm64.o; \
		llvm-ar rcs build/stb_truetype-arm64.a build/stb_truetype-arm64.o; \
	fi

[private]
_build-arm64 profile: deps-arm64
	#!/usr/bin/env bash
	set -euo pipefail
	flags=()
	link_flags=()
	if [[ {{quote(profile)}} == release ]]; then
		flags=(-o:speed -source-code-locations:filename)
		link_flags=(-s)
	else
		flags=(-debug)
	fi
	out=build/linux-arm64/{{profile}}
	mkdir -p "$out"
	odin build src {{vet_flags}} -vet-packages=main -target:linux_arm64 -use-single-module -build-mode:obj "${flags[@]}" -out:"$out/slate.o"
	clang --target=aarch64-unknown-linux-gnu -fuse-ld=lld --sysroot={{quote(sysroot)}} \
		"$out/slate.o" vendor/clay/linux-arm64/clay.a build/stb_truetype-arm64.a \
		-L{{quote(sysroot)}}/usr/lib -lSDL3 -lSDL3_image -lm "${link_flags[@]}" \
		-o "$out/slate"

# Install an existing artifact without rebuilding or launching it.
install platform profile="dev" device=host:
	@test {{quote(platform)}} = odroid || { echo 'expected odroid' >&2; exit 2; }
	bash scripts/install-odroid.sh {{quote(profile)}} {{quote(device)}}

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
		mesa labwc kanshi wlr-randr noto-fonts noto-fonts-cjk noto-fonts-emoji \
		pipewire pipewire-alsa pipewire-pulse wireplumber \
		sdl3 sdl3_image sdl3_ttf ffmpeg libass libnfs libjpeg-turbo'

# deploy labwc, autologin, journald, and ucm2 configs to the odroid
deploy-config target=host:
	./scripts/deploy-config.sh "{{target}}"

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
