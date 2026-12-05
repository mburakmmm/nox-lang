//! K6 (selfhost Aşama 5, kullanıcı kararı 2026-12-04): CLI testlerinin çalıştırdığı derleyici ikilisi. `NOXC_BIN` ortam değişkeni verilmişse (boş değilse)
//! o ikili (ör. `NOXC_BIN=zig-out/bin/noxc-nox`), aksi halde `zig-out/bin/noxc`. Göreli yol depo köküne (test sürecinin çalışma dizinine) göredir.
//! Windows'ta `noxc-nox` yoktur (nightly Windows'ta desteklenmez); orada her zaman varsayılan kullanılır.
//! Kapsam dışı: Zig'e özgü yüzeyi sınayan testler (`selfhost_obj`, `selfhost_contract`, `tokens_ast`, LSP, bindgen) sabit `zig-out/bin/noxc` kullanır.

const std = @import("std");
const builtin = @import("builtin");

pub const default_rel = "zig-out/bin/noxc";

pub fn rel() []const u8 {
    if (comptime builtin.os.tag == .windows) return default_rel;
    if (std.testing.environ.getPosix("NOXC_BIN")) |v| {
        if (v.len > 0) return v;
    }
    return default_rel;
}

/// `cwd` altında mutlak yol (`NOXC_BIN` zaten mutlaksa olduğu gibi).
pub fn abs(a: std.mem.Allocator, cwd: []const u8) ![]const u8 {
    const r = rel();
    if (std.fs.path.isAbsolute(r)) return a.dupe(u8, r);
    return std.fs.path.join(a, &.{ cwd, r });
}

test "noxc_bin: varsayılan ya da NOXC_BIN" {
    const r = rel();
    try std.testing.expect(r.len > 0);
    // Windows'ta `Environ.getPosix` derlenmez (`GlobalBlock.view` yok); orada `rel()` her zaman varsayılandır.
    if (comptime builtin.os.tag == .windows) {
        try std.testing.expectEqualStrings(default_rel, r);
    } else if (std.testing.environ.getPosix("NOXC_BIN") == null) try std.testing.expectEqualStrings(default_rel, r);
    const p = try abs(std.testing.allocator, "/repo");
    defer std.testing.allocator.free(p);
    try std.testing.expect(std.fs.path.isAbsolute(p));
}
