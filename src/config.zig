const std = @import("std");
const toml = @import("toml");
const ergo_ops = @import("ergo-ops");

arena: std.heap.ArenaAllocator,
actions: []const Action,
bindings: []const Binding,
hooks: []const Hook,

pub const ActionID = packed struct(u64) {
    _: u64,

    pub fn fromName(slice: []const u8) @This() {
        return @fromBackingInt(std.hash.XxHash64.hash(0, slice));
    }
};

pub const Action = struct {
    id: ActionID,
    command: []const u8,
    description: ?[]const u8,
    argument: ergo_ops.ArgumentRequirement,
};

pub const Binding = struct {
    action: ActionID,
    sequence: []const u8,
};

pub const Hook = union(enum) {
    pre: struct {
        command: []const u8,
        action: ActionID,
        required: bool,
    },
    concurrent: struct {
        command: []const u8,
        action: ActionID
    },
};

pub fn deinit(self: *const @This()) void {
   self.arena.deinit();
}


pub fn fromFile(allocator: std.mem.Allocator, io: std.Io, path: []const u8) (std.mem.Allocator.Error || error{ InvalidConfig })!@This() { 
    const TomlConfig = struct {
        actions: ?toml.HashMap(struct {
            description: ?[]const u8,
            command: []const u8,
            argument: ergo_ops.ArgumentRequirement = .none,
        }),

        hooks: struct {
            pre: []const struct {
                actions: []const []const u8,
                command: []const u8,
                required: bool = false,
            } = &.{},
            concurrent: []const struct {
                actions: []const []const u8,
                command: []const u8
            } = &.{},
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

    var actions: std.ArrayList(Action) = .empty;
    errdefer actions.deinit(alloc);

    var hooks: std.ArrayList(Hook) = .empty;
    errdefer hooks.deinit(alloc);

    var bindings: std.ArrayList(Binding) = .empty;
    errdefer bindings.deinit(alloc);

    if(result.value.actions) |action_map| {
        var iter = action_map.map.keyIterator();
    
        while(iter.next()) |id| {
            const mod = action_map.map.get(id.*).?;

            const action: Action = .{
                .id = ActionID.fromName(id.*),
                .description = if (mod.description) |d| try alloc.dupe(u8, d) else null,
                .command = try alloc.dupe(u8, mod.command),
                .argument = mod.argument,
            };

            try actions.append(alloc, action);
        }
    } 

    for(result.value.hooks.pre) |pre| {
        const command = try alloc.dupe(u8, pre.command);
        for(pre.actions) |action| {
            const hook: Hook = .{
                .pre = .{
                    .command = command,
                    .action = ActionID.fromName(action),
                    .required = pre.required,
                }
            };

            try hooks.append(alloc, hook);
        }   
    }
    
    for(result.value.hooks.concurrent) |conc| {
        const command = try alloc.dupe(u8, conc.command);
        for(conc.actions) |action| {
            const hook: Hook = .{
                .concurrent = .{
                    .command = command,
                    .action = ActionID.fromName(action),
                }
            };

            try hooks.append(alloc, hook);
        }   
    }

    //TODO: Maybe validate sequence?
    if(result.value.bindings) |b| {
        var binding_iter = b.map.keyIterator();
    
        while(binding_iter.next()) |key| {
            try bindings.append(alloc, .{
                .sequence = try alloc.dupe(u8, key.*),
                .action = ActionID.fromName(b.map.get(key.*).?)
            });
        }
    }
    
    return .{
        .arena = arena,
        .actions = try actions.toOwnedSlice(alloc),
        .bindings = try bindings.toOwnedSlice(alloc),
        .hooks = try hooks.toOwnedSlice(alloc),
    };
}

pub fn merge(allocator: std.mem.Allocator, left: *const @This(), right: *const @This()) !@This() {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    var alloc = arena.allocator();

    //Listify everything again
    var actions: std.ArrayList(Action) = .empty;
    errdefer actions.deinit(alloc);
   
    // Put in all right modules
    for(right.actions) |a| {
         // Dupe so we own the module
        const action: Action = .{
            .id = a.id,
            .description = if(a.description) |d| try alloc.dupe(u8, d) else null,
            .command = try alloc.dupe(u8, a.command),
            .argument = a.argument
        };

        try actions.append(alloc, action);
    }

    // Only add left actions if ID isn't present yet
    outer: for(left.actions) |a| {
       
        for(actions.items) |a2| if(a2.id == a.id) continue :outer;
        
        // Dupe so we own the module
        const action: Action = .{
            .id = a.id,
            .description = if(a.description) |d| try alloc.dupe(u8, d) else null,
            .command = try alloc.dupe(u8, a.command),
            .argument = a.argument
        };

        try actions.append(alloc, action);
    }

    var bindings: std.ArrayList(Binding) = .empty;
    errdefer bindings.deinit(alloc);


    for(right.bindings) |b| {
        const binding: Binding = .{
            .sequence = try alloc.dupe(u8, b.sequence),
            .action = b.action,
        };
        
        try bindings.append(alloc, binding);
    }

    outer: for(left.bindings) |b| {
        
        for(bindings.items) |ob| if(std.mem.eql(u8,ob.sequence,b.sequence)) continue :outer;

        const binding: Binding = .{
            .sequence = try alloc.dupe(u8, b.sequence),
            .action = b.action,
        };

        try bindings.append(alloc, binding);
    }

    // Combine all hooks while duping to claim string ownership
    const hooks = try alloc.alloc(Hook, left.hooks.len + right.hooks.len);
    for(left.hooks, 0..) |hook, i| {
        const h: Hook = switch(hook) {
            .pre => |pre| .{
                .pre = .{
                    .command = try alloc.dupe(u8, pre.command),
                    .action = pre.action,
                    .required = pre.required,
                }
            },
            .concurrent => |conc| .{
                .concurrent = .{
                    .command = try alloc.dupe(u8, conc.command),
                    .action = conc.action,
                }
            },
        };
        hooks[i] = h;
    }
    for(right.hooks, 0..) |hook, i| {
        const h: Hook = switch(hook) {
            .pre => |pre| .{
                .pre = .{
                    .command = try alloc.dupe(u8, pre.command),
                    .action = pre.action,
                    .required = pre.required,
                }
            },
            .concurrent => |conc| .{
                .concurrent = .{
                    .command = try alloc.dupe(u8, conc.command),
                    .action = conc.action,
                }
            },
        };
        hooks[left.hooks.len + i] = h;
    }

    return .{
        .arena = arena,
        .actions = try actions.toOwnedSlice(alloc),
        .bindings = try bindings.toOwnedSlice(alloc),
        .hooks = hooks,
    };
}
