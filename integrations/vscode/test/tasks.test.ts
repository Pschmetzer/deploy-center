import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { taskArgs, taskLabel } from "../src/tasks";

test("taskArgs: read-only commands only; logs needs a project; odd projects are refused", () => {
  assert.deepEqual(taskArgs({ command: "changed" }), ["changed"]);
  assert.deepEqual(taskArgs({ command: "status", project: "vercel:web" }), ["status", "vercel:web"]);
  assert.deepEqual(taskArgs({ command: "logs", project: "vercel:web" }), ["logs", "vercel:web"]);
  // Railway and Northflank names can be project/service.
  assert.deepEqual(taskArgs({ command: "logs", project: "railway:shop/web" }), ["logs", "railway:shop/web"]);
  assert.equal(taskArgs({ command: "logs", project: "shop/../web" }), null);
  assert.equal(taskArgs({ command: "logs" }), null);
  assert.equal(taskArgs({ command: "deploy", project: "vercel:web" }), null);
  assert.equal(taskArgs({ command: "rollback" }), null);
  assert.equal(taskArgs({ command: "status", project: "web; rm -rf ~" }), null);
  assert.equal(taskArgs({ command: "status", project: "--yes" }), null);
  assert.equal(taskLabel({ command: "logs", project: "vercel:web" }), "logs vercel:web");
});

test("the problem matcher finds file, line, column, severity and message in build logs", () => {
  const pkg = JSON.parse(readFileSync("package.json", "utf8"));
  const m = pkg.contributes.problemMatchers.find((x: { name: string }) => x.name === "deploys-build");
  const re = new RegExp(m.pattern.regexp);
  const a = re.exec("12:01:03.456 src/app.ts:42:7 - error TS2322: Type 'string' is not assignable.");
  assert.ok(a);
  assert.deepEqual([a[1], a[2], a[3], a[4], a[5]], ["src/app.ts", "42", "7", "error", "Type 'string' is not assignable."]);
  const b = re.exec("./components/Nav.tsx:3:10: warning: unused import");
  assert.ok(b);
  assert.deepEqual([b[1].replace(/^\.\//, ""), b[2], b[3], b[4]], ["components/Nav.tsx", "3", "10", "warning"]);
  assert.equal(re.exec("Build completed in 12s"), null);
  for (const path of ["./app/[slug]/page.tsx", "./app/(marketing)/page.tsx", "src/routes/$id.tsx"]) {
    assert.equal(re.exec(`${path}:12:7 - error: nope`)?.[1], path);
  }
  assert.equal(re.exec("    at render (src/a.ts:1:2) broke")?.[1], "src/a.ts");
  // Next.js names the place on one line and says what is wrong on the next.
  const two = pkg.contributes.problemMatchers.find((x: { name: string }) => x.name === "deploys-build-lines").pattern;
  assert.equal(re.exec("./app/[slug]/page.tsx:12:7"), null);
  assert.equal(new RegExp(two[0].regexp).exec("./app/[slug]/page.tsx:12:7")?.[1], "./app/[slug]/page.tsx");
  assert.deepEqual(new RegExp(two[1].regexp).exec("Type error: Property 'x' does not exist.")?.slice(1), ["error", "Property 'x' does not exist."]);
  // Every command a task may run is in the schema of tasks.json.
  assert.deepEqual(pkg.contributes.taskDefinitions[0].properties.command.enum, ["changed", "status", "logs", "site-check", "doctor"]);
});
