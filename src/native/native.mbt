extern "C" fn is_windows_ffi() -> Int = "moonshell_is_windows"
extern "C" fn pid_ffi() -> Int = "moonshell_pid"
extern "C" fn next_id_ffi() -> Int = "moonshell_next_id"
#borrow(command, input_path, output_path, error_path)
extern "C" fn run_process_ffi(
  command : Bytes,
  command_length : Int,
  input_path : Bytes,
  input_length : Int,
  output_path : Bytes,
  output_length : Int,
  error_path : Bytes,
  error_length : Int,
  max_output_bytes : Int,
) -> Int = "moonshell_run_process"
#borrow(data)
extern "C" fn write_stdout_ffi(data : Bytes, length : Int) -> Int = "moonshell_write_stdout"
#borrow(data)
extern "C" fn write_stderr_ffi(data : Bytes, length : Int) -> Int = "moonshell_write_stderr"
extern "C" fn exit_ffi(code : Int) -> Unit = "moonshell_exit"

fn write_backslashes(out : StringBuilder, count : Int) -> Unit {
  for _ in 0..<count { out.write_char('\\') }
}

fn quote_posix(text : String) -> String {
  let out = StringBuilder::StringBuilder()
  out.write_char('\'')
  for c in text.to_array() {
    if c.to_int() == 39 {
      out.write_char('\'')
      out.write_char('\\')
      out.write_char('\'')
      out.write_char('\'')
    } else {
      out.write_char(c)
    }
  }
  out.write_char('\'')
  out.to_string()
}

fn quote_windows(text : String) -> String {
  let mut needs_quotes = false
  for c in text.to_array() {
    let value = c.to_int()
    if value <= 32 || c == '"' || c == '&' || c == '|' || c == '<' || c == '>' || c == '^' || c == '%' || c == '!' { needs_quotes = true; break }
  }
  if !needs_quotes { return text }
  let out = StringBuilder::StringBuilder()
  out.write_char('"')
  let mut slashes = 0
  for c in text.to_array() {
    if c.to_int() == 92 {
      slashes += 1
    } else if c.to_int() == 34 {
      write_backslashes(out, slashes * 2 + 1)
      out.write_char('"')
      slashes = 0
    } else {
      write_backslashes(out, slashes)
      out.write_char(c)
      slashes = 0
    }
  }
  write_backslashes(out, slashes * 2)
  out.write_char('"')
  out.to_string()
}

fn quote(text : String) -> String {
  if is_windows_ffi() != 0 { quote_windows(text) } else { quote_posix(text) }
}

fn temp_directory() -> String {
  match @env.get_env_var("TEMP") {
    Some(path) => path
    None => match @env.get_env_var("TMPDIR") {
      Some(path) => path
      None => "/tmp"
    }
  }
}

fn read_prefix(path : String, limit : Int) -> Bytes {
  let data = @fs.read_file_to_bytes(path) catch { _ => Bytes::from_array([]) }
  if data.length() <= limit { data } else { data.get_view(start=0, end=limit).unwrap().to_owned() }
}

/// 执行单个外部命令。C 层同时监控输出字节与 3 秒超时，超限立即终止子进程。
pub fn native_runner(name : String, args : Array[String], stdin : Bytes, max_bytes : Int) -> (Int, Bytes, Bytes) {
  let id = next_id_ffi()
  let base = temp_directory() + "/moonshell-" + pid_ffi().to_string() + "-" + id.to_string()
  let input_path = base + ".in"
  let output_path = base + ".out"
  let error_path = base + ".err"
  let _ = @fs.write_bytes_to_file(input_path, stdin) catch { _ => () }
  let mut command = quote(name)
  for arg in args { command += " " + quote(arg) }
  let command_bytes = @utf8.encode(command)
  let input_bytes = @utf8.encode(input_path)
  let output_bytes = @utf8.encode(output_path)
  let error_bytes = @utf8.encode(error_path)
  let limit = max_bytes.max(0)
  let mut status = run_process_ffi(
    command_bytes, command_bytes.length(),
    input_bytes, input_bytes.length(),
    output_bytes, output_bytes.length(),
    error_bytes, error_bytes.length(),
    limit,
  )
  let stdout = read_prefix(output_path, limit)
  let stderr = read_prefix(error_path, (limit - stdout.length()).max(0))
  if status != 124 && stdout.length() + stderr.length() > limit { status = 124 }
  let stderr = if status == 124 {
    let message = @utf8.encode("external command exceeded output/time budget\n")
    let combined : Array[Byte] = []
    for byte in stderr.iter() { combined.push(byte) }
    for byte in message.iter() { combined.push(byte) }
    Bytes::from_array(combined[:])
  } else {
    stderr
  }
  let _ = @fs.remove_file(input_path) catch { _ => () }
  let _ = @fs.remove_file(output_path) catch { _ => () }
  let _ = @fs.remove_file(error_path) catch { _ => () }
  (status, stdout, stderr)
}

pub fn native_config(allow_external : Bool) -> @exec.ShellConfig {
  { virtual_fs: true, allow_external, max_commands: 10_000, max_output_bytes: 1_048_576, external_runner: native_runner }
}

pub fn write_stdout(data : Bytes) -> Unit {
  let _ = write_stdout_ffi(data, data.length())
}

pub fn write_stderr(data : Bytes) -> Unit {
  let _ = write_stderr_ffi(data, data.length())
}

pub fn exit_process(code : Int) -> Unit {
  exit_ffi(code)
}
