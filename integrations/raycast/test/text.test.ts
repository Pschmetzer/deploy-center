// Unit tests for the parts of the extension that need no Raycast API (src/lib/text.ts and
// src/lib/log.ts). Run: npm test (tsc into .test-out, then node --test). No network, no Raycast.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { freshTarget, pickProject, pickWaiting, rollbackAnswer, toolRow } from "../src/lib/text";
import type { ChangedProject } from "../src/lib/deploys";
import { changesMarkdown } from "../src/lib/changes";
import { aiPrompt, firstErrorBlock, isErrorLine, maskSecrets } from "../src/lib/log";
import {
  isLiveRef,
  isLiveSummary,
  parseIsLive,
  parseSiteCheck,
  siteCheckMarkdown,
  siteCheckSummary,
  parseWhy,
  whyCommands,
  whyMarkdown,
} from "../src/lib/text";
import {
  compareURL,
  followStep,
  hiddenBy,
  hiddenText,
  isFailed,
  localDayTime,
  parseHidden,
  planDrift,
  certDaysText,
  classify,
  cliEnv,
  costText,
  deployPreviewLines,
  helpHasRollbackDry,
  parseDeployPreview,
  parseDomains,
  historyLine,
  parseCaps,
  parseRollbackDry,
  planRowText,
  rollbackDryLine,
  snoozeUntil,
  rollbackPreview,
  usdText,
  idleText,
  commitsSum,
  commitsText,
  isFailedState,
  lastLines,
  platformLabel,
  plural,
  prsText,
  sortByAge,
  waitingSentence,
} from "../src/lib/text";

const project = (o: Partial<ChangedProject>): ChangedProject =>
  ({ name: "web", platform: "vercel", projectRef: "web", ...o }) as ChangedProject;

test("classify: a login error only from stderr's words, not any 401", () => {
  assert.equal(classify("Error: not logged in. Run vercel login"), "auth");
  assert.equal(classify("HTTP 401 from api.render.com"), "auth");
  assert.equal(classify("Fix #401 in api-403"), "failed");
  assert.equal(classify("something broke"), "failed");
});

test("lastLines: colour codes out, empty lines out, the last n", () => {
  assert.equal(lastLines("\u001b[31ma\u001b[0m\n\nb\nc\nd", 3), "b\nc\nd");
});

test("commitsText and prsText", () => {
  assert.equal(commitsText(project({ pendingCommits: 1 })), "1 commit");
  assert.equal(commitsText(project({ pendingCommits: 4, pendingPartial: true })), "4 commits+");
  assert.equal(commitsText(project({ pendingCommits: null })), "? commits");
  assert.equal(commitsText(project({ rewritten: true, pendingCommits: 3 })), "branch rewritten");
  assert.equal(prsText(project({ pendingPRs: 0 })), undefined);
  assert.equal(prsText(project({ pendingPRs: 2 })), "2 PRs");
});

test("waitingSentence names commits and PRs", () => {
  assert.equal(waitingSentence(project({ pendingCommits: 2, pendingPRs: 1 })), "2 commits, 1 PR waiting.");
});

test("sortByAge: oldest first, unknown age last, input untouched", () => {
  const list = [
    project({ name: "new", oldestPendingAt: 300 }),
    project({ name: "unknown" }),
    project({ name: "old", oldestPendingAt: 100 }),
  ];
  assert.deepEqual(
    sortByAge(list).map((p) => p.name),
    ["old", "new", "unknown"],
  );
  assert.equal(list[0].name, "new");
});

test("labels and counts", () => {
  assert.equal(platformLabel("amplify"), "AWS Amplify");
  assert.equal(platformLabel("fly"), "Fly");
  assert.equal(plural(1, "project"), "1 project");
  assert.equal(plural(0, "project"), "0 projects");
  assert.equal(isFailedState("ERROR"), true);
  assert.equal(isFailedState("build_failed"), true);
  assert.equal(isFailedState("READY"), false);
  assert.equal(isFailedState(null), false);
});

test("maskSecrets: the tokens the MCP server and VS Code mask", () => {
  const log = [
    "VERCEL_TOKEN=s3cr3t-value npm run build",
    "pushing with ghp_abcdefghijklmnop1234 and glpat-abcdefgh12345",
    "stripe sk_live_abcdefgh1234, aws AKIAABCDEFGHIJKLMNOP, mail dev@example.com",
    "DATABASE_URL=postgres://admin:dbpass@db.internal:5432/app",
    "-----BEGIN PRIVATE KEY-----",
    "MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC",
    "-----END PRIVATE KEY-----",
  ].join("\n");
  const out = maskSecrets(log);
  for (const leaked of [
    "s3cr3t-value",
    "ghp_abcdefghijklmnop1234",
    "glpat-abcdefgh12345",
    "sk_live_abcdefgh1234",
    "AKIAABCDEFGHIJKLMNOP",
    "dev@example.com",
    "dbpass",
    "MIIEvQIBADANBg",
  ]) {
    assert.ok(!out.includes(leaked), `${leaked} is still in: ${out}`);
  }
  assert.ok(out.includes("VERCEL_TOKEN=[HIDDEN]"), out);
  assert.ok(out.includes("[PRIVATE KEY]"), out);
});

test("firstErrorBlock and aiPrompt: from the first real error, masked, fenced", () => {
  assert.equal(isErrorLine("compiled ErrorBoundary.tsx"), false);
  assert.equal(isErrorLine("0 errors"), false);
  assert.equal(isErrorLine("Error: Cannot find module 'x'"), true);
  const log = ["install", "build", "Error: Cannot find module 'x' (token=abc12345)", "at y"].join("\n");
  const b = firstErrorBlock(log);
  assert.equal(b.found, true);
  assert.ok(b.text.startsWith("install"));
  assert.ok(!b.text.includes("abc12345"));
  const prompt = aiPrompt({ name: "web", platform: "vercel", repo: null, state: "ERROR" }, "a ``` b\nError: x");
  assert.ok(prompt.startsWith('The Vercel deploy of "web" failed. Status: ERROR.'), prompt);
  assert.ok(prompt.includes("````\n"), "the fence is longer than the backticks in the log");
});

// The fixture the CLI, the iPhone app and the MCP server are checked against
// (ios/Tests/fixtures/mask-in.txt): every secret in it carries the word SECRET, and none may
// survive. Labels like [WEBHOOK SECRET] and the name SECRET_KEY= do not count.
test("no secret of the shared fixture survives", () => {
  const input = readFileSync(join(__dirname, "../../../..", "ios", "Tests", "fixtures", "mask-in.txt"), "utf8");
  const left = maskSecrets(input)
    .split("\n")
    .filter((l) =>
      l
        .replace(/\[[A-Z ]+\]/g, "")
        .replace(/SECRET_KEY=/g, "")
        .includes("SECRET"),
    );
  assert.deepEqual(left, []);
});

test("costText: the sum of the next deploy, rounded, with a note for unpriced builds", () => {
  assert.equal(costText({ builds: 3, usd: 1.2 }), "≈ $1.20");
  assert.equal(costText({ builds: 1, usd: 0.333 }), "≈ $0.33");
  assert.equal(costText({ builds: 2, usd: 0.5, unpriced: 1 }), "≈ $0.50 + 1 unpriced");
  assert.equal(costText({ builds: 0, usd: 0 }), "");
  assert.equal(costText({ builds: 2, usd: null }), "");
  assert.equal(costText(null), "");
});

test("idleText: days idle, or never deployed", () => {
  assert.equal(idleText(142), "142 days idle");
  assert.equal(idleText(1), "1 day idle");
  assert.equal(idleText(null), "never deployed");
  assert.equal(idleText(undefined), "never deployed");
});

test("cliEnv: an allowlist, the editor's tokens and program-running variables stay out", () => {
  const e = cliEnv({
    PATH: "/x",
    HOME: "/h",
    NPM_TOKEN: "t",
    OPENAI_API_KEY: "k",
    GIT_ASKPASS: "/bin/evil",
    GIT_SSH_COMMAND: "x",
    VERCEL_TOKEN: "v",
    DEPLOYS_CONFIG: "/c",
    RENDER_API_KEY: "r",
    GH_TOKEN: "g",
  });
  assert.deepEqual(Object.keys(e).sort(), [
    "DEPLOYS_CONFIG",
    "GH_TOKEN",
    "HOME",
    "PATH",
    "RENDER_API_KEY",
    "VERCEL_TOKEN",
  ]);
});

test("usdText: two decimals, ? without a price", () => {
  assert.equal(usdText(1.2), "$1.20");
  assert.equal(usdText(0), "$0.00");
  assert.equal(usdText(null), "?");
  assert.equal(usdText(Number.NaN), "?");
});

test("planRowText: a price, or would not start", () => {
  assert.equal(planRowText({ name: "web", platform: "vercel", action: "would-deploy", usd: 0.8 }), "about $0.80");
  assert.equal(planRowText({ name: "web", platform: "vercel", action: "would-deploy", usd: null }), "about ?");
  assert.equal(planRowText({ name: "web", platform: "vercel", action: "would-skip", usd: null }), "would not start");
  assert.equal(planRowText({ name: "web", platform: "vercel", action: "held-by-rule" }), "would not start");
});

test("rollbackPreview: live is the newest production deploy that went live; running and failed ones are neither", () => {
  const r = rollbackPreview([
    { state: "BUILDING", commit: "dddd444" },
    { state: "READY", commit: "cccc333" },
    { state: "ERROR", commit: "bbbb222" },
    { state: "READY", commit: "aaaa111" },
  ]);
  assert.equal(r.current?.commit, "cccc333");
  assert.equal(r.target?.commit, "aaaa111");
});

test("rollbackPreview: previews are never live nor the target; an older deploy of the same commit is skipped", () => {
  const r = rollbackPreview([
    { state: "READY", commit: "pppp999", target: "preview" },
    { state: "READY", commit: "cccc333", target: "production" },
    { state: "READY", commit: "cccc333", target: "production" },
    { state: "READY", commit: "qqqq888", target: "preview" },
    { state: "READY", commit: "aaaa111", target: "production" },
  ]);
  assert.equal(r.current?.commit, "cccc333");
  assert.equal(r.target?.commit, "aaaa111");
  // Render's history has no target; a deploy replaced by a newer one ended "deactivated" and went live
  assert.equal(rollbackPreview([{ state: "live" }, { state: "deactivated", commit: "x" }]).target?.commit, "x");
});

test("rollbackPreview: previews of Netlify, Coolify and Cloudflare are never live; their live states count", () => {
  const hosts: [string, object][] = [
    ["ready", { trigger: "deploy-preview" }],
    ["ready", { trigger: "branch-deploy" }],
    ["finished", { env: "pr-12" }],
    ["ready", { env: "preview" }],
  ];
  for (const [state, preview] of hosts) {
    const r = rollbackPreview([
      { state, commit: "pr", ...preview },
      { state, commit: "a", env: "production" },
      { state, commit: "b" },
    ]);
    assert.equal(r.current?.commit, "a");
    assert.equal(r.target?.commit, "b");
  }
  for (const state of ["finished", "HEALTHY", "FINALIZED", "SUPERSEDED"])
    assert.equal(rollbackPreview([{ state }]).current?.state, state);
});

test("rollbackPreview: no earlier live deploy, or no history", () => {
  assert.equal(rollbackPreview([{ state: "READY" }]).target, null);
  assert.equal(rollbackPreview([{ state: "ERROR" }, { state: "ERROR" }]).current, null);
  assert.deepEqual(rollbackPreview([]), { current: null, target: null });
  assert.deepEqual(rollbackPreview(undefined), { current: null, target: null });
});

test("historyLine: 7 characters of the commit, the state, and the time", () => {
  assert.equal(
    historyLine({ commit: "aaaa1111bbbb", state: "READY", when: "yesterday" }),
    "aaaa111 · READY · yesterday",
  );
  assert.equal(historyLine({ state: "ERROR" }), "ERROR");
});

test("parseCaps reads providers --json; junk is null", () => {
  assert.equal(parseCaps('[{"id":"fly","deployMeans":"restart","caps":{}}]')?.get("fly")?.means, "restart");
  assert.equal(parseCaps('[{"id":"vercel","deployMeans":"build","caps":{}}]')?.get("vercel")?.means, undefined);
  const m = parseCaps('[{"id":"x","caps":{"rollback":true,"cancel":"yes"}},{"id":7},null]');
  assert.deepEqual(m?.get("x"), { preview: false, rollback: true, cancel: false, sha: false });
  assert.equal(m?.size, 1);
  for (const bad of ["", "{}", "[]", "nope"]) assert.equal(parseCaps(bad), null, bad);
});

test("rollback --dry-run is only for a CLI whose help names it", () => {
  assert.equal(helpHasRollbackDry("  deploys rollback <p> [<id>] [--dry-run]   production back"), true);
  assert.equal(helpHasRollbackDry("  deploys rollback <p> [<id>]   back\n  deploys deploy <p> [--dry-run]"), false);
  assert.equal(helpHasRollbackDry(""), false);
});

test("parseRollbackDry: only an answer that says nothing started", () => {
  const d = parseRollbackDry(
    '{"known":true,"started":false,"target":{"id":"dpl_1","sha":"abcdef1234","createdAt":0,"wasLive":true,"liveId":"dpl_2"}}',
  );
  assert.deepEqual(d, { known: true, id: "dpl_1", sha: "abcdef1234", createdAt: 0, wasLive: true, liveId: "dpl_2" });
  assert.match(rollbackDryLine(d!), /^abcdef1 · dpl_1 · /);
  assert.equal(parseRollbackDry('{"known":true,"target":{"id":"d"}}'), null);
  assert.equal(parseRollbackDry('{"known":true,"started":true,"target":{"id":"d"}}'), null);
  assert.equal(parseRollbackDry('{"known":false,"started":false,"target":null}')?.known, false);
  assert.equal(parseRollbackDry("not json"), null);
});

test("deploy preview: the question's lines, from an answer that started nothing", () => {
  const pv = parseDeployPreview(
    JSON.stringify({
      verdict: "blocked",
      startedNothing: true,
      risk: { level: "red", reasons: ["a migration: db/001.sql", 7] },
      freeze: { denied: true, reason: "release freeze" },
      rule: { name: "weekend", action: "hold" },
      budget: { monthlyUsd: 50, spentUsd: 61.5, over: true },
      checklist: ["smoke test the checkout"],
    }),
  );
  assert.deepEqual(deployPreviewLines(pv), [
    "The deploy window is closed (release freeze): the start will be refused.",
    'Rule "weekend" says hold.',
    "Over the monthly budget: $61.50 of $50.00 spent.",
    "Risk: high · a migration: db/001.sql",
    "Your checklist: smoke test the checkout",
  ]);
  assert.deepEqual(deployPreviewLines(null), []);
  assert.deepEqual(deployPreviewLines(parseDeployPreview('{"verdict":"ok","startedNothing":true}')), []);
  assert.equal(parseDeployPreview('{"verdict":"ok","startedNothing":false}'), null);
  assert.equal(parseDeployPreview("Error: Unknown command preview"), null);
});

test("commitsSum: a floor gets a plus", () => {
  assert.equal(commitsSum(1, false), "1 commit");
  assert.equal(commitsSum(12, true), "12+ commits");
  assert.equal(commitsSum(0, true), "0+ commits");
});

test("changesMarkdown: why, then the diff in a fence; a failed diff is named", () => {
  const md = changesMarkdown("app-web", {
    why: "yes: live aaaa111, branch bbbb222, 2 commits, 1 PRs waiting",
    diff: "bbbb222  Add `pricing` page  (dev-a)\n\n1 commits, 2 files, +4 -0\n",
    diffError: null,
  });
  assert.match(md, /^## app-web · waiting changes/);
  assert.match(md, /\*\*Counted as changed\?\*\* yes: live aaaa111/);
  assert.match(md, /```\nbbbb222 {2}Add `pricing` page/);
  assert.match(md, /\+4 -0\n```$/);
  const empty = changesMarkdown("site", { why: null, diff: "", diffError: null });
  assert.match(empty, /No commits between what is live and the branch\./);
  const failed = changesMarkdown("api", {
    why: "no: a build is running right now",
    diff: null,
    diffError: "api has no known repo",
  });
  assert.match(failed, /Could not read the commits\.\*\* api has no known repo/);
  // Markdown in the CLI's sentence is shown as text.
  assert.match(changesMarkdown("x", { why: "yes: *bold*", diff: null, diffError: null }), /yes: \\\*bold\\\*/);
});

test("parseDomains: expired first, then renew soon by days, unknown, valid; malformed rows left out", () => {
  const v = parseDomains({
    warnDays: 30,
    problems: 2,
    domains: [
      { platform: "vercel", name: "app-web", host: "app-web.vercel.app", kind: "platform", daysLeft: 80, state: "ok" },
      { platform: "vercel", name: "app-web", host: "shop.example.test", kind: "custom", daysLeft: 12, state: "warn" },
      { platform: "render", name: "api", host: "api.example.test", kind: "custom", daysLeft: null, state: "unknown" },
      { platform: "render", name: "api", host: "old.example.test", kind: "custom", daysLeft: -3, state: "expired" },
      { platform: "netlify", name: "docs", host: "docs.example.test", kind: "custom", daysLeft: 5 },
      { platform: "netlify", name: "docs", daysLeft: 5 },
      null,
    ],
  });
  assert.ok(v);
  assert.deepEqual(
    v.domains.map((d) => `${d.host}:${d.state}`),
    [
      "old.example.test:expired",
      "docs.example.test:warn",
      "shop.example.test:warn",
      "api.example.test:unknown",
      "app-web.vercel.app:ok",
    ],
  );
  assert.equal(v.domains.find((d) => d.host === "app-web.vercel.app")?.kind, "platform");
  assert.equal(parseDomains({ nope: 1 }), null);
  assert.equal(parseDomains(null), null);
  assert.equal(certDaysText(v.domains[0]), "expired 3 days ago");
  assert.equal(certDaysText(v.domains[1]), "5 days left");
  assert.equal(certDaysText(v.domains[3]), "could not be read");
  assert.equal(certDaysText({ ...v.domains[1], daysLeft: 1 }), "1 day left");
  assert.equal(certDaysText({ ...v.domains[1], daysLeft: 0 }), "expires today");
});

test("snoozeUntil: the time from the CLI's sentence, nothing when it says none", () => {
  assert.equal(
    snoozeUntil(
      "vercel:app-web is left out of changed and deploy-changed until 2026-12-13 09:00; back sooner: deploys snooze vercel:app-web --undo",
    ),
    "until 2026-12-13 09:00",
  );
  assert.equal(snoozeUntil("snoozed"), undefined);
});

test("a failed build is decided by the phase, else by the platform's word", () => {
  for (const state of ["CRASHED", "UNHEALTHY", "DEGRADED", "ABANDONED"]) {
    assert.equal(isFailed({ state, phase: "failed" }), true);
    assert.equal(isFailed({ state }), true);
    assert.equal(followStep({ building: false, state, phase: "failed" }, true, 2), "failed");
  }
  assert.equal(isFailed({ state: "error-handling-ready", phase: "ready" }), false);
  assert.equal(followStep({ building: false, state: "SUCCESS", phase: "ready" }, true, 2), "live");
  assert.equal(followStep({ building: false, state: "SKIPPED", phase: "canceled" }, true, 2), "canceled");
});

test("snoozed and ignored projects are named, by name or platform:name", () => {
  const hidden = parseHidden(["vercel:web"], [{ name: "api", until: 1765600000 }, { name: "bad" }]);
  assert.deepEqual(
    hidden.map((h) => h.key),
    ["vercel:web", "api"],
  );
  assert.equal(hiddenText(hiddenBy({ platform: "vercel", name: "web" }, hidden)!), "Ignored");
  assert.equal(hiddenBy({ platform: "render", name: "web" }, hidden), undefined);
  assert.match(
    hiddenText(hiddenBy({ platform: "render", name: "api" }, hidden)!),
    /^Snoozed until \d{4}-\d{2}-\d{2} \d{2}:\d{2}$/,
  );
  assert.deepEqual(parseHidden({ error: 1 }, null), []);
});

test("followStep, planDrift and compareURL", () => {
  assert.equal(followStep({ building: false, state: "READY" }, false, 1), "wait");
  assert.equal(followStep({ building: false, state: "READY" }, true, 2), "live");
  assert.equal(followStep({ building: false, state: "ERROR" }, true, 2), "failed");
  assert.equal(followStep(undefined, true, 2), "gone");
  const shown = [
    { platform: "vercel", name: "a" },
    { platform: "vercel", name: "b" },
  ];
  assert.deepEqual(
    planDrift(shown, [
      { platform: "vercel", name: "a", action: "started" },
      { platform: "render", name: "c", action: "started" },
    ]),
    {
      extra: ["c"],
      missing: ["b"],
    },
  );
  assert.equal(
    compareURL("x https://github.com/me/app/compare/abc...main\n"),
    "https://github.com/me/app/compare/abc...main",
  );
  assert.equal(compareURL("no link"), null);
  assert.deepEqual(localDayTime("unreadable"), ["unreadable", ""]);
});

test("isLiveRef: a commit, #42 or a bare number; nothing else", () => {
  assert.equal(isLiveRef(" abc1234 "), "abc1234");
  assert.equal(isLiveRef("#42"), "#42");
  assert.equal(isLiveRef("42"), "#42");
  for (const bad of ["", "main", "abc12", "#", "#x", "--all", "abc1234 --json", "g".repeat(7)])
    assert.equal(isLiveRef(bad), null, bad);
});

test("parseIsLive: live first, malformed rows out; isLiveSummary", () => {
  const a = parseIsLive({
    commit: "abc1234def",
    pr: "42",
    projects: [
      { project: "shop-api", platform: "render", state: "waiting", liveSince: null },
      { project: "shop-web", platform: "vercel", state: "live", liveSince: "2026-12-12 14:03 UTC" },
      { project: "odd", platform: "x", state: "weird" },
      { platform: "x" },
      null,
    ],
  })!;
  assert.deepEqual(
    a.projects.map((p) => `${p.project}:${p.state}`),
    ["shop-web:live", "shop-api:waiting", "odd:unknown"],
  );
  assert.equal(a.projects[0].liveSince, "2026-12-12 14:03 UTC");
  assert.equal(isLiveSummary(a, "#42"), "#42 is live on 1 of 3 projects");
  assert.equal(isLiveSummary({ ...a, projects: [a.projects[0]] }, "#42"), "#42 is live on every project (1)");
  assert.equal(
    isLiveSummary({ ...a, projects: [{ ...a.projects[0], state: "waiting" }] }, "#42"),
    "#42 is live on 0 of 1 project",
  );
  assert.equal(
    isLiveSummary(parseIsLive({ commit: null, pr: "7", merged: false, projects: [] })!, "#7"),
    "#7 is not merged: nothing of it can be live",
  );
  assert.equal(
    isLiveSummary(parseIsLive({ commit: "abc1234", projects: [] })!, "abc1234"),
    "No project's repo holds abc1234",
  );
  for (const bad of [null, [], {}, "x", { projects: "no" }]) assert.equal(parseIsLive(bad), null);
});

test("parseSiteCheck: what needs a look per check; a check that did not run; summary and Markdown", () => {
  const s = parseSiteCheck({
    dns: {
      domains: [
        { host: "shop.example", platform: "vercel", state: "elsewhere", pointsTo: ["netlify"] },
        { host: "docs.example", state: "ok" },
      ],
      problems: 1,
    },
    seo: {
      sites: [
        { name: "shop-web", state: "hidden", hidden: ["robots.txt disallows all"] },
        { name: "docs-web", state: "ok" },
      ],
      hidden: 1,
    },
    headers: {
      sites: [
        { name: "shop-web", grade: "F", state: "weak", missing: ["hsts", "frames"] },
        { name: "docs-web", grade: "A", state: "ok", missing: [] },
      ],
      weak: 1,
    },
    redirects: { domains: [{ host: "shop.example", state: "ok" }], problems: 0 },
    mixed: null,
    cookies: {
      sites: [
        {
          project: "shop-web",
          weak: 1,
          cookies: [
            { name: "sid", state: "weak" },
            { name: "theme", state: "ok" },
          ],
        },
      ],
      cookies: 2,
      weak: 1,
    },
    cache: { sites: [{ project: "docs-web", problems: 0 }], problems: 0 },
    compression: { sites: [{ project: "blog-web", problems: 2 }], problems: 2 },
    meta: { sites: [{ project: "shop-web", problems: ["no viewport"], notes: [] }], problems: 1 },
    tls: {
      sites: [
        { project: "vercel:shop-web", problems: ["accepts TLS 1.0 or 1.1, which browsers dropped in 2020"], notes: [] },
      ],
      problems: 1,
    },
    notfound: {
      sites: [{ project: "vercel:shop-web", problems: ["a missing page answers 200: a soft 404"], notes: [] }],
      problems: 1,
    },
    securitytxt: {
      sites: [{ project: "vercel:shop-web", problems: [], notes: ["no security.txt"] }],
      problems: 0,
      missing: 1,
    },
    images: { sites: [{ project: "vercel:shop-web", problems: 2, notes: 1 }], problems: 2, images: 7 },
    sitemap: {
      sites: [
        {
          project: "vercel:docs-web",
          problems: ["addresses on another host, e.g. https://staging.example/a"],
          notes: [],
        },
      ],
      problems: 1,
      without: 0,
    },
    a11y: {
      sites: [{ project: "vercel:shop-web", problems: ["2 links with no text", "zoom blocked"], notes: [] }],
      problems: 2,
    },
    problems: 11,
    failed: ["mixed-content"],
  })!;
  assert.deepEqual(
    s.checks.map((c) => `${c.id}:${c.ran}:${c.rows.length}`),
    [
      "dns:true:1",
      "seo:true:1",
      "headers:true:1",
      "redirects:true:0",
      "mixed:false:0",
      "cookies:true:1",
      "cache:true:0",
      "compression:true:1",
      "meta:true:1",
      "tls:true:1",
      "notfound:true:1",
      "securitytxt:true:0",
      "images:true:1",
      "sitemap:true:1",
      "a11y:true:1",
    ],
  );
  assert.equal(s.checks[0].rows[0].detail, "Points at netlify, not vercel");
  assert.equal(s.checks[0].summary, "1 of 2 domains not pointing at their host");
  assert.equal(s.checks[2].summary, "shop-web F, docs-web A (1 without HSTS and frame protection)");
  assert.equal(s.checks[3].summary, "1 domain, each leads to one https address");
  assert.equal(s.checks[4].summary, "Could not run (deploys mixed-content)");
  assert.equal(s.checks[5].rows[0].detail, "Weak: sid");
  assert.equal(s.checks[6].summary, "A deploy reaches browsers at once");
  assert.equal(s.checks[7].rows[0].detail, "2 files sent uncompressed");
  assert.equal(s.checks[8].rows[0].detail, "no viewport");
  assert.equal(s.checks[9].summary, "1 site accepting TLS 1.0 or 1.1");
  assert.equal(s.checks[10].summary, "1 site not answering 404");
  assert.equal(s.checks[11].summary, "Valid where there is one; 1 site without");
  assert.equal(s.checks[12].rows[0].detail, "2 image problems");
  assert.equal(s.checks[13].summary, "1 thing to fix");
  assert.equal(s.checks[14].rows[0].detail, "2 links with no text; zoom blocked");
  assert.equal(siteCheckSummary(s), "Site checks: 11 things to look at (1 could not run)");
  assert.match(siteCheckMarkdown(s), /^## Site checks: 11 things/);
  assert.match(siteCheckMarkdown(s), /\n {2}- shop\.example: Points at netlify, not vercel/);
  const old = parseSiteCheck({
    dns: { domains: [], problems: 0 },
    seo: { sites: [], hidden: 0 },
    headers: null,
    redirects: null,
    problems: 0,
  })!;
  assert.deepEqual(
    old.checks.map((c) => c.id),
    ["dns", "seo", "headers", "redirects"],
  );
  assert.equal(siteCheckSummary({ checks: [], problems: 0 }), "Site checks: nothing to look at");
  const newer = parseSiteCheck({
    dns: { domains: [] },
    seo: { sites: [] },
    fonts: { problems: 2 },
    other: null,
    problems: 2,
  })!;
  assert.deepEqual(
    newer.checks.map((c) => `${c.id}:${c.ran}:${c.summary}`),
    [
      "dns:true:0 domains, all point at their host",
      "seo:true:0 sites, all indexable",
      "fonts:true:2 problems: deploys site-check",
      "other:false:Could not run (deploys site-check)",
    ],
  );
  for (const bad of [null, [], {}, "x", { dns: {} }]) assert.equal(parseSiteCheck(bad), null);
});

test("parseWhy, whyMarkdown and whyCommands: what holds first, with what clears it", () => {
  const w = parseWhy({
    project: "vercel:shop-web",
    offline: false,
    checks: [
      { check: "observer", holds: false, says: "this Mac may deploy", clear: null },
      { check: "snooze", holds: true, says: "snoozed until Tue 18:00", clear: "deploys snooze shop-web --undo" },
      { check: "window", holds: true, says: "the deploy window is closed: Friday", clear: "deploys window next" },
      { check: "odd", holds: false },
    ],
  })!;
  assert.equal(w.checks.length, 3);
  const md = whyMarkdown("shop-web", w);
  assert.match(md, /^## shop-web · 2 things hold it back\n/);
  assert.match(md, /\n- ✗ snoozed until Tue 18:00\n {2}- `deploys snooze shop-web --undo`\n/);
  assert.match(md, /\n- ✓ this Mac may deploy$/);
  assert.equal(whyCommands(w), "deploys snooze shop-web --undo\ndeploys window next");
  const none = parseWhy({ project: "x", offline: true, checks: [{ check: "observer", holds: false, says: "ok" }] })!;
  assert.match(whyMarkdown("x", none), /nothing holds it back[\s\S]*Nothing on this Mac holds it back\.$/);
  assert.equal(whyCommands(none), "");
  for (const bad of [null, [], {}, "x"]) assert.equal(parseWhy(bad), null);
});

test("AI tools: a deploy needs the listed project at the listed commit", () => {
  const p = {
    name: "web",
    platform: "vercel",
    projectRef: "vercel:web",
    pendingCommits: 2,
    headSha: "a".repeat(40),
    headMsg: "Fix key",
  } as ChangedProject;
  const row = toolRow(p, (s) => s.replace("key", "[HIDDEN]"));
  assert.equal(row.project, "vercel:web");
  assert.equal(row.commitMessage, "Fix [HIDDEN]");
  assert.ok("project" in pickWaiting([p], row.project, row.commit as string));
  for (const [project, commit] of [
    ["web", p.headSha as string], // the plain name of a project that is on two platforms
    ["vercel:web", "b".repeat(40)], // the branch moved
    ["vercel:web", ""],
    ["vercel:web", "a".repeat(7)], // a short id is not what get-waiting said
  ])
    assert.ok("problem" in pickWaiting([p], project, commit), `${project} ${commit}`);
  assert.ok("problem" in pickWaiting([], "vercel:web", p.headSha as string));
});

test("a deploy is asked about and pinned to the fresh commit, not the cached one", () => {
  const cached = { name: "app-web", platform: "vercel", headSha: "a".repeat(40) };
  const row = { ...cached, projectRef: "app-web", headSha: "b".repeat(40), changed: true };
  const read = freshTarget([row], cached);
  assert.ok("row" in read);
  assert.equal(read.row.headSha, "b".repeat(40));
});

test("a fresh read that says too little starts nothing", () => {
  const cached = { name: "app-web", platform: "vercel", headSha: "a".repeat(40) };
  const row = { ...cached, projectRef: "app-web" };
  for (const rows of [
    [],
    [{ ...row, fetchError: "HTTP 500" }],
    [{ ...row, headError: "rate limit" }],
    [{ ...row, headSha: null }],
  ])
    assert.ok("problem" in freshTarget(rows, cached));
  // A host without a repository has no commit to lose.
  assert.ok("row" in freshTarget([{ ...row, headSha: null }], { name: "app-web", platform: "hook" }));
});

test("get-why and get-rollback-preview: one project only, the platform's target before the history's guess", () => {
  const twins = [
    project({ projectRef: "vercel:web" }),
    project({ platform: "render", projectRef: "render:web" }),
    project({ name: "api", projectRef: "api" }),
  ];
  assert.ok("problem" in pickProject(twins, "web"));
  assert.ok("problem" in pickProject(twins, "gone"));
  assert.ok("project" in pickProject(twins, "vercel:api"));
  const hit = pickProject(twins, "render:web");
  assert.equal("project" in hit && hit.project.platform, "render");

  const list = [
    { state: "READY", commit: "b".repeat(40) },
    { state: "READY", commit: "a".repeat(40) },
  ];
  const guess = rollbackAnswer(list, null);
  assert.match(guess.wouldGoBackTo!, /^aaaaaaa/);
  assert.equal(guess.source, "a guess from the history");
  const named = rollbackAnswer(list, {
    known: true,
    id: "dpl_1",
    sha: "c".repeat(40),
    createdAt: null,
    wasLive: false,
    liveId: null,
  });
  assert.equal(named.wouldGoBackTo, "ccccccc · dpl_1");
  assert.equal(named.neverLive, true);
  assert.equal(rollbackAnswer([], null).wouldGoBackTo, null);
});
