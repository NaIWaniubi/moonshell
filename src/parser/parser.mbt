pub(all) enum WordPart {
  Literal(String)
  SingleQuoted(String)
  DoubleQuoted(Array[WordPart])
  Variable(String)
  CommandSubstitution(String)
  Arithmetic(String)
} derive(Eq, Debug)

pub(all) struct Word {
  parts : Array[WordPart]
} derive(Eq, Debug)

pub(all) struct Assignment {
  name : String
  value : Word
} derive(Eq, Debug)

pub(all) enum RedirOp {
  In
  Out
  Append
  HereDoc
  HereDocStrip
  ErrOut
} derive(Eq, Debug)

pub(all) struct Redirection {
  fd : Int
  op : RedirOp
  target : Word
} derive(Eq, Debug)

pub(all) struct SimpleCommand {
  assignments : Array[Assignment]
  words : Array[Word]
  redirections : Array[Redirection]
} derive(Eq, Debug)

pub(all) struct IfClause {
  condition : Array[Command]
  then_body : Array[Command]
  else_body : Array[Command]
} derive(Debug)

pub(all) struct ForClause {
  variable : String
  words : Array[Word]
  body : Array[Command]
} derive(Debug)

pub(all) struct WhileClause {
  condition : Array[Command]
  body : Array[Command]
} derive(Debug)

pub(all) struct CaseClause {
  word : Word
  cases : Array[(Array[String], Array[Command])]
  default : Array[Command]
} derive(Debug)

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
} derive(Debug)

pub(all) suberror ParseError {
  Failure(String, Int)
} derive(Eq, Debug)

pub impl Show for ParseError with fn output(self : ParseError, logger : &Logger) -> Unit {
  match self {
    Failure(message, offset) => {
      logger.write_string(message)
      logger.write_string(" at offset ")
      logger.write_string(offset.to_string())
    }
  }
}

pub(all) struct ParseMetrics {
  max_depth : Int
  input_length : Int
} derive(Eq, Debug)

pub(all) struct Parser {
  chars : Array[Char]
  mut pos : Int
  mut depth : Int
  mut max_depth : Int
} derive(Debug)

fn Parser::peek(self : Parser) -> Char {
  if self.pos < self.chars.length() { self.chars[self.pos] } else { '\u{0}' }
}

fn Parser::starts(self : Parser, text : String) -> Bool {
  let expected = text.to_array()
  if self.pos + expected.length() > self.chars.length() { return false }
  for i in 0..<expected.length() { if self.chars[self.pos + i] != expected[i] { return false } }
  true
}

fn Parser::skip_hspace(self : Parser) -> Unit {
  while self.peek() == ' ' || self.peek() == '\t' { self.pos += 1 }
}

fn Parser::skip_newlines(self : Parser) -> Unit {
  while true {
    self.skip_hspace()
    if self.peek() == '#' {
      while self.pos < self.chars.length() && self.peek() != '\n' { self.pos += 1 }
    }
    if self.peek() == '\n' { self.pos += 1 } else { break }
  }
}

fn Parser::error(self : Parser, message : String) -> ParseError {
  ParseError::Failure(message, self.pos)
}

fn Parser::keyword(self : Parser, word : String) -> Bool {
  if !self.starts(word) { return false }
  let after = self.pos + word.to_array().length()
  if after < self.chars.length() {
    let c = self.chars[after]
    let value = c.to_int()
    if (value >= 65 && value <= 90) || (value >= 97 && value <= 122) || (value >= 48 && value <= 57) || c == '_' { return false }
  }
  true
}

fn Parser::accept_keyword(self : Parser, word : String) -> Bool {
  if self.keyword(word) { self.pos += word.to_array().length(); true } else { false }
}

fn Parser::expect_keyword(self : Parser, word : String) -> Unit raise ParseError {
  if !self.accept_keyword(word) { raise self.error("expected " + word) }
}

fn Parser::at_command_end(self : Parser) -> Bool {
  let c = self.peek()
  c == '\u{0}' || c == '\n' || c == ';' || c == '&' || c == '|' || c == ')' || c == '}'
}

fn Parser::read_until(self : Parser, _closer : Char) -> String raise ParseError {
  let out : Array[Char] = []
  let mut depth = 1
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c == '\\' && self.pos + 1 < self.chars.length() {
      out.push(c)
      out.push(self.chars[self.pos + 1])
      self.pos += 2
      continue
    }
    if c == '(' { depth += 1 }
    if c == ')' {
      depth -= 1
      if depth == 0 {
        self.pos += 1
        return chars_to_string(out)
      }
    }
    out.push(c)
    self.pos += 1
  }
  raise self.error("unterminated command substitution")
}

fn Parser::read_braced(self : Parser) -> String raise ParseError {
  let out : Array[Char] = []
  let mut depth = 1
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c == '\\' && self.pos + 1 < self.chars.length() {
      out.push(c)
      out.push(self.chars[self.pos + 1])
      self.pos += 2
      continue
    }
    if c == '{' { depth += 1 }
    if c == '}' {
      depth -= 1
      if depth == 0 {
        self.pos += 1
        return chars_to_string(out)
      }
    }
    out.push(c)
    self.pos += 1
  }
  raise self.error("unterminated parameter expansion")
}

fn Parser::read_backtick(self : Parser) -> String raise ParseError {
  let out : Array[Char] = []
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c == '`' { self.pos += 1; return chars_to_string(out) }
    if c == '\\' && self.pos + 1 < self.chars.length() && self.chars[self.pos + 1] == '`' {
      out.push('`')
      self.pos += 2
    } else {
      out.push(c)
      self.pos += 1
    }
  }
  raise self.error("unterminated backtick substitution")
}

fn Parser::read_double(self : Parser) -> Array[WordPart] raise ParseError {
  let parts : Array[WordPart] = []
  let literal : Array[Char] = []
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c == '"' {
      self.pos += 1
      if literal.length() > 0 { parts.push(WordPart::Literal(chars_to_string(literal))); literal.clear() }
      return parts
    }
    if c == '\\' && self.pos + 1 < self.chars.length() {
      let next = self.chars[self.pos + 1]
      if next == '$' || next == '`' || next == '"' || next == '\\' || next == '\n' {
        if next != '\n' { literal.push(next) }
        self.pos += 2
        continue
      }
    }
    if c == '$' {
      if literal.length() > 0 { parts.push(WordPart::Literal(chars_to_string(literal))); literal.clear() }
      parts.push(self.read_expansion(false))
    } else if c == '`' {
      if literal.length() > 0 { parts.push(WordPart::Literal(chars_to_string(literal))); literal.clear() }
      self.pos += 1
      parts.push(WordPart::CommandSubstitution(self.read_backtick()))
    } else {
      literal.push(c)
      self.pos += 1
    }
  }
  raise self.error("unterminated double quote")
}

fn Parser::read_arithmetic(self : Parser) -> WordPart raise ParseError {
  let out : Array[Char] = []
  while self.pos < self.chars.length() {
    if self.chars[self.pos] == ')' && self.pos + 1 < self.chars.length() && self.chars[self.pos + 1] == ')' {
      self.pos += 2
      return WordPart::Arithmetic(chars_to_string(out))
    }
    out.push(self.chars[self.pos])
    self.pos += 1
  }
  raise self.error("unterminated arithmetic expansion")
}

fn Parser::read_expansion(self : Parser, _allow_braces : Bool) -> WordPart raise ParseError {
  self.pos += 1
  let c = self.peek()
  if c == '{' {
    self.pos += 1
    let body = self.read_braced()
    WordPart::Variable(body)
  } else if c == '(' {
    if self.pos + 1 < self.chars.length() && self.chars[self.pos + 1] == '(' {
      self.pos += 2
      return self.read_arithmetic()
    }
    self.pos += 1
    WordPart::CommandSubstitution(self.read_until(')'))
  } else if c == '?' || c == '#' || c == '$' || c == '!' || c == '*' || c == '@' {
    self.pos += 1
    WordPart::Variable(c.to_string())
  } else if (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_' {
    let start = self.pos
    while self.pos < self.chars.length() {
      let value = self.chars[self.pos].to_int()
      if (value >= 48 && value <= 57) || (value >= 65 && value <= 90) || (value >= 97 && value <= 122) || self.chars[self.pos] == '_' { self.pos += 1 } else { break }
    }
    WordPart::Variable(chars_to_string(self.chars[start:self.pos]))
  } else if c == '[' {
    self.pos += 1
    let start = self.pos
    while self.pos < self.chars.length() && self.chars[self.pos] != ']' { self.pos += 1 }
    if self.pos >= self.chars.length() { raise self.error("unterminated arithmetic expansion") }
    let body = chars_to_string(self.chars[start:self.pos])
    self.pos += 1
    WordPart::Arithmetic(body)
  } else {
    WordPart::Variable(c.to_string())
  }
}

fn Parser::word(self : Parser) -> Word raise ParseError {
  let parts : Array[WordPart] = []
  let literal : Array[Char] = []
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c == ' ' || c == '\t' || c == '\n' || c == ';' || c == '&' || c == '|' || c == '(' || c == ')' || c == '<' || c == '>' { break }
    if c == '\'' {
      if literal.length() > 0 { parts.push(WordPart::Literal(chars_to_string(literal))); literal.clear() }
      self.pos += 1
      let start = self.pos
      while self.pos < self.chars.length() && self.chars[self.pos] != '\'' { self.pos += 1 }
      if self.pos >= self.chars.length() { raise self.error("unterminated single quote") }
      parts.push(WordPart::SingleQuoted(chars_to_string(self.chars[start:self.pos])))
      self.pos += 1
    } else if c == '"' {
      if literal.length() > 0 { parts.push(WordPart::Literal(chars_to_string(literal))); literal.clear() }
      self.pos += 1
      parts.push(WordPart::DoubleQuoted(self.read_double()))
    } else if c == '\\' {
      if self.pos + 1 >= self.chars.length() { raise self.error("trailing backslash") }
      if literal.length() > 0 { parts.push(WordPart::Literal(chars_to_string(literal))); literal.clear() }
      parts.push(WordPart::SingleQuoted(self.chars[self.pos + 1].to_string()))
      self.pos += 2
    } else if c == '$' {
      if literal.length() > 0 { parts.push(WordPart::Literal(chars_to_string(literal))); literal.clear() }
      parts.push(self.read_expansion(true))
    } else if c == '`' {
      if literal.length() > 0 { parts.push(WordPart::Literal(chars_to_string(literal))); literal.clear() }
      self.pos += 1
      parts.push(WordPart::CommandSubstitution(self.read_backtick()))
    } else {
      literal.push(c)
      self.pos += 1
    }
  }
  if literal.length() > 0 { parts.push(WordPart::Literal(chars_to_string(literal))); literal.clear() }
  if parts.length() == 0 { raise self.error("expected word") }
  Word::{ parts }
}

fn Parser::redirection(self : Parser) -> Redirection raise ParseError {
  let mut fd = -1
  let start = self.pos
  while self.pos < self.chars.length() && self.chars[self.pos] >= '0' && self.chars[self.pos] <= '9' { self.pos += 1 }
  if self.pos < self.chars.length() && (self.chars[self.pos] == '<' || self.chars[self.pos] == '>') {
    fd = @string.parse_int(chars_to_string(self.chars[start:self.pos])) catch { _ => -1 }
  } else {
    self.pos = start
  }
  let c = self.chars[self.pos]
  self.pos += 1
  let op = match c {
    '<' => if self.peek() == '<' {
      self.pos += 1
      if self.peek() == '-' { self.pos += 1; RedirOp::HereDocStrip } else { RedirOp::HereDoc }
    } else { RedirOp::In }
    '>' => if self.peek() == '>' { self.pos += 1; RedirOp::Append } else { RedirOp::Out }
    _ => raise self.error("invalid redirection")
  }
  let op = if fd == 2 && op == Out { RedirOp::ErrOut } else { op }
  self.skip_hspace()
  let target = self.word()
  Redirection::{ fd, op, target }
}

fn Parser::collect_heredoc(self : Parser, delimiter : String, strip_tabs : Bool) -> String raise ParseError {
  if self.peek() == '\r' { self.pos += 1 }
  if self.peek() == '\n' { self.pos += 1 }
  let out = StringBuilder::StringBuilder()
  while self.pos < self.chars.length() {
    let start = self.pos
    while self.pos < self.chars.length() && self.chars[self.pos] != '\n' { self.pos += 1 }
    let mut line = self.chars[start:self.pos].to_owned()
    let had_newline = self.pos < self.chars.length()
    if had_newline { self.pos += 1 }
    if strip_tabs {
      let mut first = 0
      while first < line.length() && line[first] == '\t' { first += 1 }
      line = line[first:].to_owned()
    }
    if chars_to_string(line) == delimiter {
      if had_newline { self.pos -= 1 }
      return out.to_string()
    }
    out.write_string(chars_to_string(line))
    out.write_char('\n')
  }
  raise self.error("unterminated here document")
}

fn heredoc_delimiter(word : Word) -> String? {
  match word.parts {
    [WordPart::Literal(text)] => Some(text)
    [WordPart::SingleQuoted(text)] => Some(text)
    _ => None
  }
}

fn assignment_word(word : Word) -> (String, Word)? {
  let value_parts : Array[WordPart] = []
  let mut name = ""
  let mut found = false
  for part in word.parts {
    match part {
      WordPart::Literal(text) if !found => {
        match text.split_once("=") {
          Some((candidate, value)) => {
            let candidate = candidate.to_owned()
            if !is_assignment(candidate + "=") { return None }
            name = candidate
            found = true
            let value = value.to_owned()
            if value != "" { value_parts.push(WordPart::Literal(value)) }
          }
          None => return None
        }
      }
      _ => {
        if !found { return None }
        value_parts.push(part)
      }
    }
  }
  if found { Some((name, Word::{ parts: value_parts })) } else { None }
}

fn Parser::simple(self : Parser) -> SimpleCommand raise ParseError {
  let assignments : Array[Assignment] = []
  let words : Array[Word] = []
  let redirections : Array[Redirection] = []
  while self.pos < self.chars.length() && !self.at_command_end() {
    self.skip_hspace()
    if self.at_command_end() { break }
    if self.peek() == '<' || self.peek() == '>' || (self.peek() >= '0' && self.peek() <= '9' && self.pos + 1 < self.chars.length() && (self.chars[self.pos + 1] == '<' || self.chars[self.pos + 1] == '>')) {
      redirections.push(self.redirection())
      continue
    }
    let saved = self.pos
    let word = self.word()
    if words.length() == 0 {
      match assignment_word(word) {
        Some((name, value)) => assignments.push(Assignment::{ name, value })
        None => words.push(word)
      }
    } else {
      words.push(word)
    }
    if self.pos == saved { raise self.error("parser made no progress") }
  }
  let mut index = 0
  while index < redirections.length() {
    let redirection = redirections[index]
    match redirection.op {
      HereDoc | HereDocStrip => {
        match heredoc_delimiter(redirection.target) {
          Some(delimiter) => {
            let body = self.collect_heredoc(delimiter, redirection.op == HereDocStrip)
            redirections[index] = Redirection::{ fd: redirection.fd, op: redirection.op, target: Word::{ parts: [WordPart::Literal(body)] } }
          }
          None => raise self.error("invalid here document delimiter")
        }
      }
      _ => ()
    }
    index += 1
  }
  SimpleCommand::{ assignments, words, redirections }
}

fn is_assignment(text : String) -> Bool {
  let chars = text.to_array()
  if chars.length() == 0 || !((chars[0] >= 'A' && chars[0] <= 'Z') || (chars[0] >= 'a' && chars[0] <= 'z') || chars[0] == '_') { return false }
  for c in chars {
    if c == '=' { return true }
    let value = c.to_int()
    if !((value >= 65 && value <= 90) || (value >= 97 && value <= 122) || (value >= 48 && value <= 57) || c == '_') { return false }
  }
  false
}

fn Parser::pipeline(self : Parser) -> Command raise ParseError {
  let mut negate = false
  if self.accept_keyword("!") { negate = true }
  let commands = [self.command()]
  while self.peek() == '|' && !self.starts("||") {
    self.pos += 1
    self.skip_newlines()
    commands.push(self.command())
  }
  let mut result = if commands.length() == 1 { commands[0] } else { Command::Pipeline(commands) }
  if negate { result = Command::Not(result) }
  result
}

fn Parser::and_or(self : Parser) -> Command raise ParseError {
  let items : Array[(Bool, Command)] = [(false, self.pipeline())]
  while true {
    if self.starts("&&") {
      self.pos += 2
      self.skip_newlines()
      items.push((true, self.pipeline()))
    } else if self.starts("||") {
      self.pos += 2
      self.skip_newlines()
      items.push((false, self.pipeline()))
    } else {
      break
    }
  }
  if items.length() == 1 { items[0].1 } else { Command::AndOr(items) }
}

fn Parser::list_until(self : Parser, stops : Array[String]) -> Array[Command] raise ParseError {
  let commands : Array[Command] = []
  while self.pos < self.chars.length() {
    let iteration_start = self.pos
    self.skip_newlines()
    if self.pos >= self.chars.length() { break }
    let mut stopped = false
    for stop in stops { if self.keyword(stop) || (stop == "}" && self.peek() == '}') { stopped = true; break } }
    if stopped { break }
    commands.push(self.and_or())
    if self.starts(";;") { break }
    let mut background = false
    if self.peek() == '&' && !self.starts("&&") {
      self.pos += 1
      let last = commands.pop().unwrap()
      commands.push(Command::Background(last))
      background = true
    }
    if background {
      // `&` is itself a list terminator in POSIX shell grammar.
    } else if self.peek() == ';' { self.pos += 1 }
    else if self.peek() == '\n' { self.pos += 1 }
    else if self.pos < self.chars.length() && !self.keyword("then") && !self.keyword("do") && !self.keyword("else") && !self.keyword("elif") && !self.keyword("fi") && !self.keyword("done") && !self.keyword("esac") && self.peek() != '}' && self.peek() != ')' {
      raise self.error("expected command separator")
    }
    if self.pos == iteration_start { raise self.error("parser made no progress") }
  }
  commands
}

fn Parser::if_command(self : Parser) -> Command raise ParseError {
  self.expect_keyword("if")
  self.if_after_keyword()
}

fn Parser::if_after_keyword(self : Parser) -> Command raise ParseError {
  let condition = self.list_until(["then"])
  self.expect_keyword("then")
  let then_body = self.list_until(["else", "elif", "fi"])
  let mut nested_consumed_fi = false
  let else_body = if self.accept_keyword("else") {
    self.list_until(["fi"])
  } else if self.accept_keyword("elif") {
    nested_consumed_fi = true
    [self.if_after_keyword()]
  } else {
    []
  }
  if !nested_consumed_fi { self.expect_keyword("fi") }
  Command::If(IfClause::{ condition, then_body, else_body })
}

fn Parser::while_command(self : Parser) -> Command raise ParseError {
  self.expect_keyword("while")
  let condition = self.list_until(["do"])
  self.expect_keyword("do")
  let body = self.list_until(["done"])
  self.expect_keyword("done")
  Command::While(WhileClause::{ condition, body })
}

fn Parser::for_command(self : Parser) -> Command raise ParseError {
  self.expect_keyword("for")
  self.skip_hspace()
  let variable = self.identifier()
  self.skip_hspace()
  let words : Array[Word] = []
  if self.accept_keyword("in") {
    while self.pos < self.chars.length() && self.peek() != '\n' && self.peek() != ';' && self.peek() != '\u{0}' {
      self.skip_hspace()
      if self.peek() == '\n' || self.peek() == ';' { break }
      words.push(self.word())
    }
  }
  if self.peek() == ';' { self.pos += 1 }
  self.skip_newlines()
  self.expect_keyword("do")
  let body = self.list_until(["done"])
  self.expect_keyword("done")
  Command::For(ForClause::{ variable, words, body })
}

fn Parser::identifier(self : Parser) -> String raise ParseError {
  self.skip_hspace()
  let out : Array[Char] = []
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    let value = c.to_int()
    if (value >= 65 && value <= 90) || (value >= 97 && value <= 122) || (value >= 48 && value <= 57) || c == '_' { out.push(c); self.pos += 1 } else { break }
  }
  if out.length() == 0 { raise self.error("expected identifier") }
  chars_to_string(out)
}

fn Parser::case_command(self : Parser) -> Command raise ParseError {
  self.expect_keyword("case")
  self.skip_hspace()
  let word = self.word()
  self.skip_newlines()
  self.expect_keyword("in")
  self.skip_newlines()
  let cases : Array[(Array[String], Array[Command])] = []
  let mut default : Array[Command] = []
  while self.pos < self.chars.length() && !self.keyword("esac") {
    if self.accept_keyword("esac") { break }
    let is_default = self.accept_keyword("*")
    let patterns : Array[String] = [if is_default { "*" } else { self.case_pattern() }]
    if !is_default {
      while self.accept('|') { patterns.push(self.case_pattern()) }
    }
    self.expect(')', "expected ) in case")
    self.skip_newlines()
    let body = self.list_until([";;"])
    if self.accept(';') { self.expect(';', "expected ;;") }
    if is_default { default = body } else { cases.push((patterns, body)) }
    self.skip_newlines()
  }
  self.expect_keyword("esac")
  Command::Case(CaseClause::{ word, cases, default })
}

fn Parser::case_pattern(self : Parser) -> String {
  let out : Array[Char] = []
  while self.pos < self.chars.length() && self.chars[self.pos] != ')' && self.chars[self.pos] != '|' {
    let c = self.chars[self.pos]
    if c == '\\' && self.pos + 1 < self.chars.length() {
      out.push(self.chars[self.pos + 1])
      self.pos += 2
    } else {
      out.push(c)
      self.pos += 1
    }
  }
  chars_to_string(out)
}

fn Parser::accept(self : Parser, c : Char) -> Bool {
  if self.peek() == c { self.pos += 1; true } else { false }
}

fn Parser::expect(self : Parser, c : Char, message : String) -> Unit raise ParseError {
  if !self.accept(c) { raise self.error(message) }
}

fn Parser::group(self : Parser) -> Command raise ParseError {
  self.expect('{', "expected {")
  let body = self.list_until(["}"])
  self.expect('}', "expected }")
  Command::Group(body)
}

fn Parser::subshell(self : Parser) -> Command raise ParseError {
  self.expect('(', "expected (")
  let body = self.list_until([")"])
  self.expect(')', "expected )")
  Command::Subshell(body)
}

fn Parser::function(self : Parser) -> Command raise ParseError {
  let name = self.identifier()
  self.skip_hspace()
  if self.peek() == '(' { self.pos += 1; self.skip_hspace(); self.expect(')', "expected )") }
  self.skip_newlines()
  let body = self.group()
  match body { Command::Group(commands) => Command::Function(name, commands); _ => body }
}

fn Parser::command(self : Parser) -> Command raise ParseError {
  if self.depth >= 256 { raise self.error("command nesting too deep") }
  self.depth += 1
  if self.depth > self.max_depth { self.max_depth = self.depth }
  let result = self.command_inner()
  self.depth -= 1
  result
}

fn Parser::command_inner(self : Parser) -> Command raise ParseError {
  self.skip_hspace()
  if self.peek() == '(' { return self.subshell() }
  if self.peek() == '{' { return self.group() }
  if self.keyword("if") { return self.if_command() }
  if self.keyword("while") { return self.while_command() }
  if self.keyword("for") { return self.for_command() }
  if self.keyword("case") { return self.case_command() }
  if self.keyword("function") { self.pos += 8; return self.function() }
  let saved = self.pos
  let first = self.peek()
  let value = first.to_int()
  if (value >= 65 && value <= 90) || (value >= 97 && value <= 122) || first == '_' {
    let _ = self.identifier()
    self.skip_hspace()
    if self.peek() == '(' {
      self.pos = saved
      return self.function()
    }
    self.pos = saved
  }
  Command::Simple(self.simple())
}

fn validate_complexity(input : String) -> ParseMetrics raise ParseError {
  let chars = input.to_array()
  if chars.length() > 1_000_000 { raise ParseError::Failure("input exceeds 1000000 characters", 0) }
  let mut depth = 0
  let mut max_depth = 0
  let mut index = 0
  let mut single_quoted = false
  let mut double_quoted = false
  let mut backtick_quoted = false
  let mut arithmetic_mode = 0
  let mut arithmetic_depth = 0
  while index < chars.length() {
    let c = chars[index]
    if arithmetic_mode == 1 {
      if c == '(' {
        arithmetic_depth += 1
        if arithmetic_depth > 256 { raise ParseError::Failure("arithmetic nesting depth exceeds 256", index) }
        if arithmetic_depth > max_depth { max_depth = arithmetic_depth }
      } else if c == ')' {
        arithmetic_depth = (arithmetic_depth - 1).max(0)
      } else if c == ']' {
        arithmetic_mode = 0
        arithmetic_depth = 0
      }
      index += 1
      continue
    }
    if arithmetic_mode == 2 {
      if c == '(' {
        arithmetic_depth += 1
        if arithmetic_depth > 256 { raise ParseError::Failure("arithmetic nesting depth exceeds 256", index) }
        if arithmetic_depth > max_depth { max_depth = arithmetic_depth }
      } else if c == ')' {
        if arithmetic_depth == 0 && index + 1 < chars.length() && chars[index + 1] == ')' {
          arithmetic_mode = 0
          index += 2
          continue
        }
        arithmetic_depth = (arithmetic_depth - 1).max(0)
      }
      index += 1
      continue
    }
    if c == '$' && index + 1 < chars.length() && chars[index + 1] == '[' {
      arithmetic_mode = 1
      arithmetic_depth = 0
      index += 2
      continue
    }
    if c == '$' && index + 2 < chars.length() && chars[index + 1] == '(' && chars[index + 2] == '(' {
      arithmetic_mode = 2
      arithmetic_depth = 0
      index += 3
      continue
    }
    if single_quoted {
      if c == '\'' { single_quoted = false }
      index += 1
      continue
    }
    if double_quoted {
      if c == '\\' { index += 2; continue }
      if c == '"' { double_quoted = false }
      index += 1
      continue
    }
    if backtick_quoted {
      if c == '\\' { index += 2; continue }
      if c == '`' { backtick_quoted = false }
      index += 1
      continue
    }
    if c == '\\' { index += 2; continue }
    if c == '\'' { single_quoted = true; index += 1; continue }
    if c == '"' { double_quoted = true; index += 1; continue }
    if c == '`' { backtick_quoted = true; index += 1; continue }
    if c == '#' && (index == 0 || chars[index - 1] == ' ' || chars[index - 1] == '\t' || chars[index - 1] == '\n') {
      while index < chars.length() && chars[index] != '\n' { index += 1 }
      continue
    }
    if c == '(' || c == '{' || c == '[' {
      depth += 1
      if depth > max_depth { max_depth = depth }
    } else if c == ')' || c == '}' || c == ']' {
      depth = (depth - 1).max(0)
    }
    index += 1
  }
  { max_depth, input_length: chars.length() }
}

pub fn parse_program_with_metrics(input : String) -> (Array[Command], ParseMetrics) raise ParseError {
  let metrics = validate_complexity(input)
  let parser = Parser::{ chars: input.to_array(), pos: 0, depth: 0, max_depth: 0 }
  parser.skip_newlines()
  if parser.pos >= parser.chars.length() { return ([], metrics) }
  let commands = parser.list_until([])
  parser.skip_newlines()
  if parser.pos != parser.chars.length() { raise parser.error("unexpected token") }
  (commands, { max_depth: parser.max_depth.max(metrics.max_depth), input_length: metrics.input_length })
}

pub fn parse_program(input : String) -> Array[Command] raise ParseError {
  let (commands, _) = parse_program_with_metrics(input)
  commands
}

fn chars_to_string(chars : ArrayView[Char]) -> String {
  let out = StringBuilder::StringBuilder()
  out.write_iter(chars.iter())
  out.to_string()
}

pub extend WordPart with Eq::{equal, not_equal}
pub extend WordPart with @debug.Debug::{to_repr}
pub extend Word with Eq::{equal, not_equal}
pub extend Word with @debug.Debug::{to_repr}
pub extend Assignment with Eq::{equal, not_equal}
pub extend Assignment with @debug.Debug::{to_repr}
pub extend RedirOp with Eq::{equal, not_equal}
pub extend RedirOp with @debug.Debug::{to_repr}
pub extend Redirection with Eq::{equal, not_equal}
pub extend Redirection with @debug.Debug::{to_repr}
pub extend SimpleCommand with Eq::{equal, not_equal}
pub extend SimpleCommand with @debug.Debug::{to_repr}
pub extend IfClause with @debug.Debug::{to_repr}
pub extend ForClause with @debug.Debug::{to_repr}
pub extend WhileClause with @debug.Debug::{to_repr}
pub extend CaseClause with @debug.Debug::{to_repr}
pub extend Command with @debug.Debug::{to_repr}
pub extend ParseMetrics with Eq::{equal, not_equal}
pub extend ParseMetrics with @debug.Debug::{to_repr}
pub extend ParseError with Eq::{equal, not_equal}
pub extend ParseError with @debug.Debug::{to_repr}
pub extend ParseError with Show::{to_string, output}
pub extend Parser with @debug.Debug::{to_repr}
