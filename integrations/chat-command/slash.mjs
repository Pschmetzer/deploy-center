#!/usr/bin/env node
// A Slack slash command that answers "what waits, what failed": /deploy status | waiting | failing | why <project> | help.
//
//   SLACK_SIGNING_SECRET=… SLACK_ALLOWED_IDS="…" node slash.mjs     listens on 127.0.0.1:8787 (put your own HTTPS in front)
//
// Read-only on purpose: the words below are the only commands it runs, none of them starts anything, and the one thing typed in
// the chat that reaches a command line is the project of `why`, after `deploys list` shows it. Every request must carry Slack's signature and be younger than five minutes.
//
// Env: SLACK_SIGNING_SECRET (required), SLACK_ALLOWED_IDS (user, channel or team ids; without one nobody gets an answer),
// PORT (8787), DEPLOYS (the CLI, default "deploys"), SLASH_TIMEOUT seconds (60).
import { createHmac, timingSafeEqual } from "node:crypto";
import { execFile } from "node:child_process";
import { createServer } from "node:http";
import { pathToFileURL } from "node:url";

const COMMANDS = { status: ["status"], waiting: ["changed"], failing: ["failing"] };
const PROJECT = /^[A-Za-z0-9_][A-Za-z0-9._:@/-]{0,99}$/; // never a leading dash: not an option for the CLI
const HELP = "Try: /deploy status, /deploy waiting, /deploy failing or /deploy why <project>. It only reads; a deploy stays a click in Deploy Center.";

/** Slack's signature: v0=HMAC-SHA256("v0:<time>:<body>"), and a request older than five minutes is refused (a replay). */
export function signed(secret, headers, body, now = Date.now() / 1000) {
  const time = String(headers["x-slack-request-timestamp"] ?? "");
  if (!secret || !/^\d{9,11}$/.test(time) || Math.abs(now - Number(time)) > 300) return false;
  const want = Buffer.from(`v0=${createHmac("sha256", secret).update(`v0:${time}:`).update(body).digest("hex")}`);
  const got = Buffer.from(String(headers["x-slack-signature"] ?? ""));
  return got.length === want.length && timingSafeEqual(got, want);
}

/** The words of the CLI for what was typed, or null (then the help is shown). */
export function commandFor(text) {
  const [first = "", project, ...more] = String(text ?? "").trim().split(/\s+/);
  const word = first.toLowerCase() || "status";
  if (word === "why") return project && !more.length && PROJECT.test(project) ? ["why", project] : null;
  return Object.hasOwn(COMMANDS, word) ? COMMANDS[word] : null;
}

/** Whether this person, channel or workspace is listed. No list, no answers. */
export function allowed(list, form) {
  const ids = String(list ?? "").split(/[\s,]+/).filter(Boolean);
  return ["user_id", "channel_id", "team_id"].some((field) => ids.includes(form.get(field)));
}

/** What someone who is not listed gets: how to be listed, and nothing about any project. */
export function notListed(form) {
  const user = String(form.get("user_id") ?? "");
  const own = /^[A-Z0-9]{2,30}$/.test(user) ? ` Your user id is ${user}.` : "";
  return `Not listed.${own} Whoever runs this can add your user, channel or team id to SLACK_ALLOWED_IDS.`;
}

/** Plain text in a code block: a project's name can neither ping a channel nor close the block. */
export function reply(text) {
  const safe = text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll("```", "'''");
  return { response_type: "ephemeral", text: "```" + (safe.length > 2800 ? `${safe.slice(0, 2800)}\n…` : safe) + "```" };
}

/** Slack's own answer address and no other: a forged one would make this server post elsewhere. */
export function answerUrl(value) {
  try {
    const url = new URL(value);
    return url.protocol === "https:" && url.hostname === "hooks.slack.com" && !url.username && !url.port ? url.href : null;
  } catch {
    return null;
  }
}

function run(words) {
  const seconds = Number(process.env.SLASH_TIMEOUT) || 60;
  return new Promise((done) => {
    execFile(process.env.DEPLOYS || "deploys", words, { timeout: seconds * 1000, maxBuffer: 4e6 }, (error, out) => {
      // `failing` exits 1 when something failed: that is its answer. For the others a failure means a platform is missing
      // from the list, so it is said. stderr stays here, it can hold paths.
      const partial = error && words[0] !== "failing" ? "Incomplete: not everything could be read. Look at the server's own terminal.\n" : "";
      done(out.trim() ? partial + out.trim() : error ? "The CLI gave no answer. Look at the server's own terminal." : "Nothing to say.");
      if (error && (partial || !out.trim())) console.error(error.message);
    });
  });
}

/** Whether `deploys list` shows this project (name or platform:name); null when the list cannot be read. */
function listed(project) {
  return new Promise((done) => {
    execFile(process.env.DEPLOYS || "deploys", ["list", "--json"], { timeout: 60000, maxBuffer: 4e6 }, (error, out) => {
      try {
        const found = JSON.parse(out).some((p) => p.name === project || `${p.platform}:${p.name}` === project);
        // A list with a platform missing cannot say that a project does not exist.
        done(found ? true : error ? null : false);
      } catch {
        if (error) console.error(error.message);
        done(null);
      }
    });
  });
}

/** `why` runs only for a listed project, so nothing typed reaches the command line unchecked. */
async function answer(words) {
  if (words[0] !== "why") return run(words);
  const known = await listed(words[1]);
  if (known) return run(words);
  return known === null ? "The projects could not be read. Look at the server's own terminal." : "No project of that name. /deploy waiting lists what waits.";
}

export function server(secret, ids, post = fetch) {
  return createServer((request, response) => {
    const chunks = [];
    let size = 0;
    request.on("data", (chunk) => {
      size += chunk.length;
      if (size > 20000) request.destroy();
      else chunks.push(chunk);
    });
    request.on("end", async () => {
      const body = Buffer.concat(chunks);
      const send = (code, value) => response.writeHead(code, { "content-type": "application/json" }).end(JSON.stringify(value));
      if (request.method !== "POST" || !signed(secret, request.headers, body)) return send(401, { error: "not signed by Slack" });
      const form = new URLSearchParams(body.toString("utf8"));
      if (!allowed(ids, form)) return send(200, { response_type: "ephemeral", text: notListed(form) });
      const words = commandFor(form.get("text"));
      const url = answerUrl(form.get("response_url"));
      if (!words || !url) return send(200, { response_type: "ephemeral", text: HELP });
      // Slack waits three seconds; the platforms can take longer. So: a word now, the answer afterwards.
      send(200, { response_type: "ephemeral", text: "Looking …" });
      const text = await answer(words);
      await post(url, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(reply(text)),
        redirect: "error",
        signal: AbortSignal.timeout(10000),
      })
        .then((answer) => answer?.ok === false && console.error(`Slack did not take the answer: HTTP ${answer.status}`))
        .catch((error) => console.error(`Slack did not take the answer: ${error.message}`));
    });
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const secret = process.env.SLACK_SIGNING_SECRET;
  if (!secret) {
    console.error("SLACK_SIGNING_SECRET is missing: Slack app > Basic Information > Signing Secret.");
    process.exit(2);
  }
  if (!process.env.SLACK_ALLOWED_IDS) console.error("SLACK_ALLOWED_IDS is empty: nobody gets an answer yet.");
  const port = Number(process.env.PORT) || 8787;
  server(secret, process.env.SLACK_ALLOWED_IDS).listen(port, "127.0.0.1", () => console.log(`Listening on 127.0.0.1:${port}`));
}
