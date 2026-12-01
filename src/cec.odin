package slate

import "core:c"
import "core:fmt"
import "core:os"
import "core:sys/posix"
import "core:thread"
import "core:time"

@(private = "file")
CEC_MAX_FDS :: 16
@(private = "file")
CEC_HOLD_DELAY :: 450 * time.Millisecond
@(private = "file")
CEC_HOLD_REPEAT :: 250 * time.Millisecond
@(private = "file")
CEC_POWER_DEBOUNCE :: 1500 * time.Millisecond
@(private = "file")
CEC_STANDBY_FLAG :: "/tmp/slate-standby"

@(private = "file")
EV_KEY :: 1
@(private = "file")
KEY_MUTE :: 113
@(private = "file")
KEY_VOLUMEDOWN :: 114
@(private = "file")
KEY_VOLUMEUP :: 115
@(private = "file")
KEY_POWER :: 116
@(private = "file")
KEY_SLEEP :: 142

@(private = "file")
Evdev_Event :: struct {
	tv_sec:  c.long,
	tv_usec: c.long,
	type:    u16,
	code:    u16,
	value:   i32,
}

@(private = "file")
cec_volume_cmd :: proc(code: u16) -> string {
	switch code {
	case KEY_VOLUMEUP:
		return "ui-cmd=volume-up"
	case KEY_VOLUMEDOWN:
		return "ui-cmd=volume-down"
	case KEY_MUTE:
		return "ui-cmd=mute"
	}
	return ""
}

@(private = "file")
run_quiet :: proc(cmd: []string) {
	if p, err := start_process({command = cmd}); err == nil {
		_, _ = os.process_wait(p)
	}
}

@(private = "file")
cec_send_avr :: proc(extra: ..string) {
	buf: [8]string
	buf[0] = "cec-ctl"
	buf[1] = "--skip-info"
	buf[2] = "--to"
	buf[3] = "5"
	n := 4
	for arg in extra {
		if n < len(buf) {
			buf[n] = arg
			n += 1
		}
	}
	run_quiet(buf[:n])
}

@(private = "file")
cec_toggle_standby :: proc() {
	if os.exists(CEC_STANDBY_FLAG) {
		_ = os.remove(CEC_STANDBY_FLAG)
		run_quiet(
			{
				"cec-ctl",
				"--skip-info",
				"--to",
				"0",
				"--image-view-on",
				"--active-source",
				"phys-addr=2.1.0.0",
			},
		)
		run_quiet({"wlr-randr", "--output", "HDMI-A-1", "--on", "--scale", "2"})
	} else {
		_ = os.write_entire_file(CEC_STANDBY_FLAG, "")
		run_quiet({"pkill", "-TERM", "-x", "xenon"})
		run_quiet({"pkill", "-TERM", "-x", "leantube"})
		run_quiet({"sudo", "-n", "/usr/bin/chvt", "1"})
		run_quiet({"cec-ctl", "--skip-info", "--to", "0", "--standby"})
		run_quiet({"wlr-randr", "--output", "HDMI-A-1", "--off"})
	}
}

@(private = "file")
evdev_open_all :: proc(pfds: []posix.pollfd) -> int {
	n := 0
	for i in 0 ..< min(CEC_MAX_FDS, len(pfds)) {
		path := fmt.ctprintf("/dev/input/event%d", i)
		fd := posix.open(path, {.NONBLOCK, .CLOEXEC})
		if fd < 0 {continue}
		pfds[n] = {
			fd     = fd,
			events = {.IN},
		}
		n += 1
	}
	return n
}

@(private = "file")
cec_loop :: proc() {
	pfds: [CEC_MAX_FDS]posix.pollfd
	nfds := evdev_open_all(pfds[:])

	held_code: u16 = 0
	next_repeat: time.Tick
	last_power: time.Tick

	for {
		free_all(context.temp_allocator)

		timeout: c.int = -1
		if held_code != 0 {
			rem := time.duration_milliseconds(time.tick_diff(time.tick_now(), next_repeat))
			timeout = rem > 0 ? c.int(rem) : 0
		} else if nfds == 0 {
			time.sleep(2 * time.Second)
			nfds = evdev_open_all(pfds[:])
			continue
		}

		r := posix.poll(raw_data(pfds[:]), posix.nfds_t(nfds), timeout)
		if r < 0 {
			time.sleep(100 * time.Millisecond)
			continue
		}

		for i in 0 ..< nfds {
			if (.ERR in pfds[i].revents) ||
			   (.HUP in pfds[i].revents) ||
			   (.NVAL in pfds[i].revents) {
				for j in 0 ..< nfds {posix.close(pfds[j].fd)}
				nfds = evdev_open_all(pfds[:])
				held_code = 0
				break
			}
			if !(.IN in pfds[i].revents) {continue}

			ev: Evdev_Event
			for posix.read(pfds[i].fd, cast([^]u8)&ev, size_of(Evdev_Event)) ==
			    size_of(Evdev_Event) {
				if ev.type != EV_KEY {continue}
				if (ev.code == KEY_POWER || ev.code == KEY_SLEEP) && ev.value == 1 {
					now := time.tick_now()
					if last_power == {} || time.tick_diff(last_power, now) >= CEC_POWER_DEBOUNCE {
						last_power = now
						cec_toggle_standby()
					}
					continue
				}

				cmd := cec_volume_cmd(ev.code)
				if cmd == "" {continue}
				if ev.value == 1 {
					if ev.code == KEY_MUTE {
						cec_send_avr("--user-control-pressed", cmd, "--user-control-released")
					} else {
						held_code = ev.code
						cec_send_avr("--user-control-pressed", cmd)
						next_repeat = time.tick_add(time.tick_now(), CEC_HOLD_DELAY)
					}
				} else if ev.value == 0 && ev.code == held_code {
					held_code = 0
					cec_send_avr("--user-control-released")
				}
			}
		}

		if held_code != 0 && time.tick_diff(time.tick_now(), next_repeat) <= 0 {
			if cmd := cec_volume_cmd(held_code); cmd != "" {
				cec_send_avr("--user-control-pressed", cmd)
			}
			next_repeat = time.tick_add(time.tick_now(), CEC_HOLD_REPEAT)
		}
	}
}

cec_start :: proc() {
	if !os.exists("/dev/cec0") {return}
	_ = thread.create_and_start(cec_loop, self_cleanup = true)
}
