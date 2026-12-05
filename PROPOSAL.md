# MoonShell 申报书底稿

## 项目名称

MoonShell — 纯 MoonBit 可移植 POSIX Shell 解释器与浏览器实验室

## 痛点

MoonBit 生态缺少可嵌入、可审计、能同时覆盖 native 与浏览器的 Shell 执行核心。教学、脚本工具和竞赛作品要么依赖宿主 Shell，难以验证语法与执行语义；要么把平台进程、文件系统和解析器耦合，无法在 WASM 中安全复现。与此同时，解释器类项目最容易出现无限循环、预算绕过和“只测 happy path”的问题。

## 方案

MoonShell 用纯 MoonBit 实现词法/AST、参数与命令替换、算术、glob、字节管道、重定向、here-doc、控制流、函数、位置参数、45 个内建与虚拟文件系统。native CLI 只把外部命令作为显式平台边界；WASM 只开放内建和 VFS。命令预算、输出预算、递归预算、解析复杂度与 trace 均进入公开接口。

## 生态增量

- 一份 MoonBit 核心同时构建 native 与 WASM，语义不分成两套实现。
- 管道阶段、subshell、命令替换隔离变量，虚拟 FS 共享，符合常见 Shell 心智模型。
- 45 个内建注册表可直接被其他 MoonBit 项目复用；`times/trap/ulimit/kill` 明确报错而非假成功。
- 中文 X-Ray 实验室实时展示 AST、管道阶段、stdout/stderr、退出码、trace、耗时/命令/输出指标与 VFS 快照，支持预算攻击预设和报告导出。
- 真实 bash/dash 对拍、随机变异和 benchmark 脚本全部可复现。

## 验证

- MoonBit `check --deny-warn` 通过，单元/黄金测试 43/43。
- 1000 组确定性脚本与 bash、dash 的退出码/stdout/stderr 全部一致，无跳过。
- 1000 组随机脚本变异：0 crash、0 timeout。
- native 外部命令管道、WASM Node smoke、真实浏览器演示通过。
- 20,000 条简单命令中位约 0.170 秒；20,000 次循环中位约 0.427 秒。

## 演示

native 运行 `echo hello | tr a-z A-Z`；WASM 页面运行变量、命令替换与算术脚本，显示 `MoonShell WASM|sub|fallback|14` 与完整 trace。虚拟文件系统示例可重复初始化，不污染宿主。

## 边界

v1 不是完整 POSIX 认证实现，不支持交互式作业控制、异步后台进程、信号、`ulimit`、数组、`[[ ]]`、进程替换。native 外部命令受平台 shell 规则约束；WASM 明确禁用进程与宿主文件系统。所有未支持项均在 README、INTERFACES 与 EVIDENCE 中列明。

## 开源许可

Apache-2.0，仓库根目录提供 `LICENSE`。
