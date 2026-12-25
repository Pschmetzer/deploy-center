// Runs inside the extension host (see run.js).
const assert = require("node:assert");
const vscode = require("vscode");

const pause = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(what, test, ms = 30000) {
  for (const end = Date.now() + ms; Date.now() < end; await pause(100)) if (test()) return;
  throw new Error(`timed out: ${what}`);
}

exports.run = async function run() {
  const mode = process.env.DC_E2E_MODE;
  const find = () => vscode.extensions.getExtension("deploycenter.deploy-center");

  if (mode === "untrusted") {
    assert.strictEqual(vscode.workspace.isTrusted, false, "the folder should be untrusted");
    await pause(5000);   // the trusted runs activate well within this
    // VS Code hides an extension it keeps off for trust; the "installed" run shows that this same copy is found.
    assert.ok(!find()?.isActive, "it must stay off in an untrusted folder");
    console.log("ok   untrusted workspace: not activated");
    return;
  }
  const ext = find();
  assert.ok(ext, "the extension is not loaded in this host");
  if (mode === "installed") {
    await until("activation of the installed copy", () => ext.isActive);
    console.log("ok   installed copy, trusted folder: activated");
    return;
  }

  // Activated by the .git folder alone (workspaceContains:.git), not by this test.
  await until("activation by the .git folder", () => ext.isActive);
  console.log("ok   activated in a git folder");
  const commands = await vscode.commands.getCommands(true);
  for (const c of ext.packageJSON.contributes.commands) assert.ok(commands.includes(c.command), `${c.command} is not registered`);
  console.log("ok   every command of package.json is registered");

  const api = ext.exports;
  await until("the projects", () => api.snapshot().state === "ok");
  const { statusText, items } = api.snapshot();
  assert.match(statusText, /\d/, `the status bar counts nothing: ${statusText}`);
  assert.deepStrictEqual(items.map((i) => i.name).sort(), ["api", "app-web", "worker"], "only the projects of this repo");
  console.log(`ok   status bar: ${statusText}`);
  const value = (name) => items.find((i) => i.name === name).contextValue.split(" ");
  assert.ok(value("app-web").includes("waiting"), `app-web: ${value("app-web")}`);
  assert.ok(value("worker").includes("failed"), `worker: ${value("worker")}`);
  console.log("ok   context values: app-web waiting, worker failed");
};
