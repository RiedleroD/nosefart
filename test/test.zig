const std = @import("std");

test {
	const others = .{
		@import("nes6502.zig"),
	};
	inline for (others) |test_module| {
		std.testing.refAllDecls(test_module);
	}
}