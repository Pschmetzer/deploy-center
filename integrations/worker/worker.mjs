// What waits, without a Mac and without a GitHub App: a small Cloudflare Worker (or `node local.mjs` on a computer of yours).
//   POST /github    GitHub's push webhook (signed): commits on the default branch are noted as waiting
//   POST /live      {"repo":"acme/web","sha":"…"} with the live token: everything up to that commit is no longer waiting
//   GET  /waiting   the list, with the read token; ?format=text for lines, ?format=badge for a shields.io endpoint
// It keeps a repo's name and, per commit, its id, first line, author name and when it came. It knows no host and no key of one: it cannot start,
// stop or change a deploy. Settings: GITHUB_WEBHOOK_SECRET, LIVE_TOKEN, READ_TOKEN (a missing one closes its address), and the
// KV namespace WAITING. Two pushes to one repo within a second can overwrite each other: KV has no locks.
const MAX_BODY = 5 * 1024 * 1024, MAX_COMMITS = 200;
const REPO = /^[A-Za-z0-9][A-Za-z0-9-]{0,99}\/[A-Za-z0-9._-]{1,100}$/, SHA = /^[0-9a-f]{40}$/;
const enc = new TextEncoder();
const answer = (status, body) => new Response(typeof body === "string" ? body : JSON.stringify(body), {
  status, headers: { "content-type": typeof body === "string" ? "text/plain; charset=utf-8" : "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff" },
});
async function hmac(key, data) {
  const k = await crypto.subtle.importKey("raw", enc.encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC", k, data));
}
const hex = (bytes) => [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
// Compared through a hash with a key made for this one call: how long it takes says nothing about the secret.
async function same(a, b) {
  const key = hex(crypto.getRandomValues(new Uint8Array(32)));
  const [x, y] = await Promise.all([hmac(key, enc.encode(a)), hmac(key, enc.encode(b))]);
  let d = 0; for (let i = 0; i < x.length; i++) d |= x[i] ^ y[i];
  return d === 0;
}
const allowed = async (request, token) => Boolean(token) && same(request.headers.get("authorization") ?? "", `Bearer ${token}`);
// Titles are written by whoever can push: one line, no control or direction characters, short.
const line = (text, max) => String(text ?? "").split("\n")[0].replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u202a-\u202e\u2060\u2066-\u2069\ufeff]/g, " ").trim().slice(0, max);
async function read(request) {
  if (Number(request.headers.get("content-length") ?? 0) > MAX_BODY) return null;
  const body = new Uint8Array(await request.arrayBuffer());
  return body.length > MAX_BODY ? null : body;
}
const parse = (bytes) => { try { return JSON.parse(new TextDecoder().decode(bytes)); } catch { return null; } };

// GitHub takes a repo's name in any case, so the key is lower case; the name as GitHub writes it is kept in the value. A list
// noted under its written name (before this) is found too and moves to the lower-case key with the next write.
async function load(env, repo) {
  const key = repo.toLowerCase(), v = await env.WAITING.get(key, "json");
  if (v) return { key, v };
  let cursor;
  do {
    const page = await env.WAITING.list({ cursor });
    const was = page.keys.find((k) => k.name.toLowerCase() === key)?.name;
    if (was) return { key, was, v: await env.WAITING.get(was, "json") };
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);
  return { key, v: null };
}
async function save(env, { key, was }, value) {
  await env.WAITING.put(key, JSON.stringify(value));
  if (was && was !== key) await env.WAITING.delete(was);
}

async function onPush(request, env) {
  if (!env.GITHUB_WEBHOOK_SECRET) return answer(503, "GITHUB_WEBHOOK_SECRET is not set");
  const body = await read(request);
  if (!body) return answer(413, "too large");
  const want = `sha256=${hex(await hmac(env.GITHUB_WEBHOOK_SECRET, body))}`;
  if (!(await same(request.headers.get("x-hub-signature-256") ?? "", want))) return answer(401, "wrong signature");
  const event = request.headers.get("x-github-event");
  if (event !== "push") return answer(202, event === "ping" ? "pong" : "not a push");
  const p = parse(body), repo = p?.repository?.full_name;
  if (!REPO.test(repo ?? "") || !SHA.test(p.after ?? "") || !Array.isArray(p.commits)) return answer(400, "not a push event");
  if (p.deleted || p.ref !== `refs/heads/${p.repository.default_branch}`) return answer(202, "not the default branch");
  const found = await load(env, repo), old = found.v ?? { commits: [], dropped: 0 };
  const now = new Date().toISOString();
  const fresh = p.commits.filter((c) => SHA.test(c?.id ?? "")).map((c) => ({ sha: c.id, title: line(c.message, 100), author: line(c.author?.name, 60), at: now }));
  // A forced push rewrites the branch but names only the new commits: an amend of the last one would drop every earlier
  // one that still waits. They stay, and the list says its history was rewritten: better one too many than one hidden.
  const kept = old.commits.filter((c) => !fresh.some((f) => f.sha === c.sha));
  const rewritten = old.commits.length > 0 && Boolean(p.forced || old.rewritten);
  const all = [...kept, ...fresh], cut = Math.max(0, all.length - MAX_COMMITS);
  const commits = all.slice(cut);
  await save(env, found, { repo, head: p.after, commits, dropped: old.dropped + cut, rewritten });
  return answer(200, { repo, waiting: commits.length, ...(rewritten ? { rewritten } : {}) });
}

async function onLive(request, env) {
  if (!(await allowed(request, env.LIVE_TOKEN))) return answer(401, "wrong or missing token");
  const body = await read(request), p = body && parse(body);
  if (!REPO.test(p?.repo ?? "") || !SHA.test(p?.sha ?? "")) return answer(400, 'needs {"repo":"owner/name","sha":"<40 characters>"}');
  const found = await load(env, p.repo), old = found.v;
  if (!old) return answer(200, { repo: p.repo, waiting: 0, known: false });
  const at = old.commits.findIndex((c) => c.sha === p.sha);
  // A commit that was never seen (an older one, a rollback) takes nothing off the list: better one too many than one hidden.
  if (at < 0 && p.sha !== old.head) return answer(200, { repo: p.repo, waiting: old.commits.length, known: false });
  const commits = p.sha === old.head ? [] : old.commits.slice(at + 1);
  await save(env, found, { repo: found.was ?? p.repo, ...old, commits, dropped: 0, rewritten: commits.length > 0 && Boolean(old.rewritten) });
  return answer(200, { repo: p.repo, waiting: commits.length, known: true });
}

async function onWaiting(request, env, format) {
  if (!(await allowed(request, env.READ_TOKEN))) return answer(401, "wrong or missing token");
  const repos = []; let cursor;
  do {
    const page = await env.WAITING.list({ cursor });
    for (const { name } of page.keys) {
      const v = await env.WAITING.get(name, "json");
      if (v?.commits?.length) repos.push({ repo: v.repo ?? name, waiting: v.commits.length + (v.dropped ?? 0), since: v.commits[0].at, commits: v.commits, ...(v.rewritten ? { rewritten: true } : {}) });
    }
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);
  repos.sort((a, b) => (a.since < b.since ? -1 : 1));
  if (format === "badge") return answer(200, { schemaVersion: 1, label: "waiting", message: String(repos.length), color: repos.length ? "yellow" : "brightgreen" });
  if (format === "text") return answer(200, repos.length ? repos.map((r) => `${r.repo}: ${r.waiting} waiting since ${r.since.slice(0, 10)}, newest: ${r.commits.at(-1).title}${r.rewritten ? " (history rewritten)" : ""}`).join("\n") + "\n" : "Nothing is waiting.\n");
  return answer(200, { repos });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url), route = `${request.method} ${url.pathname}`;
    if (route === "POST /github") return onPush(request, env);
    if (route === "POST /live") return onLive(request, env);
    if (route === "GET /waiting") return onWaiting(request, env, url.searchParams.get("format"));
    return answer(404, "not found");
  },
};
