///|
fn forbidden_external(
  _name : String,
  _args : Array[String],
  _stdin : Bytes,
  _max_bytes : Int32,
) -> (Int32, Bytes, Bytes) {
  abort("embedded MoonShell core must not start external processes")
}

///|
fn main {
  let shell = @exec.Shell::new({
    virtual_fs: true,
    allow_external: false,
    max_commands: 1_000,
    max_output_bytes: 65_536,
    external_runner: forbidden_external,
  })
  let result = shell.run_script(
    "mkdir /work; printf 'alpha\\nbeta\\n' > /work/input; cat /work/input | while read line; do printf '[%s]\\n' \"$line\"; done",
  )
  let fs_bytes = shell.fs.read("/work/input") catch {
    _ => Bytes::from_array([])
  }
  let fs_text = @utf8.decode_lossy(fs_bytes)
  let fields : Map[String, Json] = Map([])
  fields["status"] = @json.to_json(result.status)
  fields["stdout"] = Json::string(@utf8.decode_lossy(result.stdout))
  fields["stderr"] = Json::string(@utf8.decode_lossy(result.stderr))
  fields["trace_events"] = @json.to_json(result.trace.length())
  fields["commands_run"] = @json.to_json(result.commands_run)
  fields["vfs_input"] = Json::string(fs_text)
  fields["termination_reason"] = Json::string(result.termination_reason)
  println(Json::object(fields).stringify(indent=2))
  if result.status != 0 {
    abort("embedded MoonShell demo failed")
  }
}
