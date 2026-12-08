# Architecture

MoonShell uses one execution core for native, WASM, and embedded MoonBit applications.

- `src/parser` tokenizes shell source, builds the AST and enforces parse-depth/input budgets.
- `src/exec` performs expansion, pipeline/control-flow execution, builtins, tracing and runtime budgets.
- `src/vfs` implements the deterministic in-memory filesystem used by scripts and the browser lab.
- `src/native` isolates external process and host I/O boundaries; `src/web` exposes run/trace/replay protocols.
- `cmd/embed` demonstrates the public `Shell` API with `allow_external=false` and a forbidden external runner.

Pipeline stages, subshells and command substitutions receive isolated variable state. The WASM and embedded no-external paths never start host processes or touch the host filesystem. Budget exhaustion returns a structured termination reason rather than hanging.
