fn help() -> String {
  "MoonShell 可移植 Shell\n\n用法：\n  moonshell -c 'echo hello'\n  moonshell script.sh\n  moonshell --vfs files.json script.sh\n  moonshell --trace-json script.sh\n  moonshell --trace-file trace.json script.sh\n  moonshell --no-external script.sh\n\n选项：\n  -c                 直接执行后面的脚本字符串\n  --vfs PATH         从 JSON 加载虚拟文件系统\n  --trace-json       输出包含 status/stdout/stderr/trace 的 JSON 信封\n  --trace-file PATH  保存 trace JSON，同时正常输出脚本结果\n  --no-external      禁用 native 外部命令\n  --help             显示此帮助\n"
}

fn fail(message : String) -> Unit {
  @native.write_stderr(@utf8.encode("moonshell: " + message + "\n"))
  @native.exit_process(2)
}

fn make_trace_json(result : @exec.ExecResult, shell : @exec.Shell, ast : Json?) -> Json {
  let events : Array[Json] = result.trace.map(fn(event) {
    let fields : Map[String, Json] = Map([])
    fields["kind"] = Json::string(event.kind)
    fields["detail"] = Json::string(event.detail)
    fields["status"] = @json.to_json(event.status)
    Json::object(fields)
  })
  let metrics : Map[String, Json] = Map([])
  metrics["elapsed_us"] = @json.to_json(result.elapsed_us)
  metrics["commands_run"] = @json.to_json(result.commands_run)
  metrics["output_bytes"] = @json.to_json(result.output_bytes)
  let fields : Map[String, Json] = Map([])
  fields["status"] = @json.to_json(result.status)
  fields["stdout"] = Json::string(@utf8.decode_lossy(result.stdout))
  fields["stderr"] = Json::string(@utf8.decode_lossy(result.stderr))
  fields["trace"] = Json::array(events)
  fields["metrics"] = Json::object(metrics)
  fields["fs"] = @json.parse(shell.fs.to_json()) catch { _ => Json::empty_object() }
  match ast { Some(tree) => fields["ast"] = tree; None => () }
  Json::object(fields)
}

fn main {
  let args = @env.args()
  let mut script : String? = None
  let mut script_path : String? = None
  let mut vfs_path : String? = None
  let mut trace_file : String? = None
  let mut trace_json = false
  let mut ast_json = false
  let mut allow_external = true
  let mut max_commands = 10_000
  let mut max_output_bytes = 1_048_576
  let mut index = 1
  while index < args.length() {
    let arg = args[index]
    match arg {
      "-c" => {
        if index + 1 >= args.length() { fail("-c 需要脚本参数") }
        index += 1
        script = Some(args[index])
      }
      "--vfs" => {
        if index + 1 >= args.length() { fail("--vfs 需要文件路径") }
        index += 1
        vfs_path = Some(args[index])
      }
      "--trace-file" => {
        if index + 1 >= args.length() { fail("--trace-file 需要文件路径") }
        index += 1
        trace_file = Some(args[index])
      }
      "--trace-json" => trace_json = true
      "--ast-json" => { ast_json = true; trace_json = true }
      "--no-external" => allow_external = false
      "--max-commands" => {
        if index + 1 >= args.length() { fail("--max-commands 需要整数") }
        index += 1
        max_commands = (@string.parse_int(args[index]) catch { _ => 0 }).max(1)
      }
      "--max-output-bytes" => {
        if index + 1 >= args.length() { fail("--max-output-bytes 需要整数") }
        index += 1
        max_output_bytes = (@string.parse_int(args[index]) catch { _ => 0 }).max(1)
      }
      "--help" | "-h" => { @native.write_stdout(@utf8.encode(help())); @native.exit_process(0) }
      _ => {
        if arg.has_prefix("-") { fail("未知选项：" + arg) }
        match script_path { Some(_) => fail("只能指定一个脚本文件"); None => () }
        script_path = Some(arg)
      }
    }
    index += 1
  }
  let source = match script {
    Some(value) => value
    None => match script_path {
      Some(path) => @fs.read_file_to_string(path) catch { _ => { fail("无法读取脚本文件：" + path); return } }
      None => { @native.write_stdout(@utf8.encode(help())); @native.exit_process(0); return }
    }
  }
  let config : @exec.ShellConfig = {
    virtual_fs: true,
    allow_external,
    max_commands,
    max_output_bytes,
    external_runner: @native.native_runner,
  }
  let shell = @exec.Shell::new(config)
  match vfs_path {
    Some(path) => {
      let json = @fs.read_file_to_string(path) catch { _ => { fail("无法读取虚拟文件系统：" + path); return } }
      let fs = @vfs.MemoryFS::from_json(json) catch { _ => { fail("虚拟文件系统 JSON 无效"); return } }
      shell.set_fs(fs)
    }
    None => ()
  }
  let ast = if ast_json {
    Some(try @exec.command_tree_from_script(source) catch { error => { fail(error.to_string()); return } })
  } else {
    None
  }
  let result = shell.run_script(source)
  let report = make_trace_json(result, shell, ast)
  match trace_file {
    Some(path) => { let _ = @fs.write_string_to_file(path, report.stringify(indent=2)) catch { _ => fail("无法写入 trace 文件：" + path) } }
    None => ()
  }
  if trace_json {
    @native.write_stdout(@utf8.encode(report.stringify(indent=2) + "\n"))
  } else {
    @native.write_stdout(result.stdout)
    @native.write_stderr(result.stderr)
  }
  @native.exit_process(result.status.land(255))
}
