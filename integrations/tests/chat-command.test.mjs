// The Slack slash command: signature, words, answer address; with a stand-in CLI and a stand-in for Slack.
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { chmodSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { allowed, answerUrl, commandFor, notListed, reply, server, signed } from "../chat-command/slash.mjs";

const secret = "made-up";
const sign = (body, time) => ({ "x-slack-request-timestamp": String(time), "x-slack-signature": `v0=${createHmac("sha256", secret).update(`v0:${time}:${body}`).digest("hex")}` });

test("only a fresh request with the right signature", () => {
  assert.equal(signed(secret, sign("a=b", 1800000000), Buffer.from("a=b"), 1800000010), true);
  assert.equal(signed(secret, sign("a=b", 1800000000), Buffer.from("a=c"), 1800000010), false);
  assert.equal(signed(secret, sign("a=b", 1800000000), Buffer.from("a=b"), 1800000301), false);
  assert.equal(signed("", sign("a=b", 1800000000), Buffer.from("a=b"), 1800000010), false);
  assert.equal(signed(secret, {}, Buffer.from(""), 1800000010), false);
});

test("only the known words, never what was typed", () => {
  assert.deepEqual(commandFor(""), ["status"]);
  assert.deepEqual(commandFor(" Waiting shop --yes"), ["changed"]);
  assert.deepEqual(commandFor("WHY Shop-web"), ["why", "Shop-web"]);
  for (const word of ["why", "why --yes", "why a b", "why $(id)", "deploy shop", "constructor", "--yes", "deploy-changed --yes"]) assert.equal(commandFor(word), null);
});

test("the answer cannot ping or leave its block, and goes to Slack only", () => {
  assert.equal(reply("<!channel> ``` x").text, "```&lt;!channel&gt; ''' x```");
  assert.ok(reply("x".repeat(9000)).text.length < 3000);
  assert.ok(answerUrl("https://hooks.slack.com/commands/1"));
  for (const url of ["http://hooks.slack.com/x", "https://hooks.slack.com.example.com/x", "https://example.com/", "https://a@hooks.slack.com/", ""]) assert.equal(answerUrl(url), null);
});

test("only listed people, channels or workspaces; anyone else learns their id and nothing more", () => {
  const form = new URLSearchParams({ user_id: "U1", channel_id: "C1", team_id: "T1" });
  for (const list of ["U1", "C1", "other, T1"]) assert.equal(allowed(list, form), true);
  for (const list of [undefined, "", "U2 C2", "U"]) assert.equal(allowed(list, form), false);
  assert.equal(allowed("null", new URLSearchParams()), false);
  assert.match(notListed(form), /Your user id is U1\. .*SLACK_ALLOWED_IDS/);
  assert.doesNotMatch(notListed(new URLSearchParams({ user_id: "<!channel>" })), /channel>/);
});

async function ask(app, fields) {
  const body = new URLSearchParams({ response_url: "https://hooks.slack.com/commands/1", ...fields }).toString();
  const answer = await fetch(`http://127.0.0.1:${app.address().port}/`, { method: "POST", body, headers: sign(body, Math.floor(Date.now() / 1000)) });
  return (await answer.json()).text;
}

test("a request from end to end", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "slash-"));
  const cli = join(dir, "deploys");
  writeFileSync(cli, `#!/bin/sh\nif [ "$1" = list ]; then echo '[{"platform":"vercel","name":"shop"}]'; exit 0; fi\necho "$*" >> "${dir}/calls"; echo "ran: $*"; echo "/secret/path" >&2; exit 1\n`);
  chmodSync(cli, 0o755);
  process.env.DEPLOYS = cli;
  const logged = [];
  t.mock.method(console, "error", (line) => logged.push(line));
  let posted, options;
  const app = server(secret, "U1", async (url, sent) => {
    options = sent;
    posted([url, JSON.parse(sent.body).text]);
    return { ok: false, status: 429 };
  });
  await new Promise((done) => app.listen(0, "127.0.0.1", done));
  t.after(() => app.close());
  const next = () => new Promise((done) => { posted = done; });
  const at = `http://127.0.0.1:${app.address().port}/`;
  assert.equal((await fetch(at, { method: "POST", body: "text=status" })).status, 401);
  assert.match(await ask(app, { text: "failing", user_id: "U2" }), /Not listed\. Your user id is U2\./);

  let answered = next();
  assert.equal(await ask(app, { text: "failing", user_id: "U1" }), "Looking …");
  assert.deepEqual(await answered, ["https://hooks.slack.com/commands/1", "```ran: failing```"]);
  assert.ok(options.signal instanceof AbortSignal);

  answered = next();
  await ask(app, { text: "waiting", user_id: "U1" });
  assert.match((await answered)[1], /^```Incomplete: .*\nran: changed```$/);
  for (const [text, want] of [["why vercel:shop", /ran: why vercel:shop/], ["why nothing", /No project of that name/]]) {
    answered = next();
    await ask(app, { text, user_id: "U1" });
    assert.match((await answered)[1], want);
  }
  assert.equal(readFileSync(`${dir}/calls`, "utf8"), "failing\nchanged\nwhy vercel:shop\n");
  await new Promise((done) => setImmediate(done));
  assert.ok(logged.includes("Slack did not take the answer: HTTP 429"));
});
