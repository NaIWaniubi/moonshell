fn output(result : @exec.ExecResult) -> String {
  @utf8.decode_lossy(result.stdout)
}

fn errors(result : @exec.ExecResult) -> String {
  @utf8.decode_lossy(result.stderr)
}

test "expands variables assignments substitutions and arithmetic" {
  let shell = @exec.Shell::default()
  let result = shell.run_script("X=hello; Y=\"$X world\"; Z=$(printf sub); printf '%s|%s|%s|%s\\n' \"$Y\" \"$Z\" \"${MISSING:-fallback}\" \"$((2 + 3 * 4))\"")
  assert_eq(result.status, 0)
  assert_eq(output(result), "hello world|sub|fallback|14\n")
  assert_eq(errors(result), "")
}

test "arithmetic respects precedence and parentheses" {
  let result = @exec.Shell::default().run_script("echo $[2+3] $[2*3] $[(2+3)*4] $((2+3*4))")
  assert_eq(output(result), "5 6 20 14\n")
}

test "runs and-or lists from the first command" {
  let result = @exec.Shell::default().run_script("false || echo recovered; true && echo yes; false && echo wrong")
  assert_eq(result.status, 1)
  assert_eq(output(result), "recovered\nyes\n")
}

test "executes pipelines with a consuming read builtin" {
  let result = @exec.Shell::default().run_script("printf 'a\\nb\\n' | while read x; do echo \"[$x]\"; done")
  assert_eq(result.status, 0)
  assert_eq(output(result), "[a]\n[b]\n")
}

test "executes loops conditionals case and function return" {
  let script = "i=0; while test $i -lt 3; do echo $i; i=$((i+1)); done; if false; then echo bad; else echo branch; fi; case b in a) echo bad;; b) echo case;; *) echo default;; esac; f() { echo before; return 3; echo after; }; f; echo status=$?"
  let result = @exec.Shell::default().run_script(script)
  assert_eq(result.status, 0)
  assert_eq(output(result), "0\n1\n2\nbranch\ncase\nbefore\nstatus=3\n")
}

test "supports virtual filesystem redirection append and glob" {
  let shell = @exec.Shell::default()
  let result = shell.run_script("echo one > /tmp/a; echo two >> /tmp/a; cat < /tmp/a; touch_dummy=1; echo /tmp/*")
  assert_eq(result.status, 0)
  assert_eq(output(result), "one\ntwo\n/tmp/a\n")
  assert_eq(shell.fs.read("/tmp/a").to_array(), b"one\ntwo\n".to_array())
}

test "collects here documents and strips tabs when requested" {
  let shell = @exec.Shell::default()
  let result = shell.run_script("X=world\ncat <<EOF\nhello $X\nEOF\ncat <<-END\n\tindented\n\tEND\n")
  assert_eq(result.status, 0)
  assert_eq(output(result), "hello world\nindented\n")
}

test "enforces command and output budgets" {
  let shell = @exec.Shell::new({ virtual_fs: true, allow_external: false, max_commands: 20, max_output_bytes: 64, external_runner: @exec.no_external })
  let loop_result = shell.run_script("while true; do :; done")
  assert_eq(loop_result.status, 126)
  let shell2 = @exec.Shell::new({ virtual_fs: true, allow_external: false, max_commands: 100, max_output_bytes: 4, external_runner: @exec.no_external })
  let output_result = shell2.run_script("echo 123456789")
  assert_eq(output_result.status, 125)
  assert_true(output_result.stdout.length() <= 4)
}

test "output budget caps stdout and stderr together" {
  let shell = @exec.Shell::new({ virtual_fs: true, allow_external: false, max_commands: 100, max_output_bytes: 4, external_runner: @exec.no_external })
  let result = shell.run_script("printf 123456")
  assert_eq(result.status, 125)
  assert_true(result.stdout.length() + result.stderr.length() <= 4)
  assert_eq(result.termination_reason, "output")
}

test "double quoted arithmetic respects the nesting budget" {
  let script = StringBuilder::StringBuilder()
  script.write_string("echo \"$[")
  for _ in 0..<300 { script.write_char('(') }
  script.write_char('1')
  for _ in 0..<300 { script.write_char(')') }
  script.write_string("]\"")
  let result = @exec.Shell::default().run_script(script.to_string())
  assert_eq(result.status, 2)
  assert_eq(result.termination_reason, "parse")
}

test "nested eval does not reset an exhausted output budget" {
  let shell = @exec.Shell::new({ virtual_fs: true, allow_external: false, max_commands: 100, max_output_bytes: 4, external_runner: @exec.no_external })
  let first = shell.run_script("printf 123456")
  assert_eq(first.status, 125)
  let nested = shell.run_script_nested("touch /after")
  assert_eq(nested.status, 125)
  assert_false(shell.fs.exists("/after"))
  assert_eq(shell.termination_reason, "output")
}

test "here document bodies do not participate in nesting checks" {
  let script = StringBuilder::StringBuilder()
  script.write_string("cat <<EOF\n")
  for _ in 0..<300 { script.write_string("(\n") }
  script.write_string("EOF\n")
  let result = @exec.Shell::default().run_script(script.to_string())
  assert_eq(result.status, 0)
  assert_eq(result.stdout.length(), 600)
}

test "parameter operators parse before hyphens in replacement text" {
  let shell = @exec.Shell::default()
  let result = shell.run_script("X=set; printf '%s\\n' \"${X:+a-b}\"; X=; printf '%s\\n' \"${X:=a-b}\" \"$X\"")
  assert_eq(result.status, 0)
  assert_eq(output(result), "a-b\na-b\na-b\n")
}

test "output budget halts later side effects and preserves failure status" {
  let shell = @exec.Shell::new({ virtual_fs: true, allow_external: false, max_commands: 100, max_output_bytes: 4, external_runner: @exec.no_external })
  let result = shell.run_script("printf 123456; touch /after; true")
  assert_eq(result.status, 125)
  assert_eq(result.termination_reason, "output")
  assert_false(shell.fs.exists("/after"))
}

test "output budget prevents and-or fallback side effects" {
  let shell = @exec.Shell::new({ virtual_fs: true, allow_external: false, max_commands: 100, max_output_bytes: 4, external_runner: @exec.no_external })
  let result = shell.run_script("printf 123456 || touch /after; true")
  assert_eq(result.status, 125)
  assert_eq(result.termination_reason, "output")
  assert_false(shell.fs.exists("/after"))
}

test "records deterministic command trace and parse errors" {
  let shell = @exec.Shell::default()
  let result = shell.run_script("echo ok; false")
  assert_eq(result.trace.length(), 2)
  assert_eq(result.trace[0].kind, "command")
  assert_eq(result.trace[0].detail, "echo ok")
  let invalid = shell.run_script("if")
  assert_eq(invalid.status, 2)
  assert_true(errors(invalid).length() > 0)
}





test "registers more than forty portable builtins" {
  let names = @exec.builtin_names()
  assert_true(names.length() >= 40)
  assert_true(names.contains("cat"))
  assert_true(names.contains("getopts"))
  assert_true(names.contains("["))
}

test "portable filesystem builtins operate on the virtual filesystem" {
  let result = @exec.Shell::default().run_script("mkdir /work; touch /work/a; echo hi > /work/a; ls /work; cat /work/a; rm /work/a; test -e /work/a; echo $?")
  assert_eq(result.status, 0)
  assert_eq(output(result), "a\nhi\n1\n")
}

test "getopts and bracket test expose POSIX-style results" {
  let result = @exec.Shell::default().run_script("getopts \"ab:\" opt -b value; echo \"$opt:$OPTARG\"; [ 1 = 1 ]; echo $?")
  assert_eq(result.status, 0)
  assert_eq(output(result), "b:value\n0\n")
}

test "subshell pipeline and command substitution isolate variables" {
  let script = "X=parent; (X=child; echo $X); echo $X; printf x | X=pipe; echo $X; Y=$(X=sub; echo ok); echo $X:$Y"
  let result = @exec.Shell::default().run_script(script)
  assert_eq(result.status, 0)
  assert_eq(output(result), "child\nparent\nparent\nparent:ok\n")
}

test "function recursion is bounded by an explicit budget" {
  let result = @exec.Shell::default().run_script("f() { f; }; f; echo $?")
  assert_eq(result.status, 0)
  assert_eq(output(result), "126\n")
}

test "source accepts an empty virtual file" {
  let result = @exec.Shell::default().run_script("touch /empty; source /empty; echo ok")
  assert_eq(result.status, 0)
  assert_eq(output(result), "ok\n")
}

test "field splitting preserves quoted segments and quoted globs" {
  let script = "X='a b'; Y='y1 y2'; printf '<%s>\n' $Y\"$X\"; touch /tmp/g; echo \"*\"; echo /tmp/*"
  let result = @exec.Shell::default().run_script(script)
  assert_eq(result.status, 0)
  assert_eq(output(result), "<y1>\n<y2a b>\n*\n/tmp/g\n")
}

test "redirection failures are visible and traced" {
  let shell = @exec.Shell::default()
  let missing = shell.run_script("cat < /missing")
  assert_eq(missing.status, 1)
  assert_true(errors(missing).contains("cannot read"))
  assert_eq(missing.trace[0].kind, "redirect")
  let unwritable = shell.run_script("echo x > /missing/out")
  assert_eq(unwritable.status, 1)
  assert_true(errors(unwritable).contains("cannot write"))
  assert_eq(unwritable.trace[0].kind, "redirect")
}

test "stderr append redirection writes both messages" {
  let result = @exec.Shell::default().run_script("echo err 2>>/tmp/e; echo err2 2>>/tmp/e; cat /tmp/e")
  assert_eq(result.status, 0)
  assert_eq(output(result), "err\nerr2\n")
}

test "long unary arithmetic does not recurse without a bound" {
  let expression = StringBuilder::StringBuilder()
  expression.write_string("echo $[")
  for _ in 0..<1000 { expression.write_char('-') }
  expression.write_string("1]")
  let result = @exec.Shell::default().run_script(expression.to_string())
  assert_eq(result.status, 0)
  assert_eq(output(result), "1\n")
}

test "execution metrics and pipeline trace expose real work" {
  let result = @exec.Shell::default().run_script("printf 'a\nb\n' | while read x; do echo $x; done")
  assert_eq(result.status, 0)
  assert_true(result.elapsed_us >= 0.0)
  assert_true(result.commands_run > 0)
  assert_true(result.output_bytes > 0)
  assert_true(result.trace.any(fn(event) { event.kind == "pipeline" }))
}

test "AST X-ray describes pipelines and simple commands" {
  let tree = @exec.command_tree_from_script("echo hi | cat")
  let rendered = tree.stringify()
  assert_true(rendered.contains("pipeline"))
  assert_true(rendered.contains("simple"))
  assert_true(rendered.contains("echo hi"))
}

test "embedded core runs without invoking an external runner" {
  let external_calls : Array[String] = []
  let runner = fn(name : String, args : Array[String], stdin : Bytes, max_bytes : Int) -> (Int, Bytes, Bytes) {
    external_calls.push(name)
    @exec.no_external(name, args, stdin, max_bytes)
  }
  let shell = @exec.Shell::new({
    virtual_fs: true,
    allow_external: false,
    max_commands: 1_000,
    max_output_bytes: 65_536,
    external_runner: runner,
  })
  let result = shell.run_script("mkdir /work; printf 'alpha\\nbeta\\n' > /work/input; cat /work/input | while read line; do printf '[%s]\\n' \"$line\"; done")
  assert_eq(result.status, 0)
  assert_eq(output(result), "[alpha]\n[beta]\n")
  assert_eq(external_calls.length(), 0)
  assert_true(result.trace.length() > 0)
  let fs_bytes = shell.fs.read("/work/input") catch { _ => abort("missing embedded VFS file") }
  assert_eq(@utf8.decode_lossy(fs_bytes), "alpha\nbeta\n")
}

test "embedded core returns structured budget termination" {
  let shell = @exec.Shell::new({
    virtual_fs: true,
    allow_external: false,
    max_commands: 8,
    max_output_bytes: 1_024,
    external_runner: @exec.no_external,
  })
  let result = shell.run_script("while true; do :; done")
  assert_eq(result.status, 126)
  assert_eq(result.termination_reason, "command")
  assert_true(result.budgets.commands_run <= result.budgets.max_commands + 1)
}

fn replay_stdout(result : @exec.ExecResult) -> String {
  let mut acc = ""
  for event in result.trace {
    acc = acc + event.stdout_delta
  }
  acc
}

test "for loop respects the command budget" {
  let shell = @exec.Shell::new({
    virtual_fs: true,
    allow_external: false,
    max_commands: 3,
    max_output_bytes: 1_024,
    external_runner: @exec.no_external,
  })
  // Six iterations but only a 3-command budget: the loop must stop the moment
  // the budget is exhausted instead of re-entering exec_simple for every word.
  let result = shell.run_script("for i in a b c d e f; do echo hi; done")
  assert_eq(result.status, 126)
  assert_eq(result.termination_reason, "command")
  assert_true(result.commands_run <= result.budgets.max_commands + 1)
}

test "function output is not duplicated during replay" {
  let shell = @exec.Shell::default()
  // f prints "x"; the standalone echo prints "y". The trace's concatenated
  // stdout_delta must equal the real stdout exactly — the function body's
  // output appears once, not twice (regression for the replay bug).
  let result = shell.run_script("f() { echo x; }; f; echo y")
  assert_eq(result.status, 0)
  assert_eq(output(result), "x\ny\n")
  assert_eq(replay_stdout(result), output(result))
}

test "nested function output is not duplicated during replay" {
  let shell = @exec.Shell::default()
  // Outer g calls inner f; the echoed line must be present exactly once in the
  // replay trace even with two wrapper function-call events on top of it.
  let result = shell.run_script("f() { echo inner; }; g() { f; }; g")
  assert_eq(result.status, 0)
  assert_eq(output(result), "inner\n")
  assert_eq(replay_stdout(result), output(result))
}

test "function output is charged to the output budget exactly once" {
  let shell = @exec.Shell::new({
    virtual_fs: true,
    allow_external: false,
    max_commands: 100,
    max_output_bytes: 4,
    external_runner: @exec.no_external,
  })
  // The body prints exactly 4 bytes (the whole budget). The wrapper call must
  // not charge those bytes a second time, otherwise the call would falsely
  // terminate with status 125 even though only 4 bytes were produced.
  let result = shell.run_script("f() { printf 1234; }; f")
  assert_eq(result.status, 0)
  assert_eq(output(result), "1234")
  assert_eq(result.output_bytes, 4)
}

test "EXIT trap runs at normal termination after the script output" {
  let result = @exec.Shell::default().run_script("trap 'echo bye' EXIT; echo body")
  assert_eq(result.status, 0)
  assert_eq(output(result), "body\nbye\n")
}

test "EXIT trap runs on explicit exit and preserves the exit status" {
  let result = @exec.Shell::default().run_script("trap 'echo bye' EXIT; exit 3")
  assert_eq(result.status, 3)
  assert_eq(output(result), "bye\n")
}

test "a signal trap runs its handler and the script continues" {
  let result = @exec.Shell::default().run_script("trap 'echo caught' USR1; kill -USR1 $$; echo after")
  assert_eq(result.status, 0)
  assert_eq(output(result), "caught\nafter\n")
}

test "an ignored signal leaves the shell running and trap - resets it" {
  let result = @exec.Shell::default().run_script("trap '' INT; kill -INT $$; echo alive; trap - INT; kill -INT $$; echo unreachable")
  assert_eq(result.status, 130)
  assert_eq(output(result), "alive\n")
}

test "an untrapped fatal signal terminates with 128 plus the signal number" {
  let result = @exec.Shell::default().run_script("kill -TERM $$; echo unreachable")
  assert_eq(result.status, 143)
  assert_eq(output(result), "")
}

test "trap lists registered handlers and canonicalizes signal names" {
  let result = @exec.Shell::default().run_script("trap 'echo hi' SIGINT EXIT; trap")
  assert_eq(result.status, 0)
  assert_true(output(result).contains("trap -- 'echo hi' INT\n"))
  assert_true(output(result).contains("trap -- 'echo hi' EXIT\n"))
}

test "a subshell does not inherit a caught EXIT trap" {
  let result = @exec.Shell::default().run_script("trap 'echo parent-exit' EXIT; (echo sub)")
  assert_eq(result.status, 0)
  assert_eq(output(result), "sub\nparent-exit\n")
}

test "background command sets dollar-bang and wait returns its status" {
  let result = @exec.Shell::default().run_script("echo bg & p=$!; jobs; echo pid=$p; wait $p; echo status=$?; echo done")
  assert_eq(result.status, 0)
  assert_eq(output(result), "[1] Running\techo bg\npid=2\nbg\nstatus=0\ndone\n")
}

test "background wait reports a failing command status and removes the job" {
  let result = @exec.Shell::default().run_script("false & wait $!; echo status=$?; jobs")
  assert_eq(result.status, 0)
  assert_eq(output(result), "status=1\n")
}

test "wait with no arguments completes all background jobs in order" {
  let result = @exec.Shell::default().run_script("echo a & echo b & wait")
  assert_eq(result.status, 0)
  assert_eq(output(result), "a\nb\n")
}

test "kill terminates a pending background job with 128 plus the signal" {
  let result = @exec.Shell::default().run_script("sleep 5 & kill -TERM %1; wait %1; echo status=$?")
  assert_eq(result.status, 0)
  assert_eq(output(result), "status=143\n")
}

test "jobs reports job state after kill and un-waited jobs are reaped at exit" {
  let result = @exec.Shell::default().run_script("touch /tmp/bgfile & kill -TERM $!; jobs; echo late &")
  assert_eq(result.status, 0)
  let text = output(result)
  assert_true(text.contains("[1] Done\ttouch /tmp/bgfile\n"))
  assert_true(text.contains("late\n"))
}

test "un-waited background jobs still complete their VFS side effects" {
  let shell = @exec.Shell::default()
  let result = shell.run_script("echo value > /tmp/bgout &")
  assert_eq(result.status, 0)
  let data = shell.fs.read("/tmp/bgout") catch { _ => abort("missing background side effect") }
  assert_eq(@utf8.decode_lossy(data), "value\n")
}

test "background jobs isolate shell variables from the parent" {
  let result = @exec.Shell::default().run_script("X=parent; X=child echo $X & wait; echo $X")
  assert_eq(result.status, 0)
  assert_eq(output(result), "child\nparent\n")
}

test "trap rejects KILL and STOP because they cannot be caught" {
  let result = @exec.Shell::default().run_script("trap 'echo no' KILL; echo status=$?")
  assert_eq(result.status, 0)
  assert_eq(output(result), "status=1\n")
  assert_true(errors(result).contains("cannot be trapped"))
}
