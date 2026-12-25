#!/usr/bin/env node
// A Slack slash command that answers "what waits, what failed": /deploy status | waiting | failing | help.
//
//   SLACK_SIGNING_SECRET=… node slash.mjs          listens on 127.0.0.1:8787 (put your own HTTPS in front)
//
// Read-only on purpose: the words below are the only commands it runs, none of them starts anything, and nothing typed in the
// chat reaches a command line. Every request must carry Slack's signature and be younger than five minutes.
//
// Env: SLACK_SIGNING_SECRET (required), PORT (8787), DEPLOYS (the CLI, default "deploys"), SLASH_TIMEOUT seconds (60).
import { createHmac, timingSafeEqual } from "node:crypto";
import { execFile } from "node:child_process";
import { createServer } from "node:http";
import { pathToFileURL } from "node:url";

const COMMANDS = { status: ["status"], waiting: ["changed"], failing: ["failing"] };
const HELP = "Try: /deploy status, /deploy waiting or /deploy failing. It only reads; a deploy stays a click in Deploy Center.";

/** Slack's signature: v0=HMAC-SHA256("v0:<time>:<body>"), and a request older than five minutes is refused (a replay). */
export function signed(secret, headers, body, now = Date.now() / 1000) {
  const time = String(headers["x-slack-request-timestamp"] ?? "");
  if (!secret || !/^\d{9,11}$/.test(time) || Math.abs(now - Number(time)) > 300) return false;
  const want = Buffer.from(`v0=${createHmac("sha256", secret).update(`v0:${time}:`).update(body).digest("hex")}`);
  const got = Buffer.from(String(headers["x-slack-signature"] ?? ""));
  return got.length === want.length && timingSafeEqual(got, want);
}

/** The words of the CLI for what was typed, or null (then the help is shown). Never the typed text itself. */
export function commandFor(text) {
  const word = String(text ?? "").trim().toLowerCase().split(/\s+/)[0] || "status";
  return Object.hasOwn(COMMANDS, word) ? COMMANDS[word] : null;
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
      // Exit 1 with an answer is an answer ("something failed"); its stderr stays here, it can hold paths.
      done(out.trim() || (error ? "The CLI gave no answer. Look at the server's own terminal." : "Nothing to say."));
      if (error && !out.trim()) console.error(error.message);
    });
  });
}

export function server(secret, post = fetch) {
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
      const words = commandFor(form.get("text"));
      const url = answerUrl(form.get("response_url"));
      if (!words || !url) return send(200, { response_type: "ephemeral", text: HELP });
      // Slack waits three seconds; the platforms can take longer. So: a word now, the answer afterwards.
      send(200, { response_type: "ephemeral", text: "Looking …" });
      const text = await run(words);
      await post(url, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(reply(text)), redirect: "error" })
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
  const port = Number(process.env.PORT) || 8787;
  server(secret).listen(port, "127.0.0.1", () => console.log(`Listening on 127.0.0.1:${port}`));
}
