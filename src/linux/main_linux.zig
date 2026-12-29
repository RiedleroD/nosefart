const std = @import("std");
const Writer = std.Io.File.Writer;
const Clock = std.Io.Clock;
const mem = std.mem;

const nosefart = @import("nosefart");
const buildinfo = @import("buildinfo");
const builtin = @import("builtin");

const clap = @import("clap");
const sdl = @import("SDL3");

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

fn printHelp(stdout: *std.Io.Writer) !void {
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
}

fn printWarranty(stdout: *std.Io.Writer) !void {
	try stdout.print("\nThis software comes with absolutely no warranty. ", .{});
	try stdout.print("You may redistribute this\nprogram under the terms of the GPL. ", .{});
	try stdout.print("(See the file COPYING in the source tree.)\n\n", .{});
}

fn printControls(stdout: *std.Io.Writer) !void {
	try stdout.print(
		\\Keys:
		\\q:        quit
		\\x:        play the next track
		\\z:        play the previous track
		\\return:   restart track
		\\1-6       toggle channels
		\\
		\\
		, .{}
	);
}

/// display info about an NSF file
fn nsf_printInfo(stdout: *std.Io.Writer, nsf: *nosefart.struct_nsf_s) !void {
	try stdout.print(
		\\NSF Information:
		\\Song name:       {s}
		\\Artist:          {s}
		\\Copyright:       {s}
		\\Number of Songs: {d}
		\\
		\\
		, .{
			nsf.song_name,
			nsf.artist_name,
			nsf.copyright,
			nsf.num_songs,
		}
	);
}

/// display info about a song
fn nsf_printsonginfo(stdout: *std.Io.Writer, nsf: *nosefart.struct_nsf_s, enabled: [6]bool, current_frame: u32, total_frames: u32) !void {
	_ = enabled; // autofix
	_ = stdout; // autofix
	_ = nsf; // autofix
	_ = current_frame; // autofix
	_ = total_frames; // autofix
	std.debug.print("TODO: printsonginfo", .{}); // TODO
}

fn nsf_displaysonglengths(stdout: *std.Io.Writer, nsf: *nosefart.struct_nsf_s) !void {
	try stdout.print("Approximated Song Lengths:\n", .{});
	try stdout.print("intro frames / seconds | loop frames / seconds\n", .{});
	try stdout.flush();
	
	var i: c_int = 1;
	while (i <= nsf.num_songs): (i += 1) {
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

const AudioKind = struct {
	sample_size: u8, // in bit (currently only U8 and S16 are supported)
	frequency: u31,
};
const AudioBuffer = struct {
	kind: AudioKind,
	data_size: u31, // how much data gets processed each frame… TODO: probably better to refactor this to num_samples?
	buffer_size: u31,
	buffer: []u8,
	pos: u31,
	
	pub fn destroy(self: AudioBuffer, malloc: mem.Allocator) void {
		return malloc.free(self.buffer);
	}
};
fn init_buffer(malloc: mem.Allocator, kind: AudioKind, nsf: *nosefart.struct_nsf_s) !AudioBuffer {
	// less samples per frame at same sample rate → faster playback. Hence this formula.
	const num_samples_each_frame = kind.frequency / nsf.playback_rate;
	
	const sampleSize = kind.sample_size / 8;
	const dataSize: u31 = @intCast(sampleSize * num_samples_each_frame);
	const bufferSize = sampleSize * @divCeil(kind.frequency, 10); // ~100ms
	return AudioBuffer{
		.kind = kind,
		.data_size = dataSize,
		.buffer_size = bufferSize,
		.buffer = try malloc.alloc(u8, bufferSize),
		.pos = 0,
	};
}

fn init_sdl(stderr: *std.Io.Writer, kind: AudioKind) !*sdl.struct_SDL_AudioStream {
	if(!sdl.SDL_Init(sdl.SDL_INIT_AUDIO)) {
		try stderr.print("SDL_Init(): {s}\n", .{sdl.SDL_GetError()});
		defer stderr.flush() catch {};
		return error.cannotInitSDL;
	}
	
	const wanted = sdl.SDL_AudioSpec{
		.format = if (kind.sample_size == 8)
				sdl.SDL_AUDIO_U8
			else if (kind.sample_size == 16)
				sdl.SDL_AUDIO_S16
			else {
				try stderr.print("Bad sample depth: {d}\n", .{kind.sample_size});
				return error.badSampleDepth;
			},
		.freq = kind.frequency,
		.channels = 1,
	};
	
	const maybeStream = sdl.SDL_OpenAudioDeviceStream(
		sdl.SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK,
		&wanted,
		null,
		null,
	);
	if (maybeStream) |stream|  {
		if (sdl.SDL_ResumeAudioStreamDevice(stream)) {
			return stream;
		} else {
			return error.couldNotPauseAudioStream;
		}
	} else {
		try stderr.print("SDL_OpenAudioDeviceStream(): {s}\n", .{sdl.SDL_GetError()});
		return error.couldNotOpenSDLDeviceStream;
	}
}

/// this is going to get run when a track starts and all channels start out
/// enabled, so just turn off the right ones
fn sync_channels(enabled: [6]bool, nsf: *nosefart.struct_nsf_s) !void {
	for (0..6) |channel| {
		if (nosefart.nsf_setchan(nsf, @intCast(channel), enabled[channel]) == -1) {
			return error.couldNotSetChannel;
		}
	}
}

fn setup_song(stdout: *std.Io.Writer, enabled: [6]bool, nsf: *nosefart.struct_nsf_s, kind: AudioKind) !void {
	try nsf_printsonginfo(stdout, nsf, enabled, 0, 0);
	if (nosefart.nsf_playtrack(
		nsf,
		nsf.current_song,
		kind.frequency,
		kind.sample_size,
	) == -1) {
		return error.couldNotPlayTrack;
	}
	try sync_channels(enabled, nsf);
}

fn play(
	stdout: *std.Io.Writer,
	stderr: *std.Io.Writer,
	stream: *sdl.struct_SDL_AudioStream,
	filename: []const u8,
	nsf: *nosefart.struct_nsf_s,
	buffer: *AudioBuffer,
	track: u8,
	enabled: [6]bool,
	doautocalc: bool,
	reps: u32,
	starting_frame: u32,
	limit_frames: u32,
) !void {
	_ = filename; // autofix
	_ = doautocalc; // autofix
	_ = reps; // autofix
	var frames: u32 = 0;
	
	// determine which track to play
	if (track > nsf.num_songs or track == 0) {
		nsf.current_song = nsf.start_song;
		try stderr.print("track {d} out of range, playing track {d}\n", .{track, nsf.current_song});
		try stderr.flush();
	} else {
		nsf.current_song = track;
	}
	
	// display file information
	try setup_song(stdout,  enabled, nsf, buffer.kind);
	// TODO: setup_term()
	
	while (true) {
		nosefart.nsf_frame(nsf);
		frames += 1;
		
		// don't waste time if skipping frames (this check speeds it up a lot)
		if (frames >= starting_frame) {
			nosefart.apu_process(
				buffer.buffer[buffer.pos..].ptr,
				buffer.data_size / (buffer.kind.sample_size / 8),
			);
		}
		
		buffer.pos += buffer.data_size;
		
		if (buffer.pos >= buffer.buffer.len) {
			if (frames >= starting_frame) { // skipping audio…
				const queuesize: u31 = @intCast(stream.GetAudioStreamQueued());
				_ = stream.PutAudioStreamData(buffer.buffer.ptr, buffer.pos);
				sdl.SDL_Delay(1000 * queuesize / (buffer.kind.frequency * buffer.kind.sample_size / 8) / 4);
				try nsf_printsonginfo(stdout, nsf, enabled, frames, limit_frames);
			}
			
			buffer.pos = 0;
		}
		
		if (limit_frames != 0 and frames >= limit_frames) {
			break;
		}
		
		// TODO: key handling here
	}
}

pub fn main(init: std.process.Init) !void {
	// stdout/stderr prep
	var stdout_buffer: [1024]u8 = undefined;
	var stdout_writer = Writer.init(
		std.Io.File.stdout(),
		init.io,
		&stdout_buffer
	);
	const stdout = &stdout_writer.interface;
	var stderr_buffer: [1024]u8 = undefined;
	var stderr_writer = Writer.init(
		std.Io.File.stderr(),
		init.io,
		&stderr_buffer
	);
	const stderr = &stderr_writer.interface;
	defer stderr.flush() catch {};
	defer stdout.flush() catch {};
	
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
	var audioKind: AudioKind = .{
		.sample_size = 8,
		.frequency = 441000,
	};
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
				audioKind.frequency = try std.fmt.parseInt(u31, arg.value.?, 10);
				std.debug.print("set frequency to {d}\n", .{audioKind.frequency});
			},
			'B' => {
				audioKind.sample_size = try std.fmt.parseInt(u8, arg.value.?, 10);
				std.debug.print("set bit depth to {d}\n", .{audioKind.sample_size});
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
		var nsf: *nosefart.struct_nsf_s = if (nosefart.nsf_load(@ptrCast(fp), null, 0).? orelse error.unableToLoadNSF) |nsf| nsf else |err| {
			try stderr.print("Error opening \"{s}\"\n", .{fp});
			return err;
		};
		defer nosefart.nsf_free(@ptrCast(&nsf));
		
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
		
		if (dumpwav) {
			return; // TODO: wav dumping here
		}
		
		try printControls(stdout);
		try nsf_printInfo(stdout, nsf);
		
		var buffer = try init_buffer(init.gpa, audioKind, nsf);
		defer buffer.destroy(init.gpa);
		
		const stream = try init_sdl(stderr, audioKind);
		defer {
			sdl.SDL_DestroyAudioStream(stream);
			sdl.SDL_Quit();
		}
		
		try play(
			stdout,
			stderr,
			stream,
			fp,
			nsf,
			&buffer,
			track,
			enabled,
			doautocalc,
			reps,
			starting_frame,
			limit_frames,
		);
	} else {
		try printHelp(stdout);
		return;
	}
}
