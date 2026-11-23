package slate

import "core:testing"

@(test)
navigation_wraps_and_switches_rows :: proc(t: ^testing.T) {
	st: UI_State

	// Left wraps from 0 -> 2
	ui_move_left(&st)
	testing.expect_value(t, st.app_index, 2)

	// Right wraps from 2 -> 0
	ui_move_right(&st)
	testing.expect_value(t, st.app_index, 0)

	// Down switches to system row
	ui_move_down(&st)
	testing.expect_value(t, st.row, Focus_Row.System)

	ui_move_right(&st)
	testing.expect_value(t, st.system_index, 1)

	// Up returns to apps row preserving app_index
	ui_move_up(&st)
	testing.expect_value(t, st.row, Focus_Row.Apps)
	testing.expect_value(t, st.app_index, 0)
}

@(test)
power_actions_require_confirmation_defaulting_to_cancel :: proc(t: ^testing.T) {
	st: UI_State
	st.row = .System
	st.system_index = int(System_Action.Power_Off)

	// Activating Power Off opens confirm dialog with Cancel focused
	act := ui_activate(&st)
	testing.expect_value(t, act, UI_Action.None)
	testing.expect_value(t, st.modal, Modal_Kind.Confirm_Power_Off)
	testing.expect_value(t, st.confirm_yes, false)

	// Confirming immediately cancels safely
	act = ui_activate(&st)
	testing.expect_value(t, act, UI_Action.None)
	testing.expect_value(t, st.modal, Modal_Kind.None)

	// Opening again and moving right selects confirm
	_ = ui_activate(&st)
	ui_move_right(&st)
	testing.expect_value(t, st.confirm_yes, true)
	act = ui_activate(&st)
	testing.expect_value(t, act, UI_Action.Power_Off)
	testing.expect_value(t, st.modal, Modal_Kind.None)
}
