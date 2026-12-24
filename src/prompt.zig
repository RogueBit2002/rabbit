const std = @import("std");
const vaxis = @import("vaxis");

pub fn ExecutionRequest(comptime T: type) type {
    return struct {
        id: T,
        argument: ?[]const u8
    };
}

pub const ArgumentRequirement = enum(u8) {
    none,
    optional,
    required
};

// An entry does not own the trigger
pub fn Entry(comptime T: type) type {
    return struct {
        id: T,
        trigger: []const u8,
        argument: ArgumentRequirement
    };
}

const TUI_Event = union(enum) {
    key_press: vaxis.Key,
    mouse: vaxis.Mouse,
    winsize: vaxis.Winsize,
    paste: []const u8,
};

pub fn query(comptime T: type, allocator: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map, entries: []const Entry(T)) !?ExecutionRequest(T) {
    var buffer: [1024]u8 = undefined;
    var tty = try vaxis.Tty.init(io, &buffer);
    defer tty.deinit();

    const writer = tty.writer();

    var vx = try vaxis.init(io, allocator, environ, .{
        .kitty_keyboard_flags = .{ .report_events = true },
    });


    defer vx.deinit(allocator, tty.writer());

    var loop: vaxis.Loop(TUI_Event) = .init(io, &tty, &vx);

    try loop.start();
    defer loop.stop();

    try vx.enterAltScreen(writer);
 
    vx.setPasteAllocator(allocator);
    try vx.setBracketedPaste(writer, true);
    
    try vx.setMouseMode(writer, false);
    try writer.flush();
    try vx.queryTerminal(tty.writer(), .fromSeconds(1)); 
    
    var cmd_input = vaxis.widgets.TextInput.init(allocator);
    defer cmd_input.deinit();


    while(true) {
        const event = try loop.nextEvent();
        switch (event) {
            .key_press => |key| {
                if (key.matches(vaxis.Key.escape, .{} )) return null;
                if (key.matches(vaxis.Key.backspace, .{ .ctrl = true })) cmd_input.clearAndFree()
                else if(key.matches(vaxis.Key.backspace, .{ })) try cmd_input.update(.{ .key_press = key })
                else if(key.text) |_| {
                    try cmd_input.update(.{ .key_press = key });
                }

                const buff = try allocator.alloc(u8, cmd_input.byteOffsetToCursor());
                defer allocator.free(buff);

                const s = cmd_input.sliceToCursor(buff);
                
                for(entries) |entry| {
                    if(std.mem.eql(u8, entry.trigger, s)) {
                        return null;
                    }
                }
            },
            .winsize => |ws| try vx.resize(allocator, tty.writer(), ws),
            .paste => |text| {
                vx.pasteAllocator().?.free(text);
            },
            else => {},
        }

        const win = vx.window();
        
        win.clear();

        // Don't render if screen is too small
        if(win.width < 5 or win.height < 3) {
            _ = win.print(&.{
                .{ .text = "Terminal too small" }
            }, .{});

            try vx.render(writer);
            try writer.flush();
        }

        const prefix = ">> ";
        const input_container_window = win.child(.{
            .x_off = 0,
            .y_off = win.height-1,
            .width = win.width ,
            .height = 1,
        });

        const input_window = input_container_window.child(.{
            .x_off = prefix.len,
            .y_off = 0,
            .width = input_container_window.width -  @as(u16, @intCast(prefix.len)),
            .height = 3,
        });

        _ = input_container_window.print(&.{
            .{ .text = prefix },
        }, .{});

        cmd_input.draw(input_window);

        try vx.render(writer);
        try writer.flush();
    }

    return null;
}
