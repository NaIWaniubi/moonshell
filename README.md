# MoonShell

**纯 MoonBit 的可嵌入 POSIX.1-2017 Shell 执行核心：同一核心同时构建 native CLI 与浏览器 WASM 执行显微镜。**

MoonShell 不把词法、解析、展开、管道、重定向、控制流和内建命令委托给宿主 Shell。native 模式只把“外部命令”作为显式平台边界；WASM 和嵌入模式完全使用虚拟文件系统。执行预算、trace 和错误语义是一等接口。

> MoonShell 实现 POSIX.1-2017 Shell Command Language（IEEE Std 1003.1-2017 第 2 章）的脚本语义，包括异步后台列表（`&`、`$!`、`wait`、`jobs`、`kill`）与信号 `trap`（含 EXIT trap）。它面向需要在 MoonBit 应用内部执行脚本、获得确定性 VFS、资源预算和可回放 trace 的开发者。定位与对比见 [`docs/POSITIONING.md`](docs/POSITIONING.md)，标准范围与实现定义行为见 [`docs/CONFORMANCE.md`](docs/CONFORMANCE.md)。

## 快速开始

模块已发布到 mooncakes.io：`moon add NaIWaniubi/moonshell`（库用法）；CLI 可按下面步骤从源码构建。

```bash
moon update
moon check
moon test -j 1
moon build --target native --release cmd/main

bin=_build/native/release/build/cmd/main/main.exe
$bin -c 'X=world; printf "hello %s\n" "$X"'
$bin -c 'echo hello | tr a-z A-Z'
$bin --trace-json -c 'false || echo recovered; echo ok'
$bin --ast-json -c 'echo hi | cat'
$bin --vfs tests/fixtures/vfs.json tests/fixtures/scripts/05_vfs.sh
```

也可以使用一键脚本：

```bash
bash scripts/run-native.sh -c 'printf "a\nb\n" | while read x; do echo "[$x]"; done'
```

## 已实现

- 词法与语法：单双引号、反斜杠、变量、参数默认展开、命令替换、反引号、`$[...]`、`$((...))`、pipeline、and-or、后台、subshell、group、if/elif/else、for、while、case、function。
- 执行模型：字节管道、`> >> < << <<- 2>`、命令替换、glob、位置参数、函数返回、循环 break/continue、隔离的 subshell/管道阶段。
- 作业与信号：异步后台列表 `&`、`$!`、`wait [pid|%job]`、`jobs`、`kill [-s SIG]`、`trap`（`EXIT`/`0`、信号名/编号、`''` 忽略、`-` 重置、无参数/`-p` 列表）；EXIT trap 在正常退出与 `exit` 时执行并保持退出状态；子 shell 重置捕获的 trap、继承忽略项。
- 45 个可移植内建名字，包括 `echo/printf/cat/read/test/getopts/eval/source` 与虚拟 FS 工具 `mkdir/touch/ls/rm` 等。
- 虚拟文件系统：路径规范化、目录、文件读写、append、目录列表、JSON fixture。
- 安全预算：输入长度 1,000,000 字符、嵌套深度 256、命令数、输出字节、函数递归 128；畸形右括号不会造成解析死循环。
- native CLI：`-c`、脚本文件、VFS fixture、JSON trace、trace 文件、外部命令开关与预算参数。
- WASM 执行显微镜：AST 树、管道阶段、v2 顺序 trace、单步快照回放、实时指标、VFS 差异、四类预算攻击预设、报告复制/下载。

## 嵌入示例

`cmd/embed` 展示如何把 MoonShell 作为 MoonBit 应用内的受限脚本核心：

```bash
moon run cmd/embed
```

示例创建 `allow_external=false` 的 `Shell`，传入一个一旦被调用就 abort 的外部 runner，在虚拟文件系统中执行读写与循环，并输出 status、stdout、trace 数量、命令数和 VFS 内容。该路径不启动任何宿主进程。

## 浏览器演示

```bash
bash web/build.sh
cd web
python -I -m http.server 8877
```

打开 `http://127.0.0.1:8877`。执行显微镜页面展示 AST、管道阶段、trace、耗时/命令/输出指标与 VFS 快照，并支持：

- 播放/暂停、上一步/下一步、0.25×–4× 速度与可点击事件时间线；
- 当前事件高亮对应 AST 节点和管道阶段；
- 从核心 `initialFs` 与逐事件 `stdoutDelta` / `stderrDelta` / `vfsChanges` 重建当前快照；
- 输出爆炸、命令预算、函数递归、解析嵌套四类预设，以及命令/输出/递归/解析预算和终止原因；
- 旧 `run_json` 报告仍可查看最终结果，但旧协议不会伪造单步快照。

页面使用标准 ES module，无外部 CDN；`web/package.json` 标记 `type: module`，避免 Python 默认服务器把 `.mjs` 作为 `text/plain` 返回。

```bash
node test/web_node_check.mjs
node test/replay_contract.mjs
```

`replay_contract.mjs` 覆盖旧协议字段、v2 sequence、单步快照、VFS 差异与四类预算预设。

截图见 `submission/evidence/xray.png`。

## 验证

```bash
# 单元与黄金测试
moon check
moon test -j 1

# native / WASM
moon build --target native --release cmd/main
moon run cmd/embed
bash web/build.sh
node test/web_node_check.mjs
node test/replay_contract.mjs
bash test/external_budget.sh _build/native/release/build/cmd/main/main.exe

# 真实 bash/dash 对拍（默认 1000 组）
python -I scripts/crosscheck.py \
  --binary _build/native/release/build/cmd/main/main.exe \
  --count 1000 --out submission/evidence/crosscheck.json

# 随机脚本变异
python -I scripts/fuzz.py \
  --binary _build/native/release/build/cmd/main/main.exe \
  --count 1000 --out submission/evidence/fuzz.json

# native 基准
python -I scripts/bench.py \
  --binary _build/native/release/build/cmd/main/main.exe \
  --repeats 3 --out submission/evidence/bench.json
```

当前本地结果：

| 检查 | 结果 |
|---|---|
| MoonBit 单元/黄金测试 | 64/64 |
| bash + dash 对拍 | 1000/1000，无跳过 |
| 随机脚本变异 | 1000 组，0 crash，0 timeout |
| native 外部管道 | `echo hello \| tr a-z A-Z` → `HELLO` |
| WASM Node smoke | 旧协议 + v2 回放契约 6/6 通过 |
| 浏览器单步回放 | 10 trace / 7 AST 节点；输出预算攻击终止；移动端溢出 0 |
| 20,000 条简单命令 | 中位约 0.170 s，约 11.7 万命令/s |
| 20,000 次循环 | 中位约 0.427 s，约 14.1 万命令/s |

原始证据与未执行项见 `submission/EVIDENCE.md`。

## 项目结构

```text
src/parser   词法、AST、here-doc、复杂度预算
src/exec     执行引擎、展开、隔离、预算、trace、45 个内建
src/vfs      规范化内存文件系统
src/native   C FFI、外部命令 runner、字节输出
src/web      WASM JSON 协议
cmd/main     native CLI
cmd/embed     可嵌入核心示例（禁止外部进程）
web          浏览器执行显微镜、v2 回放状态机与 WASM 宿主胶水
scripts      对拍、变异、基准、一键运行
tests        真实脚本与 VFS fixture
docs         定位、一致性范围、架构与测试说明
submission   申报与验收证据
```

## 边界

- 目标标准为 POSIX.1-2017 Shell Command Language（IEEE Std 1003.1-2017 第 2 章）；异步后台列表、`$!`、`wait`、`jobs`、`kill`、信号 `trap` 与 EXIT trap 均已实现并由 15 个专项回归测试覆盖。核心采用确定性的单线程协作式作业模型：后台作业在 `&` 时捕获 shell 状态快照，在 `wait` 或顶层脚本结束时完成，VFS 与 trace 共享，变量/cwd/trap 隔离。
- 实现定义/平台边界：无控制终端的嵌入式核心不提供交互式 TTY 作业控制；`ulimit` 与真实 CPU 时间统计（`times`）受平台限制并显式报错；数组、`[[ ]]`、进程替换是 Bash 扩展而非 POSIX.1-2017 Shell 语言；管道阶段、subshell、命令替换隔离变量，管道左端变量不回写父 Shell。
- native 外部命令在 POSIX 通过 `/bin/sh -c` 执行；Windows 通过 `CreateProcessW` 直接执行命令行。复杂 Windows 元字符未做穷举测试。
- WASM 不访问宿主文件系统、不启动进程，只使用内建与 VFS。

## 许可证与第三方声明

本项目以 Apache-2.0 授权，仓库根目录提供完整 `LICENSE`；归属与第三方声明见 `NOTICE` 与 `THIRD_PARTY_NOTICES.md`。

`web/main.wasm`（以及由本仓库源码构建的 native 二进制）内嵌 `moonbitlang/core` 的运行时与标准库代码（Apache-2.0）。按 Apache-2.0 第 4(d) 条，随产物保留以下适用署名：

> This product includes software developed at
> International Digital Economy Academy (https://www.idea.edu.cn/).

该署名同时出现在：仓库根 `NOTICE`、`THIRD_PARTY_NOTICES.md`（含上游 NOTICE 全文）、`web/NOTICE` 与 `web/LICENSE`（与 `web/main.wasm` 同目录分发）、`web/index.html` 页脚显示位置，以及 `web/main.wasm` 内嵌的 `moonbit.core.notice` WASM custom section。运行 `bash web/build.sh` 会自动重建、内嵌并执行 `python -I scripts/check_notice.py` 校验。

`moonbitlang/x` 0.5.6（Apache-2.0）提供文件、环境与系统退出辅助。
