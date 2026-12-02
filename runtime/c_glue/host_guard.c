/* UR-015 (NoxPy, v2.2.117; kullanıcı kararı 2026-11-29): `--host-abi` çağrılarında bellek yetersizliği bariyeri.
 *
 * `nox_host_guarded(ctx, body, frame)` her host çağrısının (ve modül başlatmanın, async işçinin) C girişinde çalışır: atlama noktasını kurar, bağlama
 * (iş parçacığı kimliğiyle) kaydeder ve gövdeyi çağırır. Bu bağlamda çalışma zamanının ayırıcısı başarısız olursa (`runtime/host.zig` `hostOomHook`)
 * `nox_host_oom_longjmp` ile buraya geri dönülür: çağrı `NOX_HOST_ERR_NOMEM` döner, bağlam zehirlenir; süreç ve diğer bağlamlar yaşar.
 *
 * Yığın ÇÖZÜLMEZ (İlke #3: unwind tablosu yok; atlanan Nox çerçevelerinin temizliği çalışmaz — bağlam bu yüzden yalnızca yok edilebilir):
 *   x86-64 (Windows dahil): `__builtin_setjmp`/`__builtin_longjmp` — yalnızca çerçeve/yığın işaretçisi + devam adresi (MSVC `longjmp`ın aksine
 *   `RtlUnwindEx` çağırmaz; QBE/LLVM Nox çerçevelerinin `.pdata`sı gerekmez).
 *   aarch64 (macOS/Linux): `_setjmp`/`_longjmp` (sinyal maskesi ve çözme yok).
 * Atlama, görev fiber yığınından iş parçacığının asıl yığınına da yapılabilir (fiber bırakılır). */
#include <stdint.h>

#if defined(__wasm__) || defined(__wasm32__) || defined(NOX_FREESTANDING)
/* Host ABI yalnızca masaüstü hedeflerdedir. */
#else

#if defined(__x86_64__) || defined(_M_X64)
typedef void *nox_jb[5];
#define NOX_SETJMP(b) __builtin_setjmp(b)
#define NOX_LONGJMP(b) __builtin_longjmp((b), 1)
#elif defined(__ANDROID__) && defined(__aarch64__)
/* Android çalışma zamanı nesnesi libc başlıkları olmadan (`zig build-obj`, NDK yalnız son bağlamada) derlenir: `<setjmp.h>` yok. Bionic
 * arm64 `jmp_buf` = `long[_JBLEN]`, `_JBLEN` 32; `_setjmp`/`_longjmp` bionic'te tanımlıdır (clang `_setjmp`i returns_twice tanır). */
typedef long nox_jb[32];
extern int _setjmp(long *env);
extern void _longjmp(long *env, int val) __attribute__((noreturn));
#define NOX_SETJMP(b) _setjmp(b)
#define NOX_LONGJMP(b) _longjmp((b), 1)
#elif defined(__APPLE__) && defined(__aarch64__) && !defined(__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__)
/* iOS/simülatör çalışma zamanı nesnesi de libc başlıksız derlenir. Darwin arm64 `jmp_buf` = `int[_JBLEN]`, `_JBLEN` = (14 + 8 + 2) * 2 = 48;
 * `_setjmp`/`_longjmp` libSystem'dedir. macOS masaüstü başlıklı yoldan devam eder. */
typedef int nox_jb[48];
extern int _setjmp(int *env);
extern void _longjmp(int *env, int val) __attribute__((noreturn));
#define NOX_SETJMP(b) _setjmp(b)
#define NOX_LONGJMP(b) _longjmp((b), 1)
#else
#include <setjmp.h>
typedef jmp_buf nox_jb;
#define NOX_SETJMP(b) _setjmp(b)
#define NOX_LONGJMP(b) _longjmp((b), 1)
#endif

extern int32_t nox_host_guard_push(void *ctx, void *buf);
extern void nox_host_guard_pop(void *ctx, void *buf);
extern int32_t nox_host_after_oom(void *ctx, void *buf);

typedef int32_t (*nox_host_body_fn)(void *frame);

__attribute__((noinline)) int32_t nox_host_guarded(void *ctx, nox_host_body_fn body, void *frame) {
    nox_jb jb;
    void *volatile vctx = ctx;
    int32_t pushed = nox_host_guard_push(ctx, (void *)jb);
    if (NOX_SETJMP(jb)) {
        void *c = vctx;
        int32_t st = nox_host_after_oom(c, (void *)jb);
        nox_host_guard_pop(c, (void *)jb);
        return st;
    }
    int32_t st = body(frame);
    if (pushed) nox_host_guard_pop(ctx, (void *)jb);
    return st;
}

__attribute__((noinline, noreturn)) void nox_host_oom_longjmp(void *buf) {
    NOX_LONGJMP(*(nox_jb *)buf);
#if !(defined(__x86_64__) || defined(_M_X64))
    __builtin_unreachable();
#endif
}

#endif
