package slate

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:sys/posix"

@(private = "file")
process_start_mu: sync.Mutex

Clock_Text :: struct {
	time_buf: [16]u8,
	time_len: int,
	date_buf: [32]u8,
	date_len: int,
	minute:   int,
}

clock_now :: proc() -> Clock_Text {
	out: Clock_Text
	now := posix.time(nil)
	tm: posix.tm
	if posix.localtime_r(&now, &tm) == nil {
		return out
	}
	out.minute = int(tm.tm_min)
	t_str := fmt.bprintf(out.time_buf[:], "%02d:%02d", int(tm.tm_hour), int(tm.tm_min))
	out.time_len = len(t_str)

	days := [7]string{"sun", "mon", "tue", "wed", "thu", "fri", "sat"}
	months := [12]string {
		"jan",
		"feb",
		"mar",
		"apr",
		"may",
		"jun",
		"jul",
		"aug",
		"sep",
		"oct",
		"nov",
		"dec",
	}
	day_name := days[clamp(int(tm.tm_wday), 0, 6)]
	mon_name := months[clamp(int(tm.tm_mon), 0, 11)]
	d_str := fmt.bprintf(out.date_buf[:], "%s, %s %d", day_name, mon_name, int(tm.tm_mday))
	out.date_len = len(d_str)
	return out
}

resolve_command :: proc(name: string) -> (path: string, ok: bool) {
	if strings.contains_rune(name, '/') {
		return name, os.exists(name)
	}
	path_env := os.get_env("PATH", context.temp_allocator)
	for dir in strings.split_iterator(&path_env, ":") {
		if len(dir) == 0 {
			continue
		}
		candidate, err := filepath.join({dir, name}, context.temp_allocator)
		if err == nil && os.exists(candidate) {
			return candidate, true
		}
	}
	if home := os.get_env("HOME", context.temp_allocator); len(home) > 0 {
		candidate, err := filepath.join({home, ".local", "bin", name}, context.temp_allocator)
		if err == nil && os.exists(candidate) {
			return candidate, true
		}
	}
	return "", false
}

// Serialized wrapper around os.process_start (not thread-safe in core:os).
start_process :: proc(desc: os.Process_Desc) -> (os.Process, os.Error) {
	sync.mutex_guard(&process_start_mu)
	return os.process_start(desc)
}

spawn_command :: proc(args: []string) -> (proc_handle: os.Process, ok: bool) {
	if len(args) == 0 {
		return {}, false
	}
	exe, found := resolve_command(args[0])
	if !found {
		return {}, false
	}

	cmd := make([]string, len(args), context.temp_allocator)
	cmd[0] = exe
	copy(cmd[1:], args[1:])

	p, err := start_process({command = cmd, stdout = os.stdout, stderr = os.stderr})
	if err != nil {
		return {}, false
	}
	return p, true
}

child_is_running :: proc(child: ^os.Process) -> bool {
	if child.pid <= 0 {
		return false
	}
	state, err := os.process_wait(child^, timeout = 0)
	if err == .Timeout || (err == nil && !state.exited) {
		return true
	}
	child^ = {}
	return false
}
