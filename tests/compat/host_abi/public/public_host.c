/* UR-016.3–16.5 (v2.2.116): `--export-public --export-modules errors --specialize ...` ile hiç `@export` içermeyen bir paketin C'den çağrılması. */
#include "nox_host.h"
#include <stdio.h>
#include <string.h>

NoxHostStatus nox_host_module_init_pub(NoxHostContext *ctx, NoxHostError **err);
void nox_host_module_fini_pub(NoxHostContext *ctx);
NoxHostStatus nox_host_export_pub_add(NoxHostContext *, int64_t, int64_t, int64_t *, NoxHostError **);
NoxHostStatus nox_host_export_pub_label(NoxHostContext *, const uint8_t *, size_t, uint8_t, NoxHostBuffer *, NoxHostError **);
NoxHostStatus nox_host_export_pub_ranked(NoxHostContext *, int64_t, int64_t *, NoxHostError **);
NoxHostStatus nox_host_export_pub_make_counter(NoxHostContext *, int64_t, NoxHostHandle *, NoxHostError **);
NoxHostStatus nox_host_export_pub_Counter___new__(NoxHostContext *, int64_t, NoxHostHandle *, NoxHostError **);
NoxHostStatus nox_host_export_pub_Counter_inc(NoxHostContext *, NoxHostHandle, int64_t, int64_t *, NoxHostError **);
NoxHostStatus nox_host_export_pub_errors_tag(NoxHostContext *, NoxHostBuffer *, NoxHostError **);
NoxHostStatus nox_host_export_pub_errors_scale(NoxHostContext *, int64_t, int64_t, int64_t *, NoxHostError **);
NoxHostStatus nox_host_export_pub_first_f(NoxHostContext *, double, double, double *, NoxHostError **);
NoxHostStatus nox_host_export_pub_pick_i(NoxHostContext *, int64_t, int64_t, uint8_t, int64_t *, NoxHostError **);
NoxHostStatus nox_host_export_pub_FloatBox___new__(NoxHostContext *, double, NoxHostHandle *, NoxHostError **);
NoxHostStatus nox_host_export_pub_FloatBox_get(NoxHostContext *, NoxHostHandle, double *, NoxHostError **);
NoxHostStatus nox_host_export_pub_FloatBox_twice(NoxHostContext *, NoxHostHandle, int64_t, int64_t *, NoxHostError **);

static int g_fail;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); g_fail++; } } while (0)

static int span_eq(NoxHostSpan sp, const char *s) { return sp.len == strlen(s) && memcmp(sp.data, s, sp.len) == 0; }
static int buf_eq(NoxHostBuffer b, const char *s) { return b.len == strlen(s) && memcmp(b.data, s, b.len) == 0; }
static int type_is(NoxHostContext *c, NoxHostHandle h, const char *name) {
    NoxHostSpan sp = {0};
    return nox_host_handle_type_name(c, h, &sp) == NOX_HOST_OK && span_eq(sp, name);
}

int main(void) {
    NoxHostContextConfig cfg = { sizeof cfg, NOX_HOST_ABI_VERSION, NULL };
    NoxHostContext *c = NULL; NoxHostError *e = NULL;
    CHECK(nox_host_context_create(&cfg, &c) == NOX_HOST_OK);
    CHECK(nox_host_module_init_pub(c, &e) == NOX_HOST_OK);

    /* giriş modülünün public işlevleri (kaynakta @export yok) */
    { int64_t r = 0; CHECK(nox_host_export_pub_add(c, 20, 22, &r, &e) == NOX_HOST_OK && r == 42); }
    { NoxHostBuffer b = {0};
      CHECK(nox_host_export_pub_label(c, (const uint8_t *)"hi", 2, 1, &b, &e) == NOX_HOST_OK && buf_eq(b, "hi!"));
      nox_host_buffer_release(&b);
      CHECK(nox_host_export_pub_label(c, (const uint8_t *)"hi", 2, 0, &b, &e) == NOX_HOST_OK && buf_eq(b, "hi"));
      nox_host_buffer_release(&b); }
    { int64_t r = 0; CHECK(nox_host_export_pub_ranked(c, 4, &r, &e) == NOX_HOST_OK && r == 40); } /* `type Score = int` */

    /* public sınıf (UR-016.5) + onu dönen işlev + giriş modülünün istisnası */
    NoxHostHandle k = 0, k2 = 0;
    CHECK(nox_host_export_pub_Counter___new__(c, 5, &k, &e) == NOX_HOST_OK && type_is(c, k, "Counter"));
    { int64_t r = 0; CHECK(nox_host_export_pub_Counter_inc(c, k, 3, &r, &e) == NOX_HOST_OK && r == 8); }
    { int64_t r = 0; NoxHostSpan sp = {0};
      CHECK(nox_host_export_pub_Counter_inc(c, k, -1, &r, &e) == NOX_HOST_ERR_EXCEPTION && e != NULL);
      CHECK(nox_host_error_class_name(e, &sp) == NOX_HOST_OK && span_eq(sp, "BadInput"));
      nox_host_error_release(e); e = NULL; }
    CHECK(nox_host_export_pub_make_counter(c, 9, &k2, &e) == NOX_HOST_OK && type_is(c, k2, "Counter"));
    { int64_t r = 0; CHECK(nox_host_export_pub_Counter_inc(c, k2, 1, &r, &e) == NOX_HOST_OK && r == 10); }

    /* --export-modules errors: ileten sarmalayıcılar (varsayılan parametre C'de açıkça verilir) */
    { NoxHostBuffer b = {0}; CHECK(nox_host_export_pub_errors_tag(c, &b, &e) == NOX_HOST_OK && buf_eq(b, "pkg")); nox_host_buffer_release(&b); }
    { int64_t r = 0; CHECK(nox_host_export_pub_errors_scale(c, 7, 3, &r, &e) == NOX_HOST_OK && r == 21); }

    /* --specialize: jenerik işlev, başka modülün jenerik işlevi, jenerik sınıf */
    { double r = 0; CHECK(nox_host_export_pub_first_f(c, 1.5, 2.5, &r, &e) == NOX_HOST_OK && r == 1.5); }
    { int64_t r = 0; CHECK(nox_host_export_pub_pick_i(c, 1, 2, 0, &r, &e) == NOX_HOST_OK && r == 2); }
    NoxHostHandle fb = 0;
    CHECK(nox_host_export_pub_FloatBox___new__(c, 2.25, &fb, &e) == NOX_HOST_OK && type_is(c, fb, "FloatBox"));
    { double r = 0; CHECK(nox_host_export_pub_FloatBox_get(c, fb, &r, &e) == NOX_HOST_OK && r == 2.25); }
    { int64_t r = 0; CHECK(nox_host_export_pub_FloatBox_twice(c, fb, 21, &r, &e) == NOX_HOST_OK && r == 42); }

    CHECK(nox_host_handle_release(c, k) == NOX_HOST_OK);
    CHECK(nox_host_handle_release(c, k2) == NOX_HOST_OK);
    CHECK(nox_host_handle_release(c, fb) == NOX_HOST_OK);
    nox_host_module_fini_pub(c);
    nox_host_context_destroy(c);
    if (g_fail) { printf("%d failure(s)\n", g_fail); return 1; }
    printf("ALL OK\n");
    return 0;
}
