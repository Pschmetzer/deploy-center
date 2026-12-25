// Runs inside the extension host; run.mjs starts it.
const assert = require("node:assert/strict");
const vscode = require("vscode");

async function until(what, cond, ms = 20_000) {
  const end = Date.now() + ms;
  while (!cond()) {
    if (Date.now() > end) throw new Error(`timed out: ${what}`);
    await new Promise((r) => setTimeout(r, 100));
  }
}

exports.run = async () => {
  const ext = vscode.extensions.getExtension("deploycenter.deploy-center");
  if (process.env.DC_E2E_MODE === "untrusted") {
    assert.equal(vscode.workspace.isTrusted, false);
    // package.json says untrusted folders are not supported: VS Code does not even offer the extension.
    await new Promise((r) => setTimeout(r, 5000));
    assert.ok(!ext || !ext.isActive, "inactive in an untrusted folder");
    assert.ok(!(await vscode.commands.getCommands(true)).includes("deployCenter.refresh"), "no command is registered");
    return;
  }
  assert.ok(ext, "the extension is found");
  await until("activation by the .git folder", () => ext.isActive);
  const commands = await vscode.commands.getCommands(true);
  for (const { command } of ext.packageJSON.contributes.commands) assert.ok(commands.includes(command), command);

  const c = ext.exports;
  await until("the projects", () => c.shown.length > 0 && /waiting/.test(c.status.text));
  assert.equal(c.status.text, "$(error) 1 failed  ⏳ 2 waiting");
  const items = c.getChildren().map((p) => c.getTreeItem(p));
  const context = Object.fromEntries(items.map((i) => [String(i.label), String(i.contextValue)]));
  assert.deepEqual(Object.keys(context).sort(), ["api", "app-web", "worker"], "this repo's projects only");
  assert.match(context["app-web"], /^project waiting\b/);
  assert.match(context.worker, /\bfailed\b/);
  await vscode.commands.executeCommand("deployCenter.projects.focus");
};
