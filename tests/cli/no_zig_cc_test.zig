//! Aşama 7.2a (v2.2.212, kullanıcı kararı 2026-12-08): yerel derleme `zig cc`'ye DÜŞMEZ. PATH'te `zig`, `cc` ve `qbe` var ama `clang` yokken
//! `noxc build` LLVM yolunu `zig cc` ile seçmemeli; QBE notunu basıp QBE + `cc` ile bağlamalı (`.ll` üretilmez) ve program çalışmalı.
//! (Eski v2.0 madde 2 `zig_cc_fallback_test`inin tersi.)

const std = @import("std");
const noxc_bin = @import("noxc_bin.zig");
const builtin = @import("builtin");

fn which(gpa: std.mem.Allocator, io: std.Io, name: []const u8) !?[]u8 {
    const cmd = try std.fmt.allocPrint(gpa, "command -v {s}", .{name});
    defer gpa.free(cmd);
    const r = try std.process.run(gpa, io, .{ .argv = &.{ "sh", "-c", cmd } });
    defer gpa.free(r.stderr);
    if (r.term != .exited or r.term.exited != 0) {
        gpa.free(r.stdout);
        return null;
    }
    const t = std.mem.trim(u8, r.stdout, " \n\r");
    const out = try gpa.dupe(u8, t);
    gpa.free(r.stdout);
    return out;
}

test "yerel derleme: PATH'te clang yokken zig cc kullanilmaz, QBE + cc ile derler ve calisir" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const io = std.testing.io;
    const gpa = std.testing.allocator;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path_buf);
    const dir = try gpa.dupe(u8, path_buf[0..len]);
    defer gpa.free(dir);

    try tmp.dir.createDir(io, "noclang", .default_dir);
    const bin_dir = try std.fmt.allocPrint(gpa, "{s}/noclang", .{dir});
    defer gpa.free(bin_dir);
    var have_zig = false;
    // Linux'ta GCC sürücüsü `as`/`ld`yi PATH'te arar (macOS `cc` = clang, kendi araçlarını bulur); varsa onlar da bağlanır.
    for ([_][]const u8{ "zig", "cc", "qbe", "sh", "as", "ld" }) |tool| {
        const p = (try which(gpa, io, tool)) orelse {
            if (std.mem.eql(u8, tool, "zig") or std.mem.eql(u8, tool, "as") or std.mem.eql(u8, tool, "ld")) continue;
            return error.SkipZigTest;
        };
        defer gpa.free(p);
        if (std.mem.eql(u8, tool, "zig")) have_zig = true;
        const link = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ bin_dir, tool });
        defer gpa.free(link);
        try std.Io.Dir.symLinkAbsolute(io, p, link, .{});
    }

    try tmp.dir.writeFile(io, .{ .sub_path = "prog.nox", .data = "print(6 * 7)\n" });
    const src = try std.fmt.allocPrint(gpa, "{s}/prog.nox", .{dir});
    defer gpa.free(src);
    const out = try std.fmt.allocPrint(gpa, "{s}/prog_bin", .{dir});
    defer gpa.free(out);

    var env_map = try std.testing.environ.createMap(gpa);
    defer env_map.deinit();
    try env_map.put("PATH", bin_dir);

    const build = try std.process.run(gpa, io, .{
        .argv = &.{ noxc_bin.rel(), "build", "-o", out, src },
        .environ_map = &env_map,
    });
    defer gpa.free(build.stdout);
    defer gpa.free(build.stderr);
    if (build.term != .exited or build.term.exited != 0) {
        std.debug.print("derleme basarisiz (zig={}): {s}\n", .{ have_zig, build.stderr });
        return error.BuildFailed;
    }
    // `zig` PATH'te olsa bile LLVM yolu seçilmedi: QBE notu basıldı, `.ll` yok, `.ssa` var.
    try std.testing.expect(std.mem.indexOf(u8, build.stderr, "clang not found, using the QBE backend") != null);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "prog_bin.ll", .{}));
    try tmp.dir.access(io, "prog_bin.ssa", .{});

    const run = try std.process.run(gpa, io, .{ .argv = &.{out} });
    defer gpa.free(run.stdout);
    defer gpa.free(run.stderr);
    try std.testing.expectEqualStrings("42\n", run.stdout);
}
