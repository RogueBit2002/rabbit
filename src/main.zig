const std = @import("std");

const toml = @import("toml");
const clap = @import("clap");
const ergo_ops = @import("ergo-ops");

const Config = @import("config.zig");

pub const std_options: std.Options = .{
    .log_level = .err,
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

    //var operations_list: std.ArrayList(ergo_ops.Operation([]const u8)) = .empty;
    //defer operations_list.deinit(init.gpa);
    const operations = try init.gpa.alloc(ergo_ops.Operation(Config.ActionID), config.bindings.len);
    defer init.gpa.free(operations);

    var operation_count: usize = 0;
    outer: for(config.bindings) |b| {
        
        const action = blk: {
            for(config.actions) |*action|
                if(action.id == b.action)
                    break :blk action;

            continue :outer;
        };
        
        operations[operation_count] = .{
            .userdata = b.action,
            .sequence = b.sequence,
            .argument = action.argument
        };
        operation_count += 1;
    }
     
    const real_operations = operations[0..operation_count];
    const result = try ergo_ops.query(Config.ActionID, init.gpa, init.io, real_operations, null, "\u{f0907}", null); 
    defer if(result) |r| r.deinit(init.gpa);

    if(result == null) std.process.exit(1);

    execute(init.gpa, init.io, &config, result.?.userdata, result.?.argument) catch |err| {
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


pub fn execute(allocator: std.mem.Allocator, io: std.Io, config: *const Config, action_id: Config.ActionID, argument: ?[]const u8) !noreturn {
    const action = blk: {
        
        for(config.actions) |*action|
            if(action_id == action.id)
                break :blk action;
        
            return error.NotFound;
    };
   
    if(action.argument == .required and argument == null) return error.MissingArgument;


    var pre_hooks_list: std.ArrayList(usize) = .empty;
    errdefer pre_hooks_list.deinit(allocator);
    
    var conc_hooks_list: std.ArrayList(usize) = .empty;
    errdefer conc_hooks_list.deinit(allocator);


    for(config.hooks, 0..) |h, i| {
        switch(h) {
            .pre => |pre| if(action_id == pre.action) try pre_hooks_list.append(allocator, i),
            .concurrent => |conc| if(action_id == conc.action) try conc_hooks_list.append(allocator, i),
        }
    }

    const pre_hooks = try pre_hooks_list.toOwnedSlice(allocator);
    defer allocator.free(pre_hooks);
    const conc_hooks = try conc_hooks_list.toOwnedSlice(allocator);
    defer allocator.free(conc_hooks);
    
    const pre_children = try allocator.alloc(?std.process.Child, pre_hooks.len);
    defer allocator.free(pre_children);

    var wcmd = [_][]const u8 {
        "sh",
        "-c",
        "",
        "sh",
        if(action.argument == .none) "" else argument orelse "",
    };

    for (pre_hooks, 0..) |index, i| {
        wcmd[2] = config.hooks[index].pre.command;
        const child = std.process.spawn(io, .{
            .argv = &wcmd,
        }) catch |err| blk: {
            std.debug.print("Problem spawning child {s}\n\t{s}\n", .{ wcmd[2], @errorName(err) });
            break :blk null;
        };

        pre_children[i] = child;
    }

    for(pre_children) |*child|
        _ = if(child.*) |_| try child.*.?.wait(io);

    for(conc_hooks) |index| {
        wcmd[2] = config.hooks[index].concurrent.command;
        _ = std.process.spawn(io, .{
            .argv = &wcmd,
        }) catch |err| {
            std.debug.print("Problem spawning child {s}\n\t{s}\n", .{ wcmd[2], @errorName(err) });
        };
    }

    wcmd[2] = action.command;
    return std.process.replace(io, .{
        .argv = &wcmd,
    });
}

