# MoonShell positioning

## One-sentence position

MoonShell is an **embeddable POSIX.1-2017 shell execution core for MoonBit**, with a deterministic virtual filesystem, explicit resource budgets, replayable traces, and the same core on native and WASM. The target standard is fixed: POSIX.1-2017 Shell Command Language (IEEE Std 1003.1-2017, Chapter 2).

It is not proposed as a replacement for Bash, dash, BusyBox ash, zsh, or a login shell.

## Problem it owns

MoonBit applications sometimes need to execute a small, untrusted or semi-trusted script without handing control to the host shell. Typical cases include:

- teaching tools that must show parse and execution steps deterministically;
- browser labs that need shell-like syntax without host processes or host filesystem access;
- MoonBit applications that need a restricted command language with an explicit builtin registry;
- CI or test harnesses that need reproducible VFS state, budgets, and trace replay;
- research on shell semantics where every command, pipeline stage, and filesystem mutation must be observable.

Existing system shells solve the general interactive and operating-system shell problem extremely well. MoonShell deliberately does not compete on that axis.

## Comparison

| Dimension | Bash / dash / BusyBox ash | MoonShell |
|---|---|---|
| Primary role | system and general-purpose shell | embedded constrained-script engine |
| Runtime coupling | host OS processes, signals, filesystem | pure MoonBit core; host adapters are explicit |
| Signals and async lists | real OS signals and process groups | POSIX `trap` (incl. EXIT), `kill`, `&`, `$!`, `wait`, `jobs` in a deterministic core model |
| Browser/WASM | not a native fit | first-class target |
| Filesystem | host filesystem | deterministic in-memory VFS in the portable core |
| External commands | core feature | optional native adapter; disabled in WASM and embed demo |
| Resource control | platform dependent | command/output/recursion/parse budgets in the public API |
| Observability | tracing exists but not a uniform replay model | AST, ordered trace, stdout/stderr deltas, VFS revisions, replay |
| Extensibility | shell-specific plugin and function model | MoonBit package API and builtin registry |
| Goal | replace your system shell | give a MoonBit application a safe, inspectable script core |

## Why this is not “another mature shell implementation”

The contribution is not the claim that MoonShell implements more shell syntax than Bash. The contribution is the **execution boundary and observability model**:

1. `Shell::new` accepts an explicit `ShellConfig`; the host decides whether external commands are allowed.
2. `allow_external=false` is a real core mode, not a wrapper around `/bin/sh -c`.
3. The portable core owns parsing, expansion, pipelines, control flow, builtins, VFS, budgets, and trace.
4. Native process execution is isolated in `src/native`; WASM sets `allow_external=false`.
5. Every execution returns `ExecResult` with status, raw stdout/stderr bytes, ordered trace, budgets, and termination reason.
6. VFS revisions and per-event deltas make deterministic replay possible in both native tests and the browser.

## Non-goals

- implements POSIX.1-2017 Shell Command Language script semantics, including asynchronous lists, `$!`, `wait`, `jobs`, `kill`, signals and `trap`/EXIT trap;
- no interactive login shell or TTY job control;
- no `ulimit`/real CPU-time accounting, arrays, `[[ ]]`, or process substitution (the last three are Bash extensions outside POSIX.1-2017);
- no attempt to replace system package managers, startup scripts, or administrator workflows;
- no host filesystem or process access from WASM.

## Evidence that matters

- `cmd/embed` is a compileable MoonBit application that uses only the public core API and a forbidden external runner.
- `src/exec/engine_test.mbt` verifies embedded execution, VFS results, trace creation, zero external-runner calls, and structured budget termination.
- The existing 1,000-case bash/dash cross-check remains an oracle for deterministic POSIX.1-2017 language behavior, not a claim of replacing bash; signal, trap and asynchronous-job semantics are covered by dedicated engine regression tests.
- The WASM execution microscope demonstrates replay and budget behavior that is difficult to obtain from a general system shell.
