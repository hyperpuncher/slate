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
	time_buf:       [16]u8,
	time_len:       int,
	date_buf:       [32]u8,
	date_len:       int,
	minute_stamp:   i64,
	ms_to_next_min: i32,
}

clock_now :: proc() -> Clock_Text {
	out: Clock_Text
	now := posix.time(nil)
	tm: posix.tm
	if posix.localtime_r(&now, &tm) == nil {
		out.ms_to_next_min = 5000
		return out
	}
	out.minute_stamp = i64(now) / 60
	out.ms_to_next_min = i32(max(60 - int(tm.tm_sec), 1)) * 1000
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

clock_sync :: proc(clk: ^Clock_Text) -> bool {
	now_s := i64(posix.time(nil))
	if now_s / 60 == clk.minute_stamp {
		clk.ms_to_next_min = i32(max(60 - int(now_s % 60), 1)) * 1000
		return false
	}
	clk^ = clock_now()
	return true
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
	if p, err := start_process({command = args, stdout = os.stdout, stderr = os.stderr});
	   err == nil {
		return p, true
	}
	if strings.contains_rune(args[0], '/') {
		return {}, false
	}
	home := os.get_env("HOME", context.temp_allocator)
	if len(home) == 0 {
		return {}, false
	}
	candidate, jerr := filepath.join({home, ".local", "bin", args[0]}, context.temp_allocator)
	if jerr != nil {
		return {}, false
	}
	cmd := make([]string, len(args), context.temp_allocator)
	cmd[0] = candidate
	copy(cmd[1:], args[1:])
	p, err := start_process({command = cmd, stdout = os.stdout, stderr = os.stderr})
	return p, err == nil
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
