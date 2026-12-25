package slate

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:sys/posix"
import "core:thread"
import "core:time"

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
KEY_WAKEUP :: 143

@(private = "file")
CEC_DEV_PATH :: "/dev/cec0"
@(private = "file")
CEC_PHYS_ADDR_INVALID :: u16(0xffff)

// Linux CEC UAPI ioctls (verified against <linux/cec.h>)
@(private = "file")
CEC_ADAP_G_PHYS_ADDR :: u32(0x80026101)
@(private = "file")
CEC_ADAP_G_LOG_ADDRS :: u32(0x805c6103)
@(private = "file")
CEC_ADAP_S_LOG_ADDRS :: u32(0xc05c6104)
@(private = "file")
CEC_TRANSMIT :: u32(0xc0386105)
@(private = "file")
CEC_RECEIVE :: u32(0xc0386106)
@(private = "file")
CEC_DQEVENT :: u32(0xc0506107)
@(private = "file")
CEC_S_MODE :: u32(0x40046109)

@(private = "file")
CEC_MODE_INITIATOR :: u32(0x01)
@(private = "file")
CEC_MODE_FOLLOWER :: u32(0x10)

@(private = "file")
CEC_LOG_ADDR_TV :: u8(0)
@(private = "file")
CEC_LOG_ADDR_AUDIOSYSTEM :: u8(5)
@(private = "file")
CEC_LOG_ADDR_UNREGISTERED :: u8(15)
@(private = "file")
CEC_LOG_ADDR_BROADCAST :: u8(15)
@(private = "file")
CEC_LOG_ADDR_INVALID :: u8(0xff)

@(private = "file")
CEC_LOG_ADDR_TYPE_PLAYBACK :: u8(3)
@(private = "file")
CEC_OP_PRIM_DEVTYPE_PLAYBACK :: u8(4)
@(private = "file")
CEC_OP_ALL_DEVTYPE_PLAYBACK :: u8(0x10)
@(private = "file")
CEC_OP_CEC_VERSION_1_4 :: u8(5)
@(private = "file")
CEC_VENDOR_ID_NONE :: u32(0xffffffff)

@(private = "file")
CEC_RX_STATUS_OK :: u8(0x01)
@(private = "file")
CEC_TX_STATUS_OK :: u8(0x01)
@(private = "file")
CEC_EVENT_STATE_CHANGE :: u32(1)

// CEC opcodes and UI commands
@(private = "file")
CEC_MSG_IMAGE_VIEW_ON :: u8(0x04)
@(private = "file")
CEC_MSG_STANDBY :: u8(0x36)
@(private = "file")
CEC_MSG_USER_CONTROL_PRESSED :: u8(0x44)
@(private = "file")
CEC_MSG_USER_CONTROL_RELEASED :: u8(0x45)
@(private = "file")
CEC_MSG_SYSTEM_AUDIO_MODE_REQUEST :: u8(0x70)
@(private = "file")
CEC_MSG_GIVE_SYSTEM_AUDIO_MODE_STATUS :: u8(0x7d)
@(private = "file")
CEC_MSG_SYSTEM_AUDIO_MODE_STATUS :: u8(0x7e)
@(private = "file")
CEC_MSG_ROUTING_CHANGE :: u8(0x80)
@(private = "file")
CEC_MSG_ACTIVE_SOURCE :: u8(0x82)
@(private = "file")
CEC_MSG_REQUEST_ACTIVE_SOURCE :: u8(0x85)
@(private = "file")
CEC_MSG_SET_STREAM_PATH :: u8(0x86)
@(private = "file")
CEC_MSG_GIVE_DEVICE_POWER_STATUS :: u8(0x8f)
@(private = "file")
CEC_MSG_REPORT_POWER_STATUS :: u8(0x90)

@(private = "file")
CEC_OP_POWER_STATUS_ON :: u8(0x00)
@(private = "file")
CEC_OP_POWER_STATUS_STANDBY :: u8(0x01)
@(private = "file")
CEC_OP_POWER_STATUS_TO_ON :: u8(0x02)
@(private = "file")
CEC_OP_AUD_MODE_ON :: u8(0x01)

@(private = "file")
CEC_OP_UI_CMD_VOLUME_UP :: u8(0x41)
@(private = "file")
CEC_OP_UI_CMD_VOLUME_DOWN :: u8(0x42)
@(private = "file")
CEC_OP_UI_CMD_MUTE :: u8(0x43)

@(private = "file")
CEC_MAX_EVDEV :: 16
@(private = "file")
CEC_HOLD_INITIAL_DELAY :: 280 * time.Millisecond
@(private = "file")
CEC_HOLD_REPEAT_INTERVAL :: 150 * time.Millisecond
@(private = "file")
CEC_POWER_DEBOUNCE :: 1500 * time.Millisecond
@(private = "file")
CEC_WAKE_REASSERT_COUNT :: 8
@(private = "file")
CEC_WAKE_REASSERT_INTERVAL :: 1500 * time.Millisecond
@(private = "file")
CEC_RECLAIM_DELAY :: 1500 * time.Millisecond
@(private = "file")
CEC_RESYNC_DEBOUNCE :: 1500 * time.Millisecond
@(private = "file")
CEC_WAKE_RESYNC_DELAY :: 3500 * time.Millisecond
@(private = "file")
CEC_RESYNC_OFF_HOLD :: 300 * time.Millisecond
@(private = "file")
CEC_RESYNC_COOLDOWN :: 5 * time.Second
@(private = "file")
CEC_STANDBY_APP_WAIT :: 1500 * time.Millisecond

@(private = "file")
Input_Event :: struct {
	tv_sec:  c.long,
	tv_usec: c.long,
	type:    u16,
	code:    u16,
	value:   i32,
}

CEC_Msg :: struct {
	tx_ts:            u64,
	rx_ts:            u64,
	len:              u32,
	timeout:          u32,
	sequence:         u32,
	flags:            u32,
	msg:              [16]u8,
	reply:            u8,
	rx_status:        u8,
	tx_status:        u8,
	tx_arb_lost_cnt:  u8,
	tx_nack_cnt:      u8,
	tx_low_drive_cnt: u8,
	tx_error_cnt:     u8,
	_pad:             u8,
}
#assert(size_of(CEC_Msg) == 56)
#assert(offset_of(CEC_Msg, msg) == 32)
#assert(offset_of(CEC_Msg, tx_status) == 50)

CEC_Log_Addrs :: struct {
	log_addr:            [4]u8,
	log_addr_mask:       u16,
	cec_version:         u8,
	num_log_addrs:       u8,
	vendor_id:           u32,
	flags:               u32,
	osd_name:            [15]u8,
	primary_device_type: [4]u8,
	log_addr_type:       [4]u8,
	all_device_types:    [4]u8,
	features:            [4][12]u8,
}
#assert(size_of(CEC_Log_Addrs) == 92)
#assert(offset_of(CEC_Log_Addrs, osd_name) == 16)
#assert(offset_of(CEC_Log_Addrs, features) == 43)

CEC_Event_State_Change :: struct {
	phys_addr:      u16,
	log_addr_mask:  u16,
	have_conn_info: u16,
}

CEC_Event :: struct {
	ts:    u64,
	event: u32,
	flags: u32,
	data:  struct #raw_union {
		state_change: CEC_Event_State_Change,
		lost_msgs:    u32,
		raw:          [16]u32,
	},
}
#assert(size_of(CEC_Event) == 80)
#assert(offset_of(CEC_Event, data) == 16)

CEC_RX_Action :: enum {
	None,
	Standby,
	Wake,
	Report_Power_Status,
	Report_Active_Source,
}

CEC_State_Action :: enum {
	None,
	PA_No_LA,
	PA_Ready,
}

@(private = "file")
Resync_State :: struct {
	pending: bool,
	has_ran: bool,
	at:      time.Tick,
	last:    time.Tick,
}

@(private = "file")
resync_schedule :: proc(rs: ^Resync_State, delay: time.Duration) {
	now := time.tick_now()
	if rs.has_ran && time.tick_diff(rs.last, now) < CEC_RESYNC_COOLDOWN {
		return
	}
	rs.pending = true
	rs.at = time.tick_add(now, delay)
}

@(private = "file")
Display_State :: struct {
	output_buf: [64]u8,
	output_len: int,
	scale_buf:  [16]u8,
	scale_len:  int,
}

@(private = "file")
Evdev_Slot :: struct {
	index: int,
	fd:    posix.FD,
}

@(private = "file")
cec_stopping: bool

cec_phys_addr_valid :: proc(pa: u16) -> bool {
	return pa != 0 && pa != CEC_PHYS_ADDR_INVALID
}

cec_classify_msg :: proc(msg: []u8, own_pa: u16) -> CEC_RX_Action {
	if len(msg) < 2 {
		return .None
	}
	src := (msg[0] >> 4) & 0xf
	opcode := msg[1]
	switch opcode {
	case CEC_MSG_STANDBY:
		return .Standby
	case CEC_MSG_GIVE_DEVICE_POWER_STATUS:
		return .Report_Power_Status
	case CEC_MSG_REQUEST_ACTIVE_SOURCE:
		return .Report_Active_Source
	case CEC_MSG_REPORT_POWER_STATUS:
		if src == CEC_LOG_ADDR_TV && len(msg) >= 3 && msg[2] == CEC_OP_POWER_STATUS_ON {
			return .Wake
		}
	case CEC_MSG_SET_STREAM_PATH:
		if len(msg) >= 4 {
			target_pa := (u16(msg[2]) << 8) | u16(msg[3])
			if !cec_phys_addr_valid(own_pa) || target_pa == own_pa {
				return .Wake
			}
		}
	case CEC_MSG_ROUTING_CHANGE:
		if len(msg) >= 6 {
			new_pa := (u16(msg[4]) << 8) | u16(msg[5])
			if !cec_phys_addr_valid(own_pa) || new_pa == own_pa {
				return .Wake
			}
		}
	}
	return .None
}

cec_classify_state_change :: proc(sc: CEC_Event_State_Change) -> CEC_State_Action {
	if !cec_phys_addr_valid(sc.phys_addr) {
		return .None
	}
	if sc.log_addr_mask == 0 {
		return .PA_No_LA
	}
	return .PA_Ready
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
		if line[0] != ' ' && line[0] != '\t' {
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
deadline_ms :: proc(now, target: time.Tick) -> c.int {
	rem := time.duration_milliseconds(time.tick_diff(now, target))
	return rem > 0 ? c.int(rem) : 0
}

@(private = "file")
min_timeout :: proc(cur: c.int, candidate: c.int) -> c.int {
	return cur < 0 || candidate < cur ? candidate : cur
}

@(private = "file")
cec_volume_ui_cmd :: proc(code: u16) -> (u8, bool) {
	switch code {
	case KEY_VOLUMEUP:
		return CEC_OP_UI_CMD_VOLUME_UP, true
	case KEY_VOLUMEDOWN:
		return CEC_OP_UI_CMD_VOLUME_DOWN, true
	case KEY_MUTE:
		return CEC_OP_UI_CMD_MUTE, true
	}
	return 0, false
}

@(private = "file")
run_quiet :: proc(cmd: []string) -> bool {
	if p, err := start_process({command = cmd}); err == nil {
		state, werr := os.process_wait(p)
		return werr == nil && state.exit_code == 0
	}
	return false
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
display_resync_power :: proc(disp: ^Display_State) {
	// Force a DRM OFF->ON cycle via zwlr_output_power_v1 so dw-hdmi re-writes
	// HDMI 2.0 SCDC scrambling + 1/40 clock ratio after an AVR/TV HPD bounce.
	// labwc treats MODE_ON on an already-enabled output as a no-op.
	if wl_output_power_set(false) == .Ok {
		time.sleep(CEC_RESYNC_OFF_HOLD)
	}
	display_set_power(disp, true)
	fmt.eprintln("cec: display resynced via wl_output_power")
}

@(private = "file")
display_set_power :: proc(disp: ^Display_State, on: bool) {
	res := wl_output_power_set(on)
	if res == .Ok {
		fmt.eprintln("cec: display power", on ? "on" : "off", "via wl_output_power")
		return
	}
	if !on && res != .Unsupported {
		fmt.eprintln("cec: display power off skipped fallback:", res)
		return
	}
	if on {
		if disp.output_len == 0 {
			display_refresh(disp)
		}
		if disp.output_len == 0 {
			return
		}
		out := string(disp.output_buf[:disp.output_len])
		ok := false
		if disp.scale_len > 0 {
			scale := string(disp.scale_buf[:disp.scale_len])
			ok = run_quiet({"wlr-randr", "--output", out, "--on", "--scale", scale})
		} else {
			ok = run_quiet({"wlr-randr", "--output", out, "--on"})
		}
		fmt.eprintln("cec: display power on via wlr-randr fallback:", res, "ok=", ok)
	} else {
		display_refresh(disp)
		if disp.output_len == 0 {
			return
		}
		out := string(disp.output_buf[:disp.output_len])
		ok := run_quiet({"wlr-randr", "--output", out, "--off"})
		fmt.eprintln("cec: display power off via wlr-randr fallback:", res, "ok=", ok)
	}
}

@(private = "file")
cec_osd_name :: proc(buf: []u8) -> string {
	env := os.get_env("SLATE_CEC_OSD_NAME", context.temp_allocator)
	name := len(env) > 0 ? env : "slate"
	n := copy(buf, name)
	return string(buf[:n])
}

@(private = "file")
cec_open_rx :: proc() -> posix.FD {
	fd := posix.open(CEC_DEV_PATH, {.RDWR, .NONBLOCK, .CLOEXEC})
	if fd < 0 {
		return -1
	}
	mode := CEC_MODE_INITIATOR | CEC_MODE_FOLLOWER
	_ = linux.ioctl(linux.Fd(fd), CEC_S_MODE, uintptr(&mode))
	return fd
}

@(private = "file")
cec_open_tx :: proc() -> posix.FD {
	return posix.open(CEC_DEV_PATH, {.RDWR, .CLOEXEC})
}

@(private = "file")
cec_live_phys_addr :: proc(fd: posix.FD) -> (u16, bool) {
	if fd < 0 {
		return CEC_PHYS_ADDR_INVALID, false
	}
	pa: u16 = CEC_PHYS_ADDR_INVALID
	if linux.ioctl(linux.Fd(fd), CEC_ADAP_G_PHYS_ADDR, uintptr(&pa)) == 0 &&
	   cec_phys_addr_valid(pa) {
		return pa, true
	}
	return CEC_PHYS_ADDR_INVALID, false
}

@(private = "file")
cec_get_phys_addr :: proc(fd: posix.FD, cached: ^u16) -> (u16, bool) {
	if pa, ok := cec_live_phys_addr(fd); ok {
		cached^ = pa
		return pa, true
	}
	return cached^, cec_phys_addr_valid(cached^)
}

@(private = "file")
cec_get_log_addrs :: proc(fd: posix.FD) -> (mask: u16, own_la: u8, ok: bool) {
	if fd < 0 {
		return 0, CEC_LOG_ADDR_INVALID, false
	}
	las: CEC_Log_Addrs
	if linux.ioctl(linux.Fd(fd), CEC_ADAP_G_LOG_ADDRS, uintptr(&las)) != 0 {
		return 0, CEC_LOG_ADDR_INVALID, false
	}
	la := las.num_log_addrs > 0 ? las.log_addr[0] : CEC_LOG_ADDR_INVALID
	return las.log_addr_mask, la, true
}

@(private = "file")
cec_claim_la :: proc(fd: posix.FD, osd_name: string, own_la: ^u8) -> bool {
	if fd < 0 {
		return false
	}
	clear_las: CEC_Log_Addrs
	_ = linux.ioctl(linux.Fd(fd), CEC_ADAP_S_LOG_ADDRS, uintptr(&clear_las))

	las: CEC_Log_Addrs
	las.cec_version = CEC_OP_CEC_VERSION_1_4
	las.num_log_addrs = 1
	las.vendor_id = CEC_VENDOR_ID_NONE
	copy(las.osd_name[:len(las.osd_name) - 1], osd_name)
	las.primary_device_type[0] = CEC_OP_PRIM_DEVTYPE_PLAYBACK
	las.log_addr_type[0] = CEC_LOG_ADDR_TYPE_PLAYBACK
	las.all_device_types[0] = CEC_OP_ALL_DEVTYPE_PLAYBACK
	if linux.ioctl(linux.Fd(fd), CEC_ADAP_S_LOG_ADDRS, uintptr(&las)) != 0 {
		return false
	}
	if las.log_addr_mask != 0 && las.num_log_addrs > 0 {
		own_la^ = las.log_addr[0]
		return true
	}
	return false
}

@(private = "file")
cec_ensure_la :: proc(fd: posix.FD, cached_pa: ^u16, osd_name: string, own_la: ^u8) {
	pa, has_pa := cec_live_phys_addr(fd)
	if !has_pa {
		own_la^ = CEC_LOG_ADDR_INVALID
		return
	}
	cached_pa^ = pa
	if mask, la, ok := cec_get_log_addrs(fd); ok {
		if mask == 0 {
			if !cec_claim_la(fd, osd_name, own_la) {
				own_la^ = CEC_LOG_ADDR_INVALID
			}
			fmt.eprintln("cec: claim la=", own_la^, "pa=", pa)
		} else if la != CEC_LOG_ADDR_INVALID {
			own_la^ = la
		}
	}
}

@(private = "file")
cec_tx :: proc(fd: posix.FD, own_la: u8, dst: u8, payload: ..u8) -> bool {
	if fd < 0 || len(payload) == 0 || len(payload) + 1 > 16 {
		return false
	}
	src := own_la != CEC_LOG_ADDR_INVALID ? own_la : CEC_LOG_ADDR_UNREGISTERED
	m: CEC_Msg
	m.msg[0] = ((src & 0xf) << 4) | (dst & 0xf)
	for b, i in payload {
		m.msg[1 + i] = b
	}
	m.len = u32(1 + len(payload))
	if linux.ioctl(linux.Fd(fd), CEC_TRANSMIT, uintptr(&m)) != 0 {
		return false
	}
	return (m.tx_status & CEC_TX_STATUS_OK) != 0
}

@(private = "file")
cec_query_u8 :: proc(
	fd: posix.FD,
	own_la: u8,
	dst: u8,
	opcode: u8,
	reply_opcode: u8,
) -> (
	val: u8,
	ok: bool,
) {
	if fd < 0 {
		return 0, false
	}
	src := own_la != CEC_LOG_ADDR_INVALID ? own_la : CEC_LOG_ADDR_UNREGISTERED
	m: CEC_Msg
	m.len = 2
	m.timeout = 1000
	m.msg[0] = ((src & 0xf) << 4) | (dst & 0xf)
	m.msg[1] = opcode
	m.reply = reply_opcode
	if linux.ioctl(linux.Fd(fd), CEC_TRANSMIT, uintptr(&m)) != 0 {
		return 0, false
	}
	if (m.rx_status & CEC_RX_STATUS_OK) == 0 || m.len < 3 {
		return 0, false
	}
	return m.msg[2], true
}

@(private = "file")
cec_tv_is_on :: proc(fd: posix.FD, own_la: u8) -> (on: bool, known: bool) {
	state, ok := cec_query_u8(
		fd,
		own_la,
		CEC_LOG_ADDR_TV,
		CEC_MSG_GIVE_DEVICE_POWER_STATUS,
		CEC_MSG_REPORT_POWER_STATUS,
	)
	return state == CEC_OP_POWER_STATUS_ON || state == CEC_OP_POWER_STATUS_TO_ON, ok
}

@(private = "file")
cec_avr_audio_active :: proc(fd: posix.FD, own_la: u8) -> (active: bool, known: bool) {
	if own_la == CEC_LOG_ADDR_INVALID {
		return false, false
	}
	state, ok := cec_query_u8(
		fd,
		own_la,
		CEC_LOG_ADDR_AUDIOSYSTEM,
		CEC_MSG_GIVE_SYSTEM_AUDIO_MODE_STATUS,
		CEC_MSG_SYSTEM_AUDIO_MODE_STATUS,
	)
	return state == CEC_OP_AUD_MODE_ON, ok
}

@(private = "file")
cec_send_volume_press :: proc(fd: posix.FD, own_la: u8, ui_cmd: u8) -> u8 {
	if cec_tx(fd, own_la, CEC_LOG_ADDR_AUDIOSYSTEM, CEC_MSG_USER_CONTROL_PRESSED, ui_cmd) {
		return CEC_LOG_ADDR_AUDIOSYSTEM
	}
	_ = cec_tx(fd, own_la, CEC_LOG_ADDR_TV, CEC_MSG_USER_CONTROL_PRESSED, ui_cmd)
	return CEC_LOG_ADDR_TV
}

@(private = "file")
cec_tx_pa :: proc(fd: posix.FD, own_la: u8, dst: u8, opcode: u8, pa: u16) -> bool {
	if own_la == CEC_LOG_ADDR_INVALID || !cec_phys_addr_valid(pa) {
		return false
	}
	return cec_tx(fd, own_la, dst, opcode, u8(pa >> 8), u8(pa))
}

@(private = "file")
cec_send_source :: proc(
	fd: posix.FD,
	own_la: u8,
	pa: u16,
	ensure_avr: bool,
	avr_confirmed: ^bool,
) {
	if !cec_tx_pa(fd, own_la, CEC_LOG_ADDR_BROADCAST, CEC_MSG_ACTIVE_SOURCE, pa) {
		return
	}
	if ensure_avr && !avr_confirmed^ {
		if cec_tx_pa(fd, own_la, CEC_LOG_ADDR_AUDIOSYSTEM, CEC_MSG_SYSTEM_AUDIO_MODE_REQUEST, pa) {
			if active, known := cec_avr_audio_active(fd, own_la); known && active {
				avr_confirmed^ = true
				fmt.eprintln("cec: avr system audio active pa=", pa)
			}
		}
	}
}

@(private = "file")
cec_assert_source :: proc(
	fd: posix.FD,
	cached_pa: ^u16,
	osd_name: string,
	own_la: ^u8,
	ensure_avr: bool,
	avr_confirmed: ^bool,
) {
	cec_ensure_la(fd, cached_pa, osd_name, own_la)
	if own_la^ == CEC_LOG_ADDR_INVALID || !cec_phys_addr_valid(cached_pa^) {
		return
	}
	cec_send_source(fd, own_la^, cached_pa^, ensure_avr, avr_confirmed)
}

@(private = "file")
any_app_running :: proc() -> bool {
	for app in APPS {
		if run_quiet({"pgrep", "-x", app.cmd}) {
			return true
		}
	}
	return false
}

@(private = "file")
pkill_apps :: proc(sig: string) -> bool {
	killed := false
	for app in APPS {
		if run_quiet({"pkill", sig, "-x", app.cmd}) {
			killed = true
		}
	}
	return killed
}

@(private = "file")
wait_apps_exit :: proc(limit: time.Duration) -> bool {
	deadline := time.tick_add(time.tick_now(), limit)
	for time.tick_diff(time.tick_now(), deadline) > 0 {
		if !any_app_running() {
			return true
		}
		time.sleep(50 * time.Millisecond)
	}
	return !any_app_running()
}

@(private = "file")
cec_enter_standby :: proc(fd: posix.FD, own_la: u8, disp: ^Display_State, send_cec: bool) {
	killed_any := pkill_apps("-TERM")
	// Let KMS apps (leantube/xenon) release DRM master on VT7 before switching to VT1.
	if killed_any && !wait_apps_exit(CEC_STANDBY_APP_WAIT) {
		_ = pkill_apps("-KILL")
		_ = wait_apps_exit(500 * time.Millisecond)
	}
	_ = run_quiet({"sudo", "-n", "/usr/bin/chvt", "1"})
	if killed_any {
		// Give logind + labwc time to reclaim DRM master on VT1 before toggling output power.
		time.sleep(300 * time.Millisecond)
	}
	if send_cec {
		_ = cec_tx(fd, own_la, CEC_LOG_ADDR_TV, CEC_MSG_STANDBY)
	}
	display_set_power(disp, false)
}

@(private = "file")
cec_wake_tv :: proc(
	fd: posix.FD,
	cached_pa: ^u16,
	disp: ^Display_State,
	osd_name: string,
	own_la: ^u8,
	avr_confirmed: ^bool,
) {
	cec_ensure_la(fd, cached_pa, osd_name, own_la)
	_ = cec_tx(fd, own_la^, CEC_LOG_ADDR_TV, CEC_MSG_IMAGE_VIEW_ON)
	if own_la^ != CEC_LOG_ADDR_INVALID && cec_phys_addr_valid(cached_pa^) {
		cec_send_source(fd, own_la^, cached_pa^, ensure_avr = true, avr_confirmed = avr_confirmed)
	}
	display_set_power(disp, true)
}

@(private = "file")
evdev_sync :: proc(slots: ^[CEC_MAX_EVDEV]Evdev_Slot, count: ^int) {
	for i in 0 ..< CEC_MAX_EVDEV {
		already_open := false
		for j in 0 ..< count^ {
			if slots[j].index == i {
				already_open = true
				break
			}
		}
		if already_open || count^ >= CEC_MAX_EVDEV {
			continue
		}
		path := fmt.ctprintf("/dev/input/event%d", i)
		fd := posix.open(path, {.NONBLOCK, .CLOEXEC})
		if fd < 0 {
			continue
		}
		slots[count^] = {
			index = i,
			fd    = fd,
		}
		count^ += 1
	}
}

@(private = "file")
evdev_close_slot :: proc(slots: ^[CEC_MAX_EVDEV]Evdev_Slot, count: ^int, idx: int) {
	posix.close(slots[idx].fd)
	count^ -= 1
	if idx < count^ {
		slots[idx] = slots[count^]
	}
}

@(private = "file")
inotify_open_input :: proc() -> posix.FD {
	fd, err := linux.inotify_init1({.NONBLOCK, .CLOEXEC})
	if err != .NONE {
		return -1
	}
	if _, werr := linux.inotify_add_watch(fd, "/dev/input", {.CREATE, .ATTRIB}); werr != .NONE {
		posix.close(posix.FD(fd))
		return -1
	}
	return posix.FD(fd)
}

@(private = "file")
cec_loop :: proc() {
	cec_rx := cec_open_rx()
	defer if cec_rx >= 0 {posix.close(cec_rx)}

	cec_fd := cec_open_tx()
	defer if cec_fd >= 0 {posix.close(cec_fd)}

	inotify_fd := inotify_open_input()
	defer if inotify_fd >= 0 {posix.close(inotify_fd)}

	slots: [CEC_MAX_EVDEV]Evdev_Slot
	evdev_count := 0
	evdev_sync(&slots, &evdev_count)
	defer for i in 0 ..< evdev_count {posix.close(slots[i].fd)}

	osd_buf: [16]u8
	osd_name := cec_osd_name(osd_buf[:])

	held_code: u16 = 0
	vol_target := CEC_LOG_ADDR_AUDIOSYSTEM
	next_repeat: time.Tick
	last_power: time.Tick

	cached_pa: u16 = CEC_PHYS_ADDR_INVALID
	_, _ = cec_get_phys_addr(cec_fd, &cached_pa)
	own_la := CEC_LOG_ADDR_INVALID
	la_mask, la, got_la := cec_get_log_addrs(cec_fd)
	if got_la && la_mask != 0 {
		own_la = la
	}

	disp: Display_State
	display_refresh(&disp)

	in_standby := false
	avr_confirmed := false
	wake_left := 0
	next_wake: time.Tick
	reclaim_pending := false
	reclaim_at: time.Tick
	resync: Resync_State

	// Claim logical address and wake TV on fresh boot (when no LA is claimed yet).
	if got_la && la_mask == 0 {
		cec_wake_tv(cec_fd, &cached_pa, &disp, osd_name, &own_la, &avr_confirmed)
		wake_left = CEC_WAKE_REASSERT_COUNT
		next_wake = time.tick_add(time.tick_now(), CEC_WAKE_REASSERT_INTERVAL)
		resync_schedule(&resync, CEC_WAKE_RESYNC_DELAY)
	}

	// Drain initial state-change event queued by kernel on open (O_NONBLOCK).
	if cec_rx >= 0 {
		ev: CEC_Event
		for linux.ioctl(linux.Fd(cec_rx), CEC_DQEVENT, uintptr(&ev)) == 0 {}
	}

	pfds: [CEC_MAX_EVDEV + 2]posix.pollfd

	for !sync.atomic_load(&cec_stopping) {
		free_all(context.temp_allocator)
		now := time.tick_now()
		timeout: c.int = -1
		if held_code != 0 {
			timeout = min_timeout(timeout, deadline_ms(now, next_repeat))
		}
		if wake_left > 0 {
			timeout = min_timeout(timeout, deadline_ms(now, next_wake))
		}
		if reclaim_pending {
			timeout = min_timeout(timeout, deadline_ms(now, reclaim_at))
		}
		if resync.pending {
			timeout = min_timeout(timeout, deadline_ms(now, resync.at))
		}

		total := 0
		for i in 0 ..< evdev_count {
			pfds[total] = {
				fd     = slots[i].fd,
				events = {.IN},
			}
			total += 1
		}
		cec_idx := -1
		if cec_rx >= 0 {
			cec_idx = total
			pfds[total] = {
				fd     = cec_rx,
				events = {.IN, .PRI},
			}
			total += 1
		}
		inotify_idx := -1
		if inotify_fd >= 0 {
			inotify_idx = total
			pfds[total] = {
				fd     = inotify_fd,
				events = {.IN},
			}
			total += 1
		}

		if total == 0 {
			time.sleep(250 * time.Millisecond)
			continue
		}

		_ = posix.poll(raw_data(pfds[:]), posix.nfds_t(total), timeout)

		// Handle evdev key events (iterate backwards so closed slots can swap-remove cleanly)
		for i := evdev_count - 1; i >= 0; i -= 1 {
			rev := pfds[i].revents
			if (.ERR in rev) || (.HUP in rev) || (.NVAL in rev) {
				evdev_close_slot(&slots, &evdev_count, i)
				continue
			}
			if !(.IN in rev) {
				continue
			}
			ev: Input_Event
			for {
				n := posix.read(slots[i].fd, ([^]u8)(&ev), size_of(ev))
				if n != size_of(ev) {
					if n < 0 && posix.errno() == .ENODEV {
						evdev_close_slot(&slots, &evdev_count, i)
					}
					break
				}
				if ev.type != EV_KEY {
					continue
				}
				if ev.code == KEY_POWER || ev.code == KEY_SLEEP || ev.code == KEY_WAKEUP {
					if ev.value == 1 {
						press_now := time.tick_now()
						if time.tick_diff(last_power, press_now) < CEC_POWER_DEBOUNCE {
							continue
						}
						last_power = press_now
						want_wake := ev.code == KEY_WAKEUP
						if ev.code == KEY_POWER {
							if tv_on, known := cec_tv_is_on(cec_fd, own_la); known {
								want_wake = !tv_on
							} else {
								mask, _, ok := cec_get_log_addrs(cec_fd)
								want_wake =
									in_standby ||
									own_la == CEC_LOG_ADDR_INVALID ||
									(ok && mask == 0)
							}
						}
						if want_wake {
							fmt.eprintln(
								"cec: power key wake code=",
								ev.code,
								"la=",
								own_la,
								"pa=",
								cached_pa,
							)
							in_standby = false
							avr_confirmed = false
							cec_wake_tv(
								cec_fd,
								&cached_pa,
								&disp,
								osd_name,
								&own_la,
								&avr_confirmed,
							)
							resync.has_ran = false
							wake_left = CEC_WAKE_REASSERT_COUNT
							next_wake = time.tick_add(time.tick_now(), CEC_WAKE_REASSERT_INTERVAL)
							resync_schedule(&resync, CEC_WAKE_RESYNC_DELAY)
						} else {
							fmt.eprintln("cec: power key standby code=", ev.code, "la=", own_la)
							in_standby = true
							avr_confirmed = false
							wake_left = 0
							reclaim_pending = false
							resync.pending = false
							cec_enter_standby(cec_fd, own_la, &disp, send_cec = true)
						}
					}
					continue
				}
				ui_cmd, is_vol := cec_volume_ui_cmd(ev.code)
				if !is_vol {
					continue
				}
				if ev.value == 1 {
					if ev.code == KEY_MUTE {
						target := cec_send_volume_press(cec_fd, own_la, ui_cmd)
						_ = cec_tx(cec_fd, own_la, target, CEC_MSG_USER_CONTROL_RELEASED)
					} else {
						vol_target = cec_send_volume_press(cec_fd, own_la, ui_cmd)
						held_code = ev.code
						next_repeat = time.tick_add(time.tick_now(), CEC_HOLD_INITIAL_DELAY)
					}
				} else if ev.value == 0 && ev.code == held_code {
					held_code = 0
					_ = cec_tx(cec_fd, own_la, vol_target, CEC_MSG_USER_CONTROL_RELEASED)
				}
			}
		}

		// Handle hotplugged input devices
		if inotify_idx >= 0 && (.IN in pfds[inotify_idx].revents) {
			buf: [512]u8
			for posix.read(inotify_fd, raw_data(buf[:]), len(buf)) > 0 {}
			evdev_sync(&slots, &evdev_count)
		}

		// Handle direct /dev/cec0 events and incoming CEC messages (non-blocking)
		if cec_idx >= 0 {
			rev := pfds[cec_idx].revents
			if .PRI in rev {
				ev: CEC_Event
				for linux.ioctl(linux.Fd(cec_rx), CEC_DQEVENT, uintptr(&ev)) == 0 {
					if ev.event != CEC_EVENT_STATE_CHANGE {
						continue
					}
					sc := ev.data.state_change
					if sc.log_addr_mask == 0 {
						own_la = CEC_LOG_ADDR_INVALID
					}
					if cec_phys_addr_valid(sc.phys_addr) {
						cached_pa = sc.phys_addr
					}
					switch cec_classify_state_change(sc) {
					case .None:
					case .PA_No_LA:
						reclaim_pending = true
						reclaim_at = time.tick_add(time.tick_now(), CEC_RECLAIM_DELAY)
					case .PA_Ready:
						if _, la, ok := cec_get_log_addrs(cec_fd);
						   ok && la != CEC_LOG_ADDR_INVALID {
							own_la = la
						}
						if in_standby {
							if tv_on, known := cec_tv_is_on(cec_fd, own_la); known && tv_on {
								in_standby = false
							}
						}
						if !in_standby {
							display_set_power(&disp, true)
							resync_schedule(&resync, CEC_RESYNC_DEBOUNCE)
							cec_assert_source(
								cec_fd,
								&cached_pa,
								osd_name,
								&own_la,
								ensure_avr = wake_left > 0,
								avr_confirmed = &avr_confirmed,
							)
						}
					}
				}
			}
			if .IN in rev {
				m: CEC_Msg
				for linux.ioctl(linux.Fd(cec_rx), CEC_RECEIVE, uintptr(&m)) == 0 {
					if m.len >= 2 {
						src := (m.msg[0] >> 4) & 0xf
						switch cec_classify_msg(m.msg[:m.len], cached_pa) {
						case .None:
						case .Standby:
							if !in_standby {
								fmt.eprintln("cec: rx standby from=", src)
								in_standby = true
								avr_confirmed = false
								wake_left = 0
								reclaim_pending = false
								resync.pending = false
								cec_enter_standby(cec_fd, own_la, &disp, send_cec = false)
							}
						case .Wake:
							was_standby := in_standby
							in_standby = false
							display_set_power(&disp, true)
							if was_standby ||
							   wake_left > 0 ||
							   m.msg[1] == CEC_MSG_SET_STREAM_PATH {
								resync_schedule(&resync, CEC_RESYNC_DEBOUNCE)
								cec_assert_source(
									cec_fd,
									&cached_pa,
									osd_name,
									&own_la,
									ensure_avr = wake_left > 0,
									avr_confirmed = &avr_confirmed,
								)
							}
						case .Report_Power_Status:
							status :=
								in_standby ? CEC_OP_POWER_STATUS_STANDBY : CEC_OP_POWER_STATUS_ON
							_ = cec_tx(cec_fd, own_la, src, CEC_MSG_REPORT_POWER_STATUS, status)
						case .Report_Active_Source:
							if !in_standby {
								if pa, ok := cec_get_phys_addr(cec_fd, &cached_pa); ok {
									_ = cec_tx_pa(
										cec_fd,
										own_la,
										CEC_LOG_ADDR_BROADCAST,
										CEC_MSG_ACTIVE_SOURCE,
										pa,
									)
								}
							}
						}
					}
					m = {}
				}
			}
		}

		now = time.tick_now()

		// Re-send held volume command while button is kept pressed
		if held_code != 0 && time.tick_diff(now, next_repeat) <= 0 {
			if ui_cmd, ok := cec_volume_ui_cmd(held_code); ok {
				_ = cec_tx(cec_fd, own_la, vol_target, CEC_MSG_USER_CONTROL_PRESSED, ui_cmd)
				next_repeat = time.tick_add(time.tick_now(), CEC_HOLD_REPEAT_INTERVAL)
			}
		}

		if reclaim_pending && time.tick_diff(now, reclaim_at) <= 0 {
			reclaim_pending = false
			cec_ensure_la(cec_fd, &cached_pa, osd_name, &own_la)
			if !in_standby {
				display_set_power(&disp, true)
				resync_schedule(&resync, CEC_RESYNC_DEBOUNCE)
				cec_assert_source(
					cec_fd,
					&cached_pa,
					osd_name,
					&own_la,
					ensure_avr = wake_left > 0,
					avr_confirmed = &avr_confirmed,
				)
			}
		}

		if resync.pending && time.tick_diff(now, resync.at) <= 0 {
			resync.pending = false
			if !in_standby && !any_app_running() {
				display_resync_power(&disp)
				resync.has_ran = true
				resync.last = time.tick_now()
			}
		}

		if wake_left > 0 {
			if in_standby {
				wake_left = 0
			} else if time.tick_diff(now, next_wake) <= 0 {
				cec_assert_source(
					cec_fd,
					&cached_pa,
					osd_name,
					&own_la,
					ensure_avr = true,
					avr_confirmed = &avr_confirmed,
				)
				wake_left -= 1
				next_wake = time.tick_add(time.tick_now(), CEC_WAKE_REASSERT_INTERVAL)
			}
		}
	}
}

cec_start :: proc() {
	if !os.exists(CEC_DEV_PATH) {return}
	sync.atomic_store(&cec_stopping, false)
	_ = thread.create_and_start(cec_loop, self_cleanup = true)
}

cec_stop :: proc() {
	sync.atomic_store(&cec_stopping, true)
}
