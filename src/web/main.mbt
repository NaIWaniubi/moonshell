fn json_field(value : Json, name : String) -> Json? {
  match value {
    Object(fields) => fields.get(name)
    _ => None
  }
}

fn json_string(value : Json) -> String? {
  match value { String(text) => Some(text); _ => None }
}

fn json_int(value : Json, default : Int) -> Int {
  match value { Number(number, ..) => number.to_int(); _ => default }
}

fn optional_string_json(value : String?) -> Json {
  match value { Some(text) => Json::string(text); None => Json::null() }
}

fn budgets_json(commands_run : Int, max_commands : Int, output_bytes : Int, max_output_bytes : Int, function_depth : Int, parse_depth : Int) -> Json {
  let commands : Map[String, Json] = Map([])
  commands["used"] = @json.to_json(commands_run)
  commands["limit"] = @json.to_json(max_commands)
  let output : Map[String, Json] = Map([])
  output["used"] = @json.to_json(output_bytes)
  output["limit"] = @json.to_json(max_output_bytes)
  let recursion : Map[String, Json] = Map([])
  recursion["used"] = @json.to_json(function_depth)
  recursion["limit"] = @json.to_json(128)
  let parse : Map[String, Json] = Map([])
  parse["used"] = @json.to_json(parse_depth)
  parse["limit"] = @json.to_json(256)
  let fields : Map[String, Json] = Map([])
  fields["commands"] = Json::object(commands)
  fields["output"] = Json::object(output)
  fields["recursion"] = Json::object(recursion)
  fields["parse"] = Json::object(parse)
  Json::object(fields)
}

fn budget_snapshot_json(snapshot : @exec.BudgetSnapshot) -> Json {
  budgets_json(snapshot.commands_run, snapshot.max_commands, snapshot.output_bytes, snapshot.max_output_bytes, snapshot.function_depth, snapshot.parse_depth)
}

fn fs_change_json(change : @vfs.FsChange) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["path"] = Json::string(change.path)
  fields["op"] = Json::string(change.op)
  fields["before"] = optional_string_json(change.before)
  fields["after"] = optional_string_json(change.after)
  Json::object(fields)
}

fn event_json(event : @exec.TraceEvent) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["kind"] = Json::string(event.kind)
  fields["detail"] = Json::string(event.detail)
  fields["status"] = @json.to_json(event.status)
  fields["sequence"] = @json.to_json(event.sequence)
  fields["command"] = @json.to_json(event.command)
  fields["stage"] = Json::string(event.stage)
  fields["nodeId"] = Json::string(event.node_id)
  fields["stdoutDelta"] = Json::string(event.stdout_delta)
  fields["stderrDelta"] = Json::string(event.stderr_delta)
  fields["vfsChanges"] = Json::array(event.vfs_changes.map(fn(change) { fs_change_json(change) }))
  fields["fsRevision"] = @json.to_json(event.fs_revision)
  fields["budgets"] = budget_snapshot_json(event.budgets)
  fields["terminationReason"] = Json::string(event.termination_reason)
  Json::object(fields)
}

fn error_json(message : String, reason : String, max_commands : Int, max_output_bytes : Int) -> String {
  let fields : Map[String, Json] = Map([])
  fields["protocolVersion"] = @json.to_json(2)
  fields["status"] = @json.to_json(2)
  fields["stdout"] = Json::string("")
  fields["stderr"] = Json::string(message)
  fields["trace"] = Json::array([])
  fields["ast"] = Json::array([])
  fields["metrics"] = Json::object(Map([]))
  fields["fs"] = Json::object(Map([]))
  fields["initialFs"] = Json::object(Map([]))
  fields["budgets"] = budgets_json(0, max_commands, 0, max_output_bytes, 0, 0)
  fields["terminationReason"] = Json::string(reason)
  Json::object(fields).stringify()
}

/// 浏览器协议：旧输入保持不变，输出追加 v2 回放诊断字段。
pub fn run_json(input : String) -> String {
  let parsed = @json.parse(input) catch { _ => return error_json("无效 JSON", "input", 10_000, 1_048_576) }
  let script = match json_field(parsed, "script") {
    Some(value) => match json_string(value) { Some(text) => text; None => return error_json("script 必须是字符串", "input", 10_000, 1_048_576) }
    None => return error_json("缺少 script 字段", "input", 10_000, 1_048_576)
  }
  let max_commands = match json_field(parsed, "maxCommands") { Some(value) => json_int(value, 10_000).max(1); None => 10_000 }
  let max_output = match json_field(parsed, "maxOutputBytes") { Some(value) => json_int(value, 1_048_576).max(1); None => 1_048_576 }
  let shell = @exec.Shell::new({
    virtual_fs: true,
    allow_external: false,
    max_commands,
    max_output_bytes: max_output,
    external_runner: @exec.no_external,
  })
  match json_field(parsed, "vfs") {
    Some(value) => {
      let fs = match value {
        String(text) => @vfs.MemoryFS::from_json(text) catch { _ => return error_json("虚拟文件系统 JSON 无效", "input", max_commands, max_output) }
        Object(_) => @vfs.MemoryFS::from_json(value.stringify()) catch { _ => return error_json("虚拟文件系统 JSON 无效", "input", max_commands, max_output) }
        _ => return error_json("vfs 必须是对象或 JSON 字符串", "input", max_commands, max_output)
      }
      shell.set_fs(fs)
    }
    None => ()
  }
  let initial_fs = @json.parse(shell.fs.to_json()) catch { _ => Json::empty_object() }
  let (commands, parse_metrics) = try @parser.parse_program_with_metrics(script) catch { error => return error_json(error.to_string(), "parse", max_commands, max_output) }
  shell.set_parse_depth(parse_metrics.max_depth)
  let result = shell.run(commands)
  let events : Array[Json] = result.trace.map(fn(event) { event_json(event) })
  let metrics : Map[String, Json] = Map([])
  metrics["elapsed_us"] = @json.to_json(result.elapsed_us)
  metrics["commands_run"] = @json.to_json(result.commands_run)
  metrics["output_bytes"] = @json.to_json(result.output_bytes)
  metrics["max_commands"] = @json.to_json(max_commands)
  metrics["max_output_bytes"] = @json.to_json(max_output)
  let fields : Map[String, Json] = Map([])
  fields["protocolVersion"] = @json.to_json(2)
  fields["status"] = @json.to_json(result.status)
  fields["stdout"] = Json::string(@utf8.decode_lossy(result.stdout))
  fields["stderr"] = Json::string(@utf8.decode_lossy(result.stderr))
  fields["trace"] = Json::array(events)
  fields["ast"] = @exec.command_tree(commands)
  fields["metrics"] = Json::object(metrics)
  fields["fs"] = @json.parse(shell.fs.to_json()) catch { _ => Json::empty_object() }
  fields["initialFs"] = initial_fs
  fields["budgets"] = budget_snapshot_json(result.budgets)
  fields["terminationReason"] = Json::string(result.termination_reason)
  Json::object(fields).stringify()
}

fn main {
  let args = @env.args()
  if args.length() < 2 {
    println(error_json("缺少输入 JSON", "input", 10_000, 1_048_576))
    return
  }
  println(run_json(args[1]))
}
