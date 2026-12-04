// v2 回放状态机：只消费 MoonBit 核心产出的事件，不执行脚本。
function clone(value) {
  if (typeof structuredClone === "function") return structuredClone(value);
  return JSON.parse(JSON.stringify(value));
}

function emptyFs() {
  return { files: {}, dirs: ["/"] };
}

function normalizeFs(fs) {
  const source = fs && typeof fs === "object" ? fs : {};
  return {
    files: clone(source.files || {}),
    dirs: Array.isArray(source.dirs) ? [...source.dirs] : ["/"],
  };
}

function applyVfsChange(fs, change) {
  const path = change.path;
  if (!path) throw new Error("VFS 差异缺少 path");
  if (change.op === "write") {
    fs.files[path] = change.after || "";
    if (!fs.dirs.includes("/")) fs.dirs.push("/");
    return;
  }
  if (change.op === "mkdir") {
    if (!fs.dirs.includes(path)) fs.dirs.push(path);
    fs.dirs.sort();
    return;
  }
  if (change.op === "remove" || change.op === "rmdir") {
    delete fs.files[path];
    fs.dirs = fs.dirs.filter((entry) => entry !== path && !entry.startsWith(`${path}/`));
    for (const file of Object.keys(fs.files)) {
      if (file.startsWith(`${path}/`)) delete fs.files[file];
    }
    return;
  }
  throw new Error(`未知 VFS 差异操作：${change.op}`);
}

export function createReplayState(report) {
  const legacy = report?.protocolVersion !== 2 || !Array.isArray(report?.trace);
  const events = legacy ? [] : clone(report.trace);
  if (!legacy) {
    events.forEach((event, index) => {
      if (event.sequence !== index + 1) {
        throw new Error(`trace sequence 不连续：期望 ${index + 1}，实际 ${event.sequence}`);
      }
      if (!Array.isArray(event.vfsChanges)) event.vfsChanges = [];
    });
  }
  return {
    report,
    legacy,
    events,
    index: -1,
    current: null,
    snapshot: {
      stdout: "",
      stderr: "",
      fs: legacy ? emptyFs() : normalizeFs(report.initialFs),
    },
  };
}

export function seekReplay(state, index) {
  if (!Number.isInteger(index) || index < -1 || index >= state.events.length) {
    throw new Error(`回放索引越界：${index}`);
  }
  const snapshot = {
    stdout: "",
    stderr: "",
    fs: state.legacy ? emptyFs() : normalizeFs(state.report.initialFs),
  };
  let current = null;
  for (let cursor = 0; cursor <= index; cursor += 1) {
    const event = state.events[cursor];
    snapshot.stdout += event.stdoutDelta || "";
    snapshot.stderr += event.stderrDelta || "";
    for (const change of event.vfsChanges) applyVfsChange(snapshot.fs, change);
    current = event;
  }
  state.index = index;
  state.current = current;
  state.snapshot = snapshot;
  return snapshot;
}

// 预设只负责生成攻击输入与预算；真实执行和终止原因由 MoonBit 核心返回。
export const budgetPresets = {
  output: {
    label: "输出爆炸",
    description: "短脚本持续产生输出，观察输出预算截断。",
    script: "i=0; while test $i -lt 200; do printf '0123456789abcdef0123456789abcdef\\n'; i=$((i+1)); done",
    maxCommands: 1000,
    maxOutputBytes: 512,
  },
  commands: {
    label: "命令预算",
    description: "无限循环只执行内建命令，观察命令预算终止。",
    script: "while true; do :; done",
    maxCommands: 40,
    maxOutputBytes: 4096,
  },
  recursion: {
    label: "函数递归",
    description: "函数直接递归，观察递归深度预算终止。",
    script: "f() { f; }; f",
    maxCommands: 1000,
    maxOutputBytes: 4096,
  },
  parse: {
    label: "解析嵌套",
    description: "超过 256 层括号，观察解析阶段终止。",
    script: `${"(".repeat(300)}echo x${")".repeat(300)}`,
    maxCommands: 100,
    maxOutputBytes: 1024,
  },
};
