const std = @import("std");

const toml = @import("toml");
const clap = @import("clap");
const ergoop = @import("ergoop");

const Config = @import("config.zig");

const ActionID = packed struct(u64) {
    _: u64,

    pub fn create(slice: []const u8) @This() {
        return @fromBackingInt(std.hash.XxHash64.hash(0, slice));
    }
};
pub fn main(init: std.process.Init) !void {
   
    const params = comptime clap.parseParamsComptime(
        \\-c, --config <str>...     Config to use, allows multiple values. New configs override previous
        \\-d, --use-defconf         Use the default config file (located at $XDG_CONFIG_HOME/rabbit/config.toml)
    );

    var param_res = try clap.parse(clap.Help, &params, clap.parsers.default, init.minimal.args, .{
        .diagnostic = null,
        .allocator = init.gpa,
    });

    defer param_res.deinit();

    // Quick and dirty way to load and merge the config files
    const config = blk: {
        var config: ?Config = null;
        if(param_res.args.config.len == 0 or param_res.args.@"use-defconf" > 0) {
            const defaultConfigLocation = try getDefaultConfigLocationAlloc(init.gpa, init.environ_map);
            defer init.gpa.free(defaultConfigLocation);

            config = Config.fromFile(init.gpa, init.io, defaultConfigLocation) catch null;
        }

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

    const operations: []ergoop.Operation([]const u8) = try init.gpa.alloc(ergoop.Operation([]const u8), config.bindings.len);
    defer init.gpa.free(operations);

    var operations_list: std.ArrayList(ergoop.Operation([]const u8)) = .empty;
    defer operations_list.deinit(init.gpa);

    outer: for(config.bindings, 0..) |b, i| {
        
        const action = blk: {
            for(config.actions) |*action| {
                if(std.mem.eql(u8, action.id, b.action))
                    break :blk action;
            }

            continue :outer;
        };

        const op = ergoop.Operation([]const u8) {
            .handle =b.action,
            .sequence = b.sequence,
            .argument = switch(action.argument) {
                .none => .none,
                .optional => .optional,
                .required => .required,
            }
        };

        operations[i] = op;
    }

    const result = try ergoop.query([]const u8, init.gpa, init.io, init.environ_map, operations); 
    defer if(result) |r| r.deinit(init.gpa);

    if(result) |r|
        std.debug.print("{}\n", .{ r })
    else
        return;

    execute(init.gpa, init.io, &config, result.?.handle, result.?.argument) catch |err| {
        switch(err) {
            error.NotFound => { std.debug.print("No module found\n", .{}); },
            error.MissingArgument => { std.debug.print("Missing argument\n", .{}); },
            else => { std.debug.print("Unexpected error: {s}\n", .{ @errorName(err) }); }
        }
    };

    // If we reach this something went wrong during execution
    std.process.exit(1);
}

pub fn getDefaultConfigLocationAlloc(allocator: std.mem.Allocator, environ_map: *std.process.Environ.Map) ![]const u8 {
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


pub fn execute(allocator: std.mem.Allocator, io: std.Io, config: *const Config, action_id: []const u8, argument: ?[]const u8) !noreturn {
    _ = allocator;
    const action = blk: {
        
        for(config.actions) |*action|
            if(std.mem.eql(u8, action_id, action.id))
                break :blk action;
        
            return error.NotFound;
    };
   
    if(action.argument == .required and argument == null) return error.MissingArgument;

    //const pre_hooks = try config.getHooksForModule(allocator, action.id, .pre);
    //defer allocator.free(pre_hooks);

    //const concurrent_hooks = try config.getHooksForModule(allocator, action.id, .concurrent);
    //defer allocator.free(concurrent_hooks);

    //const pre_children = try allocator.alloc(?std.process.Child, pre_hooks.len);
    //defer allocator.free(pre_children);

    var wcmd = [_][]const u8 {
        "sh",
        "-c",
        "",
        "sh",
        if(action.argument == .none) "" else argument orelse "",
    };

    //for (pre_hooks, 0..) |hook, i| {
    //    wcmd[2] = hook.command;
    //    const child = std.process.spawn(io, .{
    //        .argv = &wcmd,
    //    }) catch |err| blk: {
    //        std.debug.print("Problem spawning child {s}\n\t{s}\n", .{ hook.command, @errorName(err) });
    //        break :blk null;
    //    };

    //    pre_children[i] = child;
    //}

    //for(pre_children) |*child| {
    //    if(child.*) |_| _ = try child.*.?.wait(io);
    //}

    //for(concurrent_hooks) |hook| {
    //    wcmd[2] = hook.command;
    //    _ = std.process.spawn(io, .{
    //        .argv = &wcmd,
    //    }) catch |err| {
    //        std.debug.print("Problem spawning child {s}\n\t{s}\n", .{ hook.command, @errorName(err) });
    //    };
    //}

    wcmd[2] = action.command;
    return std.process.replace(io, .{
        .argv = &wcmd,
    });
}

