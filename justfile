set shell := ["bash", "-euo", "pipefail", "-c"]
set script-interpreter := ["bash", "-euo", "pipefail"]
set lazy

host := "odroid"
sysroot := env("SYSROOT", env("ARM64_SYSROOT", cache_directory() / "arm64-sysroot"))
clay_dir := if arch() == "aarch64" { "vendor/clay/linux-arm64" } else { "vendor/clay/linux" }
clay_cflags := if arch() == "aarch64" { "-fPIC -O3" } else { "-march=x86-64 -mtune=generic -fPIC -O3" }
linux_arch := if arch() == "aarch64" { "arm64" } else if arch() == "x86_64" { "amd64" } else { error("unsupported arch: " + arch()) }
pkg_arch := if arch() == "x86_64" { "x64" } else if arch() == "aarch64" { "arm64" } else { error("unsupported arch: " + arch()) }
vet_flags := "-vet -vet-cast -vet-style -vet-semicolon -vet-tabs -vet-atomic-access"

# list available recipes
default:
	@just --list

# compile clay static library for host when missing or stale
[group('build')]
clay:
	@if [ ! -f {{clay_dir}}/clay.a ] || [ src/native/clay.c -nt {{clay_dir}}/clay.a ] || [ vendor/clay/clay.h -nt {{clay_dir}}/clay.a ]; then \
		mkdir -p build {{clay_dir}}; \
		cc -c src/native/clay.c -std=c11 {{clay_cflags}} -o build/clay-host.o; \
		ar rcs {{clay_dir}}/clay.a build/clay-host.o; \
	fi

# format odin and shell source files
[group('dev')]
fmt:
	odinfmt src -w
	shfmt -w scripts packaging

# type-check slate for host and arm64
[group('dev')]
check:
	odin check src {{vet_flags}} -vet-packages:main
	odin check src {{vet_flags}} -vet-packages:main -target:linux_arm64

# run unit tests
[group('dev')]
test: clay
	mkdir -p build
	odin test src {{vet_flags}} -vet-packages:main -out:build/slate-test -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true

# Build an artifact without accessing a device.
[group('build')]
[arg('platform', pattern='linux|amd64|arm64')]
[arg('profile', pattern='dev|release')]
[script]
build platform="linux" profile="dev":
	case {{quote(platform)}} in
		linux|{{linux_arch}}) just _build-native {{quote(profile)}} ;;
		arm64) just _build-arm64 {{quote(profile)}} ;;
		*) echo 'amd64 requires an amd64 host' >&2; exit 2 ;;
	esac

[private]
[script]
_build-native profile: clay
	flags=(-no-rpath)
	if [[ {{quote(profile)}} == release ]]; then
		flags+=(-o:speed -source-code-locations:filename -extra-linker-flags:-s)
	else
		flags+=(-debug)
	fi
	out=build/linux-{{linux_arch}}/{{profile}}
	mkdir -p "$out"
	odin build src {{vet_flags}} -vet-packages:main "${flags[@]}" -out:"$out/slate"

# Build the native Linux release archive.
[group('build')]
bundle: (build "linux" "release")
	sh packaging/linux/bundle.sh build/release/slate-linux-{{pkg_arch}}.tar.zst

[group('dev')]
check-packaging:
	shellcheck packaging/linux/*.sh scripts/*.sh config/slate/labwc/autostart config/slate/profile.sh
	shellcheck --shell=bash --exclude=SC2034,SC2154 packaging/aur/slate-bin/PKGBUILD.in packaging/aur/slate-git/PKGBUILD packaging/odroid/PKGBUILD packaging/odroid/slate-odroid.install

# preview slate in a window on this pc
[group('dev')]
dev: build
	./build/linux-{{linux_arch}}/dev/slate --windowed

# sync minimal aarch64 sysroot from odroid for cross-compilation
[group('odroid')]
sysroot-arm64 target=host:
	./scripts/sync-sysroot.sh "{{target}}"

# compile clay and stb_truetype static libraries for odroid (linux_arm64) when missing or stale
[group('odroid')]
deps-arm64:
	@if [ ! -f vendor/clay/linux-arm64/clay.a ] || [ src/native/clay.c -nt vendor/clay/linux-arm64/clay.a ] || [ vendor/clay/clay.h -nt vendor/clay/linux-arm64/clay.a ]; then \
		mkdir -p build vendor/clay/linux-arm64; \
		clang --target=aarch64-unknown-linux-gnu --sysroot={{quote(sysroot)}} -c src/native/clay.c -std=c11 -fPIC -O3 -o build/clay-arm64.o; \
		llvm-ar rcs vendor/clay/linux-arm64/clay.a build/clay-arm64.o; \
	fi
	@stb_dir="$(odin root)/vendor/stb/src"; \
	if [ ! -f build/stb_truetype-arm64.a ] || [ "$stb_dir/stb_truetype.c" -nt build/stb_truetype-arm64.a ] || [ "$stb_dir/stb_truetype.h" -nt build/stb_truetype-arm64.a ]; then \
		mkdir -p build; \
		clang --target=aarch64-unknown-linux-gnu --sysroot={{quote(sysroot)}} -c "$stb_dir/stb_truetype.c" -O2 -o build/stb_truetype-arm64.o; \
		llvm-ar rcs build/stb_truetype-arm64.a build/stb_truetype-arm64.o; \
	fi

[private]
[script]
_build-arm64 profile: deps-arm64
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
	odin build src {{vet_flags}} -vet-packages:main -target:linux_arm64 -use-single-module -build-mode:obj "${flags[@]}" -out:"$out/slate.o"
	clang --target=aarch64-unknown-linux-gnu -fuse-ld=lld --sysroot={{quote(sysroot)}} \
		"$out/slate.o" vendor/clay/linux-arm64/clay.a build/stb_truetype-arm64.a \
		-L{{quote(sysroot)}}/usr/lib -lSDL3 -lSDL3_image -lm "${link_flags[@]}" \
		-o "$out/slate"

# Install an existing artifact without rebuilding or launching it.
[group('odroid')]
[arg('platform', pattern='odroid')]
[arg('profile', pattern='dev|release')]
install platform profile="dev" device=host:
	bash scripts/install-odroid.sh {{quote(profile)}} {{quote(device)}}

# flash arch linux arm to an sd card or emmc (example: just flash /dev/sdb)
[group('odroid')]
flash device:
	./scripts/flash.sh "{{device}}"

# copy ssh key to the odroid
[group('odroid')]
ssh-copy target=host:
	ssh-copy-id "{{target}}"

# first boot: init pacman keys and full system update
[group('odroid')]
bootstrap target=host:
	ssh -t "{{target}}" 'su -c "pacman-key --init && pacman-key --populate archlinuxarm && pacman -Syu && reboot"'

# post-reboot: trim unused firmware, install base-devel + git, configure sudo, install paru-bin
[group('odroid')]
setup target=host:
	./scripts/setup.sh "{{target}}"

# cross-compile linux 7.3.4 with libreelec amlogic patches (amvdec + hdr10 + hbr audio)
[group('odroid')]
build-kernel:
	./scripts/build-kernel.sh

# cross-compile chewitt/ffmpeg (armsoc-9.0.2 with v4l2-request) for odroid
[group('odroid')]
build-ffmpeg:
	./scripts/build-ffmpeg.sh

# cross-compile mpv + libmpv linked against /opt/ffmpeg-amlogic (immune to pacman updates)
[group('odroid')]
build-mpv:
	./scripts/build-mpv.sh

# package aarch64 pacman archives (all, linux-amlogic, ffmpeg-amlogic, or slate-odroid)
[group('odroid')]
pkg target="all":
	./scripts/pkg-odroid.sh "{{target}}"

# package and install odroid system packages via pacman -U (all, linux-amlogic, ffmpeg-amlogic, or slate-odroid)
[group('odroid')]
deploy target="all" device=host:
	./scripts/deploy-odroid.sh "{{target}}" "{{device}}"
