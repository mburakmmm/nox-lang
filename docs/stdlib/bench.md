# nox.bench

Micro-benchmarks: warm-up, an iteration count tuned to a target time, several samples, and the median time per operation with the number
of allocations per operation. Run benchmark files with [`noxc bench`](../tools/testing.md#benchmarks).

```text
import nox.bench
```

**Capability:** `clock` (it reads the monotonic clock).

## Writing a benchmark

A benchmark is a function that takes a `nox.bench.B` and repeats the work `b.n` times. Pass the result of the work to `keep` so the
optimiser cannot drop it. Put benchmarks in files named `*_bench.nox` and call `nox.bench.run` for each.

```nox
import nox.bench

def join_words(b: nox.bench.B) -> None:
    words: list[str] = ["alpha", "beta", "gamma"]
    for i in range(b.n):
        s: str = " ".join(words)
        nox.bench.keep(len(s))

nox.bench.run("join_words", join_words)
```

```text
benchmark                                   n        ns/op    min ns/op  allocs/op       B/op
join_words                            9600000         21.4         21.1       1.00       32.0
```

## Functions

| Function | Description |
|---|---|
| `run(name, fn)` | runs `fn` once to warm up, raises `b.n` until one sample takes the target time, takes several samples, prints one line and returns a `Result` |
| `keep(x: int)` / `keep_float(x: float)` | stores the value where the optimiser must keep it |

`Result` has `name`, `n` (iterations per sample), `ns_per_op` (median), `min_ns_per_op`, `allocs_per_op` and `bytes_per_op`. Allocation
counts come from the runtime's allocation counter, so they include every heap block the work allocates (lists, strings, objects).
A function that the compiler reduces to a constant shows `0.0` ns/op: the loop really was removed.

## Settings

`noxc bench` passes its options as environment variables, which you can also set yourself when running a benchmark file directly:

| Variable | Option | Default | Meaning |
|---|---|---|---|
| `NOX_BENCH_TIME_MS` | `--time MS` | `200` | target time of one sample |
| `NOX_BENCH_COUNT` | `--count N` | `5` | number of samples (the median is reported) |
| `NOX_BENCH_FILTER` | `--filter NAME` | | run only benchmarks whose name contains `NAME` |
| `NOX_BENCH_JSON` | `--json` | | print one JSON object per benchmark instead of the table |
