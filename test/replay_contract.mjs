import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { createRuntime } from "../web/runtime.js";
import {
  budgetPresets,
  createReplayState,
  seekReplay,
} from "../web/replay.js";

const tests = [];
function test(name, body) {
  tests.push({ name, body });
}

function fixtureReport() {
  return {
    protocolVersion: 2,
    status: 126,
    stdout: "new\n",
    stderr: "command budget exceeded\n",
    initialFs: { files: { "/a": "old" }, dirs: ["/", "/tmp"] },
    fs: { files: { "/a": "new" }, dirs: ["/", "/tmp"] },
    budgets: {
      commands: { used: 3, limit: 3 },
      output: { used: 4, limit: 64 },
      recursion: { used: 0, limit: 128 },
      parse: { used: 1, limit: 256 },
    },
    terminationReason: "command",
    trace: [
      {
        sequence: 1,
        kind: "redirect",
        detail: "> /a",
        status: 0,
        command: 1,
        stage: "main",
        nodeId: "node:0",
        stdoutDelta: "",
        stderrDelta: "",
        vfsChanges: [{ path: "/a", op: "write", before: "old", after: "new" }],
        budgets: {
          commands: { used: 1, limit: 3 },
          output: { used: 0, limit: 64 },
          recursion: { used: 0, limit: 128 },
          parse: { used: 1, limit: 256 },
        },
        terminationReason: "",
      },
      {
        sequence: 2,
        kind: "command",
        detail: "printf new",
        status: 0,
        command: 1,
        stage: "main",
        nodeId: "node:0",
        stdoutDelta: "new\n",
        stderrDelta: "",
        vfsChanges: [],
        budgets: {
          commands: { used: 1, limit: 3 },
          output: { used: 4, limit: 64 },
          recursion: { used: 0, limit: 128 },
          parse: { used: 1, limit: 256 },
        },
        terminationReason: "",
      },
      {
        sequence: 3,
        kind: "budget",
        detail: "command budget exceeded",
        status: 126,
        command: 3,
        stage: "main",
        nodeId: "node:1",
        stdoutDelta: "",
        stderrDelta: "command budget exceeded\n",
        vfsChanges: [],
        budgets: {
          commands: { used: 3, limit: 3 },
          output: { used: 4, limit: 64 },
          recursion: { used: 0, limit: 128 },
          parse: { used: 1, limit: 256 },
        },
        terminationReason: "command",
      },
    ],
  };
}

test("旧 run_json 输入输出字段保持兼容", async () => {
  const module = await WebAssembly.compile(await readFile(new URL("../web/main.wasm", import.meta.url)));
  const runtime = createRuntime(module);
  const payload = JSON.stringify({
    script: "X=world; printf 'hello %s\\n' \"$X\"; echo ok > /a; cat < /a",
    vfs: { files: {} },
    maxCommands: 1000,
    maxOutputBytes: 10000,
  });
  const result = runtime.run(["moonshell-web", payload]);
  assert.equal(result.stderr, "");
  const report = JSON.parse(result.stdout);
  assert.equal(report.status, 0);
  assert.equal(report.stdout, "hello world\nok\n");
  assert.equal(report.stderr, "");
  assert.ok(Array.isArray(report.trace));
  assert.ok(report.trace.length >= 6);
  assert.ok(report.trace.some((event) => event.kind === "redirect"));
  assert.ok(report.trace.every((event) => typeof event.kind === "string" && typeof event.detail === "string" && Number.isInteger(event.status)));
  if (report.protocolVersion === 2) {
    assert.deepEqual(report.trace.map((event) => event.sequence), report.trace.map((_, index) => index + 1));
    assert.ok(report.trace.every((event) => typeof event.nodeId === "string" && Array.isArray(event.vfsChanges)));
  }
});

test("旧协议保持只读，不伪造单步快照", () => {
  const legacy = {
    status: 0,
    stdout: "hello\n",
    stderr: "",
    trace: [{ kind: "command", detail: "echo hello", status: 0 }],
    fs: { files: {}, dirs: ["/"] },
  };
  const state = createReplayState(legacy);
  assert.equal(state.legacy, true);
  assert.equal(state.events.length, 0);
  assert.equal(state.snapshot.stdout, "");
  assert.deepEqual(state.snapshot.fs.files, {});
});

test("v2 事件序列严格递增", () => {
  const report = fixtureReport();
  const state = createReplayState(report);
  assert.equal(state.legacy, false);
  assert.deepEqual(state.events.map((event) => event.sequence), [1, 2, 3]);
  report.trace[1].sequence = 3;
  assert.throws(() => createReplayState(report), /sequence/);
});

test("单步回放累计 stdout/stderr 并应用 VFS 差异", () => {
  const state = createReplayState(fixtureReport());
  seekReplay(state, 0);
  assert.equal(state.snapshot.stdout, "");
  assert.equal(state.snapshot.fs.files["/a"], "new");
  seekReplay(state, 1);
  assert.equal(state.snapshot.stdout, "new\n");
  assert.equal(state.snapshot.stderr, "");
  seekReplay(state, 2);
  assert.equal(state.snapshot.stderr, "command budget exceeded\n");
  assert.equal(state.current.terminationReason, "command");
  assert.equal(state.current.budgets.commands.used, 3);
});

test("单步回放可后退并从初始快照重建", () => {
  const state = createReplayState(fixtureReport());
  seekReplay(state, 2);
  seekReplay(state, 0);
  assert.equal(state.snapshot.stdout, "");
  assert.equal(state.snapshot.stderr, "");
  assert.equal(state.snapshot.fs.files["/a"], "new");
  seekReplay(state, -1);
  assert.equal(state.snapshot.fs.files["/a"], "old");
});

test("四类预算攻击预设完整且带中文标签", () => {
  assert.deepEqual(Object.keys(budgetPresets).sort(), ["commands", "output", "parse", "recursion"]);
  for (const preset of Object.values(budgetPresets)) {
    assert.match(preset.label, /[\u4e00-\u9fff]/);
    assert.ok(preset.script.length > 0);
    assert.ok(preset.maxCommands >= 1);
    assert.ok(preset.maxOutputBytes >= 1);
  }
  assert.match(budgetPresets.output.script, /printf/);
  assert.match(budgetPresets.commands.script, /while true/);
  assert.match(budgetPresets.recursion.script, /f\(\)/);
  assert.ok(budgetPresets.parse.script.length > 256);
});

let passed = 0;
for (const { name, body } of tests) {
  try {
    await body();
    passed += 1;
    console.log(`ok ${passed} - ${name}`);
  } catch (error) {
    console.error(`not ok ${passed + 1} - ${name}`);
    console.error(error);
    process.exitCode = 1;
    break;
  }
}
if (!process.exitCode) console.log(`${passed} passed`);
