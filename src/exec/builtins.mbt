pub(all) struct BuiltinSpec {
  name : String
  run : (Shell, Array[String], Bytes) -> CmdResult?
} derive(Debug)

fn ok(stdout : String) -> CmdResult {
  CmdResult::{ status: 0, stdout: @utf8.encode(stdout), stderr: Bytes::from_array([]) }
}

fn empty_ok() -> CmdResult {
  ok("")
}

fn status_result(status : Int) -> CmdResult {
  CmdResult::{ status, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
}

fn error_result(status : Int, message : String) -> CmdResult {
  CmdResult::{ status, stdout: Bytes::from_array([]), stderr: @utf8.encode(message + "\n") }
}

fn builtin_echo(args : Array[String]) -> CmdResult {
  let mut newline = true
  let mut start = 0
  if args.length() > 0 && args[0] == "-n" { newline = false; start = 1 }
  let mut text = args[start:].join(" ")
  if newline { text += "\n" }
  ok(text)
}

fn builtin_printf(args : Array[String]) -> CmdResult {
  if args.length() == 0 { return empty_ok() }
  let format = args[0].to_array()
  let out = StringBuilder::StringBuilder()
  let mut arg_index = 1
  let mut repeat = true
  while repeat {
    let before = arg_index
    let mut i = 0
    while i < format.length() {
      let c = format[i]
      if c.to_int() == 92 && i + 1 < format.length() {
        i += 1
        let escaped = format[i]
        if escaped.to_int() == 110 { out.write_char((10 : Int).to_char().unwrap()) }
        else if escaped.to_int() == 116 { out.write_char((9 : Int).to_char().unwrap()) }
        else if escaped.to_int() == 114 { out.write_char((13 : Int).to_char().unwrap()) }
        else if escaped.to_int() == 92 { out.write_char((92 : Int).to_char().unwrap()) }
        else { out.write_char(escaped) }
      } else if c == '%' && i + 1 < format.length() {
        i += 1
        if format[i] == '%' {
          out.write_char('%')
        } else if format[i] == 's' {
          if arg_index < args.length() { out.write_string(args[arg_index]); arg_index += 1 }
        } else if format[i] == 'd' || format[i] == 'i' {
          let value = if arg_index < args.length() {
            let parsed = @string.parse_int(args[arg_index]) catch { _ => 0 }
            arg_index += 1
            parsed
          } else {
            0
          }
          out.write_string(value.to_string())
        } else {
          out.write_char('%')
          out.write_char(format[i])
        }
      } else {
        out.write_char(c)
      }
      i += 1
    }
    repeat = arg_index < args.length() && arg_index > before
  }
  ok(out.to_string())
}

fn builtin_cat(shell : Shell, args : Array[String]) -> CmdResult {
  if args.length() == 0 {
    return CmdResult::{ status: 0, stdout: shell.read_input_all(), stderr: Bytes::from_array([]) }
  }
  let parts : Array[Bytes] = []
  for arg in args {
    if arg == "-" { parts.push(shell.read_input_all()); continue }
    let data = shell.fs.read(shell.resolve_path(arg)) catch { _ => return error_result(1, "cat: " + arg + ": no such file") }
    parts.push(data)
  }
  CmdResult::{ status: 0, stdout: bytes_concat(parts), stderr: Bytes::from_array([]) }
}

fn builtin_ls(shell : Shell, args : Array[String]) -> CmdResult {
  let target = if args.length() > 0 && !args[0].has_prefix("-") { args[0] } else { "." }
  let names = shell.fs.list(shell.resolve_path(target)) catch { _ => return error_result(1, "ls: cannot open " + target) }
  if names.length() == 0 { empty_ok() } else { ok(names.join("\n") + "\n") }
}

fn builtin_mkdir(shell : Shell, args : Array[String]) -> CmdResult {
  if args.length() == 0 { return error_result(1, "mkdir: missing operand") }
  for arg in args {
    let _ = shell.fs.mkdir(shell.resolve_path(arg)) catch { _ => return error_result(1, "mkdir: cannot create " + arg) }
  }
  empty_ok()
}

fn builtin_rmdir(shell : Shell, args : Array[String]) -> CmdResult {
  if args.length() == 0 { return error_result(1, "rmdir: missing operand") }
  for arg in args {
    let path = shell.resolve_path(arg)
    let names = shell.fs.list(path) catch { _ => return error_result(1, "rmdir: cannot open " + arg) }
    if names.length() != 0 { return error_result(1, "rmdir: directory not empty: " + arg) }
    let _ = shell.fs.remove(path) catch { _ => return error_result(1, "rmdir: cannot remove " + arg) }
  }
  empty_ok()
}

fn builtin_rm(shell : Shell, args : Array[String]) -> CmdResult {
  let mut recursive = false
  let mut start = 0
  while start < args.length() && args[start].has_prefix("-") {
    if args[start].contains("r") || args[start].contains("R") { recursive = true }
    start += 1
  }
  if start == args.length() { return error_result(1, "rm: missing operand") }
  for i in start..<args.length() {
    let arg = args[i]
    let path = shell.resolve_path(arg)
    if !shell.fs.exists(path) { return error_result(1, "rm: cannot remove " + arg) }
    if shell.fs.is_dir(path) && !recursive { return error_result(1, "rm: is a directory: " + arg) }
    let _ = shell.fs.remove(path) catch { _ => return error_result(1, "rm: cannot remove " + arg) }
  }
  empty_ok()
}

fn builtin_touch(shell : Shell, args : Array[String]) -> CmdResult {
  if args.length() == 0 { return error_result(1, "touch: missing file operand") }
  for arg in args {
    let path = shell.resolve_path(arg)
    if !shell.fs.exists(path) {
      let _ = shell.fs.write(path, Bytes::from_array([]), false) catch { _ => return error_result(1, "touch: cannot touch " + arg) }
    }
  }
  empty_ok()
}

fn builtin_test(shell : Shell, args : Array[String]) -> CmdResult {
  if args.length() == 0 { return status_result(1) }
  if args.length() == 1 { return if args[0] != "" { empty_ok() } else { status_result(1) } }
  if args.length() == 2 {
    let value = args[1]
    let result = match args[0] {
      "-z" => value == ""
      "-n" => value != ""
      "-e" => shell.fs.exists(shell.resolve_path(value))
      "-f" => { let path = shell.resolve_path(value); shell.fs.exists(path) && !shell.fs.is_dir(path) }
      "-d" => shell.fs.is_dir(shell.resolve_path(value))
      _ => false
    }
    return if result { empty_ok() } else { status_result(1) }
  }
  if args.length() == 3 {
    let left = args[0]
    let right = args[2]
    let result = match args[1] {
      "=" | "==" => left == right
      "!=" => left != right
      "-eq" => (@string.parse_int(left) catch { _ => 0 }) == (@string.parse_int(right) catch { _ => 0 })
      "-ne" => (@string.parse_int(left) catch { _ => 0 }) != (@string.parse_int(right) catch { _ => 0 })
      "-lt" => (@string.parse_int(left) catch { _ => 0 }) < (@string.parse_int(right) catch { _ => 0 })
      "-le" => (@string.parse_int(left) catch { _ => 0 }) <= (@string.parse_int(right) catch { _ => 0 })
      "-gt" => (@string.parse_int(left) catch { _ => 0 }) > (@string.parse_int(right) catch { _ => 0 })
      "-ge" => (@string.parse_int(left) catch { _ => 0 }) >= (@string.parse_int(right) catch { _ => 0 })
      _ => false
    }
    return if result { empty_ok() } else { status_result(1) }
  }
  status_result(2)
}

fn builtin_getopts(shell : Shell, args : Array[String]) -> CmdResult {
  if args.length() < 2 { return error_result(2, "getopts: usage: getopts optstring name [args]") }
  let options = args[0].to_array()
  let name = args[1]
  let parameters = if args.length() > 2 { args[2:].to_owned() } else { shell.positional }
  let index = @string.parse_int(shell.vars.get("OPTIND").unwrap_or("1")) catch { _ => 1 }
  if index > parameters.length() {
    shell.set_var("OPTIND", index.to_string())
    return status_result(1)
  }
  let current = parameters[index - 1]
  if current == "--" {
    shell.set_var("OPTIND", (index + 1).to_string())
    return status_result(1)
  }
  let chars = current.to_array()
  if chars.length() < 2 || chars[0] != '-' {
    shell.set_var("OPTIND", (index + 1).to_string())
    return status_result(1)
  }
  let option = chars[1]
  let mut found = -1
  for i in 0..<options.length() { if options[i] == option { found = i; break } }
  if found < 0 {
    shell.set_var(name, "?")
    shell.set_var("OPTARG", option.to_string())
    shell.set_var("OPTIND", (index + 1).to_string())
    return empty_ok()
  }
  let needs_value = found + 1 < options.length() && options[found + 1] == ':'
  if needs_value {
    if index >= parameters.length() {
      shell.set_var(name, ":")
      shell.set_var("OPTARG", option.to_string())
      shell.set_var("OPTIND", (index + 1).to_string())
      return empty_ok()
    }
    shell.set_var("OPTARG", parameters[index])
    shell.set_var("OPTIND", (index + 2).to_string())
  } else {
    shell.set_var("OPTARG", "")
    shell.set_var("OPTIND", (index + 1).to_string())
  }
  shell.set_var(name, option.to_string())
  empty_ok()
}

fn command_info(shell : Shell, target : String) -> CmdResult {
  if shell.funcs.contains(target) { return ok(target + " is a shell function\n") }
  if registry().contains(target) { return ok(target + " is a shell builtin\n") }
  if shell.config.allow_external { return ok(target + " is an external command\n") }
  error_result(1, "type: " + target + ": not found")
}

fn print_vars(shell : Shell) -> CmdResult {
  let mut text = ""
  for entry in shell.vars { text += entry.0 + "=" + entry.1 + "\n" }
  ok(text)
}

fn builtin_trap(shell : Shell, args : Array[String]) -> CmdResult {
  let mut start = 0
  if args.length() == 0 {
    return print_traps(shell)
  }
  if args[0] == "-p" {
    return print_traps(shell)
  }
  if args[0] == "--" {
    start = 1
  }
  if start >= args.length() {
    return print_traps(shell)
  }
  let action = args[start]
  let conditions = args[start + 1:].to_owned()
  if conditions.length() == 0 {
    match canonical_signal(action) {
      Some(sig) => {
        if sig == "KILL" || sig == "STOP" {
          return error_result(1, "trap: " + sig + " cannot be trapped")
        }
        ignore(shell.traps.remove(sig))
        return empty_ok()
      }
      None => return error_result(2, "trap: usage: trap [action condition ...]")
    }
  }
  let mut status = 0
  let mut err = ""
  for cond in conditions {
    match canonical_signal(cond) {
      None => {
        err += "trap: invalid signal: " + cond + "\n"
        status = 2
      }
      Some(sig) => {
        if sig == "KILL" || sig == "STOP" {
          err += "trap: " + sig + " cannot be trapped\n"
          status = 1
        } else if action == "-" {
          ignore(shell.traps.remove(sig))
        } else {
          shell.traps.set(sig, action)
        }
      }
    }
  }
  if status != 0 {
    return CmdResult::{ status, stdout: Bytes::from_array([]), stderr: @utf8.encode(err) }
  }
  empty_ok()
}

fn print_traps(shell : Shell) -> CmdResult {
  let out = StringBuilder::StringBuilder()
  for entry in signal_table() {
    let name = entry.0
    match shell.traps.get(name) {
      Some(action) => {
        out.write_string("trap -- '")
        out.write_string(action)
        out.write_string("' ")
        out.write_string(name)
        out.write_char('\n')
      }
      None => ()
    }
  }
  ok(out.to_string())
}

fn builtin_wait(shell : Shell, args : Array[String]) -> CmdResult {
  let out_parts : Array[Bytes] = []
  let err_parts : Array[Bytes] = []
  let mut status = 0
  if args.length() == 0 {
    let count = shell.jobs.length()
    let mut i = 0
    while i < count {
      let res = shell.run_job_at(i)
      out_parts.push(res.stdout)
      err_parts.push(res.stderr)
      i += 1
    }
    shell.jobs = []
    return CmdResult::{ status: 0, stdout: bytes_concat(out_parts), stderr: bytes_concat(err_parts) }
  }
  for arg in args {
    match shell.find_job_index(arg) {
      Some(index) => {
        let res = shell.run_job_at(index)
        out_parts.push(res.stdout)
        err_parts.push(res.stderr)
        status = res.status
        shell.remove_job_at(index)
      }
      None => {
        err_parts.push(@utf8.encode("wait: pid " + arg + " is not a child of this shell\n"))
        status = 127
      }
    }
  }
  CmdResult::{ status, stdout: bytes_concat(out_parts), stderr: bytes_concat(err_parts) }
}

fn builtin_jobs(shell : Shell, args : Array[String]) -> CmdResult {
  let mut pid_only = false
  let mut long = false
  for arg in args {
    if arg == "-p" {
      pid_only = true
    } else if arg == "-l" {
      long = true
    }
  }
  let out = StringBuilder::StringBuilder()
  for job in shell.jobs {
    if pid_only {
      out.write_string(job.pid.to_string())
      out.write_char('\n')
    } else {
      out.write_string("[")
      out.write_string(job.job_id.to_string())
      out.write_string("] ")
      if long {
        out.write_string(job.pid.to_string())
        out.write_string(" ")
      }
      out.write_string(if job.state == "Running" { "Running" } else { "Done" })
      out.write_string("\t")
      out.write_string(job.command_text)
      out.write_char('\n')
    }
  }
  ok(out.to_string())
}

fn builtin_kill(shell : Shell, args : Array[String]) -> CmdResult {
  if args.length() == 0 {
    return error_result(2, "kill: usage: kill [-s signal | -signal] pid ...")
  }
  if args[0] == "-l" {
    if args.length() > 1 {
      let num = @string.parse_int(args[1]) catch { _ => -1 }
      match signal_name(num) {
        Some(name) => return ok(name + "\n")
        None => return error_result(1, "kill: unknown signal: " + args[1])
      }
    }
    let names = signal_table().filter(fn(entry) { entry.1 != 0 }).map(fn(entry) { entry.0 })
    return ok(names.join(" ") + "\n")
  }
  let mut sig = "TERM"
  let mut index = 0
  if args[0] == "-s" || args[0] == "-n" {
    if args.length() < 2 {
      return error_result(2, "kill: -s requires a signal")
    }
    let raw = args[1]
    if raw == "0" {
      sig = "0"
    } else {
      match canonical_signal(raw) {
        Some(s) => sig = s
        None => return error_result(2, "kill: invalid signal: " + raw)
      }
    }
    index = 2
  } else if args[0].has_prefix("-") && args[0].length() > 1 && args[0] != "--" {
    let raw = args[0][1:].to_owned()
    if raw == "0" {
      sig = "0"
    } else {
      match canonical_signal(raw) {
        Some(s) => sig = s
        None => return error_result(2, "kill: invalid signal: " + raw)
      }
    }
    index = 1
  } else if args[0] == "--" {
    index = 1
  }
  if index >= args.length() {
    return error_result(2, "kill: no pid specified")
  }
  let num = if sig == "0" { 0 } else { signal_number(sig).unwrap_or(15) }
  let mut status = 0
  let mut err = ""
  for target in args[index:] {
    if target == "1" {
      if sig != "0" {
        shell.pending_signals.push(sig)
      }
      continue
    }
    match shell.find_job_index(target) {
      Some(job_index) => {
        if sig != "0" {
          let job = shell.jobs[job_index]
          if job.state == "Running" {
            let ignored = match job.ignored_traps.get(sig) {
              Some(value) => value == ""
              None => false
            }
            if !ignored {
              // In the deterministic job model a signal terminates a pending
              // job with the POSIX 128+signal status; KILL always does.
              shell.jobs[job_index] = job_with_status(job, "Done", 128 + num)
            }
          } else {
            err += "kill: " + target + ": no such process\n"
            status = 1
          }
        }
      }
      None => {
        err += "kill: " + target + ": no such process\n"
        status = 1
      }
    }
  }
  if err != "" {
    return CmdResult::{ status, stdout: Bytes::from_array([]), stderr: @utf8.encode(err) }
  }
  CmdResult::{ status, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
}

fn run_builtin(shell : Shell, name : String, args : Array[String], stdin : Bytes) -> CmdResult? {
  match name {
    ":" | "true" => Some(empty_ok())
    "false" => Some(status_result(1))
    "echo" => Some(builtin_echo(args))
    "printf" => Some(builtin_printf(args))
    "cat" => Some(builtin_cat(shell, args))
    "ls" => Some(builtin_ls(shell, args))
    "mkdir" => Some(builtin_mkdir(shell, args))
    "rmdir" => Some(builtin_rmdir(shell, args))
    "rm" => Some(builtin_rm(shell, args))
    "touch" => Some(builtin_touch(shell, args))
    "pwd" => Some(ok(shell.cwd + "\n"))
    "cd" => {
      let target = if args.length() > 0 { args[0] } else { shell.vars.get("HOME").unwrap_or("/") }
      let path = shell.resolve_path(target)
      if shell.fs.is_dir(path) { shell.cwd = path; Some(empty_ok()) } else { Some(error_result(1, "cd: no such directory")) }
    }
    "export" => {
      if args.length() == 0 { Some(print_vars(shell)) } else {
        for arg in args {
          match arg.split_once("=") {
            Some((key, value)) => shell.set_var(key.to_owned(), value.to_owned())
            None => ()
          }
        }
        Some(empty_ok())
      }
    }
    "unset" => { for arg in args { shell.vars.remove(arg) }; Some(empty_ok()) }
    "readonly" => {
      if args.length() == 0 {
        let mut text = ""
        for key in shell.readonly_vars.keys() { text += "readonly " + key + "\n" }
        Some(ok(text))
      } else {
        for arg in args {
          match arg.split_once("=") {
            Some((key, value)) => { shell.set_var(key.to_owned(), value.to_owned()); shell.readonly_vars.set(key.to_owned(), true) }
            None => shell.readonly_vars.set(arg, true)
          }
        }
        Some(empty_ok())
      }
    }
    "set" => {
      if args.length() == 0 { Some(print_vars(shell)) } else {
        shell.positional = if args[0] == "--" { args[1:].to_owned() } else { args }
        Some(empty_ok())
      }
    }
    "shift" => {
      let count = if args.length() > 0 { (@string.parse_int(args[0]) catch { _ => 1 }).max(0) } else { 1 }
      if count <= shell.positional.length() { shell.positional = shell.positional[count:].to_owned() }
      Some(empty_ok())
    }
    "read" => {
      match shell.read_input_line() {
        None => Some(status_result(1))
        Some(line) => {
          if args.length() == 0 { Some(empty_ok()) } else {
            let fields = line.split(" ").map(fn(field) { field.to_owned() }).filter(fn(field) { field != "" }).to_array()
            for i in 0..<args.length() { shell.set_var(args[i], if i < fields.length() { fields[i] } else { "" }) }
            Some(empty_ok())
          }
        }
      }
    }
    "eval" => Some(shell.run_script_nested(args.join(" ")).to_cmd_result())
    "source" | "." => {
      if args.length() == 0 { Some(error_result(2, "source: missing file")) } else {
        let data = shell.fs.read(shell.resolve_path(args[0])) catch { _ => return Some(error_result(1, "source: cannot read file")) }
        Some(shell.run_script_nested(bytes_text(data)).to_cmd_result())
      }
    }
    "exit" => {
      shell.exit_requested = true
      let status = if args.length() > 0 { @string.parse_int(args[0]) catch { _ => 0 } } else { shell.last_status }
      shell.last_status = status
      Some(status_result(status))
    }
    "return" => {
      if shell.function_depth == 0 { Some(error_result(2, "return: can only return from a function")) } else {
        shell.return_requested = true
        let status = if args.length() > 0 { @string.parse_int(args[0]) catch { _ => 0 } } else { shell.last_status }
        shell.last_status = status
        Some(status_result(status))
      }
    }
    "break" => { if shell.loop_depth > 0 { shell.break_requested = true; Some(empty_ok()) } else { Some(error_result(1, "break: only meaningful in a loop")) } }
    "continue" => { if shell.loop_depth > 0 { shell.continue_requested = true; Some(empty_ok()) } else { Some(error_result(1, "continue: only meaningful in a loop")) } }
    "test" => Some(builtin_test(shell, args))
    "[" => {
      if args.length() == 0 || args[args.length() - 1] != "]" { Some(error_result(2, "[: missing ]")) } else {
        let trimmed = args
        let _ = trimmed.pop()
        Some(builtin_test(shell, trimmed))
      }
    }
    "type" => {
      if args.length() == 0 { Some(empty_ok()) } else {
        let mut result = empty_ok()
        for target in args { result = merge_results(result, command_info(shell, target)) }
        Some(result)
      }
    }
    "command" => {
      if args.length() == 0 { Some(empty_ok()) } else if args[0] == "-v" || args[0] == "-V" {
        if args.length() < 2 { Some(error_result(2, "command: missing name")) } else { Some(command_info(shell, args[1])) }
      } else { Some(shell.execute_words(args, stdin, "")) }
    }
    "builtin" => {
      if args.length() == 0 { Some(error_result(2, "builtin: missing name")) } else if registry().contains(args[0]) { Some(shell.execute_words(args, stdin, "")) } else { Some(error_result(1, "builtin: not a shell builtin: " + args[0])) }
    }
    "alias" => {
      if args.length() == 0 {
        let mut text = ""
        for entry in shell.aliases { text += "alias " + entry.0 + "='" + entry.1 + "'\n" }
        Some(ok(text))
      } else {
        for arg in args { match arg.split_once("=") { Some((key, value)) => shell.aliases.set(key.to_owned(), value.to_owned()); None => () } }
        Some(empty_ok())
      }
    }
    "unalias" => { for arg in args { shell.aliases.remove(arg) }; Some(empty_ok()) }
    "umask" => { if args.length() > 0 { shell.umask = args[0] }; Some(ok(shell.umask + "\n")) }
    "times" => Some(error_result(1, "times: timing is unavailable in the portable core"))
    "trap" => Some(builtin_trap(shell, args))
    "wait" => Some(builtin_wait(shell, args))
    "jobs" => Some(builtin_jobs(shell, args))
    "ulimit" => Some(error_result(1, "ulimit: resource limits are unavailable in the portable core"))
    "hash" => Some(empty_ok())
    "kill" => Some(builtin_kill(shell, args))
    "local" => {
      if shell.function_depth == 0 { Some(error_result(1, "local: can only be used in a function")) } else {
        if args.length() >= 2 { shell.set_var(args[0], args[1]) }
        Some(empty_ok())
      }
    }
    "getopts" => Some(builtin_getopts(shell, args))
    "exec" => {
      if args.length() == 0 { Some(empty_ok()) } else if !shell.config.allow_external { Some(error_result(126, "exec: external commands are disabled")) } else {
        let remaining = (shell.config.max_output_bytes - shell.output_bytes).max(0)
        let (status, stdout, stderr) = (shell.config.external_runner)(args[0], args[1:].to_owned(), stdin, remaining)
        Some(CmdResult::{ status, stdout, stderr })
      }
    }
    _ => None
  }
}

pub fn registry() -> @hashmap.HashMap[String, BuiltinSpec] {
  let names = [
    ":", "true", "false", "echo", "printf", "cat", "ls", "mkdir", "rmdir", "rm", "touch",
    "pwd", "cd", "export", "unset", "readonly", "set", "shift", "read", "eval", "source", ".",
    "exit", "return", "break", "continue", "test", "[", "type", "command", "builtin", "alias",
    "unalias", "umask", "times", "trap", "wait", "jobs", "ulimit", "hash", "kill", "local",
    "getopts", "exec",
  ]
  let result : @hashmap.HashMap[String, BuiltinSpec] = @hashmap.HashMap([])
  for name in names {
    let spec = BuiltinSpec::{
      name,
      run: fn(shell : Shell, args : Array[String], stdin : Bytes) -> CmdResult? {
        run_builtin(shell, name, args, stdin)
      },
    }
    result.set(name, spec)
  }
  result
}

pub fn builtin_names() -> Array[String] {
  registry().keys().to_array()
}

fn ExecResult::to_cmd_result(result : ExecResult) -> CmdResult {
  CmdResult::{ status: result.status, stdout: result.stdout, stderr: result.stderr }
}

pub extend BuiltinSpec with @debug.Debug::{to_repr}
