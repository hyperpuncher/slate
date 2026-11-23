package slate

import clay "../vendor/clay"
import "core:fmt"
import sdl "vendor:sdl3"

// OLED pure black + strictly neutral grayscale palette
COLOR_BG :: clay.Color{0, 0, 0, 255}
COLOR_TRANSPARENT :: clay.Color{0, 0, 0, 0}
COLOR_SURFACE :: clay.Color{18, 18, 18, 255}
COLOR_SURFACE_FOCUS :: clay.Color{30, 30, 30, 255}
COLOR_BORDER :: clay.Color{42, 42, 42, 255}
COLOR_BORDER_FOCUS :: clay.Color{245, 245, 245, 255}
COLOR_TEXT :: clay.Color{245, 245, 245, 255}
COLOR_TEXT_MUTED :: clay.Color{140, 140, 140, 255}
COLOR_MODAL_SCRIM :: clay.Color{0, 0, 0, 210}
COLOR_MODAL_BG :: clay.Color{18, 18, 18, 255}

// Static tint targets for Clay image userData (must outlive layout pass)
@(rodata)
ICON_TINT_ACTIVE := COLOR_TEXT
@(rodata)
ICON_TINT_MUTED := COLOR_TEXT_MUTED

App_Entry :: struct {
	name: string,
	cmd:  string,
	icon: string,
}

APPS := [3]App_Entry {
	{name = "leantube", cmd = "leantube", icon = "leantube"},
	{name = "xenon", cmd = "xenon", icon = "xenon"},
	{name = "spoti", cmd = "spoti", icon = "app.spoti"},
}

System_Action :: enum {
	Reboot,
	Power_Off,
}

SYSTEM_LABELS := [System_Action]string {
	.Reboot    = "reboot",
	.Power_Off = "power off",
}

Focus_Row :: enum {
	Apps,
	System,
}

Modal_Kind :: enum {
	None,
	Confirm_Reboot,
	Confirm_Power_Off,
}

UI_Action :: enum {
	None,
	Launch_App,
	Reboot,
	Power_Off,
}

UI_State :: struct {
	row:          Focus_Row,
	app_index:    int,
	system_index: int,
	modal:        Modal_Kind,
	confirm_yes:  bool,
	toast_buf:    [96]u8,
	toast_len:    int,
	toast_until:  u64,
}

ui_set_toast :: proc(st: ^UI_State, msg: string, now_ms: u64) {
	s := fmt.bprintf(st.toast_buf[:], "%s", msg)
	st.toast_len = len(s)
	st.toast_until = now_ms + 3000
}

ui_move_left :: proc(st: ^UI_State) {
	switch st.modal {
	case .None:
		if st.row == .Apps {
			st.app_index = (st.app_index + len(APPS) - 1) % len(APPS)
		} else {
			st.system_index = (st.system_index + len(System_Action) - 1) % len(System_Action)
		}
	case .Confirm_Reboot, .Confirm_Power_Off:
		st.confirm_yes = !st.confirm_yes
	}
}

ui_move_right :: proc(st: ^UI_State) {
	switch st.modal {
	case .None:
		if st.row == .Apps {
			st.app_index = (st.app_index + 1) % len(APPS)
		} else {
			st.system_index = (st.system_index + 1) % len(System_Action)
		}
	case .Confirm_Reboot, .Confirm_Power_Off:
		st.confirm_yes = !st.confirm_yes
	}
}

ui_move_up :: proc(st: ^UI_State) {
	if st.modal == .None {
		st.row = .Apps
	}
}

ui_move_down :: proc(st: ^UI_State) {
	if st.modal == .None {
		st.row = .System
	}
}

ui_back :: proc(st: ^UI_State) {
	if st.modal != .None {
		st.modal = .None
	}
}

ui_activate :: proc(st: ^UI_State) -> UI_Action {
	switch st.modal {
	case .None:
		if st.row == .Apps {
			return .Launch_App
		}
		switch System_Action(st.system_index) {
		case .Reboot:
			st.modal = .Confirm_Reboot
			st.confirm_yes = false
			return .None
		case .Power_Off:
			st.modal = .Confirm_Power_Off
			st.confirm_yes = false
			return .None
		}
	case .Confirm_Reboot:
		yes := st.confirm_yes
		st.modal = .None
		if yes {
			return .Reboot
		}
		return .None
	case .Confirm_Power_Off:
		yes := st.confirm_yes
		st.modal = .None
		if yes {
			return .Power_Off
		}
		return .None
	}
	return .None
}

ui_pointer_update :: proc(st: ^UI_State, clicked: bool) -> (action: UI_Action, changed: bool) {
	switch st.modal {
	case .None:
		for i in 0 ..< len(APPS) {
			if clay.PointerOver(clay.ID("app-tile", u32(i))) {
				if st.row != .Apps || st.app_index != i {
					st.row = .Apps
					st.app_index = i
					changed = true
				}
				if clicked {
					return ui_activate(st), true
				}
				return .None, changed
			}
		}
		for i in 0 ..< len(System_Action) {
			if clay.PointerOver(clay.ID("sys-btn", u32(i))) {
				if st.row != .System || st.system_index != i {
					st.row = .System
					st.system_index = i
					changed = true
				}
				if clicked {
					return ui_activate(st), true
				}
				return .None, changed
			}
		}
	case .Confirm_Reboot, .Confirm_Power_Off:
		if clay.PointerOver(clay.ID("confirm-cancel")) {
			if st.confirm_yes {
				st.confirm_yes = false
				changed = true
			}
			if clicked {
				return ui_activate(st), true
			}
		} else if clay.PointerOver(clay.ID("confirm-ok")) {
			if !st.confirm_yes {
				st.confirm_yes = true
				changed = true
			}
			if clicked {
				return ui_activate(st), true
			}
		}
	}
	return .None, changed
}

build_layout :: proc(
	st: ^UI_State,
	clk: ^Clock_Text,
	app_icons: [len(APPS)]^sdl.Texture,
	sys_icons: [System_Action]^sdl.Texture,
	now_ms: u64,
	win_w, win_h: f32,
	dt: f32,
) -> clay.ClayArray(clay.RenderCommand) {
	clay.SetLayoutDimensions({win_w, win_h})
	clay.BeginLayout()

	// Scale UI smoothly relative to 1080p reference height
	s := clamp(win_h / 1080.0, 0.55, 2.0)
	px :: proc(v: f32, s: f32) -> f32 {return v * s}
	u16px :: proc(v: f32, s: f32) -> u16 {return u16(max(v * s, 1.0))}

	time_str := string(clk.time_buf[:clk.time_len])
	date_str := string(clk.date_buf[:clk.date_len])

	if clay.UI(clay.ID("root"))(
	{
		layout = {
			sizing = {width = clay.SizingGrow({}), height = clay.SizingGrow({})},
			layoutDirection = .TopToBottom,
			padding = {
				left = u16px(72, s),
				right = u16px(72, s),
				top = u16px(56, s),
				bottom = u16px(76, s),
			},
			childAlignment = {x = .Center},
		},
		backgroundColor = COLOR_BG,
	},
	) {
		// Top bar: clock + date on right
		if clay.UI(clay.ID("top-bar"))(
		{
			layout = {
				sizing = {width = clay.SizingGrow({}), height = clay.SizingFit({})},
				layoutDirection = .LeftToRight,
				childAlignment = {y = .Center},
			},
		},
		) {
			if clay.UI()({layout = {sizing = {width = clay.SizingGrow({})}}}) {}

			if clay.UI(clay.ID("clock-box"))(
			{
				layout = {
					layoutDirection = .TopToBottom,
					childAlignment = {x = .Right},
					childGap = u16px(4, s),
				},
			},
			) {
				clay.TextDynamic(time_str, {fontSize = u16px(52, s), textColor = COLOR_TEXT})
				clay.TextDynamic(date_str, {fontSize = u16px(20, s), textColor = COLOR_TEXT_MUTED})
			}
		}

		// Spacer
		if clay.UI()({layout = {sizing = {height = clay.SizingGrow({})}}}) {}

		// Center app icons row (no card box: just icon + title)
		if clay.UI(clay.ID("apps-row"))(
		{
			layout = {
				layoutDirection = .LeftToRight,
				childGap = u16px(72, s),
				childAlignment = {x = .Center, y = .Center},
			},
		},
		) {
			for app, i in APPS {
				focused := st.modal == .None && st.row == .Apps && st.app_index == i
				ring_col := focused ? COLOR_BORDER_FOCUS : COLOR_TRANSPARENT
				ring_w := u16px(3, s)

				if clay.UI(clay.ID("app-tile", u32(i)))(
				{
					layout = {
						layoutDirection = .TopToBottom,
						childAlignment = {x = .Center, y = .Center},
						childGap = u16px(18, s),
					},
				},
				) {
					// Focus ring frame around the icon (fixed size so icon never shifts)
					if clay.UI(clay.ID("app-ring", u32(i)))(
					{
						layout = {
							sizing = {
								width = clay.SizingFixed(px(156, s)),
								height = clay.SizingFixed(px(156, s)),
							},
							childAlignment = {x = .Center, y = .Center},
							padding = clay.PaddingAll(u16px(8, s)),
						},
						cornerRadius = clay.CornerRadiusAll(px(36, s)),
						border = {
							color = ring_col,
							width = {left = ring_w, right = ring_w, top = ring_w, bottom = ring_w},
						},
					},
					) {
						if app_icons[i] != nil {
							if clay.UI(clay.ID("app-icon", u32(i)))(
							{
								layout = {
									sizing = {
										width = clay.SizingFixed(px(140, s)),
										height = clay.SizingFixed(px(140, s)),
									},
								},
								cornerRadius = clay.CornerRadiusAll(px(28, s)),
								image = {imageData = app_icons[i]},
							},
							) {}
						} else {
							// Clean monogram fallback when app icon is not installed yet
							if clay.UI(clay.ID("app-badge", u32(i)))(
							{
								layout = {
									sizing = {
										width = clay.SizingFixed(px(140, s)),
										height = clay.SizingFixed(px(140, s)),
									},
									childAlignment = {x = .Center, y = .Center},
								},
								backgroundColor = focused ? COLOR_SURFACE_FOCUS : COLOR_SURFACE,
								cornerRadius = clay.CornerRadiusAll(px(28, s)),
								border = {color = COLOR_BORDER, width = {1, 1, 1, 1, 0}},
							},
							) {
								clay.TextDynamic(
									app.name[:1],
									{
										fontSize = u16px(56, s),
										textColor = focused ? COLOR_TEXT : COLOR_TEXT_MUTED,
									},
								)
							}
						}
					}

					clay.TextDynamic(
						app.name,
						{
							fontSize = u16px(24, s),
							textColor = focused ? COLOR_TEXT : COLOR_TEXT_MUTED,
						},
					)
				}
			}
		}

		// Spacer
		if clay.UI()({layout = {sizing = {height = clay.SizingGrow({})}}}) {}

		// Bottom system icon buttons (each focused button shows its label directly underneath)
		if clay.UI(clay.ID("system-row"))(
		{
			layout = {
				layoutDirection = .LeftToRight,
				childGap = u16px(20, s),
				childAlignment = {x = .Center, y = .Center},
			},
		},
		) {
			labels := SYSTEM_LABELS
			for kind in System_Action {
				i := int(kind)
				focused := st.modal == .None && st.row == .System && st.system_index == i
				bg := focused ? COLOR_SURFACE_FOCUS : COLOR_SURFACE
				border_col := focused ? COLOR_BORDER_FOCUS : COLOR_BORDER
				border_w := focused ? u16px(2, s) : u16px(1, s)
				tint_ptr := focused ? &ICON_TINT_ACTIVE : &ICON_TINT_MUTED

				if clay.UI(clay.ID("sys-btn", u32(i)))(
				{
					layout = {
						sizing = {
							width = clay.SizingFixed(px(58, s)),
							height = clay.SizingFixed(px(58, s)),
						},
						childAlignment = {x = .Center, y = .Center},
					},
					backgroundColor = bg,
					cornerRadius = clay.CornerRadiusAll(px(16, s)),
					border = {
						color = border_col,
						width = {
							left = border_w,
							right = border_w,
							top = border_w,
							bottom = border_w,
						},
					},
				},
				) {
					if sys_icons[kind] != nil {
						if clay.UI(clay.ID("sys-icon", u32(i)))(
						{
							layout = {
								sizing = {
									width = clay.SizingFixed(px(24, s)),
									height = clay.SizingFixed(px(24, s)),
								},
							},
							image = {imageData = sys_icons[kind]},
							userData = tint_ptr,
						},
						) {}
					}

					if focused {
						if clay.UI(clay.ID("sys-caption", u32(i)))(
						{
							floating = {
								attachTo = .Parent,
								attachment = {element = .CenterTop, parent = .CenterBottom},
								offset = {0, px(12, s)},
								pointerCaptureMode = .Passthrough,
							},
						},
						) {
							clay.TextDynamic(
								labels[kind],
								{fontSize = u16px(18, s), textColor = COLOR_TEXT_MUTED},
							)
						}
					}
				}
			}
		}

		// Toast overlay
		if st.toast_len > 0 && now_ms < st.toast_until {
			toast_str := string(st.toast_buf[:st.toast_len])
			if clay.UI(clay.ID("toast"))(
			{
				floating = {
					attachTo = .Root,
					attachment = {element = .CenterBottom, parent = .CenterBottom},
					offset = {0, -px(160, s)},
					pointerCaptureMode = .Passthrough,
				},
				layout = {
					padding = {
						left = u16px(24, s),
						right = u16px(24, s),
						top = u16px(12, s),
						bottom = u16px(12, s),
					},
				},
				backgroundColor = COLOR_SURFACE_FOCUS,
				cornerRadius = clay.CornerRadiusAll(px(12, s)),
				border = {color = COLOR_BORDER, width = {1, 1, 1, 1, 0}},
			},
			) {
				clay.TextDynamic(toast_str, {fontSize = u16px(20, s), textColor = COLOR_TEXT})
			}
		}

		// Confirmation modal overlay (Reboot / Power Off)
		if st.modal != .None {
			if clay.UI(clay.ID("modal-scrim"))(
			{
				floating = {
					attachTo = .Root,
					attachment = {element = .CenterCenter, parent = .CenterCenter},
				},
				layout = {
					sizing = {width = clay.SizingFixed(win_w), height = clay.SizingFixed(win_h)},
					childAlignment = {x = .Center, y = .Center},
				},
				backgroundColor = COLOR_MODAL_SCRIM,
			},
			) {
				build_confirm_modal(st, s)
			}
		}
	}

	return clay.EndLayout(dt)
}

@(private)
build_confirm_modal :: proc(st: ^UI_State, s: f32) {
	px :: proc(v: f32, s: f32) -> f32 {return v * s}
	u16px :: proc(v: f32, s: f32) -> u16 {return u16(max(v * s, 1.0))}

	is_poweroff := st.modal == .Confirm_Power_Off
	title := is_poweroff ? "power off?" : "reboot?"
	confirm_lbl := is_poweroff ? "power off" : "reboot"

	if clay.UI(clay.ID("confirm-card"))(
	{
		layout = {
			sizing = {width = clay.SizingFixed(px(440, s)), height = clay.SizingFit({})},
			layoutDirection = .TopToBottom,
			padding = clay.PaddingAll(u16px(36, s)),
			childGap = u16px(28, s),
			childAlignment = {x = .Center},
		},
		backgroundColor = COLOR_MODAL_BG,
		cornerRadius = clay.CornerRadiusAll(px(22, s)),
		border = {color = COLOR_BORDER, width = {1, 1, 1, 1, 0}},
	},
	) {
		clay.TextDynamic(title, {fontSize = u16px(32, s), textColor = COLOR_TEXT})

		if clay.UI(clay.ID("confirm-row"))(
		{layout = {layoutDirection = .LeftToRight, childGap = u16px(16, s)}},
		) {
			cancel_focused := !st.confirm_yes
			cbw := cancel_focused ? u16px(2, s) : u16px(1, s)
			if clay.UI(clay.ID("confirm-cancel"))(
			{
				layout = {
					sizing = {
						width = clay.SizingFixed(px(160, s)),
						height = clay.SizingFixed(px(54, s)),
					},
					childAlignment = {x = .Center, y = .Center},
				},
				backgroundColor = cancel_focused ? COLOR_SURFACE_FOCUS : COLOR_SURFACE,
				cornerRadius = clay.CornerRadiusAll(px(12, s)),
				border = {
					color = cancel_focused ? COLOR_BORDER_FOCUS : COLOR_BORDER,
					width = {cbw, cbw, cbw, cbw, 0},
				},
			},
			) {
				clay.Text(
					"cancel",
					{
						fontSize = u16px(22, s),
						textColor = cancel_focused ? COLOR_TEXT : COLOR_TEXT_MUTED,
					},
				)
			}

			ok_focused := st.confirm_yes
			obw := ok_focused ? u16px(2, s) : u16px(1, s)
			if clay.UI(clay.ID("confirm-ok"))(
			{
				layout = {
					sizing = {
						width = clay.SizingFixed(px(160, s)),
						height = clay.SizingFixed(px(54, s)),
					},
					childAlignment = {x = .Center, y = .Center},
				},
				backgroundColor = ok_focused ? COLOR_SURFACE_FOCUS : COLOR_SURFACE,
				cornerRadius = clay.CornerRadiusAll(px(12, s)),
				border = {
					color = ok_focused ? COLOR_BORDER_FOCUS : COLOR_BORDER,
					width = {obw, obw, obw, obw, 0},
				},
			},
			) {
				clay.TextDynamic(
					confirm_lbl,
					{
						fontSize = u16px(22, s),
						textColor = ok_focused ? COLOR_TEXT : COLOR_TEXT_MUTED,
					},
				)
			}
		}
	}
}
