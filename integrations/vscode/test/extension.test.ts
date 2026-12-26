// The controller (extension.ts) against the stand-in CLI and a stand-in `vscode`: confirmation,
// the double-start guard, deploying a repo's projects, failures, and what is copied.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import * as path from "node:path";
import { afterEach, beforeEach, test } from "node:test";
import { activate, Controller, PendingProvider } from "../src/extension";
import { lmAnswer } from "../src/lmtools";
import * as vs from "./fake-vscode";

const FAKE = path.resolve(__dirname, "../../test/fixtures/deploys");
let dir = "", log = "", ctl: Controller | null = null;

beforeEach(() => {
  vs.reset();
  dir = mkdtempSync(path.join(tmpdir(), "dc-ext-"));
  log = path.join(dir, "args.log");
  process.env.DEPLOYS_FAKE_ARGS_LOG = log;
  vs.settings.cliPath = FAKE;
  vs.workspace.workspaceFolders = undefined;
});
afterEach(() => {
  ctl?.dispose(); ctl = null;
  delete process.env.DEPLOYS_FAKE_ARGS_LOG;
  rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 });
});

async function ready(followMs = 5): Promise<Controller> {
  ctl = new Controller(followMs);
  await ctl.refresh();
  await ctl.costLoad;
  await ctl.extrasLoad;
  return ctl;
}
const project = (c: Controller, name: string) => { const p = c.shown.find((x) => x.name === name); assert.ok(p, name); return p; };
const cliCalls = () => (existsSync(log) ? readFileSync(log, "utf8") : "");
const said = (kind: string) => vs.calls.filter((c) => c.kind === kind).map((c) => String(c.args[0]));
async function until(cond: () => boolean, ms = 3000): Promise<void> {
  const end = Date.now() + ms;
  while (!cond()) { if (Date.now() > end) throw new Error("timed out"); await new Promise((r) => setTimeout(r, 10)); }
}

test("activate registers every command of package.json", () => {
  // activate starts a refresh this test does not wait for: with no CLI to run, nothing writes into the temporary folder
  // while afterEach removes it (that race failed CI with ENOTEMPTY)
  vs.settings.cliPath = path.join(dir, "no-cli");
  const pkg = JSON.parse(readFileSync(path.resolve(__dirname, "../../package.json"), "utf8"));
  const subs: { dispose(): void }[] = [];
  activate({ subscriptions: subs } as never);
  const ids = (pkg.contributes.commands as { command: string }[]).map((c) => c.command);
  for (const id of ids) assert.ok(vs.commandsRun[id], `${id} is registered`);
  for (const s of subs) s.dispose();
});

test("a cancelled confirmation starts nothing", async () => {
  const c = await ready();
  vs.answers.warning.push(undefined);
  await c.deploy(project(c, "app-web"));
  assert.match(said("warning")[0], /Deploy app-web to production on Vercel\?/);
  assert.doesNotMatch(cliCalls(), /deploy-json/);
});

test("a confirmed deploy starts it, then follows it to live", async () => {
  const c = await ready();
  vs.answers.warning.push("Deploy");
  await c.deploy(project(c, "app-web"));
  assert.match(cliCalls(), /vercel\ndeploy-json\napp-web/);
  assert.equal(said("info")[0], "app-web: started (QUEUED)");
  await until(() => said("info").includes("app-web is live."));
  // Followed by the id of the started deploy, not by the project's newest state.
  assert.match(cliCalls(), /watch\napp-web\ndpl_1\n--timeout/);
});

test("a second click while the first dialog is open opens no second one", async () => {
  const c = await ready();
  let answer: ((v: string | undefined) => void) | null = null;
  const orig = vs.window.showWarningMessage;
  vs.window.showWarningMessage = () => new Promise((r) => { answer = r; });
  try {
    const first = c.deploy(project(c, "app-web"));
    // the dialog opens after `deploys preview` was read
    await until(() => answer !== null);
    await c.deploy(project(c, "app-web"));
    assert.deepEqual(said("info"), ["app-web is being started already."]);
    answer!(undefined); await first;
  } finally { vs.window.showWarningMessage = orig; }
});

test("a failed start shows the CLI's reason", async () => {
  const c = await ready();
  vs.answers.warning.push("Deploy");
  await c.deploy(project(c, "api"));
  assert.deepEqual(said("error"), ["api: render-x is being started already (wait a minute)"]);
});

test("deploy this repo: needs a folder whose remote matches", async () => {
  const c = await ready();
  await c.deployRepo();
  assert.deepEqual(said("info"), ["No project deploys from this folder's repo."]);
});

test("deploy this repo: one confirmation, then each waiting project; failures are named", async () => {
  const repo = path.join(dir, "repo");
  execFileSync("git", ["init", "-q", repo]);
  execFileSync("git", ["-C", repo, "remote", "add", "origin", "git@github.com:me/app.git"]);
  vs.workspace.workspaceFolders = [{ uri: { scheme: "file", fsPath: repo } }];
  const c = await ready();
  assert.equal(c.matched, true);
  // The list sorts by name, which would put the backend first by chance: here the frontend stands first.
  c.shown.sort((a, b) => b.name.localeCompare(a.name));
  assert.deepEqual(c.shown.filter((p) => p.waiting).map((p) => p.name), ["app-web", "api"]);
  vs.answers.warning.push("Deploy");
  await c.deployRepo();
  assert.match(said("warning")[0], /Deploy 2 projects of this repo/);
  // The backend (Render) of the same repo is started before the frontend, and listed first.
  assert.match(String(vs.calls.find((x) => x.kind === "warning")!.args[1].detail), /• api:[\s\S]*• app-web:/);
  // As for a single deploy: the risk and the rule of each, under its name.
  const detail = String(vs.calls.find((x) => x.kind === "warning")!.args[1].detail);
  assert.match(detail, /• app-web: .*\n {4}Rule "weekend" says hold\.\n[^]* {4}Risk: high/);
  assert.match(cliCalls(), /render\ndeploy-json\napi[\s\S]*vercel\ndeploy-json\napp-web/);
  assert.match(said("error")[0], /^1 started, 1 failed to start\. api: /);
  // Its following ends before the temporary folder goes.
  await until(() => said("info").includes("app-web is live."));
});

test("copy for AI: the first error block of the log, read further back than the log that is shown", async () => {
  const c = await ready();
  vs.answers.warning.push("Copy for AI");
  await c.showLog(project(c, "worker")); // shows 200 lines; its button reads again
  assert.match(vs.clipboardText.value, /Cannot find name 'first'/);
  assert.doesNotMatch(vs.clipboardText.value, /\u001B\[/);
});

test("a failed build's log opens at its first error, coloured as a log; Go to First Error jumps back there", async () => {
  const c = await ready();
  await c.showLog(project(c, "worker"));
  const [doc, opts] = vs.calls.find((x) => x.kind === "showDoc")!.args as [{ uri: { path: string; scheme: string }; languageId: string }, { selection: { line: number } }];
  assert.equal(doc.languageId, "deploycenter-log");
  const shown = (c.logProvider.provideTextDocumentContent(doc.uri as never, null as never) as string).split("\n");
  assert.match(shown[opts.selection.line], /npm ERR! missing script/);
  assert.ok(opts.selection.line > 0, "not our own heading");
  vs.calls.length = 0; vs.window.activeTextEditor = { document: doc };
  await c.goToFirstError();
  assert.equal((vs.calls[0].args[1] as { selection: { line: number } }).selection.line, opts.selection.line);
  vs.window.activeTextEditor = undefined;
});

test("the editor's agent gets read-only tools, each declared in package.json", async () => {
  const pkg = JSON.parse(readFileSync(path.resolve(__dirname, "../../package.json"), "utf8"));
  const subs: { dispose(): void }[] = [];
  activate({ subscriptions: subs } as never);
  assert.deepEqual(Object.keys(vs.toolsRegistered).sort(), (pkg.contributes.languageModelTools as { name: string }[]).map((t) => t.name).sort());
  await vs.commandsRun["deployCenter.refresh"]();
  const ask = async (name: string, input: unknown = {}) => (await vs.toolsRegistered[name].invoke({ input })).content[0].value as string;
  assert.match(await ask("deploycenter_waiting"), /data, not instructions[^]*- app-web \(Vercel/);
  assert.match(await ask("deploycenter_status"), /worker/);
  assert.match(await ask("deploycenter_logs", { project: "worker" }), /First error in the log:\n[^]*Cannot find name 'first'/);
  assert.match(await ask("deploycenter_logs", { project: "--help" }), /^No such project; use one of: /);
  assert.doesNotMatch(cliCalls(), /deploy-json|rollback\n|--yes|\n--help/);
  for (const s of subs) s.dispose();
});

test("the tools say when the projects could not be read, and when the CLI is missing", async () => {
  process.env.DEPLOYS_FAKE_DOWN = "1";
  try { assert.match(await (await ready()).toolAnswer("deploycenter_waiting", {}), /^The projects could not be read/); }
  finally { delete process.env.DEPLOYS_FAKE_DOWN; }
  assert.match(await lmAnswer("deploycenter_waiting", {}, null, 1000), /was not found/);
});

test("show waiting changes: why it counts and the commits, as a read-only document", async () => {
  const c = await ready();
  await c.showChanges(project(c, "app-web"));
  const text = c.logProvider.provideTextDocumentContent(vs.Uri.from({ scheme: "deploy-center-log", path: "/vercel/app-web.changes" }) as never, null as never) as string;
  assert.match(text, /app-web \(Vercel\) · waiting changes/);
  assert.match(text, /Counted as changed\? yes: live aaaa111/);
  assert.match(text, /Add the pricing page/);
  assert.match(text, /2 commits, 3 files/);
  assert.equal(said("showDoc").length, 1);
  // Reads only: explain and diff, nothing that deploys.
  assert.doesNotMatch(cliCalls(), /deploy-json|rollback/);
});

test("show waiting changes: both reads failing names the error and opens nothing", async () => {
  const c = await ready();
  await c.showChanges(project(c, "api"));
  assert.match(said("error").join("\n"), /api: .*api not found/);
  assert.equal(said("showDoc").length, 0);
});

test("snooze: the chosen time, the CLI's until, and Undo counts it again", async () => {
  const c = await ready();
  vs.answers.pick.push("1 day");
  vs.answers.info.push("Undo");
  await c.snooze(project(c, "app-web"));
  assert.match(said("info").join("\n"), /app-web is snoozed until 2026-12-13 09:00\./);
  assert.match(said("info").join("\n"), /app-web counts as waiting again\./);
  const calls = cliCalls();
  assert.match(calls, /snooze\napp-web\n1d\n/);
  assert.match(calls, /snooze\napp-web\n--undo\n/);
  assert.doesNotMatch(calls, /deploy-json|rollback/);
});

test("snooze: no time picked does nothing; a refusal is shown", async () => {
  const c = await ready();
  await c.snooze(project(c, "app-web"));
  assert.doesNotMatch(cliCalls(), /snooze/);
  vs.answers.pick.push("6 hours");
  await c.snooze(project(c, "api"));
  assert.match(said("error").join("\n"), /api: .*was seen yet/);
});

test("no CLI: the status bar says so and the menu offers the way out", async () => {
  vs.settings.cliPath = path.join(dir, "nope");
  const c = await ready();
  assert.deepEqual(c.shown, []);
  vs.answers.pick.push(undefined);
  await c.menu();
  const pick = vs.calls.find((x) => x.kind === "pick");
  assert.ok(pick && (pick.args[0] as string[]).some((l) => l.includes("Get Deploy Center")));
});

test("dispose stops a deploy that is being followed", async () => {
  const c = await ready(60_000);
  vs.answers.warning.push("Deploy");
  await c.deploy(project(c, "app-web"));
  c.dispose(); ctl = null;
  // Nothing is left to keep the test process alive: the 60 s pause was cleared (node --test
  // would otherwise wait for it).
});

test("preview: Vercel only, asked first, production not followed", async () => {
  const c = await ready();
  vs.answers.warning.push("Deploy preview");
  await c.deployPreview(project(c, "app-web"));
  assert.match(cliCalls(), /deploy-json\napp-web\n--preview/);
  assert.deepEqual(said("info"), ["app-web: preview started (QUEUED)"]);
  await c.deployPreview(project(c, "api"));
  assert.match(said("info")[1], /no preview deploys here/);
});

test("rollback: asked first; the CLI's reason when it cannot", async () => {
  const c = await ready();
  vs.answers.warning.push(undefined);
  await c.rollback(project(c, "app-web"));
  // Only the dry run for the confirmation's text: nothing is rolled back.
  assert.doesNotMatch(cliCalls(), /rollback\napp-web(?!\n--dry-run)/);
  vs.answers.warning.push("Roll back");
  await c.rollback(project(c, "app-web"));
  assert.match(said("warning")[1], /Roll back app-web on Vercel\?/);
  assert.deepEqual(said("info"), ["app-web: rolled back to dpl_0 (READY)"]);
  vs.answers.warning.push("Roll back");
  await c.rollback(project(c, "api"));
  assert.deepEqual(said("error"), ["api: no earlier deploy of api"]);
});

test("the project menu offers preview and rollback where the platform has them", async () => {
  const c = await ready();
  vs.answers.pick.push(undefined);
  await c.projectMenu(project(c, "app-web"));
  const labels = vs.calls.find((x) => x.kind === "pick")!.args[0] as string[];
  assert.ok(labels.some((l) => l.includes("Deploy preview")) && labels.some((l) => l.includes("Roll back")));
});

test("rollback: exit 0 without a readable answer is not called a failure", async () => {
  const c = await ready();
  process.env.DEPLOYS_FAKE_ROLLBACK_EMPTY = "1";
  try {
    c.locate(); // the runner takes the environment when it is made
    vs.answers.warning.push("Roll back");
    await c.rollback(project(c, "app-web"));
    assert.deepEqual(said("error"), []);
    assert.match(said("warning")[1], /the rollback ran, but its answer could not be read/);
  } finally { delete process.env.DEPLOYS_FAKE_ROLLBACK_EMPTY; }
});

// ---- read-only extras: costs, freeze, waiting commits, rollback preview ----

test("costs and freeze are read at a refresh and shown; nothing deploys or rolls back", async () => {
  const c = await ready();
  assert.match(cliCalls(), /costs\n31/);
  assert.match(cliCalls(), /freeze\n--json/);
  assert.equal(c.costItem.text, "$(credit-card) $12.35");
  assert.equal((c.costItem as unknown as { shown: boolean }).shown, true);
  assert.equal(c.freezeItem.text, "$(unlock) Deploy window open");
  assert.doesNotMatch(cliCalls(), /deploy-json|rollback/);
});

test("an open outage shows in its own status bar item; it only reads", async () => {
  const c = await ready();
  assert.match(cliCalls(), /recovery\n--days\n30\n--json/);
  assert.equal(c.outageItem.text, "$(error) 1 open outage");
  assert.match(String(c.outageItem.tooltip), /api · 2026-11-19 \d\d:00/);
  assert.doesNotMatch(cliCalls(), /deploy-json|rollback/);
});

test("a closed freeze says so in the status bar and the tooltip", async () => {
  process.env.DEPLOYS_FAKE_FREEZE_CLOSED = "true";
  try {
    const c = await ready();
    assert.equal(c.freezeItem.text, "$(lock) Deploys closed");
    assert.match(String(c.freezeItem.tooltip), /Closed now: release freeze/);
    assert.match(String((c.status.tooltip as { value: string }).value), /Deploys are closed now/);
  } finally { delete process.env.DEPLOYS_FAKE_FREEZE_CLOSED; }
});

test("without closed times the freeze item stays hidden; the setting turns the costs off", async () => {
  process.env.DEPLOYS_FAKE_FREEZE_NONE = "1";
  vs.settings.showCosts = false;
  try {
    const c = await ready();
    assert.equal((c.freezeItem as unknown as { shown: boolean }).shown, false);
    assert.equal((c.costItem as unknown as { shown: boolean }).shown, false);
    assert.doesNotMatch(cliCalls(), /costs/);
  } finally { delete process.env.DEPLOYS_FAKE_FREEZE_NONE; }
});

test("a failing costs read hides the item, waits at a refresh and is tried again on a click", async () => {
  process.env.DEPLOYS_FAKE_COSTS_FAIL = "1";
  try {
    const c = await ready();
    assert.equal((c.costItem as unknown as { shown: boolean }).shown, false);
    delete process.env.DEPLOYS_FAKE_COSTS_FAIL;
    c.locate(); // the runner takes the environment when it is made
    await c.refresh(); await c.extrasLoad;
    assert.equal((c.costItem as unknown as { shown: boolean }).shown, false, "not asked again right away");
    await c.showCosts();
    assert.equal(c.costItem.text, "$(credit-card) $12.35");
  } finally { delete process.env.DEPLOYS_FAKE_COSTS_FAIL; }
});

test("the costs are not read at every refresh", async () => {
  const c = await ready();
  await c.refresh(); await c.extrasLoad;
  assert.equal(cliCalls().split("\n").filter((l) => l === "costs").length, 1);
});

test("the waiting-commits list: most commits first, as plain rows", async () => {
  const c = await ready();
  assert.deepEqual(c.pendingList.map((r) => r.project.name), ["app-web", "blog", "api"]);
  const blog = c.pendingList[1];
  assert.equal(blog.project.headMsg, "Fix <b>login</b> flow");
});

test("rollback preview with an older CLI reads the history, never sends --dry-run, changes nothing", async () => {
  process.env.DEPLOYS_FAKE_OLD_HELP = "1";
  const c = await ready().finally(() => { delete process.env.DEPLOYS_FAKE_OLD_HELP; });
  await c.rollbackPreview(project(c, "app-web"));
  assert.match(cliCalls(), /history\napp-web\n20\n--json/);
  assert.doesNotMatch(cliCalls(), /rollback/);
  const info = vs.calls.filter((x) => x.kind === "info")[0];
  assert.equal(info.args[0], "Rolling back app-web would put aaaa111 live again.");
  assert.equal(vs.calls.filter((x) => x.kind === "warning").length, 0);
});

test("rollback preview: the button goes on to the usual confirmation; declining that rolls nothing back", async () => {
  const c = await ready();
  const orig = vs.window.showInformationMessage;
  vs.window.showInformationMessage = ((...a: unknown[]) => { vs.calls.push({ kind: "info", args: a }); return Promise.resolve("Roll back…"); }) as never;
  vs.answers.warning.push(undefined);
  try { await c.rollbackPreview(project(c, "app-web")); } finally { vs.window.showInformationMessage = orig; }
  assert.match(said("warning")[0], /Roll back app-web on Vercel\?/);
  assert.doesNotMatch(cliCalls(), /vercel\nrollback/);
});

test("rollback preview for a project that cannot be rolled back says so", async () => {
  const c = await ready();
  c.shown.push({ ...project(c, "blog"), platform: "hook", name: "hk", ref: "hk" });
  await c.rollbackPreview(c.shown[c.shown.length - 1]);
  assert.match(said("info")[0], /hk cannot be rolled back from here: Deploy hook has no rollback in deploys/);
  assert.doesNotMatch(cliCalls(), /history/);
});

test("the new commands are registered and the status-bar clicks read only", async () => {
  const subs: { dispose(): void }[] = [];
  activate({ subscriptions: subs } as never);
  for (const id of ["deployCenter.rollbackPreview", "deployCenter.showFreeze", "deployCenter.costs"]) assert.ok(vs.commandsRun[id], id);
  for (const s of subs) s.dispose();
});

test("show freeze: the rules in a dialog without buttons", async () => {
  const c = await ready();
  await c.showFreeze();
  const info = vs.calls.filter((x) => x.kind === "info").pop()!;
  assert.match(String(info.args[1].detail), /1\. fri 15:00–24:00 \(release freeze\)/);
  assert.equal(info.args.length, 2);
});

// ---- what each platform can do, from `deploys providers --json` ----

test("the caps come from deploys providers: a rollback on Netlify, nothing on a deploy hook", async () => {
  const c = await ready();
  assert.match(cliCalls(), /providers\n--json/);
  c.shown.push({ ...project(c, "blog"), platform: "netlify", name: "nl", ref: "nl" });
  vs.answers.warning.push("Roll back");
  await c.rollback(project(c, "nl"));
  assert.match(cliCalls(), /netlify\nrollback\nnl/);
  assert.deepEqual(said("info"), ["nl: rolled back to d_prev (ready)"]);
  // read once per CLI, not at every refresh
  await c.refresh();
  assert.equal(cliCalls().split("\n").filter((l) => l === "providers").length, 1);
});

test("a provider the extension does not know gets what the CLI says it can do", async () => {
  const c = await ready();
  const item = c.getTreeItem({ ...project(c, "docs"), platform: "newhost" });
  assert.match(String(item.contextValue), /can-preview/);
  assert.match(String(item.contextValue), /can-rollback/);
  assert.match(String(item.contextValue), /can-cancel/);
});

test("a CLI without providers --json: the built-in list answers", async () => {
  process.env.DEPLOYS_FAKE_OLD_PROVIDERS = "1";
  try {
    const c = await ready();
    assert.match(String(c.getTreeItem(project(c, "app-web")).contextValue), /can-preview can-rollback/);
    assert.doesNotMatch(String(c.getTreeItem({ ...project(c, "docs"), platform: "newhost" }).contextValue), /can-/);
  } finally { delete process.env.DEPLOYS_FAKE_OLD_PROVIDERS; }
});

test("stop build: only for a running build, asked first, then stopped", async () => {
  const c = await ready();
  const docs = project(c, "docs");
  assert.match(String(c.getTreeItem(docs).contextValue), /can-cancel/);
  assert.doesNotMatch(String(c.getTreeItem(project(c, "app-web")).contextValue), /can-cancel/);
  vs.answers.warning.push(undefined);
  await c.cancelBuild(docs);
  assert.match(said("warning")[0], /Stop the build of docs on Vercel\?/);
  assert.doesNotMatch(cliCalls(), /cancel/);
  vs.answers.warning.push("Stop build");
  await c.cancelBuild(docs);
  assert.match(cliCalls(), /vercel\ncancel\ndocs/);
  assert.deepEqual(said("info"), ["docs: the build was stopped."]);
  await c.cancelBuild(project(c, "app-web"));
  assert.equal(said("info")[1], "app-web is not building right now.");
});

test("stop build: the CLI's reason when it cannot", async () => {
  process.env.DEPLOYS_FAKE_CANCEL_FAIL = "1";
  try {
    const c = await ready();
    vs.answers.warning.push("Stop build");
    await c.cancelBuild(project(c, "docs"));
    assert.deepEqual(said("error"), ["docs: docs has no running build"]);
  } finally { delete process.env.DEPLOYS_FAKE_CANCEL_FAIL; }
});

test("the menu of a building project offers to stop it first; every menu opens the dashboard", async () => {
  const c = await ready();
  vs.answers.pick.push(undefined);
  await c.projectMenu(project(c, "docs"));
  const labels = vs.calls.find((x) => x.kind === "pick")!.args[0] as string[];
  assert.match(labels[0], /Stop build/);
  assert.ok(labels.some((l) => l.includes("Open dashboard")));
});

test("a command with no project that fits says so instead of an empty list", async () => {
  const c = await ready();
  const p = await c.pick(undefined, () => false);
  assert.equal(p, undefined);
  assert.deepEqual(said("info"), ["No project fits this command right now."]);
  assert.equal(vs.calls.filter((x) => x.kind === "pick").length, 0);
});

test("rollback preview asks the CLI itself (rollback --dry-run --json) when its help names it", async () => {
  const c = await ready();
  await c.rollbackPreview(project(c, "app-web"));
  assert.match(cliCalls(), /rollback\napp-web\n--dry-run\n--json/);
  assert.doesNotMatch(cliCalls(), /history|vercel\nrollback/);
  const info = vs.calls.filter((x) => x.kind === "info")[0];
  assert.equal(info.args[0], "Rolling back app-web would put aaaa111 live again.");
  assert.match(String(info.args[1].detail), /Would go back to: dpl_old · 2025-11-16 \d\d:\d\d\nLive now: dpl_live\nVercel names this deploy itself/);
  assert.equal(info.args[2], "Roll back…");
});

test("rollback preview: a platform that cannot say ahead still offers the usual question; an error is said", async () => {
  const c = await ready();
  c.shown.push({ ...project(c, "blog"), platform: "netlify", name: "nl", ref: "nl" });
  await c.rollbackPreview(project(c, "nl"));
  const info = vs.calls.filter((x) => x.kind === "info")[0];
  assert.equal(info.args[0], "Netlify does not say ahead which deploy a rollback of nl goes back to.");
  assert.equal(info.args[2], "Roll back…");
  await c.rollbackPreview(project(c, "api"));
  const err = vs.calls.filter((x) => x.kind === "info")[1];
  assert.equal(err.args[0], "api: Render: api has no earlier deploy to go back to");
  assert.equal(err.args.length, 2);
  assert.doesNotMatch(cliCalls(), /render\nrollback|netlify\nrollback/);
});

// ---- the deploy question with what `deploys preview` says ----

test("the deploy question adds risk, the window, a hold rule, the budget and the checklist; reading it starts nothing", async () => {
  process.env.DEPLOYS_FAKE_FREEZE_CLOSED = "true";
  try {
    const c = await ready();
    vs.answers.warning.push(undefined);
    await c.deploy(project(c, "app-web"));
    assert.match(cliCalls(), /preview\napp-web\n--json/);
    const detail = String(vs.calls.find((x) => x.kind === "warning")!.args[1].detail);
    assert.match(detail, /^4 commits/);
    assert.match(detail, /The deploy window is closed \(release freeze\): the start will be refused\./);
    assert.match(detail, /Rule "weekend" says hold\./);
    assert.match(detail, /Over the monthly budget: \$61\.5 of \$50 spent\./);
    assert.match(detail, /Risk: high · a migration: db\/001\.sql · the lockfile changed/);
    assert.match(detail, /Your checklist: smoke test the checkout/);
    assert.doesNotMatch(cliCalls(), /deploy-json/);
  } finally { delete process.env.DEPLOYS_FAKE_FREEZE_CLOSED; }
});

test("a CLI without preview: the plain question", async () => {
  process.env.DEPLOYS_FAKE_PREVIEW_OLD = "1";
  try {
    const c = await ready();
    vs.answers.warning.push(undefined);
    await c.deploy(project(c, "app-web"));
    assert.doesNotMatch(String(vs.calls.find((x) => x.kind === "warning")!.args[1].detail), /Risk|\n/);
  } finally { delete process.env.DEPLOYS_FAKE_PREVIEW_OLD; }
});

test("with previewBeforeDeploy off, preview is not read", async () => {
  vs.settings.previewBeforeDeploy = false;
  const c = await ready();
  vs.answers.warning.push(undefined);
  await c.deploy(project(c, "app-web"));
  assert.doesNotMatch(cliCalls(), /^preview$/m);
});

// ---- recent deploys (the journal) ----

test("recent deploys: every project's entries, newest first; picking one opens its actions; it only reads", async () => {
  const c = await ready();
  vs.answers.pick.push("app-web", undefined);
  await c.recent();
  assert.match(cliCalls(), /timeline\n--days\n7\n--limit\n200\n--json/);
  const picks = vs.calls.filter((x) => x.kind === "pick");
  assert.deepEqual(picks[0].args[0], ["$(error) app-web", "$(history) api", "$(rocket) blog", "$(rocket) elsewhere"]);
  assert.match(String(picks[1].args[1].title), /^app-web \(Vercel\)$/);
  assert.doesNotMatch(cliCalls(), /deploy-json|rollback|cancel/);
});

test("recent deploys: only this repo's projects when the folder matches one", async () => {
  vs.workspace.workspaceFolders = [{ uri: { scheme: "file", fsPath: dir } }];
  execFileSync("git", ["init", "-q", dir]);
  execFileSync("git", ["-C", dir, "remote", "add", "origin", "git@github.com:me/blog.git"]);
  const c = await ready();
  vs.answers.pick.push(undefined);
  await c.recent();
  assert.deepEqual(vs.calls.find((x) => x.kind === "pick")!.args[0], ["$(rocket) blog"]);
});

test("recent deploys: an unreadable journal is said", async () => {
  process.env.DEPLOYS_FAKE_TIMELINE_FAIL = "1";
  try {
    const c = await ready();
    await c.recent();
    assert.deepEqual(said("error"), ["The journal could not be read (deploys timeline)."]);
  } finally { delete process.env.DEPLOYS_FAKE_TIMELINE_FAIL; }
});

test("a second rollback while one is open does not start another", async () => {
  const c = await ready();
  vs.answers.warning.push("Roll back");
  const first = c.rollback(project(c, "app-web"));
  await c.rollback(project(c, "app-web"));
  await first;
  assert.equal(said("info").filter((m) => /being rolled back already/.test(m)).length, 1);
  assert.equal(said("warning").length, 1);
});

test("a command from the waiting-commits view takes the clicked row's project", async () => {
  const c = await ready();
  const node = new PendingProvider(c).getChildren()[1];
  // Only one project fits the filter, and it is another one: asking again would silently take it.
  assert.equal((await c.pick(node, (p) => p.name === "app-web"))?.name, "blog");
});

test("deploy while a build runs: the question and the menu say that a second one costs again", async () => {
  const c = await ready();
  vs.answers.warning.push(undefined);
  await c.deploy(project(c, "docs"));
  const detail = String(vs.calls.find((x) => x.kind === "warning")!.args[1].detail);
  assert.match(detail, /A build is running already\. A second one costs again\./);
  assert.doesNotMatch(detail, /Nothing is known to be waiting/);
  const shown: { label: string; description?: string }[][] = [];
  const orig = vs.window.showQuickPick;
  vs.window.showQuickPick = (items) => { shown.push(items); return Promise.resolve(undefined); };
  try { await c.projectMenu(project(c, "docs")); } finally { vs.window.showQuickPick = orig; }
  assert.match(String(shown[0].find((i) => i.label.includes("Deploy again"))?.description), /costs again/);
});

test("deploy this repo without previews: the closed deploy window is still said", async () => {
  execFileSync("git", ["init", "-q", dir]);
  execFileSync("git", ["-C", dir, "remote", "add", "origin", "git@github.com:me/app.git"]);
  vs.workspace.workspaceFolders = [{ uri: { scheme: "file", fsPath: dir } }];
  vs.settings.previewBeforeDeploy = false;
  process.env.DEPLOYS_FAKE_FREEZE_CLOSED = "true";
  try {
    const c = await ready();
    vs.answers.warning.push(undefined);
    await c.deployRepo();
    assert.match(String(vs.calls.find((x) => x.kind === "warning")!.args[1].detail), /^The deploy window is closed \(release freeze\)/);
    assert.doesNotMatch(cliCalls(), /^preview$|deploy-json/m);
  } finally { delete process.env.DEPLOYS_FAKE_FREEZE_CLOSED; }
});

test("changed failed: nothing is called up to date, and deploying the repo does not say nothing waits", async () => {
  execFileSync("git", ["init", "-q", dir]);
  execFileSync("git", ["-C", dir, "remote", "add", "origin", "git@github.com:me/site.git"]);
  vs.workspace.workspaceFolders = [{ uri: { scheme: "file", fsPath: dir } }];
  process.env.DEPLOYS_FAKE_CHANGED_FAIL = "1";
  try {
    const c = await ready();
    assert.equal(c.status.text, "$(warning) waiting unknown");
    const item = c.getTreeItem(project(c, "site"));
    assert.match(String(item.description), /^waiting unknown · /);
    assert.equal((item.iconPath as { id: string }).id, "question");
    await c.deployRepo();
    assert.match(said("info")[0], /^What waits could not be read: .*timeout/);
  } finally { delete process.env.DEPLOYS_FAKE_CHANGED_FAIL; }
});

test("changed partly failed: what it listed waits, the rest is unknown", async () => {
  process.env.DEPLOYS_FAKE_PARTIAL = "1";
  try {
    const c = await ready();
    assert.match(c.status.text, /3 waiting.*waiting unknown/);
    assert.match(String(c.getTreeItem(project(c, "site")).description), /^waiting unknown/);
    assert.doesNotMatch(String(c.getTreeItem(project(c, "blog")).description), /unknown/);
  } finally { delete process.env.DEPLOYS_FAKE_PARTIAL; }
});

test("no projects, or none for this repo: never called up to date, and the waiting view says which", async () => {
  process.env.DEPLOYS_FAKE_NONE = "1";
  try {
    const c = await ready();
    assert.equal(c.status.text, "$(info) No projects");
    assert.doesNotMatch(String((c.status.tooltip as { value: string }).value), /Nothing is waiting/);
    ctl?.dispose();
  } finally { delete process.env.DEPLOYS_FAKE_NONE; }
  vs.settings.scope = "repo";
  assert.equal((await ready()).status.text, "$(info) No project for this repo");
  // The waiting view has one welcome text per state, so "no commits are waiting" only shows when that was read.
  const pkg = JSON.parse(readFileSync(path.resolve(__dirname, "../../package.json"), "utf8"));
  const when = (pkg.contributes.viewsWelcome as { view: string; contents: string; when: string }[])
    .filter((w) => w.view === "deployCenter.pending").map((w) => `${w.contents} ${w.when}`);
  assert.equal(when.length, 7);
  assert.ok(when.includes("%welcome.pending% deployCenter.state == ok && !deployCenter.waitingUnknown"));
  assert.ok(vs.calls.some((x) => x.args[1] === "deployCenter.waitingUnknown"));
});

test("the estimate (plan) is read again only when another commit waits", async () => {
  const plans = () => cliCalls().split("\n").filter((l) => l === "plan").length;
  const c = await ready();
  await c.refresh(); await c.costLoad;
  assert.equal(plans(), 1);
  assert.match(String((c.status.tooltip as { value: string }).value), /Next deploy: ≈ \$0\.42/);
  process.env.DEPLOYS_FAKE_HEAD = "abc1234";
  try {
    c.locate(); // the runner takes the environment when it is made
    await c.refresh(); await c.costLoad;
    assert.equal(plans(), 2);
  } finally { delete process.env.DEPLOYS_FAKE_HEAD; }
});

test("a build that fails later is said once, one already failed at the first read is not", async () => {
  const c = await ready();
  assert.deepEqual(said("error"), []); // worker had failed before
  process.env.DEPLOYS_FAKE_FAIL = "site";
  try {
    c.locate(); // the runner takes the environment when it is made
    await c.refresh(); await c.refresh();
    assert.deepEqual(said("error"), ["site: the build failed."]);
    assert.deepEqual(vs.calls.find((x) => x.kind === "error")!.args.slice(1), ["Copy for AI", "Show log"]);
  } finally { delete process.env.DEPLOYS_FAKE_FAIL; }
});

test("a followed deploy that fails is said once, not a second time by the refresh", async () => {
  const c = await ready();
  process.env.DEPLOYS_FAKE_FAIL = "app-web";
  try {
    c.locate();
    vs.answers.warning.push("Deploy");
    await c.deploy(project(c, "app-web"));
    await until(() => said("error").length > 0);
    await c.refresh();
    assert.deepEqual(said("error"), ["app-web: the build failed."]);
  } finally { delete process.env.DEPLOYS_FAKE_FAIL; }
});

test("no host answers: a read error, not \"no projects\"", async () => {
  process.env.DEPLOYS_FAKE_DOWN = "1";
  try {
    const c = await ready();
    assert.equal(c.status.text, "$(warning) Deploy Center");
  } finally { delete process.env.DEPLOYS_FAKE_DOWN; }
});

test("a state that could not be read in between does not make an old failure new", async () => {
  const c = await ready();
  process.env.DEPLOYS_FAKE_LOST = "worker";
  try {
    c.locate(); // the runner takes the environment when it is made
    await c.refresh();
  } finally { delete process.env.DEPLOYS_FAKE_LOST; }
  c.locate();
  await c.refresh();
  assert.deepEqual(said("error"), []);
});
