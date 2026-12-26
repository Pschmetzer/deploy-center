#!/usr/bin/env node
// The receiver of worker.mjs on your own computer or server: node local.mjs [--port 8787] [--file waiting.json]
// It listens on 127.0.0.1 only; GitHub reaches it through a tunnel or a reverse proxy of yours (with HTTPS). The settings are read
// from the environment: GITHUB_WEBHOOK_SECRET, LIVE_TOKEN, READ_TOKEN. Node 20 or newer, no packages.
import { createServer } from "node:http";
import { readFileSync, renameSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import worker from "./worker.mjs";

const opts = { "--port": "8787", "--file": "waiting.json" };
for (let i = 2; i < process.argv.length; i += 2) {
  if (!(process.argv[i] in opts) || process.argv[i + 1] === undefined) { console.error("Usage: node local.mjs [--port 8787] [--file waiting.json]"); process.exit(2); }
  opts[process.argv[i]] = process.argv[i + 1];
}
const port = Number(opts["--port"]), file = resolve(opts["--file"]);
if (!Number.isInteger(port) || port < 0 || port > 65535) { console.error("--port takes a number from 0 to 65535"); process.exit(2); }
let data = {};
try { data = JSON.parse(readFileSync(file, "utf8")); } catch (e) { if (e.code !== "ENOENT") { console.error(`${file} cannot be read: ${e.message}`); process.exit(1); } }
const save = () => { writeFileSync(`${file}.tmp`, JSON.stringify(data), { mode: 0o600 }); renameSync(`${file}.tmp`, file); };
const WAITING = {
  async get(key) { return Object.hasOwn(data, key) ? structuredClone(data[key]) : null; },
  async put(key, value) { data = { ...data, [key]: JSON.parse(value) }; save(); },
  async delete(key) { const { [key]: _, ...rest } = data; data = rest; save(); },
  async list() { return { keys: Object.keys(data).map((name) => ({ name })), list_complete: true }; },
};
const { GITHUB_WEBHOOK_SECRET, LIVE_TOKEN, READ_TOKEN } = process.env, MAX = 5 * 1024 * 1024;
// One request after the other, so that two pushes at once cannot overwrite each other.
let queue = Promise.resolve();
const server = createServer((req, res) => {
  const parts = []; let size = 0;
  req.on("data", (d) => { size += d.length; if (size <= MAX) parts.push(d); });
  req.on("end", () => {
    queue = queue.then(async () => {
      if (size > MAX) { res.writeHead(413).end("too large"); return; }
      const init = { method: req.method, headers: Object.entries(req.headers).filter(([, v]) => typeof v === "string") };
      if (req.method === "POST") init.body = Buffer.concat(parts);
      const r = await worker.fetch(new Request(new URL(req.url, "http://127.0.0.1"), init), { GITHUB_WEBHOOK_SECRET, LIVE_TOKEN, READ_TOKEN, WAITING });
      res.writeHead(r.status, Object.fromEntries(r.headers)).end(await r.text());
    }).catch((e) => { console.error(e.message); if (!res.headersSent) res.writeHead(500); res.end("error"); });
  });
});
server.requestTimeout = 30000;
server.listen(port, "127.0.0.1", () => console.log(`Listening on http://127.0.0.1:${server.address().port}`));
