pub(all) struct ShellConfig {
  virtual_fs : Bool
  allow_external : Bool
  max_commands : Int
  max_output_bytes : Int
  external_runner : (String, Array[String], Bytes, Int) -> (Int, Bytes, Bytes)
} derive(Debug)

pub(all) struct BudgetSnapshot {
  commands_run : Int
  max_commands : Int
  output_bytes : Int
  max_output_bytes : Int
  function_depth : Int
  max_function_depth : Int
  parse_depth : Int
  max_parse_depth : Int
} derive(Eq, Debug)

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
} derive(Eq, Debug)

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
} derive(Eq, Debug)

pub(all) struct CmdResult {
  status : Int
  stdout : Bytes
  stderr : Bytes
} derive(Eq, Debug)

pub type CommandList = Array[@parser.Command]

/// A background job. The portable core is single-threaded, so a job carries the
/// shell state snapshot taken when `&` ran; it executes cooperatively when
/// `wait` asks for it (or when the top-level script finishes), and `kill` can
/// terminate it before that.
pub(all) struct Job {
  pid : Int
  job_id : Int
  command : @parser.Command
  command_text : String
  stdin : Bytes
  node_path : String
  state : String
  status : Int
  vars : @hashmap.HashMap[String, String]
  funcs : @hashmap.HashMap[String, CommandList]
  func_paths : @hashmap.HashMap[String, String]
  aliases : @hashmap.HashMap[String, String]
  readonly_vars : @hashmap.HashMap[String, Bool]
  cwd : String
  positional : Array[String]
  umask : String
  trace_stage : String
  trace_stdout_visible : Bool
  trace_stderr_visible : Bool
  last_status : Int
  ignored_traps : @hashmap.HashMap[String, String]
} derive(Debug)

pub(all) struct Shell {
  config : ShellConfig
  mut vars : @hashmap.HashMap[String, String]
  mut funcs : @hashmap.HashMap[String, CommandList]
  mut func_paths : @hashmap.HashMap[String, String]
  mut aliases : @hashmap.HashMap[String, String]
  mut readonly_vars : @hashmap.HashMap[String, Bool]
  mut last_status : Int
  mut commands_run : Int
  mut output_bytes : Int
  mut output_exceeded : Bool
  mut trace : Array[TraceEvent]
  mut fs : @vfs.MemoryFS
  mut cwd : String
  mut positional : Array[String]
  mut loop_depth : Int
  mut break_requested : Bool
  mut continue_requested : Bool
  mut exit_requested : Bool
  mut return_requested : Bool
  mut umask : String
  mut input_data : Bytes
  mut input_pos : Int
  mut function_depth : Int
  mut parse_depth : Int
  mut termination_reason : String
  mut trace_stage : String
  mut trace_stdout_visible : Bool
  mut trace_stderr_visible : Bool
  mut base_fs_revision : Int
  mut traps : @hashmap.HashMap[String, String]
  mut jobs : Array[Job]
  mut last_bg_pid : Int
  mut next_pid : Int
  mut next_job_id : Int
  mut pending_signals : Array[String]
  mut in_trap : Bool
  mut exit_trap_started : Bool
} derive(Debug)

pub fn no_external(_name : String, _args : Array[String], _stdin : Bytes, _max_bytes : Int) -> (Int, Bytes, Bytes) {
  (127, Bytes::from_array([]), @utf8.encode("external commands are disabled"))
}

pub fn Shell::new(config : ShellConfig) -> Shell {
  let vars : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  vars.set("PATH", "/usr/bin:/bin")
  vars.set("HOME", "/")
  vars.set("IFS", " \t\n")
  let fs = @vfs.MemoryFS::new()
  let _ = fs.mkdir("/tmp") catch { _ => () }
  {
    config,
    vars,
    funcs: @hashmap.HashMap([]),
    func_paths: @hashmap.HashMap([]),
    aliases: @hashmap.HashMap([]),
    readonly_vars: @hashmap.HashMap([]),
    last_status: 0,
    commands_run: 0,
    output_bytes: 0,
    output_exceeded: false,
    trace: [],
    fs,
    cwd: "/",
    positional: [],
    loop_depth: 0,
    break_requested: false,
    continue_requested: false,
    exit_requested: false,
    return_requested: false,
    umask: "022",
    input_data: Bytes::from_array([]),
    input_pos: 0,
    function_depth: 0,
    parse_depth: 0,
    termination_reason: "",
    trace_stage: "main",
    trace_stdout_visible: true,
    trace_stderr_visible: true,
    base_fs_revision: fs.revision(),
    traps: @hashmap.HashMap([]),
    jobs: [],
    last_bg_pid: 0,
    next_pid: 2,
    next_job_id: 1,
    pending_signals: [],
    in_trap: false,
    exit_trap_started: false,
  }
}

pub fn Shell::default() -> Shell {
  Shell::new({ virtual_fs: true, allow_external: false, max_commands: 10_000, max_output_bytes: 1_048_576, external_runner: no_external })
}

fn Shell::fork(self : Shell) -> Shell {
  let child = Shell::new(self.config)
  child.vars = self.vars.copy()
  child.funcs = self.funcs.copy()
  child.func_paths = self.func_paths.copy()
  child.aliases = self.aliases.copy()
  child.readonly_vars = self.readonly_vars.copy()
  child.fs = self.fs
  child.cwd = self.cwd
  child.positional = self.positional
  child.last_status = self.last_status
  child.commands_run = self.commands_run
  child.output_bytes = self.output_bytes
  child.output_exceeded = self.output_exceeded
  child.trace = self.trace
  child.umask = self.umask
  child.function_depth = self.function_depth
  child.parse_depth = self.parse_depth
  child.termination_reason = self.termination_reason
  child.trace_stage = self.trace_stage
  child.trace_stdout_visible = self.trace_stdout_visible
  child.trace_stderr_visible = self.trace_stderr_visible
  child.base_fs_revision = self.base_fs_revision
  // POSIX: a subshell resets caught traps to their default actions and keeps
  // only ignored dispositions; job control state and pending signals belong to
  // the shell that created them.
  let kept_traps : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  self.traps.each(fn(key, value) { if value == "" { kept_traps.set(key, value) } })
  child.traps = kept_traps
  child.jobs = []
  child.pending_signals = []
  child.last_bg_pid = 0
  child.in_trap = false
  child.exit_trap_started = false
  child
}

fn Shell::absorb(self : Shell, child : Shell) -> Unit {
  self.commands_run = child.commands_run
  self.output_bytes = child.output_bytes
  self.last_status = child.last_status
  if child.output_exceeded { self.output_exceeded = true }
  if child.termination_reason != "" { self.termination_reason = child.termination_reason }
}

fn bytes_concat(parts : Array[Bytes]) -> Bytes {
  let out = @buffer.Buffer::Buffer()
  for part in parts { out.write_bytes(part) }
  out.to_bytes()
}

fn bytes_text(data : Bytes) -> String {
  @utf8.decode_lossy(data)
}

fn merge_results(previous : CmdResult, next : CmdResult) -> CmdResult {
  CmdResult::{
    status: next.status,
    stdout: bytes_concat([previous.stdout, next.stdout]),
    stderr: bytes_concat([previous.stderr, next.stderr]),
  }
}

fn Shell::set_input(self : Shell, data : Bytes) -> Unit {
  self.input_data = data
  self.input_pos = 0
}

fn Shell::read_input_line(self : Shell) -> String? {
  if self.input_pos >= self.input_data.length() { return None }
  let start = self.input_pos
  while self.input_pos < self.input_data.length() {
    let byte = self.input_data[self.input_pos]
    self.input_pos += 1
    if byte.to_int() == 10 { return Some(@utf8.decode_lossy(self.input_data.get_view(start=start, end=self.input_pos - 1).unwrap())) }
  }
  Some(@utf8.decode_lossy(self.input_data.get_view(start=start, end=self.input_pos).unwrap()))
}

fn Shell::read_input_all(self : Shell) -> Bytes {
  let data = self.input_data.get_view(start=self.input_pos, end=self.input_data.length()).unwrap().to_owned()
  self.input_pos = self.input_data.length()
  data
}

fn trim_trailing_newlines(text : String) -> String {
  let chars = text.to_array()
  let mut end = chars.length()
  while end > 0 && chars[end - 1] == '\n' { end -= 1 }
  chars_to_string(chars[0:end])
}

fn chars_to_string(chars : ArrayView[Char]) -> String {
  let out = StringBuilder::StringBuilder()
  out.write_iter(chars.iter())
  out.to_string()
}

fn Shell::positional_var(self : Shell, name : String) -> String? {
  let chars = name.to_array()
  if chars.length() == 0 { return None }
  for c in chars { if c < '0' || c > '9' { return None } }
  let index = @string.parse_int(name) catch { _ => 0 }
  if index >= 1 && index <= self.positional.length() { Some(self.positional[index - 1]) } else { None }
}

fn Shell::get_var(self : Shell, name : String) -> String {
  match name {
    "?" => self.last_status.to_string()
    "#" => self.positional.length().to_string()
    "0" => "moonshell"
    "$" => "1"
    "!" => if self.last_bg_pid == 0 { "" } else { self.last_bg_pid.to_string() }
    "@" | "*" => self.positional.join(" ")
    _ => match self.positional_var(name) {
      Some(value) => value
      None => match self.vars.get(name) { Some(value) => value; None => "" }
    }
  }
}

fn Shell::set_var(self : Shell, name : String, value : String) -> Unit {
  if self.readonly_vars.contains(name) { return }
  self.vars.set(name, value)
}

fn split_parameter_operator(expression : String) -> (String, String, String)? {
  let chars = expression.to_array()
  let mut index = 0
  while index < chars.length() {
    let current = chars[index]
    if current == ':' && index + 1 < chars.length() {
      let operator = chars[index + 1]
      if operator == '-' || operator == '+' || operator == '=' {
        return Some((
          chars_to_string(chars[0:index]),
          ":" + operator.to_string(),
          chars_to_string(chars[index + 2:]),
        ))
      }
    }
    if current == '-' || current == '+' {
      return Some((
        chars_to_string(chars[0:index]),
        current.to_string(),
        chars_to_string(chars[index + 1:]),
      ))
    }
    index += 1
  }
  None
}

fn Shell::parameter(self : Shell, expression : String) -> String {
  if expression == "#" { return self.get_var("#") }
  if expression.has_prefix("#") {
    return self.get_var(expression[1:].to_owned()).length().to_string()
  }
  match split_parameter_operator(expression) {
    Some((name, operator, word)) => match operator {
      ":-" | "-" => {
        let value = self.get_var(name)
        if value == "" { self.expand_parameter_text(word) } else { value }
      }
      ":+" | "+" => {
        let value = self.get_var(name)
        if value == "" { "" } else { self.expand_parameter_text(word) }
      }
      ":=" => {
        let mut value = self.get_var(name)
        if value == "" { value = self.expand_parameter_text(word); self.set_var(name, value) }
        value
      }
      _ => self.get_var(expression)
    }
    None => self.get_var(expression)
  }
}

fn Shell::expand_parameter_text(self : Shell, text : String) -> String {
  let chars = text.to_array()
  let out = StringBuilder::StringBuilder()
  let mut pos = 0
  while pos < chars.length() {
    if chars[pos].to_int() == 92 && pos + 1 < chars.length() {
      out.write_char(chars[pos + 1])
      pos += 2
      continue
    }
    if chars[pos] != '$' || pos + 1 >= chars.length() {
      out.write_char(chars[pos])
      pos += 1
      continue
    }
    if chars[pos + 1] == '{' {
      let start = pos + 2
      let mut end = start
      while end < chars.length() && chars[end] != '}' { end += 1 }
      if end >= chars.length() { out.write_char('$'); pos += 1; continue }
      out.write_string(self.parameter(chars_to_string(chars[start:end])))
      pos = end + 1
    } else {
      let start = pos + 1
      let mut end = start
      while end < chars.length() {
        let value = chars[end].to_int()
        if (value >= 48 && value <= 57) || (value >= 65 && value <= 90) || (value >= 97 && value <= 122) || chars[end] == '_' || chars[end] == '?' || chars[end] == '#' || chars[end] == '@' || chars[end] == '*' { end += 1 } else { break }
      }
      if end == start { out.write_char('$'); pos += 1 } else { out.write_string(self.get_var(chars_to_string(chars[start:end]))); pos = end }
    }
  }
  out.to_string()
}

fn Shell::command_substitution(self : Shell, script : String) -> String {
  let commands = @parser.parse_program(script) catch { _ => return "" }
  let child = self.fork()
  child.set_input(Bytes::from_array([]))
  child.trace_stage = self.trace_stage + "/substitution"
  child.trace_stdout_visible = false
  child.trace_stderr_visible = false
  let result = child.exec_list(commands, Bytes::from_array([]), "substitution")
  self.absorb(child)
  trim_trailing_newlines(bytes_text(result.stdout))
}

priv struct ArithmeticParser {
  chars : Array[Char]
  mut pos : Int
}

fn ArithmeticParser::expression(self : ArithmeticParser) -> Int {
  let mut value = self.term()
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c == '+' { self.pos += 1; value += self.term() }
    else if c == '-' { self.pos += 1; value -= self.term() }
    else { break }
  }
  value
}

fn ArithmeticParser::term(self : ArithmeticParser) -> Int {
  let mut value = self.factor()
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c == '*' { self.pos += 1; value *= self.factor() }
    else if c == '/' {
      self.pos += 1
      let divisor = self.factor()
      if divisor != 0 { value = value / divisor }
    } else if c == '%' {
      self.pos += 1
      let divisor = self.factor()
      if divisor != 0 { value = value % divisor }
    } else { break }
  }
  value
}

fn ArithmeticParser::factor(self : ArithmeticParser) -> Int {
  if self.pos < self.chars.length() && self.chars[self.pos] == '(' {
    self.pos += 1
    let value = self.expression()
    if self.pos < self.chars.length() && self.chars[self.pos] == ')' { self.pos += 1 }
    value
  } else {
    let mut negate = false
    while self.pos < self.chars.length() && self.chars[self.pos] == '-' {
      negate = !negate
      self.pos += 1
    }
    let start = self.pos
    while self.pos < self.chars.length() && self.chars[self.pos] >= '0' && self.chars[self.pos] <= '9' { self.pos += 1 }
    let value = if start == self.pos { 0 } else { @string.parse_int(chars_to_string(self.chars[start:self.pos])) catch { _ => 0 } }
    if negate { -value } else { value }
  }
}

fn arithmetic(text : String) -> Int {
  let parser = ArithmeticParser::{ chars: text.replace_all(old=" ", new="").to_array(), pos: 0 }
  parser.expression()
}

fn Shell::arithmetic(self : Shell, text : String) -> Int {
  let chars = text.to_array()
  let out = StringBuilder::StringBuilder()
  let mut pos = 0
  while pos < chars.length() {
    let c = chars[pos]
    let value = c.to_int()
    if (value >= 65 && value <= 90) || (value >= 97 && value <= 122) || c == '_' {
      let start = pos
      pos += 1
      while pos < chars.length() {
        let next = chars[pos].to_int()
        if (next >= 48 && next <= 57) || (next >= 65 && next <= 90) || (next >= 97 && next <= 122) || chars[pos] == '_' { pos += 1 } else { break }
      }
      let raw = self.get_var(chars_to_string(chars[start:pos]))
      out.write_string((@string.parse_int(raw) catch { _ => 0 }).to_string())
    } else {
      if c != '$' { out.write_char(c) }
      pos += 1
    }
  }
  arithmetic(out.to_string())
}

fn Shell::expand_part(self : Shell, part : @parser.WordPart, _quoted : Bool) -> String {
  match part {
    @parser.WordPart::Literal(value) | @parser.WordPart::SingleQuoted(value) => value
    @parser.WordPart::DoubleQuoted(parts) => {
      let out = StringBuilder::StringBuilder()
      for inner in parts {
        out.write_string(self.expand_part(inner, true))
        if self.output_exceeded { return "" }
      }
      out.to_string()
    }
    @parser.WordPart::Variable(name) => self.parameter(name)
    @parser.WordPart::CommandSubstitution(script) => self.command_substitution(script)
    @parser.WordPart::Arithmetic(body) => self.arithmetic(body).to_string()
  }
}

priv struct ExpandedField {
  text : String
  pattern : String
  glob_active : Bool
}

fn is_ifs(c : Char) -> Bool {
  c.to_int() == 32 || c.to_int() == 9 || c.to_int() == 10
}

fn append_segment(text_out : StringBuilder, pattern_out : StringBuilder, text : String, quoted : Bool) -> Bool {
  let mut glob_active = false
  for c in text.to_array() {
    text_out.write_char(c)
    if c.to_int() == 92 || (quoted && (c == '*' || c == '?')) { pattern_out.write_char((92 : Int).to_char().unwrap()) }
    pattern_out.write_char(c)
    if !quoted && (c == '*' || c == '?') { glob_active = true }
  }
  glob_active
}

fn Shell::expand_concat(self : Shell, word : @parser.Word) -> String {
  let out = StringBuilder::StringBuilder()
  for part in word.parts {
    let quoted = match part {
      @parser.WordPart::DoubleQuoted(_) | @parser.WordPart::SingleQuoted(_) => true
      _ => false
    }
    out.write_string(self.expand_part(part, quoted))
    if self.output_exceeded { return "" }
  }
  out.to_string()
}

fn Shell::expand_word(self : Shell, word : @parser.Word) -> Array[String] {
  let fields : Array[ExpandedField] = []
  let text_out = StringBuilder::StringBuilder()
  let pattern_out = StringBuilder::StringBuilder()
  let mut glob_active = false
  let mut started = false
  for part in word.parts {
    let quoted = match part {
      @parser.WordPart::DoubleQuoted(_) | @parser.WordPart::SingleQuoted(_) => true
      _ => false
    }
    let value = self.expand_part(part, quoted)
    if self.output_exceeded { return [] }
    if quoted {
      started = true
      glob_active = append_segment(text_out, pattern_out, value, true) || glob_active
    } else {
      let chars = value.to_array()
      let mut start = 0
      let mut index = 0
      while index <= chars.length() {
        if index == chars.length() || is_ifs(chars[index]) {
          let piece = chars_to_string(chars[start:index])
          if piece != "" {
            started = true
            glob_active = append_segment(text_out, pattern_out, piece, false) || glob_active
          }
          if index < chars.length() && started {
            fields.push(ExpandedField::{ text: text_out.to_string(), pattern: pattern_out.to_string(), glob_active })
            text_out.reset()
            pattern_out.reset()
            glob_active = false
            started = false
          }
          start = index + 1
        }
        index += 1
      }
    }
  }
  if started { fields.push(ExpandedField::{ text: text_out.to_string(), pattern: pattern_out.to_string(), glob_active }) }
  let result : Array[String] = []
  for field in fields {
    if field.glob_active {
      for matched in self.glob_pattern(field.pattern, field.text) { result.push(matched) }
    } else {
      result.push(field.text)
    }
  }
  result
}

fn wildcard_match(pattern : String, text : String) -> Bool {
  let p = pattern.to_array()
  let t = text.to_array()
  let mut pi = 0
  let mut ti = 0
  let mut star = -1
  let mut retry = 0
  while ti < t.length() {
    if pi < p.length() && p[pi].to_int() == 92 && pi + 1 < p.length() {
      if p[pi + 1] == t[ti] { pi += 2; ti += 1 } else if star >= 0 { pi = star + 1; retry += 1; ti = retry } else { return false }
    } else if pi < p.length() && (p[pi] == '?' || p[pi] == t[ti]) {
      pi += 1
      ti += 1
    } else if pi < p.length() && p[pi] == '*' {
      star = pi
      retry = ti
      pi += 1
    } else if star >= 0 {
      pi = star + 1
      retry += 1
      ti = retry
    } else {
      return false
    }
  }
  while pi < p.length() {
    if p[pi] == '*' { pi += 1 }
    else if p[pi].to_int() == 92 && pi + 1 < p.length() { pi += 2 }
    else { return false }
  }
  true
}

fn Shell::glob_pattern(self : Shell, pattern : String, fallback : String) -> Array[String] {
  let directory = if pattern.contains("/") { parent_path(pattern) } else { self.cwd }
  let basename = if pattern.contains("/") { base_name(pattern) } else { pattern }
  let names = self.fs.list(directory) catch { _ => return [fallback] }
  let matches = names.filter(fn(name) { wildcard_match(basename, name) }).map(fn(name) {
    if directory == "/" { "/" + name } else { directory + "/" + name }
  })
  if matches.length() == 0 { [fallback] } else { matches }
}

fn parent_path(path : String) -> String {
  let chars = path.to_array()
  let mut index = 0
  for i in 0..<chars.length() { if chars[i] == '/' { index = i } }
  if index > 0 { path[0:index].to_owned() } else { "/" }
}

fn base_name(path : String) -> String {
  let chars = path.to_array()
  let mut index = 0
  for i in 0..<chars.length() { if chars[i] == '/' { index = i } }
  path[index + 1:].to_owned()
}

fn Shell::resolve_path(self : Shell, path : String) -> String {
  if path.has_prefix("/") { path }
  else if self.cwd == "/" { "/" + path }
  else { self.cwd + "/" + path }
}

pub fn Shell::budget_snapshot(self : Shell) -> BudgetSnapshot {
  {
    commands_run: self.commands_run,
    max_commands: self.config.max_commands,
    output_bytes: self.output_bytes,
    max_output_bytes: self.config.max_output_bytes,
    function_depth: self.function_depth,
    max_function_depth: 128,
    parse_depth: self.parse_depth,
    max_parse_depth: 256,
  }
}

pub fn Shell::set_parse_depth(self : Shell, depth : Int) -> Unit {
  self.parse_depth = depth
}

fn Shell::trace(self : Shell, kind : String, detail : String, status : Int, node_path : String, stdout_delta : String, stderr_delta : String) -> Unit {
  let previous_revision = if self.trace.length() > 0 { self.trace[self.trace.length() - 1].fs_revision } else { self.base_fs_revision }
  let fs_revision = self.fs.revision()
  self.trace.push(TraceEvent::{
    kind,
    detail,
    status,
    sequence: self.trace.length() + 1,
    command: self.commands_run,
    stage: self.trace_stage,
    node_id: "node:" + node_path,
    stdout_delta,
    stderr_delta,
    vfs_changes: self.fs.changes_since(previous_revision),
    fs_revision,
    budgets: self.budget_snapshot(),
    termination_reason: self.termination_reason,
  })
}

fn Shell::budget(self : Shell) -> Bool {
  self.commands_run += 1
  self.commands_run <= self.config.max_commands
}

fn Shell::output_halted_result(_self : Shell) -> CmdResult {
  CmdResult::{ status: 125, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
}

fn Shell::limit_output(self : Shell, result : CmdResult) -> CmdResult {
  let total = result.stdout.length() + result.stderr.length()
  if self.output_bytes + total <= self.config.max_output_bytes {
    self.output_bytes += total
    result
  } else {
    let remaining = (self.config.max_output_bytes - self.output_bytes).max(0)
    let message = @utf8.encode("output budget exceeded\n")
    let message_length = message.length().min(remaining)
    let stdout_length = result.stdout.length().min(remaining - message_length)
    let stdout = result.stdout.get_view(start=0, end=stdout_length).unwrap().to_owned()
    let stderr = message.get_view(start=0, end=message_length).unwrap().to_owned()
    self.output_bytes = self.config.max_output_bytes
    self.output_exceeded = true
    self.termination_reason = "output"
    CmdResult::{ status: 125, stdout, stderr }
  }
}

fn line(text : String) -> String {
  text + (10 : Int).to_char().unwrap().to_string()
}

fn Shell::exec_simple(self : Shell, command : @parser.SimpleCommand, stdin : Bytes, node_path : String) -> CmdResult {
  if self.output_exceeded { return self.output_halted_result() }
  if !self.budget() {
    self.termination_reason = "command"
    let stderr_delta = if self.trace_stderr_visible { "command budget exceeded\n" } else { "" }
    self.trace("budget", "command budget exceeded", 126, node_path, "", stderr_delta)
    return CmdResult::{ status: 126, stdout: Bytes::from_array([]), stderr: @utf8.encode("command budget exceeded\n") }
  }
  for assignment in command.assignments {
    let value = self.expand_concat(assignment.value)
    if self.output_exceeded { return self.output_halted_result() }
    self.set_var(assignment.name, value)
  }
  let words : Array[String] = []
  for word in command.words {
    let expanded = self.expand_word(word)
    if self.output_exceeded { return self.output_halted_result() }
    for value in expanded { words.push(value) }
  }
  let redirection_targets : Array[String] = []
  for redirection in command.redirections {
    let target = self.expand_concat(redirection.target)
    if self.output_exceeded { return self.output_halted_result() }
    redirection_targets.push(target)
  }
  if self.output_exceeded { return self.output_halted_result() }
  let mut input = stdin
  let mut output_path : String? = None
  let mut append = false
  let mut error_path : String? = None
  let mut error_append = false
  for redirection_index in 0..<command.redirections.length() {
    let redirection = command.redirections[redirection_index]
    let target = redirection_targets[redirection_index]
    match redirection.op {
      @parser.RedirOp::In => {
        let read_result = try { (self.fs.read(self.resolve_path(target)), true) } catch { _ => (Bytes::from_array([]), false) }
        input = read_result.0
        if !read_result.1 {
          let message = line("cannot read " + target)
          let stderr_delta = if self.trace_stderr_visible { message } else { "" }
          self.trace("redirect", "< " + target, 1, node_path, "", stderr_delta)
          return CmdResult::{ status: 1, stdout: Bytes::from_array([]), stderr: @utf8.encode(message) }
        }
        self.set_input(input)
        self.trace("redirect", "< " + target, 0, node_path, "", "")
      }
      @parser.RedirOp::Out => { output_path = Some(self.resolve_path(target)); append = false }
      @parser.RedirOp::Append => {
        if redirection.fd == 2 { error_path = Some(self.resolve_path(target)); error_append = true }
        else { output_path = Some(self.resolve_path(target)); append = true }
      }
      @parser.RedirOp::ErrOut => { error_path = Some(self.resolve_path(target)); error_append = false }
      @parser.RedirOp::HereDoc | @parser.RedirOp::HereDocStrip => {
        input = @utf8.encode(self.expand_parameter_text(target))
        self.set_input(input)
        self.trace("redirect", "<<" + (if redirection.op == @parser.RedirOp::HereDocStrip { "-" } else { "" }), 0, node_path, "", "")
      }
    }
  }
  let result = if words.length() == 0 {
    CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
  } else {
    self.execute_words(words, input, node_path)
  }
  let mut final_result = result
  match output_path {
    Some(path) => {
      let write_status = try { self.fs.write(path, result.stdout, append); 0 } catch { _ => 1 }
      self.trace("redirect", (if append { ">>" } else { ">" }) + " " + path, write_status, node_path, "", "")
      if write_status == 0 {
        final_result = CmdResult::{ status: result.status, stdout: Bytes::from_array([]), stderr: result.stderr }
      } else {
        final_result = CmdResult::{ status: 1, stdout: Bytes::from_array([]), stderr: bytes_concat([result.stderr, @utf8.encode(line("cannot write " + path))]) }
      }
    }
    None => ()
  }
  match error_path {
    Some(path) => {
      let write_status = try { self.fs.write(path, result.stderr, error_append); 0 } catch { _ => 1 }
      self.trace("redirect", (if error_append { "2>>" } else { "2>" }) + " " + path, write_status, node_path, "", "")
      if write_status == 0 {
        final_result = CmdResult::{ status: final_result.status, stdout: final_result.stdout, stderr: Bytes::from_array([]) }
      } else {
        final_result = CmdResult::{ status: 1, stdout: final_result.stdout, stderr: bytes_concat([final_result.stderr, @utf8.encode(line("cannot write " + path))]) }
      }
    }
    None => ()
  }
  // A user function call is executed by `execute_words`, which runs the body
  // through `exec_list` -> `exec_simple`; those inner commands already charged
  // the output budget and already carry their bytes in the trace. The outer
  // wrapper must therefore neither charge the output budget again nor re-emit
  // the body's stdout/stderr in its own trace event, otherwise function output
  // is counted (and replayed) twice.
  let is_function_call = words.length() > 0 && self.funcs.contains(words[0])
  let limited = if is_function_call { final_result } else { self.limit_output(final_result) }
  let stdout_delta = if !is_function_call && self.trace_stdout_visible { bytes_text(limited.stdout) } else { "" }
  let stderr_delta = if !is_function_call && self.trace_stderr_visible { bytes_text(limited.stderr) } else { "" }
  self.trace("command", words.join(" "), limited.status, node_path, stdout_delta, stderr_delta)
  limited
}

fn Shell::execute_words(self : Shell, words : Array[String], stdin : Bytes, node_path : String) -> CmdResult {
  let name = words[0]
  let args = words[1:].to_owned()
  if self.funcs.contains(name) {
    if self.function_depth >= 128 {
      self.termination_reason = "recursion"
      return CmdResult::{ status: 126, stdout: Bytes::from_array([]), stderr: @utf8.encode("function nesting budget exceeded\n") }
    }
    self.function_depth += 1
    let saved = self.positional
    self.positional = args
    let body = self.funcs.get(name).unwrap_or([])
    let body_path = self.func_paths.get(name).unwrap_or(node_path + ".body")
    let saved_stage = self.trace_stage
    self.trace_stage = saved_stage + "/function:" + name
    let result = self.exec_list(body, stdin, body_path)
    self.trace_stage = saved_stage
    self.positional = saved
    self.function_depth -= 1
    self.return_requested = false
    result
  } else {
    match run_builtin(self, name, args, stdin) {
      Some(result) => result
      None => {
        if self.config.allow_external {
          let remaining = (self.config.max_output_bytes - self.output_bytes).max(0)
          let (status, stdout, stderr) = (self.config.external_runner)(name, args, stdin, remaining)
          CmdResult::{ status, stdout, stderr }
        } else {
          CmdResult::{ status: 127, stdout: Bytes::from_array([]), stderr: @utf8.encode(name + ": command not found\n") }
        }
      }
    }
  }
}

fn Shell::exec_pipeline(self : Shell, commands : Array[@parser.Command], stdin : Bytes, node_path : String) -> CmdResult {
  let mut current = stdin
  let stderr : Array[Bytes] = []
  let mut status = 0
  let mut stage = 1
  for command in commands {
    if self.output_exceeded { status = 125; break }
    let child = self.fork()
    child.set_input(current)
    child.trace_stage = self.trace_stage + "/pipeline:" + stage.to_string() + "/" + commands.length().to_string()
    child.trace_stdout_visible = self.trace_stdout_visible && stage == commands.length()
    child.trace_stderr_visible = self.trace_stderr_visible
    let before = child.trace.length()
    let child_path = node_path + "." + (stage - 1).to_string()
    let result = child.exec_command(command, current, child_path)
    self.absorb(child)
    let detail = if child.trace.length() > before { child.trace[child.trace.length() - 1].detail } else { "stage" }
    self.trace("pipeline", "stage " + stage.to_string() + "/" + commands.length().to_string() + ": " + detail, result.status, node_path, "", "")
    current = result.stdout
    stderr.push(result.stderr)
    status = result.status
    if self.output_exceeded { status = 125; break }
    stage += 1
  }
  CmdResult::{ status, stdout: current, stderr: bytes_concat(stderr) }
}

fn Shell::exec_list(self : Shell, commands : Array[@parser.Command], stdin : Bytes, node_path : String) -> CmdResult {
  let mut status = 0
  let stdout_parts : Array[Bytes] = []
  let stderr_parts : Array[Bytes] = []
  for i in 0..<commands.length() {
    if self.output_exceeded { status = 125; break }
    let child_path = if node_path == "" { i.to_string() } else { node_path + "." + i.to_string() }
    let result = self.exec_command(commands[i], stdin, child_path)
    status = result.status
    stdout_parts.push(result.stdout)
    stderr_parts.push(result.stderr)
    self.last_status = status
    if self.output_exceeded { status = 125; self.last_status = 125; break }
    if self.pending_signals.length() > 0 && !self.in_trap {
      let signal_result = self.deliver_pending_signals()
      stdout_parts.push(signal_result.stdout)
      stderr_parts.push(signal_result.stderr)
      if self.exit_requested {
        status = self.last_status
        break
      }
    }
    if self.exit_requested || self.return_requested { break }
  }
  CmdResult::{ status, stdout: bytes_concat(stdout_parts), stderr: bytes_concat(stderr_parts) }
}

fn Shell::exec_command(self : Shell, command : @parser.Command, stdin : Bytes, node_path : String) -> CmdResult {
  if self.output_exceeded { return self.output_halted_result() }
  match command {
    @parser.Command::Simple(simple) => self.exec_simple(simple, stdin, node_path)
    @parser.Command::Pipeline(commands) => self.exec_pipeline(commands, stdin, node_path)
    @parser.Command::AndOr(items) => {
      let mut result = CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
      let mut first = true
      for i in 0..<items.length() {
        let item = items[i]
        if !first && item.0 && result.status != 0 { continue }
        if !first && !item.0 && result.status == 0 { continue }
        result = merge_results(result, self.exec_command(item.1, stdin, node_path + "." + i.to_string() + ".0"))
        first = false
        if self.output_exceeded {
          result = CmdResult::{ status: 125, stdout: result.stdout, stderr: result.stderr }
          break
        }
        if self.exit_requested { break }
      }
      result
    }
    @parser.Command::Background(inner) => {
      // Start an asynchronous list. It gets its own pid, `$!` names it, and its
      // exit status is queued for `wait`; the status of the list itself is 0.
      let pid = self.next_pid
      self.next_pid += 1
      let job_id = self.next_job_id
      self.next_job_id += 1
      let child = self.fork()
      child.trace_stage = self.trace_stage + "/background"
      let text = command_label(inner)
      let job = Job::{
        pid,
        job_id,
        command: inner,
        command_text: text,
        stdin,
        node_path: node_path + ".0",
        state: "Running",
        status: 0,
        vars: child.vars,
        funcs: child.funcs,
        func_paths: child.func_paths,
        aliases: child.aliases,
        readonly_vars: child.readonly_vars,
        cwd: child.cwd,
        positional: child.positional.copy(),
        umask: child.umask,
        trace_stage: child.trace_stage,
        trace_stdout_visible: child.trace_stdout_visible,
        trace_stderr_visible: child.trace_stderr_visible,
        last_status: child.last_status,
        ignored_traps: child.traps,
      }
      self.jobs.push(job)
      self.last_bg_pid = pid
      self.trace(
        "background",
        "started [" + job_id.to_string() + "] pid " + pid.to_string() + ": " + text,
        0,
        node_path,
        "",
        "",
      )
      CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
    }
    @parser.Command::Not(inner) => {
      let result = self.exec_command(inner, stdin, node_path + ".0")
      if self.output_exceeded {
        CmdResult::{ status: 125, stdout: result.stdout, stderr: result.stderr }
      } else {
        CmdResult::{ status: if result.status == 0 { 1 } else { 0 }, stdout: result.stdout, stderr: result.stderr }
      }
    }
    @parser.Command::Group(commands) => self.exec_list(commands, stdin, node_path)
    @parser.Command::Subshell(commands) => {
      let child = self.fork()
      child.set_input(stdin)
      child.trace_stage = self.trace_stage + "/subshell"
      let result = child.exec_list(commands, stdin, node_path)
      self.absorb(child)
      result
    }
    @parser.Command::If(clause) => {
      let condition = self.exec_list(clause.condition, stdin, node_path + ".0")
      if self.output_exceeded {
        condition
      } else if condition.status == 0 {
        merge_results(condition, self.exec_list(clause.then_body, stdin, node_path + ".1"))
      } else {
        merge_results(condition, self.exec_list(clause.else_body, stdin, node_path + ".2"))
      }
    }
    @parser.Command::For(clause) => {
      let words = if clause.words.length() > 0 { clause.words.map(fn(word) { self.expand_word(word) }).flatten() } else { self.positional }
      let mut result = CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
      self.loop_depth += 1
      for word in words {
        // Charge the command budget before each iteration so a for-loop over
        // many words cannot keep re-entering exec_simple past max_commands.
        // Mirrors the While-loop guard: stop immediately with status 126 and
        // termination_reason "command", without running any more body work.
        if self.commands_run >= self.config.max_commands {
          self.termination_reason = "command"
          result = CmdResult::{ status: 126, stdout: result.stdout, stderr: result.stderr }
          break
        }
        self.set_var(clause.variable, word)
        result = merge_results(result, self.exec_list(clause.body, stdin, node_path))
        if self.output_exceeded { result = CmdResult::{ status: 125, stdout: result.stdout, stderr: result.stderr }; break }
        if self.break_requested { self.break_requested = false; break }
        if self.continue_requested { self.continue_requested = false; continue }
        if self.exit_requested { break }
        // Post-body guard mirrors the While loop: if the body itself exhausted
        // (or overshot) the command budget, stop the loop with status 126
        // instead of entering another iteration.
        if self.commands_run > self.config.max_commands {
          self.termination_reason = "command"
          result = CmdResult::{ status: 126, stdout: result.stdout, stderr: result.stderr }
          break
        }
      }
      self.loop_depth -= 1
      result
    }
    @parser.Command::While(clause) => {
      let mut result = CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
      let mut final_status = 0
      self.loop_depth += 1
      while true {
        let condition = self.exec_list(clause.condition, stdin, node_path + ".0")
        result = merge_results(result, condition)
        if self.output_exceeded { final_status = 125; break }
        if condition.status != 0 {
          if self.commands_run > self.config.max_commands { final_status = condition.status }
          break
        }
        let body = self.exec_list(clause.body, stdin, node_path + ".1")
        final_status = body.status
        result = merge_results(result, body)
        if self.output_exceeded { final_status = 125; break }
        if self.break_requested { self.break_requested = false; break }
        if self.continue_requested { self.continue_requested = false; continue }
        if self.exit_requested { break }
        if self.commands_run > self.config.max_commands { final_status = 126; break }
      }
      self.loop_depth -= 1
      CmdResult::{ status: final_status, stdout: result.stdout, stderr: result.stderr }
    }
    @parser.Command::Case(clause) => {
      let values = self.expand_word(clause.word)
      let value = if values.length() > 0 { values[0] } else { "" }
      let mut result = CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
      let mut matched = false
      for i in 0..<clause.cases.length() {
        let case = clause.cases[i]
        if case.0.any(fn(pattern) { wildcard_match(pattern, value) }) {
          result = self.exec_list(case.1, stdin, node_path + "." + i.to_string())
          matched = true
          break
        }
      }
      if !matched && clause.default.length() > 0 {
        result = self.exec_list(clause.default, stdin, node_path + "." + clause.cases.length().to_string())
      }
      result
    }
    @parser.Command::Function(name, body) => {
      self.funcs.set(name, body)
      self.func_paths.set(name, node_path)
      CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
    }
  }
}

///|
/// Canonical POSIX signal tables used by `trap` and `kill`.
fn signal_table() -> Array[(String, Int)] {
  [
    ("EXIT", 0), ("HUP", 1), ("INT", 2), ("QUIT", 3), ("ILL", 4), ("TRAP", 5),
    ("ABRT", 6), ("BUS", 7), ("FPE", 8), ("KILL", 9), ("USR1", 10), ("SEGV", 11),
    ("USR2", 12), ("PIPE", 13), ("ALRM", 14), ("TERM", 15), ("STKFLT", 16),
    ("CHLD", 17), ("CONT", 18), ("STOP", 19), ("TSTP", 20), ("TTIN", 21),
    ("TTOU", 22), ("URG", 23), ("XCPU", 24), ("XFSZ", 25), ("VTALRM", 26),
    ("PROF", 27), ("WINCH", 28), ("IO", 29), ("PWR", 30), ("SYS", 31),
  ]
}

fn signal_number(name : String) -> Int? {
  for entry in signal_table() {
    if entry.0 == name { return Some(entry.1) }
  }
  None
}

fn signal_name(num : Int) -> String? {
  for entry in signal_table() {
    if entry.1 == num { return Some(entry.0) }
  }
  None
}

fn uppercase_ascii(text : String) -> String {
  let out = StringBuilder::StringBuilder()
  for c in text.to_array() {
    let v = c.to_int()
    if v >= 97 && v <= 122 {
      out.write_char((v - 32).to_char().unwrap())
    } else {
      out.write_char(c)
    }
  }
  out.to_string()
}

fn canonical_signal(spec : String) -> String? {
  let raw = uppercase_ascii(spec)
  let name = if raw.length() > 3 && raw.has_prefix("SIG") {
    raw[3:].to_owned()
  } else {
    raw
  }
  if name == "0" || name == "EXIT" { return Some("EXIT") }
  match signal_number(name) {
    Some(_) => Some(name)
    None => None
  }
}

fn default_signal_terminates(name : String) -> Bool {
  match name {
    "CHLD" | "CONT" | "URG" | "WINCH" | "STOP" | "TSTP" | "TTIN" | "TTOU" => false
    "KILL" | "HUP" | "INT" | "QUIT" | "ILL" | "TRAP" | "ABRT" | "BUS" | "FPE" |
    "USR1" | "SEGV" | "USR2" | "PIPE" | "ALRM" | "TERM" | "XCPU" | "XFSZ" |
    "VTALRM" | "PROF" | "IO" | "PWR" | "SYS" => true
    _ => false
  }
}

///|
/// A short source-like label for a command, used by `jobs`.
fn command_label(command : @parser.Command) -> String {
  match command {
    @parser.Command::Simple(simple) => {
      let parts : Array[String] = []
      for assignment in simple.assignments {
        parts.push(assignment.name + "=" + word_label(assignment.value))
      }
      for word in simple.words { parts.push(word_label(word)) }
      for redirection in simple.redirections {
        parts.push(redir_label(redirection))
      }
      parts.join(" ")
    }
    @parser.Command::Pipeline(commands) =>
      commands.map(fn(inner) { command_label(inner) }).join(" | ")
    @parser.Command::AndOr(items) => {
      let out = StringBuilder::StringBuilder()
      let mut first = true
      for item in items {
        if !first {
          if item.0 { out.write_string(" && ") } else { out.write_string(" || ") }
        }
        out.write_string(command_label(item.1))
        first = false
      }
      out.to_string()
    }
    @parser.Command::Background(inner) => command_label(inner) + " &"
    @parser.Command::Not(inner) => "! " + command_label(inner)
    @parser.Command::Subshell(commands) =>
      "( " + commands.map(fn(inner) { command_label(inner) }).join("; ") + " )"
    @parser.Command::Group(commands) =>
      "{ " + commands.map(fn(inner) { command_label(inner) }).join("; ") + "; }"
    @parser.Command::If(_) => "if ... fi"
    @parser.Command::For(clause) => "for " + clause.variable + " ... done"
    @parser.Command::While(_) => "while ... done"
    @parser.Command::Case(_) => "case ... esac"
    @parser.Command::Function(name, _) => name + "()"
  }
}

fn job_with_status(job : Job, state : String, status : Int) -> Job {
  Job::{
    pid: job.pid,
    job_id: job.job_id,
    command: job.command,
    command_text: job.command_text,
    stdin: job.stdin,
    node_path: job.node_path,
    state,
    status,
    vars: job.vars,
    funcs: job.funcs,
    func_paths: job.func_paths,
    aliases: job.aliases,
    readonly_vars: job.readonly_vars,
    cwd: job.cwd,
    positional: job.positional,
    umask: job.umask,
    trace_stage: job.trace_stage,
    trace_stdout_visible: job.trace_stdout_visible,
    trace_stderr_visible: job.trace_stderr_visible,
    last_status: job.last_status,
    ignored_traps: job.ignored_traps,
  }
}

///|
/// Resolve a pid or %job-id/spec to an index in the job table.
fn Shell::find_job_index(self : Shell, target : String) -> Int? {
  if target.has_prefix("%") {
    let spec = target[1:].to_owned()
    if spec == "" || spec == "%" || spec == "+" {
      if self.jobs.length() == 0 { return None }
      return Some(self.jobs.length() - 1)
    }
    if spec == "-" {
      if self.jobs.length() < 2 { return None }
      return Some(self.jobs.length() - 2)
    }
    let wanted = @string.parse_int(spec) catch { _ => -1 }
    let mut i = 0
    while i < self.jobs.length() {
      if self.jobs[i].job_id == wanted { return Some(i) }
      i += 1
    }
    None
  } else {
    let pid = @string.parse_int(target) catch { _ => -1 }
    let mut i = 0
    while i < self.jobs.length() {
      if self.jobs[i].pid == pid { return Some(i) }
      i += 1
    }
    None
  }
}

fn Shell::remove_job_at(self : Shell, index : Int) -> Unit {
  let rest : Array[Job] = []
  let mut i = 0
  while i < self.jobs.length() {
    if i != index { rest.push(self.jobs[i]) }
    i += 1
  }
  self.jobs = rest
}

///|
/// Run one job in its captured subshell environment. The job shares the VFS
/// and trace with the parent shell; its own variables, cwd and traps remain
/// isolated, exactly like a background subshell.
fn Shell::run_job_at(self : Shell, index : Int) -> CmdResult {
  if index < 0 || index >= self.jobs.length() {
    return CmdResult::{ status: 127, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
  }
  let job = self.jobs[index]
  if job.state == "Done" {
    return CmdResult::{ status: job.status, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
  }
  let child = Shell::new(self.config)
  child.vars = job.vars.copy()
  child.funcs = job.funcs.copy()
  child.func_paths = job.func_paths.copy()
  child.aliases = job.aliases.copy()
  child.readonly_vars = job.readonly_vars.copy()
  child.fs = self.fs
  child.cwd = job.cwd
  child.positional = job.positional.copy()
  child.last_status = job.last_status
  child.commands_run = self.commands_run
  child.output_bytes = self.output_bytes
  child.output_exceeded = self.output_exceeded
  child.trace = self.trace
  child.umask = job.umask
  child.trace_stage = job.trace_stage
  child.trace_stdout_visible = job.trace_stdout_visible
  child.trace_stderr_visible = job.trace_stderr_visible
  child.traps = job.ignored_traps.copy()
  child.base_fs_revision = self.base_fs_revision
  child.set_input(job.stdin)
  let result = child.exec_command(job.command, job.stdin, job.node_path)
  self.commands_run = child.commands_run
  self.output_bytes = child.output_bytes
  self.output_exceeded = child.output_exceeded
  if child.termination_reason != "" { self.termination_reason = child.termination_reason }
  self.jobs[index] = job_with_status(job, "Done", result.status)
  result
}

///|
/// Deliver signals queued by `kill` to the current shell. Trapped signals run
/// their trap action in the current environment; ignored signals do nothing;
/// default-terminating signals end the script with `128 + signum`.
fn Shell::deliver_pending_signals(self : Shell) -> CmdResult {
  let out_parts : Array[Bytes] = []
  let err_parts : Array[Bytes] = []
  let mut status = 0
  if self.in_trap {
    return CmdResult::{ status, stdout: bytes_concat(out_parts), stderr: bytes_concat(err_parts) }
  }
  let pending = self.pending_signals
  self.pending_signals = []
  for sig in pending {
    let num = match signal_number(sig) { Some(value) => value; None => 0 }
    match self.traps.get(sig) {
      Some(action) => {
        if action != "" {
          let mut parse_error = ""
          let commands = @parser.parse_program(action) catch { error => {
            parse_error = error.to_string()
            []
          } }
          if parse_error != "" {
            err_parts.push(@utf8.encode("trap: " + parse_error + "\n"))
            status = 2
          } else {
            self.in_trap = true
            let saved_status = self.last_status
            let res = self.exec_list(commands, Bytes::from_array([]), "trap:" + sig)
            self.in_trap = false
            out_parts.push(res.stdout)
            err_parts.push(res.stderr)
            status = res.status
            let trap_called_exit = self.exit_requested
            if !trap_called_exit {
              self.last_status = saved_status
            } else {
              break
            }
          }
        }
      }
      None => {
        if default_signal_terminates(sig) {
          self.exit_requested = true
          self.last_status = 128 + num
          status = 128 + num
          break
        }
      }
    }
  }
  CmdResult::{ status, stdout: bytes_concat(out_parts), stderr: bytes_concat(err_parts) }
}

///|
/// Run the EXIT trap (if any) once. The exit status seen by the caller is the
/// one before the trap unless the trap itself calls `exit`.
fn Shell::run_exit_trap(self : Shell) -> CmdResult {
  if self.exit_trap_started {
    return CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
  }
  self.exit_trap_started = true
  match self.traps.get("EXIT") {
    Some(action) => {
      if action == "" {
        return CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
      }
      let mut parse_error = ""
      let commands = @parser.parse_program(action) catch { error => {
        parse_error = error.to_string()
        []
      } }
      if parse_error != "" {
        return CmdResult::{ status: 2, stdout: Bytes::from_array([]), stderr: @utf8.encode("trap: " + parse_error + "\n") }
      }
      let saved_status = self.last_status
      let saved_exit = self.exit_requested
      self.exit_requested = false
      self.return_requested = false
      self.in_trap = true
      let result = self.exec_list(commands, Bytes::from_array([]), "trap:EXIT")
      self.in_trap = false
      let trap_called_exit = self.exit_requested
      self.exit_requested = saved_exit || trap_called_exit
      if !trap_called_exit {
        self.last_status = saved_status
      }
      result
    }
    None => CmdResult::{ status: 0, stdout: Bytes::from_array([]), stderr: Bytes::from_array([]) }
  }
}

///|
/// Complete every remaining background job, in start order, before top-level
/// termination. This is the deterministic completion rule of the portable core.
fn Shell::reap_background_jobs(self : Shell) -> CmdResult {
  let out_parts : Array[Bytes] = []
  let err_parts : Array[Bytes] = []
  let mut i = 0
  while i < self.jobs.length() {
    if self.jobs[i].state == "Running" {
      let res = self.run_job_at(i)
      out_parts.push(res.stdout)
      err_parts.push(res.stderr)
    }
    i += 1
  }
  self.jobs = []
  CmdResult::{ status: 0, stdout: bytes_concat(out_parts), stderr: bytes_concat(err_parts) }
}

fn Shell::run_inner(self : Shell, commands : Array[@parser.Command], reset : Bool) -> ExecResult {
  self.set_input(Bytes::from_array([]))
  if reset {
    self.base_fs_revision = self.fs.revision()
    self.termination_reason = ""
    self.output_exceeded = false
    self.exit_trap_started = false
  }
  let started = @bench.monotonic_clock_start()
  let result = self.exec_list(commands, Bytes::from_array([]), "")
  let stdout_parts : Array[Bytes] = [result.stdout]
  let stderr_parts : Array[Bytes] = [result.stderr]
  let mut status = result.status
  if reset {
    // A deterministic core finishes background jobs cooperatively before the
    // shell terminates, so un-waited jobs still complete their VFS effects and
    // produce their output in job start order.
    let reaped = self.reap_background_jobs()
    stdout_parts.push(reaped.stdout)
    stderr_parts.push(reaped.stderr)
    let trap_result = self.run_exit_trap()
    stdout_parts.push(trap_result.stdout)
    stderr_parts.push(trap_result.stderr)
    if self.exit_requested { status = self.last_status }
  }
  let elapsed = @bench.monotonic_clock_end(started)
  ExecResult::{
    status,
    stdout: bytes_concat(stdout_parts),
    stderr: bytes_concat(stderr_parts),
    trace: self.trace,
    elapsed_us: elapsed,
    commands_run: self.commands_run,
    output_bytes: self.output_bytes,
    budgets: self.budget_snapshot(),
    termination_reason: self.termination_reason,
  }
}

pub fn Shell::run(self : Shell, commands : Array[@parser.Command]) -> ExecResult {
  self.run_inner(commands, true)
}

fn Shell::parse_and_run(self : Shell, input : String, reset : Bool) -> ExecResult {
  let (commands, metrics) = try @parser.parse_program_with_metrics(input) catch { error =>
    {
    self.termination_reason = "parse"
    return ExecResult::{ status: 2, stdout: Bytes::from_array([]), stderr: @utf8.encode(error.to_string()), trace: self.trace, elapsed_us: 0.0, commands_run: self.commands_run, output_bytes: self.output_bytes, budgets: self.budget_snapshot(), termination_reason: self.termination_reason }
    }
  }
  self.set_parse_depth(metrics.max_depth)
  self.run_inner(commands, reset)
}

pub fn Shell::run_script(self : Shell, input : String) -> ExecResult {
  self.parse_and_run(input, true)
}

pub fn Shell::run_script_nested(self : Shell, input : String) -> ExecResult {
  self.parse_and_run(input, false)
}

pub fn Shell::set_stdin(self : Shell, data : Bytes) -> Unit {
  self.set_input(data)
}

pub fn Shell::filesystem(self : Shell) -> @vfs.MemoryFS {
  self.fs
}

pub fn Shell::set_fs(self : Shell, fs : @vfs.MemoryFS) -> Unit {
  self.fs = fs
  self.base_fs_revision = fs.revision()
}

pub extend ShellConfig with @debug.Debug::{to_repr}
pub extend BudgetSnapshot with Eq::{equal, not_equal}
pub extend BudgetSnapshot with @debug.Debug::{to_repr}
pub extend TraceEvent with Eq::{equal, not_equal}
pub extend TraceEvent with @debug.Debug::{to_repr}
pub extend ExecResult with Eq::{equal, not_equal}
pub extend ExecResult with @debug.Debug::{to_repr}
pub extend CmdResult with Eq::{equal, not_equal}
pub extend CmdResult with @debug.Debug::{to_repr}
pub extend Shell with @debug.Debug::{to_repr}
