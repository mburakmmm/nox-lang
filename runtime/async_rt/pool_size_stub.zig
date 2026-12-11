//! v2.9.0 (E4.2): M:N havuzu OLMAYAN çalışma zamanı türevlerinde (iş parçacıksız wasm, freestanding) `nox.tasks.set_pool_workers` /
//! `pool_workers`in karşılığı: havuz yoktur, ikisi de 0 döner (`pool_bridge.zig`deki gerçek uygulamayla aynı sözleşme).
pub export fn nox_pool_set_workers(rt: ?*anyopaque, n: i64) callconv(.c) i64 {
    _ = rt;
    _ = n;
    return 0;
}

pub export fn nox_pool_workers(rt: ?*anyopaque) callconv(.c) i64 {
    _ = rt;
    return 0;
}
