const std = @import("std");
const Config = @import("config.zig");


pub const ExecutionRequest = struct {
    prefix: ?[]const u8 = null,
    argument: ?[]const u8 = null,
    ctrl: bool = false,

    pub fn deinit(self: *const @This(), allocator: std.mem.Allocator) void {
        allocator.free(self.prefix);
        if(self.argument) |a| allocator.free(a);
    }
};

pub fn execute(allocator: std.mem.Allocator, io: std.Io, config: *const Config, request: *const ExecutionRequest)
    (std.process.ReplaceError || error{ NotFound, MissingArgument })!noreturn {
    
    const module = blk: {
        if(request.prefix) |prefix|
            break :blk config.getModuleByPrefix(prefix) orelse return error.NotFound;

        var mod: ?*const Config.Module = null;
        if(request.ctrl and config.default_ctrl_module_hash != null)
            mod = config.getModuleByHash(config.default_ctrl_module_hash.?)
        else if(!request.ctrl and config.default_module_hash != null)
            mod = config.getModuleByHash(config.default_module_hash.?);

        break :blk mod orelse return error.NotFound;
    };
   
    if(module.argument == .required and request.argument == null) return error.MissingArgument;

    const pre_hooks = try config.getHooksForModule(allocator, module.id, .pre);
    defer allocator.free(pre_hooks);

    const concurrent_hooks = try config.getHooksForModule(allocator, module.id, .concurrent);
    defer allocator.free(concurrent_hooks);

    const pre_children = try allocator.alloc(?std.process.Child, pre_hooks.len);
    defer allocator.free(pre_children);

    for (pre_hooks, 0..) |hook, i| {
        const child = std.process.spawn(io, .{
            .argv = &.{ "sh", "-c", hook.command, "sh", if (module.argument == .none) "" else request.argument orelse "" },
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
            .argv = &.{ "sh", "-c", hook.command, "sh", if (module.argument == .none) "" else request.argument orelse ""  },
        }) catch |err| {
            std.debug.print("Problem spawning child {s}\n\t{s}\n", .{ hook.command, @errorName(err) });
        };
    }

    return std.process.replace(io, .{
        .argv = &.{ "sh", "-c", if(module.ctrl_command != null and request.ctrl) module.ctrl_command.? else module.command, "sh", if (module.argument == .none) "" else request.argument orelse "" },
    });
}
