# nox.process

Run external programs and capture their output.

```text
from nox.process import Command, Output, ProcessError
```

**Capability:** `process`.

> **Security.** A `Command` runs exactly the program and arguments you give it, with the full authority of your process. There is no shell: arguments are passed
> as an array, so they are never re-interpreted — but never build the *program* name from untrusted input.

## `Command`

A builder: every setter returns the same `Command`, so calls chain.

| Member | Description |
|---|---|
| `Command(program)` | prepares to run `program` (looked up on `PATH`) |
| `arg(v)` | appends one argument |
| `arg_list(xs)` | appends several arguments from a `list[str]` |
| `set_cwd(path)` | runs the program in a different working directory |
| `env(name, value)` | sets an environment variable for this child only (the parent's environment is unchanged; other variables are inherited). An empty name or one containing `=` raises `ProcessError` |
| `set_timeout(ms)` | kills the program if it runs longer than `ms` milliseconds (`0` means no limit) |
| `run()` | runs it **synchronously** and returns an `Output` |
| `status()` | runs it synchronously with the parent's stdin/stdout/stderr (output is not captured) and returns the exit code (`-1` if a signal ended it); `set_timeout` does not apply. Not available on wasm32 targets (`ProcessError`) |
| `start()` | starts it **in the background** like `run()` (output captured, `set_timeout`/`env`/`set_cwd` apply) and returns a `Child` at once; several children run at the same time |

## `Child`

| Method | Description |
|---|---|
| `wait()` | waits for the program to finish and returns its `Output`; may be called again (same result). Raises `ProcessError` in the same cases as `run()` (on wasm32 targets always) |

A `Child` that is dropped without `wait()` is waited for and released automatically.

```nox
from nox.process import Command, Child, Output

a: Child = Command("sh").arg("-c").arg("echo first").start()
b: Child = Command("sh").arg("-c").arg("echo second; exit 2").start()
ob: Output = b.wait()
oa: Output = a.wait()
print(oa.stdout.strip(), oa.status, ob.stdout.strip(), ob.status)
```

```output
first 0 second 2
```

## `Process` — a live child (v2.8.2)

`nox.process.launch(cmd)` (or `cmd.launch()`) starts the program and returns at once. Unlike `run()`/`start()`, the output is not buffered: read it piece by piece while the program runs. (`spawn` is a language keyword, hence the name `launch`.)

| Member | Description |
|---|---|
| `pid` | the operating-system process id |
| `read_stdout(n)`, `read_stderr(n)` | up to `n` bytes as soon as some are available, as **raw bytes** (`\x00` included, never an error); `""` once the stream has ended. Blocks the caller until data arrives — when a program writes a lot to both streams, read both in turn |
| `try_wait()` | `-1` while the program is still running, otherwise its exit status, without blocking |
| `wait()` | waits for the program to end and returns its exit status |
| `kill()` | ends the program forcibly (and reaps it) |

`set_cwd`, `env` and `set_timeout` apply. When the timeout runs out, the program is killed at the next `read_*`/`try_wait`/`wait` (a read waits at most until the deadline) and the status is non-zero; on POSIX a program ended by a signal reports `128 + signal`. Standard input is not connected. Dropping a `Process` whose program is still running kills it. If the program cannot be started (not found; always on wasm32 targets) `launch` raises `ProcessError`.

```nox
import nox.process
from nox.process import Command

p: nox.process.Process = Command("sh").arg("-c").arg("printf ready; sleep 0.1; printf done").launch()
print(p.read_stdout(100))
print(p.read_stdout(100), p.wait())
```

```output
ready
done 0
```

## `Output`

| Field / method | Description |
|---|---|
| `status` | the exit status (`int`) |
| `stdout`, `stderr` | everything the program wrote, as `str` |
| `success()` | `True` when `status == 0` |

A program that exits with a non-zero status is **not** an error — inspect `status`. `run()` raises `ProcessError` only when the program could not be run at all:
not found, an argument containing a NUL byte, or the timeout expired.

```nox
from nox.process import Command, Output, ProcessError

out: Output = Command("echo").arg("hi").arg_list(["a", "b"]).run()
print(out.status, out.stdout.strip(), out.success(), out.stderr == "")

failed: Output = Command("sh").arg("-c").arg("echo err >&2; exit 3").run()
print(failed.status, failed.success(), failed.stderr.strip())

try:
    Command("definitely-not-a-program-xyz").run()
except ProcessError as e:
    print("could not run")
```

```output
0 hi a b True True
3 False err
could not run
```

## Notes

- A bare program name is looked up on the **current** `PATH` of the running program (including changes made with `nox.os.set_var`). Before v2.2.187 only the default system directories (`/usr/bin`, `/bin`) were searched on macOS/Linux, so tools installed elsewhere (e.g. Homebrew) were reported as not found.

- `run()` blocks until the program ends and buffers all output in memory; output containing a `\x00` byte makes `run()`/`start()` raise `ProcessError` (unchanged for compatibility). Use `launch` for binary output or to read while the program runs.
- Standard input of the child is empty.
- To run a command in parallel with other work, `spawn` a task that calls it ([Concurrency](../language/concurrency.md)).
