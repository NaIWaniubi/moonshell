# MoonShell conformance

## Target standard

MoonShell implements the **POSIX.1-2017 Shell Command Language** (IEEE Std
1003.1-2017, Chapter 2) for script execution. The standard version is fixed
and explicit: POSIX.1-2017, not an unspecified "POSIX style subset". The
portable pure-MoonBit core is the normative implementation; the native CLI and
the WASM build share the same parser, executor, builtins and VFS.

## Implemented shell language

- lexical conventions: quoting, escapes, comments, variable/command/arithmetic
  expansion, parameter expansion with default/replacement operators;
- grammar: simple commands, pipelines, and-or lists, **asynchronous lists
  (`&`)**, groups, subshells, `if/elif/else`, `for`, `while`, `case`, function
  definitions, `return`, `break`, `continue`;
- redirections: stdin/stdout/stderr, `>`, `>>`, `<`, `<<`, `<<-`, `2>`, `2>>`;
- command substitution and backquote forms, arithmetic expansion;
- glob expansion, positional parameters, `getopts`, `read`, `eval`, `source`,
  `command`, `builtin`, `exec`;
- 45 registered portable builtin names including the job and signal builtins
  `trap`, `wait`, `jobs`, `kill`;
- deterministic in-memory VFS with path normalization, directories, files,
  append, listing, removal, JSON round-trip and revision history;
- command, output, function-recursion and parse-depth budgets with structured
  termination reasons;
- deterministic AST and ordered trace with stdout/stderr deltas and VFS changes.

## Asynchronous lists, jobs and signals

- `cmd &` starts an asynchronous list with its own synthetic pid; `$!`
  expands to that pid and the status of the asynchronous list itself is 0.
- `wait [pid | %job ...]` returns the status of the waited job(s); `wait` with
  no arguments waits for every job and returns 0. `jobs [-l|-p]` reports job
  number, pid, state (`Running`/`Done`) and a source-like command label.
- `kill [-s signal | -signal] pid | %job ...` and `kill -l` follow the POSIX
  signal names (`SIG` prefix accepted); `kill -0` tests job existence.
- `trap [action condition ...]` accepts `EXIT`/`0`, signal names and numbers,
  `''` (ignore), `-` (reset), and no-argument/`-p` listing. An `EXIT` trap runs
  when the top-level script terminates normally or via `exit`, preserving the
  exit status unless the trap itself calls `exit`. A trapped signal runs its
  action in the current shell environment between commands. An ignored signal
  is inherited by subshells; a caught trap is reset in subshells; `KILL` and
  `STOP` cannot be trapped; an untrapped terminating signal ends the script
  with status `128 + signum`.
- Background jobs execute in the shell-state snapshot captured at `&` (own
  variables, cwd, functions and traps) while sharing the VFS and trace with
  the parent; the parent shell environment is isolated from job mutations.

## Deterministic execution model (implementation-defined)

The portable core is single-threaded and deterministic, which is permitted
implementation-defined behavior for a non-interactive shell:

- a background job stays `Running` until `wait` retrieves it or the top-level
  script finishes; completion happens in job-start order; `kill` can terminate
  a pending job with status `128 + signum`;
- queued self-signals (`kill -USR1 $$`) are delivered at the next command
  boundary;
- un-waited background jobs are completed cooperatively before top-level
  termination so VFS effects and output are deterministic.

## Platform boundaries

- interactive TTY job control (foreground/background terminal process groups,
  stopped-job control) requires a controlling terminal and is outside the
  embedded core; script-level asynchronous lists, `jobs`, `wait`, `kill` and
  `trap` are implemented by the core;
- `ulimit` and real CPU-time accounting (`times`) are platform-limited and
  return explicit errors;
- arrays, `[[ ]]` and process substitution are Bash extensions outside
  POSIX.1-2017;
- native external commands are run through the platform shell (`/bin/sh -c`
  on POSIX, `CreateProcessW` on Windows); Windows `%`/`!`/quote handling is not
  exhaustively tested;
- WASM has no host process or host filesystem access; it uses builtins and the
  VFS only.

## Oracle methodology

`scripts/crosscheck.py` generates deterministic scripts and compares MoonShell
with both bash and dash on exit code, raw stdout and raw stderr. The whitelist
excludes only implementation-defined or non-POSIX items: `$0`, process ids
(`$$`, `$!`), `$RANDOM`, Bash extensions (`[[ ]]`, arrays, process
substitution), interactive terminal job control, real signal delivery to host
processes, and `ulimit`. Failed outputs are not normalized away and skipped
cases are reported. Signal, `trap`, `EXIT` trap and asynchronous-job semantics
are pinned by dedicated engine regression tests in
`src/exec/engine_test.mbt`.

`scripts/fuzz.py` mutates real scripts with a fixed seed and treats any crash
or timeout as a failure.

## Embedding contract

The portable core is used through:

```mbt
let shell = @exec.Shell::new({
  virtual_fs: true,
  allow_external: false,
  max_commands: 1_000,
  max_output_bytes: 65_536,
  external_runner: forbidden_external,
})
let result = shell.run_script(script)
```

The host may provide an external runner for native use, but the core remains
responsible for budgets, stdin/stdout/stderr bytes, VFS, trace, trap/job state
and termination semantics. `cmd/embed` demonstrates the no-external path.

## WASM contract

WASM uses the same `Shell` and `ExecResult` model with `allow_external=false`.
It never accesses the host filesystem and never starts a process. The browser
replay layer consumes `initialFs`, ordered trace events, `stdoutDelta`,
`stderrDelta`, `vfsChanges`, and budget snapshots; it does not invent execution
semantics in JavaScript.
