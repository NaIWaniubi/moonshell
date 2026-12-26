# MoonShell 接口契约（v2.0）

本文件描述当前实现的实际公开接口。包别名分别为 `@parser`、`@exec`、`@vfs`、`@native`、`@web`。

## AST（`@parser`）

```mbt
pub(all) enum WordPart {
  Literal(String)
  SingleQuoted(String)
  DoubleQuoted(Array[WordPart])
  Variable(String)
  CommandSubstitution(String)
  Arithmetic(String)
}

pub(all) struct Word { parts : Array[WordPart] }
pub(all) struct Assignment { name : String; value : Word }
pub(all) struct Redirection { fd : Int; op : RedirOp; target : Word }

pub(all) enum Command {
  Simple(SimpleCommand)
  Pipeline(Array[Command])
  AndOr(Array[(Bool, Command)])
  Background(Command)
  Not(Command)
  Subshell(Array[Command])
  Group(Array[Command])
  If(IfClause)
  For(ForClause)
  While(WhileClause)
  Case(CaseClause)
  Function(String, Array[Command])
}

pub fn parse_program(input : String) -> Array[Command] raise ParseError
pub fn parse_program_with_metrics(input : String) -> (Array[Command], ParseMetrics) raise ParseError

pub(all) struct ParseMetrics {
  max_depth : Int
  input_length : Int
}
```

支持单双引号、反斜杠、`$var`、`${...}`、`$(...)`、反引号、`$[...]`、`$((...))`、`& | ; && || ( )`、if/elif/else、for、while、case、function、`> >> < << <<- 2>`。解析器对输入长度与括号嵌套设预算，畸形右括号会立即报错而不是死循环。

## 执行（`@exec`）

```mbt
pub(all) struct ShellConfig {
  virtual_fs : Bool
  allow_external : Bool
  max_commands : Int
  max_output_bytes : Int
  external_runner : (String, Array[String], Bytes, Int) -> (Int, Bytes, Bytes)
}

pub fn Shell::new(config : ShellConfig) -> Shell
pub fn Shell::default() -> Shell
pub fn Shell::run(self : Shell, commands : Array[@parser.Command]) -> ExecResult
pub fn Shell::run_script(self : Shell, input : String) -> ExecResult
pub fn Shell::set_fs(self : Shell, fs : @vfs.MemoryFS) -> Unit
pub fn Shell::filesystem(self : Shell) -> @vfs.MemoryFS
pub fn Shell::set_stdin(self : Shell, data : Bytes) -> Unit
pub fn Shell::set_parse_depth(self : Shell, depth : Int) -> Unit
pub fn Shell::budget_snapshot(self : Shell) -> BudgetSnapshot
pub fn command_tree(commands : Array[@parser.Command]) -> Json
pub fn command_tree_from_script(input : String) -> Json raise @parser.ParseError

pub(all) struct BudgetSnapshot {
  commands_run : Int
  max_commands : Int
  output_bytes : Int
  max_output_bytes : Int
  function_depth : Int
  max_function_depth : Int
  parse_depth : Int
  max_parse_depth : Int
}

pub(all) struct ExecResult {
  status : Int
  stdout : Bytes
  stderr : Bytes
  trace : Array[TraceEvent]
  elapsed_us : Double
  commands_run : Int
  output_bytes : Int
  budgets : BudgetSnapshot
  termination_reason : String
}

pub(all) struct TraceEvent {
  kind : String
  detail : String
  status : Int
  sequence : Int
  command : Int
  stage : String
  node_id : String
  stdout_delta : String
  stderr_delta : String
  vfs_changes : Array[@vfs.FsChange]
  fs_revision : Int
  budgets : BudgetSnapshot
  termination_reason : String
}
```

- 管道按字节流连接；每个管道阶段在隔离的 Shell 环境中执行。
- subshell、后台作业与命令替换隔离变量、位置参数、函数、cwd 与 trap；虚拟文件系统与 trace 共享。后台作业在 `&` 时捕获状态快照，`wait`/顶层结束时协作完成，`$!` 暴露合成 pid。
- 命令预算、输出预算、函数递归预算均可配置；超限返回 125/126。外部 runner 额外接收剩余输出字节数，native C 层监控文件大小并在 3 秒超时后终止子进程。
- 命令替换捕获 stdout 并去除尾部换行。
- trace 保留旧 `kind/detail/status`，并追加单调 `sequence`、命令序号、阶段、AST `node_id`、stdout/stderr 增量、VFS 差异、预算快照与终止原因。
- `termination_reason` 取值：空字符串（正常）、`input`、`parse`、`command`、`output`、`recursion`。

## 内建（`@exec`）

```mbt
pub(all) struct BuiltinSpec {
  name : String
  run : (Shell, Array[String], Bytes) -> CmdResult?
}
pub fn registry() -> HashMap[String, BuiltinSpec]
pub fn builtin_names() -> Array[String]
```

注册表包含 45 个可移植名字：`: true false echo printf cat ls mkdir rmdir rm touch pwd cd export unset readonly set shift read eval source . exit return break continue test [ type command builtin alias unalias umask times trap wait jobs ulimit hash kill local getopts exec`。

`if/for/while/case` 由解析器作为关键字处理，不占用内建名字。`trap`（含 EXIT trap、忽略、重置、列表）、`wait`、`jobs` 与 `kill` 在可移植核心中实现确定性作业与信号模型；`times`/`ulimit` 明确返回平台限制错误，不伪造成功。

## 虚拟 FS（`@vfs`）

```mbt
pub fn MemoryFS::new() -> MemoryFS
pub fn MemoryFS::from_json(json : String) -> MemoryFS raise FsError
pub fn MemoryFS::mkdir(self : MemoryFS, path : String) -> Unit raise FsError
pub fn MemoryFS::write(self : MemoryFS, path : String, data : Bytes, append : Bool) -> Unit raise FsError
pub fn MemoryFS::read(self : MemoryFS, path : String) -> Bytes raise FsError
pub fn MemoryFS::list(self : MemoryFS, path : String) -> Array[String] raise FsError
pub fn MemoryFS::exists(self : MemoryFS, path : String) -> Bool
pub fn MemoryFS::is_dir(self : MemoryFS, path : String) -> Bool
pub fn MemoryFS::remove(self : MemoryFS, path : String) -> Unit raise FsError
pub fn MemoryFS::to_json(self : MemoryFS) -> String
pub fn MemoryFS::revision(self : MemoryFS) -> Int
pub fn MemoryFS::changes_since(self : MemoryFS, revision : Int) -> Array[FsChange]

pub(all) struct FsChange {
  path : String
  op : String
  before : String?
  after : String?
}
```

路径统一规范化为绝对路径，拒绝越过虚拟根目录的 `..`。`op` 取值为 `write`、`mkdir`、`remove`；修订日志由共享 VFS 对象维护，可跨 fork 顺序回放。

## native CLI

```text
moonshell -c 'echo hello | tr a-z A-Z'
moonshell script.sh
moonshell --vfs tests/fixtures/vfs.json script.sh
moonshell --trace-json script.sh
moonshell --trace-file trace.json script.sh
moonshell --no-external script.sh
moonshell --max-commands 200000 --max-output-bytes 1048576 script.sh
```

- 默认启用 native 外部命令；`--no-external` 禁用。
- 外部命令通过系统 shell 执行，命令名与每个参数分别引用，stdin/stdout/stderr 使用临时文件隔离。
- `--trace-json` 输出 `{status,stdout,stderr,trace}` JSON 信封；`--trace-file` 保存 trace 同时保持原始 stdout/stderr。

## WASM 协议（`@web`）

```mbt
pub fn run_json(input : String) -> String
```

输入保持不变：

```json
{"script":"echo hello","vfs":{"files":{"a.txt":"alpha"}},"maxCommands":10000,"maxOutputBytes":1048576}
```

输出保留旧字段，并追加 v2 回放字段：

```json
{
  "protocolVersion": 2,
  "status": 0,
  "stdout": "hello\n",
  "stderr": "",
  "trace": [{
    "kind": "command",
    "detail": "echo hello",
    "status": 0,
    "sequence": 1,
    "command": 1,
    "stage": "main",
    "nodeId": "node:0",
    "stdoutDelta": "hello\n",
    "stderrDelta": "",
    "vfsChanges": [],
    "fsRevision": 0,
    "budgets": {
      "commands": {"used": 1, "limit": 10000},
      "output": {"used": 6, "limit": 1048576},
      "recursion": {"used": 0, "limit": 128},
      "parse": {"used": 0, "limit": 256}
    },
    "terminationReason": ""
  }],
  "ast": [{"id":"node:0","kind":"simple","label":"echo hello","children":[]}],
  "metrics": {"elapsed_us":0.0,"commands_run":1,"output_bytes":6,"max_commands":10000,"max_output_bytes":1048576},
  "fs": {"files":{},"dirs":["/","/tmp"]},
  "initialFs": {"files":{},"dirs":["/","/tmp"]},
  "budgets": {
    "commands": {"used": 1, "limit": 10000},
    "output": {"used": 6, "limit": 1048576},
    "recursion": {"used": 0, "limit": 128},
    "parse": {"used": 0, "limit": 256}
  },
  "terminationReason": ""
}
```

回放规则：

1. 从 `initialFs` 和空 stdout/stderr 开始；
2. 按 `trace[].sequence` 严格递增应用 `stdoutDelta`、`stderrDelta`、`vfsChanges`；
3. 当前事件的 `nodeId` 对应 `ast[].id`，`stage` 标识管道、subshell、函数或命令替换阶段；
4. 旧报告没有 `protocolVersion: 2` 时只能展示最终结果，浏览器不得合成单步快照。

WASM 只能使用内建与虚拟文件系统，外部进程和宿主文件系统不可用。

## 明确边界

- 目标标准为 POSIX.1-2017 Shell Command Language（IEEE Std 1003.1-2017）；异步后台列表（`&`、`$!`、`wait`、`jobs`、`kill`）与信号 `trap`（含 EXIT trap）已在核心实现。
- 嵌入式核心不提供交互式 TTY 作业控制；`ulimit` 与真实 CPU 时间统计受平台限制并显式报错；数组、`[[ ]]`、进程替换属于 Bash 扩展；管道左端变量不回写父 Shell（POSIX 语义）。
- native 外部命令依赖平台系统 shell；Windows 使用 `cmd.exe` 语义，POSIX 使用 `/bin/sh` 语义，复杂元字符未做穷举测试。
- WASM 只能使用内建与虚拟文件系统；实现定义行为（协作式作业完成顺序、合成 pid）见 `docs/CONFORMANCE.md`；验收以 64 个单元/黄金测试、bash/dash 对拍与信号/作业专项回归为准。

## 嵌入式核心

`cmd/embed` 展示公开 API 的最小用法：

```mbt
let shell = @exec.Shell::new({
  virtual_fs: true,
  allow_external: false,
  max_commands: 1_000,
  max_output_bytes: 65_536,
  external_runner: forbidden_external,
})
let result = shell.run_script(script)
let fs_bytes = shell.fs.read("/work/input") catch { _ => Bytes::from_array([]) }
let fs_text = @utf8.decode_lossy(fs_bytes)
```

`forbidden_external` 在被调用时直接 abort，因此该示例路径不可能启动宿主进程。嵌入调用方仍可通过 `ExecResult` 获得 status、stdout/stderr、trace、budgets 与 termination reason，并通过 `filesystem()` 检查 VFS 结果。
