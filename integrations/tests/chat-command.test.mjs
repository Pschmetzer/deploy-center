// The Slack slash command: signature, words, answer address; with a stand-in CLI and a stand-in for Slack.
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { chmodSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { answerUrl, commandFor, reply, server, signed } from "../chat-command/slash.mjs";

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
  for (const word of ["deploy shop", "constructor", "--yes", "deploy-changed --yes"]) assert.equal(commandFor(word), null);
});

test("the answer cannot ping or leave its block, and goes to Slack only", () => {
  assert.equal(reply("<!channel> ``` x").text, "```&lt;!channel&gt; ''' x```");
  assert.ok(reply("x".repeat(9000)).text.length < 3000);
  assert.ok(answerUrl("https://hooks.slack.com/commands/1"));
  for (const url of ["http://hooks.slack.com/x", "https://hooks.slack.com.example.com/x", "https://example.com/", "https://a@hooks.slack.com/", ""]) assert.equal(answerUrl(url), null);
});

test("a request from end to end", async () => {
  const cli = join(mkdtempSync(join(tmpdir(), "slash-")), "deploys");
  writeFileSync(cli, '#!/bin/sh\necho "ran: $*"; echo "/secret/path" >&2; exit 1\n');
  chmodSync(cli, 0o755);
  process.env.DEPLOYS = cli;
  let posted;
  const answered = new Promise((done) => { posted = done; });
  const app = server(secret, async (url, options) => posted([url, JSON.parse(options.body).text]));
  await new Promise((done) => app.listen(0, "127.0.0.1", done));
  const at = `http://127.0.0.1:${app.address().port}/`;
  const body = new URLSearchParams({ text: "failing; rm -rf x", response_url: "https://hooks.slack.com/commands/1" }).toString();
  assert.equal((await fetch(at, { method: "POST", body })).status, 401);
  const first = await fetch(at, { method: "POST", body: body.replace("failing%3B", "failing"), headers: sign(body.replace("failing%3B", "failing"), Math.floor(Date.now() / 1000)) });
  assert.equal((await first.json()).text, "Looking …");
  assert.deepEqual(await answered, ["https://hooks.slack.com/commands/1", "```ran: failing```"]);
  app.close();
});
