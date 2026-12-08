package slate

import "core:testing"

@(test)
wlr_randr_parse_prefers_hdmi_and_reads_scale :: proc(t: ^testing.T) {
	sample := `eDP-1 "Built-in"
  Enabled: yes
  Scale: 1.500000
HDMI-A-2 "Living Room TV"
  Enabled: yes
  Scale: 2.000000
`
	out, scale := wlr_randr_parse(sample)
	testing.expect_value(t, out, "HDMI-A-2")
	testing.expect_value(t, scale, "2.000000")

	out, scale = wlr_randr_parse(sample, "eDP-1")
	testing.expect_value(t, out, "eDP-1")
	testing.expect_value(t, scale, "1.500000")

	dp_only := `DP-1 "Monitor"
  Enabled: no
`
	out, scale = wlr_randr_parse(dp_only)
	testing.expect_value(t, out, "DP-1")
	testing.expect_value(t, scale, "")
}

@(test)
cec_message_and_state_classification :: proc(t: ^testing.T) {
	standby := [2]u8{0x0f, 0x36}
	testing.expect_value(t, cec_classify_msg(standby[:], 0x2100), CEC_RX_Action.Standby)

	tv_on := [3]u8{0x04, 0x90, 0x00}
	testing.expect_value(t, cec_classify_msg(tv_on[:], 0x2100), CEC_RX_Action.Wake)

	tv_standby_status := [3]u8{0x04, 0x90, 0x01}
	testing.expect_value(t, cec_classify_msg(tv_standby_status[:], 0x2100), CEC_RX_Action.None)

	stream_ours := [4]u8{0x0f, 0x86, 0x21, 0x00}
	testing.expect_value(t, cec_classify_msg(stream_ours[:], 0x2100), CEC_RX_Action.Wake)

	stream_other := [4]u8{0x0f, 0x86, 0x10, 0x00}
	testing.expect_value(t, cec_classify_msg(stream_other[:], 0x2100), CEC_RX_Action.None)

	route_ours := [6]u8{0x0f, 0x80, 0x10, 0x00, 0x21, 0x00}
	testing.expect_value(t, cec_classify_msg(route_ours[:], 0x2100), CEC_RX_Action.Wake)

	route_other := [6]u8{0x0f, 0x80, 0x21, 0x00, 0x10, 0x00}
	testing.expect_value(t, cec_classify_msg(route_other[:], 0x2100), CEC_RX_Action.None)

	give_pwr := [2]u8{0x04, 0x8f}
	testing.expect_value(
		t,
		cec_classify_msg(give_pwr[:], 0x2100),
		CEC_RX_Action.Report_Power_Status,
	)

	req_active := [2]u8{0x0f, 0x85}
	testing.expect_value(
		t,
		cec_classify_msg(req_active[:], 0x2100),
		CEC_RX_Action.Report_Active_Source,
	)

	testing.expect_value(
		t,
		cec_classify_state_change({phys_addr = 0xffff, log_addr_mask = 0}),
		CEC_State_Action.None,
	)
	testing.expect_value(
		t,
		cec_classify_state_change({phys_addr = 0x2100, log_addr_mask = 0}),
		CEC_State_Action.PA_No_LA,
	)
	testing.expect_value(
		t,
		cec_classify_state_change({phys_addr = 0x2100, log_addr_mask = 0x0010}),
		CEC_State_Action.PA_Ready,
	)
}
