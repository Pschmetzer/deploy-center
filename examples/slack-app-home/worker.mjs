// A Slack "App Home" tab that lists what waits to go live. Read-only: it has no button, knows no host and no key of one,
// and cannot start, stop or change a deploy. A Cloudflare Worker cannot run `deploys`, so report.sh on a computer of yours
// sends the list; the Home tab shows the last one and says how old it is.
//   POST /report        the list from report.sh (Authorization: Bearer REPORT_TOKEN)
//   POST /slack/events  Slack's Events API (signed): app_home_opened publishes the tab
// Settings: SLACK_SIGNING_SECRET, SLACK_BOT_TOKEN, SLACK_USERS (member IDs that may see the list, comma-separated; nobody
// without it), REPORT_TOKEN, and the KV namespace WAITING. A missing secret closes its address.
const MAX_BODY = 256 * 1024, MAX_PROJECTS = 500, SHOWN = 40;
const enc = new TextEncoder();
const answer = (status, body) => new Response(typeof body === "string" ? body : JSON.stringify(body), {
  status, headers: { "content-type": typeof body === "string" ? "text/plain; charset=utf-8" : "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff" },
});
async function hmac(key, data) {
  const k = await crypto.subtle.importKey("raw", enc.encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return [...new Uint8Array(await crypto.subtle.sign("HMAC", k, enc.encode(data)))].map((b) => b.toString(16).padStart(2, "0")).join("");
}
// Compared through a hash with a key made for this one call: how long it takes says nothing about the secret.
async function same(a, b) {
  const key = crypto.randomUUID();
  const [x, y] = await Promise.all([hmac(key, a), hmac(key, b)]);
  let d = 0;
  for (let i = 0; i < x.length; i++) d |= x.charCodeAt(i) ^ y.charCodeAt(i);
  return d === 0;
}
// The body as text, or null when it is larger than allowed.
async function read(request) {
  if (Number(request.headers.get("content-length") ?? 0) > MAX_BODY) return null;
  const bytes = await request.arrayBuffer();
  return bytes.byteLength > MAX_BODY ? null : new TextDecoder().decode(bytes);
}
const parse = (text) => { try { return JSON.parse(text); } catch { return null; } };
// Names come from a repository: one line, no control or direction characters, short.
const line = (text, max) => String(text ?? "").replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u202a-\u202e\u2060\u2066-\u2069\ufeff]/g, " ").trim().slice(0, max);
const count = (n) => (Number.isInteger(n) && n >= 0 && n < 1e6 ? n : null);

async function onReport(request, env) {
  if (!env.REPORT_TOKEN) return answer(503, "REPORT_TOKEN is not set");
  if (!(await same(request.headers.get("authorization") ?? "", `Bearer ${env.REPORT_TOKEN}`))) return answer(401, "wrong or missing token");
  const body = await read(request);
  if (body === null) return answer(413, "too large");
  const p = parse(body);
  if (!p || !Array.isArray(p.projects) || p.projects.length > MAX_PROJECTS) return answer(400, `needs {"projects":[…]}, ${MAX_PROJECTS} at most`);
  if (!p.projects.every((x) => x && typeof x.name === "string" && line(x.name, 100))) return answer(400, "each project needs a name");
  const projects = p.projects.map((x) => ({ name: line(x.name, 100), platform: line(x.platform, 30), commits: count(x.pendingCommits) }));
  await env.WAITING.put("list", JSON.stringify({ at: Math.floor(Date.now() / 1000), partial: p.partial === true, projects }));
  return answer(200, { projects: projects.length });
}

/** The Home tab for a saved list (null: none yet). Plain text only, so a name cannot mention anyone or make a link. */
export function view(list, now = Date.now() / 1000) {
  const text = (t) => ({ type: "plain_text", text: t, emoji: false });
  const section = (t) => ({ type: "section", text: text(t) });
  const note = (t) => ({ type: "context", elements: [text(t)] });
  const blocks = [{ type: "header", text: text("Waiting to go live") }];
  if (!list) blocks.push(section("No list yet. Run report.sh on the computer that has deploys."));
  else {
    const n = list.projects.length;
    if (!n) blocks.push(section(list.partial ? "Nothing waits among the projects that could be read." : "Nothing is waiting."));
    for (const p of list.projects.slice(0, SHOWN)) {
      const commits = p.commits === null ? "changes waiting" : `${p.commits} ${p.commits === 1 ? "commit" : "commits"} waiting`;
      blocks.push(section(`${p.name}${p.platform ? ` (${p.platform})` : ""}: ${commits}`));
    }
    if (n > SHOWN) blocks.push(note(`… and ${n - SHOWN} more.`));
    if (list.partial) blocks.push(note("Some projects could not be read, so this list may be short."));
    const minutes = Math.max(0, Math.floor((now - list.at) / 60));
    const age = minutes < 60 ? `${minutes} min` : minutes < 2880 ? `${Math.floor(minutes / 60)} h` : `${Math.floor(minutes / 1440)} days`;
    blocks.push(note(`As of ${age} ago. Read only: a deploy stays a click in Deploy Center.`));
  }
  return { type: "home", blocks };
}

async function publish(user, env, send) {
  const users = String(env.SLACK_USERS ?? "").split(",").map((u) => u.trim()).filter(Boolean);
  const shown = users.includes(user)
    ? view(await env.WAITING.get("list", "json"))
    : { type: "home", blocks: [{ type: "section", text: { type: "plain_text", text: `This list is not shared with you. Your member ID: ${user}`, emoji: false } }] };
  try {
    const r = await send("https://slack.com/api/views.publish", {
      method: "POST",
      headers: { authorization: `Bearer ${env.SLACK_BOT_TOKEN}`, "content-type": "application/json; charset=utf-8" },
      body: JSON.stringify({ user_id: user, view: shown }),
      redirect: "manual",
      signal: AbortSignal.timeout(10000),
    });
    const said = await r.json();
    if (!said.ok) console.error(`Slack did not take the Home tab: ${line(said.error, 80)}`);
  } catch (error) {
    console.error(`Slack was not reached: ${line(error.message, 200)}`);
  }
}

async function onSlack(request, env, ctx, send) {
  if (!env.SLACK_SIGNING_SECRET || !env.SLACK_BOT_TOKEN) return answer(503, "SLACK_SIGNING_SECRET or SLACK_BOT_TOKEN is not set");
  const body = await read(request);
  if (body === null) return answer(413, "too large");
  const time = request.headers.get("x-slack-request-timestamp") ?? "";
  // Older than five minutes is refused: a replay.
  if (!/^\d{9,11}$/.test(time) || Math.abs(Date.now() / 1000 - Number(time)) > 300
    || !(await same(request.headers.get("x-slack-signature") ?? "", `v0=${await hmac(env.SLACK_SIGNING_SECRET, `v0:${time}:${body}`)}`))) {
    return answer(401, "not signed by Slack");
  }
  const p = parse(body);
  if (!p) return answer(400, "not JSON");
  if (p.type === "url_verification") return answer(200, { challenge: String(p.challenge ?? "") });
  const e = p.event;
  if (p.type === "event_callback" && e?.type === "app_home_opened" && e.tab !== "messages" && /^[UW][A-Z0-9]{2,30}$/.test(e.user ?? "")) {
    const done = publish(e.user, env, send);
    // Slack wants its answer within three seconds: the tab is published after it.
    if (ctx?.waitUntil) ctx.waitUntil(done);
    else await done;
  }
  return answer(200, "ok");
}

export async function handle(request, env, ctx, send = fetch) {
  const { pathname } = new URL(request.url);
  if (pathname !== "/report" && pathname !== "/slack/events") return answer(404, "not found");
  if (request.method !== "POST") return answer(405, "use POST");
  return pathname === "/report" ? onReport(request, env) : onSlack(request, env, ctx, send);
}

export default { fetch: (request, env, ctx) => handle(request, env, ctx) };
