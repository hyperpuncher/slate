host := "odroid"

# list available recipes
default:
	@just --list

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
		sdl3 ffmpeg libass libnfs libjpeg-turbo'

# deploy labwc, autologin, and journald configs to the odroid
deploy-config target=host:
	./scripts/deploy-config.sh "{{target}}"

# build and install missing amlogic axg audio clock/reset modules via dkms
install-audio-dkms target=host:
	./scripts/install-audio-dkms.sh "{{target}}"
