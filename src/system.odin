package slate

import "core:c"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sys/posix"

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

spawn_command :: proc(args: []string) -> (pid: posix.pid_t, ok: bool) {
	if len(args) == 0 {
		return 0, false
	}
	exe, found := resolve_command(args[0])
	if !found {
		return 0, false
	}

	c_args := make([]cstring, len(args) + 1, context.temp_allocator)
	c_args[0] = strings.clone_to_cstring(exe, context.temp_allocator)
	for i in 1 ..< len(args) {
		c_args[i] = strings.clone_to_cstring(args[i], context.temp_allocator)
	}
	c_args[len(args)] = nil

	child := posix.fork()
	if child < 0 {
		return 0, false
	}
	if child == 0 {
		posix.execvp(c_args[0], raw_data(c_args))
		posix._exit(127)
	}
	return child, true
}

child_is_running :: proc(pid: ^posix.pid_t) -> bool {
	if pid^ <= 0 {
		return false
	}
	status: c.int
	res := posix.waitpid(pid^, &status, {.NOHANG})
	if res == 0 {
		return true
	}
	pid^ = 0
	return false
}
