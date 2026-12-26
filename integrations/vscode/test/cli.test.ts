import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import * as path from "node:path";
import { test } from "node:test";
import { APP_CLI, candidates, cancelArgs, canCancel, canPreview, canRollback, capsOf, KNOWN_CAPS, parseCaps, setCaps, helpHasRollbackDry, parseDeployPreview, parseRollbackDry, rollbackDryArgs, rollbackArgs, rollbackTargetArg, childEnv, deployArgs, deployFailure, errorLine, findCli, loadProjects, makeRunner, parseDeploy, projectArgs, urlIn } from "../src/cli";
import { summarize } from "../src/model";
import { scopeProjects } from "../src/repo";

// The bundle lives in out/test/; the fixtures stay in test/fixtures/.
const FAKE = path.resolve(__dirname, "../../test/fixtures/deploys");
// The test's own DEPLOYS_FAKE_* switches are added after childEnv, which lets only the allowlisted variables through.
const runner = (env: Record<string, string> = {}) => makeRunner(FAKE, { ...childEnv(process.env), ...env });

test("findCli: setting, then the app, then ~/Applications, then PATH", () => {
  const home = "/h";
  const only = (...ok: string[]) => (p: string) => ok.includes(p);
  const userApp = "/h/Applications/Deploy Center.app/Contents/Resources/deploys";
  assert.deepEqual(candidates({ home, envPath: "/a:/b" }).slice(0, 4), [APP_CLI, userApp, "/a/deploys", "/b/deploys"]);
  assert.equal(findCli({ home, envPath: "/a", exists: only(APP_CLI, userApp, "/a/deploys") }), APP_CLI);
  assert.equal(findCli({ home, envPath: "/a", exists: only(userApp, "/a/deploys") }), userApp);
  assert.equal(findCli({ home, envPath: "/a:/b", exists: only("/b/deploys") }), "/b/deploys");
  assert.equal(findCli({ home, envPath: "/a", exists: only() }), null);
  assert.equal(findCli({ home, setting: "~/bin/deploys", exists: only("/h/bin/deploys", APP_CLI) }), "/h/bin/deploys");
  // A wrong setting is reported as missing, not replaced by another copy behind the user's back.
  assert.equal(findCli({ home, setting: "/nope", exists: only(APP_CLI) }), null);
});

test("findCli finds a real executable on PATH", () => {
  assert.equal(findCli({ home: "/nonexistent", envPath: path.dirname(FAKE) }), FAKE);
});

test("loadProjects: both reads merged; the folder's repo picks its projects", async () => {
  const l = await loadProjects(runner(), 10_000);
  assert.equal(l.failed, false); assert.equal(l.warning, null);
  assert.deepEqual(l.projects.map((p) => p.name), ["worker", "docs", "api", "app-web", "blog", "site"]);
  const mine = scopeProjects(l.projects, ["git@github.com:me/app.git"], "auto");
  assert.equal(mine.matched, true);
  assert.deepEqual(mine.projects.map((p) => p.name), ["worker", "api", "app-web"]);
  assert.deepEqual(summarize(mine.projects), { waiting: 2, commits: 4, commitsPartial: true, building: 0, failed: 1 });
  assert.deepEqual(summarize(l.projects), { waiting: 3, commits: 5, commitsPartial: true, building: 1, failed: 1 });
});

test("loadProjects: a partial read keeps the list and warns", async () => {
  const l = await loadProjects(runner({ DEPLOYS_FAKE_PARTIAL: "1" }), 10_000);
  assert.equal(l.failed, false);
  assert.equal(l.projects.filter((p) => p.waiting).length, 3);
  assert.equal(l.warning, "render api: branch head unknown");
});

test("loadProjects: changed failing still shows building and failed", async () => {
  const l = await loadProjects(runner({ DEPLOYS_FAKE_CHANGED_FAIL: "1" }), 10_000);
  assert.equal(l.failed, false);
  assert.equal(l.projects.filter((p) => p.waiting).length, 0);
  assert.equal(l.projects.filter((p) => p.failed).length, 1);
  assert.match(l.warning ?? "", /could not read render: timeout/);
});

test("loadProjects: an older CLI without repo in status still matches waiting projects", async () => {
  const l = await loadProjects(runner({ DEPLOYS_FAKE_OLD_STATUS: "1" }), 10_000);
  const mine = scopeProjects(l.projects, ["https://github.com/me/app"], "repo");
  assert.deepEqual(mine.projects.map((p) => p.name), ["api", "app-web"]);
});

test("a CLI that does not answer is stopped at the timeout", async () => {
  const t = Date.now();
  const l = await loadProjects(runner({ DEPLOYS_FAKE_SLEEP: "20.31" }), 500);
  assert.ok(Date.now() - t < 5000, "gave up in time");
  assert.equal(l.failed, true);
  assert.match(l.warning ?? "", /did not answer in time/);
});

test("a timeout also stops what the CLI started (its process group)", async () => {
  const dir = mkdtempSync(path.join(tmpdir(), "dc-"));
  try {
    const pidfile = path.join(dir, "pid");
    // 2 s: with every test file running at once, bash can take longer than half a second to start the sleep.
    const r = await runner({ DEPLOYS_FAKE_SLEEP: "20.32", DEPLOYS_FAKE_PIDFILE: pidfile })(["changed", "--json"], 2000);
    assert.equal(r.timedOut, true);
    const pid = Number(readFileSync(pidfile, "utf8").trim());
    assert.ok(pid > 0, "the child wrote its pid");
    // A killed process whose parent is gone can stay a zombie where nothing reaps it (a container without an init):
    // it is not running, so it counts as gone.
    const zombie = () => { try { return /^\d+ \(.*\) Z/.test(readFileSync(`/proc/${pid}/stat`, "utf8")); } catch { return false; } };
    let alive = true;
    for (let i = 0; i < 30 && alive; i++) {
      try { process.kill(pid, 0); if (zombie()) alive = false; else await new Promise((res) => setTimeout(res, 100)); } catch { alive = false; }
    }
    assert.equal(alive, false, "the sleep behind the CLI is gone");
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test("a CLI that cannot start is an error, not a hang", async () => {
  const r = await makeRunner("/nonexistent/deploys")(["changed", "--json"], 2000);
  assert.equal(r.code, 1);
  assert.equal(r.timedOut, false);
  assert.match(r.stderr, /ENOENT/);
});

test("a CLI that prints more than the limit is stopped with a plain message, not a cut text", async () => {
  const dir = mkdtempSync(path.join(tmpdir(), "dc-big-"));
  try {
    const bin = path.join(dir, "deploys");
    writeFileSync(bin, "#!/bin/sh\nexec yes 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n");
    chmodSync(bin, 0o755);
    const r = await makeRunner(bin)(["journal", "export"], 20000);
    assert.notEqual(r.code, 0);
    assert.equal(r.stdout, "");
    assert.match(r.stderr, /printed more than 32 MB/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test("arguments are passed as they are, never through a shell", async () => {
  const dir = mkdtempSync(path.join(tmpdir(), "dc-"));
  try {
    const log = path.join(dir, "args");
    const name = "x; touch pwned $(id) `id` 'q\"";
    const r = await runner({ DEPLOYS_FAKE_ARGS_LOG: log })(deployArgs({ platform: "vercel", name }), 5000);
    assert.equal(r.code, 2);
    assert.deepEqual(readFileSync(log, "utf8").split("\n").slice(0, 4), ["3", "vercel", "deploy-json", name]);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test("deploy start: success and a refused start", async () => {
  const run = runner();
  const ok = await run(deployArgs({ platform: "vercel", name: "app-web" }), 5000);
  assert.deepEqual(parseDeploy(ok.stdout), { id: "dpl_1", url: "https://app-web-abc.vercel.app", state: "QUEUED" });
  const bad = await run(deployArgs({ platform: "render", name: "api" }), 5000);
  assert.equal(bad.code, 1);
  assert.equal(parseDeploy(bad.stdout), null);
  // A start the host has not listed yet (Netlify, GitHub Pages, Railway): started, without an id.
  assert.deepEqual(parseDeploy('{"id":null,"url":null,"state":"enqueued","phase":"queued"}'), { id: null, url: null, state: "enqueued" });
  assert.equal(parseDeploy('{"id":null}'), null);
  assert.equal(parseDeploy('[{"id":"x"}]'), null);
  assert.equal(errorLine(bad, "deploy"), "render-x is being started already (wait a minute)");
});

test("logs come back with stdin closed and NO_COLOR set", async () => {
  const r = await runner()(["logs", "worker", "200"], 5000);
  assert.equal(r.code, 0);
  assert.match(r.stdout, /npm ERR! missing script/);
  assert.equal(childEnv({ PATH: "/x" }).NO_COLOR, "1");
  // An allowlist: the editor's own tokens and programs-running variables stay out, the CLI's own keys go in.
  const e = childEnv({ PATH: "/x", HOME: "/h", NPM_TOKEN: "t", OPENAI_API_KEY: "k", GIT_ASKPASS: "/bin/evil", GIT_SSH_COMMAND: "x", VERCEL_TOKEN: "v", DEPLOYS_CONFIG: "/c", RENDER_API_KEY: "r" });
  assert.deepEqual(Object.keys(e).sort(), ["DEPLOYS_CONFIG", "DEPLOYS_SOURCE", "HOME", "NO_COLOR", "PATH", "RENDER_API_KEY", "VERCEL_TOKEN"]);
  assert.equal(e.DEPLOYS_SOURCE, "vscode");
  assert.ok(childEnv({ PATH: "/x" }).PATH?.startsWith("/x:"));
  // DEPLOYS_PASS_ENV adds names for a key command (op, Vault), never ones that make bash or git run code.
  const p = childEnv({ PATH: "/x", FLY_API_TOKEN: "f", OP_SERVICE_ACCOUNT_TOKEN: "o", OP_OTHER: "n", BASH_ENV: "/e", GIT_ASKPASS: "/a", DEPLOYS_PASS_ENV: "OP_SERVICE_ACCOUNT_TOKEN, BASH_ENV,GIT_ASKPASS" });
  assert.deepEqual(Object.keys(p).sort(), ["DEPLOYS_PASS_ENV", "DEPLOYS_SOURCE", "FLY_API_TOKEN", "NO_COLOR", "OP_SERVICE_ACCOUNT_TOKEN", "PATH"]);
});

test("urlIn and errorLine", () => {
  assert.equal(urlIn("https://example.test/a\n"), "https://example.test/a");
  assert.equal(urlIn(""), null);
  assert.equal(errorLine({ code: 1, stdout: "", stderr: "\u001b[31mError:\u001b[0m boom\n\n", timedOut: false }, "x"), "boom");
  assert.equal(errorLine({ code: 3, stdout: "", stderr: "", timedOut: false }, "x"), "x failed (exit 3).");
});

test("projectArgs: logs, notes and open take the ref", () => {
  assert.deepEqual(projectArgs("logs", { ref: "render:web" }, "200"), ["logs", "render:web", "200"]);
  assert.deepEqual(projectArgs("open", { ref: "web" }, "--dashboard"), ["open", "web", "--dashboard"]);
  assert.deepEqual(deployArgs({ platform: "netlify", name: "site" }), ["netlify", "deploy-json", "site"]);
});

test("deployArgs pins the confirmed commit only where the platform can, and only real hex", () => {
  assert.deepEqual(deployArgs({ platform: "vercel", name: "a" }, false, "abc1234"), ["vercel", "deploy-json", "a", "--sha", "abc1234"]);
  assert.deepEqual(deployArgs({ platform: "netlify", name: "a" }, false, "abc1234"), ["netlify", "deploy-json", "a"]);
  assert.deepEqual(deployArgs({ platform: "vercel", name: "a" }, true, "abc1234"), ["vercel", "deploy-json", "a", "--preview"]);
  assert.deepEqual(deployArgs({ platform: "render", name: "a" }, false, "x; rm -rf"), ["render", "deploy-json", "a"]);
});

test("canPreview follows the platforms' caps", () => {
  for (const p of ["vercel", "cloudflare", "amplify"]) assert.equal(canPreview({ platform: p }), true, p);
  for (const p of ["render", "netlify", "coolify", "digitalocean", "hook"]) assert.equal(canPreview({ platform: p }), false, p);
});

test("an observer-mode refusal reaches the message as one line", async () => {
  const r = await runner({ DEPLOYS_FAKE_OBSERVER: "1" })(deployArgs({ platform: "vercel", name: "app-web" }), 5000);
  assert.equal(r.code, 1);
  assert.match(errorLine(r, "deploy"), /^Observer mode/);
});

test("a deploy start that timed out may have started: the text says so", async () => {
  const r = await runner({ DEPLOYS_FAKE_SLEEP: "20.33" })(["vercel", "deploy-json", "app-web"], 300);
  assert.equal(r.timedOut, true);
  assert.match(deployFailure(r), /may have started anyway/);
  assert.equal(deployFailure({ code: 1, stdout: "", stderr: "Error: boom", timedOut: false }), "boom");
});

test("parseCaps reads providers --json; junk is null", () => {
  const m = parseCaps('[{"id":"x","caps":{"rollback":true,"cancel":"yes"}},{"id":7},{"caps":{}},null]');
  assert.deepEqual(m?.get("x"), { preview: false, rollback: true, cancel: false, sha: false });
  assert.equal(m?.size, 1);
  assert.equal(parseCaps('[{"id":"fly","deployMeans":"restart","caps":{}}]')?.get("fly")?.means, "restart");
  assert.equal(parseCaps('[{"id":"vercel","deployMeans":"build","caps":{}}]')?.get("vercel")?.means, undefined);
  for (const bad of ["", "{}", "[]", "not json", '[{"id":"x"}]']) assert.equal(parseCaps(bad), null, bad);
});

test("caps: what the CLI said wins over the built-in list; an unknown platform can do nothing", () => {
  try {
    assert.equal(canRollback({ platform: "netlify" }), true);
    assert.equal(canCancel({ platform: "cloudflare" }), false);
    assert.equal(canRollback({ platform: "hook" }), false);
    assert.deepEqual(capsOf("nope"), { preview: false, rollback: false, cancel: false, sha: false });
    setCaps(new Map([["netlify", { preview: false, rollback: false, cancel: false, sha: true }]]));
    assert.equal(canRollback({ platform: "netlify" }), false);
    assert.deepEqual(deployArgs({ platform: "netlify", name: "s" }, false, "abcdef1"), ["netlify", "deploy-json", "s", "--sha", "abcdef1"]);
    // a platform the CLI did not list falls back to the built-in list
    assert.equal(canRollback({ platform: "render" }), true);
  } finally { setCaps(null); }
  assert.deepEqual(cancelArgs({ platform: "render", name: "api" }), ["render", "cancel", "api", "--yes"]);
  assert.ok(Object.keys(KNOWN_CAPS).length >= 10);
});

test("rollback --dry-run is only for a CLI whose help names it", () => {
  assert.equal(helpHasRollbackDry("  deploys rollback <p> [<id>] [--dry-run]   production back"), true);
  assert.equal(helpHasRollbackDry("  deploys rollback <p> [<id>]   production back\n  deploys deploy <p> [--dry-run]"), false);
  assert.equal(helpHasRollbackDry(""), false);
  assert.deepEqual(rollbackDryArgs({ ref: "vercel:web" }), ["rollback", "vercel:web", "--dry-run", "--json"]);
});

test("rollback takes the target the dry run named: the id, on Coolify the commit", () => {
  const d = parseRollbackDry('{"known":true,"started":false,"target":{"id":"d1","sha":"abc1234"}}')!;
  assert.deepEqual(rollbackArgs({ platform: "vercel", name: "web" }, rollbackTargetArg("vercel", d)), ["vercel", "rollback", "web", "d1", "--yes"]);
  assert.equal(rollbackTargetArg("coolify", d), "abc1234");
  assert.equal(rollbackTargetArg("vercel", { ...d, id: "--dry-run" }), null);
  assert.deepEqual(rollbackArgs({ platform: "vercel", name: "web" }, null), ["vercel", "rollback", "web", "--yes"]);
});

test("parseRollbackDry: only an answer that says nothing started", () => {
  assert.deepEqual(parseRollbackDry('{"known":true,"started":false,"target":{"id":"d1","sha":"abc","createdAt":5,"wasLive":false,"liveId":"d2"}}'),
    { known: true, id: "d1", sha: "abc", createdAt: 5, wasLive: false, liveId: "d2" });
  assert.equal(parseRollbackDry('{"known":true,"target":{"id":"d1"}}'), null);
  assert.equal(parseRollbackDry('{"known":true,"started":true,"target":{"id":"d1"}}'), null);
  assert.equal(parseRollbackDry("[]"), null);
  assert.equal(parseRollbackDry('{"known":true,"started":false,"target":null}')?.known, false);
});

test("parseDeployPreview: only an answer that started nothing; junk fields are dropped", () => {
  const pv = parseDeployPreview('{"verdict":"ok","startedNothing":true,"commits":{"count":2},"risk":{"level":"yellow","reasons":["a",3,""]},"freeze":{"denied":false},"rule":{"name":"r"},"budget":null,"checklist":["x",null]}');
  assert.deepEqual(pv, { verdict: "ok", commits: 2, risk: { level: "yellow", reasons: ["a"] }, freeze: { denied: false, reason: null }, rule: null, budget: null, checklist: ["x"] });
  assert.equal(parseDeployPreview('{"verdict":"ok"}'), null);
  assert.equal(parseDeployPreview('{"verdict":"ok","startedNothing":false}'), null);
  assert.equal(parseDeployPreview("Error"), null);
});
