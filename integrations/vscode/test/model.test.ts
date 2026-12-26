import assert from "node:assert/strict";
import { test } from "node:test";
import { backendsFirst, safeExternalUrl, age, costLine, describe, mergeProjects, parseArray, platformLabel, statusText, summarize, followStep, watchStep } from "../src/model";

test("parseArray keeps an array, refuses anything else", () => {
  assert.deepEqual(parseArray('[{"a":1}]'), [{ a: 1 }]);
  assert.equal(parseArray(""), null);
  assert.equal(parseArray("Error: no"), null);
  assert.equal(parseArray('{"a":1}'), null);
  assert.deepEqual(parseArray("[1, null, {\"b\":2}]\n"), [{ b: 2 }]);
});

test("mergeProjects: waiting only from changed, state from status", () => {
  const p = mergeProjects(
    [{ name: "a", platform: "vercel", repo: "me/a", pendingCommits: 3, pendingPRs: 1 }],
    [
      { name: "a", platform: "vercel", repo: "me/a", building: false, state: "READY", changed: true },
      { name: "b", platform: "render", building: false, state: "build_failed", changed: true },
      { name: "c", platform: "vercel", building: true, state: "BUILDING" },
      { name: "", platform: "vercel" }, { name: "x", platform: "No Provider" },
    ]);
  assert.deepEqual(p.map((x) => x.name), ["b", "c", "a"]);
  const [b, c, a] = p;
  assert.equal(b.failed, true); assert.equal(b.waiting, false, "status' changed is not trusted (ignored projects)");
  assert.equal(c.building, true); assert.equal(c.failed, false);
  assert.equal(a.waiting, true); assert.equal(a.pendingCommits, 3); assert.equal(a.repo, "me/a");
});

test("mergeProjects: a building project is not failed, and changed alone works", () => {
  const p = mergeProjects([{ name: "a", platform: "render", latestState: "build_failed" }], null);
  assert.equal(p[0].failed, true);
  assert.equal(mergeProjects(null, [{ name: "a", platform: "vercel", building: true, state: "ERROR" }])[0].failed, false);
  assert.deepEqual(mergeProjects(null, null), []);
});

test("summary and status bar text", () => {
  const p = mergeProjects(
    [{ name: "a", platform: "vercel", pendingCommits: 3 }, { name: "b", platform: "vercel", pendingCommits: null }, { name: "c", platform: "vercel", pendingCommits: 1 }],
    null);
  const s = summarize(p);
  assert.deepEqual(s, { waiting: 3, commits: 4, commitsPartial: true, building: 0, failed: 0 });
  assert.equal(statusText(s), "⏳ 3 waiting");
  assert.equal(statusText({ waiting: 0, commits: 0, commitsPartial: false, building: 0, failed: 0 }), "$(check) up to date");
  assert.equal(statusText({ waiting: 1, commits: 1, commitsPartial: false, building: 2, failed: 1 }), "$(error) 1 failed  $(sync~spin) 2 building  ⏳ 1 commit waiting");
  assert.equal(statusText({ waiting: 2, commits: 7, commitsPartial: false, building: 0, failed: 0 }), "⏳ 7 commits waiting");
  // A commit count that is not known for every project would understate: the project count shows.
  assert.equal(statusText({ waiting: 2, commits: 7, commitsPartial: true, building: 0, failed: 0 }), "⏳ 2 waiting");
});

test("describe", () => {
  const [a] = mergeProjects([{ name: "a", platform: "vercel", pendingCommits: 1, pendingPRs: 2, oldestPendingAt: 1000 }], null);
  assert.equal(describe(a, 1000 + 3 * 86400), "1 commit, 2 PRs waiting (3 d) · Vercel");
  const [b] = mergeProjects(null, [{ name: "b", platform: "render", state: "build_failed" }]);
  assert.equal(describe(b), "failed (build_failed) · Render");
  const [c] = mergeProjects(null, [{ name: "c", platform: "render", state: "live" }]);
  assert.equal(describe(c), "up to date · Render");
});

test("phase decides building and failed when the CLI has it", () => {
  const p = mergeProjects(
    [{ name: "w", platform: "netlify", phase: "failed", latestState: "error" }],
    [
      { name: "a", platform: "vercel", phase: "failed", state: "ERROR" },
      { name: "b", platform: "render", phase: "queued", building: true, state: "created" },
      // The platform's word says failed, the phase says canceled: canceled is not a failure.
      { name: "c", platform: "vercel", phase: "canceled", state: "CANCELED_ERROR" },
      { name: "d", platform: "amplify", phase: "ready", state: "SUCCEED" },
    ]);
  const by = Object.fromEntries(p.map((x) => [x.name, x]));
  assert.equal(by.a.failed, true);
  assert.equal(by.b.building, true); assert.equal(by.b.failed, false);
  assert.equal(by.c.failed, false);
  assert.equal(by.d.failed, false); assert.equal(by.d.platform, "amplify");
  assert.equal(by.w.failed, true); assert.equal(by.w.waiting, true);
});

test("every provider is a project, not only Vercel and Render", () => {
  const p = mergeProjects(null, [
    { name: "a", platform: "cloudflare" }, { name: "b", platform: "hook" }, { name: "c", platform: "Not A Provider!" }, { name: "d", platform: 3 },
  ]);
  assert.deepEqual(p.map((x) => x.platform), ["cloudflare", "hook"]);
  assert.equal(platformLabel("amplify"), "AWS Amplify");
  assert.equal(platformLabel("fly"), "Fly");
});

test("a name on two platforms is passed as platform:name, others as they are", () => {
  const p = mergeProjects([{ name: "web", platform: "vercel" }], [
    { name: "web", platform: "vercel" }, { name: "web", platform: "render" }, { name: "api", platform: "render" },
  ]);
  assert.deepEqual(p.map((x) => x.ref).sort(), ["api", "render:web", "vercel:web"]);
});

test("followStep: wait for the build, then live or failed", () => {
  assert.equal(followStep(undefined, false, 1), "gone");
  assert.equal(followStep({ building: true, failed: false }, false, 1), "wait");
  assert.equal(followStep({ building: false, failed: false }, false, 1), "wait");
  assert.equal(followStep({ building: false, failed: false }, true, 2), "live");
  assert.equal(followStep({ building: false, failed: true }, true, 2), "failed");
  assert.equal(followStep({ building: false, failed: false }, false, 4), "wait");
  // The build never showed: the newest state is the deploy before, not this one.
  assert.equal(followStep({ building: false, failed: false }, false, 8), "gone");
});

test("followStep: a canceled build is not live", () => {
  assert.equal(followStep({ building: false, failed: false, canceled: true }, true, 2), "canceled");
  assert.equal(followStep({ building: false, failed: false, canceled: true }, false, 8), "gone");
  assert.equal(followStep({ building: false, failed: false, canceled: true }, false, 2), "wait");
  assert.equal(followStep({ building: false, failed: true, canceled: false }, true, 2), "failed");
});

test("a canceled phase is read, and a project with only canceled builds is not failed", () => {
  const [p] = mergeProjects(null, [{ name: "a", platform: "vercel", phase: "canceled", state: "CANCELED" }]);
  assert.equal(p.canceled, true);
  assert.equal(p.failed, false);
  assert.equal(p.building, false);
  const [q] = mergeProjects(null, [{ name: "b", platform: "vercel", state: "CANCELED" }]);
  assert.equal(q.canceled, true);
  assert.equal(statusText(summarize([p, q])), "$(check) up to date");
});

test("age rounds down: 23.6 h is 23 h, 36 h is 1 d", () => {
  assert.equal(age(23.6 * 3600), "23 h");
  assert.equal(age(36 * 3600), "1 d");
  assert.equal(age(30), "1 min");
});

test("headSha of a waiting project is kept, a bad one is dropped", () => {
  const [a, b] = mergeProjects([{ name: "a", platform: "vercel", headSha: "abc1234def" }, { name: "b", platform: "vercel", headSha: "x; rm" }], null);
  assert.equal(a.headSha, "abc1234def");
  assert.equal(b.headSha, undefined);
});

test("costLine: the estimate for the tooltip, empty without one", () => {
  assert.equal(costLine({ builds: 3, usd: 1.2 }), "Next deploy: ≈ $1.20 (estimate)");
  assert.equal(costLine({ builds: 2, usd: 0.5, unpriced: 1 }), "Next deploy: ≈ $0.50 + 1 without a price (estimate)");
  assert.equal(costLine({ builds: 0, usd: 0 }), "");
  assert.equal(costLine({ builds: 1, usd: null }), "");
  assert.equal(costLine(null), "");
});

test("safeExternalUrl: https and local http only", () => {
  assert.equal(safeExternalUrl("https://example.test/a?b=1"), "https://example.test/a?b=1");
  assert.equal(safeExternalUrl("http://localhost:3000/x"), "http://localhost:3000/x");
  assert.equal(safeExternalUrl("http://127.0.0.1/"), "http://127.0.0.1/");
  for (const bad of ["javascript:alert(1)", "file:///etc/passwd", "vscode://x/y", "http://example.test/", "https://", "https://a.test/ b", "https://a.test/\"x", "ftp://a.test", "", null, undefined, 5, "https://a.test/\u0000"]) {
    assert.equal(safeExternalUrl(bad), null, String(bad));
  }
  assert.equal(safeExternalUrl("https://a.test/" + "x".repeat(3000)), null);
});

test("backendsFirst: a Vercel project waits for the other hosts of its repo, the rest keeps its order", () => {
  const p = (platform: string, name: string, repo: string | null) => ({ platform, name, repo });
  const list = [p("vercel", "web", "me/app"), p("vercel", "blog", "me/blog"), p("render", "api", "me/app"), p("vercel", "loose", null), p("netlify", "docs", "me/docs")];
  assert.deepEqual(backendsFirst(list).map((x) => x.name), ["blog", "api", "loose", "docs", "web"]);
  assert.equal(list[0].name, "web");
  // One repo in two spellings is one repo; the same path on another host is not.
  assert.deepEqual(backendsFirst([p("vercel", "web", "Me/App"), p("render", "api", "me/app")]).map((x) => x.name), ["api", "web"]);
  assert.deepEqual(backendsFirst([p("vercel", "web", "me/app"), p("render", "api", "gitlab.com/me/app")]).map((x) => x.name), ["web", "api"]);
});

test("watchStep: what `deploys watch --json` says about the started deploy", () => {
  assert.equal(watchStep('{"phase":"ready","state":"READY"}'), "live");
  assert.equal(watchStep('{"phase":"ready","state":"READY, not live"}'), "unknown");
  assert.equal(watchStep('{"phase":"failed"}'), "failed");
  assert.equal(watchStep('{"phase":"canceled"}'), "canceled");
  assert.equal(watchStep('{"phase":"timeout"}'), "building");
  for (const x of ['{"phase":"unreachable"}', "", "Error: nope", "null"]) assert.equal(watchStep(x), "unknown", x);
});
