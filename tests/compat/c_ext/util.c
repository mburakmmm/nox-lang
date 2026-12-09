/* `extern def` / `@ffi.callback` uyumluluk testlerinin C yardımcıları (Aşama 7.4c: eski `tests/compat/zig_ext/util.zig`in
 * birebir C karşılığı; testler Zig'siz `cc -c` ile derler). Nox `str` ve `list[str]` düzeni runtime ABI'sidir (v1.18.0):
 * `str` verisinin 8 bayt önünde uzunluk|ascii-bayrağı başlığı, `list` yükü {len, cap, data*} + satır içi tampon. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>

int64_t triple(int64_t x) { return x * 3; }

uint8_t nox_test_u8_inc(uint8_t x) { return (uint8_t)(x + 1); }

/* Kasıtlı "kirli" üst bitler: çağıran u8 etiketini korumalı (yalnız alt 8 bit = 42 anlamlıdır). */
uint32_t nox_test_u8_dirty(void) { return 0xABCD002Au; }

typedef int64_t (*cb2_t)(int64_t, int64_t, void *);
int64_t nox_test_invoke_callback(cb2_t cb, int64_t a, int64_t b, void *userdata) {
    if (!cb) return -1;
    return cb(a, b, userdata);
}

typedef int64_t (*cb1_t)(int64_t, void *);
static cb1_t stored_cb;
static void *stored_ud;
void nox_test_cb_store(cb1_t cb, void *userdata) {
    stored_cb = cb;
    stored_ud = userdata;
}
int64_t nox_test_cb_fire(int64_t x) {
    if (!stored_cb) return -1;
    return stored_cb(x, stored_ud);
}

/* Yabancı bir OS iş parçacığından geri çağrı (POSIX; Windows'ta hiçbir şey yapmaz). */
typedef int32_t (*thread_cb_t)(int32_t, void *, double);
#ifndef _WIN32
#include <pthread.h>
static pthread_t fire_thread;
static int fire_started;
static struct { thread_cb_t cb; void *ud; int32_t n; } fire_args;
static void *thread_body(void *arg) {
    (void)arg;
    for (int32_t i = 0; i < fire_args.n; i++) (void)fire_args.cb(i, fire_args.ud, (double)i * 0.5);
    return NULL;
}
#endif
void nox_test_thread_fire(thread_cb_t cb, void *userdata, int32_t n) {
#ifndef _WIN32
    if (!cb) return;
    fire_args.cb = cb;
    fire_args.ud = userdata;
    fire_args.n = n;
    if (pthread_create(&fire_thread, NULL, thread_body, NULL) == 0) fire_started = 1;
#else
    (void)cb; (void)userdata; (void)n;
#endif
}
void nox_test_thread_join(void) {
#ifndef _WIN32
    if (fire_started) pthread_join(fire_thread, NULL);
    fire_started = 0;
#endif
}

extern void *nox_rc_alloc(void *rt, size_t payload_size);
extern int64_t nox_dict_get(void *rt, void *dp, int32_t key_is_str, int64_t key);
extern void nox_rc_retain(void *ptr);

static char *make_nox_str(void *rt, const char *bytes, size_t len) {
    unsigned char *base = nox_rc_alloc(rt, 8 + len + 1);
    if (!base) return NULL;
    int64_t hdr = (int64_t)len; /* ascii bayrağı (bit 61) = 0: bilinmiyor */
    memcpy(base, &hdr, 8);
    memcpy(base + 8, bytes, len);
    base[8 + len] = 0;
    return (char *)(base + 8);
}

char *nox_test_make_greeting(void *rt, const char *name) {
    if (!name) return NULL;
    char buf[256];
    int n = snprintf(buf, sizeof buf, "merhaba, %s", name);
    if (n < 0 || (size_t)n >= sizeof buf) return NULL;
    return make_nox_str(rt, buf, (size_t)n);
}

char *nox_test_dict_lookup(void *rt, void *d, const char *key) {
    if (!key) return NULL;
    int64_t v = nox_dict_get(rt, d, 1, (int64_t)(intptr_t)key);
    if (v == 0) return NULL;
    void *p = (void *)(intptr_t)v;
    nox_rc_retain(p);
    return p;
}

void *nox_test_make_list(void *rt, int64_t n) {
    if (n < 0) return NULL;
    size_t count = (size_t)n, header = 24;
    unsigned char *bytes = nox_rc_alloc(rt, header + 8 * count);
    if (!bytes) return NULL;
    int64_t c = (int64_t)count;
    uint64_t data = (uint64_t)(uintptr_t)(bytes + header);
    memcpy(bytes, &c, 8);
    memcpy(bytes + 8, &c, 8);
    memcpy(bytes + 16, &data, 8);
    for (size_t i = 0; i < count; i++) {
        char buf[32];
        int k = snprintf(buf, sizeof buf, "item_%zu", i);
        char *item = make_nox_str(rt, buf, (size_t)k);
        if (!item) return NULL;
        int64_t slot = (int64_t)(intptr_t)item;
        memcpy(bytes + header + 8 * i, &slot, 8);
    }
    return bytes;
}
