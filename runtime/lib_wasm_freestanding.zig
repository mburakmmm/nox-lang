//! Faz 10 (WASM): `wasm32-freestanding` çalışma zamanı kökü (ADR-013). libc YOKTUR; dış dünya yalnızca `nox_host` import'larıdır (`wasm_host.zig`).
//! `lib_wasm.zig`nin (wasi) aynı çekirdeği: asap/arc/döngü çözücü/errors/str/format/dict/list ve asenkron benzetimi (`bridge_wasm.zig`).
//! libc'ye dayanan stdlib kabukları (fs, crypto'nun sistem rastgeleliği, os'un getenv'i) burada ya hiç yoktur ya da host çağrısına bağlanır.

const std = @import("std");
const builtin = @import("builtin");
const host = @import("wasm_host.zig");
pub const wasm_libc = @import("wasm_libc.zig");

pub const std_options: std.Options = .{
    .unexpected_error_tracing = false,
};

const wasm_options = @import("wasm_options");

/// İş parçacıklı kip (ADR-015): çok iş parçacıklı wasm'de Zig'in varsayılan panic işleyicisi ve `WasmAllocator`ı derlenmez; kilitli ayırıcı + minimal panic.
pub const panic = if (wasm_options.threads) @import("wasm_panic.zig").panic else std.debug.FullPanic(std.debug.defaultPanic);
pub const os = if (wasm_options.threads) struct {
    pub const heap = struct {
        pub const page_allocator = @import("wasm_mt_alloc.zig").allocator;
    };
} else struct {};
pub const pool_bridge = if (wasm_options.threads) @import("async_rt/pool_bridge.zig") else struct {};
/// v2.9.0 (E4.2): havuzsuz kipte `nox_pool_set_workers`/`nox_pool_workers` saplamaları.
pub const pool_size_stub = if (wasm_options.threads) struct {} else @import("async_rt/pool_size_stub.zig");
/// v2.9.0 (E4.4): `--reactor` modülünün `_initialize`/`nox_alloc`/`nox_free`/`nox_error` dışa aktarımları ve sarmalayıcı ilkelleri (yalnız varsayılan kip).
pub const wasm_reactor = if (wasm_options.threads or wasm_options.asyncify) struct {} else @import("wasm_reactor.zig");

pub const asap = @import("alloc/asap.zig");
pub const arc = @import("alloc/arc.zig");
pub const dispatch_registry = @import("alloc/dispatch_registry.zig");
pub const diag_sink = @import("diag_sink");
pub const lowlevel = @import("alloc/lowlevel.zig");
pub const cycle_detector = @import("alloc/cycle_detector.zig");
pub const defer_stack = @import("alloc/defer_stack.zig");
pub const errors = @import("errors/handle.zig");
pub const async_bridge = @import("async_rt/bridge.zig");
pub const task_local = @import("async_rt/task_local.zig");
pub const str = @import("str.zig");
pub const format = @import("format.zig");
pub const dict = @import("collections/dict.zig");
pub const shared_list = @import("collections/shared_list.zig");
pub const shared_obj = @import("alloc/shared_obj.zig");
pub const list_sort = @import("collections/list_sort.zig");
pub const list_ops = @import("collections/list_ops.zig");
pub const strings_shim = @import("stdlib_shims/strings.zig");
pub const math_shim = @import("stdlib_shims/math.zig");
pub const path_shim = @import("stdlib_shims/path.zig");
pub const json_shim = @import("stdlib_shims/json.zig");
pub const unicode_shim = @import("stdlib_shims/unicode.zig");
pub const atomic_shim = @import("stdlib_shims/atomic.zig");
pub const regex_shim = @import("stdlib_shims/regex.zig");
pub const gzip_shim = @import("stdlib_shims/gzip.zig");
pub const zlib_shim = @import("stdlib_shims/zlib.zig");
pub const csv_shim = @import("stdlib_shims/csv.zig");
pub const base64_shim = @import("stdlib_shims/base64.zig");
pub const bigint_shim = @import("stdlib_shims/bigint.zig");
pub const tar_shim = @import("stdlib_shims/tar.zig");
pub const zstd_shim = @import("stdlib_shims/zstd.zig");
pub const zip_shim = @import("stdlib_shims/zip.zig");
pub const time_shim = @import("stdlib_shims/time.zig");
pub const os_shim = @import("stdlib_shims/os.zig");
pub const dns_shim = @import("stdlib_shims/dns.zig");
pub const signal_shim = @import("stdlib_shims/signal.zig");
pub const task_wait = @import("stdlib_shims/task_wait.zig");
pub const terminal_shim = @import("stdlib_shims/terminal.zig");
pub const tz_shim = @import("stdlib_shims/tz.zig");
pub const udp_shim = @import("stdlib_shims/udp.zig");
pub const io_shim = @import("stdlib_shims/io.zig");
pub const random_shim = @import("stdlib_shims/random.zig");
pub const crypto_shim = @import("stdlib_shims/crypto.zig");
pub const wasm_vfs_host = @import("wasm_vfs_host.zig");
pub const fs_shim = @import("stdlib_shims/fs.zig");
pub const http_wasm_shim = @import("stdlib_shims/http_wasm.zig");
pub const websocket_wasm_shim = @import("stdlib_shims/websocket_wasm.zig");
pub const tcp_modules_wasm_shim = @import("stdlib_shims/tcp_modules_wasm.zig");
pub const pg_wasm_shim = @import("stdlib_shims/pg_wasm.zig");
pub const mysql_wasm_shim = @import("stdlib_shims/mysql_wasm.zig");
pub const grpc_shim = @import("stdlib_shims/grpc.zig");
pub const redis_shim = @import("stdlib_shims/redis.zig");
pub const process_wasm_shim = @import("stdlib_shims/process_wasm.zig");
pub const sqlite_shim = @import("stdlib_shims/sqlite.zig");
pub const wasm_libc_sqlite = @import("wasm_libc_sqlite.zig");

/// Aşama 7.1: runtime yapıt sözleşmesi damgası (bkz. `shared/abi_layout.zig` `ABI_STAMP`); derleyici bağlamadan önce doğrular.
export const nox_rt_abi_stamp: [@import("abi_layout").ABI_STAMP.len:0]u8 = @import("abi_layout").ABI_STAMP.*;

comptime {
    if (wasm_options.threads) _ = pool_bridge;
    if (!wasm_options.threads) _ = pool_size_stub;
    if (!wasm_options.threads and !wasm_options.asyncify) _ = wasm_reactor;
    _ = asap;
    _ = arc;
    _ = dispatch_registry;
    _ = diag_sink;
    _ = lowlevel;
    _ = cycle_detector;
    _ = defer_stack;
    _ = errors;
    _ = async_bridge;
    _ = task_local;
    _ = str;
    _ = @import("unicode.zig");
    _ = @import("unicode_norm.zig");
    _ = format;
    _ = dict;
    _ = shared_list;
    _ = shared_obj;
    _ = list_sort;
    _ = list_ops;
    _ = host;
    _ = wasm_libc;
    _ = strings_shim;
    _ = math_shim;
    _ = path_shim;
    _ = json_shim;
    _ = unicode_shim;
    _ = atomic_shim;
    _ = regex_shim;
    _ = gzip_shim;
    _ = zlib_shim;
    _ = csv_shim;
    _ = base64_shim;
    _ = bigint_shim;
    _ = tar_shim;
    _ = zstd_shim;
    _ = zip_shim;
    _ = time_shim;
    _ = os_shim;
    _ = dns_shim;
    _ = signal_shim;
    _ = task_wait;
    _ = terminal_shim;
    _ = tz_shim;
    _ = udp_shim;
    _ = io_shim;
    _ = random_shim;
    _ = crypto_shim;
    _ = wasm_vfs_host;
    _ = fs_shim;
    _ = http_wasm_shim;
    _ = websocket_wasm_shim;
    _ = tcp_modules_wasm_shim;
    _ = pg_wasm_shim;
    _ = mysql_wasm_shim;
    _ = grpc_shim;
    _ = redis_shim;
    _ = process_wasm_shim;
    _ = sqlite_shim;
    _ = wasm_libc_sqlite;
}
