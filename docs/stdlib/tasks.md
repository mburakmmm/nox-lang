# nox.tasks

Task groups: a dynamic number of tasks with a common result type, with waiting, limiting and cancelling.

```text
import nox.tasks
from nox.tasks import TaskGroup, TaskHandle
```

**Capability:** none.

`list[Task[T]]` cannot be written directly. `TaskGroup[T]` keeps each task in a small `TaskHandle[T]` class (field `task`); releasing the group releases the tasks.

| Member | Description |
|---|---|
| `TaskGroup[T]()` | an empty group for tasks that return `T` |
| `add(t)` | adds a task, e.g. `g.add(spawn work(i))` |
| `size()`, `finished()` | how many tasks were added / have finished |
| `wait_all(timeout_ms)` | waits cooperatively until every task has finished; `True` if they all did before the timeout |
| `wait_below(limit, timeout_ms)` | waits until fewer than `limit` tasks are still running (call it before `add` to bound concurrency) |
| `cancel_all()` | requests cancellation of every task (cooperative: a task sees `CancelledError` at its next `await`) |
| `handles()` | the `TaskHandle[T]` list in insertion order; `await h.task` yields the result |

`await` can only be written in an `async def` and only on a `Task` value, so collecting results is a loop in your code. An exception raised by a task is re-raised by the
`await` of that task.

```nox
import nox.tasks
import nox.time
from nox.tasks import TaskGroup, TaskHandle

async def work(i: int) -> int:
    nox.time.sleep_ms(5 * i)
    return i * 2

async def run() -> None:
    g: TaskGroup[int] = TaskGroup[int]()
    for i in range(4):
        g.add(spawn work(i))
    print(g.wait_all(5000))
    out: list[int] = []
    for h in g.handles():
        out.append(await h.task)
    print(out)

t0: Task[None] = spawn run()
await t0
```

```output
True
[0, 2, 4, 6]
```

## Waiting with a timeout (v2.8.2)

`await nox.tasks.with_timeout(t, timeout_ms)` waits up to `timeout_ms` for the task `t` and returns its result. If the time runs out it asks the task to cancel (`t.cancel()`, cooperative) and raises `nox.tasks.TaskTimeoutError`; an error raised by the task itself propagates unchanged. It is built on `Task.wait(ms)` + `cancel`, so a CPU loop that never reaches an `await` or `nox.tasks.checkpoint()` keeps running in the background until it does.

```nox
import nox.tasks
import nox.time

async def slow() -> int:
    nox.time.sleep_ms(500)
    return 1

async def run() -> None:
    try:
        v: int = await nox.tasks.with_timeout(spawn slow(), 20)
        print(v)
    except nox.tasks.TaskTimeoutError as e:
        print("timed out")

t: Task[None] = spawn run()
await t
```

```output
timed out
```

## Pool size (2.9.0)

| Function | Description |
|---|---|
| `set_pool_workers(n)` | grows the pool that runs `spawn`ed tasks to at least `n` worker threads (at most 64, and no more than the pool's capacity) and returns how many are running. The pool never shrinks, so a smaller `n` does nothing. `n` below 1 raises `ValueError`. It is the in-process form of the `NOX_POOL_WORKERS` environment variable; call it before the first `spawn` or `serve*` |
| `pool_workers()` | how many pool workers are running |

A program that uses `nox.http.serve_multicore*` starts the pool with one worker, and `serve_multicore(..., num_threads)` grows it to `num_threads` by itself, so a
call is only needed for something else (CPU-heavy tasks started before the server, for example). A program with shared module-level state and no `serve_multicore`
stays on one worker for safety: there the pool does not grow and both functions report 1. Without a task pool (a build without M:N, WebAssembly without
`--threads`, freestanding) both return 0.

## Cancelling CPU-bound work

Cancellation is cooperative, so a loop that never awaits needs a checkpoint:

```text
import nox.tasks
import nox.time

async def crunch(n: int) -> int:
    total: int = 0
    for i in range(n):
        total += heavy(i)
        nox.tasks.checkpoint()          # raises CancelledError if cancellation was requested
        if i % 1000 == 0:
            nox.time.sleep_ms(0)        # let other tasks and timers run
    return total
```

| Function | Description |
|---|---|
| `checkpoint()` | raises `CancelledError` if the current task (or the thread's entry task) was cancelled with `Task.cancel()` / `ThreadHandle.cancel()`; otherwise a cheap flag read. Outside a task it does nothing |
| `is_cancelled()` | the same flag without raising, to clean up and return your own way |

Nothing is stopped forcibly, so no resource is leaked and no ARC state is corrupted. A thread started with `nox.thread.start` is cancelled with `h.cancel()`.

## Driving tasks from your own event loop (2.9.19)

A program embedded in a host that owns the main loop (a game engine, a GUI toolkit, a C event loop) can run Nox tasks in bounded slices
instead of handing control to the scheduler.

| Function | Description |
|---|---|
| `poll_ready_until(max_tasks, budget_us)` | runs ready tasks on this thread until `max_tasks` have run or `budget_us` microseconds have passed (`0` = no time limit) and returns how many ran. It never waits: when nothing is ready it polls pending I/O once without blocking and returns. When called from inside a task (in a program that uses `spawn`, top-level code runs as a task too), the calling task steps aside for that slice and then continues. Pool workers keep running their own tasks in parallel; the count covers this thread only. `max_tasks` below 0 raises `ValueError`; without any tasks it returns 0 |
| `set_waker(fn, ctx)` | registers a C function `void fn(void *ctx)` that the runtime calls, from any thread, whenever another thread makes a task on this scheduler ready, so the host loop can wake up and call `poll_ready_until`. Returns `False` when the program has no scheduler |
| `clear_waker()` | removes the waker |

```nox
import nox.tasks

async def work(i: int) -> int:
    return i * 2

def frame() -> None:
    t: Task[int] = spawn work(21)
    while nox.tasks.poll_ready_until(8, 2000) > 0:
        pass
```

The waker runs on the thread that made the task ready; keep it short (post a message, write to a pipe) and do not call back into Nox from it.

## Notes

- Tasks are started with `spawn`; the group does not start them. Cancelling does not interrupt a task that never awaits (see [Concurrency](../language/concurrency.md#cancellation)).
- To wait for a single task with a timeout use `t.wait(ms)` / `t.wait_any(other, ms)` ([Concurrency](../language/concurrency.md#timeouts-and-waiting-for-the-first-of-two-tasks)).
