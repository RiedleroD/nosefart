const std = @import("std");
const Writer = std.Io.Writer;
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

fn printHelp(stdout: *Writer) !void {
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

fn printWarranty(stdout: *Writer) !void {
	try stdout.print("\nThis software comes with absolutely no warranty. ", .{});
	try stdout.print("You may redistribute this\nprogram under the terms of the GPL. ", .{});
	try stdout.print("(See the file COPYING in the source tree.)\n\n", .{});
}

fn printControls(stdout: *Writer) !void {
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
fn nsf_printInfo(stdout: *Writer, nsf: *nosefart.struct_nsf_s) !void {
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
fn nsf_printsonginfo(stdout: *Writer, nsf: *nosefart.struct_nsf_s, audio_params: *AudioParams) !void {
	const curtime = nsf.cur_frame / nsf.playback_rate;
	const initial_offset = stdout.end;
	
	const max_line_length_limited: comptime_int =
		comptime "Playing track 255/255, channels 123456, 4294967295/4294967295 sec, 4294967295/4294967295 frames".len;
	const max_line_length_unlimited: comptime_int =
		comptime "Playing track 255/255, channels 123456, 4294967295 sec, 4294967295 frames".len;
	
	var channelrow = "123456".*;
	for (0..6) |i| {
		if (!audio_params.channel_mask[i]) {
			channelrow[i] = '-';
		}
	}
	try stdout.print("Playing track {d}/{d}, channels {s}, {d}", .{
		nsf.current_song,
		nsf.num_songs,
		channelrow,
		curtime,
	});
	const max_line_length: u8 = ret: {
		if (audio_params.limit_frames != 0) {
			const totaltime = audio_params.limit_frames / nsf.playback_rate;
			try stdout.print("/{d} sec, {d}/{d} frames", .{
				totaltime,
				nsf.cur_frame,
				audio_params.limit_frames,
			});
			break :ret max_line_length_limited;
		} else {
			try stdout.print(" sec, {d} frames", .{
				nsf.cur_frame,
			});
			break :ret max_line_length_unlimited;
		}
	};
	
	const amount_written = stdout.end - initial_offset;
	const maybe_still_garbled = max_line_length - amount_written;
	try stdout.splatByteAll(' ', maybe_still_garbled);
	try stdout.print("\r", .{});
	try stdout.flush();
}

fn nsf_displaysonglengths(stdout: *Writer, nsf: *nosefart.struct_nsf_s) !void {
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

fn setup_term() !std.posix.termios {
	const thermos = try std.posix.tcgetattr(std.posix.STDIN_FILENO);
	var termios = thermos;
	
	// disable canonical mode / enable immediate mode
	termios.lflag.ICANON = false;
	// disable auto-echoing stdin (i.e.: user input will not print to the console)
	termios.lflag.ECHO = false;
	
	try std.posix.tcsetattr(std.posix.STDIN_FILENO, .NOW, termios);
	_ = std.os.linux.fcntl(
		std.posix.STDIN_FILENO,
		std.c.F.SETFL, 
		std.os.linux.fcntl(std.posix.STDIN_FILENO, std.c.F.GETFL, 0) | @backingInt(std.os.linux.O{ .NONBLOCK = true }),
	);
	
	return thermos;
}

/// handles keypresses during playback
/// "true" means the user requested to exit
fn nsf_handle_key(
	ichar: u8,
	nsf: *nosefart.struct_nsf_s,
	audio_params: *AudioParams,
	kind: AudioKind,
	stdout: *Writer,
) !bool {
	const char = std.ascii.toLower(ichar);
	
	switch (char) {
		// quit
		'q', std.ascii.control_code.esc => return true,
		// next track
		'x' => {
			if (nsf.current_song >= nsf.num_songs) {
				nsf.current_song = 1;
			} else {
				nsf.current_song += 1;
			}
			
			if (audio_params.doautocalc) {
				audio_params.limit_frames = try autocalc_time(
					nsf,
					nsf.current_song,
					audio_params.repetitions,
				);
			}
			
			try setup_song(stdout, audio_params, nsf, kind);
		},
		// prev track
		'z' => {
			if (nsf.current_song <= 1) {
				nsf.current_song = nsf.num_songs;
			} else {
				nsf.current_song -= 1;
			}
			
			if (audio_params.doautocalc) {
				audio_params.limit_frames = try autocalc_time(
					nsf,
					nsf.current_song,
					audio_params.repetitions,
				);
			}
			
			try setup_song(stdout, audio_params, nsf, kind);
		},
		'\n' => {
			_ = nosefart.nsf_playtrack(nsf, nsf.current_song, kind.frequency, @backingInt(kind.sample_size));
			try sync_channels(audio_params.channel_mask, nsf);
		},
		'1'...'6' => |num| {
			const ch = num - '1';
			const enabled = !audio_params.channel_mask[ch];
			audio_params.channel_mask[ch] = enabled;
			_ = nosefart.nsf_setchan(nsf, ch, enabled);
		},
		else => {},
	}
	return false;
}

const AudioKind = struct {
	sample_size: enum (u8) {
		U8 = 8,
		S16 = 16,
		
		pub fn bytes(self: @This()) u8 {
			return @backingInt(self) / 8;
		}
	},
	frequency: u31,
	
	pub fn bytes_per_second(self: AudioKind) u32 {
		return self.sample_size.bytes() * self.frequency;
	}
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
	
	const sampleSize = kind.sample_size.bytes();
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

fn init_sdl(stderr: *Writer, kind: AudioKind) !*sdl.struct_SDL_AudioStream {
	if(!sdl.SDL_Init(sdl.SDL_INIT_AUDIO)) {
		try stderr.print("SDL_Init(): {s}\n", .{sdl.SDL_GetError()});
		defer stderr.flush() catch {};
		return error.cannotInitSDL;
	}
	
	const wanted = sdl.SDL_AudioSpec{
		.format = switch(kind.sample_size) {
			.U8 => sdl.SDL_AUDIO_U8,
			.S16 => sdl.SDL_AUDIO_S16,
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
fn sync_channels(channel_mask: [6]bool, nsf: *nosefart.struct_nsf_s) !void {
	for (0..6) |channel| {
		if (nosefart.nsf_setchan(nsf, @intCast(channel), channel_mask[channel]) == -1) {
			return error.couldNotSetChannel;
		}
	}
}

fn autocalc_time(nsf: *nosefart.struct_nsf_s, track: u8, repetitions: u32) !u32 {
	const playback_time = nosefart.nsf_calc_time(track, nsf, 0);
	if (playback_time == null) {
		return error.unableTAutocalcPlayback;
	}
	return playback_time.*.intro_frames + repetitions * playback_time.*.loop_frames;
}

fn setup_song(stdout: *Writer, audio_params: *AudioParams, nsf: *nosefart.struct_nsf_s, kind: AudioKind) !void {
	try nsf_printsonginfo(stdout, nsf, audio_params);
	if (nosefart.nsf_playtrack(
		nsf,
		nsf.current_song,
		kind.frequency,
		@backingInt(kind.sample_size),
	) == -1) {
		return error.couldNotPlayTrack;
	}
	try sync_channels(audio_params.channel_mask, nsf);
}

fn play(
	stdout: *Writer,
	stream: *sdl.struct_SDL_AudioStream,
	nsf: *nosefart.struct_nsf_s,
	buffer: *AudioBuffer,
	audio_params: *AudioParams,
) !void {
	// display file information
	try setup_song(stdout,  audio_params, nsf, buffer.kind);
	
	// configure terminal to use immediate mode
	const thermos = try setup_term();
	defer std.posix.tcsetattr(std.posix.STDIN_FILENO, .NOW, thermos) catch {};
	
	// main audio loop
	mainloop: while (true) {
		nosefart.nsf_frame(nsf);
		
		// don't waste time if skipping frames (this check speeds it up a lot)
		if (nsf.cur_frame >= audio_params.starting_frame) {
			nosefart.apu_process(
				buffer.buffer[buffer.pos..].ptr,
				buffer.data_size / buffer.kind.sample_size.bytes(),
			);
		}
		
		buffer.pos += buffer.data_size;
		
		if (buffer.pos >= (buffer.buffer.len - buffer.data_size)) {
			if (nsf.cur_frame >= audio_params.starting_frame) { // skipping audio…
				try nsf_printsonginfo(stdout, nsf, audio_params);
				const queuesize: u31 = @intCast(stream.GetAudioStreamQueued());
				_ = stream.PutAudioStreamData(buffer.buffer.ptr, buffer.pos);
				sdl.SDL_Delay(1000 * queuesize / buffer.kind.bytes_per_second());
			}
			
			buffer.pos = 0;
		}
		
		if (audio_params.limit_frames != 0 and nsf.cur_frame >= audio_params.limit_frames) {
			break;
		}
		
		var ckey: [1]u8 = .{0};
		const readc = std.posix.read(std.posix.STDIN_FILENO, &ckey) catch |err| fast: {
			if (err == error.WouldBlock) { // this just means no input happened
				break :fast 0;
			}
			if (err == error.InputOutput) { // happens on ctrl+C during SDL_Delay
				return; // no newline nor flush, just flee immediately
			}
			return err;
		};
		switch (readc) {
			0 => {},
			1 => {
				if (try nsf_handle_key(
					ckey[0],
					nsf,
					audio_params,
					buffer.kind,
					stdout,
				)) {
					break :mainloop;
				}
			},
			else => unreachable,
		}
	}
	
	try stdout.print("\n", .{});
	try stdout.flush();
}

const wav_header_s = extern struct {
	containerstr: [4]u8 = "RIFF".*,
	filesize: u32,
	formatstr: [8]u8 = "WAVEfmt ".*,
	fmtsize: u32,
	audiofmt: u16 = 1, // PCM
	channels: u16 = 1,
	samprate: u32,
	byterate: u32,
	blockalign: u16,
	bitspersample: u16,
	datastr: [4]u8 = "data".*,
	datasize: u32,
};
fn dump(f: *std.Io.File.Writer, nsf: *nosefart.struct_nsf_s, buffer: *AudioBuffer, audio_params: AudioParams) !void {
	var size: u32 = 0;
	
	_ = nosefart.nsf_playtrack(nsf, nsf.current_song, buffer.kind.frequency, @backingInt(buffer.kind.sample_size));
	try sync_channels(audio_params.channel_mask, nsf);
	
	try f.seekToUnbuffered(@sizeOf(wav_header_s));
	
	while (true) {
		nosefart.nsf_frame(nsf);
		nosefart.apu_process(buffer.buffer.ptr + buffer.pos, buffer.data_size / buffer.kind.sample_size.bytes());
		buffer.pos += buffer.data_size;
		
		if (buffer.pos >= (buffer.buffer.len - buffer.data_size)) {
			try f.interface.writeAll(buffer.buffer[0..buffer.pos]);
			size += buffer.pos;
			buffer.pos = 0;
		}
		
		if (nsf.cur_frame >= audio_params.limit_frames) {
			try f.end();
			break;
		}
	}
	try f.seekToUnbuffered(0);
	try f.interface.writeStruct(
		wav_header_s{
			.filesize = size
				+ @sizeOf(wav_header_s)
				- @bitOffsetOf(wav_header_s, "formatstr"),
			.fmtsize = 16, // TODO: what is this?
			.samprate = buffer.kind.frequency,
			.byterate = buffer.kind.bytes_per_second(),
			.blockalign = buffer.kind.sample_size.bytes(),
			.bitspersample = @backingInt(buffer.kind.sample_size),
			.datasize = size,
		},
		.little, // TODO: double-check this
	);
}

const AudioParams = struct {
	doautocalc: bool,
	repetitions: u32,
	starting_frame: u32,
	limit_frames: u32,
	channel_mask: [6]bool,
};

pub fn main(init: std.process.Init) !void {
	// stdout/stderr prep
	var stdout_buffer: [1024]u8 = undefined;
	var stdout_writer = std.Io.File.Writer.init(
		std.Io.File.stdout(),
		init.io,
		&stdout_buffer
	);
	const stdout = &stdout_writer.interface;
	var stderr_buffer: [1024]u8 = undefined;
	var stderr_writer = std.Io.File.Writer.init(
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
	var audio_params = AudioParams{
		.channel_mask = @splat(true),
		.limit_frames = 0,
		.starting_frame = 0,
		.repetitions = 0,
		.doautocalc = false,
	};
	var start_track: u8 = 1;
	var track_set: bool = false;
	var audioKind: AudioKind = .{
		.sample_size = .U8,
		.frequency = 44100,
	};
	var speed_multiplier: f32 = 1;
	var just_print_info: u8 = 0;
	var limit_time: u32 = 0;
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
				const verstring = std.fmt.comptimePrint(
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
				try stdout.print(verstring, .{});
				return;
			},
			'1'...'6' => |ch| {
				audio_params.channel_mask[ch - '1'] = false;
				std.debug.print("disabled channel {c}\n", .{ch});
			},
			't' => {
				start_track = try std.fmt.parseInt(u8, arg.value.?, 10);
				track_set = true;
				std.debug.print("selected track {d}\n", .{start_track});
			},
			'f' => {
				audioKind.frequency = try std.fmt.parseInt(u31, arg.value.?, 10);
				std.debug.print("set frequency to {d}\n", .{audioKind.frequency});
			},
			'B' => {
				const samp = try std.fmt.parseInt(u8, arg.value.?, 10);
				std.debug.print("set bit depth to {d}\n", .{samp});
				audioKind.sample_size = switch(samp) {
					8 => .U8,
					16 => .S16,
					else => {
						try stderr.print("Bad sample depth: {d}\n", .{samp});
						return error.badSampleDepth;
					},
				};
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
				audio_params.doautocalc = false;
				audio_params.limit_frames = 0;
				std.debug.print("set time limit to {d}\n", .{limit_time});
			},
			'r' => {
				audio_params.limit_frames = try std.fmt.parseInt(u32, arg.value.?, 10);
				audio_params.doautocalc = false;
				limit_time = 0;
				std.debug.print("set frame limit to {d}\n", .{audio_params.limit_frames});
			},
			'b' => {
				audio_params.starting_frame = try std.fmt.parseInt(u32, arg.value.?, 10);
				std.debug.print("set starting frame to {d}\n", .{audio_params.starting_frame});
			},
			'a' => {
				audio_params.repetitions = try std.fmt.parseInt(u32, arg.value.?, 10);
				audio_params.doautocalc = true;
				limit_time = 0;
				audio_params.limit_frames = 0;
				std.debug.print("set autocalc to {d} repetitions\n", .{audio_params.repetitions});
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
		
		if (audio_params.doautocalc) {
			audio_params.limit_frames = try autocalc_time(
				nsf,
				start_track,
				audio_params.repetitions,
			);
			std.debug.print("autocalc: limiting to {d} frames", .{audio_params.limit_frames});
		}
		
		if (speed_multiplier != 1) {
			if (speed_multiplier <= 0) {
				return error.speedMustBeLargerThan0;
			}
			const rate: f32 = @floatFromInt(nsf.*.playback_rate);
			nsf.*.playback_rate = @intFromFloat(rate * speed_multiplier);
		}
		
		if (limit_time != 0) {
			audio_params.limit_frames = limit_time * nsf.*.playback_rate;
		}
		
		// determine which track to play
		if (track_set) {
			if (start_track > nsf.num_songs or start_track == 0) {
				nsf.current_song = nsf.start_song;
				try stderr.print("track {d} out of range, playing track {d}\n", .{start_track, nsf.current_song});
				try stderr.flush();
			} else {
				nsf.current_song = start_track;
			}
		} else {
			nsf.current_song = nsf.start_song;
		}
		
		var buffer = try init_buffer(init.gpa, audioKind, nsf);
		defer buffer.destroy(init.gpa);
		
		if (dumpwav) {
			// safety limit of 2 minutes
			if (audio_params.limit_frames == 0) {
				audio_params.limit_frames = 120 * nsf.playback_rate;
			}
			const cwd = std.Io.Dir.cwd();
			const d = cwd.createDirPathOpen(init.io, dumpwavdir.?, .{}) catch |err| ret: {
				if (err != error.PathAlreadyExists) {
					return err;
				}
				break :ret try cwd.openDir(init.io, dumpwavdir.?, .{});
			};
			defer d.close(init.io);
			if (track_set) {
				nsf.num_songs = start_track; // technically supposed to be const but whatever
			} else {
				nsf.current_song = 1;
			}
			var sevenBuf: [7]u8 = undefined;
			var kibiBuf: [1024]u8 = undefined;
			while (nsf.current_song <= nsf.num_songs): (nsf.current_song += 1) {
				const dumpfilename = try std.mem.print(&sevenBuf, "{d}.wav", .{nsf.current_song});
				const f = try d.createFile(init.io, dumpfilename, .{});
				defer f.close(init.io);
				var fw = f.writer(init.io, &kibiBuf);
				defer fw.interface.flush() catch {};
				dump(&fw, nsf, &buffer, audio_params) catch |err| {
					d.deleteFile(init.io, dumpfilename) catch {};
					return err;
				};
			}
			return;
		}
		
		try printControls(stdout);
		try nsf_printInfo(stdout, nsf);
		try stdout.flush();
		
		const stream = try init_sdl(stderr, audioKind);
		defer {
			sdl.SDL_DestroyAudioStream(stream);
			sdl.SDL_Quit();
		}
		
		try play(
			stdout,
			stream,
			nsf,
			&buffer,
			&audio_params,
		);
	} else {
		try printHelp(stdout);
		return;
	}
}
