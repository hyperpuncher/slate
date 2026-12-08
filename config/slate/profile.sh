# shellcheck shell=sh
case ":$PATH:" in
	*:"$HOME/.local/bin":*) ;;
	*) PATH="$HOME/.local/bin:$PATH"; export PATH ;;
esac

if [ -z "${WAYLAND_DISPLAY:-}" ] && [ "${XDG_VTNR:-}" = "1" ]; then
	exec labwc -C /etc/slate/labwc
fi
