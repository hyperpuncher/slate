package slate

import "core:testing"

@(test)
phys_addr_validation_and_formatting :: proc(t: ^testing.T) {
	testing.expect_value(t, cec_phys_addr_valid(0x0000), false)
	testing.expect_value(t, cec_phys_addr_valid(0xffff), false)
	testing.expect_value(t, cec_phys_addr_valid(0x1000), true)
	testing.expect_value(t, cec_phys_addr_valid(0x2100), true)

	buf: [24]u8
	testing.expect_value(t, cec_phys_addr_format(buf[:], 0x1000), "phys-addr=1.0.0.0")
	testing.expect_value(t, cec_phys_addr_format(buf[:], 0x2100), "phys-addr=2.1.0.0")
	testing.expect_value(t, cec_phys_addr_format(buf[:], 0x321a), "phys-addr=3.2.1.a")
}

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
