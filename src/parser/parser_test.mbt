test "parser handles words, quotes, expansions, and assignments" {
  let commands = @parser.parse_program("X=hello echo 'a b' \"c $X\" $(printf d) `printf e`")
  assert_eq(commands.length(), 1)
  match commands[0] {
    @parser.Simple(simple) => {
      assert_eq(simple.assignments.length(), 1)
      assert_eq(simple.assignments[0].name, "X")
      assert_eq(simple.words.length(), 5)
      assert_eq(simple.words[1].parts[0], @parser.WordPart::SingleQuoted("a b"))
      assert_eq(simple.words[2].parts[0], @parser.WordPart::DoubleQuoted([
        @parser.WordPart::Literal("c "),
        @parser.WordPart::Variable("X"),
      ]))
      assert_eq(simple.words[3].parts[0], @parser.WordPart::CommandSubstitution("printf d"))
      assert_eq(simple.words[4].parts[0], @parser.WordPart::CommandSubstitution("printf e"))
    }
    _ => fail("expected simple command")
  }
}

test "parser builds pipelines, and-or lists, and background commands" {
  let commands = @parser.parse_program("echo a | tr a-z A-Z && echo ok || echo no &")
  assert_eq(commands.length(), 1)
  match commands[0] {
    @parser.Background(@parser.AndOr(items)) => {
      assert_eq(items.length(), 3)
      match items[0].1 {
        @parser.Pipeline(parts) => assert_eq(parts.length(), 2)
        _ => fail("expected pipeline")
      }
    }
    _ => fail("expected background and-or")
  }
}

test "parser captures redirections and numeric file descriptors" {
  let commands = @parser.parse_program("echo hi >out 2>err <in")
  match commands[0] {
    @parser.Simple(simple) => {
      assert_eq(simple.redirections.length(), 3)
      assert_eq(simple.redirections[0].op, @parser.Out)
      assert_eq(simple.redirections[1].fd, 2)
      assert_eq(simple.redirections[1].op, @parser.ErrOut)
      assert_eq(simple.redirections[2].op, @parser.In)
    }
    _ => fail("expected simple command")
  }
}

test "parser handles if, for, while, subshell, and function" {
  let if_commands = @parser.parse_program("if true; then echo yes; else echo no; fi")
  match if_commands[0] { @parser.If(_) => (); _ => fail("expected if") }
  let for_commands = @parser.parse_program("for x in a b; do echo $x; done")
  match for_commands[0] { @parser.For(clause) => assert_eq(clause.words.length(), 2); _ => fail("expected for") }
  let while_commands = @parser.parse_program("while false; do echo x; done")
  match while_commands[0] { @parser.While(_) => (); _ => fail("expected while") }
  let group = @parser.parse_program("(echo a); echo b")
  assert_eq(group.length(), 2)
  match group[0] { @parser.Subshell(body) => assert_eq(body.length(), 1); _ => fail("expected subshell") }
  let function = @parser.parse_program("greet() { echo hi; }")
  match function[0] { @parser.Function(name, body) => { assert_eq(name, "greet"); assert_eq(body.length(), 1) }; _ => fail("expected function") }
}

test "parser rejects unterminated quotes with offsets" {
  let _ = @parser.parse_program("echo 'oops") catch { error =>
    {
      match error { @parser.Failure(_, offset) => assert_eq(offset > 0, true) }
      return
    }
  }
  fail("unterminated quote accepted")
}

test "parser distinguishes arithmetic expansion and expanded assignments" {
  let commands = @parser.parse_program("X=$Y echo \"$((2 + 3 * 4))\"")
  match commands[0] {
    @parser.Simple(simple) => {
      assert_eq(simple.assignments.length(), 1)
      assert_eq(simple.assignments[0].name, "X")
      match simple.words[1].parts[0] {
        @parser.DoubleQuoted(parts) => match parts[0] {
          @parser.Arithmetic(body) => assert_eq(body, "2 + 3 * 4")
          _ => fail("expected arithmetic expansion")
        }
        _ => fail("expected double quoted word")
      }
    }
    _ => fail("expected simple command")
  }
}

test "parser stores complete here document body" {
  let commands = @parser.parse_program("cat <<EOF\nhello $X\nEOF\n")
  match commands[0] {
    @parser.Simple(simple) => match simple.redirections[0].target.parts[0] {
      @parser.Literal(body) => assert_eq(body, "hello $X\n")
      _ => fail("expected literal here document body")
    }
    _ => fail("expected simple command")
  }
}

test "parser rejects excessive nesting before recursion" {
  let input = StringBuilder::StringBuilder()
  for _ in 0..<300 { input.write_char('(') }
  input.write_string("echo x")
  for _ in 0..<300 { input.write_char(')') }
  let _ = @parser.parse_program(input.to_string()) catch { error =>
    {
      match error { @parser.Failure(message, _) => assert_eq(message.contains("nesting"), true) }
      return
    }
  }
  fail("excessive nesting accepted")
}

test "complexity validation ignores delimiters inside quotes and comments" {
  let quoted = StringBuilder::StringBuilder()
  quoted.write_string("printf '")
  for _ in 0..<300 { quoted.write_char('(') }
  quoted.write_string("'")
  assert_eq(@parser.parse_program(quoted.to_string()).length(), 1)
  let commented = StringBuilder::StringBuilder()
  commented.write_string("# ")
  for _ in 0..<300 { commented.write_char('{') }
  commented.write_string("\necho ok")
  assert_eq(@parser.parse_program(commented.to_string()).length(), 1)
}

test "parser rejects unmatched closing delimiters without looping" {
  let _ = @parser.parse_program("echo )") catch { _ => return }
  fail("unmatched closing delimiter accepted")
}
