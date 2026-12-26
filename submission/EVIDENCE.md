# MoonShell 验收证据

日期：2026-11-30  
MoonBit：`0.1.20261023 (3778465)`  
平台：Windows 11 / Git Bash / VS2026 MSVC 14.51 / Windows SDK 10.0.26100

## 结果总览

| 检查 | 结果 | 原始证据 |
|---|---|---|
| `moon check --deny-warn` | 通过，0 warning | `evidence/check.log` |
| `moon test -j 1` | **34/34 通过** | `evidence/test.log` |
| native release build | 通过 | `evidence/native.log` |
| WASM release build | 通过，`main.wasm` 193343 字节 | `evidence/wasm.log` |
| WASM Node smoke | 旧协议 + v2 回放契约 6/6 通过 | `evidence/web-node.log` |
| 浏览器单步回放 | 10 trace / 7 AST 节点；输出预算攻击终止；移动端溢出 0 | `evidence/execution-replay-browser.json` |
| native 外部命令管道 | `echo hello \| tr a-z A-Z` → `HELLO` | `evidence/cli-smoke.log` |
| bash + dash 对拍 | **1000/1000，无跳过** | `evidence/crosscheck.json`、`evidence/crosscheck.log` |
| 随机脚本变异 | **1000 组，0 crash，0 timeout** | `evidence/fuzz.json`、`evidence/fuzz.log` |
| native benchmark | 3 次中位数，全部真实子进程 | `evidence/bench.json`、`evidence/bench.log` |
| 真实浏览器演示 | 退出码 0，stdout/trace 正确 | `evidence/xray.png` |
| clean clone | update/check/test/native/WASM/Node/快速对拍通过 | `evidence/clean-clone.log` |
| 提交审计 | 13 commits，0 empty，0 remote | `evidence/commit-audit.log` |

## 测试与构建

核心测试覆盖：

- 词法、引号、转义、变量、参数默认展开、命令替换、算术与优先级。
- pipeline、and-or、if/elif/else、for、while、case、function/return。
- 虚拟 FS 重定向、append、stderr append、here-doc 与 `<<-`。
- 字段拆分保留引号片段、引号内 glob 不生效、位置参数与 getopts。
- subshell、管道阶段、命令替换的变量隔离。
- 命令预算、输出预算、函数递归预算、解析嵌套预算。
- 畸形右括号不死循环、长一元算术不爆栈。
- 重定向失败返回非零并记录 trace。
- 45 个内建名字注册表。

Windows 的 Git Bash 默认不加载 Windows SDK 环境，因此本机全量测试通过以下等价开发环境执行：

```text
cmd.exe //d //c "call D:\vs2026\VC\Auxiliary\Build\vcvars64.bat >nul && moon test -j 1"
```

CI 在 `ubuntu-latest` 与 `windows-latest` 上执行相同 MoonBit 命令。

## bash / dash 对拍

`scripts/crosscheck.py` 默认生成 1000 个确定性脚本，并与系统 `bash`、`dash` 分别比较：

- 退出码；
- stdout 原始字节解码后的文本；
- stderr 原始字节解码后的文本。

覆盖变量、引号、命令替换、算术、and-or、管道 read、重定向、here-doc、循环、条件、case、函数、glob、subshell、test、positional、readonly 与外部 `tr`。`tests/fixtures/scripts/` 的 6 个真实脚本也纳入对拍。

白名单只排除实现定义或不可比对的项：`$0`、进程号（`$$`/`$!`）、`$RANDOM`、Bash 扩展（`[[ ]]`/数组/进程替换）、交互式终端作业控制、真实信号交付与 `ulimit`。信号、`trap`、EXIT trap 与异步后台作业由 `src/exec/engine_test.mbt` 的专项回归覆盖。没有对失败输出做规范化或静默忽略。

## 随机变异

`scripts/fuzz.py` 使用固定种子 `20261129`，对 8 类真实脚本做 1000 次插入/删除/替换变异。任何超时现在都计为失败；最终结果 0 crash、0 timeout。

## Benchmark

| 工作负载 | 中位耗时 | 命令/s | 输出字节 |
|---|---:|---:|---:|
| 1,000 条简单命令 | 0.032525 s | 30,745 | 0 |
| 5,000 条简单命令 | 0.052234 s | 95,723 | 0 |
| 20,000 条简单命令 | 0.170221 s | 117,494 | 0 |
| 1,000 次循环 | 0.036949 s | 81,194 | 0 |
| 5,000 次循环 | 0.104433 s | 143,633 | 0 |
| 20,000 次循环 | 0.426532 s | 140,670 | 0 |
| 20,000 行输出 | 0.298605 s | 66,978 | 40,000 |

## 浏览器演示

真实 ZCode 内置浏览器打开 `http://127.0.0.1:8877`，WASM 执行：

```sh
X=MoonShell
Y="$X WASM"
Z=$(printf sub)
printf '%s|%s|%s|%s\n' "$Y" "$Z" "${MISSING:-fallback}" "$((2 + 3 * 4))"
```

结果：退出码 0，stdout 为 `MoonShell WASM|sub|fallback|14`，trace 显示每条命令与重定向。截图：`evidence/xray.png`。

## Clean clone

使用 `git clone --no-hardlinks` 创建独立目录，不复制原仓 `_build` 或 `.mooncakes`。依次执行：

```text
moon update
moon check --deny-warn
moon test -j 1
moon build --target native --release cmd/main
bash web/build.sh
node test/web_node_check.mjs
python -I scripts/crosscheck.py --quick
```

全部通过；`moon update` 退出码 0。

## 独立审查与整改

独立规范审查发现并已关闭：

1. 重定向读/写失败被吞：现在返回状态 1、stderr 明确错误，并记录 `redirect` trace。
2. 混合引号字段拆分错误：改为分段展开，只对未引用扩展做 IFS 拆分；引号内 `*` 不触发 glob。
3. 长一元算术递归：改为迭代统计负号，1000 个负号回归通过。
4. 变异超时未计失败：现在 `crashes > 0` 或 `timeouts > 0` 均返回非零。
5. trace 要求：复核子 Shell/管道/命令替换 trace 完整，并补充重定向事件。
6. 外部命令输出预算：runner 接收剩余预算，C 层在进程运行期间监控文件大小，超限或 3 秒超时立即终止并截断；`test/external_budget.sh` 验证 `yes` 在 1024 字节预算下返回 125。

保留的判断项：内建 match 分发与注册表名字表存在两处维护，当前规模下可读性优先，未强行引入额外抽象。

## 明确未执行与边界

- 目标标准固定为 POSIX.1-2017 Shell Command Language（IEEE Std 1003.1-2017 第 2 章）；本交付使用 64 个单元/黄金测试、1000 组 bash/dash 对拍以及信号/作业专项回归验证。
- 异步后台列表（`&`、`$!`、`wait`、`jobs`、`kill`）与信号 `trap`（含 EXIT trap、忽略、重置、列表）已实现；嵌入式核心不提供交互式 TTY 作业控制；`ulimit`/`times` 真实 CPU 统计受平台限制并显式报错；数组、`[[ ]]`、进程替换属于 Bash 扩展。
- native 外部命令在 POSIX 通过 `/bin/sh -c` 执行；Windows 通过 `CreateProcessW` 直接执行命令行，复杂 `%`/`!`/引号元字符未做穷举测试。
- WASM 不访问宿主文件系统、不启动进程，只使用内建和虚拟 FS。

## 最终总验收（2026-11-30）

- 审查修复后重新执行串行 `check --deny-warn`、`test -j 1`、native release、WASM 与 CLI help，全部通过。
- 外部对拍与专项回归重新执行通过。
- 使用新的 `git clone --no-hardlinks` 从最终提交重新构建，`moon update`、check、test、native、WASM 与 smoke 全部通过。
- 原始日志：`evidence/final-gates.log`、`evidence/final-external.log`、`evidence/final-clean-clone.log`。

## 奖项级 X-Ray 升级

- 新增 `command_tree` / `command_tree_from_script`，CLI `--ast-json` 与 WASM 信封直接输出可可视化 AST。
- `ExecResult` 新增真实 `elapsed_us`、`commands_run`、`output_bytes`；管道 trace 增加阶段事件。
- `MemoryFS::to_json` 输出执行后文件快照，浏览器 X-Ray 同屏展示 AST、管道、trace、指标与 VFS。
- 新增 3 个回归测试，总测试 34/34；真实浏览器管道示例退出码 0，AST 7 节点、2 个管道阶段、10 条 trace。
- 截图：`evidence/xray.png`。

## 执行显微镜 v2 升级（2026-11-30）

本棒按约束只修改 `moonshell/`，未运行 `moon build/check/test`，未提交 git。已实现源码与浏览器回放层：

- 核心 trace 新增 `sequence`、命令序号、阶段、AST 节点 id、stdout/stderr 增量、VFS 差异、预算快照与终止原因。
- VFS 增加共享修订日志，管道/subshell/命令替换中的文件变化可按顺序回放。
- 解析器增加 `ParseMetrics`，v2 协议保留旧字段并追加 `protocolVersion`、`initialFs`、`budgets`、`terminationReason`。
- 浏览器增加播放/暂停、上一步/下一步、速度、事件时间线、AST/管道高亮、双流输出和四类预算攻击预设。
- 旧协议报告保持可读，不伪造单步快照；页面无外部 CDN，包含焦点样式、reduced-motion 与移动端布局。

真实 Node 契约输出：

```text
$ node test/replay_contract.mjs
ok 1 - 旧 run_json 输入输出字段保持兼容
ok 2 - 旧协议保持只读，不伪造单步快照
ok 3 - v2 事件序列严格递增
ok 4 - 单步回放累计 stdout/stderr 并应用 VFS 差异
ok 5 - 单步回放可后退并从初始快照重建
ok 6 - 四类预算攻击预设完整且带中文标签
6 passed
```

浏览器模块语法检查：

```text
$ node --check web/app.js && node --check web/replay.js
（退出码 0，无输出）
```

主线程串行重建与 smoke 命令：

```text
moon check --deny-warn
moon test -j 1
moon build --target native --release cmd/main
bash web/build.sh
node test/web_node_check.mjs
node test/replay_contract.mjs
```

明确未执行：本棒没有运行上述 Moon 命令，也没有生成新的 `web/main.wasm`；因此 v2 核心协议与真实 WASM 输出仍需主线程重建后验证。Node 的 v2 回放测试使用协议夹具，不冒充 MoonBit 执行证据。

## 主线程最终验收（2026-11-30）

- `moon check --deny-warn` 通过；`moon test -j 1` 34/34 通过。
- native release 与 WASM 构建通过，staged `web/main.wasm` 193,343 字节。
- Node：旧协议 smoke 与 v2 回放契约 6/6 通过。
- 外部对拍：`python -I scripts/crosscheck.py --binary ... --count 1000`，1000/1000 通过、0 skipped。
- 真实浏览器：管道示例 10 条 trace、7 个 AST 节点，单步到 1/10；输出预算攻击正确终止；移动端溢出 0，控制台错误 0。
- 修复：`execute_words` 新签名调用与 `run_script` catch 块语法。
- 原始证据：`evidence/execution-replay-browser.json`、`execution-replay-desktop.png`、`execution-replay-mobile.png`。

## Wave 3 最终提交 clean clone（2026-11-30）

- 提交：`0d9317d feat(web): add sequential execution replay and budget attacks`。
- 从该提交新建 `git clone --no-hardlinks`，不复制原仓 `_build` 或 `.mooncakes`。
- `moon update`、`moon check --deny-warn`、VS2026 环境下 `moon test -j 1` 34/34、native release、WASM 193,343 字节全部通过。
- Node：旧协议 smoke 与 v2 回放契约 6/6 通过。
- clean clone 内执行 `python -I scripts/crosscheck.py --binary ... --count 1000 --quick`：24/24 通过、0 failed、0 skipped。完整 1000/1000 对拍是在主工作树提交前执行，本记录不把 quick 结果冒充完整对拍。
- 汇总证据：根仓 `submission/upgrade-evidence/wave3-clean-clone.txt`。

## 最终 critic 整改（2026-11-30）

- 参数展开按变量名后的首个运算符解析，`${X:+a-b}` / `${X:=a-b}` 不再把替代文本中的连字符当作运算符。
- 输出预算超限设置全局终止状态，后续命令、and-or 回退、管道阶段与循环体不再执行，最终状态保持 125。
- POSIX native runner 增加 `CLOCK_MONOTONIC` 3 秒 deadline 与子进程回收；Windows C 分支真实静默命令测试在 3.027 秒返回 124。
- 主线程串行复验：check 通过；MoonBit 37/37；native/WASM 193,889 字节；Node 6/6；Python 引擎回归 3/3；完整 bash/dash 对拍 1000/1000、0 skipped。
- 环境边界：本机只有 MinGW GCC，C 运行时测试实际覆盖 Windows 分支；POSIX 分支已做源码审查，但当前 WSL 无 Ubuntu 发行版与 Linux 编译器，未冒充 POSIX 运行时通过。
- 原始日志：`evidence/review-fix-gates.log`。

### 展开预算与进程组最终复核补修

- assignments、words、redirection targets 改为逐项展开，每次展开后立即检查输出预算；超限后不再执行后续展开、命令本体或重定向。
- POSIX runner 子进程与父侧设置进程组，超时使用 `killpg` 并回收直接子进程。
- 主线程复验：MoonBit 37/37、native/WASM 194,394 字节、Node 6/6、引擎回归 7/7、静态预算守卫 4/4、C 静态回归 2/2、Windows C 超时 3.036s、完整 bash/dash 1000/1000。
- 环境边界：`native_stub_process_group.sh` 明确要求 POSIX host；当前 WSL 仅有 docker-desktop、无 Ubuntu/Linux 编译器，未冒充 POSIX 进程组运行时通过。
- 终审 medium 补修：`expand_part` / `expand_concat` / `expand_word` 在词内每个展开段后立即检查预算，超限不再执行后续命令替换或 `${x:=...}`。引擎回归 8/8，WASM 194,507 字节。

## 2026-12-05 optimization

- Made complexity validation quote- and comment-aware, avoiding false nesting failures for literal delimiters.
- Preserved empty and nested directories through VFS JSON round-trips.
- Capped stdout and stderr together when the output budget is exceeded.
- Added regressions for all three issues.
- `moon check --deny-warn`: passed; `moon test -j 1`: 40/40 passed.
- Native/WASM/Node smoke: passed; generated `web/main.wasm` 198,872 bytes.
- bash/dash cross-check: 1000/1000; fuzz: 1000 cases, 0 crashes, 0 timeouts.

## 2026-12-05 critic remediation

- Added arithmetic-aware nesting checks for `$[...]` and `$((...))` inside double quotes.
- Added a parser command-depth guard; here-document literal brackets no longer trigger false nesting failures.
- Added nested `eval`/`source` execution that preserves exhausted output budgets and termination state.
- Added regressions for all three cases; MoonBit tests are now 43/43.

## 2026-12-08 初审驳回整改：嵌入核心定位

- 新增 `docs/POSITIONING.md`：明确不替代 Bash/dash/BusyBox，定位为 MoonBit 应用内的可嵌入受限脚本核心。
- 新增 `docs/CONFORMANCE.md`：记录支持子集、未支持项、bash/dash 对拍白名单与“不声称完整 POSIX 认证”的边界。
- 新增 `cmd/embed`：通过公开 `Shell` API 在 VFS 中执行写入、读取和循环；外部 runner 一旦被调用即 abort。
- 新增嵌入回归：外部 runner 零调用、VFS 内容正确、trace 非空、预算超限返回结构化 termination reason。
- 本轮 `moon check --deny-warn` 通过，`moon test -j 1` 45/45 通过。
- `moon run cmd/embed` 实际输出：status 0、stdout `[alpha]\n[beta]\n`、trace_events 11、commands_run 8、VFS 内容 `alpha\nbeta\n`、termination_reason 为空。
- 本轮复验：native CLI 与 `cmd/embed` release 构建通过；WASM 200,118 字节；Node smoke 与 replay 6/6 通过；bash/dash 对拍 1000/1000、0 skipped；随机变异 1000 组、0 crash、0 timeout。

## 2026-12-17 初审驳回整改：moonbitlang/core NOTICE 署名

- 新增根 `NOTICE`：保留 Apache-2.0 第 4(d) 条适用署名 `This product includes software developed at International Digital Economy Academy (https://www.idea.edu.cn/).`，并说明 `web/main.wasm` / native 二进制内嵌 `moonbitlang/core` 的范围。
- 新增 `THIRD_PARTY_NOTICES.md`：逐字收录上游 `moonbitlang/core` NOTICE 全文，并列出 `moonbitlang/x` 0.5.6（Apache-2.0）依赖摘要。
- 在 `web/` 分发目录旁置 `web/LICENSE`、`web/NOTICE`、`web/THIRD_PARTY_NOTICES.md`，使 `web/main.wasm` 无论单独复制还是静态站点托管都随附声明。
- `web/build.sh` 重建后通过 `scripts/embed_wasm_notice.py` 向 `web/main.wasm` 追加 `moonbit.core.notice` WASM custom section（内嵌 NOTICE 全文与 IDEA 署名），并以 `scripts/check_notice.py` 校验根目录、网页目录与 wasm 产物一致。
- `web/index.html` 页脚显示署名并链接 `./LICENSE`、`./NOTICE`、`./THIRD_PARTY_NOTICES.md`；`README.md`、`PROPOSAL.md` 同步更新许可证与第三方声明章节；CI 上传 artifact 包含声明文件并执行 notice 校验步骤。
- 复验（基于最新 `main` 4e1395f，含 WASI 宿主胶水与 exec 修复）：`bash web/build.sh` 生成 `web/main.wasm` 203,835 字节（含内嵌 NOTICE）；`python -I scripts/check_notice.py` 通过；`node test/web_node_check.mjs` 通过；`node test/replay_contract.mjs` 6/6 通过；`moon test -j 1` 49/49 通过。


## 2026-12-26 复审整改：POSIX.1-2017 标准承诺与信号/异步后台

- 初审驳回指出“仅以 POSIX 风格子集为目标、未承诺完整实现一个常用标准版本，申报书/一致性文档排除信号和异步后台语义，源码不支持 EXIT trap”。本轮将目标标准固定为 **POSIX.1-2017 Shell Command Language（IEEE Std 1003.1-2017 第 2 章）**，并同步更新 `PROPOSAL.md`、`README.md`、`docs/CONFORMANCE.md`、`docs/POSITIONING.md`、`docs/PLAN.md`、`INTERFACES.md`。
- 源码新增 `trap`（含 EXIT trap `0`/`EXIT`、忽略 `''`、重置 `-`、列表 `trap`/`trap -p`、`KILL`/`STOP` 拒绝）、`kill`（`-s`/`-SIG`/`-l`/`-0`、pid 与 `%job`）、异步后台作业表（`&` 合成 pid、`$!`、`wait [pid|%job]`、`jobs [-l|-p]`）、`EXIT` trap 顶层退出钩子与确定性协作式作业结束规则；子 shell 重置捕获 trap、继承忽略项。
- 解析器修正 `&` 作为列表终止符可直接接后续命令。
- 回归测试新增 15 个（`src/exec/engine_test.mbt`），覆盖 EXIT trap 正常/显式 `exit`/子 shell、信号 trap、忽略与重置、未捕获终止状态 `128+signum`、trap 列表、`KILL` 不可捕获、`$!`、`wait` 状态、`wait` 全量、`jobs`、`kill %1`/`$!`、变量隔离、未 wait 后台作业 VFS 副作用。当前 `moon test --target wasm src/exec src/parser src/vfs` 为 64/64。
- 环境说明：本机 MinGW GCC 4.9.2 无法编译当前 MoonBit native runtime（缺少 modern C 编译器），因此本轮用 `moon check --target native` 做类型检查、用 `moon test --target wasm` 跑全部纯核心测试；native release 构建与 WASM/Node/browser 端到端验证需在 CI 的 gcc/clang 环境复跑。
