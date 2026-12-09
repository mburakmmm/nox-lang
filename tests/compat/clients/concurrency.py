#!/usr/bin/env python3
"""tests/compat/concurrency_torture_test.zig + concurrency_torture2_test.zig yerine (Aşama 7.4c): tohum tabanlı eşzamanlılık
stresi (`tests/compat/programs/torture*.nox`, `--release`). Ortam: NOX_TORTURE[2]_SEED_COUNT, NOX_TORTURE[2]_TASKS,
NOX_TORTURE[2]_MASTER_SEED (aynı tohum dizisini yeniden üretmek için)."""
import os
import random
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa: E402,F401,F403

PROGRAMS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "programs")


def env_int(name, default):
    try:
        return int(os.environ.get(name, ""))
    except ValueError:
        return default


def build(prog):
    with open(os.path.join(PROGRAMS, prog + ".nox")) as f:
        return compile_nox(f.read(), name=prog, backend="llvm", extra=("--release",))


def seeds(prefix, count):
    master = os.environ.get(prefix + "_MASTER_SEED")
    rng = random.Random(int(master)) if master else None
    for _i in range(count):
        yield rng.getrandbits(63) if rng else time.time_ns() % (2 ** 63 - 1)


def run(binary, seed, tasks, marker):
    r = subprocess.run([binary, str(seed), str(tasks)], capture_output=True, timeout=600)
    out, err = r.stdout.decode(errors="replace"), r.stderr.decode(errors="replace")
    ok = r.returncode == 0 and marker in out and err == ""
    assert ok, "%s REPRO: seed=%d task_count=%d (elle: '%s' %d %d)\nrc=%d\nstdout:\n%s\nstderr:\n%s" % (
        marker, seed, tasks, binary, seed, tasks, r.returncode, out, err)
    return [int(x) for x in out[out.index(marker):].split()[1:]]


@test("torture_seeds")
def _():
    b = build("torture")
    tasks = env_int("NOX_TORTURE_TASKS", 3000)
    for seed in seeds("NOX_TORTURE", env_int("NOX_TORTURE_SEED_COUNT", 3)):
        run(b, seed, tasks, "TORTURE_OK")


@test("torture_deterministic")
def _():
    b = build("torture")
    tasks = env_int("NOX_TORTURE_TASKS", 500)
    r0, r1 = (run(b, 123456789, tasks, "TORTURE_OK") for _i in range(2))
    # alanlar: seed task_count completed cancelled excepted completed_k01 t3_no_cancel t3_cancel_requested
    for r in (r0, r1):
        eq(r[1], r[2] + r[3] + r[4], "task_count = completed + cancelled + excepted")
    for i in (0, 1, 5, 6, 7):
        eq(r0[i], r1[i], "alan %d iki koşuda aynı" % i)
    # cancelled/completed dağılımı gerçek OS zamanlamasına bağlıdır; farklı olabilir (beklenen).


@test("torture2_seeds")
def _():
    b = build("torture2")
    tasks = env_int("NOX_TORTURE2_TASKS", 300)
    for seed in seeds("NOX_TORTURE2", env_int("NOX_TORTURE2_SEED_COUNT", 3)):
        r = run(b, seed, tasks, "TORTURE2_OK")
        eq(r[2], tasks, "tamamlanan görev")


@test("torture2_deterministic")
def _():
    b = build("torture2")
    tasks = env_int("NOX_TORTURE2_TASKS", 80)
    outs = []
    for _i in range(2):
        r = subprocess.run([b, "987654321", str(tasks)], capture_output=True, timeout=600)
        eq(r.returncode, 0, "çıkış")
        eq(r.stderr, b"", "stderr")
        outs.append(r.stdout)
    eq(outs[0], outs[1], "aynı tohum aynı çıktı")


if __name__ == "__main__":
    main()
