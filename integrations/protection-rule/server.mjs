#!/usr/bin/env node
// A GitHub deployment protection rule that asks Deploy Center: when a workflow reaches an environment with this rule,
// GitHub calls this server, which reads `deploys preview <project> --json` (deploy window, risk, budget, rules) and the
// checks of the commit, then answers. Node >= 22, no packages. See README.md.
//
//   node server.mjs --config rules.json [--yes] [--allow-red-risk] [--allow-no-ci] [--port 8787] [--host 127.0.0.1]
//
// Without --yes it only comments on the deployment (what it would do): an approval releases a deploy, and a rejection
// stops one, so neither happens unasked.
import { createServer } from "node:http";
import { execFile } from "node:child_process";
import { createSign } from "node:crypto";
import { readFileSync, renameSync, writeFileSync } from "node:fs";
import { parseArgs } from "node:util";
import { ciState, decide, parseConfig, parseRequest, verifySignature } from "./gate.mjs";

const MAX_BODY = 1024 * 1024;
const env = process.env;
const usage = "usage: node server.mjs --config rules.json [--yes] [--allow-red-risk] [--allow-no-ci] [--port 8787] [--host 127.0.0.1]";

function fail(msg) {
  console.error(`protection-rule: ${msg}`);
  process.exit(2);
}

let opts;
try {
  opts = parseArgs({
    options: {
      config: { type: "string" }, yes: { type: "boolean" }, "allow-red-risk": { type: "boolean" },
      "allow-no-ci": { type: "boolean" }, port: { type: "string", default: "8787" }, host: { type: "string", default: "127.0.0.1" },
    },
  }).values;
} catch (e) {
  fail(`${e.message}\n${usage}`);
}
if (!opts.config) fail(usage);
let rules, secret, key;
try {
  rules = parseConfig(readFileSync(opts.config, "utf8"));
} catch (e) {
  fail(`${opts.config}: ${e.message}`);
}
// Secrets come from the environment or a file, never from the command line.
const fromFile = (name) => (env[`${name}_FILE`] ? readFileSync(env[`${name}_FILE`], "utf8").trim() : env[name]);
try {
  secret = fromFile("GITHUB_WEBHOOK_SECRET");
  key = fromFile("GITHUB_APP_PRIVATE_KEY");
} catch (e) {
  fail(e.message);
}
const appId = env.GITHUB_APP_ID;
if (!secret || !key || !appId) fail("set GITHUB_APP_ID, GITHUB_APP_PRIVATE_KEY_FILE and GITHUB_WEBHOOK_SECRET_FILE");
const apiBase = (env.GITHUB_API_URL || "https://api.github.com").replace(/\/+$/, "");
if (!/^https:\/\/|^http:\/\/(127\.0\.0\.1|localhost)(:|\/|$)/.test(apiBase)) fail("GITHUB_API_URL must be https");
const deploys = env.DEPLOYS_BIN || "deploys";
const recheckMs = Number(env.DEPLOYS_GATE_RECHECK_SECONDS || 60) * 1000;
const waitMs = Number(env.DEPLOYS_GATE_WAIT_MINUTES || 30) * 60000;
if (!(recheckMs > 0) || !(waitMs >= 0)) fail("DEPLOYS_GATE_RECHECK_SECONDS and DEPLOYS_GATE_WAIT_MINUTES are numbers");

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
function appJwt() {
  const now = Math.floor(Date.now() / 1000);
  const head = `${b64({ alg: "RS256", typ: "JWT" })}.${b64({ iat: now - 60, exp: now + 540, iss: String(appId) })}`;
  return `${head}.${createSign("RSA-SHA256").update(head).sign(key, "base64url")}`;
}

// One call to GitHub: 15 s at most, a second and third try after a network error or a 5xx.
async function github(url, token, body) {
  let last;
  for (let tries = 0; tries < 3; tries++) {
    if (tries) await new Promise((r) => setTimeout(r, 500 * tries));
    try {
      const res = await fetch(url, {
        method: body === undefined ? "GET" : "POST",
        headers: {
          authorization: `Bearer ${token}`, accept: "application/vnd.github+json", "x-github-api-version": "2022-11-28",
          "user-agent": "deploy-center-protection-rule",
          ...(body === undefined ? {} : { "content-type": "application/json" }),
        },
        body: body === undefined || body === null ? undefined : JSON.stringify(body),
        redirect: "error",
        signal: AbortSignal.timeout(15000),
      });
      if (res.status >= 500) { last = new Error(`GitHub answered ${res.status}`); continue; }
      if (!res.ok) throw Object.assign(new Error(`GitHub answered ${res.status}`), { final: true });
      return res.status === 204 ? null : await res.json();
    } catch (e) {
      if (e.final) throw e;
      last = e;
    }
  }
  throw last;
}

function preview(project) {
  return new Promise((resolve) => {
    execFile(deploys, ["preview", project, "--json"], { timeout: 120000, maxBuffer: 4 * MAX_BODY }, (err, stdout) => {
      if (err) return resolve(null);
      try { resolve(JSON.parse(stdout)); } catch { resolve(null); }
    });
  });
}

async function checks(req, token) {
  const base = `${apiBase}/repos/${req.repo}/commits/${req.sha}`;
  try {
    const runs = [];
    for (let page = 1; ; page++) {
      const r = await github(`${base}/check-runs?per_page=100&page=${page}`, token);
      runs.push(...r.check_runs);
      if (r.check_runs.length < 100) break;
      if (page === 10) return { state: "unknown" };   // more than 1000: not all seen, so not judged
    }
    const st = await github(`${base}/status?per_page=100`, token);
    if (st.total_count > st.statuses.length) return { state: "unknown" };
    return ciState(runs, st.statuses, req.repo, req.run);
  } catch (e) {
    console.error(`protection-rule: checks of ${req.repo}: ${e.message}`);
    return { state: "unknown" };
  }
}

// Open requests are kept in a file and taken up again at the next start: GitHub does not deliver them a second time on
// its own. No secret in it. An entry goes when its deployment got a verdict or a last comment.
const stateFile = env.DEPLOYS_GATE_STATE || `${opts.config}.pending.json`;
const KEEP_MS = 30 * 24 * 3600000;   // GitHub itself gives up on a waiting job after 30 days
const AGAIN = "I am not looking any more: use Redeliver on this delivery in the GitHub App's settings to ask again.";
const open = new Map();   // callback -> {req, deadline}
function save() {
  try {
    writeFileSync(`${stateFile}.tmp`, JSON.stringify([...open.values()]) + "\n", { mode: 0o600 });
    renameSync(`${stateFile}.tmp`, stateFile);
  } catch (e) {
    console.error(`protection-rule: ${stateFile}: ${e.message}`);
  }
}

const token = async (req) => (await github(`${apiBase}/app/installations/${req.installation}/access_tokens`, appJwt(), null)).token;
const post = (req, tok, comment, state) =>
  github(req.callback, tok, { environment_name: req.environment, comment, ...(state ? { state } : {}) });
const withAgain = (text) => `${text.slice(0, 999 - AGAIN.length)} ${AGAIN}`;
const log = (req, what) => console.log(`protection-rule: ${req.repo} ${req.environment} ${req.sha.slice(0, 7)}: ${what}`);

async function handle(req, project, deadline) {
  let said = "";
  for (;;) {
    const tok = await token(req);
    const verdict = decide(await preview(project), await checks(req, tok),
      { sha: req.sha, allowRed: opts["allow-red-risk"], allowNoCi: opts["allow-no-ci"] });
    const { state } = verdict;
    let comment = (opts.yes ? verdict.comment : `Without --yes nothing is approved or rejected. Would be: ${state ?? "waiting"}. ${verdict.comment}`).slice(0, 1000);
    const act = opts.yes ? state : null;
    const last = !state && Date.now() + recheckMs > deadline;
    if (last) comment = withAgain(comment);
    if (act || comment !== said) {   // the same comment is not repeated on every look
      try {
        await post(req, tok, comment, act);
      } catch (e) {
        throw Object.assign(e, { refused: e.final });   // the deployment does not take an answer (any more)
      }
      log(req, `${act ?? "comment"}: ${comment}`);
      said = comment;
    }
    if (state || last) return;
    await new Promise((r) => setTimeout(r, recheckMs));
  }
}

// One open request to its end. After an error (or when its time passed while the server was down) a last comment is
// written; if even that does not reach GitHub (no token, no network), the entry stays for the next start.
async function run(req, project, deadline, late) {
  const done = () => { open.delete(req.callback); save(); };
  let why = "Waiting: the time to look for an answer ran out while the server was not running.";
  if (!late) {   // a new request is looked at once even with no waiting time
    try {
      await handle(req, project, deadline);
      return done();
    } catch (e) {
      console.error(`protection-rule: ${req.repo} ${req.environment}: ${e.message}`);
      if (e.refused) return done();
      why = "Waiting: an error stopped the protection rule (see its log).";
    }
  }
  try {
    const comment = withAgain(why);
    await post(req, await token(req), comment);
    log(req, `comment: ${comment}`);
    done();
  } catch (e) {
    console.error(`protection-rule: ${req.repo} ${req.environment}: no last comment: ${e.message}`);
  }
}

const busy = new Set();
function take(req, project, deadline, late = false) {
  busy.add(req.callback);
  open.set(req.callback, { ...req, deadline });
  save();
  run(req, project, deadline, late)
    .catch((e) => console.error(`protection-rule: ${req.repo} ${req.environment}: ${e.message}`))
    .finally(() => busy.delete(req.callback));
}

// What was open when the server stopped. Each entry is checked like a delivery: its callback gets the token.
function resume() {
  let list = [];
  try {
    list = JSON.parse(readFileSync(stateFile, "utf8"));
  } catch (e) {
    if (e.code !== "ENOENT") console.error(`protection-rule: ${stateFile}: ${e.message}`);
  }
  for (const x of Array.isArray(list) ? list : []) {
    const req = parseRequest({ repository: { full_name: x?.repo }, environment: x?.environment, deployment: { sha: x?.sha },
      installation: { id: x?.installation }, deployment_callback_url: x?.callback }, apiBase);
    const project = req.error ? null : rules.get(`${req.repo.toLowerCase()} ${req.environment}`);
    if (project && Number.isFinite(x.deadline) && Date.now() < x.deadline + KEEP_MS) take(req, project, x.deadline, Date.now() > x.deadline);
  }
  save();
}

function answer(res, status, message) {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify({ message }) + "\n");
}

const server = createServer((request, res) => {
  if (request.url !== "/webhook") return answer(res, 404, "POST /webhook");
  if (request.method !== "POST") return answer(res, 405, "POST /webhook");
  const chunks = [];
  let size = 0;
  request.on("data", (c) => {
    size += c.length;
    if (size <= MAX_BODY) chunks.push(c);
  });
  request.on("end", () => {
    try {
      if (size > MAX_BODY) return answer(res, 413, "the request is larger than 1 MB");
      const body = Buffer.concat(chunks);
      if (!verifySignature(secret, body, request.headers["x-hub-signature-256"])) return answer(res, 401, "the signature does not match");
      const event = request.headers["x-github-event"];
      if (event !== "deployment_protection_rule") return answer(res, 200, "ignored: not a deployment protection rule");
      let payload;
      try { payload = JSON.parse(body.toString("utf8")); } catch { return answer(res, 400, "the body is not JSON"); }
      if (payload?.action !== "requested") return answer(res, 200, "ignored: nothing was requested");
      const req = parseRequest(payload, apiBase);
      if (req.error) return answer(res, 400, req.error);
      const project = rules.get(`${req.repo.toLowerCase()} ${req.environment}`);
      if (!project) return answer(res, 404, "no rule for this repository and environment");
      if (busy.has(req.callback)) return answer(res, 202, "already being looked at");
      if (busy.size >= 20) return answer(res, 429, "too many deployments at once; redeliver later");
      take(req, project, Date.now() + waitMs);
      return answer(res, 202, "looking");
    } catch (e) {
      console.error(`protection-rule: ${e.message}`);
      return answer(res, 500, "internal error");
    }
  });
});
server.requestTimeout = 30000;
server.listen(Number(opts.port), opts.host, () => {
  resume();
  console.log(`protection-rule: listening on http://${opts.host}:${server.address().port}/webhook (${opts.yes ? "answers" : "comments only; --yes to approve and reject"})`);
});
