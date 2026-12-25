import assert from "node:assert/strict";
import { test } from "node:test";

import type { Result, Run } from "../src/cli.ts";
import { ARM_MS, DeployKey, failedTitle, setLanguage, target, waitingTitle } from "../src/model.ts";

const SHA = "c".repeat(40);
const waiting = JSON.stringify([{ name: "app-web", platform: "vercel", pendingCommits: 4, headSha: SHA }]);
function fake(answers: Record<string, Result | (() => Result)> = {}) {
  const calls: string[] = [];
  const all: Record<string, Result | (() => Result)> = {
    "changed --json --one app-web": { code: 0, stdout: waiting },
    "providers --json": { code: 0, stdout: '[{"id":"vercel","caps":{"sha":true}},{"id":"render","caps":{}}]' },
    [`vercel deploy-json app-web --sha ${SHA}`]: { code: 0, stdout: "{}" },
    ...answers,
  };
  const run: Run = async (args) => {
    calls.push(args.join(" "));
    const a = all[args.join(" ")] ?? { code: 1, stdout: "" };
    return typeof a === "function" ? a() : a;
  };
  return { run, calls };
}
const clock = () => {
  let t = 1000;
  return { now: () => t, add: (ms: number) => (t += ms) };
};

test("only a project setting is a target", () => {
  assert.deepEqual(target("vercel:app-web"), { platform: "vercel", name: "app-web" });
  for (const bad of ["app-web", "vercel:-x", "vercel:a b", "vercel:..", "vercel:a;rm", "", undefined, 5]) assert.equal(target(bad), null, String(bad));
});

test("one press reads and starts nothing; the second starts the commit that was seen", async () => {
  const { run, calls } = fake();
  const c = clock();
  const key = new DeployKey(run, c.now);
  assert.equal(await key.press("vercel:app-web"), "Again to\ndeploy 4");
  assert.deepEqual(calls, ["changed --json --one app-web"]);
  c.add(100);
  assert.equal(await key.press("vercel:app-web"), null, "a bounce is not a second press");
  c.add(1000);
  assert.equal(await key.press("vercel:app-web"), "Started");
  assert.equal(calls.at(-1), `vercel deploy-json app-web --sha ${SHA}`);
  assert.equal(key.isArmed, false);
});

test("a second press after the time is up asks again", async () => {
  const { run, calls } = fake();
  const c = clock();
  const key = new DeployKey(run, c.now);
  await key.press("vercel:app-web");
  c.add(ARM_MS + 1);
  assert.equal(await key.press("vercel:app-web"), "Again to\ndeploy 4");
  assert.ok(!calls.some((x) => x.includes("deploy-json")));
});

test("nothing waiting, an unreadable list and a bad setting arm nothing", async () => {
  for (const [answer, title] of [[{ code: 0, stdout: "[]" }, "Nothing\nwaiting"], [{ code: 1, stdout: "[]" }, "Cannot\nread"], [{ code: 127, stdout: "" }, "Cannot\nread"]] as const) {
    const key = new DeployKey(fake({ "changed --json --one app-web": answer }).run);
    assert.equal(await key.press("vercel:app-web"), title);
    assert.equal(key.isArmed, false);
  }
  const f = fake();
  assert.equal(await new DeployKey(f.run).press("app-web"), "Set the\nproject");
  assert.deepEqual(f.calls, []);
});

test("a start that fails or gives no answer says so, and no second start follows by itself", async () => {
  for (const [code, title] of [[1, "Not\nstarted"], [null, "Unknown:\ncheck app"]] as const) {
    const c = clock();
    const key = new DeployKey(fake({ [`vercel deploy-json app-web --sha ${SHA}`]: { code, stdout: "" } }).run, c.now);
    await key.press("vercel:app-web");
    c.add(1000);
    assert.equal(await key.press("vercel:app-web"), title);
    assert.equal(key.isArmed, false);
  }
});

test("counts, and a partial or missing list is marked", async () => {
  assert.equal(await waitingTitle(fake({ "changed --json": { code: 0, stdout: waiting } }).run), "Waiting\n(1)");
  assert.equal(await waitingTitle(fake({ "changed --json": { code: 1, stdout: "[]" } }).run), "Waiting\n(0?)");
  assert.equal(await waitingTitle(fake().run), "Waiting\n?");
  assert.equal(await failedTitle(fake({ "failing --json": { code: 1, stdout: '{"failing":2}' } }).run), "Failed\n(2)");
  assert.equal(await failedTitle(fake().run), "Failed\n?");
});

test("German titles", async () => {
  setLanguage("de");
  assert.equal(await failedTitle(fake({ "failing --json": { code: 0, stdout: '{"failing":0}' } }).run), "Fehler\n(0)");
  assert.equal(await new DeployKey(fake().run).press("vercel:app-web"), "Nochmal:\nDeploy 4");
  setLanguage("en");
});
