const std = @import("std");
const toml = @import("toml");

arena: std.heap.ArenaAllocator,
default_action: ?[]const u8,
actions: []const Action,
bindings: []const Binding,
hooks: []const Hook,

pub const Action = struct {
    id: []const u8,
    command: []const u8,
    description: ?[]const u8,
    argument: ArgumentRequirement,
};

pub const Binding = struct {
    action: []const u8,
    sequence: []const u8,
};

pub const ArgumentRequirement = enum(u8) {
    none,
    optional,
    required,
};

pub const Hook = union(enum) {
    pre: struct {
        command: []const u8,
        action: []const u8,
        required: bool,
    },
    concurrent: struct {
        command: []const u8,
        action: []const u8
    },
};

pub fn deinit(self: *const @This()) void {
   self.arena.deinit();
}


pub fn fromFile(allocator: std.mem.Allocator, io: std.Io, path: []const u8) (std.mem.Allocator.Error || error{ InvalidConfig })!@This() { 
    const TomlConfig = struct {
        general: struct {
            default_action: ?[]const u8 = null,
        } = .{ },
        
        actions: ?toml.HashMap(struct {
            description: ?[]const u8,
            command: []const u8,
            argument: ArgumentRequirement = .none,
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
                .id = try alloc.dupe(u8, id.*),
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
                    .action = try alloc.dupe(u8, action),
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
                    .action = try alloc.dupe(u8, action),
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
                .action = try alloc.dupe(u8, b.map.get(key.*).?)
            });
        }
    }
    
    return .{
        .arena = arena,
        .actions = try actions.toOwnedSlice(alloc),
        .bindings = try bindings.toOwnedSlice(alloc),
        .hooks = try hooks.toOwnedSlice(alloc),
        .default_action = if(result.value.general.default_action) |action| try alloc.dupe(u8, action) else null,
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
            .id = try alloc.dupe(u8, a.id),
            .description = if(a.description) |d| try alloc.dupe(u8, d) else null,
            .command = try alloc.dupe(u8, a.command),
            .argument = a.argument
        };

        try actions.append(alloc, action);
    }

    // Only add left actions if ID isn't present yet
    outer: for(left.actions) |a| {
       
        for(actions.items) |a2| if(std.mem.eql(u8, a2.id, a.id)) continue :outer;
        
        // Dupe so we own the module
        const action: Action = .{
            .id = try alloc.dupe(u8, a.id),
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
            .action = try alloc.dupe(u8, b.action),
        };
        
        try bindings.append(alloc, binding);
    }

    outer: for(left.bindings) |b| {
        
        for(bindings.items) |ob| if(std.mem.eql(u8,ob.sequence,b.sequence)) continue :outer;

        const binding: Binding = .{
            .sequence = try alloc.dupe(u8, b.sequence),
            .action = try alloc.dupe(u8, b.action),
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
                    .action = try alloc.dupe(u8, pre.action),
                    .required = pre.required,
                }
            },
            .concurrent => |conc| .{
                .concurrent = .{
                    .command = try alloc.dupe(u8, conc.command),
                    .action = try alloc.dupe(u8, conc.action),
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
                    .action = try alloc.dupe(u8, pre.action),
                    .required = pre.required,
                }
            },
            .concurrent => |conc| .{
                .concurrent = .{
                    .command = try alloc.dupe(u8, conc.command),
                    .action = try alloc.dupe(u8, conc.action),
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
        .default_action = if((right.default_action) orelse left.default_action) |m| try alloc.dupe(u8, m) else null,
        
    };
}
