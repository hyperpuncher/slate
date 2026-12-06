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
