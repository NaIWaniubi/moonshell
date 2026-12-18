# MoonShell 申报书底稿

## 项目名称

MoonShell — 可嵌入的纯 MoonBit 受限脚本执行核心与 WASM 语义显微镜

## 痛点

MoonBit 生态并不缺少“再写一个 Shell”的理由，缺少的是**可嵌入、可审计、能同时覆盖 native 与浏览器的受限脚本执行核心**。教学工具、浏览器实验和 MoonBit 应用如果直接调用宿主 Shell，就难以复现语法与执行语义，也无法限制进程、文件系统和资源消耗；如果自行把解析器、平台进程和文件系统耦合，又无法在 WASM 中安全运行。

## 方案

MoonShell 用纯 MoonBit 实现词法/AST、参数与命令替换、算术、glob、字节管道、重定向、here-doc、控制流、函数、位置参数、45 个内建与虚拟文件系统。核心通过 `Shell::new/default/run_script` 嵌入其他 MoonBit 项目；native CLI 只把外部命令作为显式平台边界，WASM 与嵌入示例禁用外部进程。命令预算、输出预算、递归预算、解析复杂度与 trace 均进入公开接口。

## 生态增量

- **明确的非替代定位**：不替代 Bash/dash/BusyBox，不做登录 Shell、作业控制或完整 POSIX 认证；目标是 MoonBit 应用内部的受限脚本核心。
- **一份核心、两种运行时**：native 与 WASM 共用解析、展开、管道、控制流、内建、VFS、预算和 trace，不维护两套语义。
- **真实可嵌入**：`cmd/embed` 使用公开核心 API，传入一旦被调用就 abort 的外部 runner，完成 VFS 读写、循环和 trace 检查，证明核心路径不启动宿主进程。
- **确定性执行边界**：管道阶段、subshell、命令替换隔离变量，虚拟 FS 共享；命令、输出、递归和解析预算都可配置。
- **可回放可观测**：AST、顺序 trace、stdout/stderr 增量、VFS 修订和终止原因支持浏览器单步回放，也支持自动化测试。
- **外部真值**：真实 bash/dash 对拍、随机变异和 benchmark 脚本全部可复现；对拍只用于验证支持子集，不冒充完整 POSIX 认证。

## 验证

- MoonBit `check --deny-warn` 通过，单元/黄金测试 45/45。
- 1000 组确定性脚本与 bash、dash 的退出码/stdout/stderr 全部一致，无跳过。
- 1000 组随机脚本变异：0 crash、0 timeout。
- `moon run cmd/embed`：受限脚本在 VFS 中完成写入与读取，外部 runner 调用数为 0。
- native 外部命令管道、WASM Node smoke、真实浏览器演示通过。
- 20,000 条简单命令中位约 0.170 秒；20,000 次循环中位约 0.427 秒。

## 演示

首先运行 `moon run cmd/embed`，展示 MoonShell 作为 MoonBit 库嵌入应用：脚本在 `/work/input` 写入两行内容，循环读取并输出 `[alpha]` / `[beta]`，同时输出 trace 数量、命令数和 VFS 结果。随后在 WASM 页面运行变量、命令替换与算术脚本，展示 AST、管道阶段、顺序 trace、VFS 快照和预算攻击终止。

## 边界

v1 不是完整 POSIX 认证实现，不支持交互式作业控制、异步后台进程、信号、`ulimit`、数组、`[[ ]]`、进程替换。native 外部命令受平台 shell 规则约束；WASM 明确禁用进程与宿主文件系统。所有未支持项均在 README、`docs/CONFORMANCE.md` 与 EVIDENCE 中列明。

## 开源许可与第三方声明

本项目以 Apache-2.0 授权，仓库根目录提供完整 `LICENSE`，归属与第三方声明见 `NOTICE` 与 `THIRD_PARTY_NOTICES.md`。

`web/main.wasm` 与 native 构建内嵌 `moonbitlang/core` 运行时与标准库代码（Apache-2.0）。按 Apache-2.0 第 4(d) 条随产物保留适用署名：**This product includes software developed at International Digital Economy Academy (https://www.idea.edu.cn/).** 该署名出现在根 `NOTICE`、`THIRD_PARTY_NOTICES.md`（含上游 NOTICE 全文）、与 `web/main.wasm` 同目录的 `web/NOTICE` / `web/LICENSE`、页面 `web/index.html` 页脚，以及 `web/main.wasm` 内嵌的 `moonbit.core.notice` custom section 中；`web/build.sh` 重建时自动内嵌并由 `scripts/check_notice.py` 校验。CLI 依赖 `moonbitlang/x` 0.5.6（Apache-2.0）。
