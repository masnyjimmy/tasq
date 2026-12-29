const std = @import("std");
const lib = @import("lib");

const builtin = @import("builtin");
const build_options = @import("build_options");
const conzole = @import("conzole");

const AppContext = @import("Context.zig");

const Command = conzole.CommandWithContext(AppContext);

const Context = Command.Context;

const task_mod = @import("task.zig");

const DEFAULT_FILEPATH = "tasq";

fn GlobalPreHandler(ctx: *const Context) !void {
    if (ctx.root != ctx.current or ctx.args.len == 0) {
        if (ctx.has("help")) {
            try ctx.current.writeHelp(ctx.app.printer);
            ctx.stop();
            return;
        }
    }
}

fn PrintVersion(ctx: *const Context) !void {
    try ctx.app.printer.printStyled(
        ctx.app.allocator,
        .{ .fg = .bright_white },
        "version: {s}\n",
        .{build_options.version},
    );
}

fn RunTask(ctx: *const Context) !void {
    if (ctx.args.len == 0) {
        std.debug.panic("No task name provided", .{});
    }

    const task = ctx.args[0];
    const args = ctx.args[1..];

    if (std.mem.cutSuffix(u8, task, "?")) |val| {
        if (val.len == 0) {
            try task_mod.printTasksList(
                &ctx.app,
                ctx.getValueT("file", .string) orelse DEFAULT_FILEPATH,
                .default,
            );
        } else {
            try task_mod.printTaskUsage(
                &ctx.app,
                ctx.getValueT("file", .string) orelse DEFAULT_FILEPATH,
                val,
            );
        }

        return;
    }

    try task_mod.runTask(
        &ctx.app,
        ctx.getValueT("file", .string) orelse DEFAULT_FILEPATH,
        task,
        args,
    );
}

fn RunCheck(ctx: *const Context) !void {
    try task_mod.runCheck(
        &ctx.app,
        ctx.getValueT("file", .string) orelse DEFAULT_FILEPATH,
    );
}

fn ShowUsage(ctx: *const Context) !void {
    switch (ctx.args.len) {
        1 => {},
        else => std.debug.panic("Invalid number of arguments", .{}),
    }

    const taskName = ctx.args[0];

    try task_mod.printTaskUsage(
        &ctx.app,
        ctx.getValueT("file", .string) orelse DEFAULT_FILEPATH,
        taskName,
    );
}

fn RunList(ctx: *const Context) !void {
    const format = ctx.getValueT("format", .string) orelse "default";

    const map = lib.enums.generateEnumNameMap(task_mod.TaskListFormat);

    switch (map.get(format).?) {
        .default => try task_mod.printTasksList(
            &ctx.app,
            ctx.getValueT("file", .string) orelse DEFAULT_FILEPATH,
            .default,
        ),
        else => unreachable,
    }
}

fn RunLsp(ctx: *const Context) !void {
    const lsp = @import("lsp");

    try lsp.run(ctx.app.allocator, ctx.app.io);
}

fn RunEvaluate(ctx: *const Context) !void {
    switch (ctx.args.len) {
        1 => {},
        else => std.debug.panic("Invalid number of arguments", .{}),
    }

    const bind = ctx.args[0];

    try task_mod.runEvaluate(
        &ctx.app,
        bind,
        ctx.getValueT("file", .string) orelse DEFAULT_FILEPATH,
    );
}

fn Dump(ctx: *const Context) !void {
    const compiler = @import("compiler");

    const Target = enum {
        source,
        lex,
        tree,
        ir,

        const string = blk: {
            var out: []const u8 = "";

            const ti = @typeInfo(@This()).@"enum";
            const last = ti.field_names.len - 1;

            for (ti.field_names, 0..) |field_name, idx| {
                out = out ++ field_name;

                if (idx != last)
                    out = out ++ ", ";
            }

            break :blk out;
        };

        const map = lib.enums.generateEnumNameMap(@This());
    };

    switch (ctx.args.len) {
        1 => {},
        else => return ctx.fail("Invalid arguments, required [{s}]", .{Target.string}),
    }

    const target = Target.map.get(ctx.args[0]) orelse return ctx.fail("Invalid arguments, required [{s}]", .{Target.string});

    const cwd = std.Io.Dir.cwd();
    const source = try cwd.readFileAlloc(
        ctx.app.io,
        ctx.getValueT("file", .string) orelse DEFAULT_FILEPATH,
        ctx.app.allocator,
        .unlimited,
    );
    defer ctx.app.allocator.free(source);

    var diagnostics: compiler.Diagnostics = .init(ctx.app.allocator);
    defer diagnostics.deinit();

    const Dumper = struct {
        fn dump(c: *const Context, d: *compiler.Diagnostics, t: Target, s: []const u8) !void {
            var arena = std.heap.ArenaAllocator.init(c.app.allocator);
            defer arena.deinit();

            if (t == .source) {
                try c.app.printer.print(arena.allocator(), "{s}", .{s});
                return;
            }

            var lexer = compiler.Lexer.init(arena.allocator(), s);

            if (t == .lex) {
                var token = try lexer.next();
                while (token.kind != .eof) : (token = try lexer.next()) {
                    try c.app.printer.print(
                        c.app.allocator,
                        "{t: <15}:\t'{f}'\n",
                        .{ token.kind, lib.debug.vstring(token.lexeme) },
                    );
                }
                return;
            }

            const lex_tree = try compiler.token_tree.TreeReader.read(
                arena.allocator(),
                &lexer,
                d,
            );

            var cursor: compiler.token_tree.Cursor = .init(lex_tree);

            var parser = try compiler.Parser.init(
                arena.allocator(),
                &cursor,
                d,
            );

            const syntax_tree = try parser.parseFile();

            if (t == .tree) {
                try compiler.cst.debug.printTree(c.app.printer.writer, syntax_tree);
                return;
            }

            var sema = compiler.Sema.init(
                &arena,
                d,
            );

            const ir = try sema.analyseFile(syntax_tree);
            lib.debug.dump(ir, 4);
        }
    };

    try Dumper.dump(ctx, &diagnostics, target, source);

    const dd = @import("dump_diagnostics.zig");

    try dd.dump_diagnostics(
        ctx.app.allocator,
        source,
        ctx.getValueT("file", .string) orelse DEFAULT_FILEPATH,
        &diagnostics,
        ctx.app.printer,
    );
}

pub fn buildCommand(allocator: std.mem.Allocator) !*Command {
    var rootCmd = try Command.create(allocator, .{
        .name = "tasq",
        .brief = "task language cli",
        .persistent_pre_run = .set(GlobalPreHandler),
        .run = .set(RunTask),
        .unknown_flag_behaviour = .as_positional,
    });

    try rootCmd.addFlag(.{
        .name = "file",
        .brief = "Target file, overrides tasq",
        .global = true,
    }, .string);

    try rootCmd.addFlag(.{
        .name = "help",
        .brief = "Shows this help message",
        .global = true,
    }, .flag);

    _ = try rootCmd.createSub(.{
        .name = "--check",
        .brief = "Runs the diagnostics over source file",
        .run = .set(RunCheck),
    });

    _ = try rootCmd.createSub(.{
        .name = "--version",
        .brief = "Display app version",
        .run = .set(PrintVersion),
    });

    var listCmd = try rootCmd.createSub(.{
        .name = "--list",
        .brief = "Display list of tasks",
        .run = .set(RunList),
    });

    try listCmd.addFlag(
        .{
            .name = "format",
            .brief = std.fmt.comptimePrint("selects output format ({s})", .{
                comptime lib.@"comptime".join(
                    std.meta.fieldNames(task_mod.TaskListFormat),
                    "|",
                ),
            }),
        },
        .string,
    );

    _ = try rootCmd.createSub(.{
        .name = "--usage",
        .brief = "Display usage of task",
        .run = .set(ShowUsage),
    });

    _ = try rootCmd.createSub(.{
        .name = "--evaluate",
        .brief = "Print value of a binding",
        .run = .set(RunEvaluate),
    });

    var lspCmd = try rootCmd.createSub(.{
        .name = "--lsp",
        .brief = "Starts lsp server protocol on stdio",
        .run = .set(RunLsp),
    });

    try lspCmd.addFlag(.{
        .name = "stdio",
        .brief = "choose stdio as transport layer",
        .short = null,
    }, .flag);

    if (comptime builtin.optimize == .debug) {
        _ = try rootCmd.createSub(.{
            .name = "--dump",
            .brief = "dumps either ast tree or ir into stdout",
            .run = .set(Dump),
        });
    }

    return rootCmd;
}
