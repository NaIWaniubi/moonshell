fn ast_node(kind : String, label : String, children : Array[Json]) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["kind"] = Json::string(kind)
  fields["label"] = Json::string(label)
  fields["children"] = Json::array(children)
  Json::object(fields)
}

fn word_label(word : @parser.Word) -> String {
  let out = StringBuilder::StringBuilder()
  for part in word.parts {
    match part {
      @parser.WordPart::Literal(text) | @parser.WordPart::SingleQuoted(text) => out.write_string(text)
      @parser.WordPart::DoubleQuoted(parts) => {
        out.write_char('"')
        for inner in parts {
          match inner {
            @parser.WordPart::Literal(text) => out.write_string(text)
            @parser.WordPart::Variable(name) => { out.write_char('$'); out.write_string(name) }
            @parser.WordPart::CommandSubstitution(script) => { out.write_string("$("); out.write_string(script); out.write_char(')') }
            @parser.WordPart::Arithmetic(body) => { out.write_string("$(("); out.write_string(body); out.write_string("))") }
            @parser.WordPart::SingleQuoted(text) => out.write_string(text)
            @parser.WordPart::DoubleQuoted(_) => out.write_string("\"..\"")
          }
        }
        out.write_char('"')
      }
      @parser.WordPart::Variable(name) => { out.write_char('$'); out.write_string(name) }
      @parser.WordPart::CommandSubstitution(script) => { out.write_string("$("); out.write_string(script); out.write_char(')') }
      @parser.WordPart::Arithmetic(body) => { out.write_string("$(("); out.write_string(body); out.write_string("))") }
    }
  }
  out.to_string()
}

fn redir_label(redirection : @parser.Redirection) -> String {
  let op = match redirection.op {
    @parser.RedirOp::In => "<"
    @parser.RedirOp::Out => ">"
    @parser.RedirOp::Append => ">>"
    @parser.RedirOp::HereDoc => "<<"
    @parser.RedirOp::HereDocStrip => "<<-"
    @parser.RedirOp::ErrOut => "2>"
  }
  (if redirection.fd >= 0 && redirection.op != @parser.RedirOp::ErrOut { redirection.fd.to_string() } else { "" }) + op + " " + word_label(redirection.target)
}

fn build_command_tree(command : @parser.Command) -> Json {
  match command {
    @parser.Command::Simple(simple) => {
      let children = simple.redirections.map(fn(redirection) { ast_node("redirect", redir_label(redirection), []) })
      let words = simple.words.map(fn(word) { word_label(word) }).join(" ")
      let assignments = simple.assignments.map(fn(assignment) { assignment.name + "=" + word_label(assignment.value) }).join(" ")
      let label = if assignments == "" { words } else if words == "" { assignments } else { assignments + " " + words }
      ast_node("simple", label, children)
    }
    @parser.Command::Pipeline(commands) => ast_node("pipeline", commands.length().to_string() + " stages", commands.map(fn(inner) { build_command_tree(inner) }))
    @parser.Command::AndOr(items) => {
      let children = items.map(fn(item) {
        let child = build_command_tree(item.1)
        let fields : Map[String, Json] = Map([])
        fields["kind"] = Json::string("andor")
        fields["label"] = Json::string(if item.0 { "&&" } else { "||" })
        fields["children"] = Json::array([child])
        Json::object(fields)
      })
      ast_node("andor", "conditional list", children)
    }
    @parser.Command::Background(inner) => ast_node("background", "&", [build_command_tree(inner)])
    @parser.Command::Not(inner) => ast_node("not", "!", [build_command_tree(inner)])
    @parser.Command::Subshell(commands) => ast_node("subshell", "( ... )", commands.map(fn(inner) { build_command_tree(inner) }))
    @parser.Command::Group(commands) => ast_node("group", "{ ... }", commands.map(fn(inner) { build_command_tree(inner) }))
    @parser.Command::If(clause) => {
      let children : Array[Json] = [ast_node("condition", "if", clause.condition.map(fn(inner) { build_command_tree(inner) }))]
      children.push(ast_node("branch", "then", clause.then_body.map(fn(inner) { build_command_tree(inner) })))
      if clause.else_body.length() > 0 { children.push(ast_node("branch", "else", clause.else_body.map(fn(inner) { build_command_tree(inner) }))) }
      ast_node("if", "conditional", children)
    }
    @parser.Command::For(clause) => {
      let values = clause.words.map(fn(word) { word_label(word) }).join(" ")
      ast_node("for", clause.variable + " in " + values, clause.body.map(fn(inner) { build_command_tree(inner) }))
    }
    @parser.Command::While(clause) => {
      let children : Array[Json] = [ast_node("condition", "while", clause.condition.map(fn(inner) { build_command_tree(inner) }))]
      children.push(ast_node("branch", "do", clause.body.map(fn(inner) { build_command_tree(inner) })))
      ast_node("while", "loop", children)
    }
    @parser.Command::Case(clause) => {
      let children = clause.cases.map(fn(item) { ast_node("case", item.0.join(" | "), item.1.map(fn(inner) { build_command_tree(inner) })) })
      if clause.default.length() > 0 { children.push(ast_node("case", "*", clause.default.map(fn(inner) { build_command_tree(inner) }))) }
      ast_node("case", "case " + word_label(clause.word), children)
    }
    @parser.Command::Function(name, body) => ast_node("function", name + "()", body.map(fn(inner) { build_command_tree(inner) }))
  }
}

fn assign_node_ids(nodes : Array[Json], prefix : String) -> Unit {
  for i in 0..<nodes.length() {
    match nodes[i] {
      Object(fields) => {
        let path = if prefix == "" { i.to_string() } else { prefix + "." + i.to_string() }
        fields["id"] = Json::string("node:" + path)
        match fields.get("children") {
          Some(Array(children)) => assign_node_ids(children, path)
          _ => ()
        }
      }
      _ => ()
    }
  }
}

/// 返回用于 CLI/WASM 可视化的简化 AST 树，节点 id 与执行 trace 共用确定性路径。
pub fn command_tree(commands : Array[@parser.Command]) -> Json {
  let nodes = commands.map(fn(command) { build_command_tree(command) })
  assign_node_ids(nodes, "")
  Json::array(nodes)
}

pub fn command_tree_from_script(input : String) -> Json raise @parser.ParseError {
  command_tree(@parser.parse_program(input))
}
