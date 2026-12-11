#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <ctype.h>
#include <time.h>

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1000000.0;
}

static void report(const char *name, double t0, int64_t chk) {
    printf("BENCH\t%s\t%.6f\t%lld\n", name, now_ms() - t0, (long long)chk);
}

__attribute__((noinline)) static int64_t pass_small(const char *s) {
    return (int64_t)strlen(s);
}

int main(int argc, char **argv) {
    int64_t sc = 1;
    if (argc > 1) {
        int64_t v = atoll(argv[1]);
        if (v > 0) sc = v;
    }

    // 1. str_concat_plus_1m
    double t0 = now_ms();
    size_t cap = 64, len = 0;
    char *acc = (char *)malloc(cap);
    int64_t n1m = 1000000LL * sc;
    for (int64_t i = 0; i < n1m; i++) {
        if (len + 2 > cap) {
            cap *= 2;
            acc = (char *)realloc(acc, cap);
        }
        acc[len++] = 'a';
    }
    acc[len] = '\0';
    report("str_concat_plus_1m", t0, (int64_t)len);
    free(acc);

    // 2. str_join_300k
    t0 = now_ms();
    int64_t n300k = 300000LL * sc;
    size_t jcap = (size_t)n300k * 8, jlen = 0;
    char *joined = (char *)malloc(jcap);
    for (int64_t i = 0; i < n300k; i++) {
        char buf[32];
        int n = snprintf(buf, sizeof(buf), i == 0 ? "%lld" : ",%lld", (long long)i);
        if (jlen + (size_t)n + 1 > jcap) {
            jcap *= 2;
            joined = (char *)realloc(joined, jcap);
        }
        memcpy(joined + jlen, buf, (size_t)n);
        jlen += (size_t)n;
    }
    joined[jlen] = '\0';
    report("str_join_300k", t0, (int64_t)jlen);
    free(joined);

    // 3. str_fstring_500k
    t0 = now_ms();
    int64_t fsum = 0;
    int64_t n500k = 500000LL * sc;
    for (int64_t i = 0; i < n500k; i++) {
        char buf[64];
        int n = snprintf(buf, sizeof(buf), "user_%lld:val=%lld", (long long)i, (long long)(i * 3));
        fsum = (fsum + n) & 0x3FFFFFFFLL;
    }
    report("str_fstring_500k", t0, fsum);

    // 4a. str_index_ascii_2m
    const char *pat = "abcdefghij";
    size_t alen = 10000;
    char *ascii_s = (char *)malloc(alen + 1);
    for (size_t k = 0; k < 1000; k++) memcpy(ascii_s + k * 10, pat, 10);
    ascii_s[alen] = '\0';
    t0 = now_ms();
    int64_t isum = 0;
    int64_t n2m = 2000000LL * sc;
    for (int64_t i = 0; i < n2m; i++) {
        size_t idx = (size_t)((i * 7919LL) % (int64_t)alen);
        if (ascii_s[idx] == 'a') isum++;
    }
    report("str_index_ascii_2m", t0, isum);

    // 5a. str_iter_ascii_2m
    t0 = now_ms();
    int64_t ia = 0;
    for (int64_t r = 0; r < 200 * sc; r++) {
        for (size_t k = 0; k < alen; k++) {
            if (ascii_s[k] == 'a') ia++;
        }
    }
    report("str_iter_ascii_2m", t0, ia);

    // 8. str_small_arc_pass_5m
    t0 = now_ms();
    const char *sm = "hello_nox";
    int64_t sms = 0;
    int64_t n5m = 5000000LL * sc;
    for (int64_t i = 0; i < n5m; i++) sms = (sms + pass_small(sm)) & 0x3FFFFFFFLL;
    report("str_small_arc_pass_5m", t0, sms);

    // 9. bytes_buffer_ops_2m
    t0 = now_ms();
    uint8_t *buf = (uint8_t *)malloc(alen);
    memcpy(buf, ascii_s, alen);
    int64_t bsum = 0;
    for (int64_t i = 0; i < n2m; i++) {
        size_t bi = (size_t)(i % (int64_t)alen);
        int64_t bv = buf[bi];
        buf[bi] = (uint8_t)((bv + 1) & 127);
        bsum = (bsum + bv) & 0x3FFFFFFFLL;
    }
    report("bytes_buffer_ops_2m", t0, bsum);

    free(buf);
    free(ascii_s);
    return 0;
}
