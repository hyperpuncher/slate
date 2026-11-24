package slate

import "core:c"
import "core:fmt"
import "core:os"
import "core:sys/posix"
import "core:thread"
import "core:time"

@(private = "file")
VOL_MAX_FDS :: 16
@(private = "file")
VOL_HOLD_DELAY :: 450 * time.Millisecond
@(private = "file")
VOL_HOLD_REPEAT :: 250 * time.Millisecond
@(private = "file")
VOL_EV_KEY :: 1
@(private = "file")
VOL_KEY_MUTE :: 113
@(private = "file")
VOL_KEY_DOWN :: 114
@(private = "file")
VOL_KEY_UP :: 115

@(private = "file")
Evdev_Event :: struct {
	tv_sec:  c.long,
	tv_usec: c.long,
	type:    u16,
	code:    u16,
	value:   i32,
}

@(private = "file")
vol_cmd_for_key :: proc(code: u16) -> cstring {
	switch code {
	case VOL_KEY_UP:
		return "ui-cmd=volume-up"
	case VOL_KEY_DOWN:
		return "ui-cmd=volume-down"
	case VOL_KEY_MUTE:
		return "ui-cmd=mute"
	}
	return nil
}

@(private = "file")
vol_run_cec :: proc(a1, a2, a3: cstring) {
	pid := posix.fork()
	if pid == 0 {
		nullfd := posix.open("/dev/null", {.WRONLY})
		if nullfd >= 0 {
			_ = posix.dup2(nullfd, posix.STDOUT_FILENO)
			_ = posix.dup2(nullfd, posix.STDERR_FILENO)
			posix.close(nullfd)
		}
		argv: [8]cstring
		n := 0
		argv[n] = "cec-ctl"; n += 1
		argv[n] = "--skip-info"; n += 1
		argv[n] = "--to"; n += 1
		argv[n] = "5"; n += 1
		if a1 != nil {argv[n] = a1; n += 1}
		if a2 != nil {argv[n] = a2; n += 1}
		if a3 != nil {argv[n] = a3; n += 1}
		argv[n] = nil
		posix.execvp("cec-ctl", raw_data(argv[:]))
		posix._exit(127)
	}
	if pid > 0 {
		st: c.int
		_ = posix.waitpid(pid, &st, {})
	}
}

@(private = "file")
vol_open_devices :: proc(pfds: []posix.pollfd) -> int {
	n := 0
	for i in 0 ..< min(VOL_MAX_FDS, len(pfds)) {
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
volume_loop :: proc() {
	pfds: [VOL_MAX_FDS]posix.pollfd
	nfds := vol_open_devices(pfds[:])

	held_code: u16 = 0
	next_repeat: time.Tick

	for {
		timeout: c.int = -1
		if held_code != 0 {
			rem := time.duration_milliseconds(time.tick_diff(time.tick_now(), next_repeat))
			timeout = rem > 0 ? c.int(rem) : 0
		} else if nfds == 0 {
			time.sleep(2 * time.Second)
			nfds = vol_open_devices(pfds[:])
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
				nfds = vol_open_devices(pfds[:])
				held_code = 0
				break
			}
			if !(.IN in pfds[i].revents) {continue}

			ev: Evdev_Event
			for posix.read(pfds[i].fd, cast([^]u8)&ev, size_of(Evdev_Event)) ==
			    size_of(Evdev_Event) {
				if ev.type != VOL_EV_KEY {continue}
				cmd := vol_cmd_for_key(ev.code)
				if cmd == nil {continue}

				if ev.value == 1 {
					if ev.code == VOL_KEY_MUTE {
						vol_run_cec("--user-control-pressed", cmd, "--user-control-released")
					} else {
						held_code = ev.code
						vol_run_cec("--user-control-pressed", cmd, nil)
						next_repeat = time.tick_add(time.tick_now(), VOL_HOLD_DELAY)
					}
				} else if ev.value == 0 && ev.code == held_code {
					held_code = 0
					vol_run_cec("--user-control-released", nil, nil)
				}
			}
		}

		if held_code != 0 && time.tick_diff(time.tick_now(), next_repeat) <= 0 {
			if cmd := vol_cmd_for_key(held_code); cmd != nil {
				vol_run_cec("--user-control-pressed", cmd, nil)
			}
			next_repeat = time.tick_add(time.tick_now(), VOL_HOLD_REPEAT)
		}
	}
}

volume_start :: proc() {
	if !os.exists("/dev/cec0") {return}
	_ = thread.create_and_start(volume_loop, self_cleanup = true)
}
