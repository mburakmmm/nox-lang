/* v2.9.19 (FD3.1): `@repr("C")` sınıfların `extern def` sınırı — değerle geçiş/dönüş (C ABI sınıflandırması: küçük tamsayı
 * struct, HFA, karışık tamsayı+kayan nokta, > 16 bayt), `ptr[C]` geri kopyası, iç içe struct ve sabit diziler, `@packed` işaretçiyle. */
#include <stdbool.h>
#include <stdint.h>

typedef struct { int32_t x; int32_t y; } Pt;              /* 8 bayt, tamsayı */
typedef struct { double x; double y; } Vec2;              /* HFA (2 x double) */
typedef struct { float r, g, b, a; } Rgba;                /* HFA (4 x float) */
typedef struct { int64_t id; double w; } Mixed;           /* x86-64: INTEGER + SSE */
typedef struct { uint8_t tag; bool ok; int16_t s; float f; } Small;  /* dar alanlar, 8 bayt */
typedef struct { Pt a; Pt b; int64_t n; } Seg;            /* iç içe, 24 bayt (> 16) */
typedef struct { int32_t v[3]; Vec2 pts[2]; uint8_t k; } Arr; /* sabit diziler */
typedef struct __attribute__((packed)) { uint8_t a; int32_t b; uint16_t c; } Pk; /* paketli, 7 bayt */

int64_t cs_pt_sum(Pt p) { return (int64_t)p.x + p.y; }
Pt cs_pt_make(int32_t x, int32_t y) { Pt p = {x, y}; return p; }
double cs_vec_dot(Vec2 a, Vec2 b) { return a.x * b.x + a.y * b.y; }
Vec2 cs_vec_scale(Vec2 v, double k) { Vec2 r = {v.x * k, v.y * k}; return r; }
Rgba cs_rgba_inv(Rgba c) { Rgba r = {1.0f - c.r, 1.0f - c.g, 1.0f - c.b, c.a}; return r; }
double cs_mixed(Mixed m) { return (double)m.id + m.w; }
Mixed cs_mixed_make(int64_t id, double w) { Mixed m = {id, w}; return m; }
int64_t cs_small(Small s) { return (int64_t)s.tag * 1000 + (s.ok ? 100 : 0) + s.s + (int64_t)s.f; }
Small cs_small_make(void) { Small s = {200, true, -7, 2.5f}; return s; }
int64_t cs_seg_len2(Seg s) { int64_t dx = s.b.x - s.a.x, dy = s.b.y - s.a.y; return dx * dx + dy * dy + s.n; }
Seg cs_seg_make(int32_t k) { Seg s = {{k, k + 1}, {k + 2, k + 3}, (int64_t)k * 10}; return s; }
double cs_arr_sum(Arr a) { return a.v[0] + a.v[1] + a.v[2] + a.pts[0].x + a.pts[0].y + a.pts[1].x + a.pts[1].y + a.k; }
Arr cs_arr_make(void) { Arr a = {{1, 2, 3}, {{0.5, 1.5}, {2.5, 3.5}}, 9}; return a; }
/* Kayıt baskısı (x86-64): 6 tamsayı argümandan sonra struct yığında geçmeli. */
int64_t cs_many(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e, Mixed m) { return a + b + c + d + e + m.id + (int64_t)m.w; }

/* `ptr[C]`: C yerinde değiştirir, Nox geri kopyalar. */
void cs_pt_move(Pt *p, int32_t dx) { p->x += dx; p->y -= dx; }
void cs_seg_flip(Seg *s) { Pt t = s->a; s->a = s->b; s->b = t; s->n = -s->n; }
void cs_arr_fill(Arr *a) { for (int i = 0; i < 3; i++) a->v[i] *= 10; a->pts[1].y = 99.0; a->k = 255; }
int64_t cs_pk_read(const Pk *p) { return (int64_t)p->a * 100000 + (int64_t)p->b * 10 + p->c; }
void cs_pk_bump(Pk *p) { p->a += 1; p->b += 1; p->c += 1; }

/* v2.9.19 (FD3.2): `BytesView` — Nox -> C (işaretçi + uzunluk), C -> Nox (struct dönüşü, geri çağrı parametresi). */
#include <stddef.h>
typedef struct { const uint8_t *p; size_t n; } BV;
static const uint8_t cs_blob[] = {1, 2, 3, 250, 0, 7};
int64_t cs_bv_sum(const uint8_t *p, size_t n) { int64_t s = 0; for (size_t i = 0; i < n; i++) s += p[i]; return s; }
int64_t cs_bv_sum2(const uint8_t *a, size_t na, int64_t k, const uint8_t *b, size_t nb) { return cs_bv_sum(a, na) * k + cs_bv_sum(b, nb); }
BV cs_bv_blob(void) { BV v = {cs_blob, sizeof cs_blob}; return v; }
BV cs_bv_empty(void) { BV v = {NULL, 0}; return v; }
typedef int64_t (*bv_cb_t)(const uint8_t *, size_t, void *);
int64_t cs_bv_feed(bv_cb_t cb, void *ud) { return cb(cs_blob + 1, 4, ud) + cb(cs_blob, 0, ud); }
/* v2.9.21: BytesView argümanı + geri çağrı: iki yarıyı ayrı ayrı verir. */
int64_t cs_bv_split(const uint8_t *p, size_t n, bv_cb_t cb, void *ud) { size_t h = n / 2; return cb(p, h, ud) * 1000 + cb(p + h, n - h, ud); }
