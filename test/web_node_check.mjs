import { readFile } from "node:fs/promises";
import { createRuntime } from "../web/runtime.js";

const module = await WebAssembly.compile(await readFile(new URL("../web/main.wasm", import.meta.url)));
const runtime = createRuntime(module);
const payload = JSON.stringify({
  script: "X=world; printf 'hello %s\\n' \"$X\"; echo ok > /a; cat < /a",
  vfs: { files: {} },
  maxCommands: 1000,
  maxOutputBytes: 10000,
});
const result = runtime.run(["moonshell-web", payload]);
if (result.stderr) throw new Error(result.stderr);
const report = JSON.parse(result.stdout);
if (report.status !== 0 || report.stdout !== "hello world\nok\n" || report.trace.length !== 6 || !report.trace.some((event) => event.kind === "redirect")) {
  throw new Error(`MoonShell WASM contract failed: ${JSON.stringify(report)}`);
}
console.log("moonshell wasm smoke: expansion, redirection, virtual fs, trace");
