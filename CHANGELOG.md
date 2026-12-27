# Changelog

## 0.2.1 — 2026-12-27 — 补充 repository 元数据并重新发布

- moon.mod 增加 `repository = "https://github.com/NaIWaniubi/moonshell"`，重新发布到 mooncakes.io：`NaIWaniubi/moonshell@0.2.1`。

## 0.2.0 — 2026-12-27 — POSIX.1-2017 标准承诺与信号/异步后台语义

- **标准承诺**：申报与一致性文档固定为 POSIX.1-2017 Shell Command Language（IEEE Std 1003.1-2017 第 2 章），不再以“POSIX 风格子集”为目标。
- **EXIT trap**：`trap 'action' EXIT` / `trap 'action' 0` 在正常结束与 `exit` 时执行，保持退出状态（trap 内 `exit` 覆盖）；`trap -`/`trap ''` 重置/忽略，`trap`/`trap -p` 列表。
- **信号**：`trap` 支持信号名/编号（可带 `SIG` 前缀）、`kill [-s signal | -signal] pid | %job`、`kill -l`、`kill -0`；捕获信号在命令边界执行处理器，忽略信号在子 shell 继承，未捕获终止信号以 `128+signum` 结束，KILL/STOP 不可捕获，子 shell 重置捕获的 trap。
- **异步后台语义**：`&` 创建带合成 pid 的作业，`$!` 暴露最近后台 pid，`wait [pid|%job]` 返回作业状态，`jobs [-l|-p]` 报告 Running/Done 与命令标签；后台作业在 `&` 时捕获状态快照（变量/cwd/trap 隔离，VFS 与 trace 共享），核心以确定性的协作式模型在 `wait`/顶层结束时完成；`kill` 可终止挂起作业并记录 `128+signum`。
- **解析器**：`&` 作为 POSIX 列表终止符可直接结束命令（`echo bg & p=$!` 无需分号）。
- **测试**：新增 15 个引擎回归（EXIT trap 正常/exit/子 shell、信号 trap/忽略/重置/未捕获终止/列表/KILL 拒绝、后台 `$!`/wait/jobs/kill/变量隔离/VFS 副作用），测试总数 64/64。
- **发布**：模块名从 `MoonBitNine/moonshell` 更正为 `NaIWaniubi/moonshell`，发布到 mooncakes.io：`NaIWaniubi/moonshell@0.2.1`。

## Unreleased

- Public competition submission with reproducible native/WASM builds.
- Documented architecture, testing methodology, support policy and roadmap.
- Added local reproduction and acceptance scripts.
