const std = @import("std");
const Io = std.Io;

const toml = @import("toml");
const clap = @import("clap");

const Config = @import("config.zig");

pub fn main(init: std.process.Init) !void {
   
    const params = comptime clap.parseParamsComptime(
        \\-h, --help                ???
        \\-c, --config <str>...     Config to use, allows multiple values. New configs override previous
    );

    var param_res = try clap.parse(clap.Help, &params, clap.parsers.default, init.minimal.args, .{
        .diagnostic = null,
        .allocator = init.gpa,
    });

    defer param_res.deinit();

    // Quick and dirty way to load and merge the config files
    const config = blk: {
        if(param_res.args.config.len == 0) {
            const defaultConfigLocation = try getDefaultConfigLocationAlloc(init.gpa, init.environ_map);
            defer init.gpa.free(defaultConfigLocation);

            break :blk try Config.fromFile(init.gpa, init.io, defaultConfigLocation);
        }

        var config: ?Config = null;
        for(param_res.args.config) |path| {
            const c: Config = Config.fromFile(init.gpa, init.io, path) catch continue;

            if(config == null) {
                config = c;
                continue;
            }

            const oc = config.?;
                
            defer c.deinit();

            config = Config.merge(init.gpa, &oc, &c) catch continue;
            oc.deinit();
        }

        break :blk config orelse return error.InvalidConfig;
    };
    
    defer config.deinit();

    try execute(init.gpa, init.io, &config, "gg", "penguin");
}

fn getDefaultConfigLocationAlloc(allocator: std.mem.Allocator, environ_map: *std.process.Environ.Map) ![]const u8 {
    const xdg_config_home = environ_map.get("XDG_CONFIG_HOME");
    const home = environ_map.get("HOME");

    const config_home = xdg_config_home orelse
    try std.fmt.allocPrint(allocator, "{s}/.config", .{home orelse return error.HomeNotFound});

    defer if (xdg_config_home == null) allocator.free(config_home);

    return try std.fmt.allocPrint(
        allocator,
        "{s}/rabbit/config.toml",
        .{config_home},
    );
}

fn execute(allocator: std.mem.Allocator, io: std.Io, config: *const Config, command: []const u8, argument: ?[]const u8)
    (std.process.ReplaceError || error{ NotFound, MissingArgument, ArgumentNotNeeded })!void {
    const module = config.getModuleByPrefix(command) orelse return error.NotFound;
    
    switch(module.argument) {
        .none => if(argument != null) return error.ArgumentNotNeeded,
        .required => if(argument == null) return error.MissingArgument,
        else => { },
    }

    const pre_hooks = try config.getHooksForModule(allocator, module.id, .pre);
    defer allocator.free(pre_hooks);

    const concurrent_hooks = try config.getHooksForModule(allocator, module.id, .concurrent);
    defer allocator.free(concurrent_hooks);


    const pre_children = try allocator.alloc(?std.process.Child, pre_hooks.len);
    defer allocator.free(pre_children);

    for (pre_hooks, 0..) |hook, i| {
        const child = std.process.spawn(io, .{
            .argv = &.{ "sh", "-c", hook.command, "sh", argument orelse "" },
        }) catch |err| blk: {
            std.debug.print("Problem spawning child {s}\n\t{s}\n", .{ hook.command, @errorName(err) });
            break :blk null;
        };

        pre_children[i] = child;
    }

    for(pre_children) |*child| {
        if(child.*) |_| _ = try child.*.?.wait(io);
    }

    for(concurrent_hooks) |hook| {
        _ = std.process.spawn(io, .{
            .argv = &.{ "sh", "-c", hook.command, "sh", argument orelse "" },
        }) catch |err| {
            std.debug.print("Problem spawning child {s}\n\t{s}\n", .{ hook.command, @errorName(err) });
        };
    }

    return std.process.replace(io, .{
        .argv = &.{ "sh", "-c", module.command, "sh", argument orelse "" },
    });
}
