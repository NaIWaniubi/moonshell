# MoonShell conformance scope

MoonShell targets a portable POSIX-style subset for embedded and WASM use. It does not claim full POSIX certification and does not try to replace a system shell.

## Supported subset

- quoting, escapes, comments, variables, parameter default/replacement operators;
- command substitution and arithmetic expansion;
- simple commands, pipelines, and-or lists, groups, subshells, background syntax in the synchronous model;
- `if`, `for`, `while`, `case`, functions, `return`, `break`, `continue`;
- byte pipelines, stdin/stdout/stderr redirection, append, here-doc and `<<-`;
- glob expansion, positional parameters, `getopts`, `read`, `eval`, `source`;
- 45 registered portable builtin names, with unsupported platform features returning explicit errors or non-interactive empty results;
- deterministic in-memory VFS with path normalization, directories, files, append, listing, removal, JSON round-trip, and revision history;
- command, output, function-recursion, and parse-depth budgets with structured termination reasons;
- deterministic AST and ordered execution trace with stdout/stderr deltas and VFS changes.

## Explicitly unsupported in v1

- interactive job control and asynchronous background process management;
- signals, `trap`, `ulimit`, real CPU-time accounting;
- arrays, `[[ ]]`, process substitution;
- full bash extensions and shell-specific startup behavior;
- host filesystem or host process access from WASM;
- full POSIX conformance certification.

## Oracle methodology

`scripts/crosscheck.py` generates deterministic scripts and compares MoonShell with both bash and dash on:

- exit code;
- raw stdout decoded as text;
- raw stderr decoded as text.

The whitelist excludes only features that are explicitly outside the supported subset, such as `$0`, `$$/$!`, `$RANDOM`, `[[ ]]`, arrays, process substitution, job control, signals, and `ulimit`. Failed outputs are not normalized away and skipped cases are reported.

`scripts/fuzz.py` mutates real scripts with a fixed seed and treats any crash or timeout as a failure.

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

The host may provide an external runner for native use, but the core remains responsible for budgets, stdin/stdout/stderr bytes, VFS, trace, and termination semantics. `cmd/embed` demonstrates the no-external path.

## WASM contract

WASM uses the same `Shell` and `ExecResult` model with `allow_external=false`. It never accesses the host filesystem and never starts a process. The browser replay layer consumes `initialFs`, ordered trace events, `stdoutDelta`, `stderrDelta`, `vfsChanges`, and budget snapshots; it does not invent execution semantics in JavaScript.
