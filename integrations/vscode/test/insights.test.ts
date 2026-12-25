import assert from "node:assert/strict";
import { test } from "node:test";
import { isLiveRef, isLiveText, parseIsLive, parseSiteCheck, siteCheckText, costStatusText, costTooltip, deployPreviewLines, parseTimeline, projectOf, timelineFor, timelineIcon, localTime, timelineWhen, freezeStatusText, freezeTooltip, parseFreeze, outageStatusText, outageTooltip, parseHistory, parseOutages, parseMonthCost, pendingDetails, pendingLabel, pendingRows, pendingSummary, plain, rollbackPreview, rollbackPreviewText, ruleText, parseWhy, whyText, repoCheckText } from "../src/insights";
import { mergeProjects } from "../src/model";

const NOW = new Date("2026-11-20T10:00:00Z");
const costs = (month: string, missing = 0) => JSON.stringify({ currency: "USD", missingDays: missing, days: [], months: [{ month: "2026-10", total: 99, build: 90, days: 31 }, { month, total: 12.345, build: 8.1, days: 14 }] });

test("parseMonthCost: the month of today, not another one", () => {
  const c = parseMonthCost(costs("2026-11"), NOW);
  assert.deepEqual(c, { month: "2026-11", usd: 12.345, buildUsd: 8.1, days: 14, partial: false, currency: "USD" });
  assert.equal(costStatusText(c!), "$(credit-card) $12.35");
  assert.equal(parseMonthCost(costs("2026-12"), NOW), null);
});

test("parseMonthCost: unread days make a floor; junk is null", () => {
  const c = parseMonthCost(costs("2026-11", 2), NOW)!;
  assert.equal(c.partial, true);
  assert.equal(costStatusText(c), "$(credit-card) $12.35+");
  assert.match(costTooltip(c), /floor/);
  for (const bad of ["", "nope", "[]", "{}", '{"months":[{"month":"2026-11","total":"x"}]}']) assert.equal(parseMonthCost(bad, NOW), null, bad);
});

const FREEZE = { configured: true, closedNow: true, reason: "release freeze", rules: [{ n: 1, days: ["fri"], from: "15:00", to: "24:00", reason: "release freeze" }, { n: 2, days: null, from: "00:00", to: "06:00", reason: null }] };

test("parseFreeze, its status text and tooltip", () => {
  const f = parseFreeze(JSON.stringify(FREEZE))!;
  assert.equal(f.closedNow, true);
  assert.equal(freezeStatusText(f), "$(lock) Deploys closed");
  assert.equal(freezeStatusText({ ...f, closedNow: false }), "$(unlock) Deploy window open");
  assert.equal(ruleText(f.rules[0]), "fri 15:00–24:00 (release freeze)");
  assert.equal(ruleText(f.rules[1]), "every day 00:00–06:00");
  assert.match(freezeTooltip(f), /Closed now: release freeze\..*\n1\. fri 15:00–24:00.*\n2\. every day/);
});

test("no closed times: nothing to show; junk is null", () => {
  assert.equal(freezeStatusText(parseFreeze('{"configured":false,"closedNow":false,"rules":[]}')), null);
  assert.equal(freezeStatusText(null), null);
  for (const bad of ["", "x", "[]", '{"rules":[]}']) assert.equal(parseFreeze(bad), null, bad);
});

const status = [{ platform: "vercel", name: "a", repo: "me/a", phase: "ready" }, { platform: "vercel", name: "b", repo: "me/b" }, { platform: "render", name: "c", repo: "me/c" }, { platform: "vercel", name: "d" }];
const changed = [
  { name: "a", platform: "vercel", pendingCommits: 2, pendingPRs: 1, oldestPendingAt: 1000, headSha: "abcdef123", headMsg: "Fix\u001b[31m login\nsecond" },
  { name: "b", platform: "vercel", pendingCommits: 5, pendingPRs: 0, oldestPendingAt: 2000 },
  { name: "c", platform: "render", pendingCommits: null },
];

test("pendingRows: most commits first, unknown last; details are plain text", () => {
  const rows = pendingRows(mergeProjects(changed, status), 1000 + 3 * 86400);
  assert.deepEqual(rows.map((r) => r.project.name), ["b", "a", "c"]);
  assert.equal(pendingLabel(rows[0]), "5 commits");
  assert.equal(pendingLabel(rows[2]), "commits waiting (count unknown)");
  assert.deepEqual(pendingDetails(rows[1]), ["abcdef1 Fix [31m login", "1 pull request waiting", "waiting for 3 d", "Vercel · me/a"]);
  assert.equal(pendingSummary(rows), "7+ commits in 3 projects");
  assert.equal(pendingSummary(rows.slice(0, 1)), "5 commits in 1 project");
  assert.equal(pendingSummary([]), "");
});

test("plain: control characters out, long text cut", () => {
  assert.equal(plain("a\u0000b\nc\t d"), "a b c d");
  assert.equal(plain("x".repeat(200), 10), "xxxxxxxxx…");
});

const HIST = JSON.stringify([
  { when: "2026-11-19 09:00", target: "preview", state: "READY", commit: "fff9999", source: "git" },
  { when: "2026-11-18 14:05", target: "production", state: "READY", commit: "cccc333", source: "cli" },
  { when: "2026-11-18 14:00", target: "production", state: "READY", commit: "cccc333", source: "cli" },
  { when: "2026-11-17 10:00", target: "production", state: "ERROR", commit: "bbbb222", source: "git" },
  { when: "2026-11-16 08:30", target: "production", state: "READY", commit: "aaaa111", source: "git" },
]);

test("rollbackPreview: skips previews, failures and a redeploy of the same commit", () => {
  const p = rollbackPreview(parseHistory(HIST)!)!;
  assert.equal(p.current.commit, "cccc333");
  assert.equal(p.target.commit, "aaaa111");
  const t = rollbackPreviewText("web", p);
  assert.equal(t.message, "Rolling back web would put aaaa111 live again.");
  // The history says UTC; shown in local time.
  assert.ok(t.detail.includes(`Live now: cccc333 · ${localTime(Date.parse("2026-11-18T14:05:00Z"))} · cli\nWould go back to: aaaa111`), t.detail);
  assert.match(t.detail, /Nothing was changed\.$/);
});

test("rollbackPreview: Render rows (no target, trigger instead of source); nothing to go back to", () => {
  const render = parseHistory(JSON.stringify([{ when: "w1", state: "live", commit: "d1", trigger: "api" }, { when: "w0", state: "deactivated", commit: "d0", trigger: "api" }]))!;
  const p = rollbackPreview(render)!;
  assert.equal(p.target.commit, "d0");
  assert.equal(p.target.source, "api");
  assert.equal(rollbackPreview(render.slice(0, 1)), null);
  assert.equal(rollbackPreview([]), null);
  assert.match(rollbackPreviewText("web", null).message, /no earlier production deploy/);
  assert.equal(parseHistory("nope"), null);
  assert.equal(parseHistory("{}"), null);
});

test("parseOutages: only the open ones, a text that is not the answer is refused", () => {
  const out = JSON.stringify({ projects: [{ name: "api", open: 1, openSince: "2026-11-19T08:00:00Z" }, { name: "web", open: 0, openSince: null }] });
  const list = parseOutages(out);
  assert.deepEqual(list, [{ name: "api", platform: "", since: "2026-11-19T08:00:00Z" }]);
  assert.equal(outageStatusText(list), "$(error) 1 open outage");
  assert.equal(outageStatusText([]), null);
  assert.match(outageTooltip(list ?? []), /api · 2026-11-19 \d\d:00/);
  assert.equal(parseOutages("nope"), null);
});

test("deployPreviewLines: nothing for no preview; an unknown risk is left out", () => {
  assert.deepEqual(deployPreviewLines(null), []);
  const base = { verdict: "ok", risk: { level: "unknown", reasons: [] }, freeze: { denied: false, reason: null }, rule: null, budget: null, checklist: [] };
  assert.deepEqual(deployPreviewLines(base), []);
  assert.deepEqual(deployPreviewLines({ ...base, verdict: "unknown", blockers: ["waiting commits not readable"] }), ["Risk not checked: waiting commits not readable"]);
  assert.deepEqual(deployPreviewLines({ ...base, risk: { level: "green", reasons: [] }, rule: { name: "r", action: "deploy" } }), ["Risk: low"]);
  assert.deepEqual(deployPreviewLines({ ...base, freeze: { denied: true, reason: null } }), ["The deploy window is closed (closed time): the start will be refused."]);
});

test("timeline: parsed, filtered to the shown projects, the right twin, icons and times", () => {
  const e = parseTimeline('{"entries":[{"at":"2026-11-19T10:30:00Z","platform":"AWS Amplify","name":"web","kind":"failed","detail":"x"},{"at":"2026-11-18T08:00:00Z","platform":"","name":"other","kind":"deploy"},{"name":"no-time"}]}')!;
  assert.equal(e.length, 2);
  const label = (id: string) => (id === "amplify" ? "AWS Amplify" : id);
  const shown = [{ name: "web", platform: "vercel" }, { name: "web", platform: "amplify" }];
  assert.deepEqual(timelineFor(e, shown, label).map((x) => x.name), ["web"]);
  assert.equal(projectOf(e[0], shown, label)?.platform, "amplify");
  assert.equal(projectOf(e[1], shown, label), undefined);
  assert.equal(timelineIcon("failed"), "$(error)");
  assert.equal(timelineIcon("rollback"), "$(history)");
  assert.equal(timelineIcon("deploy"), "$(rocket)");
  assert.equal(timelineWhen("2026-11-19T10:30:00Z"), localTime(Date.parse("2026-11-19T10:30:00Z")));
  assert.match(timelineWhen("2026-11-19T10:30:00Z"), /^2026-11-(18|19|20) \d\d:\d\d$/);
  assert.equal(parseTimeline("[]"), null);
});

test("isLiveRef: a commit or #42, nothing else", () => {
  assert.equal(isLiveRef(" abc1234 "), "abc1234");
  assert.equal(isLiveRef("#42"), "#42");
  for (const bad of ["", "main", "abc12", "#", "#x", "--all", "abc1234 --json", "g".repeat(7)]) assert.equal(isLiveRef(bad), null, bad);
});

test("parseIsLive and isLiveText: live, waiting, unknown, not merged", () => {
  const r = parseIsLive(JSON.stringify({ commit: "abc1234def", pr: "42", projects: [
    { project: "shop-web", platform: "vercel", state: "live", liveSince: "2026-12-12 14:03 UTC" },
    { project: "shop-api", platform: "render", state: "waiting", liveSince: null },
    { project: "odd\u001b[2J", platform: "x", state: "weird" }, { platform: "x" }] }))!;
  assert.equal(r.projects.length, 3);
  const tx = isLiveText(r, "#42");
  assert.equal(tx.message, "#42 is live on 1 of 3 projects.");
  assert.equal(tx.detail, "shop-web (vercel): live since 2026-12-12 14:03 UTC\nshop-api (render): not live yet\nodd [2J (x): unknown (no live commit known, or GitHub did not answer)");
  assert.equal(isLiveText({ ...r, projects: [r.projects[0]] }, "#42").message, "#42 is live on every project (1).");
  assert.equal(isLiveText(parseIsLive(JSON.stringify({ commit: null, pr: "7", merged: false, projects: [] }))!, "#7").message, "#7 is not merged: nothing of it can be live.");
  assert.equal(isLiveText(parseIsLive('{"commit":"abc1234","projects":[]}')!, "abc1234").message, "No project's repo holds abc1234.");
  for (const bad of ["", "[]", "{}", "nope"]) assert.equal(parseIsLive(bad), null, bad);
});

test("parseSiteCheck and siteCheckText: what needs a look per check; a check that did not run", () => {
  const s = parseSiteCheck(JSON.stringify({
    dns: { domains: [{ host: "shop.example", platform: "vercel", state: "elsewhere", pointsTo: ["netlify"] }, { host: "docs.example", state: "ok" }], problems: 1 },
    seo: { sites: [{ name: "shop-web", state: "hidden", hidden: ["robots.txt disallows all"] }], hidden: 1 },
    headers: { sites: [{ name: "shop-web", grade: "F", state: "weak", missing: ["hsts", "frames"] }, { name: "docs-web", grade: "A", state: "ok", missing: [] }], weak: 1 },
    redirects: { domains: [{ host: "shop.example", state: "ok" }], problems: 0 },
    mixed: null,
    cookies: { sites: [{ project: "shop-web", weak: 1, cookies: [{ name: "sid", state: "weak" }, { name: "theme", state: "ok" }] }], cookies: 2, weak: 1 },
    cache: { sites: [{ project: "docs-web", problems: 2 }], problems: 2 },
    compression: { sites: [{ project: "blog-web", problems: 1 }], problems: 1 },
    meta: { sites: [{ project: "shop-web", problems: ["no viewport", "no title"], notes: [] }], problems: 2 },
    tls: { sites: [{ project: "vercel:shop-web", problems: ["accepts TLS 1.0 or 1.1, which browsers dropped in 2020"], notes: [] }], problems: 1 },
    notfound: { sites: [{ project: "vercel:shop-web", problems: ["a missing page answers 200: a soft 404"], notes: [] }], problems: 1 },
    securitytxt: { sites: [{ project: "vercel:docs-web", problems: ["expired 3 days ago"], notes: [] }], problems: 1, missing: 0 },
    images: { sites: [{ project: "vercel:shop-web", problems: 0, notes: 1 }], problems: 0, images: 4 },
    sitemap: { sites: [{ project: "vercel:docs-web", problems: [], notes: ["no sitemap"] }], problems: 0, without: 2 },
    a11y: { sites: [{ project: "vercel:shop-web", problems: [], notes: ["no <h1>"] }], problems: 0 },
    problems: 9,
  }))!;
  assert.deepEqual(s.checks.map((c) => `${c.id}:${c.ran}:${c.rows.length}`), ["dns:true:1", "seo:true:1", "headers:true:1", "redirects:true:0", "mixed:false:0", "cookies:true:1", "cache:true:1", "compression:true:1", "meta:true:1", "tls:true:1", "notfound:true:1", "securitytxt:true:1", "images:true:0", "sitemap:true:0", "a11y:true:0"]);
  assert.equal(s.checks[0].rows[0].detail, "Points at netlify, not vercel");
  assert.equal(s.checks[2].summary, "shop-web F, docs-web A (1 without HSTS and frame protection)");
  assert.equal(s.checks[3].summary, "1 domain, leading to one https address");
  assert.equal(s.checks[4].summary, "Could not run (deploys mixed-content)");
  assert.equal(s.checks[5].rows[0].detail, "Weak: sid");
  assert.equal(s.checks[6].rows[0].detail, "2 files cached too long");
  assert.equal(s.checks[7].summary, "1 file sent uncompressed");
  assert.equal(s.checks[8].rows[0].detail, "no viewport; no title");
  assert.equal(s.checks[9].summary, "1 site accepts TLS 1.0 or 1.1");
  assert.equal(s.checks[10].summary, "1 site does not answer 404");
  assert.equal(s.checks[11].rows[0].detail, "expired 3 days ago");
  assert.equal(s.checks[12].summary, "4 images, each with alt text, loading, under 500 KB");
  assert.equal(s.checks[13].summary, "In order where there is one; 2 sites without");
  assert.equal(s.checks[14].summary, "Links, buttons and fields named, zoom allowed");
  const tx = siteCheckText(s);
  assert.equal(tx.message, "Site checks: 9 things to look at. 1 check could not run.");
  assert.match(tx.detail, /^DNS: 1 of 2 domains not pointing at their host\n {4}shop\.example: Points at netlify, not vercel\n/);
  const old = parseSiteCheck('{"dns":{"domains":[]},"seo":{"sites":[]},"headers":null,"problems":0}')!;
  assert.deepEqual(old.checks.map((c) => c.id), ["dns", "seo", "headers"]);
  assert.equal(siteCheckText(old).message, "Site checks: nothing to look at. 1 check could not run.");
  const newer = parseSiteCheck('{"dns":{"domains":[]},"seo":{"sites":[]},"fonts":{"problems":2},"other":null,"problems":2}')!;
  assert.deepEqual(newer.checks.map((c) => `${c.id}:${c.ran}:${c.summary}`), ["dns:true:0 domains, all pointing at their host", "seo:true:0 sites, all indexable", "fonts:true:2 problems: deploys site-check", "other:false:Could not run (deploys site-check)"]);
  const esc = parseSiteCheck(JSON.stringify({ dns: { domains: [{ host: "a\u001b[2Jb.example", state: "none" }] }, seo: { sites: [] }, problems: 1 }))!;
  assert.ok(!/\u001b/.test(esc.checks[0].rows[0].title));
  for (const bad of ["", "null", "[]", "{}", "x", '{"dns":{}}']) assert.equal(parseSiteCheck(bad), null, bad);
});

test("parseWhy and whyText: what holds first, with the commands that clear it; nothing holding", () => {
  const w = parseWhy(JSON.stringify({ project: "vercel:shop-web", offline: false, held: 2, checks: [
    { check: "observer", holds: false, says: "this Mac may deploy", clear: null },
    { check: "snooze", holds: true, says: "snoozed until Tue 18:00", clear: "deploys snooze shop-web --undo" },
    { check: "window", holds: true, says: "the deploy window is closed: Friday", clear: "deploys window next" },
    { check: "odd", holds: false },
  ] }))!;
  assert.equal(w.held, 2);
  assert.equal(w.checks.length, 3);
  const tx = whyText(w, "shop-web");
  assert.equal(tx.message, "2 things hold shop-web back.");
  assert.equal(tx.detail.split("\n")[0], "✗ snoozed until Tue 18:00");
  assert.equal(tx.detail.split("\n")[1], "    → deploys snooze shop-web --undo");
  assert.match(tx.detail, /\n✓ this Mac may deploy$/);
  assert.equal(tx.commands, "deploys snooze shop-web --undo\ndeploys window next");
  const none = whyText(parseWhy('{"project":"x","offline":true,"checks":[{"check":"observer","holds":false,"says":"this Mac may deploy"}]}')!, "x");
  assert.equal(none.message, "Nothing holds x back.");
  assert.equal(none.commands, "");
  assert.match(none.detail, /Nothing on this Mac holds it back\.$/);
  for (const bad of ["", "[]", "{}", "nope"]) assert.equal(parseWhy(bad), null, bad);
});

test("repoCheckText: the problems as the message, one plain line per check", () => {
  const r = repoCheckText("## Repo checks: 2 problems\n\n- **Security alerts** (needs a look): 3 open (1 critical, 2 high): acme/shop\n- **Hygiene**: 1 of 2 repos have README, LICENSE\n- **Branch protection** (needs a look): 1 unprotected: acme/docs")!;
  assert.equal(r.message, "Repo checks: 2 problems.");
  assert.equal(r.detail, "⚠ Security alerts: 3 open (1 critical, 2 high): acme/shop\n✓ Hygiene: 1 of 2 repos have README, LICENSE\n⚠ Branch protection: 1 unprotected: acme/docs");
  assert.equal(repoCheckText("## Repo checks: 0 problems\n\n- **Runtimes**: every pinned runtime supported")!.message, "Repo checks: nothing to fix.");
  for (const bad of ["", "Repo checks:", "## Site checks: 1 problem"]) assert.equal(repoCheckText(bad), null, bad);
});

test("rollbackPreview: previews of Netlify, Coolify and Cloudflare are never live", () => {
  for (const [state, mark] of [["ready", { trigger: "deploy-preview" }], ["finished", { env: "pr-12" }], ["ready", { env: "preview" }]] as const) {
    const rows = parseHistory(JSON.stringify([{ state, commit: "pr", ...mark }, { state, commit: "a", env: "production" }, { state, commit: "b" }]))!;
    const p = rollbackPreview(rows)!;
    assert.equal(p.current.commit, "a");
    assert.equal(p.target.commit, "b");
  }
});
