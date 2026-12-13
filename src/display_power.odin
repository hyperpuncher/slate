package slate

import "core:c"
import "core:encoding/endian"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sys/posix"

WL_Power_Result :: enum {
	Ok,
	Unsupported,
	No_Outputs,
	Failed,
}

@(private = "file")
WL_DISPLAY_ID :: u32(1)
@(private = "file")
WL_REGISTRY_ID :: u32(2)
@(private = "file")
WL_SYNC_INIT_ID :: u32(3)
@(private = "file")
WL_POWER_MGR_ID :: u32(4)

@(private = "file")
WL_DISPLAY_OP_SYNC :: u16(0)
@(private = "file")
WL_DISPLAY_OP_GET_REGISTRY :: u16(1)
@(private = "file")
WL_DISPLAY_EV_ERROR :: u16(0)

@(private = "file")
WL_REGISTRY_OP_BIND :: u16(0)
@(private = "file")
WL_REGISTRY_EV_GLOBAL :: u16(0)

@(private = "file")
WL_CALLBACK_EV_DONE :: u16(0)

@(private = "file")
ZWLR_POWER_MGR_OP_GET_OUTPUT_POWER :: u16(0)
@(private = "file")
ZWLR_POWER_MGR_OP_DESTROY :: u16(1)

@(private = "file")
ZWLR_POWER_OP_SET_MODE :: u16(0)
@(private = "file")
ZWLR_POWER_OP_DESTROY :: u16(1)
@(private = "file")
ZWLR_POWER_EV_FAILED :: u16(1)

@(private = "file")
ZWLR_POWER_MODE_OFF :: u32(0)
@(private = "file")
ZWLR_POWER_MODE_ON :: u32(1)

@(private = "file")
WL_POLL_TIMEOUT_MS :: 2000

@(private = "file")
WL_Buf :: struct {
	data: [2048]u8,
	len:  int,
}

@(private = "file")
wl_put_u32 :: proc(b: ^WL_Buf, v: u32) -> bool {
	if b.len + 4 > len(b.data) {
		return false
	}
	endian.put_u32(b.data[b.len:b.len + 4], .Little, v)
	b.len += 4
	return true
}

@(private = "file")
wl_put_header :: proc(b: ^WL_Buf, obj: u32, opcode: u16, size_bytes: int) -> bool {
	if size_bytes < 8 || (size_bytes & 3) != 0 || size_bytes > 0xffff {
		return false
	}
	return wl_put_u32(b, obj) && wl_put_u32(b, (u32(size_bytes) << 16) | u32(opcode))
}

wl_encode_bind :: proc(
	buf: []u8,
	reg_id: u32,
	name: u32,
	iface: string,
	version: u32,
	new_id: u32,
) -> int {
	str_len := len(iface) + 1
	padded := (str_len + 3) & ~int(3)
	total := 8 + 4 + 4 + padded + 4 + 4
	if total > len(buf) {
		return 0
	}
	off := 0
	endian.put_u32(buf[off:off + 4], .Little, reg_id)
	off += 4
	endian.put_u32(buf[off:off + 4], .Little, (u32(total) << 16) | u32(WL_REGISTRY_OP_BIND))
	off += 4
	endian.put_u32(buf[off:off + 4], .Little, name)
	off += 4
	endian.put_u32(buf[off:off + 4], .Little, u32(str_len))
	off += 4
	copy(buf[off:off + len(iface)], iface)
	for j in len(iface) ..< padded {
		buf[off + j] = 0
	}
	off += padded
	endian.put_u32(buf[off:off + 4], .Little, version)
	off += 4
	endian.put_u32(buf[off:off + 4], .Little, new_id)
	off += 4
	return off
}

wl_parse_registry_global :: proc(
	payload: []u8,
) -> (
	name: u32,
	iface: string,
	version: u32,
	ok: bool,
) {
	if len(payload) < 12 {
		return 0, "", 0, false
	}
	name, _ = endian.get_u32(payload[0:4], .Little)
	str_len, _ := endian.get_u32(payload[4:8], .Little)
	if str_len == 0 {
		return 0, "", 0, false
	}
	padded := int((str_len + 3) & ~u32(3))
	if 8 + padded + 4 > len(payload) {
		return 0, "", 0, false
	}
	iface_bytes := payload[8:8 + int(str_len) - 1]
	version, _ = endian.get_u32(payload[8 + padded:8 + padded + 4], .Little)
	return name, string(iface_bytes), version, true
}

@(private = "file")
wl_write_all :: proc(fd: posix.FD, data: []u8) -> bool {
	sent := 0
	for sent < len(data) {
		pfd := posix.pollfd {
			fd     = fd,
			events = {.OUT},
		}
		if posix.poll(&pfd, 1, WL_POLL_TIMEOUT_MS) <= 0 {
			return false
		}
		rem := len(data) - sent
		n := posix.write(fd, raw_data(data[sent:]), uint(rem))
		if n <= 0 {
			if n < 0 && posix.errno() == .EINTR {
				continue
			}
			return false
		}
		sent += int(n)
	}
	return true
}

@(private = "file")
wl_connect :: proc() -> posix.FD {
	disp := os.get_env("WAYLAND_DISPLAY", context.temp_allocator)
	if len(disp) == 0 {
		disp = "wayland-0"
	}
	path: string
	if strings.has_prefix(disp, "/") {
		path = disp
	} else {
		runtime_dir := os.get_env("XDG_RUNTIME_DIR", context.temp_allocator)
		if len(runtime_dir) == 0 {
			return -1
		}
		path = strings.concatenate({runtime_dir, "/", disp}, context.temp_allocator)
	}
	if len(path) == 0 || len(path) >= 108 {
		return -1
	}

	fd := posix.socket(.UNIX, .STREAM, nil)
	if fd < 0 {
		return -1
	}
	_ = posix.fcntl(fd, .SETFD, posix.FD_CLOEXEC)

	addr: posix.sockaddr_un
	addr.sun_family = .UNIX
	for i in 0 ..< len(path) {
		addr.sun_path[i] = cast(c.char)path[i]
	}
	if posix.connect(fd, cast(^posix.sockaddr)&addr, size_of(addr)) != .OK {
		posix.close(fd)
		return -1
	}
	return fd
}

@(private = "file")
wl_read_until_sync :: proc(
	fd: posix.FD,
	sync_id: u32,
	power_mgr_name: ^u32,
	output_names: ^[8]u32,
	output_count: ^int,
	pwr_ids: []u32 = nil,
) -> bool {
	rx: [4096]u8
	rx_len := 0
	for {
		for rx_len >= 8 {
			obj, _ := endian.get_u32(rx[0:4], .Little)
			word1, _ := endian.get_u32(rx[4:8], .Little)
			msg_size := int(word1 >> 16)
			opcode := u16(word1 & 0xffff)
			if msg_size < 8 || (msg_size & 3) != 0 || msg_size > len(rx) {
				return false
			}
			if rx_len < msg_size {
				break
			}
			payload := rx[8:msg_size]
			if obj == WL_DISPLAY_ID && opcode == WL_DISPLAY_EV_ERROR {
				return false
			}
			if opcode == ZWLR_POWER_EV_FAILED && slice.contains(pwr_ids, obj) {
				return false
			}
			if obj == sync_id && opcode == WL_CALLBACK_EV_DONE {
				return true
			}
			if power_mgr_name != nil && obj == WL_REGISTRY_ID && opcode == WL_REGISTRY_EV_GLOBAL {
				if name, iface, _, ok := wl_parse_registry_global(payload); ok {
					if iface == "zwlr_output_power_manager_v1" {
						power_mgr_name^ = name
					} else if iface == "wl_output" && output_count^ < len(output_names^) {
						output_names[output_count^] = name
						output_count^ += 1
					}
				}
			}
			rem := rx_len - msg_size
			if rem > 0 {
				copy(rx[0:rem], rx[msg_size:rx_len])
			}
			rx_len = rem
		}

		pfd := posix.pollfd {
			fd     = fd,
			events = {.IN},
		}
		if posix.poll(&pfd, 1, WL_POLL_TIMEOUT_MS) <= 0 {
			return false
		}
		rem := len(rx) - rx_len
		n := posix.read(fd, raw_data(rx[rx_len:]), uint(rem))
		if n <= 0 {
			if n < 0 && posix.errno() == .EINTR {
				continue
			}
			return false
		}
		rx_len += int(n)
	}
}

wl_output_power_set :: proc(on: bool) -> WL_Power_Result {
	fd := wl_connect()
	if fd < 0 {
		return .Failed
	}
	defer posix.close(fd)

	tx: WL_Buf
	_ = wl_put_header(&tx, WL_DISPLAY_ID, WL_DISPLAY_OP_GET_REGISTRY, 12)
	_ = wl_put_u32(&tx, WL_REGISTRY_ID)
	_ = wl_put_header(&tx, WL_DISPLAY_ID, WL_DISPLAY_OP_SYNC, 12)
	_ = wl_put_u32(&tx, WL_SYNC_INIT_ID)
	if !wl_write_all(fd, tx.data[:tx.len]) {
		return .Failed
	}

	power_mgr_name: u32 = 0
	output_names: [8]u32
	output_count := 0
	if !wl_read_until_sync(fd, WL_SYNC_INIT_ID, &power_mgr_name, &output_names, &output_count) {
		return .Failed
	}
	if power_mgr_name == 0 {
		return .Unsupported
	}
	if output_count == 0 {
		return .No_Outputs
	}

	tx.len = 0
	n := wl_encode_bind(
		tx.data[tx.len:],
		WL_REGISTRY_ID,
		power_mgr_name,
		"zwlr_output_power_manager_v1",
		1,
		WL_POWER_MGR_ID,
	)
	if n == 0 {
		return .Failed
	}
	tx.len += n

	next_id := WL_POWER_MGR_ID + 1
	pwr_ids: [8]u32
	mode := on ? ZWLR_POWER_MODE_ON : ZWLR_POWER_MODE_OFF
	for i in 0 ..< output_count {
		out_id := next_id
		next_id += 1
		pwr_id := next_id
		next_id += 1
		pwr_ids[i] = pwr_id

		bn := wl_encode_bind(
			tx.data[tx.len:],
			WL_REGISTRY_ID,
			output_names[i],
			"wl_output",
			1,
			out_id,
		)
		if bn == 0 {
			return .Failed
		}
		tx.len += bn

		if !wl_put_header(&tx, WL_POWER_MGR_ID, ZWLR_POWER_MGR_OP_GET_OUTPUT_POWER, 16) ||
		   !wl_put_u32(&tx, pwr_id) ||
		   !wl_put_u32(&tx, out_id) ||
		   !wl_put_header(&tx, pwr_id, ZWLR_POWER_OP_SET_MODE, 12) ||
		   !wl_put_u32(&tx, mode) ||
		   !wl_put_header(&tx, pwr_id, ZWLR_POWER_OP_DESTROY, 8) {
			return .Failed
		}
	}

	sync_id := next_id
	if !wl_put_header(&tx, WL_POWER_MGR_ID, ZWLR_POWER_MGR_OP_DESTROY, 8) ||
	   !wl_put_header(&tx, WL_DISPLAY_ID, WL_DISPLAY_OP_SYNC, 12) ||
	   !wl_put_u32(&tx, sync_id) {
		return .Failed
	}
	if !wl_write_all(fd, tx.data[:tx.len]) {
		return .Failed
	}
	if !wl_read_until_sync(fd, sync_id, nil, nil, nil, pwr_ids[:output_count]) {
		return .Failed
	}
	return .Ok
}
