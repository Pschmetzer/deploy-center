// The shared mode of server.mjs (--http): one Streamable HTTP server for every Claude session on this Mac, instead of
// one node process each. Only on 127.0.0.1, only with the token of <config>/mcp-token (mode 600), never for a web page
// (no Origin, the Host must be this address). The client's environment does not reach it: it runs with its own.
import { createServer } from "node:http";
import { createHash, randomUUID, timingSafeEqual } from "node:crypto";
import { readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { StreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/streamableHttp.js";

const MAX_BODY = 4_000_000;
const IDLE_MS = 3 * 24 * 3600 * 1000; // a session nobody used for three days is closed
const MAX_SESSIONS = (() => { const n = Number.parseInt(process.env.DEPLOYS_MCP_MAX_SESSIONS ?? "", 10); return Number.isFinite(n) && n > 0 ? n : 64; })(); // open sessions at once
const MAX_FAILS = 20, FAIL_WINDOW_MS = 60_000, LOCK_MS = 30_000; // wrong tokens per minute before a short lock

export async function serveHttp({ newState, makeServer, watch, stop }) {
  const config = process.env.DEPLOYS_CONFIG || join(homedir(), ".config", "deploys");
  const tokenFile = process.env.DEPLOYS_MCP_TOKEN_FILE || join(config, "mcp-token");
  const port = Number.parseInt(process.env.DEPLOYS_MCP_PORT ?? "47613", 10);
  let token = "";
  // A token other users can read is no token: refuse it (POSIX modes only).
  try {
    if (process.platform !== "win32" && (statSync(tokenFile).mode & 0o077) !== 0) {
      process.stderr.write(`deploys MCP: ${tokenFile} is readable by others. Run: chmod 600 "${tokenFile}"\n`);
      process.exit(78);
    }
  } catch {}
  try { token = readFileSync(tokenFile, "utf8").trim(); } catch {}
  if (token.length < 32) {
    process.stderr.write(`deploys MCP: no token in ${tokenFile}. Set it up with: deploys mcp-shared on\n`);
    process.exit(78);
  }
  const digest = (s) => createHash("sha256").update(s).digest();
  const want = digest(`Bearer ${token}`);
  const open = new Map(); // session id -> { transport, state, seen }
  let fails = [], lockedUntil = 0; // times of wrong tokens, and the end of a lock after too many

  const refuse = (res, status, text) => {
    res.writeHead(status, { "content-type": "application/json" });
    res.end(JSON.stringify({ jsonrpc: "2.0", error: { code: -32000, message: text }, id: null }));
  };
  const body = (req) => new Promise((resolve, reject) => {
    const parts = [];
    let size = 0;
    req.on("data", (d) => { size += d.length; if (size > MAX_BODY) { reject(new Error("too large")); req.destroy(); } else parts.push(d); });
    req.on("end", () => { try { resolve(JSON.parse(Buffer.concat(parts).toString("utf8"))); } catch (e) { reject(e); } });
    req.on("error", reject);
  });

  const http = createServer(async (req, res) => {
    try {
      const host = req.headers.host;
      if (req.headers.origin !== undefined || (host !== `127.0.0.1:${port}` && host !== `localhost:${port}`)) return refuse(res, 403, "Not from here.");
      // /health says only that it runs; how many sessions are open is for the holder of the token.
      if (req.url === "/health") {
        const known = timingSafeEqual(digest(req.headers.authorization ?? ""), want);
        res.writeHead(200, { "content-type": "application/json" });
        return res.end(JSON.stringify(known ? { ok: true, sessions: open.size } : { ok: true }));
      }
      if (req.url !== "/mcp") return refuse(res, 404, "No such path.");
      const now = Date.now();
      if (now < lockedUntil) { res.setHeader("retry-after", String(Math.ceil((lockedUntil - now) / 1000))); return refuse(res, 429, "Too many wrong tokens. Wait a moment."); }
      if (!timingSafeEqual(digest(req.headers.authorization ?? ""), want)) {
        fails = fails.filter((t) => now - t < FAIL_WINDOW_MS); fails.push(now);
        if (fails.length >= MAX_FAILS) { lockedUntil = now + LOCK_MS; fails = []; }
        return refuse(res, 401, "Wrong or missing token.");
      }
      const id = req.headers["mcp-session-id"];
      const parsed = req.method === "POST" ? await body(req) : undefined;
      let s = id ? open.get(id) : undefined;
      if (!s) {
        // A session from before a restart: 404 tells the client to start a new one.
        if (id) return refuse(res, 404, "No such session.");
        if (req.method !== "POST" || parsed?.method !== "initialize") return refuse(res, 400, "Not initialized.");
        if (open.size >= MAX_SESSIONS) {
          // Make room by closing the session idle the longest, instead of turning the new client away.
          let oldest; for (const [k, v] of open) if (!oldest || v.seen < oldest[1].seen) oldest = [k, v];
          if (!oldest) return refuse(res, 429, "Too many open sessions.");
          open.delete(oldest[0]);
          try { await oldest[1].transport.close(); } catch { /* already closed */ }
        }
        const state = newState();
        const transport = new StreamableHTTPServerTransport({
          sessionIdGenerator: () => randomUUID(),
          onsessioninitialized: (sid) => open.set(sid, s),
        });
        s = { transport, state, seen: Date.now() };
        transport.onclose = () => { if (transport.sessionId) open.delete(transport.sessionId); };
        await makeServer(state).connect(transport);
      }
      s.seen = Date.now();
      await s.transport.handleRequest(req, res, parsed);
    } catch (e) {
      if (!res.headersSent) refuse(res, 400, "Bad request.");
      process.stderr.write(`deploys MCP: ${e?.message ?? e}\n`);
    }
  });
  // Slow clients (Slowloris): headers and the whole request must arrive in time; idle connections are dropped.
  http.headersTimeout = 10_000; http.requestTimeout = 30_000; http.keepAliveTimeout = 5_000;
  await new Promise((resolve, reject) => { http.once("error", reject); http.listen(port, "127.0.0.1", resolve); });
  process.stderr.write(`deploys MCP: shared server on http://127.0.0.1:${port}/mcp\n`);

  // An update of the server or a changed policy file: end when no write runs; launchd starts the new one.
  const stamp = (f) => { try { return statSync(f).mtimeMs; } catch { return 0; } };
  watch = [...watch, tokenFile]; // a rotated token ends the server too (launchd starts it again with the new one)
  const before = watch.map(stamp);
  setInterval(() => {
    for (const [sid, s] of open) if (!s.state.writing && Date.now() - s.seen > IDLE_MS) { open.delete(sid); s.transport.close().catch(() => {}); }
    if (watch.some((f, i) => stamp(f) !== before[i]) && ![...open.values()].some((s) => s.state.writing)) stop();
  }, Number.parseInt(process.env.DEPLOYS_MCP_WATCH_MS ?? "30000", 10)).unref();
}
