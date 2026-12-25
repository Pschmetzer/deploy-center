// examples/slack-home/home.mjs against a stand-in Slack and a stand-in `deploys`. No network beyond 127.0.0.1.
import { createHmac } from "node:crypto";
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { homeView, lists, publish, server, settings } from "../../examples/slack-home/home.mjs";

const expect = (name, got, want) => {
  const [g, w] = [JSON.stringify(got), JSON.stringify(want)];
  console.log(g === w ? `ok   slack home: ${name}` : `FAIL slack home: ${name}: expected ${w}, got ${g}`);
};
const has = (name, view, part) => expect(name, JSON.stringify(view).includes(part), true);
const reply = (body, status = 200, headers = {}) => ({ status, headers: new Headers(headers), json: async () => body });
const settle = () => new Promise((r) => setTimeout(r, 50));
console.error = () => {};   // the server's own notes

const sent = [];
const post = async (url, options) => { sent.push({ url, ...options, body: JSON.parse(options.body) }); return reply({ ok: true }); };
let reads = 0;
const read = async () => {
  reads++;
  return { waiting: [{ name: "example-web", platform: "vercel", pendingCommits: 1 }], failing: [{ name: "<!channel>", platform: "render", sinceHours: 2 }], partial: false };
};

const app = server({ secret: "s3cret", token: "xoxb-test", allowed: new Set(["U0ALLOWED"]) }, { post, read });
await new Promise((r) => app.listen(0, "127.0.0.1", r));
const base = `http://127.0.0.1:${app.address().port}`;
const call = async (body, { secret = "s3cret", age = 0, path = "/slack/events", method = "POST" } = {}) => {
  const time = String(Math.floor(Date.now() / 1000) - age);
  const signature = `v0=${createHmac("sha256", secret).update(`v0:${time}:${body}`).digest("hex")}`;
  const answer = await fetch(base + path, { method, headers: { "x-slack-request-timestamp": time, "x-slack-signature": signature }, body: method === "POST" ? body : undefined });
  return [answer.status, await answer.text()];
};
const opened = (user, tab = "home") => JSON.stringify({ type: "event_callback", event: { type: "app_home_opened", user, tab } });

expect("the URL check is answered", await call(JSON.stringify({ type: "url_verification", challenge: "abc" })), [200, "abc"]);
expect("a wrong secret gets 401", (await call(opened("U0ALLOWED"), { secret: "other" }))[0], 401);
expect("an old request gets 401", (await call(opened("U0ALLOWED"), { age: 600 }))[0], 401);
expect("a body that is not JSON gets 400", (await call("{"))[0], 400);
expect("JSON that is no event gets 400", (await call("null"))[0], 400);
expect("a user that is no member ID gets 400", (await call(opened("../x")))[0], 400);
expect("a large body gets 413", (await call("x".repeat(30000)))[0], 413);
expect("another path gets 404", (await call("{}", { path: "/" }))[0], 404);
expect("GET gets 405", (await call("", { method: "GET" }))[0], 405);
await settle();
expect("none of those asked the CLI or Slack", [reads, sent.length], [0, 0]);

expect("opening the tab is answered at once", (await call(opened("U0ALLOWED")))[0], 200);
await settle();
expect("the view is published for that user", [sent[0]?.url, sent[0]?.body.user_id, sent[0]?.body.view.type], ["https://slack.com/api/views.publish", "U0ALLOWED", "home"]);
expect("with the bot token, and a time limit", [sent[0]?.headers.authorization, sent[0]?.signal instanceof AbortSignal], ["Bearer xoxb-test", true]);
has("what waits is named", sent[0]?.body, "example-web (vercel), 1 commit");
has("what fails is named", sent[0]?.body, "for 2 h");
expect("names are plain text only", JSON.stringify(sent[0]?.body).includes("mrkdwn"), false);
expect("there is nothing to press", JSON.stringify(sent[0]?.body).includes("\"actions\""), false);
await call(opened("U0ALLOWED"));
await settle();
expect("a second look soon after does not run the CLI again", [reads, sent.length], [1, 2]);
await call(opened("U0OTHER"));
await settle();
expect("someone else sees no project", [JSON.stringify(sent[2]?.body).includes("example-web"), reads], [false, 1]);
has("and is told how to be added", sent[2]?.body, "U0OTHER, to SLACK_ALLOWED_USERS");
await call(opened("U0ALLOWED", "messages"));
await settle();
expect("the messages tab publishes nothing", sent.length, 3);
app.close();

const view = homeView({ waiting: null, failing: [], partial: false });
has("an unreadable list is unknown, not empty", view, "Unknown: the CLI gave no full answer");
has("nothing failing says so", view, "Nothing fails.");
const many = homeView({ waiting: Array.from({ length: 25 }, (_, i) => ({ name: `p${i}`, platform: "vercel" })), failing: [], partial: true });
has("a long list is cut", many, "… and 5 more");
has("a partial answer says so", many, "may be incomplete");

let tries = 0;
const busy = async () => (++tries === 1 ? reply({}, 429, { "retry-after": "2" }) : reply({ ok: true }));
const waits = [];
expect("a busy Slack is tried once more, after its wait", [await publish("t", "U1", view, busy, async (ms) => waits.push(ms)), tries, waits], [true, 2, [2000]]);
tries = 0;
const down = async () => { tries++; throw new Error("unreachable"); };
expect("an unreachable Slack gives up after two tries", [await publish("t", "U1", view, down, async () => {}), tries], [false, 2]);
tries = 0;
const refused = async () => { tries++; return reply({ ok: false, error: "invalid_auth" }); };
expect("a refusal is not repeated", [await publish("t", "U1", view, refused), tries], [false, 1]);

expect("no member list, no server", settings({ SLACK_SIGNING_SECRET: "a", SLACK_BOT_TOKEN: "b" }).missing, "SLACK_ALLOWED_USERS");

const dir = mkdtempSync(join(tmpdir(), "slack-home-"));
const cli = (script) => { const file = join(dir, "deploys"); writeFileSync(file, `#!/bin/sh\n${script}\n`); chmodSync(file, 0o755); return file; };
const answer = await lists(cli(`[ "$1" = changed ] && echo '[{"name":"a"}]' && exit 0\necho '{"projects":[{"name":"b"}]}'; exit 1`), 5000);
expect("the CLI's two lists are read; failing may exit 1", [answer.waiting?.[0].name, answer.failing?.[0].name, answer.partial], ["a", "b", false]);
const broken = await lists(cli(`[ "$1" = changed ] && echo '[]' && exit 1\nexit 1`), 5000);
expect("a CLI that could not read is unknown, never empty", [broken.waiting, broken.failing], [null, null]);
rmSync(dir, { recursive: true, force: true });
