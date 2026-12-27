const std = @import("std");
const Writer = std.Io.File.Writer;
const Clock = std.Io.Clock;

const nosefart = @import("nosefart");
const buildinfo = @import("buildinfo");
const builtin = @import("builtin");

const clap = @import("clap");

// define CLI arguments
const cliparams1 = clap.parseParamsComptime(
	\\-h             Help
	\\-v             Version information
	\\
);
const cliparams2 = clap.parseParamsComptime(
	\\-t    <u8>     Play track x (default: 1)
	\\-s    <f32>    Play at x times the normal speed
	\\-f    <u32>    Use x sampling rate (default: 44100)
	\\-B    <u8>     Use sample size of x bits (default: 8)
	\\-l    <u32>    Limit total playing time to x seconds (0 = unlimited)
	\\-r    <u32>    Limit total playing time to x frames (0 = unlimited)
	\\-b    <u32>    Skip the first x frames
	\\-a    <u32>    Calculate song length and play x repetitions (0 = intro only)
	\\-i             Just print file information and exit (specify twice for subsong lengths)
	\\-1             Start with channel 1 disabled
	\\-2             Start with channel 2 disabled
	\\-3             Start with channel 3 disabled
	\\-4             Start with channel 4 disabled
	\\-5             Start with channel 5 disabled
	\\-6             Start with channel 6 disabled
	\\-o    <str>    Output WAV file(s) to directory x
	\\<str>
	\\
);

pub fn printHelp(stdout: *std.Io.Writer) !void {
	try stdout.print("Usage: nosefart [OPTIONS] filename\nPlay an NSF (NES Sound Format) file.\n\nOptions:\n", .{});
	try clap.help(stdout, clap.Help, &cliparams1, .{
		.description_on_new_line = false,
		.spacing_between_parameters = 0,
		.description_indent = 4,
	});
	try stdout.printAsciiChar('\n', .{});
	try clap.help(stdout, clap.Help, &cliparams2, .{
		.description_on_new_line = false,
		.spacing_between_parameters = 0,
		.description_indent = 0,
	});
	try stdout.print("\n\nPlease send bug reports to dev@riedler.wien\n", .{});
	try stdout.flush();
}

pub fn printWarranty(stdout: *std.Io.Writer) !void {
	try stdout.print("\nThis software comes with absolutely no warranty. ", .{});
	try stdout.print("You may redistribute this\nprogram under the terms of the GPL. ", .{});
	try stdout.print("(See the file COPYING in the source tree.)\n\n", .{});
}

/// display info about an NSF file
pub fn nsf_printInfo(stdout: *std.Io.Writer, nsf: [*c]nosefart.struct_nsf_s) !void {
	try stdout.print(
		\\NSF Information:
		\\Song name:       {s}
		\\Artist:          {s}
		\\Copyright:       {s}
		\\Number of Songs: {d}
		\\
		\\
		, .{
			nsf.*.song_name,
			nsf.*.artist_name,
			nsf.*.copyright,
			nsf.*.num_songs,
		}
	);
}

pub fn nsf_displaysonglengths(stdout: *std.Io.Writer, nsf: [*c]nosefart.struct_nsf_s) !void {
	try stdout.print("Approximated Song Lengths:\n", .{});
	try stdout.print("intro frames / seconds | loop frames / seconds\n", .{});
	try stdout.flush();
	
	var i: c_int = 1;
	while (i <= nsf.*.num_songs): (i += 1) {
		const times = nosefart.nsf_calc_time(i, nsf, 0);
		
		try stdout.print("{d:12} {d:9.2} | {d:11} {d:9.2}\n", .{
			times.*.intro_frames,
			times.*.intro_seconds,
			times.*.loop_frames,
			times.*.loop_seconds,
		});
		try stdout.flush(); // this can take a while, so we flush each iteration
	}
}

pub fn main(init: std.process.Init) !void {
	// stdout prep
	var stdout_buffer: [1024]u8 = undefined;
	var stdout_writer = Writer.init(
		std.Io.File.stdout(),
		init.io,
		&stdout_buffer
	);
	const stdout = &stdout_writer.interface;
	
	// argparse prep
	var iter = try init.minimal.args.iterateAllocator(init.gpa);
	defer iter.deinit();
	
	_ = iter.next(); // Skip exe argument.
	
	var diag = clap.Diagnostic{};
	var parser = clap.streaming.Clap(clap.Help, std.process.Args.Iterator){
		.params = &(cliparams1 ++ cliparams2),
		.iter = &iter,
		.diagnostic = &diag,
	};
	
	// starting point
	var enabled: [6]bool = @splat(true);
	var track: u8 = 1;
	var track_set: bool = false;
	var freq: u32 = 441000;
	var bits: u8 = 8;
	var speed_multiplier: f32 = 1;
	var just_print_info: u8 = 0;
	var limit_time: u32 = 0;
	var doautocalc: bool = false;
	var limit_frames: u32 = 0;
	var starting_frame: u32 = 0;
	var reps: u32 = 0;
	var dumpwav: bool = false;
	var dumpwavdir: ?[]const u8 = null;
	var filename: ?[]const u8 = null;
	
	// argparse
	defer stdout.flush() catch {};
	while(parser.next() catch |err| {
		try diag.reportToFile(init.io, .stderr(), err);
		try printHelp(stdout);
		return err;
	}) |arg| {
		if (arg.param.names.short) |shortarg| switch (shortarg) {
			'h' => {
				try printHelp(stdout);
				return;
			},
			'v' => {
				try stdout.print(
					\\nosefart -- NSF player for Linux
					\\Version {s} Compiled with Zig {s} and {s} {d}.{d} ({s})
					\\
					\\NSF support by Matthew Conte. Inspired by the MSP 0.50 source release by Sevy
					\\and Marp. Ported by Neil Stevens.  Some changes by Matthew Strait.
					\\Cleanups and modernizations by Lisa Riedler.
					\\
					, .{
						buildinfo.version,
						builtin.zig_version_string,
						nosefart.CC_NAME,
						nosefart.CC_MAJOR,
						nosefart.CC_MINOR,
						nosefart.CC_SELFREPORT,
					}
				);
				return;
			},
			'1'...'6' => |ch| {
				enabled[ch - '1'] = false;
				std.debug.print("disabled channel {c}\n", .{ch});
			},
			't' => {
				track = try std.fmt.parseInt(u8, arg.value.?, 10);
				track_set = true;
				std.debug.print("selected track {d}\n", .{track});
			},
			'f' => {
				freq = try std.fmt.parseInt(u32, arg.value.?, 10);
				std.debug.print("set frequency to {d}\n", .{freq});
			},
			'B' => {
				bits = try std.fmt.parseInt(u8, arg.value.?, 10);
				std.debug.print("set bit depth to {d}\n", .{bits});
			},
			's' => {
				speed_multiplier = try std.fmt.parseFloat(f32, arg.value.?);
				std.debug.print("set speed to {d}\n", .{speed_multiplier});
			},
			'i' => {
				just_print_info += 1;
				std.debug.print("only print info ({d})\n", .{just_print_info});
			},
			'l' => {
				limit_time = try std.fmt.parseInt(u32, arg.value.?, 10);
				doautocalc = false;
				limit_frames = 0;
				std.debug.print("set time limit to {d}\n", .{limit_time});
			},
			'r' => {
				limit_frames = try std.fmt.parseInt(u32, arg.value.?, 10);
				doautocalc = false;
				limit_time = 0;
				std.debug.print("set frame limit to {d}\n", .{limit_frames});
			},
			'b' => {
				starting_frame = try std.fmt.parseInt(u32, arg.value.?, 10);
				std.debug.print("set starting frame to {d}\n", .{starting_frame});
			},
			'a' => {
				reps = try std.fmt.parseInt(u32, arg.value.?, 10);
				doautocalc = true;
				limit_time = 0;
				limit_frames = 0;
				std.debug.print("set autocalc to {d} repetitions\n", .{reps});
			},
			'o' => {
				dumpwav = true;
				dumpwavdir = arg.value;
				std.debug.print("set dumping dir to {s}\n", .{dumpwavdir.?});
			},
			else => unreachable,
		} else {
			// non-arg parameters are filename
			filename = arg.value;
			std.debug.print("reading file {s}\n", .{filename.?});
		}
	}
	
	try printWarranty(stdout);
	
	if (filename) |fp| {
		// set up NSF
		nosefart.nsf_init();
		var nsf = nosefart.nsf_load(@ptrCast(fp), null, 0);
		defer nosefart.nsf_free(@ptrCast(&nsf));
		
		if (nsf == null) {
			return error.unableToLoadNSF;
		}
		
		if (just_print_info > 0) {
			try nsf_printInfo(stdout, nsf);
			
			if (just_print_info > 1) {
				try nsf_displaysonglengths(stdout, nsf);
			}
			
			return;
		}
		
		if (doautocalc) {
			const playback_time = nosefart.nsf_calc_time(track, nsf, 0);
			if (playback_time == null) {
				return error.unableTAutocalcPlayback;
			}
			limit_frames = playback_time.*.intro_frames + reps * playback_time.*.loop_frames;
			std.debug.print("autocalc: limiting to {d} frames", .{limit_frames});
		}
		
		if (speed_multiplier != 1) {
			if (speed_multiplier <= 0) {
				return error.speedMustBeLargerThan0;
			}
			const rate: f32 = @floatFromInt(nsf.*.playback_rate);
			nsf.*.playback_rate = @intFromFloat(rate * speed_multiplier);
		}
		
		if (limit_time != 0) {
			limit_frames = limit_time * nsf.*.playback_rate;
		}
		
	} else {
		try printHelp(stdout);
		return;
	}
}
