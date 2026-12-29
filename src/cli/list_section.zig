//! Output of the `list` command.
//!
//! One row per task (name, positionals, description), followed by an
//! optional wrapped line with the task's options. Options shared by a whole
//! group are printed once under the group header.
//!
//!   Tasks:
//!     build <target> [jobs:int]    Build the project
//!                                  -r, --release  --opt-level <string>="fast"
//!     clean                        Remove build artifacts
//!
//!     [docker]  Container helpers
//!       options: --tag <string>="latest"  -g, --registry <string> (required)
//!       up        Start containers
//!
//! Colors and the small shared helpers live in task.zig so that `list` and
//! `usage` always look the same.

const std = @import("std");

const compiler = @import("compiler");
const ir = compiler.ir;

const Context = @import("Context.zig");

// shared look & helpers (task.zig <-> list_section.zig import each other, which Zig allows)
const task_cmd = @import("task.zig");
const style = task_cmd.style;
const positionalArgs = task_cmd.positionalArgs;
const defaultText = task_cmd.defaultText;
const printSpaces = task_cmd.printSpaces;

/// spaces between the longest "name positional.." signature and its description
const LIST_DESC_GAP = 4;

/// spaces between two options on the same line
const LIST_OPTION_GAP = 2;

/// option lines wrap before this column
const LIST_WRAP_WIDTH = 100;

/// set to false for a compact list (signature + description only)
const LIST_SHOW_OPTIONS = true;

// ---------------------------------------------------------------------------
// pre-rendered rows
// ---------------------------------------------------------------------------

/// One option as shown in the list, e.g. "-j, --jobs <int>=4"
const ListedOption = struct {
    label: []const u8, // "-j, --jobs"
    type_name: []const u8, // " <int>" ("" for flags)
    meta: []const u8, // "=4", " (required)" or ""

    fn width(self: ListedOption) usize {
        return self.label.len + self.type_name.len + self.meta.len;
    }
};

/// One task row of the list, pre-rendered so column widths are known before printing.
const ListedTask = struct {
    name: []const u8,
    positionals: []const u8, // "<target> [jobs:int]" or ""
    desc: ?[]const u8,
    options: []const ListedOption,

    fn signatureWidth(self: ListedTask) usize {
        return self.name.len + if (self.positionals.len != 0) 1 + self.positionals.len else 0;
    }
};

fn maxSignatureWidth(rows: []const ListedTask) usize {
    var max: usize = 0;

    for (rows) |row| {
        max = @max(max, row.signatureWidth());
    }

    return max;
}

/// Short type name used in the list ("int", "number", "string", "string...").
fn typeLabel(arg: *ir.Argument) []const u8 {
    return switch (arg.type) {
        .flag => "flag",
        .string => "string",
        .list_string => "string...",
        .number => if (arg.int) "int" else "number",
        .list_number => if (arg.int) "int..." else "number...",
    };
}

/// "<name>" for required positionals, "[name]" for the ones with a default.
/// Non-string types are appended: "<count:int>".
fn positionalLabel(a: std.mem.Allocator, arg: *ir.Argument) ![]const u8 {
    const open: u8 = if (arg.default == null) '<' else '[';
    const close: u8 = if (arg.default == null) '>' else ']';

    if (arg.type == .string)
        return std.fmt.allocPrint(a, "{c}{s}{c}", .{ open, arg.name, close });

    return std.fmt.allocPrint(a, "{c}{s}:{s}{c}", .{ open, arg.name, typeLabel(arg), close });
}

/// "-s, --long", "-s" or "--long" (no alignment padding, unlike `optionLabel` in task.zig).
fn inlineOptionLabel(a: std.mem.Allocator, arg: *ir.Argument) ![]const u8 {
    if (arg.short) |short| {
        if (arg.long) |long|
            return std.fmt.allocPrint(a, "-{c}, --{s}", .{ short, long });

        return std.fmt.allocPrint(a, "-{c}", .{short});
    }

    if (arg.long) |long|
        return std.fmt.allocPrint(a, "--{s}", .{long});

    return arg.name;
}

fn listedOption(a: std.mem.Allocator, arg: *ir.Argument) !ListedOption {
    const type_name: []const u8 = if (arg.type == .flag)
        ""
    else
        try std.fmt.allocPrint(a, " <{s}>", .{typeLabel(arg)});

    const meta: []const u8 = if (arg.default == null)
        " (required)"
    else if (try defaultText(a, arg)) |text|
        try std.fmt.allocPrint(a, "={s}", .{text})
    else
        "";

    return .{
        .label = try inlineOptionLabel(a, arg),
        .type_name = type_name,
        .meta = meta,
    };
}

fn listedOptions(a: std.mem.Allocator, args: []const *ir.Argument) ![]ListedOption {
    const out = try a.alloc(ListedOption, args.len);

    for (args, out) |arg, *o| {
        o.* = try listedOption(a, arg);
    }

    return out;
}

fn buildListedTasks(a: std.mem.Allocator, tasks: anytype) ![]ListedTask {
    const rows = try a.alloc(ListedTask, tasks.len);

    for (tasks, rows) |task, *row| {
        const positional = positionalArgs(task);

        const labels = try a.alloc([]const u8, positional.len);
        for (positional, labels) |arg, *label| {
            label.* = try positionalLabel(a, arg);
        }

        row.* = .{
            .name = task.name,
            .positionals = try std.mem.join(a, " ", labels),
            .desc = task.desc,
            .options = if (LIST_SHOW_OPTIONS)
                try listedOptions(a, task.args[positional.len..])
            else
                &[_]ListedOption{},
        };
    }

    return rows;
}

// ---------------------------------------------------------------------------
// printing
// ---------------------------------------------------------------------------

/// Prints options flowed over as many lines as needed (wrapping at LIST_WRAP_WIDTH).
/// Every line starts at `col`; `label` (if any) leads the first line and
/// continuation lines are aligned after it.
fn printOptionLines(ctx: *const Context, options: []const ListedOption, col: usize, label: []const u8) !void {
    const p = ctx.printer;
    const a = ctx.allocator;

    const continuation_col = col + label.len;
    const available = LIST_WRAP_WIDTH -| continuation_col;

    var used: usize = 0;

    for (options, 0..) |opt, i| {
        const w = opt.width();

        if (i == 0) {
            try p.printStyled(a, style.task_desc, "\n{[v]s: <[w]}", .{ .v = "", .w = col });

            if (label.len != 0)
                try p.printStyled(a, style.list_options_label, "{s}", .{label});
        } else if (used + LIST_OPTION_GAP + w > available) {
            try p.printStyled(a, style.task_desc, "\n{[v]s: <[w]}", .{ .v = "", .w = continuation_col });
            used = 0;
        } else {
            try printSpaces(ctx, LIST_OPTION_GAP);
            used += LIST_OPTION_GAP;
        }

        try p.printStyled(a, style.option_name, "{s}", .{opt.label});

        if (opt.type_name.len != 0)
            try p.printStyled(a, style.type_name, "{s}", .{opt.type_name});

        if (opt.meta.len != 0)
            try p.printStyled(a, style.meta, "{s}", .{opt.meta});

        used += w;
    }
}

/// Prints:
///   name <pos1> [pos2:int]    description
///                             -v, --verbose  -j, --jobs <int>=4
fn printListedTask(ctx: *const Context, row: ListedTask, signature_col_width: usize) !void {
    const p = ctx.printer;

    p.indent();
    defer p.detend();

    const desc_col = signature_col_width + LIST_DESC_GAP;

    // signature
    try p.printStyled(ctx.allocator, style.task_name, "\n{s}", .{row.name});

    if (row.positionals.len != 0) {
        try p.printStyled(ctx.allocator, style.task_positional, " {s}", .{row.positionals});
    }

    // description (aligned)
    if (row.desc) |desc| {
        try printSpaces(ctx, desc_col - row.signatureWidth());
        try p.printStyled(ctx.allocator, style.task_desc, "{s}", .{desc});
    }

    // options, aligned with the description
    try printOptionLines(ctx, row.options, desc_col, "");
}

pub fn print(ctx: *const Context, file: *const ir.File) !void {
    const p = ctx.printer;

    // consider moving task reading into ir.File
    const tasks = try file.scope.readTasks(ctx.allocator);
    defer ctx.allocator.free(tasks);

    const groups = try file.scope.readGroups(ctx.allocator);
    defer ctx.allocator.free(groups);

    if (tasks.len == 0 and groups.len == 0) {
        try p.printStyled(ctx.allocator, style.notice, "no tasks available\n", .{});
        return;
    }

    // everything pre-rendered below lives only for this call
    var arena: std.heap.ArenaAllocator = .init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    try p.printStyled(ctx.allocator, style.list_title, "Tasks:", .{});

    const root_rows = try buildListedTasks(a, file.tasks);
    const root_width = maxSignatureWidth(root_rows);

    for (root_rows) |row| {
        try printListedTask(ctx, row, root_width);
    }

    for (file.groups) |group| {
        // blank line between sections
        try p.print(ctx.allocator, "\n", .{});

        p.indent();
        defer p.detend();

        //TODO: handle properly anonymous groups
        try p.printStyled(
            ctx.allocator,
            style.group_name,
            "\n[{s}]",
            .{group.name orelse "<anonymous>"},
        );

        if (group.desc) |desc| {
            try p.printStyled(ctx.allocator, style.group_desc, "  {s}", .{desc});
        }

        // options every task of the group accepts, shown once instead of per task
        if (LIST_SHOW_OPTIONS and group.args.len != 0) {
            const shared = try listedOptions(a, group.args);

            p.indent();
            defer p.detend();

            try printOptionLines(ctx, shared, 0, "options: ");
        }

        // each group is aligned on its own
        const rows = try buildListedTasks(a, group.tasks);
        const group_width = maxSignatureWidth(rows);

        for (rows) |row| {
            try printListedTask(ctx, row, group_width);
        }
    }

    try p.print(ctx.allocator, "\n", .{});
}
