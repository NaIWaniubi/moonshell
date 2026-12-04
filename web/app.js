import { createRuntime } from "./runtime.js";
import { budgetPresets, createReplayState, seekReplay } from "./replay.js";

const examples = {
  pipeline: `printf 'alpha\\nbeta\\ngamma\\n' | while read line; do
  echo "[$line]"
done`,
  flow: `i=0
while test $i -lt 3; do
  echo "i=$i"
  i=$((i + 1))
done
if false; then
  echo bad
elif true; then
  echo branch
fi
f() {
  echo before
  return 3
  echo after
}
f
echo "status=$?"`,
  vfs: `mkdir /work
touch /work/input.txt
printf 'alpha\\nbeta\\n' > /work/input.txt
cat <<EOF
pipeline demo
EOF
cat /work/input.txt
ls /work`,
  budget: budgetPresets.commands.script,
  expand: `X=MoonShell
Y="$X WASM"
Z=$(printf sub)
printf '%s|%s|%s|%s\\n' "$Y" "$Z" "\${MISSING:-fallback}" "$((2 + 3 * 4))"`,
};

const $ = (selector) => document.querySelector(selector);
const script = $("#script");
const status = $("#status");
const stdout = $("#stdout");
const stderr = $("#stderr");
const trace = $("#trace");
const jsonView = $("#json");
const astView = $("#ast");
const pipelineView = $("#pipeline");
const vfsView = $("#vfs");
const prev = $("#prev");
const play = $("#play");
const next = $("#next");
const speed = $("#speed");
const terminationReasonLabels = {
  "": "正常结束",
  input: "输入错误",
  parse: "解析嵌套预算",
  command: "命令预算",
  output: "输出预算",
  recursion: "函数递归预算",
};

let report = null;
let replay = null;
let running = false;
let wasmModule = null;
let timer = null;
let eventRows = [];
let astRows = new Map();
let stageRows = [];

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function setExample(name) {
  script.value = examples[name];
  $("#maxCommands").value = name === "budget" ? String(budgetPresets.commands.maxCommands) : "10000";
  $("#maxOutputBytes").value = name === "budget" ? String(budgetPresets.commands.maxOutputBytes) : "1048576";
}

function setTab(name) {
  document.querySelectorAll(".tab").forEach((tab) => tab.classList.toggle("active", tab.dataset.tab === name));
  document.querySelectorAll(".tab-panel").forEach((panel) => panel.classList.toggle("active", panel.dataset.panel === name));
}

function renderTrace(events, interactive) {
  trace.replaceChildren();
  eventRows = [];
  if (!events.length) {
    trace.append(el("div", "narrative", "没有 trace 事件。"));
    return;
  }
  events.forEach((event, index) => {
    const row = el("button", "event");
    row.type = "button";
    row.disabled = !interactive;
    row.dataset.index = String(index);
    row.append(el("span", `event-kind ${event.kind}`, `${event.sequence ?? index + 1} · ${event.kind}`));
    row.append(el("span", "event-detail", event.detail || "—"));
    row.append(el("span", `event-status ${event.status === 0 ? "" : "bad"}`, String(event.status)));
    if (interactive) row.addEventListener("click", () => { pause(); seek(index); });
    trace.append(row);
    eventRows.push(row);
  });
}

function renderAst(nodes) {
  astView.replaceChildren();
  astRows = new Map();
  let count = 0;
  function visit(node, container) {
    count += 1;
    const row = el("div", `ast-node ${node.kind}`, "");
    if (node.id) {
      row.dataset.nodeId = node.id;
      astRows.set(node.id, row);
    }
    const meta = el("div", "ast-meta");
    meta.append(el("span", "ast-kind", node.kind));
    meta.append(el("span", "ast-label", node.label || "—"));
    row.append(meta);
    for (const child of node.children || []) visit(child, row);
    container.append(row);
  }
  for (const node of nodes || []) visit(node, astView);
  $("#ast-count").textContent = String(count);
  if (!count) astView.append(el("div", "narrative", "没有 AST 节点。"));
}

function renderPipeline(events) {
  pipelineView.replaceChildren();
  const stages = events.filter((event) => event.kind === "pipeline");
  stageRows = stages.map((stage) => {
    const card = el("div", "stage");
    card.append(el("b", "", stage.detail.split(":")[0]));
    card.append(el("span", "", stage.detail.split(":").slice(1).join(":").trim() || "stage"));
    pipelineView.append(card);
    return card;
  });
  $("#pipeline-count").textContent = String(stages.length);
  if (!stages.length) pipelineView.append(el("div", "narrative", "当前脚本没有管道。选择“管道回放”查看阶段隔离。"));
}

function renderVfs(fs, changes = []) {
  vfsView.replaceChildren();
  const files = Object.entries(fs?.files || {}).sort(([a], [b]) => a.localeCompare(b));
  const changed = new Set(changes.map((change) => change.path));
  $("#vfs-count").textContent = String(files.length);
  if (!files.length) {
    vfsView.append(el("div", "narrative", "虚拟文件系统为空。"));
    return;
  }
  for (const [path, text] of files) {
    const row = el("div", `vfs-file${changed.has(path) ? " changed" : ""}`);
    row.append(el("span", "", path));
    row.append(el("span", "", `${new TextEncoder().encode(text).length} B`));
    vfsView.append(row);
  }
}

function renderMetrics(metrics) {
  $("#metric-time").textContent = metrics?.elapsed_us === undefined ? "—" : metrics.elapsed_us.toFixed(1);
  $("#metric-commands").textContent = metrics?.commands_run ?? "—";
  $("#metric-output").textContent = metrics?.output_bytes ?? "—";
  $("#metric-trace").textContent = report?.trace?.length ?? "—";
}

function renderBudget(name, value) {
  const item = $(`#budget-${name}-item`);
  const label = $(`#budget-${name}`);
  const bar = $(`#budget-${name}-bar`);
  if (!value) {
    label.textContent = "—";
    bar.style.width = "0%";
    item.classList.remove("exceeded");
    return;
  }
  label.textContent = `${value.used} / ${value.limit}`;
  bar.style.width = `${Math.min(100, (value.used / value.limit) * 100)}%`;
  item.classList.toggle("exceeded", value.used > value.limit);
}

function renderTermination(reason) {
  $("#termination").replaceChildren(document.createTextNode("终止原因："));
  $("#termination").append(el("b", "", terminationReasonLabels[reason] || reason || "正常结束"));
}

function updatePlayback() {
  if (!report) return;
  if (replay?.legacy) {
    stdout.textContent = report.stdout || "（无输出）";
    stderr.textContent = report.stderr || "（无错误输出）";
    renderVfs(report.fs || {});
    renderBudget("commands", report.budgets?.commands);
    renderBudget("output", report.budgets?.output);
    renderBudget("recursion", report.budgets?.recursion);
    renderBudget("parse", report.budgets?.parse);
    renderTermination(report.terminationReason);
    $("#playback-position").textContent = "旧协议：仅最终结果";
    return;
  }
  const current = replay.current;
  const emptyRun = replay.events.length === 0;
  stdout.textContent = emptyRun ? (report.stdout || "（无 stdout）") : (replay.snapshot.stdout || "（当前事件后无 stdout）");
  stderr.textContent = emptyRun ? (report.stderr || "（当前事件后无 stderr）") : (replay.snapshot.stderr || "（当前事件后无 stderr）");
  renderVfs(emptyRun ? (report.fs || replay.snapshot.fs) : replay.snapshot.fs, current?.vfsChanges || []);
  const budgets = current?.budgets || report.budgets;
  renderBudget("commands", budgets?.commands);
  renderBudget("output", budgets?.output);
  renderBudget("recursion", budgets?.recursion);
  renderBudget("parse", budgets?.parse);
  renderTermination(current?.terminationReason || report.terminationReason);
  eventRows.forEach((row, index) => {
    const active = index === replay.index;
    row.classList.toggle("active", active);
    if (active) row.setAttribute("aria-current", "step"); else row.removeAttribute("aria-current");
  });
  astRows.forEach((row, id) => row.classList.toggle("active", id === current?.nodeId));
  const stageMatch = current?.stage?.match(/pipeline:(\d+)\/(\d+)/);
  stageRows.forEach((row, index) => row.classList.toggle("active", Boolean(stageMatch && index === Number(stageMatch[1]) - 1)));
  $("#playback-position").textContent = replay.index < 0 ? `初始快照 · 0 / ${replay.events.length}` : `事件 ${replay.index + 1} / ${replay.events.length}`;
  prev.disabled = replay.index < 0;
  next.disabled = replay.index >= replay.events.length - 1;
  play.disabled = replay.events.length === 0;
  play.textContent = timer ? "暂停" : "播放";
  status.textContent = `回放 ${replay.index + 1}/${replay.events.length} · 退出码 ${report.status}`;
}

function seek(index) {
  if (!replay || replay.legacy) return;
  seekReplay(replay, index);
  updatePlayback();
}

function pause() {
  if (timer) clearTimeout(timer);
  timer = null;
  if (replay) updatePlayback();
}

function tick() {
  if (!replay || replay.legacy) return;
  if (replay.index >= replay.events.length - 1) { pause(); return; }
  seek(replay.index + 1);
  timer = setTimeout(tick, 700 / Number(speed.value));
}

function startPlayback() {
  if (!replay || replay.legacy || !replay.events.length) return;
  if (timer) { pause(); return; }
  if (replay.index >= replay.events.length - 1) seek(-1);
  play.textContent = "暂停";
  timer = setTimeout(tick, 700 / Number(speed.value));
}

async function run() {
  if (running) return;
  pause();
  running = true;
  document.body.classList.add("running");
  $("#run").disabled = true;
  status.textContent = "执行中";
  await new Promise((resolve) => setTimeout(resolve, 20));
  try {
    if (!wasmModule) wasmModule = await WebAssembly.compile(await (await fetch("./main.wasm")).arrayBuffer());
    const runtime = createRuntime(wasmModule);
    const payload = JSON.stringify({
      script: script.value,
      vfs: { files: { "note.txt": "你好，MoonShell\n" } },
      maxCommands: Number($("#maxCommands").value),
      maxOutputBytes: Number($("#maxOutputBytes").value),
    });
    const result = runtime.run(["moonshell-web", payload]);
    if (result.stderr) throw new Error(result.stderr);
    report = JSON.parse(result.stdout);
    replay = createReplayState(report);
    renderMetrics(report.metrics || {});
    renderAst(report.ast || []);
    renderPipeline(report.trace || []);
    renderTrace(report.trace || [], !replay.legacy);
    jsonView.textContent = JSON.stringify(report, null, 2);
    if (replay.legacy) {
      prev.disabled = next.disabled = play.disabled = true;
      status.textContent = `旧协议 · 退出码 ${report.status}`;
      updatePlayback();
    } else {
      seek(-1);
    }
  } catch (error) {
    status.textContent = "错误";
    stdout.textContent = String(error);
    stderr.textContent = "WASM 核心没有返回可解析的报告。";
    stdout.classList.add("error");
  } finally {
    running = false;
    document.body.classList.remove("running");
    $("#run").disabled = false;
  }
}

function reset() {
  pause();
  report = null;
  replay = null;
  status.textContent = "就绪";
  stdout.textContent = stderr.textContent = "等待运行";
  stdout.classList.remove("error");
  trace.replaceChildren();
  astView.replaceChildren();
  pipelineView.replaceChildren();
  vfsView.replaceChildren();
  jsonView.textContent = "";
  $("#metric-time").textContent = $("#metric-commands").textContent = $("#metric-output").textContent = $("#metric-trace").textContent = "—";
  $("#ast-count").textContent = $("#pipeline-count").textContent = $("#vfs-count").textContent = "0";
  $("#playback-position").textContent = "尚未运行";
  prev.disabled = play.disabled = next.disabled = true;
  for (const name of ["commands", "output", "recursion", "parse"]) renderBudget(name, null);
  $("#termination").replaceChildren(document.createTextNode("终止原因："));
  $("#termination").append(el("b", "", "尚未运行"));
}

setExample("pipeline");
$("#example").addEventListener("change", (event) => setExample(event.target.value));
document.querySelectorAll(".tab").forEach((tab) => tab.addEventListener("click", () => setTab(tab.dataset.tab)));
document.querySelectorAll("[data-attack]").forEach((button) => button.addEventListener("click", () => {
  const preset = budgetPresets[button.dataset.attack];
  script.value = preset.script;
  $("#maxCommands").value = String(preset.maxCommands);
  $("#maxOutputBytes").value = String(preset.maxOutputBytes);
  run();
}));
$("#run").addEventListener("click", run);
$("#reset").addEventListener("click", reset);
prev.addEventListener("click", () => { pause(); seek(replay.index - 1); });
next.addEventListener("click", () => { pause(); seek(replay.index + 1); });
play.addEventListener("click", startPlayback);
speed.addEventListener("change", () => { if (timer) { pause(); startPlayback(); } });
$("#format").addEventListener("click", () => {
  const lines = script.value.split("\n");
  let indent = 0;
  script.value = lines.map((line) => {
    const trimmed = line.trim();
    if (/^(done|fi|else|elif|esac|\})/.test(trimmed)) indent = Math.max(0, indent - 1);
    const rendered = "  ".repeat(indent) + trimmed;
    if (/^(if|for|while|case)$/.test(trimmed) || trimmed.endsWith("{")) indent += 1;
    return rendered;
  }).join("\n");
});
document.addEventListener("keydown", (event) => {
  const typing = ["INPUT", "TEXTAREA", "SELECT"].includes(document.activeElement?.tagName);
  if ((event.ctrlKey || event.metaKey) && event.key === "Enter") { event.preventDefault(); run(); return; }
  if (typing || !replay || replay.legacy) return;
  if (event.key === "ArrowLeft") { event.preventDefault(); pause(); seek(replay.index - 1); }
  if (event.key === "ArrowRight") { event.preventDefault(); pause(); seek(replay.index + 1); }
  if (event.key === " ") { event.preventDefault(); startPlayback(); }
});
$("#copy-report").addEventListener("click", async () => {
  if (!report) return;
  await navigator.clipboard.writeText(JSON.stringify(report, null, 2));
  $("#copy-report").textContent = "已复制";
  setTimeout(() => { $("#copy-report").textContent = "复制报告"; }, 1200);
});
$("#download-report").addEventListener("click", () => {
  if (!report) return;
  const blob = new Blob([JSON.stringify(report, null, 2)], { type: "application/json" });
  const link = document.createElement("a");
  link.href = URL.createObjectURL(blob);
  link.download = "moonshell-report.json";
  link.click();
  URL.revokeObjectURL(link.href);
});
