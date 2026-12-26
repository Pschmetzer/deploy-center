// integrations/worker/: signatures, tokens, what counts as waiting, and the local server on a free port. No network beyond 127.0.0.1.
import { createHmac } from "node:crypto";
import { spawn, spawnSync } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import worker from "../worker/worker.mjs";
const here = join(dirname(fileURLToPath(import.meta.url)), "../worker");
let fails = 0;
const expect = (name, got, want) => { const [g, w] = [JSON.stringify(got), JSON.stringify(want)]; if (g !== w) fails++; console.log(g === w ? `ok   worker: ${name}` : `FAIL worker: ${name}: expected ${w}, got ${g}`); };
const store = new Map();
const WAITING = {
  get: async (k) => (store.has(k) ? JSON.parse(store.get(k)) : null), put: async (k, v) => void store.set(k, v), delete: async (k) => void store.delete(k),
  // One key a page, as KV does with many: the cursor has to be followed.
  list: async ({ cursor } = {}) => { const all = [...store.keys()], i = Number(cursor ?? 0); return { keys: all.slice(i, i + 1).map((name) => ({ name })), list_complete: i + 1 >= all.length, cursor: String(i + 1) }; },
};
const env = { GITHUB_WEBHOOK_SECRET: "hook-secret", LIVE_TOKEN: "live-token", READ_TOKEN: "read-token", WAITING };
const sha = (c) => c.repeat(40);
const push = (o = {}) => ({ ref: "refs/heads/main", after: sha("b"), repository: { full_name: "acme/web", default_branch: "main" }, commits: [{ id: sha("a"), message: "first\nbody", author: { name: "Kim" } }, { id: sha("b"), message: "second \u202eevil", author: { name: "Sam" } }], ...o });
const sign = (body, key = "hook-secret") => `sha256=${createHmac("sha256", key).update(body).digest("hex")}`;
const hook = (o, { sig, event = "push", e = env } = {}) => { const body = JSON.stringify(o); return worker.fetch(new Request("https://w.example/github", { method: "POST", body, headers: { "x-github-event": event, "x-hub-signature-256": sig ?? sign(body) } }), e); };
const live = (o, token = "live-token") => worker.fetch(new Request("https://w.example/live", { method: "POST", body: JSON.stringify(o), headers: { authorization: `Bearer ${token}` } }), env);
const list = (q = "", token = "read-token", e = env) => worker.fetch(new Request(`https://w.example/waiting${q}`, { headers: { authorization: `Bearer ${token}` } }), e);
const names = async () => (await (await list()).json()).repos.map((r) => [r.repo, r.waiting]);

expect("a wrong signature is refused", [(await hook(push(), { sig: sign("x") })).status, (await hook(push(), { sig: "" })).status, store.size], [401, 401, 0]);
expect("no secret set: closed, not open", [(await hook(push(), { e: { WAITING } })).status, (await list("", "undefined", { WAITING })).status, (await list("", "", { WAITING })).status], [503, 401, 401]);
expect("a push notes its commits", [(await hook(push())).status, await names()], [200, [["acme/web", 2]]]);
const c = (await (await list()).json()).repos[0].commits;
expect("titles: one line, no direction characters", c.map((x) => x.title), ["first", "second  evil"]);
await hook(push());
expect("the same push again counts once", await names(), [["acme/web", 2]]);
await hook(push({ ref: "refs/heads/feature", after: sha("c") })); await hook({ zen: "x" }, { event: "ping" });
expect("another branch and a ping change nothing", await names(), [["acme/web", 2]]);
await hook(push({ repository: { full_name: "acme/api", default_branch: "main" } }));
expect("two repos, over two pages of the store", (await names()).length, 2);
expect("the badge", await (await list("?format=badge")).json(), { schemaVersion: 1, label: "waiting", message: "2", color: "yellow" });
expect("the read token cannot say what is live, and the other way round", [(await live({ repo: "acme/web", sha: sha("a") }, "read-token")).status, (await list("", "live-token")).status], [401, 401]);
expect("live up to the first commit", [(await (await live({ repo: "acme/web", sha: sha("a") })).json()).waiting, (await names()).find((r) => r[0] === "acme/web")[1]], [1, 1]);
expect("an unknown commit hides nothing", await (await live({ repo: "acme/web", sha: sha("e") })).json(), { repo: "acme/web", waiting: 1, known: false });
await hook(push({ forced: true, after: sha("d"), commits: [{ id: sha("d"), message: "rewritten", author: { name: "Kim" } }] }));
// An amend and push --force names only the new commit: the earlier ones still wait.
expect("a forced push keeps what waited", (await names()).find((r) => r[0] === "acme/web"), ["acme/web", 2]);
const forced = async () => (await (await list()).json()).repos.find((r) => r.repo === "acme/web");
expect("and marks the history as rewritten", [(await forced()).rewritten, /acme\/web: 2 waiting .*\(history rewritten\)/.test(await (await list("?format=text")).text())], [true, true]);
await live({ repo: "acme/web", sha: sha("d") }); await live({ repo: "acme/api", sha: sha("b") });
expect("the head is live: nothing waits", await (await list("?format=text")).text(), "Nothing is waiting.\n");
// The case of a repo's name does not matter; the list shows it as GitHub writes it.
store.clear();
await hook(push({ repository: { full_name: "Acme/Web", default_branch: "main" } }));
expect("live finds the repo in another case", await (await live({ repo: "acme/web", sha: sha("a") })).json(), { repo: "acme/web", waiting: 1, known: true });
expect("one key in lower case, the written name shown", [[...store.keys()], await names()], [["acme/web"], [["Acme/Web", 1]]]);
// A list noted under the written name, by the version before.
store.clear(); store.set("Acme/Web", JSON.stringify({ head: sha("b"), commits: [{ sha: sha("a"), title: "first", author: "Kim", at: "2027-01-01T00:00:00Z" }], dropped: 0 }));
await hook(push({ repository: { full_name: "acme/web", default_branch: "main" } }));
expect("an older list is carried on under the new key", [[...store.keys()], await names()], [["acme/web"], [["acme/web", 2]]]);
store.clear(); store.set("Acme/Web", JSON.stringify({ head: sha("b"), commits: [{ sha: sha("b"), title: "second", author: "Sam", at: "2027-01-01T00:00:00Z" }], dropped: 0 }));
expect("and /live clears an older list too", [(await (await live({ repo: "acme/web", sha: sha("b") })).json()).waiting, [...store.keys()], await names()], [0, ["acme/web"], []]);
store.clear();

expect("odd names are refused", [(await live({ repo: "../x", sha: sha("a") })).status, (await hook(push({ repository: { full_name: "a", default_branch: "main" } }))).status], [400, 400]);
expect("other addresses", [(await worker.fetch(new Request("https://w.example/"), env)).status, (await worker.fetch(new Request("https://w.example/live"), env)).status], [404, 404]);

// --- local.mjs and the hook ---
const tmp = mkdtempSync(join(tmpdir(), "worker-")), file = join(tmp, "w.json");
const child = spawn(process.execPath, [join(here, "local.mjs"), "--port", "0", "--file", file], { env: { PATH: process.env.PATH, GITHUB_WEBHOOK_SECRET: "hook-secret", LIVE_TOKEN: "live-token", READ_TOKEN: "read-token" }, stdio: ["ignore", "pipe", "inherit"] });
try {
  const base = await new Promise((ok, no) => { child.stdout.on("data", (d) => ok(String(d).match(/http:\S+/)[0])); child.on("exit", () => no(new Error("local.mjs ended"))); setTimeout(() => no(new Error("local.mjs did not start")), 15000).unref(); });
  const send = (repo) => { const body = JSON.stringify(push({ repository: { full_name: repo, default_branch: "main" } })); return fetch(`${base}/github`, { method: "POST", body, headers: { "x-github-event": "push", "x-hub-signature-256": sign(body) } }); };
  await Promise.all(["acme/a", "acme/b", "acme/c"].map(send));
  const waiting = async () => (await (await fetch(`${base}/waiting`, { headers: { authorization: "Bearer read-token" } })).json()).repos.map((r) => r.repo).sort();
  expect("local: three pushes at once are all kept, in a file for this user only", [await waiting(), Object.keys(JSON.parse(readFileSync(file, "utf8"))).length, statSync(file).mode & 0o777], [["acme/a", "acme/b", "acme/c"], 3, 0o600]);
  mkdirSync(join(tmp, "conf")); writeFileSync(join(tmp, "conf/waiting-repos.json"), '{"web":"acme/a"}');
  // The real curl, not the stand-in that run.sh puts in front.
  const hookRun = (vars) => spawnSync("bash", [join(here, "post-deploy-live.sh")], { encoding: "utf8", timeout: 30000, env: { PATH: "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin", HOME: tmp, DEPLOYS_CONFIG: join(tmp, "conf"), WAITING_URL: base, WAITING_TOKEN: "live-token", DEPLOYS_SHA: sha("b"), ...vars } });
  hookRun({ DEPLOYS_PROJECT: "web", DEPLOYS_TARGET: "preview" }); hookRun({ DEPLOYS_PROJECT: "other" });
  expect("hook: a preview and an unknown project say nothing", (await waiting()).length, 3);
  const h = hookRun({ DEPLOYS_PROJECT: "web" });
  expect("hook: a production start takes the repo off the list", [h.status, h.stderr, await waiting()], [0, "", ["acme/b", "acme/c"]]);
  expect("hook: plain http to another machine is refused", hookRun({ DEPLOYS_PROJECT: "web", WAITING_URL: "http://w.example" }).stderr.trim(), "waiting: WAITING_URL needs https://");
} catch (e) { fails++; console.log(`FAIL worker: local: ${e.message}`); }
finally { child.kill(); rmSync(tmp, { recursive: true, force: true }); }
process.exit(fails ? 1 : 0);
