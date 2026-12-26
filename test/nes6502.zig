const std = @import("std");
const tests = std.testing;

const nosefart = @import("nosefart");

test "init" {
	nosefart.nes6502_init();
	
	try std.testing.expectEqual(0, nosefart.nes6502_getcycles(false));
	
	const NOPframe: [@floor(nosefart.NES_FRAME_CYCLES)]u8 = @splat(0x1A);
	var data = NOPframe ++ [_]u8{
		
	};
	var acc_data = std.mem.zeroes([data.len]u8);
	
	var nsf: nosefart.nsf_t = .{
		.id = nosefart.NSF_MAGIC.*,
		.version = 1,
		.num_songs = 1,
		.start_song = 1,
		.song_name = ("dummy" ++ std.mem.zeroes([27]u8)).*,
		// TODO
		.load_addr = 0,
		.init_addr = 0,
		.play_addr = 0,
		.bankswitched = false,
		
		.playback_rate = 50, // PAL
		.pal_ntsc_bits = nosefart.NSF_DEDICATED_PAL,
		// TODO
		.length = data.len,
		.data = &data,
		.acc_data = &acc_data,
	};
	
	try tests.expectEqual(0, nsf.nsf_cpuinit());
	
	// testing mempage initialization (3400 iterations, probably fine)
	for (0..800) |i| {
		for (5..7) |p| {
			try tests.expectEqual(0, nsf.cpu.*.mem_page[p][i]);
			try tests.expectEqual(0, nsf.cpu.*.acc_mem_page[p][i]);
		}
	}
	for (0..1000) |i| {
		try tests.expectEqual(0, nsf.cpu.*.mem_page[0][i]);
		try tests.expectEqual(0, nsf.cpu.*.acc_mem_page[0][i]);
	}
	
	try tests.expectEqual(1, nsf.nsf_playtrack(1, 48000, 16));
	try tests.expectEqual(1, nsf.current_song);
	try tests.expectEqual(48000, nsf.apu.*.sample_rate);
	try tests.expectEqual(16, nsf.apu.*.sample_bits);
	
	try tests.expectEqual(true, nsf.nsf_setchan(4, false));
	try tests.expectEqual(0b00101111, nsf.apu.*.mix_enable);
}