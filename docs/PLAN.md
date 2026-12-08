# MoonShell 实施计划

## 目标

纯 MoonBit 可嵌入受限脚本执行核心：词法语法、管道/重定向/命令替换/here-doc、变量/glob、45 内建、确定性 VFS、资源预算、可回放 trace、native CLI 与 WASM 实验室。对标 POSIX IEEE 1003.1、bash、dash 的支持子集；明确不替代系统 Shell，也不支持交互式作业控制。

## 切片

1. **S0 契约**：语法、执行模型、环境/FS 抽象、退出码。
2. **S1 词法/语法**：word、quote、expansion、list、pipeline、and-or、compound command、重定向、here-doc。
3. **S2 执行**：进程/命令抽象、管道、重定向、命令替换、退出状态、trap 子集。
4. **S3 内建**：echo/printf/read/cd/pwd/export/unset/set/shift/test/true/false/exit/return/eval/exec/source/alias/unalias/umask/type/command/builtin/readonly/times/trap/wait/jobs（jobs 仅非交互信息）等。
5. **S4 glob/变量**：路径展开、参数、位置参数、特殊参数、算术展开、引号删除。
6. **S5 CLI/WASM**：`-c`、文件执行、trace JSON；浏览器虚拟 FS。
7. **S6 验收**：POSIX 测试集、1000 真实脚本与 bash/dash 对拍、负例、性能。

## 验收断言

| ID | 断言 |
|---|---|
| SH-A1 | check/test/native/WASM 全绿 |
| SH-A2 | POSIX 语法/内建黄金测试通过 |
| SH-A3 | 1000 脚本对拍有统计和白名单 |
| SH-A4 | 管道/重定向/命令替换/here-doc 正确 |
| SH-A5 | 不支持交互式作业控制，文档明确 |
| SH-A6 | trace 可解释每个命令/重定向/退出码 |
| SH-A7 | 恶意深嵌套/超长输入有预算，不栈溢出 |
| SH-A8 | `cmd/embed` 使用公开核心 API，外部 runner 零调用 |

## 风险与回滚

- bash/dash 行为差异必须按用例分类，不能强行统一。
- native 执行外部命令有安全边界：只执行调用方显式给出的命令；默认沙箱 Demo 使用虚拟 FS。
- POSIX 测试集版本固定；失败用例保存最小复现。
