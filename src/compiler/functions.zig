const std = @import("std");

const lib = @import("lib");
const enums = lib.enums;
const ct = lib.@"comptime";

const @"type" = @import("type.zig");
const Type = @"type".Type;
const TypeExpr = @"type".TypeExpr;

const runtime = @import("runtime.zig");
const Value = runtime.Value;

pub const Error = error{
    UnknownFunction,
    InvalidArguments,
} || std.mem.Allocator.Error;

/// Describes the results (`E!T`) that share one error set `E`, with the helpers both sides need:
/// the compiler builds types with `withType` / `withExpr`, the runtime builds values with `ok` /
/// `fail`.
///
/// Two calls with the same `names` give the same type, and with it the same error set (error sets
/// are compared by identity). Give a result its own names unless it should share the set.
pub fn ResultType(comptime names: []const []const u8) type {
    return struct {
        /// The error set of every result built with this type.
        pub const error_type: @"type".Error = .{
            .names = names,
        };
        const Enum = lib.enums.AutoEnum(names);

        /// A failed result. `result_type` is the whole result type (`E!T`) the call was resolved to.
        pub fn fail(
            arena: std.mem.Allocator,
            result_type: *const Type,
            comptime kind: Enum,
            comptime fmt: []const u8,
            args: anytype,
        ) !Value {
            const err: runtime.Error = .{
                .id = @backingInt(kind),
                .message = try std.fmt.allocPrint(arena, fmt, args),
                .type = &error_type,
            };

            return .{
                .result = .{
                    .type = result_type,
                    .payload = .{ .fail = err },
                },
            };
        }

        /// A successful result holding a copy of `value`.
        pub fn ok(arena: std.mem.Allocator, result_type: *const Type, value: Value) !Value {
            const ptr = try arena.create(Value);
            ptr.* = try value.clone(arena);

            return .{
                .result = .{
                    .type = result_type,
                    .payload = .{ .value = ptr },
                },
            };
        }

        /// `E!payload`, as a type.
        pub fn withType(payload: *const Type) Type {
            return .{
                .result = .{
                    .@"error" = &error_type,
                    .payload = payload,
                },
            };
        }

        /// `E!payload`, as a type expression (the payload may mention generics).
        pub fn withExpr(comptime payload: TypeExpr) TypeExpr {
            return .{
                .result = &.{
                    .@"error" = &error_type,
                    .payload = payload,
                },
            };
        }
    };
}

/// A process (`$ cmd`) that failed to run or exited unsuccessfully.
pub const ProcessResult = ResultType(&.{
    "failed",
});

pub const ParseNumberResult = ResultType(&.{
    "invalid_format",
});

pub const ReadResult = ResultType(&.{
    "unable_to_read",
});

pub const PosResult = ResultType(&.{
    "out_of_bounds",
});

pub const EnvResult = ResultType(&.{
    "not_found",
});

pub const InputResult = ResultType(&.{
    // not `unable_to_read`: that would make it the very same error set as `ReadResult`
    "unable_to_read_input",
});

pub const RegexResult = ResultType(&.{
    "bad_regex",
});

const debug_functions: []const Spec = &.{
    .{
        .id = "error",
        .args = &.{
            .{
                .name = "message",
                .type = .{ .concrete = Type.string },
            },
            // .{ .name = "code", .type = Type.number },
        },
        .return_type = .{ .concrete = Type.noreturn },
    },
    .{
        .id = "print",
        .args = &.{
            .{
                .name = "message",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.void },
    },
};

const type_cast_functions: []const Spec = &.{
    .{
        .id = "parse_number",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = ParseNumberResult.withExpr(.{ .concrete = Type.number }),
    },
};

const fs_functions: []const Spec = &.{
    .{
        .id = "fs/exists",
        .args = &.{
            .{
                .name = "path",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.bool },
    },
    .{
        .id = "fs/read",
        .args = &.{
            .{
                .name = "path",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = ReadResult.withExpr(.{ .concrete = Type.string }),
    },
    .{
        .id = "fs/glob",
        .args = &.{
            .{
                .name = "pattern",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{
            .concrete = .{ .list = &.string },
        },
    },
    .{
        .id = "fs/basename",
        .args = &.{
            .{
                .name = "path",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "fs/join_path",
        .args = &.{
            .{
                .name = "parts",
                .type = .{ .concrete = .{ .list = &.string } },
            },
        },
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "fs/is_file",
        .args = &.{
            .{
                .name = "path",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.bool },
    },
    .{
        .id = "fs/is_dir",
        .args = &.{
            .{
                .name = "path",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.bool },
    },
};

const string_functions: []const Spec = &.{
    .{
        .id = "strings/len",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.number },
    },
    .{
        .id = "strings/split",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
            .{
                .name = "sep",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .list = &.{ .concrete = Type.string } },
    },
    .{
        .id = "strings/join",
        .args = &.{
            .{
                .name = "strings",
                .type = .{ .list = &.{ .concrete = Type.string } },
            },
            .{
                .name = "sep",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "strings/lower",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "strings/upper",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "strings/contains",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
            .{
                .name = "sub",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.bool },
    },
    .{
        .id = "strings/starts_with",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
            .{
                .name = "sub",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.bool },
    },
    .{
        .id = "strings/ends_with",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
            .{
                .name = "sub",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.bool },
    },
    .{
        .id = "strings/replace",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
            .{
                .name = "old",
                .type = .{ .concrete = Type.string },
            },
            .{
                .name = "new",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "strings/at",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
            .{
                .name = "pos",
                .type = .{ .concrete = Type.number },
            },
        },
        .return_type = PosResult.withExpr(.{ .concrete = Type.string }),
    },
    .{
        .id = "strings/first",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = PosResult.withExpr(.{ .concrete = Type.string }),
    },
    .{
        .id = "strings/last",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = PosResult.withExpr(.{ .concrete = Type.string }),
    },
    .{
        .id = "strings/lines",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = .{ .concrete = .{ .list = &.string } },
    },
    .{
        .id = "strings/trim",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = .string },
            },
            .{
                .name = "set",
                .type = .{ .concrete = .string },
            },
        },
        .return_type = .{ .concrete = .string },
    },
    .{
        .id = "strings/trim_start",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = .string },
            },
            .{
                .name = "set",
                .type = .{ .concrete = .string },
            },
        },
        .return_type = .{ .concrete = .string },
    },
    .{
        .id = "strings/trim_end",
        .args = &.{
            .{
                .name = "str",
                .type = .{ .concrete = .string },
            },
            .{
                .name = "set",
                .type = .{ .concrete = .string },
            },
        },
        .return_type = .{ .concrete = .string },
    },
};

const collections_functions: []const Spec = &.{
    .{
        .id = "collections/len",
        .args = &.{
            .{
                .name = "list",
                .type = .{ .list = &.{ .generic = "T" } },
            },
        },
        .return_type = .{ .concrete = Type.number },
    },
    .{
        .id = "collections/replace",
        .args = &.{
            .{
                .name = "list",
                .type = .{ .list = &.{ .generic = "T" } },
            },
            .{
                .name = "old",
                .type = .{ .generic = "T" },
            },
            .{
                .name = "new",
                .type = .{ .generic = "T" },
            },
        },
        .return_type = .{ .list = &.{ .generic = "T" } },
    },
    .{
        .id = "collections/any",
        .args = &.{
            .{
                .name = "list",
                .type = .{
                    .list = &.{
                        .generic = "T",
                    },
                },
            },
            .{
                .name = "fn",
                .type = .{
                    .lambda = &.{
                        .params = &.{
                            .{ .generic = "T" },
                        },
                        .return_type = .{
                            .concrete = Type.bool,
                        },
                    },
                },
            },
        },
        .return_type = .{ .concrete = Type.bool },
    },
    .{
        .id = "collections/all",
        .args = &.{
            .{
                .name = "list",
                .type = .{
                    .list = &.{
                        .generic = "T",
                    },
                },
            },
            .{
                .name = "fn",
                .type = .{
                    .lambda = &.{
                        .params = &.{
                            .{ .generic = "T" },
                        },
                        .return_type = .{
                            .concrete = Type.bool,
                        },
                    },
                },
            },
        },
        .return_type = .{ .concrete = Type.bool },
    },
    .{
        .id = "collections/reduce",
        .args = &.{
            .{
                .name = "list",
                .type = .{ .list = &.{ .generic = "T" } },
            },
            .{
                .name = "init",
                .type = .{ .generic = "T" },
            },
            .{
                .name = "fn",
                .type = .{
                    .lambda = &.{
                        .params = &.{
                            .{ .generic = "T" },
                            .{ .generic = "T" },
                        },
                        .return_type = .{ .generic = "T" },
                    },
                },
            },
        },
        .return_type = .{ .generic = "T" },
    },
    .{
        .id = "collections/iterate",
        .args = &.{
            .{
                .name = "init",
                .type = .{ .generic = "T" },
            },
            .{
                .name = "count",
                .type = .{ .concrete = .number },
            },
            .{
                .name = "fn",
                .type = .{
                    .lambda = &.{
                        .params = &.{
                            .{ .generic = "T" },
                        },
                        .return_type = .{ .generic = "T" },
                    },
                },
            },
        },
        .return_type = .{ .list = &.{ .generic = "T" } },
    },
    .{
        .id = "collections/at",
        .args = &.{
            .{
                .name = "list",
                .type = .{ .list = &.{ .generic = "T" } },
            },
            .{
                .name = "pos",
                .type = .{ .concrete = .number },
            },
        },
        .return_type = PosResult.withExpr(.{ .generic = "T" }),
    },
    .{
        .id = "collections/first",
        .args = &.{
            .{
                .name = "list",
                .type = .{ .list = &.{ .generic = "T" } },
            },
        },
        .return_type = PosResult.withExpr(.{ .generic = "T" }),
    },
    .{
        .id = "collections/last",
        .args = &.{
            .{
                .name = "list",
                .type = .{ .list = &.{ .generic = "T" } },
            },
        },
        .return_type = PosResult.withExpr(.{ .generic = "T" }),
    },
    .{
        .id = "collections/unique",
        .args = &.{
            .{
                .name = "list",
                .type = .{ .list = &.{ .generic = "T" } },
            },
        },
        .return_type = .{ .list = &.{ .generic = "T" } },
    },
    .{
        .id = "collections/sort",
        .args = &.{
            .{
                .name = "list",
                .type = .{ .list = &.{ .generic = "T" } },
            },
            .{
                .name = "cmp_fn",
                .type = .{ .lambda = &.{
                    .params = &.{
                        .{ .generic = "T" },
                        .{ .generic = "T" },
                    },
                    .return_type = .{ .concrete = .bool },
                } },
            },
        },
        .return_type = .{ .list = &.{ .generic = "T" } },
    },
};

const misc_functions: []const Spec = &.{
    .{
        .id = "env",
        .args = &.{
            .{
                .name = "key",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = EnvResult.withExpr(.{ .concrete = Type.string }),
    },
    .{
        .id = "os",
        .args = &.{},
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "cwd",
        .args = &.{},
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "arch",
        .args = &.{},
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "invokation_dir",
        .args = &.{},
        .return_type = .{ .concrete = Type.string },
    },
    .{
        .id = "status_code",
        .args = &.{},
        .return_type = .{ .concrete = Type.number },
    },
    .{
        .id = "which",
        .args = &.{
            .{
                .name = "name",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = EnvResult.withExpr(.{ .concrete = Type.string }),
    },
    .{
        .id = "quote",
        .args = &.{.{
            .name = "argv",
            .type = .{ .concrete = .{ .list = &.string } },
        }},
        .return_type = .{ .concrete = .string },
    },
};

const input_functions: []const Spec = &.{
    .{
        .id = "input",
        .args = &.{
            .{
                .name = "text",
                .type = .{ .concrete = Type.string },
            },
        },
        .return_type = InputResult.withExpr(.{ .concrete = Type.string }),
    },
    // `select` needs its own result type (e.g. `SelectResult`), then:
    // .{
    //     .name = "select",
    //     .args = &.{
    //         .{
    //             .name = "text",
    //             .type = .{ .concrete = Type.string },
    //         },
    //         .{
    //             .name = "choices",
    //             .type = .{ .list = &.{ .generic = "T" } },
    //         },
    //     },
    //     .return_type = SelectResult.withExpr(.{ .generic = "T" }),
    // },
};

pub const definitions = Functions(
    debug_functions ++
        type_cast_functions ++
        fs_functions ++
        string_functions ++
        collections_functions ++
        misc_functions ++
        input_functions,
);

fn Functions(comptime specs: []const Spec) type {
    @setEvalBranchQuota(10_000); // it may need to be adjusted if functions are added

    const tables = blk: {
        var ids: [specs.len][]const u8 = undefined;
        var unique: [specs.len][]const u8 = undefined;
        var name_index: [specs.len]usize = undefined; // spec -> index into `unique`
        var unique_count: usize = 0;

        for (specs, 0..) |spec, idx| {
            for (ids[0..idx]) |existing| {
                if (std.mem.eql(u8, existing, spec.id)) {
                    @compileError(std.fmt.comptimePrint("duplicate function id: '{s}'", .{spec.id}));
                }
            }
            ids[idx] = spec.id;

            const short = spec.nameFromId(); // once per spec, not once per comparison

            name_index[idx] = for (unique[0..unique_count], 0..) |existing, u| {
                if (std.mem.eql(u8, existing, short)) break u;
            } else new: {
                unique[unique_count] = short;
                unique_count += 1;
                break :new unique_count - 1;
            };
        }

        break :blk .{
            .ids = ids,
            .unique = unique,
            .unique_count = unique_count,
            .name_index = name_index,
        };
    };

    const unique_count = tables.unique_count;

    const EnumTag = enums.FitUnsigned(specs.len);
    const FnId = @Enum(EnumTag, .exhaustive, &tables.ids, &ct.iter(EnumTag, specs.len));

    const NameEnumTag = lib.enums.FitUnsigned(unique_count);
    const FnName = @Enum(
        NameEnumTag,
        .exhaustive,
        tables.unique[0..unique_count],
        &ct.iter(NameEnumTag, unique_count),
    );
    const name_map = lib.enums.generateEnumNameMap(FnName);

    const Definition = struct {
        id: FnId,
        name: FnName,
        args: []const Spec.Param,
        return_type: TypeExpr,
    };

    const defs = blk: {
        var defs: [specs.len]Definition = undefined;

        for (specs, 0..) |spec, idx| {
            defs[idx] = .{
                .id = @fromBackingInt(idx),
                .name = @fromBackingInt(tables.name_index[idx]),
                .args = spec.args,
                .return_type = spec.return_type,
            };
        }
        break :blk defs;
    };

    return struct {
        pub const DefinitionT = Definition;

        pub const NameTag = FnName;
        pub const Id = FnId;

        pub const items = defs;
        /// Picks the overload of `name` that accepts `args`.
        ///
        /// Overloads are told apart by argument count and by what each argument can be. An
        /// argument of type `unknown` can be anything, so it may fit several overloads. In that
        /// case the first matching overload is returned (its parameters are only ever used for
        /// lambda templates or after an error, where nothing runs) and the result type is only
        /// claimed when every matching overload agrees on it; otherwise it is `unknown`.
        pub fn resolve(allocator: std.mem.Allocator, name: []const u8, args: []const InArg) Error!ResolvedFunction {
            const name_tag = name_map.get(name) orelse return Error.UnknownFunction;

            var chosen: ?ResolvedFunction = null;

            for (defs) |def| {
                if (def.name != name_tag)
                    continue;

                if (def.args.len != args.len)
                    continue;

                var bindings = try resolveArguments(allocator, def.args, args) orelse continue;
                defer bindings.deinit();

                const params = try allocator.alloc(OutArg, args.len);

                for (def.args, params) |in, *out| {
                    out.* = try resolveType(
                        allocator,
                        &bindings,
                        in.type,
                    );
                }

                const return_type = (try resolveType(
                    allocator,
                    &bindings,
                    def.return_type,
                )).value;

                if (chosen) |*first| {
                    if (!Type.same(first.return_type, return_type))
                        first.return_type = .unknown;
                } else {
                    chosen = .{
                        .id = def.id,
                        .params = params,
                        .return_type = return_type,
                    };
                }
            }

            return chosen orelse Error.InvalidArguments;
        }
    };
}
pub const Spec = struct {
    pub const Param = struct {
        name: []const u8,
        type: TypeExpr,
    };

    id: []const u8,
    args: []const Param,
    return_type: TypeExpr,

    pub fn nameFromId(self: *const Spec) []const u8 {
        return if (std.mem.cutLast(u8, self.id, "/")) |cut|
            cut.@"1"
        else
            self.id;
    }
};

pub const InArg = union(enum) {
    lambda: struct {
        params: usize,
    },
    value: struct {
        type: Type,
    },
};

/// What the generic parameters (`T`) of one overload were pinned to.
const Bindings = std.StringHashMap(Type);

pub fn resolveArguments(arena: std.mem.Allocator, params: []const Spec.Param, args: []const InArg) !?Bindings {
    var bindings: Bindings = .init(arena);
    defer bindings.deinit();

    for (params, args) |param, arg| {
        if (!try matchAndBind(arena, &bindings, param.type, arg))
            return null;
    }

    return bindings.move(); // move to prevent deinit on returned map
}

/// A generic parameter accumulates information from every argument that mentions it. Arguments
/// are combined with `unify`, so a known type wins over `unknown` in either order, and a conflict
/// rejects the overload. A parameter nothing pinned stays `unknown`.
fn bind(arena: std.mem.Allocator, bindings: *Bindings, name: []const u8, arg_type: Type) !bool {
    const gop = try bindings.getOrPut(name);

    if (!gop.found_existing) {
        gop.value_ptr.* = arg_type;
        return true;
    }

    gop.value_ptr.* = try Type.unify(arena, gop.value_ptr.*, arg_type) orelse return false;
    return true;
}

fn matchAndBind(arena: std.mem.Allocator, bindings: *Bindings, param: TypeExpr, arg: InArg) !bool {
    switch (param) {
        .concrete => |t| switch (arg) {
            .value => |v| return Type.eq(t, v.type),
            .lambda => return false,
        },
        .generic => |name| switch (arg) {
            .value => |v| return try bind(arena, bindings, name, v.type),
            .lambda => return false,
        },
        .list => |elem_param| switch (arg) {
            .value => |v| {
                // `unknown` (and a diverging `noreturn`) may be a list of anything: it fits the
                // parameter and tells us nothing about the element type
                const elem_type: Type = switch (v.type) {
                    .list => |items| items.*,
                    .unknown, .noreturn => .unknown,
                    else => return false,
                };

                return try matchAndBind(arena, bindings, elem_param.*, .{
                    .value = .{ .type = elem_type },
                });
            },
            .lambda => return false,
        },
        .lambda => |lambda_param| switch (arg) {
            .lambda => |l| return lambda_param.params.len == l.params,
            // an `unknown` value may be a lambda: it fits, and there is nothing to instantiate
            .value => |v| return v.type == .unknown,
        },
        .result => |res| switch (arg) {
            .value => |v| {
                const payload_type: Type = switch (v.type) {
                    .result => |r| blk: {
                        // error sets are compared by identity, same as `same` / `eq` / `unify`
                        if (r.@"error" != res.@"error") return false;
                        break :blk r.payload.*;
                    },
                    // may be a result of anything: fits, and tells us nothing about the payload
                    .unknown, .noreturn => .unknown,
                    else => return false,
                };

                return try matchAndBind(arena, bindings, res.payload, .{
                    .value = .{ .type = payload_type },
                });
            },
            .lambda => return false,
        },
    }
}

pub const OutArg = union(enum) {
    value: Type,
    lambda: struct {
        params: []const Type,
        return_type: Type,
    },
};

pub const ResolvedFunction = struct {
    id: definitions.Id,
    params: []const OutArg,
    return_type: Type,
};

fn resolveType(allocator: std.mem.Allocator, bindings: *const Bindings, p: TypeExpr) !OutArg {
    return switch (p) {
        .concrete => |t| .{ .value = t },
        // a generic that no argument pinned down is `unknown`
        .generic => |name| .{ .value = bindings.get(name) orelse .unknown },
        .list => |elem_p| {
            const items_type = try allocator.create(Type);

            const resolved_type = try resolveType(allocator, bindings, elem_p.*);
            items_type.* = resolved_type.value;

            return .{
                .value = .{ .list = items_type },
            };
        },
        .lambda => |lambda| {
            const params = try allocator.alloc(Type, lambda.params.len);

            for (lambda.params, params) |in, *out| {
                const resolved_type = try resolveType(allocator, bindings, in);
                out.* = resolved_type.value;
            }

            const return_type = try resolveType(allocator, bindings, lambda.return_type);

            return .{
                .lambda = .{
                    .params = params,
                    .return_type = return_type.value,
                },
            };
        },
        .result => |res| {
            const payload = try allocator.create(Type);
            payload.* = (try resolveType(allocator, bindings, res.payload)).value;

            return .{
                .value = .{ .result = .{
                    .@"error" = res.@"error",
                    .payload = payload,
                } },
            };
        },
    };
}
