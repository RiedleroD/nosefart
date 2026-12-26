const std = @import("std");

const nosefart = @import("nosefart");

test "init" {
	nosefart.nes6502_init();
	
	try std.testing.expectEqual(0, nosefart.nes6502_getcycles(false));
}