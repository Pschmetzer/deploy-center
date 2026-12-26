#!/usr/bin/env node
// A Discord slash command that answers "what waits, what failed": /waiting, /failing, /status and /why, over HTTP interactions.
//
//   DISCORD_PUBLIC_KEY=… DISCORD_ALLOWED_IDS="…" node discord.mjs     listens on 127.0.0.1:8788 (put your own HTTPS in front)
//   DISCORD_APP_ID=… DISCORD_BOT_TOKEN=… node discord.mjs --register  registers the four commands once
//
// Read-only on purpose: the commands below are the only ones it runs, none of them starts anything, and the one thing typed in
// the chat that reaches a command line is the project of /why, after `deploys list` shows it. Every request must carry Discord's signature and be younger than five minutes.
//
// Env: DISCORD_PUBLIC_KEY, DISCORD_ALLOWED_IDS (user, channel or server ids; without one nobody gets an answer),
// PORT (8788), DEPLOYS (the CLI, default "deploys"), SLASH_TIMEOUT seconds (60).
import { createPublicKey, verify } from "node:crypto";
import { execFile } from "node:child_process";
import { createServer } from "node:http";
import { pathToFileURL } from "node:url";

const API = "https://discord.com/api/v10";
const COMMANDS = {
  waiting: { words: ["changed"], description: "What waits to go live (reads only)" },
  failing: { words: ["failing"], description: "What failed last (reads only)" },
  status: { words: ["status"], description: "What builds, what failed, what waits (reads only)" },
  why: {
    words: ["why"],
    description: "Why a project is not live (reads only)",
    options: [{ type: 3, name: "project", description: "Its name, or platform:name", required: true }],
  },
};
const PROJECT = /^[A-Za-z0-9_][A-Za-z0-9._:@/-]{0,99}$/; // never a leading dash: not an option for the CLI
const PRIVATE = 64; // message flag: only the person who asked sees it

/** Discord's signature: Ed25519 over the timestamp and the body; older than five minutes is refused (a replay). */
export function signed(publicKey, headers, body, now = Date.now() / 1000) {
  const time = String(headers["x-signature-timestamp"] ?? "");
  const signature = String(headers["x-signature-ed25519"] ?? "");
  if (!/^[0-9a-f]{64}$/i.test(publicKey ?? "") || !/^\d{9,11}$/.test(time) || Math.abs(now - Number(time)) > 300) return false;
  if (!/^[0-9a-f]{128}$/i.test(signature)) return false;
  // The raw 32 byte key in the DER wrapping Node reads.
  const key = createPublicKey({ key: Buffer.from(`302a300506032b6570032100${publicKey}`, "hex"), format: "der", type: "spki" });
  return verify(null, Buffer.concat([Buffer.from(time), body]), key, Buffer.from(signature, "hex"));
}

/** The words of the CLI for a command's name (and the project of /why), or null. */
export function commandFor(name, options) {
  if (!Object.hasOwn(COMMANDS, name)) return null;
  if (name !== "why") return COMMANDS[name].words;
  const project = options?.find((o) => o?.name === "project")?.value;
  return typeof project === "string" && PROJECT.test(project) ? ["why", project] : null;
}

/** Whether this person, channel or server is listed. No list, no answers. */
export function allowed(list, interaction) {
  const ids = String(list ?? "").split(/[\s,]+/).filter(Boolean);
  const from = [interaction.member?.user?.id ?? interaction.user?.id, interaction.channel_id, interaction.guild_id];
  return from.some((id) => typeof id === "string" && ids.includes(id));
}

/** Plain text in a code block, within Discord's 2000 characters: a project's name can neither ping nor close the block. */
export function reply(text) {
  const safe = text.replaceAll("```", "'''");
  return { content: "```\n" + (safe.length > 1900 ? `${safe.slice(0, 1900)}\n…` : safe) + "\n```", allowed_mentions: { parse: [] } };
}

/** Where the answer of this interaction goes, built here so that no address from the request is used; null when odd. */
export function answerUrl(interaction) {
  const { application_id: app, token } = interaction;
  if (!/^\d{5,25}$/.test(app ?? "") || !/^[A-Za-z0-9_-][A-Za-z0-9._-]{0,499}$/.test(token ?? "")) return null;
  return `${API}/webhooks/${app}/${token}/messages/@original`;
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
  return known === null ? "The projects could not be read. Look at the server's own terminal." : "No project of that name. /waiting lists what waits.";
}

export function server(publicKey, ids, post = fetch) {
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
      const say = (content) => send(200, { type: 4, data: { content, flags: PRIVATE } });
      if (request.method !== "POST" || !signed(publicKey, request.headers, body)) return send(401, { error: "not signed by Discord" });
      let interaction;
      try {
        interaction = JSON.parse(body.toString("utf8"));
      } catch {
        return send(400, { error: "not JSON" });
      }
      if (interaction?.type === 1) return send(200, { type: 1 }); // Discord's ping when the address is saved
      if (interaction?.type !== 2) return send(400, { error: "not a slash command" });
      if (!allowed(ids, interaction)) return say("Not listed. Add your user, channel or server id to DISCORD_ALLOWED_IDS.");
      const words = commandFor(interaction.data?.name, interaction.data?.options);
      const url = answerUrl(interaction);
      if (!words || !url) return say("Try /waiting, /failing, /status or /why <project>. It only reads.");
      // Discord waits three seconds; the platforms can take longer. So: "thinking" now, the answer afterwards.
      send(200, { type: 5, data: { flags: PRIVATE } });
      const text = await answer(words);
      await post(url, {
        method: "PATCH",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(reply(text)),
        redirect: "error",
        signal: AbortSignal.timeout(10000),
      })
        .then((answer) => answer?.ok === false && console.error(`Discord did not take the answer: HTTP ${answer.status}`))
        .catch((error) => console.error(`Discord did not take the answer: ${error.message}`));
    });
  });
}

/** Registers (and replaces) the application's global commands. The token comes from the environment only. */
export async function register(app, token, post = fetch) {
  if (!/^\d{5,25}$/.test(app ?? "") || !token) throw new Error("DISCORD_APP_ID and DISCORD_BOT_TOKEN are needed");
  const answer = await post(`${API}/applications/${app}/commands`, {
    method: "PUT",
    headers: { "content-type": "application/json", authorization: `Bot ${token}` },
    body: JSON.stringify(Object.entries(COMMANDS).map(([name, { description, options }]) => ({ name, description, options, type: 1 }))),
    redirect: "error",
    signal: AbortSignal.timeout(10000),
  });
  if (!answer.ok) throw new Error(`Discord answered HTTP ${answer.status}`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (process.argv[2] === "--register") {
    register(process.env.DISCORD_APP_ID, process.env.DISCORD_BOT_TOKEN).then(
      () => console.log("Registered /waiting, /failing, /status and /why."),
      (error) => {
        console.error(error.message);
        process.exit(1);
      },
    );
  } else {
    const key = process.env.DISCORD_PUBLIC_KEY;
    if (!/^[0-9a-f]{64}$/i.test(key ?? "")) {
      console.error("DISCORD_PUBLIC_KEY is missing: Discord developer portal > your app > General Information > Public Key.");
      process.exit(2);
    }
    if (!process.env.DISCORD_ALLOWED_IDS) console.error("DISCORD_ALLOWED_IDS is empty: nobody gets an answer yet.");
    const port = Number(process.env.PORT) || 8788;
    server(key, process.env.DISCORD_ALLOWED_IDS).listen(port, "127.0.0.1", () => console.log(`Listening on 127.0.0.1:${port}`));
  }
}
