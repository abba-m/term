const std = @import("std");
const Io = std.Io;

fn ctrl_key(key: u8) u32 {
    return (key) & 0x1f;
}

// const term = @import("term");

// *** data ***/

const EditorConfig = struct {
    termios: std.posix.termios = undefined,
    screen_rows: u16,
    screen_cols: u16,
};

var editorState: EditorConfig = EditorConfig{ .screen_cols = 0, .screen_rows = 0 };

// *** terminal ***/

fn enableRawMode(term: std.posix.termios) !void {
    var raw = term;
    // disable canonical mode (line buffering) and echo
    raw.lflag.ICANON = false;
    raw.lflag.ECHO = false;

    // disable signal handling (Ctrl-C)
    raw.lflag.ISIG = false;

    // disable (Ctrl-V)
    raw.lflag.IEXTEN = false;

    // disable (Ctrl-S) & (Ctrl-Q)
    raw.iflag.IXON = false;

    // disable (Ctrl-M)
    raw.iflag.ICRNL = false;

    // disable all misc flags
    raw.iflag.BRKINT = false;
    raw.iflag.INPCK = false;
    raw.iflag.ISTRIP = false;

    // turn off all output processing
    raw.oflag.OPOST = false;

    // TODO:
    // raw.cc[@backingInt(std.posix.V.MIN)] = 0;
    // raw.cc[@backingInt(std.posix.V.TIME)] = 1;

    // run update
    try std.posix.tcsetattr(std.posix.STDIN_FILENO, .FLUSH, raw);

    std.debug.print("Raw mode is set!\r\n", .{});
}

fn editorReadKey() u8 {
    var buf: [1]u8 = undefined;
    _ = std.posix.read(std.posix.STDIN_FILENO, &buf) catch |e| {
        std.debug.print("EditorReadKeyErr: {}\n", .{e});
    };

    return buf[0];
}

fn getWindowSize(rows: *u16, cols: *u16) void {
    var winsize: std.posix.winsize = .{
        .row = 0,
        .col = 0,
        .xpixel = 0,
        .ypixel = 0,
    };
    const err = std.posix.system.ioctl(std.posix.STDOUT_FILENO, std.posix.T.IOCGWINSZ, @intFromPtr(&winsize));

    if (std.posix.errno(err) == .SUCCESS) {
        rows.* = winsize.row;
        cols.* = winsize.col;
        std.debug.print("Rows: {d}, Cols: {d}\n", .{ winsize.row, winsize.col });
    } else {
        std.debug.print("Failed to get terminal size\n", .{});
    }
}

// *** output ***

fn editorDrawRow(writer: *std.Io.Writer) void {
    for (0..editorState.screen_cols) |_| {
        writer.print("~\r\n", .{}) catch |e| {
            std.debug.print("EditorDrawRow: {}\n", .{e});
        };
        // writer.flush() catch |e| {
        //     std.debug.print("EditorDrawRow: {}\n", .{e});
        // };
    }
}

fn editorRefreshScreen(writer: *std.Io.Writer) void {
    writer.print("\x1b[2J", .{}) catch |e| {
        std.debug.print("EditorClearScreenErr: {}\n", .{e});
    };
    writer.print("\x1b[H", .{}) catch |e| {
        std.debug.print("EditorClearScreenErr: {}\n", .{e});
    };

    // editorDrawRow(writer);
    for (0..editorState.screen_cols) |_| {
        writer.print("~\r\n", .{}) catch |e| {
            std.debug.print("EditorDrawRow: {}\n", .{e});
        };
    }

    writer.print("\x1b[H", .{}) catch |e| {
        std.debug.print("EditorClearScreenErr: {}\n", .{e});
    };

    writer.flush() catch |e| {
        std.debug.print("EditorClearScreenErr: {}\n", .{e});
    };
}

// *** input ***

fn editorProcessKey(writer: *std.Io.Writer) void {
    const c = editorReadKey();

    switch (c) {
        ctrl_key('q') => {
            editorRefreshScreen(writer);
            std.process.exit(0);
        },
        else => {},
    }
}

// *** init ***/

fn initEditor() void {
    // TODO:
    // [cleanup] init editor state here and return from func

    getWindowSize(&editorState.screen_rows, &editorState.screen_cols);
}

pub fn main(init: std.process.Init) !void {
    // In order to do I/O operations need an `Io` instance.
    const io = init.io;

    // Stdout is for the actual output of your application, for example if you
    // are implementing gzip, then only the compressed bytes should be sent to
    // stdout, not any debugging messages.
    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout_writer = &stdout_file_writer.interface;

    const orig = try std.posix.tcgetattr(std.posix.STDIN_FILENO);
    // INIT
    try enableRawMode(orig);
    initEditor();

    defer {
        std.posix.tcsetattr(std.posix.STDIN_FILENO, .FLUSH, orig) catch |err| {
            std.debug.print("Normal mode restore failed: {}\r\n", .{err});
        };
        std.debug.print("Raw mode is cleared!!\r\n", .{});
    }

    while (true) {
        editorRefreshScreen(stdout_writer);
        editorDrawRow(stdout_writer);
        editorProcessKey(stdout_writer);
    }
}

test "simple test" {
    const gpa = std.testing.allocator;
    var list: std.ArrayList(i32) = .empty;
    defer list.deinit(gpa); // Try commenting this out and see if zig detects the memory leak!
    try list.append(gpa, 42);
    try std.testing.expectEqual(@as(i32, 42), list.pop());
}

test "fuzz example" {
    try std.testing.fuzz({}, testOne, .{});
}

fn testOne(context: void, smith: *std.testing.Smith) !void {
    _ = context;
    // Try passing `--fuzz` to `zig build test` and see if it manages to fail this test case!

    const gpa = std.testing.allocator;
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(gpa);
    while (!smith.eos()) switch (smith.value(enum { add_data, dup_data })) {
        .add_data => {
            const slice = try list.addManyAsSlice(gpa, smith.value(u4));
            smith.bytes(slice);
        },
        .dup_data => {
            if (list.items.len == 0) continue;
            if (list.items.len > std.math.maxInt(u32)) return error.SkipZigTest;
            const len = smith.valueRangeAtMost(u32, 1, @min(32, list.items.len));
            const off = smith.valueRangeAtMost(u32, 0, @intCast(list.items.len - len));
            try list.appendSlice(gpa, list.items[off..][0..len]);
            try std.testing.expectEqualSlices(
                u8,
                list.items[off..][0..len],
                list.items[list.items.len - len ..],
            );
        },
    };
}
