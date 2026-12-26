// Tests for integrations/protection-rule/: a fake GitHub API on this machine and a stand-in `deploys`. No network,
// no real App, made-up names. Run: node integrations/tests/protection-rule.test.mjs
import { spawn } from "node:child_process";
import { createHmac, generateKeyPairSync } from "node:crypto";
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { ciState, decide, parseConfig } from "../protection-rule/gate.mjs";

const here = dirname(fileURLToPath(import.meta.url));
let fails = 0;
const check = (name, ok, got) => {
  if (ok) console.log(`ok   ${name}`);
  else { console.log(`FAIL ${name}: ${typeof got === "string" ? got : JSON.stringify(got)}`); fails++; }
};

const head = "a".repeat(40);
const good = { verdict: "ok", risk: { level: "green" }, blockers: [], head };
check("gate: ok and green approves", decide(good, { state: "green" }, { sha: head }).state === "approved");
check("gate: a closed window rejects", decide({ verdict: "blocked", blockers: ["deploy window closed: Friday"] }, { state: "green" }).state === "rejected");
check("gate: red CI rejects", decide(good, { state: "red", failed: 1 }).state === "rejected");
check("gate: pending CI waits", decide(good, { state: "pending", running: 1 }).state === null);
check("gate: an unreadable preview waits", decide(null, { state: "green" }).state === null);
check("gate: unknown checks wait", decide(good, { state: "unknown" }).state === null);
check("gate: no checks wait, unless allowed", decide(good, { state: "none" }).state === null && decide(good, { state: "none" }, { sha: head, allowNoCi: true }).state === "approved");
check("gate: a red risk waits, unless allowed", decide({ verdict: "careful" }, { state: "green" }).state === null &&
  decide({ verdict: "careful", head }, { state: "green" }, { sha: head, allowRed: true }).state === "approved");
// A re-run of an old workflow: nothing waits and its old checks are green, but approving it would put production back.
{
  const old = decide({ verdict: "nothing-waits", risk: { level: "green" }, head }, { state: "green" }, { sha: "b".repeat(40) });
  check("gate: a commit that is not the branch head waits", old.state === null && /bbbbbbb.*aaaaaaa/.test(old.comment), old);
  check("gate: a preview without the branch head waits", decide({ verdict: "ok" }, { state: "green" }, { sha: head }).state === null);
}
check("gate: the asking run is not counted", ciState(
  [{ status: "waiting", details_url: "https://github.test/me/app/actions/runs/7/job/1" }, { status: "completed", conclusion: "success", details_url: "https://github.test/me/app/actions/runs/6/job/1" }],
  [], "me/app", "7").state === "green");
let threw = 0;
for (const bad of ["[]", '{"nope":{}}', '{"me/app":{"production":"a b"}}']) { try { parseConfig(bad); } catch { threw++; } }
check("config: bad files are refused", threw === 3, threw);

const tmp = mkdtempSync(join(tmpdir(), "gate-"));
const calls = [];   // what the fake GitHub was asked to post to the callback
let runs = [{ status: "completed", conclusion: "success", details_url: "" }];
let flaky = 1;      // the first check-runs call answers 502: tried again
let noToken = false;   // the token call answers 401
const api = createServer((req, res) => {
  const chunks = [];
  req.on("data", (c) => chunks.push(c));
  req.on("end", () => {
    const send = (status, o) => { res.writeHead(status, { "content-type": "application/json" }); res.end(JSON.stringify(o)); };
    if (req.url === "/app/installations/5/access_tokens") return noToken ? send(401, {}) : send(201, { token: "fake-installation-token" });
    if (req.url.includes("/check-runs")) return flaky-- > 0 ? send(502, {}) : send(200, { check_runs: runs });
    if (req.url.includes("/status")) return send(200, { total_count: 0, statuses: [] });
    if (req.url.endsWith("/deployment_protection_rule")) { calls.push({ auth: req.headers.authorization, ...JSON.parse(Buffer.concat(chunks)) }); return send(200, {}); }
    send(404, {});
  });
});
await new Promise((r) => api.listen(0, "127.0.0.1", r));
const base = `http://127.0.0.1:${api.address().port}`;

const bin = join(tmp, "deploys");
writeFileSync(bin, `#!/bin/sh\n[ "$*" = "preview app-web --json" ] || exit 2\ncat "${tmp}/preview.json"\n`);
chmodSync(bin, 0o755);
writeFileSync(join(tmp, "preview.json"), JSON.stringify(good));
writeFileSync(join(tmp, "rules.json"), JSON.stringify({ "me/app": { production: "app-web" } }));
const { privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048, privateKeyEncoding: { type: "pkcs8", format: "pem" }, publicKeyEncoding: { type: "spki", format: "pem" } });

async function start(extra, more = {}) {
  const p = spawn(process.execPath, [join(here, "../protection-rule/server.mjs"), "--config", join(tmp, "rules.json"), "--port", "0", ...extra], {
    env: { PATH: process.env.PATH, DEPLOYS_BIN: bin, GITHUB_API_URL: base, GITHUB_APP_ID: "1", GITHUB_APP_PRIVATE_KEY: privateKey,
      GITHUB_WEBHOOK_SECRET: "made-up-secret", DEPLOYS_GATE_RECHECK_SECONDS: "0.05", DEPLOYS_GATE_WAIT_MINUTES: "0", ...more },
    stdio: ["ignore", "pipe", "inherit"],
  });
  const url = await new Promise((resolve, reject) => {
    p.stdout.on("data", (d) => { const m = /(http:\/\/\S+\/webhook)/.exec(d); if (m) resolve(m[1]); });
    p.on("exit", (code) => reject(new Error(`server ended with ${code}`)));
  });
  return { p, url };
}

const payload = (over = {}) => ({
  action: "requested", environment: "production", installation: { id: 5 }, repository: { full_name: "me/app" },
  deployment: { sha: "a".repeat(40) }, deployment_callback_url: `${base}/repos/me/app/actions/runs/7/deployment_protection_rule`, ...over,
});
async function post(url, body, { sign = true, event = "deployment_protection_rule" } = {}) {
  const text = typeof body === "string" ? body : JSON.stringify(body);
  const res = await fetch(url, { method: "POST", body: text, headers: { "x-github-event": event,
    "x-hub-signature-256": "sha256=" + createHmac("sha256", sign ? "made-up-secret" : "wrong").update(text).digest("hex") } });
  return res.status;
}
const posted = async (n) => { for (let i = 0; i < 200 && calls.length < n; i++) await new Promise((r) => setTimeout(r, 25)); return calls[n - 1]; };

// A server is stopped only after it put the answered request away, or the next one would take it up again.
const pending = () => { try { return JSON.parse(readFileSync(join(tmp, "rules.json.pending.json"), "utf8")); } catch { return []; } };
const until = async (f) => { for (let i = 0; i < 200 && !f(); i++) await new Promise((r) => setTimeout(r, 25)); return f(); };
const settled = () => until(() => pending().length === 0);

let s = await start([]);
try {
  check("server: a wrong signature is 401", (await post(s.url, payload(), { sign: false })) === 401);
  check("server: not JSON is 400", (await post(s.url, "{nope")) === 400);
  check("server: a callback elsewhere is 400", (await post(s.url, payload({ deployment_callback_url: "https://evil.test/repos/me/app/actions/runs/7/deployment_protection_rule" }))) === 400);
  check("server: a missing commit is 400", (await post(s.url, payload({ deployment: {} }))) === 400);
  check("server: an unknown environment is 404", (await post(s.url, payload({ environment: "staging" }))) === 404);
  check("server: another event is ignored", (await post(s.url, {}, { event: "ping" })) === 200);
  check("server: a body over 1 MB is 413", (await post(s.url, "x".repeat(1024 * 1024 + 1))) === 413);
  check("server: GET is 405", (await fetch(s.url)).status === 405);
  check("server: nothing was posted for any of these", calls.length === 0, calls);
  check("server: a request is accepted", (await post(s.url, payload())) === 202);
  const dry = await posted(1);
  check("server: without --yes only a comment", dry && !("state" in dry) && /Would be: approved\./.test(dry.comment), dry);
  await settled();
} finally { s.p.kill(); }

s = await start(["--yes"]);
try {
  await post(s.url, payload());
  const yes = await posted(2);
  check("server: --yes approves with the installation token", yes?.state === "approved" && yes.environment_name === "production" && yes.auth === "Bearer fake-installation-token", yes);
  runs = [{ status: "completed", conclusion: "failure", details_url: "" }];
  await post(s.url, payload());
  check("server: red CI is rejected", (await posted(3))?.state === "rejected", calls[2]);
  runs = [{ status: "completed", conclusion: "success", details_url: "" }];
  await post(s.url, payload({ deployment: { sha: "b".repeat(40) } }));
  const stale = await posted(4);
  check("server: an older commit is left waiting, with a comment", stale && !("state" in stale) && /not the newest commit/.test(stale.comment), stale);
  writeFileSync(join(tmp, "preview.json"), "not json");
  await post(s.url, payload());
  const unread = await posted(5);
  check("server: an unreadable preview is never approved", unread && !("state" in unread) && unread.comment.startsWith("Waiting:"), unread);
  await settled();
  s.p.kill();

  // Open requests survive a restart, and every end of looking is said.
  writeFileSync(join(tmp, "preview.json"), JSON.stringify(good));
  runs = [{ status: "in_progress", details_url: "" }];
  calls.length = 0;
  s = await start(["--yes"]);
  await post(s.url, payload());
  check("expiry: a last comment says nobody looks any more", /^Waiting: CI .*not looking any more.*Redeliver/.test((await posted(1))?.comment), calls);
  check("expiry: the request is forgotten", await until(() => pending().length === 0), pending());
  s.p.kill();

  calls.length = 0;
  s = await start(["--yes"], { DEPLOYS_GATE_WAIT_MINUTES: "5" });
  await post(s.url, payload());
  await posted(1);
  check("restart: the open request is in the file", pending().length === 1, pending());
  s.p.kill();
  runs = [{ status: "completed", conclusion: "success", details_url: "" }];
  s = await start(["--yes"]);
  check("restart: it is taken up again and answered", (await posted(2))?.state === "approved", calls);
  check("restart: then forgotten", await until(() => pending().length === 0), pending());
  s.p.kill();

  const entry = (over) => JSON.stringify([{ repo: "me/app", environment: "production", sha: "a".repeat(40), installation: 5,
    callback: payload().deployment_callback_url, run: "7", deadline: Date.now() - 1000, ...over }]);
  calls.length = 0;
  writeFileSync(join(tmp, "rules.json.pending.json"), entry({}));
  s = await start(["--yes"]);
  const late = await posted(1);
  check("restart after the time ran out: a comment, never an approval", late && !("state" in late) && /ran out.*Redeliver/.test(late.comment), late);
  check("restart after the time ran out: forgotten", await until(() => pending().length === 0), pending());
  s.p.kill();

  calls.length = 0;
  writeFileSync(join(tmp, "rules.json.pending.json"), entry({ callback: "https://evil.test/repos/me/app/actions/runs/7/deployment_protection_rule" }));
  s = await start(["--yes"]);
  check("state file: a callback elsewhere is dropped", await until(() => pending().length === 0) && calls.length === 0, pending());
  s.p.kill();

  noToken = true;
  s = await start(["--yes"], { DEPLOYS_GATE_WAIT_MINUTES: "5" });
  await post(s.url, payload());
  await new Promise((r) => setTimeout(r, 500));
  check("token error: nothing posted, the request is kept for the next start", calls.length === 0 && pending().length === 1, pending());
  s.p.kill();
  noToken = false;
  s = await start(["--yes"]);
  check("token error: answered after the next start", (await posted(1))?.state === "approved", calls);
} finally {
  s.p.kill();
  api.close();
  rmSync(tmp, { recursive: true, force: true });
}
process.exit(fails ? 1 : 0);
