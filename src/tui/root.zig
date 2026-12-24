const std = @import("std");
const vaxis = @import("vaxis");

pub fn Command(comptime T: type) type {
    return struct {
        id: T,
        sequence: []const u8,
        argument: ArgumentRequirement
    };
}

pub fn Result(comptime T: type) type {
    return struct {
        id: T,
        argument: ?[]const u8,

        pub fn deinit(self: *const @This(), allocator: std.mem.Allocator) void {
            if(self.argument) |arg| allocator.free(arg);
        }
    };
}

pub const ArgumentRequirement = enum(u8) {
    none,
    optional,
    required
};

const Event = union(enum) {
    key_press: vaxis.Key,
    mouse: vaxis.Mouse,
    winsize: vaxis.Winsize,
    paste: []const u8,
};

fn State(comptime T: type) type {
    return union(enum) {
        sequence,
        argument: struct { id: T }
    };
}

pub fn query(comptime T: type, allocator: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map, commands: []const Command(T)) !?Result(T) {
    var buffer: [1024]u8 = undefined;
    var tty = try vaxis.Tty.init(io, &buffer);
    defer tty.deinit();

    const writer = tty.writer();

    var vx = try vaxis.init(io, allocator, environ, .{
        .kitty_keyboard_flags = .{ .report_events = true },
    });

    defer vx.deinit(allocator, writer);

    var loop: vaxis.Loop(Event) = .init(io, &tty, &vx);

    try loop.start();
    defer loop.stop();

    try vx.enterAltScreen(writer);
 
    vx.setPasteAllocator(allocator);
    try vx.setBracketedPaste(writer, true);
    
    try vx.setMouseMode(writer, false);
    try writer.flush();
    try vx.queryTerminal(writer, .fromSeconds(1)); 
    
    
    var input = vaxis.widgets.TextInput.init(allocator);
    defer input.deinit();

    var state: State(T) = .sequence;

    while(true) {
        const event = try loop.nextEvent();
        switch (event) {
            .key_press => |key| press: {
                if(key.matches('c', .{ .ctrl = true })) return null;
                if (key.matches(vaxis.Key.backspace, .{ .ctrl = true })) {
                    input.clearAndFree();
                    break :press;
                }

                switch(state) {
                    .sequence => { 
                        if (key.matches(vaxis.Key.escape, .{} )) return null;
                        if(key.matches(vaxis.Key.backspace, .{ }))
                            input.clearAndFree()
                        else if(key.matches(vaxis.Key.backspace, .{ }) or key.text != null)
                            try input.update(.{ .key_press = key });

                        const buff = try allocator.alloc(u8, input.byteOffsetToCursor());
                        defer allocator.free(buff);

                        const s = input.sliceToCursor(buff);
                
                        for(commands) |command| {
                            if(std.mem.eql(u8, command.sequence, s)) {
                                if(command.argument == .none)
                                    return .{ .id = command.id, .argument = null };

                                state = .{ .argument = .{ .id = command.id } };
                                input.clearAndFree();
                                break :press;
                            }
                        }
                    },

                    .argument => |a| arg: {
                        const id = a.id;
                        if (key.matches(vaxis.Key.escape, .{} )) {
                            state = .sequence;
                            break :arg;
                        }

                        if(!key.matches(vaxis.Key.enter, .{ })) {
                            try input.update(.{ .key_press = key });
                            break :arg;
                        }

                        const requirement: ArgumentRequirement = req: {
                            for(commands) |command|
                                if(id == command.id)
                                    break :req command.argument;
                            unreachable;
                        };

                        if(requirement == .required and input.byteOffsetToCursor() == 0) break :arg;

                        const argument = try input.toOwnedSlice();
                        return .{ .id = id, .argument = if(argument.len == 0) null else argument };
                    }
                }
                            },

            .winsize => |ws| try vx.resize(allocator, tty.writer(), ws),
            .paste => |text| {
                switch(state) {
                    .sequence => { },
                    .argument => try input.insertSliceAtCursor(text)
                }

                vx.pasteAllocator().?.free(text);
            },
            else => {},
        }

        const win = vx.window();
        
        win.clear();

        // Don't render if screen is too small
        if(win.width < 6 or win.height < 3) {
            _ = win.print(&.{
                .{ .text = "Terminal too small" }
            }, .{});

            try vx.render(writer);
            try writer.flush();
        }
        
        const prefix = switch(state) {
            .sequence => "   > ",
            .argument => "arg: ",
        };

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

        input.draw(input_window);

        try vx.render(writer);
        try writer.flush();

    }

}

pub fn deinit() void {

}
