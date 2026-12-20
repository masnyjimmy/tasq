const std = @import("std");
const lib = @import("lib");

const hst = @import("cst.zig");
const ast = @import("ast.zig");
const functions = @import("functions.zig");

const @"type" = @import("type.zig");
const Type = @"type".Type;
const ArgType = @"type".ArgType;

const runtime = @import("runtime.zig");
const Value = runtime.Value;

const attrib = @import("attributes.zig");
const opt = @import("options.zig");

const Symbol = @import("symbol.zig").Symbol;
const Scope = @import("Scope.zig");

const TaskId = @import("taskId.zig");

/// compiled settings
pub const Options = opt.Options;

pub const TaskIterator = struct {
    file: *const File,
    group_idx: ?usize,
    current_group: []*Task,
    task_idx: usize,

    pub fn next(self: *TaskIterator) ?*Task {
        if (self.task_idx >= self.current_group.len) {
            if (!self.nextGroup())
                return null;
        }

        const task = self.current_group[self.task_idx];
        self.task_idx += 1;
        return task;
    }

    fn nextGroup(self: *TaskIterator) bool {
        const nextGroupIdx = if (self.group_idx) |idx|
            idx + 1
        else
            0;

        if (nextGroupIdx >= self.file.groups.len) {
            return false;
        }

        self.group_idx = nextGroupIdx;
        self.current_group = self.file.groups[nextGroupIdx].tasks;
        self.task_idx = 0;
        return true;
    }
};

pub const File = struct {
    scope: *Scope,
    options: Options,
    decls: []*Decl,
    groups: []*Group,
    tasks: []*Task,

    pub fn findGroup(self: *const File, group: []const u8) ?*Group {
        return self.scope.resolve(group, .group);
    }

    pub fn findTask(self: *const File, task_id: TaskId) ?*Task {
        const scope = blk: {
            if (task_id.groupName) |group_name| {
                if (self.scope.resolve(group_name, .group)) |symbol|
                    break :blk symbol.origin.group.scope;

                return null;
            }

            break :blk self.scope;
        };

        if (scope.resolveLocal(task_id.name, .task)) |task| {
            return task.origin.task;
        }

        return null;
    }

    pub fn taskIter(self: *const File) TaskIterator {
        return .{
            .file = self,
            .current_group = self.tasks,
            .group_idx = null,
            .task_idx = 0,
        };
    }
};

pub const Group = struct {
    name: ?[]const u8, // null = anonymous
    args: []const *Argument,
    decls: []*Decl,
    tasks: []*Task,
    scope: *Scope,
    desc: ?[]const u8,
    cwd: ?[]const u8,

    pub fn getTask(self: *const Group, name: []const u8) ?*Task {
        for (self.tasks) |task| {
            if (std.mem.eql(u8, task.name, name))
                return task;
        }

        return null;
    }
};

pub const Env = struct {
    key: []const u8,
    value: []const u8,
};

pub const Task = struct {
    st_ref: ast.Task,
    name: []const u8,
    args: []const *Argument,
    dependecies: []const TaskCall,
    private: bool,
    envs: []const Env,
    cwd: ?[]const u8,
    desc: ?[]const u8,
    scope: *Scope,
    body: StatementBlock,
    group: ?*Group = null,
};

// resolved argument — attributes unpacked into concrete fields
pub const Argument = struct {
    name: []const u8,
    type: ArgType,
    default: ?Value,
    is_positional: bool,

    short: ?u8,
    long: ?[]const u8,
    desc: ?[]const u8,

    pattern: ?[]const u8,

    int: bool,
};

//=========== Statements ===============

pub const StatementBlock = struct {
    scope: *Scope,
    statements: []Statement,
};

pub const Statement = union(enum) {
    decl: *Decl,
    process: ProcessStmt,
    task_call: TaskCall,
    for_stmt: ForStmt,
    switch_stmt: SwitchStmt,
    if_stmt: IfStmt,
    in_stmt: InStmt,
    parallel_block: ParallelBlock,
    expr: Expr, // else
};

pub const ParallelBlock = struct {
    parallel: Parallel,
    statements: []const ParallelBlockStatement,
};

pub const ParallelBlockStatement = struct {
    scope: *Scope,
    statement: Statement,
};

pub const InStmt = struct {
    subject: Expr,
    body: StatementBlock,
    @"else": ?StatementBlock,
};

pub const ProcessStmt = struct {
    nofail: bool,
    noecho: ?bool,
    script: bool,
    command: Expr,
};

pub const Capture = struct {
    target: Target(Capture),
    type: Type,
};

pub const Range = struct {
    left: Expr,
    right: ?Expr,
};

pub const ForSubject = union(enum) {
    range: Range,
    expr: Expr,
};

pub const Parallel = struct {
    jobs: ?Expr,
};

pub const ForStmt = struct {
    parallel: ?Parallel,
    subjects: []ForSubject,
    captures: []*Capture,
    body: StatementBlock,
};

pub const SwitchStmt = struct {
    pub const CasesStorage = SwitchCasesStorage(StatementBlock);

    subject: Expr,
    cases: CasesStorage,
    else_case: ?StatementBlock,
};

pub const IfStmt = struct {
    cond: Expr,
    then: StatementBlock,
    else_: ?StatementBlock,
};

pub const Decl = struct {
    targets: Target(Decl),
    value: Expr,
    type: Type,
    scope: *Scope,
    is_static: bool, // inferred by sema
};

pub fn Target(comptime T: type) type {
    return union(enum) {
        pub const Leaf = struct {
            parent: *T,
            name: ?[]const u8,
            type: Type,
        };
        exact: *Leaf,
        destructure: []const @This(),
    };
}

pub const TaskCall = struct {
    pub const Arg = union(enum) {
        default: Value,
        value: Expr,
    };
    pub const ArgsMap = std.array_hash_map.String(Arg);

    task: *Task,
    args: ArgsMap,
    same_group: bool,
};

//=============== expressions ==================

pub const Expr = union(enum) {
    pub const List = struct {
        pub const Item = struct {
            expr: *Expr,
            is_spread: bool,
        };
        items_type: Type,
        items: []const Item,
    };

    string: String,
    number_lit: f64,
    bool_lit: bool,
    list: List,
    tuple: TupleExpr,
    ident: ResolvedIdent, // name + what it resolved to
    binary: *BinaryExpr,
    unary: *UnaryExpr,
    if_expr: *IfExpr,
    switch_expr: *SwitchExpr,
    for_expr: *ForExpr,
    builtin_call: *BuiltinCall,
    /// null if not resolved
    lambda: LambdaExpr,
    lambda_call: *LambdaCall,
    process: *ProcessExpr,
    slice: *SliceExpr,
    in: *InExpr,
    @"continue",
    @"break",
    try_expr: *TryExpr,
    catch_expr: *CatchExpr,
    block_expr: *BlockExpr,
    parallel_block: *ParallelBlockExpr,
    unknown, // poison
};

pub const ParallelBlockExpr = struct {
    scope: *Scope,
    parallel: Parallel,
    bindings: []*Decl,
    result_expr: Expr,
};

pub const BlockExpr = struct {
    scope: *Scope,
    bindings: []*Decl,
    result_expr: Expr,
};

pub const CatchExpr = struct {
    subject: Expr,
    capture: ?*Capture,
    scope: *Scope,
    expr: Expr,
    type: Type,
};

pub const TryExpr = struct {
    subject: Expr,
    type: Type,
};

pub const InExpr = struct {
    subject: Expr,
    body: Expr,
    @"else": Expr,
    type: Type,
};

pub const TupleExpr = struct {
    types: []const Type,
    elements: []const Expr,
};

pub const SliceExpr = struct {
    operand: Expr,
    range: Range,
    type: Type,
};

pub const ProcessExpr = struct {
    nofail: bool,
    script: bool,
    command: Expr,
};

pub const LambdaTemplate = @"type".LambdaTemplate;

pub const LambdaInstance = struct {
    pub const Key = struct {
        template: *const @"type".LambdaTemplate,
        params: []const Type,

        pub const MapContext = struct {
            pub fn hash(_: @This(), value: Key) u64 {
                var hasher: std.hash.Wyhash = .init(0);
                updateHasher(.from(&hasher), value);
                return hasher.final();
            }

            pub fn eql(_: @This(), a: Key, b: Key) bool {
                if (a.template.template.node != b.template.template.node)
                    return false;

                if (a.params.len != b.params.len)
                    return false;

                for (a.params, b.params) |left, right| {
                    if (left.eq(right) == false)
                        return false;
                }

                return true;
            }

            pub fn updateHasher(hasher: lib.hash.Hasher, value: Key) void {
                hasher.update(std.mem.asBytes(&value.template.template.node));

                for (value.params) |param|
                    Type.MapContext.updateHasher(hasher, param);
            }
        };
    };
    pub const State = union(enum) {
        failed,
        in_progress,
        ok: *const LambdaInstance,
    };
    template: *const @"type".LambdaTemplate,
    params: []Capture,
    body: Expr,
    return_type: Type,
    scope: *Scope,
    is_static: bool,
};

pub const LambdaExpr = struct {
    template: *const LambdaTemplate,
    resolved: ?*const LambdaInstance,
};

pub const LambdaCall = struct {
    lambda: *const LambdaInstance,
    args: []const Expr,
};

pub const ForExpr = struct {
    parallel: ?Parallel,
    subjects: []ForSubject,
    captures: []*Capture,
    scope: *Scope,
    body: Expr,
    type: Type,
};

pub const SwitchExpr = struct {
    pub const CasesStorage = SwitchCasesStorage(Expr);
    subject: Expr,
    cases: CasesStorage,
    else_case: ?Expr,
    type: Type,
};

pub fn SwitchCasesStorage(comptime T: type) type {
    return std.hash_map.HashMapUnmanaged(
        Value,
        T,
        Value.MapContext,
        60,
    );
}

pub const IfExpr = struct {
    cond: Expr,
    then: Expr,
    @"else": Expr,
    type: Type, // both branches must match — filled by sema
};

pub const String = []const StringPart;

pub const StringPart = union(enum) {
    lit: []const u8,
    expr: Expr,
};

// after sema, ident carries its resolved symbol — no more string lookup at runtime
pub const ResolvedIdent = struct {
    name: []const u8,
    symbol: *Symbol,
};

pub const BuiltinCall = struct {
    function: functions.ResolvedFunction,
    args: []Expr,
};

pub const BinaryExpr = struct {
    op: BinaryOp,
    left: Expr,
    right: Expr,
    type: Type, // result type — filled by sema
};

pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    eq,
    neq,
    lt,
    gt,
    lt_eq,
    gt_eq,
    and_op,
    or_op,
    mod,

    pub fn format(self: @This(), w: *std.Io.Writer) !void {
        try w.print("{s}", .{@tagName(self)});
    }
};
pub const UnaryExpr = struct {
    op: UnaryOp,
    operand: Expr,
    type: Type,
};

pub const UnaryOp = enum { not_op, negate };
