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
        actions: []const []const u8,
        required: bool,
    },
    concurrent: struct {
        command: []const u8,
        actions: []const []const u8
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
        const acs = try alloc.alloc([]const u8, pre.actions.len);

        for(pre.actions, 0..) |action, i|
            acs[i] = try alloc.dupe(u8, action);
       
        const hook: Hook = .{
            .pre = .{
                .command = try alloc.dupe(u8, pre.command),
                .actions = acs,
                .required = pre.required,
            }
        };

        try hooks.append(alloc, hook);
    }

    for(result.value.hooks.concurrent) |conc| {
        const acs = try alloc.alloc([]const u8, conc.actions.len);

        for(conc.actions, 0..) |action, i|
            acs[i] = try alloc.dupe(u8, action);
       
        const hook: Hook = .{
            .concurrent = .{
                .command = try alloc.dupe(u8, conc.command),
                .actions = acs,
            }
        };

        try hooks.append(alloc, hook);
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
