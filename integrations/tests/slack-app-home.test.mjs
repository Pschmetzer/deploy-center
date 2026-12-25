// examples/slack-app-home: the worker with a stand-in KV and Slack, and report.sh with a stand-in deploys. No network
// outside 127.0.0.1, no real account.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { createHmac } from "node:crypto";
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { handle, view } from "../../examples/slack-app-home/worker.mjs";

const kv = new Map();
const env = {
  SLACK_SIGNING_SECRET: "sign-me", SLACK_BOT_TOKEN: "bot-token", SLACK_USERS: "U111, U222", REPORT_TOKEN: "report-token",
  WAITING: { get: async (k) => (kv.has(k) ? JSON.parse(kv.get(k)) : null), put: async (k, v) => void kv.set(k, v) },
};
const sent = [];
const slack = async (url, init) => { sent.push({ url, init, body: JSON.parse(init.body) }); return new Response('{"ok":true}'); };
const call = (path, body, headers = {}, e = env, method = "POST") =>
  handle(new Request(`https://w.example.com${path}`, { method, headers, ...(method === "POST" ? { body } : {}) }), e, undefined, slack);
const report = (body, token = "report-token") => call("/report", typeof body === "string" ? body : JSON.stringify(body), { authorization: `Bearer ${token}` });
const event = (payload, { secret = "sign-me", at = Math.floor(Date.now() / 1000) } = {}) => {
  const body = typeof payload === "string" ? payload : JSON.stringify(payload);
  return call("/slack/events", body, { "x-slack-request-timestamp": String(at), "x-slack-signature": `v0=${createHmac("sha256", secret).update(`v0:${at}:${body}`).digest("hex")}` });
};
const opened = (user) => ({ type: "event_callback", event: { type: "app_home_opened", tab: "home", user } });
const texts = (v) => v.blocks.map((b) => b.text?.text ?? b.elements?.[0]?.text).join("\n");

assert.equal((await report({ projects: [] }, "wrong")).status, 401);
assert.equal((await report("not json")).status, 400);
assert.equal((await report({ projects: [{}] })).status, 400);
assert.equal((await report("x".repeat(300000))).status, 413);
assert.equal((await call("/report", "{}", {}, { ...env, REPORT_TOKEN: "" })).status, 503);
assert.equal((await call("/elsewhere", "{}")).status, 404);
assert.equal((await call("/report", null, {}, env, "GET")).status, 405);
assert.equal((await report({ partial: true, projects: [{ name: "app-web", platform: "vercel", pendingCommits: 4, lastMsg: "secret" }, { name: "api\u202e<!channel>", pendingCommits: null }] })).status, 200);
assert.ok(!kv.get("list").includes("secret"), "only name, platform and count are kept");

assert.equal((await event(opened("U111"), { secret: "other" })).status, 401);
assert.equal((await event(opened("U111"), { at: Math.floor(Date.now() / 1000) - 600 })).status, 401);
assert.equal((await event("not json")).status, 400);
assert.deepEqual(await (await event({ type: "url_verification", challenge: "abc" })).json(), { challenge: "abc" });
assert.equal(sent.length, 0);

assert.equal((await event(opened("U111"))).status, 200);
assert.equal(sent[0].url, "https://slack.com/api/views.publish");
assert.equal(sent[0].init.headers.authorization, "Bearer bot-token");
assert.equal(sent[0].body.user_id, "U111");
assert.match(texts(sent[0].body.view), /app-web \(vercel\): 4 commits waiting\napi <!channel>: changes waiting\nSome projects could not be read/);
assert.ok(!JSON.stringify(sent[0].body.view).includes("mrkdwn"), "plain text only");
await event(opened("U999"));
assert.match(texts(sent[1].body.view), /not shared with you/);
assert.ok(!texts(sent[1].body.view).includes("app-web"));

assert.match(texts(view(null)), /No list yet/);
assert.match(texts(view({ at: 0, partial: false, projects: [] }, 7200)), /Nothing is waiting\.\nAs of 2 h ago/);
const many = view({ at: 0, partial: false, projects: Array.from({ length: 90 }, (_, i) => ({ name: `p${i}`, platform: "", commits: 1 })) }, 0);
assert.ok(many.blocks.length < 100 && /and 50 more/.test(texts(many)), "Slack takes 100 blocks at most");

// report.sh against a local server.
const dir = mkdtempSync(join(tmpdir(), "apphome-"));
const got = [];
const server = createServer((req, res) => {
  let body = "";
  req.on("data", (c) => (body += c));
  req.on("end", () => { got.push({ path: req.url, auth: req.headers.authorization, body }); res.end("{}"); });
});
await new Promise((done) => server.listen(0, "127.0.0.1", done));
const fake = join(dir, "deploys");
writeFileSync(fake, '#!/bin/bash\nprintf \'%s\' "$FAKE_LIST"; exit "${FAKE_RC:-0}"\n');
chmodSync(fake, 0o755);
const script = fileURLToPath(new URL("../../examples/slack-app-home/report.sh", import.meta.url));
const run = (extra) => new Promise((done) => execFile("bash", [script], {
  env: { PATH: process.env.PATH, DEPLOYS: fake, APP_HOME_URL: `http://127.0.0.1:${server.address().port}`, REPORT_TOKEN: "report-token", ...extra },
}, (error, stdout, stderr) => done({ code: error?.code ?? 0, stderr })));
try {
  assert.equal((await run({ FAKE_LIST: '[{"name":"app-web","platform":"vercel","pendingCommits":2,"repo":"me/app"}]', FAKE_RC: "1" })).code, 0);
  assert.deepEqual(got[0], { path: "/report", auth: "Bearer report-token", body: '{"partial":true,"projects":[{"name":"app-web","platform":"vercel","pendingCommits":2}]}' });
  assert.equal((await run({ FAKE_LIST: "Error: no key", FAKE_RC: "1" })).code, 1);
  assert.equal((await run({ FAKE_LIST: "[]", APP_HOME_URL: "http://example.com" })).code, 2);
  assert.equal((await run({ FAKE_LIST: "[]", REPORT_TOKEN: 'a"b' })).code, 2);
  assert.equal(got.length, 1, "nothing else was sent");
} finally {
  server.close();
  rmSync(dir, { recursive: true, force: true });
}
console.log("slack app home: all passed");
