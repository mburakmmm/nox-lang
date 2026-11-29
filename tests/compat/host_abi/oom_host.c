/* UR-015 (v2.2.117): bütçeli host ayırıcısı tükenince (1) çağrı NOX_HOST_ERR_NOMEM döner ve süreç yaşar, (2) bağlam zehirlenir (sonraki çağrı
 * NOX_HOST_ERR_STATE), (3) ikinci bağlam etkilenmez, (4) yok etme güvenlidir, (5) modül başlatmadaki OOM da yakalanır, (6) async görevde OOM görevi
 * NOX_HOST_ERR_NOMEM ile bitirir (on_done çağrılır). */
#include "nox_host.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

NoxHostStatus nox_host_module_init_om(NoxHostContext *, NoxHostError **);
void nox_host_module_fini_om(NoxHostContext *);
NoxHostStatus nox_host_export_om_add(NoxHostContext *, int64_t, int64_t, int64_t *, NoxHostError **);
NoxHostStatus nox_host_export_om_grow(NoxHostContext *, int64_t, int64_t *, NoxHostError **);
NoxHostStatus nox_host_async_start_om_agrow(NoxHostContext *, int64_t, int64_t, NoxHostTaskCallback, void *, NoxHostTask *, NoxHostError **);

static int g_fail;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); g_fail++; } } while (0)

/* Bütçeli ayırıcı: `budget` bayt dolunca NULL döner (bütçe çalışırken değiştirilebilir). */
typedef struct { long budget; long used; pthread_mutex_t mu; } Budget;
static void *b_alloc(void *ud, size_t len, size_t align) {
    Budget *b = ud; void *p = NULL;
    pthread_mutex_lock(&b->mu);
    if (b->used + (long)len > b->budget) { pthread_mutex_unlock(&b->mu); return NULL; }
    b->used += (long)len;
    pthread_mutex_unlock(&b->mu);
    if (align < sizeof(void *)) align = sizeof(void *);
    if (posix_memalign(&p, align, len ? len : 1) != 0) return NULL;
    return p;
}
static void b_free(void *ud, void *p, size_t len, size_t align) {
    Budget *b = ud; (void)align;
    pthread_mutex_lock(&b->mu); b->used -= (long)len; pthread_mutex_unlock(&b->mu);
    free(p);
}
static void set_budget(Budget *b, long extra) { pthread_mutex_lock(&b->mu); b->budget = b->used + extra; pthread_mutex_unlock(&b->mu); }

typedef struct { pthread_mutex_t mu; pthread_cond_t cv; int calls; NoxHostStatus status; } Waiter;
static void on_done(void *ud, NoxHostContext *ctx, NoxHostTask task, NoxHostStatus st) {
    (void)ctx; (void)task; Waiter *w = ud;
    pthread_mutex_lock(&w->mu); w->calls++; w->status = st; pthread_cond_broadcast(&w->cv); pthread_mutex_unlock(&w->mu);
}
static int wait_done(Waiter *w, int ms) {
    struct timespec ts; clock_gettime(CLOCK_REALTIME, &ts);
    ts.tv_sec += ms / 1000; ts.tv_nsec += (long)(ms % 1000) * 1000000L; if (ts.tv_nsec >= 1000000000L) { ts.tv_sec++; ts.tv_nsec -= 1000000000L; }
    pthread_mutex_lock(&w->mu);
    while (w->calls == 0) if (pthread_cond_timedwait(&w->cv, &w->mu, &ts) != 0) break;
    int got = w->calls > 0; pthread_mutex_unlock(&w->mu); return got;
}

int main(void) {
    NoxHostError *e = NULL;
    CHECK((nox_host_capabilities() & NOX_HOST_CAP_RECOVERABLE_TRAPS) != 0);

    /* ikinci (sistem ayırıcılı) bağlam: A'nın OOM'undan etkilenmemeli */
    NoxHostContextConfig cfg = { sizeof cfg, NOX_HOST_ABI_VERSION, NULL };
    NoxHostContext *other = NULL;
    CHECK(nox_host_context_create(&cfg, &other) == NOX_HOST_OK && nox_host_module_init_om(other, &e) == NOX_HOST_OK);

    /* 1-4) senkron çağrıda OOM */
    { Budget b = { 1L << 40, 0, PTHREAD_MUTEX_INITIALIZER };
      NoxHostAllocator ha = { sizeof ha, &b, b_alloc, b_free };
      NoxHostContextConfig bc = { sizeof bc, 3, &ha };
      NoxHostContext *c = NULL; int64_t r = 0;
      CHECK(nox_host_context_create(&bc, &c) == NOX_HOST_OK);
      CHECK(nox_host_module_init_om(c, &e) == NOX_HOST_OK);
      CHECK(nox_host_export_om_add(c, 20, 22, &r, &e) == NOX_HOST_OK && r == 42);
      CHECK(nox_host_export_om_grow(c, 100, &r, &e) == NOX_HOST_OK && r == 100);
      set_budget(&b, 64 * 1024);
      CHECK(nox_host_export_om_grow(c, 10000000, &r, &e) == NOX_HOST_ERR_NOMEM);
      CHECK(nox_host_export_om_add(c, 1, 2, &r, &e) == NOX_HOST_ERR_STATE);   /* zehirlendi */
      CHECK(nox_host_export_om_grow(c, 1, &r, &e) == NOX_HOST_ERR_STATE);
      { int64_t r2 = 0; CHECK(nox_host_export_om_add(other, 20, 22, &r2, &e) == NOX_HOST_OK && r2 == 42); } /* diğer bağlam sağlıklı */
      nox_host_module_fini_om(c);
      nox_host_context_destroy(c); }

    /* 5) modül başlatmada OOM (bütçe hemen dolu) */
    { Budget b = { 1L << 40, 0, PTHREAD_MUTEX_INITIALIZER };
      NoxHostAllocator ha = { sizeof ha, &b, b_alloc, b_free };
      NoxHostContextConfig bc = { sizeof bc, 3, &ha };
      NoxHostContext *c = NULL; int64_t r = 0;
      CHECK(nox_host_context_create(&bc, &c) == NOX_HOST_OK);
      set_budget(&b, 0);
      NoxHostStatus st = nox_host_module_init_om(c, &e);
      CHECK(st == NOX_HOST_ERR_NOMEM || st == NOX_HOST_OK); /* üst düzey kodu tahsis etmeyebilir; ettiyse NOMEM */
      if (st == NOX_HOST_ERR_NOMEM) CHECK(nox_host_export_om_add(c, 1, 2, &r, &e) == NOX_HOST_ERR_STATE);
      else CHECK(nox_host_export_om_grow(c, 1000, &r, &e) == NOX_HOST_ERR_NOMEM);
      nox_host_context_destroy(c); }

    /* 6) async görevde OOM: görev NOMEM ile biter, on_done çağrılır, bağlam zehirlenir */
    { Budget b = { 1L << 40, 0, PTHREAD_MUTEX_INITIALIZER };
      NoxHostAllocator ha = { sizeof ha, &b, b_alloc, b_free };
      NoxHostContextConfig bc = { sizeof bc, 3, &ha };
      NoxHostContext *c = NULL; int64_t r = 0; NoxHostTask t = 0;
      CHECK(nox_host_context_create(&bc, &c) == NOX_HOST_OK && nox_host_module_init_om(c, &e) == NOX_HOST_OK);
      if (nox_host_capabilities() & NOX_HOST_CAP_ASYNC_TASKS) {
          Waiter w = { PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER, 0, -1 };
          CHECK(nox_host_async_start_om_agrow(c, 10000000, 30, on_done, &w, &t, &e) == NOX_HOST_OK);
          set_budget(&b, 256 * 1024);
          CHECK(wait_done(&w, 20000));
          CHECK(w.status == NOX_HOST_ERR_NOMEM);
          CHECK(nox_host_export_om_add(c, 1, 2, &r, &e) == NOX_HOST_ERR_STATE);
          nox_host_task_release(c, t);
      }
      nox_host_context_destroy(c); }

    { int64_t r2 = 0; CHECK(nox_host_export_om_add(other, 1, 2, &r2, &e) == NOX_HOST_OK && r2 == 3); }
    nox_host_module_fini_om(other);
    nox_host_context_destroy(other);
    if (g_fail) { printf("%d failure(s)\n", g_fail); return 1; }
    printf("ALL OK\n");
    return 0;
}
