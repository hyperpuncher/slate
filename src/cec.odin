package slate

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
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
CEC_DEV_PATH :: "/dev/cec0"
@(private = "file")
CEC_PHYS_ADDR_INVALID :: u16(0xffff)
// _IOR('a', 1, __u16) from <linux/cec.h>
@(private = "file")
CEC_ADAP_G_PHYS_ADDR :: u32((2 << 30) | (size_of(u16) << 16) | ('a' << 8) | 1)

// TVs often finish booting and run their ARC/CEC handshake several seconds
// after wake, which can switch an AVR from this source back to TV audio.
// Re-asserting active source across a bounded wake window restores AVR audio
// without fighting manual input switches later.
@(private = "file")
CEC_WAKE_REASSERT_INTERVAL :: 7 * time.Second
@(private = "file")
CEC_WAKE_REASSERT_COUNT :: 3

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
Display_State :: struct {
	output_buf: [64]u8,
	output_len: int,
	scale_buf:  [32]u8,
	scale_len:  int,
}

cec_phys_addr_valid :: proc(pa: u16) -> bool {
	return pa != 0 && pa != CEC_PHYS_ADDR_INVALID
}

cec_phys_addr_format :: proc(buf: []u8, pa: u16) -> string {
	return fmt.bprintf(
		buf,
		"phys-addr=%x.%x.%x.%x",
		(pa >> 12) & 0xf,
		(pa >> 8) & 0xf,
		(pa >> 4) & 0xf,
		pa & 0xf,
	)
}

wlr_randr_parse :: proc(text: string, preferred_output := "") -> (output: string, scale: string) {
	rem := text
	cur := ""
	first_out := ""
	first_scale := ""
	hdmi_out := ""
	hdmi_scale := ""
	pref_out := ""
	pref_scale := ""

	for line in strings.split_lines_iterator(&rem) {
		if len(line) == 0 {
			continue
		}
		if line[0] != ' ' && line[0] != '	' {
			name, _, _ := strings.partition(line, " ")
			cur = strings.trim_space(name)
			if len(first_out) == 0 {
				first_out = cur
			}
			if len(hdmi_out) == 0 && strings.has_prefix(cur, "HDMI-") {
				hdmi_out = cur
			}
			if len(preferred_output) > 0 && cur == preferred_output {
				pref_out = cur
			}
			continue
		}
		trimmed := strings.trim_space(line)
		if strings.has_prefix(trimmed, "Scale:") {
			s := strings.trim_space(strings.trim_prefix(trimmed, "Scale:"))
			if cur == first_out && len(first_scale) == 0 {
				first_scale = s
			}
			if cur == hdmi_out && len(hdmi_scale) == 0 {
				hdmi_scale = s
			}
			if cur == pref_out && len(pref_scale) == 0 {
				pref_scale = s
			}
		}
	}

	if len(preferred_output) > 0 {
		return preferred_output, pref_scale
	}
	if len(hdmi_out) > 0 {
		return hdmi_out, hdmi_scale
	}
	return first_out, first_scale
}

@(private = "file")
cec_phys_addr :: proc(cached: ^u16) -> (u16, bool) {
	if fd := posix.open(CEC_DEV_PATH, {.CLOEXEC}); fd >= 0 {
		defer posix.close(fd)
		pa: u16 = CEC_PHYS_ADDR_INVALID
		if linux.ioctl(linux.Fd(fd), CEC_ADAP_G_PHYS_ADDR, uintptr(&pa)) == 0 &&
		   cec_phys_addr_valid(pa) {
			cached^ = pa
			return pa, true
		}
	}
	return cached^, cec_phys_addr_valid(cached^)
}

@(private = "file")
deadline_ms :: proc(now, target: time.Tick) -> c.int {
	rem := time.duration_milliseconds(time.tick_diff(now, target))
	return rem > 0 ? c.int(rem) : 0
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
run_capture :: proc(cmd: []string, allocator := context.temp_allocator) -> (string, bool) {
	r, w, perr := os.pipe()
	if perr != nil {
		return "", false
	}
	defer os.close(r)

	p, err := start_process({command = cmd, stdout = w})
	os.close(w)
	if err != nil {
		return "", false
	}
	data, rerr := os.read_entire_file_from_file(r, allocator)
	_, _ = os.process_wait(p)
	if rerr != nil {
		return "", false
	}
	return string(data), true
}

@(private = "file")
display_refresh :: proc(disp: ^Display_State) {
	env_out := os.get_env("SLATE_HDMI_OUTPUT", context.temp_allocator)
	env_scale := os.get_env("SLATE_HDMI_SCALE", context.temp_allocator)

	out := env_out
	scale := env_scale
	if len(out) == 0 || len(scale) == 0 {
		if text, ok := run_capture({"wlr-randr"}); ok {
			parsed_out, parsed_scale := wlr_randr_parse(text, env_out)
			if len(out) == 0 {
				out = parsed_out
			}
			if len(scale) == 0 {
				scale = parsed_scale
			}
		}
	}

	if len(out) > 0 {
		disp.output_len = copy(disp.output_buf[:], out)
	}
	if len(scale) > 0 {
		disp.scale_len = copy(disp.scale_buf[:], scale)
	}
}

@(private = "file")
display_set_power :: proc(disp: ^Display_State, on: bool) {
	if on {
		if disp.output_len == 0 {
			display_refresh(disp)
		}
		if disp.output_len == 0 {
			return
		}
		out := string(disp.output_buf[:disp.output_len])
		if disp.scale_len > 0 {
			scale := string(disp.scale_buf[:disp.scale_len])
			run_quiet({"wlr-randr", "--output", out, "--on", "--scale", scale})
		} else {
			run_quiet({"wlr-randr", "--output", out, "--on"})
		}
	} else {
		display_refresh(disp)
		if disp.output_len == 0 {
			return
		}
		out := string(disp.output_buf[:disp.output_len])
		run_quiet({"wlr-randr", "--output", out, "--off"})
	}
}

@(private = "file")
cec_send_volume_to :: proc(target: string, extra: ..string) -> bool {
	buf: [8]string
	buf[0] = "cec-ctl"
	buf[1] = "--skip-info"
	buf[2] = "--to"
	buf[3] = target
	n := 4
	for arg in extra {
		if n < len(buf) {
			buf[n] = arg
			n += 1
		}
	}
	out, ok := run_capture(buf[:n])
	return ok && !strings.contains(out, "Not Acknowledged")
}

// Prefer Audio System (5); fall back to TV (0) when no AVR/soundbar responds.
@(private = "file")
cec_send_volume :: proc(extra: ..string) -> string {
	if cec_send_volume_to("5", ..extra) {
		return "5"
	}
	_ = cec_send_volume_to("0", ..extra)
	return "0"
}

@(private = "file")
cec_claim_active_source :: proc(cached_pa: ^u16) {
	pa, ok := cec_phys_addr(cached_pa)
	if !ok {
		return
	}
	pa_buf: [24]u8
	run_quiet({"cec-ctl", "--skip-info", "--active-source", cec_phys_addr_format(pa_buf[:], pa)})
}

@(private = "file")
cec_toggle_standby :: proc(cached_pa: ^u16, disp: ^Display_State) -> bool {
	if os.exists(CEC_STANDBY_FLAG) {
		_ = os.remove(CEC_STANDBY_FLAG)
		if pa, ok := cec_phys_addr(cached_pa); ok {
			pa_buf: [24]u8
			run_quiet(
				{
					"cec-ctl",
					"--skip-info",
					"--to",
					"0",
					"--image-view-on",
					"--active-source",
					cec_phys_addr_format(pa_buf[:], pa),
				},
			)
		} else {
			run_quiet({"cec-ctl", "--skip-info", "--to", "0", "--image-view-on"})
		}
		display_set_power(disp, true)
		return true
	}
	_ = os.write_entire_file(CEC_STANDBY_FLAG, "")
	for app in APPS {
		run_quiet({"pkill", "-TERM", "-x", app.cmd})
	}
	run_quiet({"sudo", "-n", "/usr/bin/chvt", "1"})
	run_quiet({"cec-ctl", "--skip-info", "--to", "0", "--standby"})
	display_set_power(disp, false)
	return false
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
	vol_target := "5"
	next_repeat: time.Tick
	last_power: time.Tick
	cached_pa: u16 = CEC_PHYS_ADDR_INVALID
	_, _ = cec_phys_addr(&cached_pa)
	disp: Display_State
	display_refresh(&disp)
	wake_left := 0
	next_wake: time.Tick

	for {
		free_all(context.temp_allocator)

		now := time.tick_now()
		timeout: c.int = -1
		if held_code != 0 {
			timeout = deadline_ms(now, next_repeat)
		}
		if wake_left > 0 {
			wake_ms := deadline_ms(now, next_wake)
			if timeout < 0 || wake_ms < timeout {
				timeout = wake_ms
			}
		}
		if nfds == 0 && timeout < 0 {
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
					power_now := time.tick_now()
					if last_power == {} ||
					   time.tick_diff(last_power, power_now) >= CEC_POWER_DEBOUNCE {
						last_power = power_now
						if cec_toggle_standby(&cached_pa, &disp) {
							wake_left = CEC_WAKE_REASSERT_COUNT
							next_wake = time.tick_add(time.tick_now(), CEC_WAKE_REASSERT_INTERVAL)
						} else {
							wake_left = 0
						}
					}
					continue
				}

				cmd := cec_volume_cmd(ev.code)
				if cmd == "" {continue}
				if ev.value == 1 {
					if ev.code == KEY_MUTE {
						_ = cec_send_volume(
							"--user-control-pressed",
							cmd,
							"--user-control-released",
						)
					} else {
						held_code = ev.code
						vol_target = cec_send_volume("--user-control-pressed", cmd)
						next_repeat = time.tick_add(time.tick_now(), CEC_HOLD_DELAY)
					}
				} else if ev.value == 0 && ev.code == held_code {
					held_code = 0
					_ = cec_send_volume_to(vol_target, "--user-control-released")
				}
			}
		}

		if held_code != 0 && time.tick_diff(time.tick_now(), next_repeat) <= 0 {
			if cmd := cec_volume_cmd(held_code); cmd != "" {
				_ = cec_send_volume_to(vol_target, "--user-control-pressed", cmd)
			}
			next_repeat = time.tick_add(time.tick_now(), CEC_HOLD_REPEAT)
		}

		if wake_left > 0 {
			if os.exists(CEC_STANDBY_FLAG) {
				wake_left = 0
			} else if time.tick_diff(time.tick_now(), next_wake) <= 0 {
				cec_claim_active_source(&cached_pa)
				wake_left -= 1
				next_wake = time.tick_add(time.tick_now(), CEC_WAKE_REASSERT_INTERVAL)
			}
		}
	}
}

cec_start :: proc() {
	if !os.exists(CEC_DEV_PATH) {return}
	_ = thread.create_and_start(cec_loop, self_cleanup = true)
}
