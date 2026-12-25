#!/usr/bin/env node
// A Slack "App Home" tab that shows what fails and what waits. Read-only: it has no button and no command that starts
// anything, and nothing from Slack reaches a command line.
//
//   SLACK_SIGNING_SECRET=… SLACK_BOT_TOKEN=xoxb-… SLACK_ALLOWED_USERS=U0EXAMPLE1 node home.mjs
//
// Listens on 127.0.0.1:8788, path /slack/events (put your own HTTPS in front). Every request must carry Slack's
// signature and be younger than five minutes. The project names are shown only to the users in SLACK_ALLOWED_USERS.
//
// Env: the three above (required), PORT (8788), DEPLOYS (the CLI, default "deploys"), HOME_TIMEOUT seconds (60).
import { createHmac, timingSafeEqual } from "node:crypto";
import { execFile } from "node:child_process";
import { createServer } from "node:http";
import { pathToFileURL } from "node:url";

const PUBLISH = "https://slack.com/api/views.publish";
const MAX_BODY = 20000;   // bytes; an app_home_opened event with its old view stays well below
const MAX_ROWS = 20;      // per list, so a section stays under Slack's 3000 characters
const FRESH_MS = 30000;   // opening the tab again within this shows the same answer, without asking the CLI

/** Slack's signature: v0=HMAC-SHA256("v0:<time>:<body>"), and a request older than five minutes is refused (a replay). */
export function signed(secret, headers, body, now = Date.now() / 1000) {
  const time = String(headers["x-slack-request-timestamp"] ?? "");
  if (!secret || !/^\d{9,11}$/.test(time) || Math.abs(now - Number(time)) > 300) return false;
  const want = Buffer.from(`v0=${createHmac("sha256", secret).update(`v0:${time}:`).update(body).digest("hex")}`);
  const got = Buffer.from(String(headers["x-slack-signature"] ?? ""));
  return got.length === want.length && timingSafeEqual(got, want);
}

/** One `deploys … --json`: {data, ok}. data is null when there is no readable answer. */
function ask(cli, words, timeout) {
  return new Promise((done) => {
    execFile(cli, [...words, "--json"], { timeout, maxBuffer: 4e6 }, (error, out) => {
      let data = null;
      try { data = JSON.parse(out); } catch { /* no answer: shown as unknown */ }
      // The message only, on the server's own terminal: stderr can hold paths.
      if (data === null) console.error(`deploys ${words[0]}: no readable answer${error?.killed ? " (timed out)" : ""}`);
      done({ data, ok: !error });
    });
  });
}

/** What fails and what waits. A list that could not be read is null, never empty. */
export async function lists(cli = process.env.DEPLOYS || "deploys", timeout = (Number(process.env.HOME_TIMEOUT) || 60) * 1000) {
  const [changed, failing] = await Promise.all([ask(cli, ["changed"], timeout), ask(cli, ["failing"], timeout)]);
  const waiting = Array.isArray(changed.data) ? changed.data : null;
  return {
    // `changed` exits with an error when a platform could not be read: an empty list then says nothing.
    waiting: waiting && (waiting.length || changed.ok) ? waiting : null,
    partial: waiting !== null && waiting.length > 0 && !changed.ok,
    // `failing` exits 1 when something fails, so its exit status is not an error.
    failing: Array.isArray(failing.data?.projects) ? failing.data.projects : null,
  };
}

// plain_text only: a project's name can neither ping a channel nor add a link.
const section = (text) => ({ type: "section", text: { type: "plain_text", text, emoji: false } });
const note = (text) => ({ type: "context", elements: [{ type: "plain_text", text, emoji: false }] });
const header = (text) => ({ type: "header", text: { type: "plain_text", text, emoji: false } });
const short = (value) => String(value ?? "?").slice(0, 80);

function group(title, rows, none, line) {
  if (rows === null) return [header(title), section("Unknown: the CLI gave no full answer (deploys doctor).")];
  if (!rows.length) return [header(title), section(none)];
  const shown = rows.slice(0, MAX_ROWS).map((row) => `• ${line(row)}`);
  if (rows.length > MAX_ROWS) shown.push(`… and ${rows.length - MAX_ROWS} more`);
  return [header(`${title} (${rows.length})`), section(shown.join("\n"))];
}

export function homeView({ waiting, failing, partial }, now = new Date()) {
  const count = (n) => (typeof n === "number" ? `${n} commit${n === 1 ? "" : "s"}` : "commits unknown");
  return {
    type: "home",
    blocks: [
      ...group("Failing", failing, "Nothing fails.", (p) => `${short(p.name)} (${short(p.platform)})${typeof p.sinceHours === "number" ? `, for ${p.sinceHours} h` : ""}`),
      ...group("Waiting", waiting, "Nothing waits.", (p) => `${short(p.name)} (${short(p.platform)}), ${count(p.pendingCommits)}`),
      ...(partial ? [note("Not every platform could be read: this list may be incomplete.")] : []),
      note(`As of ${now.toISOString().slice(11, 16)} UTC. Read-only: a deploy stays a click in Deploy Center.`),
    ],
  };
}

export const refusedView = (user) => ({
  type: "home",
  blocks: [section(`This list is not shared with you. Whoever runs the app can add your member ID, ${user}, to SLACK_ALLOWED_USERS.`)],
});

/** views.publish, with a time limit and one more try after a busy or unreachable Slack. */
export async function publish(token, user, view, post = fetch, sleep = (ms) => new Promise((r) => setTimeout(r, ms))) {
  for (let attempt = 1; ; attempt++) {
    let wait = 1;
    try {
      const answer = await post(PUBLISH, {
        method: "POST",
        headers: { authorization: `Bearer ${token}`, "content-type": "application/json; charset=utf-8" },
        body: JSON.stringify({ user_id: user, view }),
        signal: AbortSignal.timeout(10000),
      });
      if (answer.status !== 429 && answer.status < 500) {
        const body = await answer.json();
        if (!body.ok) console.error(`views.publish: ${body.error}`);
        return body.ok === true;
      }
      wait = Math.min(Number(answer.headers.get("retry-after")) || 1, 30);
    } catch (error) {
      console.error(`views.publish: ${error.name}`);
    }
    if (attempt === 2) return false;
    await sleep(wait * 1000);
  }
}

export function server({ secret, token, allowed }, { post = fetch, read = lists } = {}) {
  let cache = null;   // {at, answer}: tabs opened together share one run of the CLI
  const current = () => {
    if (!cache || Date.now() - cache.at > FRESH_MS) {
      const mine = { at: Date.now() };
      mine.answer = read().then((data) => {
        if (data.waiting === null || data.failing === null) cache = null;   // ask again next time
        return { data, asOf: new Date() };
      }, (error) => { cache = null; throw error; });
      cache = mine;
    }
    return cache.answer;
  };
  const show = async (user) => {
    if (!allowed.has(user)) return publish(token, user, refusedView(user), post);
    const { data, asOf } = await current();
    return publish(token, user, homeView(data, asOf), post);
  };

  const app = createServer((request, response) => {
    const end = (status, text = "", type = "text/plain") => response.writeHead(status, { "content-type": type }).end(text);
    if (request.url !== "/slack/events") return end(404, "not found");
    if (request.method !== "POST") return end(405, "POST only");
    const chunks = [];
    let size = 0;
    request.on("data", (chunk) => {
      size += chunk.length;
      if (size <= MAX_BODY) chunks.push(chunk);
    });
    request.on("end", () => {
      if (size > MAX_BODY) return end(413, "body too large");
      const body = Buffer.concat(chunks);
      if (!signed(secret, request.headers, body)) return end(401, "bad signature");
      let message;
      try { message = JSON.parse(body.toString("utf8")); } catch { return end(400, "body is not JSON"); }
      if (message?.type === "url_verification" && typeof message.challenge === "string") return end(200, message.challenge);
      if (message?.type !== "event_callback" || typeof message.event?.type !== "string") return end(400, "not a Slack event");
      const { type, tab, user } = message.event;
      if (type !== "app_home_opened" || tab === "messages") return end(200);
      if (typeof user !== "string" || !/^[UW][A-Z0-9]{2,20}$/.test(user)) return end(400, "no user in the event");
      end(200);   // Slack wants an answer within three seconds; the CLI takes longer
      show(user).catch((error) => console.error(`app home: ${error.message}`));
    });
  });
  app.requestTimeout = 10000;
  return app;
}

/** The settings from the environment, or the name of the first one that is missing. */
export function settings(env) {
  const secret = env.SLACK_SIGNING_SECRET, token = env.SLACK_BOT_TOKEN;
  const allowed = new Set(String(env.SLACK_ALLOWED_USERS ?? "").split(/[\s,]+/).filter(Boolean));
  const missing = !secret ? "SLACK_SIGNING_SECRET" : !token ? "SLACK_BOT_TOKEN" : !allowed.size ? "SLACK_ALLOWED_USERS" : null;
  return missing ? { missing } : { secret, token, allowed };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const config = settings(process.env);
  if (config.missing) {
    console.error(`home.mjs: set ${config.missing}`);
    process.exit(2);
  }
  const port = Number(process.env.PORT) || 8788;
  server(config).listen(port, "127.0.0.1", () => console.log(`App Home events on http://127.0.0.1:${port}/slack/events`));
}
