const std = @import("std");
const Config = @import("config.zig");
const ExecutionRequest = @import("execution.zig").ExecutionRequest;

const vaxis = @import("vaxis");
const vxfw = vaxis.vxfw;


const Event = union(enum) {
    key_press: vaxis.Key,
    mouse: vaxis.Mouse,
    winsize: vaxis.Winsize,
};

fn sliceToRequest(allocator: std.mem.Allocator, slice: []const u8) !?ExecutionRequest {
    if(slice.len == 0) return null;

    var index: usize = 0;
    while(index < slice.len and std.ascii.isWhitespace(slice[index])) : (index += 1) { }

    if(slice.len == index) return null;
    const prefix_start = index;
    while(index < slice.len and !std.ascii.isWhitespace(slice[index])) : (index += 1) { }

    const prefix = try allocator.alloc(u8, index - prefix_start);

    @memcpy(prefix, slice[prefix_start..index]);

    var input: ExecutionRequest = .{
        .prefix = prefix,
        .argument = null,
    };

    while(index < slice.len and std.ascii.isWhitespace(slice[index])) : (index += 1) { }
    if(index == slice.len) return input;

    const argument = try allocator.alloc(u8, slice.len - index);
    @memcpy(argument, slice[index..]);

    input.argument = argument;

    return input;
}

pub fn prompt(allocator: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map, config: *const Config) !?ExecutionRequest {
    _ = config;
    
    var buffer: [1024]u8 = undefined;
    var tty = try vaxis.Tty.init(io, &buffer);
    defer tty.deinit();

    // Use a buffered writer for better performance. There are a lot of writes
    // in the render loop and this can have a significant savings
    const writer = tty.writer();

    // Initialize Vaxis
    var vx = try vaxis.init(io, allocator, environ, .{
        .kitty_keyboard_flags = .{ .report_events = true },
    });

    defer vx.deinit(allocator, tty.writer());

    var loop: vaxis.Loop(Event) = .init(io, &tty, &vx);

    // Start the read loop. This puts the terminal in raw mode and begins
    // reading user input
    try loop.start();
    defer loop.stop();

    // Optionally enter the alternate screen
    try vx.enterAltScreen(writer);
   
    // init our text input widget. The text input widget needs an allocator to
    // store the contents of the input
    var text_input = vaxis.widgets.TextInput.init(allocator);
    defer text_input.deinit();

    try vx.setMouseMode(writer, false);

    try writer.flush();
    // Sends queries to terminal to detect certain features. This should
    // _always_ be called, but is left to the application to decide when
    try vx.queryTerminal(tty.writer(), .fromSeconds(1)); 

    while(true) {
        // nextEvent blocks until an event is in the queue
        const event = try loop.nextEvent();
        switch (event) {
            .key_press => |key| {
                if (key.matches('c', .{ .ctrl = true }) or key.matches(vaxis.Key.escape, .{} )) break;

                const enter_with_ctrl = key.matches(vaxis.Key.enter, .{ .ctrl = true });
                const enter = key.matches(vaxis.Key.enter, .{ .ctrl = true });

                if (enter or enter_with_ctrl) {
                    const slice = try text_input.toOwnedSlice();
                    defer allocator.free(slice);

                    var request = try sliceToRequest(allocator, slice);
                    
                    if(request != null) request.?.ctrl = enter_with_ctrl;
                    return request;
                }
                try text_input.update(.{ .key_press = key });
            },

            .winsize => |ws| try vx.resize(allocator, tty.writer(), ws),
            else => {},
        }

        const win = vx.window();
        
        win.clear();

        // Don't render if screen is too small
        if(win.width < 5 or win.height < 3) {
            try vx.render(writer);
            try writer.flush();
        }

        const prefix = ">> ";
        const input_container_window = win.child(.{
            .x_off = 0,// win.width / 2 - 20,
            .y_off = 0,//win.height / 2 - 3,
            .width = win.width ,
            .height = 3,
            .border = .{
                .where = .all,
                //.style = style,
            },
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

        text_input.draw(input_window);

        try vx.render(writer);
        try writer.flush();
    }

    return null;
}
