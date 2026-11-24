#!/usr/bin/env bash
set -euo pipefail

target="${1:-odroid}"

# user configs (~/.bash_profile, ~/.config/labwc, ~/.config/kanshi, ~/.local/bin)
ssh "$target" 'mkdir -p ~/.config/labwc ~/.config/kanshi ~/.local/bin'
scp config/home/.bash_profile "$target:~/.bash_profile"
scp config/home/.config/labwc/rc.xml config/home/.config/labwc/autostart config/home/.config/labwc/environment "$target:~/.config/labwc/"
scp config/home/.config/kanshi/config "$target:~/.config/kanshi/"
scp config/home/.local/bin/slate-cec "$target:~/.local/bin/"
ssh "$target" 'chmod +x ~/.config/labwc/autostart ~/.local/bin/slate-cec'

# system configs (getty@tty1 autologin, volatile journald, alsa ucm2, power sudoers)
ssh "$target" 'rm -rf /tmp/slate-sys && mkdir -p /tmp/slate-sys'
scp -r config/systemd config/ucm2 config/sudoers "$target:/tmp/slate-sys/"
ssh -t "$target" '
	sudo install -Dm644 /tmp/slate-sys/systemd/getty@tty1.service.d/autologin.conf \
		/etc/systemd/system/getty@tty1.service.d/autologin.conf &&
	sudo install -Dm644 /tmp/slate-sys/systemd/journald.conf.d/volatile.conf \
		/etc/systemd/journald.conf.d/volatile.conf &&
	sudo install -Dm644 /tmp/slate-sys/systemd/logind.conf.d/power-key.conf \
		/etc/systemd/logind.conf.d/power-key.conf &&
	sudo rm -f /etc/sudoers.d/slate-power &&
	sudo install -Dm440 /tmp/slate-sys/sudoers/slate-power \
		/etc/sudoers.d/zz-slate-power &&
	sudo install -Dm644 /tmp/slate-sys/ucm2/Amlogic/odroid-n2/odroid-n2.conf \
		/usr/share/alsa/ucm2/Amlogic/odroid-n2/odroid-n2.conf &&
	sudo install -Dm644 /tmp/slate-sys/ucm2/Amlogic/odroid-n2/HiFi.conf \
		/usr/share/alsa/ucm2/Amlogic/odroid-n2/HiFi.conf &&
	sudo mkdir -p /usr/share/alsa/ucm2/conf.d/axg-sound-card &&
	sudo ln -sfn ../../Amlogic/odroid-n2/odroid-n2.conf \
		/usr/share/alsa/ucm2/conf.d/axg-sound-card/ODROID-N2.conf &&
	rm -rf /tmp/slate-sys &&
	sudo systemctl daemon-reload &&
	XDG_RUNTIME_DIR="/run/user/$(id -u)" systemctl --user restart pipewire wireplumber 2>/dev/null || true
'
