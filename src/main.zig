const std = @import("std");
const Io = std.Io;

const toml = @import("toml");
const clap = @import("clap");

const tui = @import("prompt.zig");
const Config = @import("app_config.zig");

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
        //if(param_res.args.config.len == 0 or param_res.args.@"use-defconf" > 0) {
        //    const defaultConfigLocation = try Config.getDefaultConfigLocationAlloc(init.gpa, init.environ_map);
        //    defer init.gpa.free(defaultConfigLocation);

        //    config = Config.fromFile(init.gpa, init.io, defaultConfigLocation) catch null;

        //}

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
    
    //_ = try tui.query(u64, init.gpa, init.io, init.environ_map, &.{
    //    .{ .trigger = "search", .id = 0, .argument = .none }
    //});
    //const request = try tui.prompt(init.gpa, init.io, init.environ_map, &config);
    //if(request == null)
    //    std.process.exit(0);

    //defer request.?.deinit(init.gpa); 

    //execution.execute(init.gpa, init.io, &config, &request.?) catch |err| {
    //    switch(err) {
    //        error.NotFound => { std.debug.print("No module found\n", .{}); },
    //        error.MissingArgument => { std.debug.print("Missing argument\n", .{}); },
    //        else => { std.debug.print("Unexpected error: {s}\n", .{ @errorName(err) }); }
    //    }
    //};

    // If we reach this something went wrong during execution
    std.process.exit(1);
}

