package slate

import clay "../vendor/clay"
import "base:runtime"
import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:thread"
import "core:time"
import sdl "vendor:sdl3"

CURSOR_IDLE_MS :: 2500

clay_error_handler :: proc "c" (err: clay.ErrorData) {
	context = runtime.default_context()
	if err.errorText.length > 0 {
		fmt.eprintln(
			"clay error:",
			err.errorType,
			string(err.errorText.chars[:err.errorText.length]),
		)
	}
}

child_wait_thread :: proc(p: os.Process, exit_event: u32) {
	_, _ = os.process_wait(p)
	ev := sdl.Event {
		type = sdl.EventType(exit_event),
	}
	_ = sdl.PushEvent(&ev)
}

execute_action :: proc(
	st: ^UI_State,
	action: UI_Action,
	child_running: ^bool,
	child_exit_event: u32,
	now_ms: u64,
) {
	switch action {
	case .None:
	case .Launch_App:
		if child_running^ {
			return
		}
		app := APPS[st.app_index]
		p, ok := spawn_command({app.cmd})
		if !ok {
			msg_buf: [64]u8
			msg := fmt.bprintf(msg_buf[:], "%s not installed", app.cmd)
			ui_set_toast(st, msg, now_ms)
		} else {
			child_running^ = true
			_ = thread.create_and_start_with_poly_data2(
				p,
				child_exit_event,
				child_wait_thread,
				self_cleanup = true,
			)
		}
	case .Reboot:
		_, ok := spawn_command({"sudo", "-n", "/usr/bin/systemctl", "reboot"})
		if !ok {
			ui_set_toast(st, "reboot failed", now_ms)
		}
	case .Power_Off:
		_, ok := spawn_command({"sudo", "-n", "/usr/bin/systemctl", "poweroff"})
		if !ok {
			ui_set_toast(st, "power off failed", now_ms)
		}
	}
}

main :: proc() {
	windowed := false
	for arg in os.args[1:] {
		if arg == "--windowed" {
			windowed = true
		}
	}

	// Start CEC listener before video init so remote power works even if HDMI is off.
	if !windowed {
		cec_start()
	}
	defer cec_stop()

	_ = sdl.SetAppMetadata("slate", "0.1.0", "slate")
	for !sdl.Init({.VIDEO}) {
		if windowed {
			fmt.eprintln("slate: SDL_Init failed:", sdl.GetError())
			os.exit(1)
		}
		time.sleep(500 * time.Millisecond)
	}
	defer sdl.Quit()

	flags: sdl.WindowFlags = {.HIGH_PIXEL_DENSITY}
	if windowed {
		flags += {.RESIZABLE}
	} else {
		flags += {.FULLSCREEN}
	}

	window: ^sdl.Window
	renderer: ^sdl.Renderer
	if !sdl.CreateWindowAndRenderer("slate", 1280, 720, flags, &window, &renderer) {
		fmt.eprintln("slate: CreateWindowAndRenderer failed:", sdl.GetError())
		os.exit(1)
	}
	defer {
		sdl.DestroyRenderer(renderer)
		sdl.DestroyWindow(window)
	}
	sdl.SetRenderVSync(renderer, 1)

	scale := sdl.GetWindowPixelDensity(window)
	if scale <= 0 {
		scale = 1.0
	}

	tr: Text_Renderer
	if !text_init(&tr, renderer, scale) {
		fmt.eprintln("slate: failed to load Geist.ttf")
		os.exit(1)
	}
	defer text_destroy(&tr)

	app_icons: [len(APPS)]^sdl.Texture
	app_icon_px: c.int = 0
	defer destroy_textures(&app_icons)

	sys_icons: [System_Action]^sdl.Texture
	sys_icon_px: c.int = 0
	defer destroy_textures(&sys_icons)

	min_mem := clay.MinMemorySize()
	clay_mem := make([]u8, min_mem)
	defer delete(clay_mem)
	arena := clay.CreateArenaWithCapacityAndMemory(c.size_t(len(clay_mem)), raw_data(clay_mem))
	clay.Initialize(arena, {1280, 720}, {handler = clay_error_handler})
	defer clay.SetCurrentContext(nil)
	clay.SetMeasureTextFunction(clay_measure_text, &tr)

	// Start with cursor hidden for TV usage; show only when mouse moves.
	_ = sdl.HideCursor()
	cursor_visible := false
	cursor_last_move: u64 = 0

	child_exit_event := sdl.RegisterEvents(1)
	child_running := false

	st: UI_State
	clk := clock_now()
	running := true
	needs_redraw := true

	for running {
		free_all(context.temp_allocator)
		now_ms := sdl.GetTicks()

		// Hide cursor after idle timeout
		if cursor_visible && now_ms - cursor_last_move >= CURSOR_IDLE_MS {
			_ = sdl.HideCursor()
			cursor_visible = false
		}

		// Update clock when minute changes (skip while hidden behind a child app)
		if !child_running && clock_sync(&clk) {
			needs_redraw = true
		}

		// Expire toast
		if st.toast_len > 0 && now_ms >= st.toast_until {
			st.toast_len = 0
			needs_redraw = true
		}

		animating := !child_running && ui_sync_focus_anim(&st, now_ms)
		win_flags := sdl.GetWindowFlags(window)
		visible := (win_flags & {.HIDDEN, .MINIMIZED, .OCCLUDED}) == {}
		if (needs_redraw || animating) && !child_running && visible {
			win_w, win_h: c.int
			sdl.GetWindowSize(window, &win_w, &win_h)
			new_scale := sdl.GetWindowPixelDensity(window)
			if new_scale > 0 {
				if text_set_scale(&tr, new_scale) {
					clay.ResetMeasureTextCache()
				}
				scale = new_scale
			}
			ui_s := ui_scale(f32(win_h))
			want_app_icon_px := c.int(max(math.round(APP_ICON_FOCUSED_SIZE * ui_s * scale), 64.0))
			if want_app_icon_px != app_icon_px {
				load_app_icons(renderer, &app_icons, want_app_icon_px)
				app_icon_px = want_app_icon_px
			}
			want_icon_px := c.int(max(math.round(24.0 * ui_s * scale), 16.0))
			if want_icon_px != sys_icon_px {
				load_system_icons(renderer, &sys_icons, want_icon_px)
				sys_icon_px = want_icon_px
			}
			cmds := build_layout(&st, &clk, app_icons, sys_icons, now_ms, f32(win_w), f32(win_h))

			sdl.SetRenderDrawColor(renderer, 0, 0, 0, 255)
			sdl.RenderClear(renderer)
			render_clay_commands(renderer, &tr, &cmds, scale)
			sdl.RenderPresent(renderer)
			text_trim_cache(&tr)
			needs_redraw = animating
		}

		// Compute exact wait timeout from nearest future deadline (-1 sleeps while child app runs)
		timeout_ms: i32 = child_running ? -1 : clk.ms_to_next_min
		if animating && visible {
			timeout_ms = 0
		}
		if cursor_visible {
			rem :=
				cursor_last_move + CURSOR_IDLE_MS > now_ms ? i32(cursor_last_move + CURSOR_IDLE_MS - now_ms) : 1
			timeout_ms = timeout_ms < 0 ? rem : min(timeout_ms, rem)
		}
		if st.toast_len > 0 {
			rem := st.toast_until > now_ms ? i32(st.toast_until - now_ms) : 1
			timeout_ms = timeout_ms < 0 ? rem : min(timeout_ms, rem)
		}

		ev: sdl.Event
		if !sdl.WaitEventTimeout(&ev, timeout_ms) {
			continue
		}

		// Drain all queued events before rendering once
		for {
			now_ms = sdl.GetTicks()
			if ev.type == sdl.EventType(child_exit_event) {
				child_running = false
				sdl.RaiseWindow(window)
				needs_redraw = true
			}
			#partial switch ev.type {
			case .QUIT:
				running = false

			case .WINDOW_RESIZED,
			     .WINDOW_PIXEL_SIZE_CHANGED,
			     .WINDOW_DISPLAY_SCALE_CHANGED,
			     .WINDOW_EXPOSED,
			     .WINDOW_SHOWN,
			     .WINDOW_RESTORED,
			     .WINDOW_FOCUS_GAINED:
				needs_redraw = true

			case .KEY_DOWN:
				// Hide cursor on remote/keyboard navigation
				if cursor_visible {
					_ = sdl.HideCursor()
					cursor_visible = false
				}
				action: UI_Action = .None
				key := ev.key.key
				if ev.key.raw == 352 || key == sdl.K_SELECT {
					key = sdl.K_RETURN
				} else if ev.key.raw == 158 || ev.key.raw == 174 || key == sdl.K_AC_BACK {
					key = sdl.K_ESCAPE
				}
				switch key {
				case sdl.K_LEFT, sdl.K_H:
					ui_move_left(&st)
					needs_redraw = true
				case sdl.K_RIGHT, sdl.K_L:
					ui_move_right(&st)
					needs_redraw = true
				case sdl.K_UP, sdl.K_K:
					ui_move_up(&st)
					needs_redraw = true
				case sdl.K_DOWN, sdl.K_J:
					ui_move_down(&st)
					needs_redraw = true
				case sdl.K_RETURN, sdl.K_KP_ENTER, sdl.K_SPACE:
					if !ev.key.repeat {
						action = ui_activate(&st)
						needs_redraw = true
					}
				case sdl.K_ESCAPE, sdl.K_BACKSPACE:
					if !ev.key.repeat {
						if st.modal != .None {
							ui_back(&st)
							needs_redraw = true
						} else if windowed && key == sdl.K_ESCAPE {
							running = false
						}
					}
				case sdl.K_Q:
					if !ev.key.repeat && windowed {
						running = false
					}
				}
				if action != .None {
					execute_action(&st, action, &child_running, child_exit_event, now_ms)
					needs_redraw = true
				}

			case .WINDOW_MOUSE_ENTER:
				if !cursor_visible {
					_ = sdl.HideCursor()
				}

			case .MOUSE_MOTION:
				if ev.motion.xrel == 0 && ev.motion.yrel == 0 {
					break
				}
				if !cursor_visible {
					_ = sdl.ShowCursor()
					cursor_visible = true
				}
				cursor_last_move = now_ms
				clay.SetPointerState({ev.motion.x, ev.motion.y}, false)
				_, changed := ui_pointer_update(&st, false)
				if changed {
					needs_redraw = true
				}

			case .MOUSE_BUTTON_DOWN:
				if ev.button.button == sdl.BUTTON_LEFT {
					if !cursor_visible {
						_ = sdl.ShowCursor()
						cursor_visible = true
					}
					cursor_last_move = now_ms
					clay.SetPointerState({ev.button.x, ev.button.y}, true)
					action, changed := ui_pointer_update(&st, true)
					if action != .None {
						execute_action(&st, action, &child_running, child_exit_event, now_ms)
					}
					if changed || action != .None {
						needs_redraw = true
					}
				}
			}

			free_all(context.temp_allocator)
			if !sdl.PollEvent(&ev) {
				break
			}
		}
	}
}
