const std = @import("std");
const toml = @import("toml");

arena: std.heap.ArenaAllocator,
default_module_hash: ?u64,
default_ctrl_module_hash: ?u64,
modules: []const Module,
bindings: []const Binding,
hooks: []const Hook,

pub fn deinit(self: *const @This()) void {
    self.arena.deinit();
}


pub fn getHooksForModule(self: *const @This(), allocator: std.mem.Allocator, id: []const u8, timing: ?HookTiming) std.mem.Allocator.Error![]*const Hook {
    var list: std.ArrayList(*const Hook) = .empty;
    errdefer list.deinit(allocator);

    const hash = std.hash.XxHash64.hash(0, id);
    for(0..self.hooks.len) |i| {
        if(self.hooks[i].module_hash == hash and (timing == null or timing.? == self.hooks[i].timing))
            try list.append(allocator, &self.hooks[i]);
    }

    return try list.toOwnedSlice(allocator);
}

pub fn getModuleByPrefix(self: *const @This(), prefix: []const u8) ?*const Module {
    //const hash = std.hash.XxHash64.hash(0, id);
    
    const hash = blk: {
        for(self.bindings) |binding| {
            if(std.mem.eql(u8, prefix, binding.prefix))
                break :blk binding.module_hash;
        }

        return null;
    };

    return self.getModuleByHash(hash);
}

pub fn getModuleByHash(self: *const @This(), hash: u64) ?*const Module {
    for(self.modules) |*module| {
        const h = std.hash.XxHash64.hash(0, module.id);
        if(h == hash)
            return module;
    }

    return null;

}

pub const Module = struct {
    id: []const u8,
    description: ?[] const u8,
    command: []const u8,
    ctrl_command: ?[]const u8,
    argument: ArgumentType,

    // Deinitializing only happens in this file
    fn deinit(self: *const @This(), allocator: std.mem.Allocator) void {
        allocator.free(self.id);
        allocator.free(self.command);
        if(self.description) |d| allocator.free(d);
    }

};

pub const ArgumentType = enum {
    none,
    optional,
    required,
};

pub const Binding = struct {
    prefix: []const u8,
    module_hash: u64,

    fn deinit(self: *const @This(), allocator: std.mem.Allocator) void {
        allocator.free(self.prefix);
    }
};

pub const Hook = struct {
    timing: HookTiming,
    module_hash: u64,
    command: []const u8
};

pub const HookTiming = enum(u8) {
    pre,
    concurrent
};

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

pub fn fromFile(allocator: std.mem.Allocator, io: std.Io, path: []const u8) (std.mem.Allocator.Error || error{ InvalidConfig })!@This() {
    
    const TomlConfig = struct {
        general: struct {
        //    shell_formula: []const u8 = &.{ "sh", "-c", "{{CMD}}", "sh", "{{ARG}}"},
            default_module: ?[]const u8 = null,
            default_ctrl_module: ?[]const u8 = null
        } = .{ },
        
        modules: []const struct {
            id: []const u8,
            description: ?[]const u8,
            command: []const u8,
            ctrl_command: ?[]const u8,
            argument: ArgumentType = .none,
        } = &.{},

        hooks: struct {
            pre: []const struct { modules: []const []const u8, command: []const u8 } = &.{},
            concurrent: []const struct { modules: []const []const u8, command: []const u8} = &.{},
        } = .{},

        bindings: ?toml.HashMap([]const u8),
    };


    var arena: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena.deinit();

    var alloc = arena.allocator();

    var parser = toml.Parser(TomlConfig).init(allocator);
    defer parser.deinit();
    
    var result = parser.parseFile(io, path) catch |err| {
        // TODO: Move away from debug.print
        std.debug.print("{s} in {s}\n", .{ @errorName(err), path });
        return error.InvalidConfig;
    };

    defer result.deinit();

    //var default_module: ?[]const u8 = null;
    //var default_ctrl_module: ?[]const u8 = null;
    var modules: std.ArrayList(Module) = .empty;
    errdefer modules.deinit(alloc);

    var hooks: std.ArrayList(Hook) = .empty;
    errdefer hooks.deinit(alloc);

    var bindings: std.ArrayList(Binding) = .empty;
    errdefer bindings.deinit(alloc);

    for(result.value.modules) |mod| {
        const index: ?usize = blk: {
            for(modules.items, 0..) |em, i| if(std.mem.eql(u8, mod.id, em.id)) break :blk i;
            break :blk null;
        };

        const module: Module = .{
            .id = try alloc.dupe(u8, mod.id),
            .description = if (mod.description) |d| try alloc.dupe(u8, d) else null,
            .command = try alloc.dupe(u8, mod.command),
            .ctrl_command = if (mod.ctrl_command) |c| try alloc.dupe(u8, c) else null,
            .argument = mod.argument,
        };

        if(index) |i| {
            modules.items[i].deinit(alloc);
            modules.items[i] = module;
        } else try modules.append(alloc, module);
    }

    for(result.value.hooks.pre) |pre| {
        const command = try alloc.dupe(u8, pre.command);
        for(pre.modules) |module_id| {
            const hash = std.hash.XxHash64.hash(0, module_id);
            try hooks.append(alloc, .{
                .module_hash = hash,
                .command = command,
                .timing = .pre
            });
        }
    }

    for(result.value.hooks.concurrent) |conc| {
        const command = try alloc.dupe(u8, conc.command);
        for(conc.modules) |module_id| {
            const hash = std.hash.XxHash64.hash(0, module_id);
            try hooks.append(alloc, .{
                .module_hash = hash,
                .command = command,
                .timing = .concurrent
            });
        }
    }

    if(result.value.bindings) |b| {
        var binding_iter = b.map.keyIterator();
    
        while(binding_iter.next()) |key| {
            const prefix = try alloc.dupe(u8, key.*);
            const hash = std.hash.XxHash64.hash(0, b.map.get(key.*).?);
            try bindings.append(alloc, .{ .prefix = prefix, .module_hash = hash });
        }
    }
    
    return .{
        .arena = arena,
        .modules = try modules.toOwnedSlice(alloc),
        .bindings = try bindings.toOwnedSlice(alloc),
        .hooks = try hooks.toOwnedSlice(alloc),
        .default_module_hash = if(result.value.general.default_module) |mod| std.hash.XxHash64.hash(0, mod) else null,
        .default_ctrl_module_hash = if(result.value.general.default_ctrl_module) |mod| std.hash.XxHash64.hash(0, mod) else null,
    };
}

pub fn merge(allocator: std.mem.Allocator, left: *const @This(), right: *const @This()) std.mem.Allocator.Error!@This() {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    var alloc = arena.allocator();

    //Listify everything again
    var modules: std.ArrayList(Module) = .empty;
    errdefer modules.deinit(alloc);
    
    // Put in all left modules
    for(left.modules) |mod| {
        
        // Dupe so we own the module
        const module: Module = .{
            .id = try alloc.dupe(u8, mod.id),
            .description = if(mod.description) |d| try alloc.dupe(u8, d) else null,
            .command = try alloc.dupe(u8, mod.command),
            .ctrl_command = if (mod.ctrl_command) |c| try alloc.dupe(u8, c) else null,
            .argument = mod.argument
        };

        try modules.append(alloc, module);
    }


    // Add right modules, and override left if conflicts
    for(right.modules) |mod| {
         // Dupe so we own the module
        const module: Module = .{
            .id = try alloc.dupe(u8, mod.id),
            .description = if(mod.description) |d| try alloc.dupe(u8, d) else null,
            .command = try alloc.dupe(u8, mod.command),
            .ctrl_command = if (mod.ctrl_command) |c| try alloc.dupe(u8, c) else null,
            .argument = mod.argument
        };

        const index: ?usize = blk: {
            for(modules.items, 0..) |em, i| if(std.mem.eql(u8, module.id, em.id)) break :blk i;
            break :blk null;
        };

        if(index) |i| {
            modules.items[i].deinit(alloc);
            modules.items[i] = module;
        } else try modules.append(alloc, module);
    }

    var bindings: std.ArrayList(Binding) = .empty;
    errdefer bindings.deinit(alloc);

    for(left.bindings) |b| {
        const binding: Binding = .{
            .prefix = try alloc.dupe(u8, b.prefix),
            .module_hash = b.module_hash,
        };

        try bindings.append(alloc, binding);
    }

    for(right.bindings) |b| {
        const binding: Binding = .{
            .prefix = try alloc.dupe(u8, b.prefix),
            .module_hash = b.module_hash
        };
        
        const index: ?usize = blk: {
            for(bindings.items, 0..) |eb, i| if(std.mem.eql(u8, binding.prefix, eb.prefix)) break :blk i;
            break :blk null;
        };

        if(index) |i| {
            bindings.items[i].deinit(alloc);
            bindings.items[i] = binding;
        } else try bindings.append(alloc, binding);
    }

    // Combine all hooks while duping to claim string ownership
    const hooks = try alloc.alloc(Hook, left.hooks.len + right.hooks.len);
    for(left.hooks, 0..) |hook, i| {
        hooks[i] = .{
            .timing = hook.timing,
            .command = try alloc.dupe(u8, hook.command),
            .module_hash = hook.module_hash,
        };
    }

    for(right.hooks, 0..) |hook, i| {
        hooks[right.hooks.len + i] = .{
            .timing = hook.timing,
            .command = try alloc.dupe(u8, hook.command),
            .module_hash = hook.module_hash,
        };
    }

    return .{
        .arena = arena,
        .modules = try modules.toOwnedSlice(alloc),
        .bindings = try bindings.toOwnedSlice(alloc),
        .hooks = hooks,
        .default_module_hash =if(right.default_module_hash) |h| h else left.default_module_hash,
        .default_ctrl_module_hash =if(right.default_ctrl_module_hash) |h| h else left.default_ctrl_module_hash,
        
    };
}
