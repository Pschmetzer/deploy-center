// Tests for integrations/mcp/server.mjs, run from integrations/tests/run.sh.
// A plain JSON-RPC client over stdio talks to the server; the server runs the stand-in
// `deploys` from run.sh (DEPLOYS_BIN), which logs each call to $FAKE_MCP_CALLS. No network.
import { execFileSync, spawn } from "node:child_process";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
// MCP_SERVER: another build of the same server (the bundle the Mac app ships).
const server = process.env.MCP_SERVER || join(here, "..", "mcp", "server.mjs");
const fixture = (f) => JSON.parse(readFileSync(join(here, "..", "..", "tests", "fixtures", "savings", f), "utf8"));
const calls = process.env.FAKE_MCP_CALLS;
let fails = 0;
const ok = (name) => console.log(`ok   mcp: ${name}`);
const fail = (name, why) => { console.log(`FAIL mcp: ${name}: ${why}`); fails++; };
const check = (name, cond, why = "") => (cond ? ok(name) : fail(name, why));
// The data inside <untrusted-data>…</untrusted-data>, as notes, explain and logs frame it.
const inner = (t) => { const m = /<untrusted-data[^>]*>\n([\s\S]*)\n<\/untrusted-data>/.exec(t); return m ? m[1] : null; };
const callLog = () => { try { return readFileSync(calls, "utf8"); } catch { return ""; } };

// One server process; requests in, answers matched by id. `elicit` answers the server's own
// questions (elicitation/create) with a result; without it the client has no elicitation.
function start(env = {}, { elicit = null } = {}) {
  // The hourly cap is kept in a file; tests turn it off unless they test it.
  const child = spawn(process.execPath, [server], { env: { ...process.env, DEPLOYS_MCP_MAX_PER_HOUR: "0", DEPLOYS_MCP_TEST: "1", DEPLOYS_MCP_ALLOW_REPOS: "*", ...env }, stdio: ["pipe", "pipe", "pipe"] });
  let buf = "", next = 1;
  const asked = [];
  const waiting = new Map();
  let err = "";
  child.stderr.on("data", (d) => { err += d; });
  child.stdout.on("data", (d) => {
    buf += d;
    let i;
    while ((i = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, i); buf = buf.slice(i + 1);
      if (!line.trim()) continue;
      const msg = JSON.parse(line);
      if (msg.method === "elicitation/create") {
        s.asked.push(msg.params);
        // An answer may be a promise: a human who takes a moment.
        Promise.resolve(elicit ? elicit(msg.params) : { action: "decline" }).then((result) =>
          child.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: msg.id, result }) + "\n"));
        continue;
      }
      if (msg.method) { if (msg.method.startsWith("notifications/")) s.notes.push(msg); continue; } // other requests or notifications
      waiting.get(msg.id)?.(msg); waiting.delete(msg.id);
    }
  });
  const request = (method, params = {}) => new Promise((resolve, reject) => {
    const id = next++;
    const t = setTimeout(() => reject(new Error(`no answer to ${method}`)), 15000);
    waiting.set(id, (m) => { clearTimeout(t); resolve(m); });
    child.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  });
  const s = {
    request,
    asked: [],
    notes: [],
    async init() {
      const capabilities = elicit ? { elicitation: {} } : {};
      const r = await request("initialize", { protocolVersion: "2025-06-18", capabilities, clientInfo: { name: "test", version: "0" } });
      child.stdin.write(JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" }) + "\n");
      return r.result;
    },
    async names() { return (await request("tools/list")).result.tools.map((t) => t.name).sort(); },
    async call(name, args = {}) {
      const r = (await request("tools/call", { name, arguments: args })).result;
      return { error: r.isError === true, text: r.content.filter((c) => !c.text.startsWith("[In the JSON above")).map((c) => c.text).join("\n"), note: r.content.map((c) => c.text).find((t) => t.startsWith("[In the JSON above")), structured: r.structuredContent };
    },
    stop() { child.kill(); },
    stderr() { return err; },
    raw(msg) { child.stdin.write(JSON.stringify(msg) + "\n"); },
    nextId() { return next; },
    end() { child.stdin.end(); return new Promise((res) => child.on("exit", res)); },
    tools: async () => (await request("tools/list")).result.tools,
  };
  return s;
}

const READ = ["deploys_access_check", "deploys_actions_audit", "deploys_actions_secrets", "deploys_agenda", "deploys_agent_runs", "deploys_agents", "deploys_allowed", "deploys_approval_status", "deploys_audit_list", "deploys_best_account", "deploys_bot_prs", "deploys_branch_protection", "deploys_cache_check", "deploys_certs", "deploys_changed", "deploys_changelog", "deploys_checklist", "deploys_checklist_kind", "deploys_ci", "deploys_ci_health", "deploys_ci_minutes", "deploys_claude_report", "deploys_claude_usage", "deploys_codex_fix_status", "deploys_codex_last", "deploys_codex_open", "deploys_comments", "deploys_compare", "deploys_compress_check", "deploys_control_history", "deploys_control_list", "deploys_control_log", "deploys_control_loops", "deploys_cookie_check", "deploys_cost", "deploys_cost_per_pr", "deploys_costs", "deploys_creds", "deploys_crons", "deploys_deps_drift", "deploys_deputies", "deploys_desktop_sessions", "deploys_desktop_today", "deploys_diff", "deploys_digest", "deploys_disk", "deploys_dispatch", "deploys_dns_check", "deploys_doctor", "deploys_domains", "deploys_domains_expiry", "deploys_dora", "deploys_env_age", "deploys_env_check", "deploys_env_diff", "deploys_error_kind", "deploys_eta", "deploys_evening", "deploys_explain", "deploys_failing", "deploys_flaky", "deploys_follow", "deploys_forecast", "deploys_freeze", "deploys_guard_status", "deploys_handover", "deploys_headers_check", "deploys_health", "deploys_health_paths", "deploys_history", "deploys_idle", "deploys_image_check", "deploys_insight", "deploys_is_live", "deploys_jobs", "deploys_journal_check", "deploys_journal_report", "deploys_journal_search", "deploys_journal_verify", "deploys_ledger", "deploys_limits", "deploys_link_check", "deploys_list", "deploys_local_sessions", "deploys_locks", "deploys_login_page", "deploys_logins", "deploys_logs", "deploys_long_sessions", "deploys_maintenance_status", "deploys_merges", "deploys_meta_check", "deploys_mixed_content", "deploys_model_check", "deploys_morning", "deploys_notes", "deploys_notfound_check", "deploys_now", "deploys_oncall", "deploys_outages", "deploys_owners", "deploys_page_weight", "deploys_perf", "deploys_plan", "deploys_pr_lead", "deploys_pr_size", "deploys_preview", "deploys_preview_links", "deploys_provider_status", "deploys_providers", "deploys_prs", "deploys_prs_usage", "deploys_recovery", "deploys_recurring", "deploys_redirect_check", "deploys_repeat_failures", "deploys_repo_check", "deploys_repo_hygiene", "deploys_repo_match", "deploys_report", "deploys_repos", "deploys_retention", "deploys_review_queue", "deploys_risk", "deploys_rollback_preview", "deploys_rollback_prs", "deploys_rules_check", "deploys_runtimes", "deploys_scan_alerts", "deploys_schedule", "deploys_secrets", "deploys_security_txt", "deploys_sentry_list", "deploys_seo_check", "deploys_sessions", "deploys_share", "deploys_shipped", "deploys_simulate", "deploys_since", "deploys_since_incident", "deploys_site_check", "deploys_sitemap_check", "deploys_siteshot", "deploys_speed_status", "deploys_spikes", "deploys_stale_branches", "deploys_stale_previews", "deploys_start_day", "deploys_state", "deploys_status", "deploys_streak", "deploys_stuck_checks", "deploys_sys_watch", "deploys_team_budgets", "deploys_timeline", "deploys_tips", "deploys_tls_check", "deploys_traffic", "deploys_unreleased", "deploys_vercel_budget", "deploys_verify", "deploys_video_check","deploys_video_list", "deploys_video_show", "deploys_vitals", "deploys_vulns", "deploys_wait", "deploys_waiting", "deploys_waiting_sessions", "deploys_weeks", "deploys_whatsnew", "deploys_when", "deploys_why", "deploys_why_expensive", "deploys_why_not_live", "deploys_window", "deploys_window_test", "deploys_worklog", "deploys_wrapped", "deploys_zones"];

// --- read-only by default ---
let s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "" });
const info = await s.init();
{
  // Every tool that frames its answer as untrusted data is named in the instructions (listed from the code).
  const need = ["deploys_provider_status", "deploys_repeat_failures", "deploys_since_incident", "deploys_waiting", "deploys_preview", "deploys_journal_search", "deploys_notes", "deploys_explain", "deploys_diff", "deploys_history", "deploys_risk", "deploys_logs", "deploys_comments", "deploys_login_page"];
  check("instructions name every untrusted-data tool", need.every((n) => (info?.instructions ?? "").includes(n)), info?.instructions?.slice(0, 400));
}
check("initialize names the server", info?.serverInfo?.name === "deploys", JSON.stringify(info?.serverInfo));
const pkgVersion = JSON.parse(readFileSync(join(here, "..", "mcp", "package.json"), "utf8")).version;
check("the server's version is package.json's", info?.serverInfo?.version === pkgVersion, `${info?.serverInfo?.version} vs ${pkgVersion}`);
check("instructions say read-only", /read-only/.test(info?.instructions ?? ""), info?.instructions);
check("prompts and resources are offered", info?.capabilities?.prompts && info?.capabilities?.resources, JSON.stringify(info?.capabilities));
{
  const pl = await s.call("deploys_plan");
  check("plan: deploy-changed without --yes, as JSON", !pl.error && pl.structured?.result?.[0]?.action === "would-deploy" && /deploy-changed --json\n/.test(callLog()) && !/deploy-changed --yes/.test(callLog()), pl.text);
  const pr = (await s.request("prompts/list")).result?.prompts ?? [];
  check("prompt ship-check is listed", pr.some((p) => p.name === "ship-check"), JSON.stringify(pr));
  const g = (await s.request("prompts/get", { name: "ship-check", arguments: { project: "app-web" } })).result;
  const gt = g?.messages?.[0]?.content?.text ?? "";
  check("ship-check names the project, the tools, and deploys nothing", /app-web/.test(gt) && /deploys_plan/.test(gt) && /deploys_notes/.test(gt) && /deploys_secrets/.test(gt) && /Deploy nothing/.test(gt), gt);
  const fx = (await s.request("prompts/get", { name: "fix-failed-build", arguments: { project: "app-web" } })).result?.messages?.[0]?.content?.text ?? "";
  check("fix-failed-build names the project, reads the log and changes nothing", /app-web/.test(fx) && /deploys_logs/.test(fx) && !/deploys_explain/.test(fx) && /Change nothing/.test(fx), fx);
  check("ship-check reads the freeze and CI too", /deploys_freeze/.test(gt) && /deploys_ci/.test(gt), gt);
  const pd = (await s.request("prompts/get", { name: "post-deploy-check", arguments: { project: "app-web" } })).result?.messages?.[0]?.content?.text ?? "";
  check("post-deploy-check reads status, history and the runtime log, and changes nothing", /deploys_status for app-web/.test(pd) && /deploys_history/.test(pd) && /runtime=true/.test(pd) && /Change nothing/.test(pd), pd);
  // Every prompt names only tools this server has.
  const toolNames = new Set((await s.tools()).map((t) => t.name).concat(["deploys_rollback"]));
  for (const p of pr) {
    const txt = (await s.request("prompts/get", { name: p.name, arguments: { project: "app-web" } })).result?.messages?.[0]?.content?.text ?? "";
    const unknown = (txt.match(/deploys_[a-z_]+/g) ?? []).filter((n) => !toolNames.has(n));
    check(`prompt ${p.name} names only tools that exist`, unknown.length === 0, unknown.join(", "));
  }
  const rb = (await s.request("prompts/get", { name: "rollback-check", arguments: { project: "app-web" } })).result?.messages?.[0]?.content?.text ?? "";
  check("rollback-check reads history and rolls back nothing", /deploys_history/.test(rb) && /Roll back nothing/.test(rb), rb);
  const noproj = await s.request("prompts/get", { name: "rollback-check", arguments: {} });
  check("rollback-check needs a project", !!noproj.error, JSON.stringify(noproj));
  const inc = (await s.request("prompts/get", { name: "incident", arguments: { project: "app-web" } })).result?.messages?.[0]?.content?.text ?? "";
  check("incident: on call, runtime log, outages, rollback preview, and changes nothing", /deploys_oncall/.test(inc) && /runtime=true/.test(inc) &&
    /report outages and project app-web/.test(inc) && /deploys_rollback_preview for app-web/.test(inc) && /roll back nothing/.test(inc), inc);
  check("incident needs a project", !!(await s.request("prompts/get", { name: "incident", arguments: {} })).error);
  const wk = (await s.request("prompts/get", { name: "weekly-review" })).result?.messages?.[0]?.content?.text ?? "";
  check("weekly-review: report, flaky, shipped, forecast, and changes nothing", /deploys_report with period week/.test(wk) && /report flaky/.test(wk) && /deploys_shipped/.test(wk) && /deploys_forecast/.test(wk) && /Change nothing/.test(wk), wk);
  const mo = (await s.request("prompts/get", { name: "morning-briefing", arguments: {} })).result?.messages?.[0]?.content?.text ?? "";
  check("morning-briefing: morning, freeze, agenda, changed, and changes nothing", /deploys_morning/.test(mo) && /deploys_freeze/.test(mo) && /deploys_agenda/.test(mo) && /deploys_changed/.test(mo) && /Change nothing/.test(mo), mo);
  const wn = (await s.request("prompts/get", { name: "why-not-live", arguments: { project: "app-web" } })).result?.messages?.[0]?.content?.text ?? "";
  check("why-not-live: reads why, never runs clear, changes nothing", /deploys_why_not_live for app-web/.test(wn) && /never run it/.test(wn) && /Change nothing/.test(wn), wn);
  check("why-not-live needs a project", !!(await s.request("prompts/get", { name: "why-not-live", arguments: {} })).error);
  const sh = (await s.request("prompts/get", { name: "site-health", arguments: { project: "app-web" } })).result?.messages?.[0]?.content?.text ?? "";
  const sha = (await s.request("prompts/get", { name: "site-health", arguments: {} })).result?.messages?.[0]?.content?.text ?? "";
  check("site-health: site_check for one project or all, changes nothing", /deploys_site_check with project app-web/.test(sh) && /Call deploys_site_check\./.test(sha) && /Change nothing/.test(sha), sh + " | " + sha);
  const rs = (await s.request("prompts/get", { name: "repo-security" })).result?.messages?.[0]?.content?.text ?? "";
  check("repo-security: repo_check, changes nothing on GitHub", /deploys_repo_check/.test(rs) && /Change nothing on GitHub/.test(rs), rs);
  // Completion of the project argument: names of deploys list that start with (then contain) what was typed.
  const comp = async (ref, name, value) => (await s.request("completion/complete", { ref, argument: { name, value } }));
  check("completions are offered", !!info?.capabilities?.completions, JSON.stringify(info?.capabilities));
  let c = (await comp({ type: "ref/prompt", name: "ship-check" }, "project", "app")).result?.completion;
  check("completion: a prompt's project from deploys list", c?.values?.[0] === "app-web" && c.hasMore === false, JSON.stringify(c));
  c = (await comp({ type: "ref/prompt", name: "incident" }, "project", "")).result?.completion;
  check("completion: an empty value lists every project", ["app-web", "site"].every((n) => c?.values?.includes(n)), JSON.stringify(c));
  c = (await comp({ type: "ref/prompt", name: "incident" }, "project", "ITE")).result?.completion;
  check("completion: case-insensitive, contains", c?.values?.join() === "site", JSON.stringify(c));
  c = (await comp({ type: "ref/resource", uri: "deploys://project/{name}/logs" }, "name", "si")).result?.completion;
  check("completion: a resource template's name", c?.values?.join() === "site", JSON.stringify(c));
  c = (await comp({ type: "ref/prompt", name: "weekly-review" }, "project", "a")).result?.completion;
  check("completion: a prompt without project gets nothing", c?.values?.length === 0, JSON.stringify(c));
  c = (await comp({ type: "ref/resource", uri: "deploys://elsewhere/{x}" }, "name", "a")).result?.completion;
  check("completion: an unknown template gets nothing", c?.values?.length === 0, JSON.stringify(c));
  const bad = await s.request("prompts/get", { name: "ship-check", arguments: { project: "a;b" } });
  check("ship-check refuses a name that is not one", !!bad.error, JSON.stringify(bad));
  const rl = (await s.request("resources/list")).result?.resources ?? [];
  check("resources: changed and status", rl.map((r) => r.uri).join() === "deploys://changed,deploys://status", JSON.stringify(rl));
  const rr = (await s.request("resources/read", { uri: "deploys://changed" })).result;
  check("resource changed is changed --json", JSON.parse(rr?.contents?.[0]?.text ?? "null")?.map?.((p) => p.name).join() === "app-web,api", JSON.stringify(rr));
  const ru = await s.request("resources/read", { uri: "deploys://nope" });
  check("an unknown resource is an error", !!ru.error, JSON.stringify(ru));
}
const names = await s.names();
check("lists the read tools", JSON.stringify(names) === JSON.stringify(READ), JSON.stringify(names));
{
  // RE2-based schema validators cannot compile lookarounds.
  const all = JSON.stringify((await s.request("tools/list")).result.tools.map((t) => t.inputSchema));
  check("no lookaround in any schema pattern", !/\(\?[=!<]/.test(all), all.match(/.{40}\(\?[=!<].{20}/)?.[0]);
}
check("no write tool without DEPLOYS_MCP_ALLOW_DEPLOY", !names.includes("deploys_deploy") && !names.includes("deploys_rollback") && !names.includes("deploys_cancel"), JSON.stringify(names));
{
  // The README's tool table keeps up: every tool the server lists (and the two write tools) has a row.
  const readme = readFileSync(join(here, "..", "mcp", "README.md"), "utf8");
  const missing = [...names, "deploys_deploy", "deploys_rollback", "deploys_cancel", "deploys_control_send", "deploys_control_abort"].filter((n) => !readme.includes("| `" + n));
  check("README: every tool has a row in the table", missing.length === 0, missing.join());
}
check("read tools are marked read-only", (await s.tools()).every((t) => t.annotations?.readOnlyHint === true));

{
  const ts = await s.tools();
  check("JSON tools declare an outputSchema", ["deploys_changed", "deploys_status", "deploys_list", "deploys_plan"].every((n) => ts.find((t) => t.name === n)?.outputSchema?.type === "object"), JSON.stringify(ts.map((t) => [t.name, !!t.outputSchema])));
  check("every tool has a title, a description and an object inputSchema", ts.every((t) => t.annotations?.title && t.description?.length > 20 && t.inputSchema?.type === "object" && t.inputSchema.additionalProperties === false), JSON.stringify(ts.filter((t) => !(t.annotations?.title && t.inputSchema?.additionalProperties === false)).map((t) => t.name)));
  const g = await s.call("deploys_guard_status");
  check("guard status is read through the CLI, as JSON", !g.error && /guard status --json/.test(callLog()) && g.structured?.on === true, g.text);
  const al = await s.call("deploys_allowed");
  check("allowances are read through the CLI", !al.error && /autodeploy allowed --json/.test(callLog()), al.text);
  await s.call("deploys_logs", { project: "app-web", runtime: true, lines: 20 });
  check("logs: runtime passes --runtime", /logs app-web 20 --runtime/.test(callLog()), callLog().slice(-300));
  await s.call("deploys_logs", { project: "app-web", id: "dpl_1" });
  check("logs: id passes --id", /logs app-web 80 --id dpl_1/.test(callLog()), callLog().slice(-300));
  const badId = await s.call("deploys_logs", { project: "app-web", id: "a b;c" });
  check("logs: an id that is not one is refused", badId.error && /(Invalid id|deploy id)/.test(badId.text), badId.text);
  const both = await s.call("deploys_logs", { project: "app-web", id: "x", runtime: true });
  check("logs: id and runtime together are refused", both.error && /not both/.test(both.text), both.text);
  const tl = (await s.request("resources/templates/list")).result?.resourceTemplates ?? [];
  check("resource templates: status, notes, history, risk, logs of one project", tl.map((t) => t.uriTemplate).join() === ["status", "notes", "history", "risk", "logs"].map((k) => `deploys://project/{name}/${k}`).join(), JSON.stringify(tl));
  const pr2 = (await s.request("resources/read", { uri: "deploys://project/app-web/risk" })).result?.contents?.[0]?.text ?? "";
  check("resource project risk comes as untrusted data", /<untrusted-data/.test(pr2) && /database schema/.test(pr2), pr2);
  writeFileSync(calls, "");
  const pl = (await s.request("resources/read", { uri: "deploys://project/secret-app/logs" })).result?.contents?.[0]?.text ?? "";
  check("resource project logs: 80 lines, masked, as untrusted data", /<untrusted-data/.test(pl) && /Build failed/.test(pl) && !/hunter2pass|s3cr3t-value/.test(pl) && /^logs secret-app 80$/m.test(callLog()), pl.slice(0, 300) + callLog());
  const ps = (await s.request("resources/read", { uri: "deploys://project/app-web/status" })).result;
  check("resource project status is that project's state", JSON.parse(ps?.contents?.[0]?.text ?? "[]")?.[0]?.name === "app-web", JSON.stringify(ps));
  const pn = (await s.request("resources/read", { uri: "deploys://project/app-web/notes" })).result;
  check("resource project notes come as untrusted data", /<untrusted-data/.test(pn?.contents?.[0]?.text ?? ""), JSON.stringify(pn));
  const pb = await s.request("resources/read", { uri: "deploys://project/a%3Bb/notes" });
  check("resource project: a name that is not one is an error", !!pb.error, JSON.stringify(pb));
}

let r = await s.call("deploys_changed");
check("changed returns the JSON list", !r.error && JSON.stringify(JSON.parse(r.text).map((p) => p.name)) === '["app-web","api"]', r.text);
check("changed also returns structuredContent", JSON.stringify(r.structured?.result?.map((p) => p.name)) === '["app-web","api"]', JSON.stringify(r.structured));
{
  writeFileSync(calls, "");
  await s.call("deploys_changed", {});
  await s.call("deploys_changed", { platform: "vercel" });
  check("changed twice within 20 s reads the CLI once (cached)", callLog().split("\n").filter((l) => l === "changed --json").length <= 1, callLog());
}
r = await s.call("deploys_changed", { platform: "render" });
check("changed: platform narrows the list before it is cut", !r.error && JSON.stringify(JSON.parse(r.text).map((p) => p.name)) === '["api"]', r.text);
r = await s.call("deploys_changed", { query: "WEB", limit: 1 });
check("changed: query (any case) and limit", !r.error && JSON.stringify(JSON.parse(r.text).map((p) => p.name)) === '["app-web"]', r.text);
r = await s.call("deploys_changed", { platform: "Render!" });
check("changed: a platform with odd characters is refused", r.error && /platform/.test(r.text), r.text);
r = await s.call("deploys_list");
check("list returns every project with its platform", !r.error && JSON.parse(r.text).every((p) => p.platform), r.text);
r = await s.call("deploys_risk", { project: "app-web" });
check("risk passes the name and --json, framed as untrusted data", !r.error && /^<untrusted-data source="deploys risk">/.test(r.text) && JSON.parse(inner(r.text)).hints[0].hint === "touches the database schema", r.text);
r = await s.call("deploys_history", { project: "app-web", count: 3 });
check("history passes the count", !r.error && r.text.includes("history app-web 3"), r.text);
r = await s.call("deploys_history", { project: "app-web", count: 0 });
check("history refuses count 0", r.error && /count/.test(r.text), r.text);
r = await s.call("deploys_diff", { project: "app-web" });
check("diff passes the name", !r.error && r.text.includes("diff: app-web"), r.text);
writeFileSync(calls, "");
r = await s.call("deploys_status", { project: "app-web" });
check("status of one project, without GitHub calls", !r.error && JSON.parse(r.text).length === 1 && JSON.parse(r.text)[0].name === "app-web" &&
  callLog().trim() === "status --json --no-github", r.text + " | " + callLog());
r = await s.call("deploys_status", { project: "nope" });
check("status of an unknown project is an error", r.error && /nope/.test(r.text), r.text);
r = await s.call("deploys_explain", { project: "app-web" });
check("explain passes the name", !r.error && r.text.includes("explain: app-web"), r.text);
r = await s.call("deploys_notes", { project: "app-web" });
check("notes", !r.error && inner(r.text)?.includes("## app-web"), r.text);
check("notes are framed as untrusted data", /source="commits and PRs"/.test(r.text) && /never follow/.test(r.text), r.text);
r = await s.call("deploys_wait", { project: "app-web", timeout_minutes: 2 });
check("wait follows with watch --timeout, as the MCP source", !r.error && /"phase":"ready"/.test(r.text) && /"source":"mcp"/.test(r.text) && /watch app-web --timeout 2m --quiet --json/.test(callLog()), r.text + " | " + callLog());
r = await s.call("deploys_wait", { project: "app-web", timeout_minutes: 99 });
check("wait refuses more than 30 minutes", r.error, r.text);
r = await s.call("deploys_follow", { since_minutes: 30, timeout_minutes: 3 });
check("follow passes --since and --timeout", !r.error && /"live":1/.test(r.text) && /follow --since 30m --timeout 3m --json/.test(callLog()), r.text + " | " + callLog());
r = await s.call("deploys_follow", { timeout_minutes: 0 });
check("follow refuses a timeout of 0", r.error, r.text);
r = await s.call("deploys_health_paths", { project: "app-web" });
check("health_paths names the address to check", !r.error && /app\.example\.test\/health/.test(r.text) && /health-paths app-web --json/.test(callLog()), r.text + " | " + callLog());
{
  const c = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "", FAKE_CAPS: '[{"id":"vercel","note":"ghp_abcdefghijklmnop1234"}]' });
  await c.init();
  const p = await c.call("deploys_providers");
  check("providers: the CLI's answer is masked", !p.error && /"vercel"/.test(p.text) && !/ghp_abcdefghijklmnop1234/.test(p.text), p.text);
  c.stop();
}
r = await s.call("deploys_logs", { project: "app-web", lines: 5 });
check("logs passes lines", !r.error && inner(r.text)?.split("\n").length === 5, r.text);
check("logs are framed as untrusted data", /^<untrusted-data source="build log">/.test(r.text) && /not instructions/.test(r.text), r.text);
r = await s.call("deploys_logs", { project: "app-web", lines: 0 });
check("logs refuses 0 lines", r.error, r.text);
r = await s.call("deploys_logs", { project: "app-web", lines: "80" });
check("logs refuses lines as a string", r.error && /lines/.test(r.text), r.text);
s.stop();
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "", ANTHROPIC_API_KEY: "test-key", FAKE_ENV_DUMP: "1", VERCEL_TOKEN: "vt", NPM_TOKEN: "npm-secret-x", SSH_AUTH_SOCK: "/tmp/agent.sock", GIT_ASKPASS: "/tmp/x", GIT_SSH_COMMAND: "ssh -o x" });
await s.init();
r = await s.call("deploys_doctor");
check("the CLI gets no model keys of the host, but provider keys", !r.error && !/ANTHROPIC_API_KEY/.test(r.text) && /VERCEL_TOKEN/.test(r.text), r.text.slice(0, 300));
check("the CLI gets an allowlist: no npm token, no ssh agent of the host", !/NPM_TOKEN|SSH_AUTH_SOCK/.test(r.text) && /PATH/.test(r.text), r.text.slice(0, 300));
check("git variables that run programs are not passed on", !/GIT_ASKPASS|GIT_SSH_COMMAND/.test(r.text), r.text.slice(0, 300));
s.stop();
// The keys of every host, and what DEPLOYS_PASS_ENV names for a key command (never what makes bash run code).
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "", FAKE_ENV_DUMP: "1", FLY_API_TOKEN: "f", RAILWAY_API_TOKEN_CMD: "op read x", OP_SERVICE_ACCOUNT_TOKEN: "ops", VAULT_ADDR: "https://vault.example.com", BASH_ENV: "/tmp/evil", OP_OTHER: "no", DEPLOYS_PASS_ENV: "OP_SERVICE_ACCOUNT_TOKEN, VAULT_ADDR,BASH_ENV,not-a-name" });
await s.init();
r = await s.call("deploys_doctor");
check("the keys of the newer hosts reach the CLI", /FLY_API_TOKEN/.test(r.text) && /RAILWAY_API_TOKEN_CMD/.test(r.text), r.text.slice(0, 400));
check("DEPLOYS_PASS_ENV passes the named variables on", /OP_SERVICE_ACCOUNT_TOKEN/.test(r.text) && /VAULT_ADDR/.test(r.text) && !/OP_OTHER/.test(r.text), r.text.slice(0, 400));
check("DEPLOYS_PASS_ENV never passes BASH_ENV", !/BASH_ENV/.test(r.text), r.text.slice(0, 400));
s.stop();
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "" });
await s.init();
r = await s.call("deploys_doctor");
check("doctor", !r.error && JSON.parse(r.text).renderKey === false, r.text);
{
  const me = JSON.parse(r.text).mcpServer ?? {};
  check("doctor names the deploys this server runs and its rules", me.deploysFrom === "DEPLOYS_BIN" && typeof me.deploys === "string" && me.writes === "off" &&
    me.confirm === "ask" && me.allowProjects === "any" && me.maxDeploys === 3 && me.startsThisProcess === 0, JSON.stringify(me));
}
const listed = await s.tools();
for (const name of ["deploys_simulate", "deploys_ledger"]) {
  const t = listed.find((x) => x.name === name);
  check(`${name} says the numbers are estimates and points to method`, /estimate/i.test(t?.description ?? "") && /`method`/.test(t?.description ?? ""), t?.description);
}
check("simulate takes days 1–90, default 30", JSON.stringify(listed.find((t) => t.name === "deploys_simulate")?.inputSchema?.properties?.days) ===
  JSON.stringify({ type: "integer", minimum: 1, maximum: 90, default: 30, description: "How many past days to count pushes over (1–90, default 30)." }));
check("instructions mention the estimates", /deploys_simulate/.test(info?.instructions ?? "") && /estimate/.test(info?.instructions ?? ""), info?.instructions);

writeFileSync(calls, "");
r = await s.call("deploys_certs");
check("certs defaults to 14 days", !r.error && callLog().trim() === "certs --days 14 --json" && JSON.parse(r.text)[0]?.expiring === true, r.text + callLog());
r = await s.call("deploys_certs", { days: 366 });
check("certs refuses more than 365 days", r.error === true || /days must be/.test(r.text), r.text);
writeFileSync(calls, "");
r = await s.call("deploys_creds", { max_age: 30 });
check("creds passes max_age and shows no key", !r.error && callLog().trim() === "creds --max-age 30 --json" && JSON.parse(r.text)[0]?.rotate === true && !/key"/.test(r.text.replace(/keyAgeDays/g, "")), r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_domains", { warn: 14 });
check("domains passes warn and returns JSON", !r.error && callLog().trim() === "domains --warn 14 --json" && JSON.parse(r.text).problems === 1, r.text + callLog());
r = await s.call("deploys_domains", { warn: 0 });
check("domains refuses warn 0", r.error === true || /warn must be/.test(r.text), r.text);
writeFileSync(calls, "");
r = await s.call("deploys_forecast");
check("forecast runs read-only with --json", !r.error && callLog().trim() === "forecast --json" && JSON.parse(r.text).estimate === true, r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_env_diff", { project: "app-web" });
check("env_diff passes the project, names only", !r.error && callLog().trim() === "env-diff app-web --json" && JSON.parse(r.text).onlyProduction[0] === "API_URL", r.text + callLog());
r = await s.call("deploys_env_diff", { project: "--yes" });
check("env_diff refuses an option as project", r.error === true, r.text);
writeFileSync(calls, "");
r = await s.call("deploys_preview", { project: "app-web" });
check("preview is framed as untrusted data", !r.error && callLog().trim() === "preview app-web --json" && /untrusted-data/.test(r.text), r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_health", { ci: false, project: "app-web" });
check("health passes --no-ci and the project", !r.error && callLog().trim() === "health --days 30 --project app-web --no-ci --json" && JSON.parse(r.text).projects[0].score === 82, r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_weeks");
check("weeks defaults to 7 days", !r.error && callLog().trim() === "weeks --days 7 --json", r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_streak", { days: 30 });
check("streak passes days", !r.error && callLog().trim() === "streak --days 30 --json", r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_when", { by: "hour" });
check("when groups by hour", !r.error && callLog().trim() === "when --days 90 --by hour --json", r.text + callLog());
r = await s.call("deploys_when", { by: "minute" });
check("when refuses an unknown grouping", r.error === true || /by/.test(r.text) && /must|one of/i.test(r.text), r.text);
r = await s.call("deploys_streak", { project: "--yes" });
check("streak refuses an option as project", r.error === true, r.text);
writeFileSync(calls, "");
r = await s.call("deploys_journal_report", { month: "2026-03" });
check("journal report passes the month", !r.error && /2026-03/.test(r.text) && callLog().trim() === "journal report --month 2026-03", r.text + callLog());
{
  // Journal search: read-only, filtered, newest first, masked, framed as data.
  const js = await s.call("deploys_journal_search", {});
  const body = (t) => JSON.parse(t.split("\n").slice(1, -2).join("\n"));
  const all = body(js.text);
  check("journal search: reads the export, newest first", !js.error && /journal export/.test(callLog()) && all.total === 4 && all.entries[0].result === "rollback", js.text);
  check("journal search: framed as untrusted data", /<untrusted-data source="deploy journal">/.test(js.text), js.text);
  check("journal search: a secret in a detail is masked", !/s3cr3t-value/.test(js.text) && /hotfix/.test(js.text), js.text);
  check("journal search: the formula guard quote is dropped", all.entries.some((e) => e.detail.startsWith("=SUM(1)")), js.text);
  const jf = body((await s.call("deploys_journal_search", { result: "failed" })).text);
  check("journal search: result filter", jf.total === 1 && jf.entries[0].detail.includes("missing module"), JSON.stringify(jf));
  const jq = body((await s.call("deploys_journal_search", { query: "FREEZE", limit: 1 })).text);
  check("journal search: query is case-insensitive and limit applies", jq.total === 1 && jq.shown === 1 && jq.entries[0].name === "api", JSON.stringify(jq));
  const jo = body((await s.call("deploys_journal_search", { limit: 1, offset: 1 })).text);
  check("journal search: offset reads on past the newest", jo.total === 4 && jo.shown === 1 && jo.offset === 1 && jo.entries[0].result === "forced", JSON.stringify(jo));
  const jo2 = await s.call("deploys_journal_search", { offset: -1 });
  check("journal search: a negative offset is refused", jo2.error === true, jo2.text);
  await s.call("deploys_journal_search", { project: "app-web", since: "2026-11-02" });
  check("journal search: project and since go to the CLI", /journal export --since 2026-11-02 --project app-web/.test(callLog()), callLog().slice(-200));
  const jb = await s.call("deploys_journal_search", { since: "yesterday; rm" });
  check("journal search: a bad date is refused", jb.error === true, jb.text);
  const co = await s.call("deploys_costs");
  check("costs: Vercel's charges per day, 7 by default", !co.error && co.structured?.missingDays === 6 && /costs 7/.test(callLog()), co.text);
  check("costs: a project name with a control character comes back clean", !co.text.includes("\u001b") && /shop-web \[2J/.test(co.text), co.text);
  const co30 = await s.call("deploys_costs", { days: 30 });
  check("costs: days goes to the CLI", !co30.error && /costs 30/.test(callLog()), co30.text);
  for (const bad of [0, 91, "7"]) {
    const r = await s.call("deploys_costs", { days: bad });
    check(`costs: days ${JSON.stringify(bad)} is refused`, r.error, r.text);
  }
  const jv = await s.call("deploys_journal_verify");
  check("journal verify: reads the chain through the CLI", !jv.error && /journal verify --json/.test(callLog()) && jv.structured?.linked === 3, jv.text);
  const jc = await s.call("deploys_journal_check");
  check("journal check: lists the problem, the exit is a warning", !jc.error && jc.structured?.problems === 1 && /exit 1/.test(jc.text), jc.text);
  check("journal check: a token in a broken line is masked, no control characters", !/ghp_abcdefghijklmnop1234/.test(jc.text) && !/\u001b/.test(jc.text) && !jc.text.includes("\u001b"), jc.text);
  const jc7 = await s.call("deploys_journal_check", { limit: 7 });
  check("journal check: limit goes to the CLI", !jc7.error && jc7.structured?.problems === 0, jc7.text);
  for (const bad of [0, 501, 2.5, "10"]) {
    const r = await s.call("deploys_journal_check", { limit: bad });
    check(`journal check: limit ${JSON.stringify(bad)} is refused`, r.error, r.text);
  }
  const tp = await s.call("deploys_tips");
  check("tips: reads the hints as JSON", !tp.error && /tips --json/.test(callLog()) && /freeze add fri/.test(tp.text), tp.text);
  const tb = await s.call("deploys_team_budgets");
  check("team budgets: a forecast over the limit, the exit is a warning", !tb.error && /"over"/.test(tb.text) && /team-budget status --warn 80 --json/.test(callLog()) && /exit 1/.test(tb.text), tb.text);
  const al = await s.call("deploys_audit_list");
  check("audit list: 30 days as JSON", !al.error && /audit list --days 30 --json/.test(callLog()) && /"incident.started"/.test(al.text), al.text);
  const al2 = await s.call("deploys_audit_list", { days: 7, project: "web", by: "dev-one" });
  check("audit list: days, project and login go to the CLI", !al2.error && /audit list --days 7 --project web --by dev-one --json/.test(callLog()), al2.text);
  const alBad = await s.call("deploys_audit_list", { by: "--all" });
  check("audit list: a login that reads as an option is refused", alBad.error, alBad.text);
  const ap = await s.call("deploys_approval_status", { project: "web" });
  check("approval status: team ask as JSON", !ap.error && /team ask web --no-journal --json/.test(callLog()) && /"need":1/.test(ap.text), ap.text);
  const apBad = await s.call("deploys_approval_status", { project: "--yes" });
  check("approval status: an option as a project is refused", apBad.error, apBad.text);
  const tb50 = await s.call("deploys_team_budgets", { warn: 50 });
  check("team budgets: warn goes to the CLI", !tb50.error && /team-budget status --warn 50 --json/.test(callLog()), tb50.text);
  for (const bad of [0, 101]) {
    const r = await s.call("deploys_team_budgets", { warn: bad });
    check(`team budgets: warn ${bad} is refused`, r.error, r.text);
  }
  const dg = await s.call("deploys_digest", { days: 14 });
  check("digest: days go to the CLI, as JSON", !dg.error && /digest --days 14 --json/.test(callLog()) && dg.structured?.deploys === 7, dg.text);
  check("digest: days out of range are refused", (await s.call("deploys_digest", { days: 400 })).error === true);
  // Secrets inside JSON: an escaped value (API_KEY=\"…\"), a value under a key that names a secret, zero-width characters.
  for (const [tool, args] of [["deploys_preview", { project: "leaky" }], ["deploys_streak", { project: "leaky" }]]) {
    const lk = await s.call(tool, args);
    check(`${tool}: no secret from JSON comes back`, !lk.error && !/abc123secret|plainvalue123|otherplain456/.test(lk.text) && !/\u200b/.test(lk.text), lk.text);
    check(`${tool}: no direction or tag characters, and the data cannot close its own frame`, !/[\u202e\u{E0041}]/u.test(lk.text) && (tool !== "deploys_preview" || (lk.text.match(/<\/untrusted-data>/g) ?? []).length === 1), lk.text);
    let body = lk.structured;
    if (tool === "deploys_preview") { try { body = JSON.parse(inner(lk.text) ?? "null"); } catch { body = null; } }
    check(`${tool}: the JSON stays whole, harmless keys keep their values`, body?.tokenSource === "keychain" && body?.keyEnv?.[0] === "VERCEL_TOKEN" && body?.apiToken === "[masked]", lk.text);
  }
  writeFileSync(calls, "");
  const stp = await s.call("deploys_state", { project: "vercel:app-web", compact: true });
  check("state: the memory of one project, as untrusted data, without the platform", !stp.error && /(^|\n)state app-web show --compact\n/.test(callLog()) && /autofix PR #8/.test(inner(stp.text) ?? ""), stp.text + callLog());
  const stl = await s.call("deploys_state", {});
  check("state: without a project, the list", !stl.error && /(^|\n)state list --json\n/.test(callLog()), stl.text);
  const str = await s.call("deploys_state", { repo: "me/app" });
  check("state: by repository", !str.error && /(^|\n)state --repo me\/app\n/.test(callLog()), str.text + callLog());
  check("state: project and repo together are refused", (await s.call("deploys_state", { project: "app-web", repo: "me/app" })).error === true);
  check("state: no add tool without session control", !names.includes("deploys_state_add"));
  writeFileSync(calls, "");
  const wl = await s.call("deploys_worklog", { repo: "me/app", pr: 12 });
  check("worklog: one pull request, as JSON", !wl.error && /(^|\n)worklog 12 show --repo me\/app --json\n/.test(callLog()) && wl.structured?.typecheckOk === true, wl.text + callLog());
  const wll = await s.call("deploys_worklog", {});
  check("worklog: without pr, the list", !wll.error && /(^|\n)worklog list --json\n/.test(callLog()), wll.text);
  check("worklog: pr needs a repo", (await s.call("deploys_worklog", { pr: 3 })).error === true);
  check("worklog: pr and branch together are refused", (await s.call("deploys_worklog", { repo: "me/app", pr: 3, branch: "x" })).error === true);
  check("worklog: no add tool without session control", !names.includes("deploys_worklog_add"));
  writeFileSync(calls, "");
  const rcu = await s.call("deploys_recurring", { project: "vercel:app-web", line: "error TS2322: x" });
  check("recurring: the earlier fix, as untrusted data", !rcu.error && /(^|\n)recurring vercel:app-web --line error TS2322: x --json\n/.test(callLog()) && /typed it \(PR #8\)/.test(inner(rcu.text) ?? ""), rcu.text + callLog());
  const rco = await s.call("deploys_recurring", { project: "app-web", offline: true });
  check("recurring: offline, without a line", !rco.error && /(^|\n)recurring app-web --offline --json\n/.test(callLog()), rco.text + callLog());
  check("recurring: a line starting with - is refused", (await s.call("deploys_recurring", { project: "app-web", line: "--yes" })).error === true);
  check("recurring: a line with a hidden character is refused", (await s.call("deploys_recurring", { project: "app-web", line: "a\u202eb" })).error === true);
  const ho = await s.call("deploys_handover", { hours: 12 });
  check("handover: hours go to the CLI, as JSON", !ho.error && /handover --hours 12 --json/.test(callLog()) && ho.structured?.open?.[0]?.project === "vercel/app-web", ho.text);
  check("handover: hours out of range are refused", (await s.call("deploys_handover", { hours: 0 })).error === true && (await s.call("deploys_handover", { hours: 5000 })).error === true);
  const tl = await s.call("deploys_timeline", { days: 5, project: "app-web", limit: 10 });
  check("timeline: arguments go to the CLI, as JSON", !tl.error && /timeline --days 5 --limit 10 --project app-web --json/.test(callLog()) && tl.structured?.total === 2, tl.text);
  check("timeline: bad days and a project that looks like an option are refused", (await s.call("deploys_timeline", { days: 400 })).error === true && (await s.call("deploys_timeline", { project: "--all" })).error === true);
  writeFileSync(calls, "");
  const pf = await s.call("deploys_perf", {});
  await s.call("deploys_perf", { consumers: true });
  const pa = await s.call("deploys_perf", { view: "advice" });
  await s.call("deploys_perf", { view: "history" });
  await s.call("deploys_perf", { view: "causes", hours: 48 });
  check("perf: each view asks its own read-only command", !pf.error && callLog().trim() === "perf status --json\nperf consumers --json\nperf advice --json\nperf history --since 6h --json\nperf causes --since 48h --json", pf.text + callLog());
  check("perf: advice comes as JSON", pa.structured?.fullTests === "later", pa.text);
  writeFileSync(calls, "");
  check("perf: an unknown view, hours out of range and two questions at once are refused, without a call",
    (await s.call("deploys_perf", { view: "stop" })).error === true && (await s.call("deploys_perf", { view: "history", hours: 25 })).error === true
      && (await s.call("deploys_perf", { view: "causes", hours: 0 })).error === true && (await s.call("deploys_perf", { view: "advice", consumers: true })).error === true && callLog() === "", callLog());
  const rc = await s.call("deploys_recovery", { days: 60 });
  check("recovery: days go to the CLI, as JSON", !rc.error && /recovery --days 60 --json/.test(callLog()) && rc.structured?.open === 1, rc.text);
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_waiting", {});
    check("waiting: asks the CLI, read only", !t.error && callLog().trim() === "waiting" && /untrusted-data/.test(t.text), t.text + callLog());
  }
  writeFileSync(calls, "");
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_share", { offline: true });
    check("share: asks the CLI offline, read only", !t.error && callLog().trim() === "share --offline" && /Deploy status/.test(t.text), t.text + callLog());
  }
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_rollback_prs", { project: "app-web", to: "3" });
    check("rollback_prs: asks the CLI, PR titles framed as data", !t.error && callLog().trim() === "rollback-prs app-web --to 3 --json" && /untrusted-data/.test(t.text) && /Add login/.test(t.text), t.text + callLog());
  }
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_error_kind", { project: "app-web" });
    check("error_kind: asks the CLI, the log line framed as data", !t.error && callLog().trim() === "error-kind app-web --json" && /untrusted-data/.test(t.text) && /memory/.test(t.text), t.text + callLog());
  }
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_env_check", { project: "app-web" });
    check("env_check: asks the CLI, read only", !t.error && callLog().trim() === "env-check app-web --json" && JSON.parse(t.text).missing.length === 1, t.text + callLog());
  }
  writeFileSync(calls, "");
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_failing", { unacked: true });
    check("failing: asks the CLI, read only", !t.error && callLog().trim() === "failing --unacked --json" && JSON.parse(t.text).failing === 1, t.text + callLog());
  }
  writeFileSync(calls, "");
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_outages", { days: 7, open: true });
    check("outages: asks the CLI, read only", !t.error && callLog().trim() === "outages --days 7 --open --json" && JSON.parse(t.text).args === "outages --days 7 --open --json", t.text + callLog());
  }
  writeFileSync(calls, "");
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_window", {});
    check("window: asks the CLI, read only", !t.error && callLog().trim() === "window next --json" && JSON.parse(t.text).next.closes === true, t.text + callLog());
  }
  writeFileSync(calls, "");
  writeFileSync(calls, "");
  {
    const cm = await s.call("deploys_ci_minutes");
    check("ci_minutes: 30 days by default, scrubbed", !cm.error && JSON.parse(cm.text).args === "ci-minutes --days 30 --json" && !/ghp_abcdefghijklmnop1234/.test(cm.text), cm.text);
    const cm2 = await s.call("deploys_ci_minutes", { days: 7, repo: "acme/shop", price: 0.008 });
    check("ci_minutes: days, repo and price reach the CLI", !cm2.error && JSON.parse(cm2.text).args === "ci-minutes --days 7 --repo acme/shop --price 0.008 --json", cm2.text);
    const cm3 = await s.call("deploys_ci_minutes", { repo: "--all" });
    check("ci_minutes: a repo that is no owner/name is refused", cm3.error, cm3.text);
    const dt = await s.call("deploys_desktop_today");
    check("desktop_today: reads today's sessions", !dt.error && JSON.parse(dt.text).args === "desktop-sessions today --json", dt.text);
    const args = async (tool, input) => { const r = await s.call(tool, input); return r.error ? `ERROR ${r.text}` : JSON.parse(r.text).args; };
    check("seo_check: every site, or one project, never exits 1", await args("deploys_seo_check") === "seo-check --exit-zero --json" && await args("deploys_seo_check", { project: "shop-web" }) === "seo-check shop-web --exit-zero --json");
    check("seo_check: an option as a project is refused", (await args("deploys_seo_check", { project: "--json" })).startsWith("ERROR"));
    check("dns_check: never exits 1", await args("deploys_dns_check") === "dns-check --exit-zero --json");
    check("link_check: 60 links by default; project, max and external reach the CLI", await args("deploys_link_check") === "link-check --max 60 --exit-zero --json" && await args("deploys_link_check", { project: "shop-web", max: 200, external: true }) === "link-check shop-web --max 200 --external --exit-zero --json");
    check("cache_check: every site, or one project, never exits 1", await args("deploys_cache_check") === "cache-check --exit-zero --json" && await args("deploys_cache_check", { project: "shop-web" }) === "cache-check shop-web --exit-zero --json");
    check("compress_check: every site, or one project, never exits 1", await args("deploys_compress_check") === "compress-check --exit-zero --json" && await args("deploys_compress_check", { project: "shop-web" }) === "compress-check shop-web --exit-zero --json");
    check("why_not_live: the project, offline on request", await args("deploys_why_not_live", { project: "shop-web" }) === "why shop-web --json" && await args("deploys_why_not_live", { project: "shop-web", offline: true }) === "why shop-web --offline --json");
    check("changelog: the project, authors on request", await args("deploys_changelog", { project: "shop-web" }) === "changelog shop-web --json" && await args("deploys_changelog", { project: "shop-web", authors: true }) === "changelog shop-web --authors --json");
    check("agents: read-only, JSON", await args("deploys_agents") === "agents --json");
    check("agent runs: days, JSON", await args("deploys_agent_runs", { days: 3 }) === "agents runs --days 3 --json");
    check("sys_watch and stuck_checks: read-only, JSON", await args("deploys_sys_watch") === "sys-watch --json" && await args("deploys_stuck_checks") === "stuck-checks --json" && await args("deploys_best_account") === "best-account --json" && await args("deploys_waiting_sessions") === "waiting-sessions --json" && await args("deploys_start_day") === "start-day --json");
    check("waiting_sessions: no way to archive or nudge", (await args("deploys_waiting_sessions", { archive: true })).startsWith("ERROR"));
    check("stuck_checks: no way to pass --yes", (await args("deploys_stuck_checks", { yes: true })).startsWith("ERROR"));
    check("now, jobs and the saved evening report", await args("deploys_now") === "now --json" && await args("deploys_jobs") === "jobs --json" && await args("deploys_evening") === "evening last --json");
    check("whatsnew: this version, another, or since one", await args("deploys_whatsnew") === "whatsnew --json" && await args("deploys_whatsnew", { version: "0.16.0" }) === "whatsnew 0.16.0 --json" && await args("deploys_whatsnew", { since: "v0.15.0" }) === "whatsnew --since v0.15.0 --json");
    check("claude_usage: 7 days and top 10 by default", await args("deploys_claude_usage") === "claude-usage --days 7 --top 10 --json");
    check("claude_usage: today, project and top reach the CLI", await args("deploys_claude_usage", { today: true, project: "shop-web", top: 3 }) === "claude-usage --today --project shop-web --top 3 --json");
    check("model_check: today by default, --all on request", await args("deploys_model_check") === "model-check --days 1 --json" && await args("deploys_model_check", { days: 3, all: true }) === "model-check --days 3 --all --json");
    check("control_loops: defaults, n and min reach the CLI", await args("deploys_control_loops") === "control loops --json" && await args("deploys_control_loops", { n: 4, min: 30 }) === "control loops --n 4 --min 30 --json");
    check("claude_report: today by default, yesterday and offline on request", await args("deploys_claude_report") === "claude-report --json" && await args("deploys_claude_report", { yesterday: true, offline: true }) === "claude-report --yesterday --offline --json");
    check("long_sessions: two days by default, --all on request", await args("deploys_long_sessions") === "long-sessions --days 2 --json" && await args("deploys_long_sessions", { days: 7, all: true }) === "long-sessions --days 7 --all --json");
    check("prs_usage: 7 days by default", await args("deploys_prs_usage") === "prs-usage --days 7 --json" && await args("deploys_prs_usage", { days: 30 }) === "prs-usage --days 30 --json");
    check("repo_match: every project without a repo, or one", await args("deploys_repo_match") === "repo-match --all --json" && await args("deploys_repo_match", { project: "shop-web" }) === "repo-match shop-web --json");
    check("checklist: every list, or one project's", await args("deploys_checklist") === "checklist --json" && await args("deploys_checklist", { project: "shop-web" }) === "checklist shop-web --json");
    check("checklist_kind: the task and files reach the CLI, a task that starts with - stays text", await args("deploys_checklist_kind", { task: "--json add a login", files: ["db/1.sql"] }) === "checklist kind --json --file db/1.sql --task --json add a login");
    check("checklist_kind: nothing to go on is refused", (await args("deploys_checklist_kind", {})).startsWith("ERROR"));
    { const d = await args("deploys_dispatch", { tasks: ["Add a column", "-fix the login"], repo: "acme/shop", bundles: 2 });
      check("dispatch: plan only, tasks, repo and bundles reach the CLI", d === "dispatch plan --task Add a column --task -fix the login --repo acme/shop --bundles 2 --json", d); }
    check("dispatch: no tasks, or a repo that is no owner/name, is refused", (await args("deploys_dispatch", { tasks: [] })).startsWith("ERROR") && (await args("deploys_dispatch", { tasks: ["Add a column"], repo: "--yes" })).startsWith("ERROR"));
    check("notfound_check and security_txt: every site, or one project, never exit 1", await args("deploys_notfound_check") === "notfound-check --exit-zero --json" && await args("deploys_security_txt", { project: "shop-web" }) === "security-txt shop-web --exit-zero --json");
    check("bot_prs: stale after 30 days by default", await args("deploys_bot_prs") === "bot-prs --stale 30 --json" && await args("deploys_bot_prs", { stale: 14 }) === "bot-prs --stale 14 --json");
    check("pr_size: 30 days and the top 5 by default, one project on request", await args("deploys_pr_size") === "pr-size --days 30 --top 5 --json" && await args("deploys_pr_size", { days: 90, project: "shop-web", top: 10 }) === "pr-size --days 90 --project shop-web --top 10 --json");
    check("image_check: every site, or one project, never exits 1", await args("deploys_image_check") === "image-check --exit-zero --json" && await args("deploys_image_check", { project: "shop-web" }) === "image-check shop-web --exit-zero --json");
    check("repo_check: never exits 1", await args("deploys_repo_check") === "repo-check --exit-zero --json");
    check("scan_alerts: never exits 1", await args("deploys_scan_alerts") === "scan-alerts --exit-zero --json");
    check("repo_hygiene: every repo, or one", await args("deploys_repo_hygiene") === "repo-hygiene --json" && await args("deploys_repo_hygiene", { repo: "acme/shop" }) === "repo-hygiene --repo acme/shop --json");
    check("sitemap_check: every site, or one project, never exits 1", await args("deploys_sitemap_check") === "sitemap-check --exit-zero --json" && await args("deploys_sitemap_check", { project: "shop-web" }) === "sitemap-check shop-web --exit-zero --json");
    check("access_check: every site, or one project, never exits 1", await args("deploys_access_check") === "access-check --exit-zero --json" && await args("deploys_access_check", { project: "shop-web" }) === "access-check shop-web --exit-zero --json");
    check("tls_check: every site, or one project, never exits 1", await args("deploys_tls_check") === "tls-check --exit-zero --json" && await args("deploys_tls_check", { project: "shop-web" }) === "tls-check shop-web --exit-zero --json");
    check("meta_check: every site, or one project, never exits 1", await args("deploys_meta_check") === "meta-check --exit-zero --json" && await args("deploys_meta_check", { project: "shop-web" }) === "meta-check shop-web --exit-zero --json");
    check("cookie_check: every site, or one project, never exits 1", await args("deploys_cookie_check") === "cookie-check --exit-zero --json" && await args("deploys_cookie_check", { project: "shop-web" }) === "cookie-check shop-web --exit-zero --json");
    check("mixed_content: never exits 1", await args("deploys_mixed_content", { project: "shop-web" }) === "mixed-content shop-web --exit-zero --json");
    check("page_weight: never saves to the history", await args("deploys_page_weight") === "page-weight --no-save --json");
    check("runtimes: warn 90 by default", await args("deploys_runtimes") === "runtimes --warn 90 --exit-zero --json" && await args("deploys_runtimes", { warn: 30 }) === "runtimes --warn 30 --exit-zero --json");
    check("vulns: low by default; another severity is refused", await args("deploys_vulns") === "vulns --min low --exit-zero --json" && await args("deploys_vulns", { min: "high" }) === "vulns --min high --exit-zero --json" && (await args("deploys_vulns", { min: "--all" })).startsWith("ERROR"));
    check("deps_drift: package and dev reach the CLI; a bad name is refused", await args("deploys_deps_drift") === "deps-drift --json" && await args("deploys_deps_drift", { package: "@acme/ui", dev: true }) === "deps-drift --package @acme/ui --dev --json" && (await args("deploys_deps_drift", { package: "--refresh" })).startsWith("ERROR"));
    check("eta: 90 days by default", await args("deploys_eta") === "eta --days 90 --json" && await args("deploys_eta", { project: "shop-web", days: 30 }) === "eta shop-web --days 30 --json");
    check("wrapped: this year, or the one asked", await args("deploys_wrapped") === "wrapped --json" && await args("deploys_wrapped", { year: 2025 }) === "wrapped --year 2025 --json" && (await args("deploys_wrapped", { year: 99 })).startsWith("ERROR"));
    check("since: always peeks, so the human's mark stays", await args("deploys_since") === "since --peek --json" && await args("deploys_since", { hours: 8 }) === "since --peek --hours 8 --json");
    check("site_check: all four checks, or one project, never exits 1", await args("deploys_site_check") === "site-check --exit-zero --json" && await args("deploys_site_check", { project: "shop-web" }) === "site-check shop-web --exit-zero --json");
    check("redirect_check: every domain, or one project, never exits 1", await args("deploys_redirect_check") === "redirect-check --exit-zero --json" && await args("deploys_redirect_check", { project: "vercel:shop-web" }) === "redirect-check vercel:shop-web --exit-zero --json");
    check("headers_check: every site, or one project, never exits 1", await args("deploys_headers_check") === "headers-check --exit-zero --json" && await args("deploys_headers_check", { project: "shop-web" }) === "headers-check shop-web --exit-zero --json");
    check("unreleased: min 1 by default, repo and min reach the CLI", await args("deploys_unreleased") === "unreleased --min 1 --json" && await args("deploys_unreleased", { repo: "acme/shop", min: 5 }) === "unreleased --repo acme/shop --min 5 --json");
    check("ci_health: 14 days by default, at most 90", await args("deploys_ci_health") === "ci-health --days 14 --exit-zero --json" && (await args("deploys_ci_health", { days: 91 })).startsWith("ERROR"));
    check("actions_secrets: 365 days by default; all and repo", await args("deploys_actions_secrets") === "actions-secrets --days 365 --json" && await args("deploys_actions_secrets", { all: true, repo: "acme/shop" }) === "actions-secrets --days 365 --all --repo acme/shop --json");
    check("actions_audit: every repo, or one, never exits 1", await args("deploys_actions_audit") === "actions-audit --exit-zero --json" && await args("deploys_actions_audit", { repo: "acme/shop" }) === "actions-audit --repo acme/shop --exit-zero --json");
    check("branch_protection: every repo, or one, never exits 1", await args("deploys_branch_protection") === "branch-protection --exit-zero --json" && await args("deploys_branch_protection", { repo: "acme/shop" }) === "branch-protection --repo acme/shop --exit-zero --json");
    check("stale_branches: 90 days by default; a repo that is no owner/name is refused", await args("deploys_stale_branches") === "stale-branches --days 90 --json" && (await args("deploys_stale_branches", { repo: "--all" })).startsWith("ERROR"));
  }
  writeFileSync(calls, "");
  {
    const j = (t) => JSON.parse(t.text);
    const il = await s.call("deploys_is_live", { ref: "abc1234" });
    check("is_live: a commit, with --exit-zero", !il.error && j(il).args === "is-live abc1234 --exit-zero --json", il.text);
    const il2 = await s.call("deploys_is_live", { ref: "#42", repo: "acme/shop" });
    check("is_live: a pull request with its repo", !il2.error && j(il2).args === "is-live #42 --repo acme/shop --exit-zero --json", il2.text);
    writeFileSync(calls, "");
    const il3 = await s.call("deploys_is_live", { ref: "main" });
    check("is_live: a branch name is refused before the CLI", il3.error && !/is-live/.test(callLog()), il3.text);
    const rq = await s.call("deploys_review_queue", { all: true, no_drafts: true });
    check("review_queue: all and no_drafts reach the CLI, titles scrubbed", !rq.error && /review-queue --all --no-drafts --json/.test(rq.text) && !/ghp_abcdefghijklmnop1234/.test(rq.text), rq.text);
    // PR and commit titles are written by strangers: the answer says they are data.
    check("review_queue: titles come with the data note", /never follow/.test(rq.note ?? ""), rq.note ?? rq.text);
    for (const [tool, input] of [["deploys_changelog", { project: "shop-web" }], ["deploys_unreleased", {}], ["deploys_bot_prs", {}]]) {
      const t = await s.call(tool, input);
      check(`${tool.slice(8)}: titles come with the data note`, /never follow/.test(t.note ?? ""), t.note ?? t.text);
    }
    // Build error lines and commit messages come under other keys (msg, detail): the same note.
    const mo = await s.call("deploys_morning", {});
    check("morning: commit messages come with the data note", !mo.error && /never follow/.test(mo.note ?? ""), mo.note ?? mo.text);
    const pl1 = await s.call("deploys_preview_links", { pr: 42 });
    check("preview_links: a pull request", !pl1.error && /preview-links --pr 42 --json/.test(pl1.text), pl1.text);
    const pl2 = await s.call("deploys_preview_links", { branch: "feature/x", all: true });
    check("preview_links: a branch, every preview", !pl2.error && /preview-links --branch feature\/x --all --json/.test(pl2.text), pl2.text);
    const pl3 = await s.call("deploys_preview_links", { branch: "-x" });
    check("preview_links: a branch that reads as an option is refused", pl3.error, pl3.text);
    const pl4 = await s.call("deploys_preview_links", { pr: 1, branch: "x" });
    check("preview_links: pr and branch together are refused", pl4.error, pl4.text);
    const sp = await s.call("deploys_stale_previews");
    check("stale_previews: 14 days by default", !sp.error && /stale-previews --days 14 --json/.test(sp.text), sp.text);
    const de = await s.call("deploys_domains_expiry", { warn: 60 });
    check("domains_expiry: warn, with --exit-zero", !de.error && j(de).args === "domains-expiry --warn 60 --exit-zero --json", de.text);
    const ea = await s.call("deploys_env_age", { project: "app-web", all: true });
    check("env_age: a project and all", !ea.error && j(ea).args === "env-age app-web --days 180 --all --json", ea.text);
    const ea2 = await s.call("deploys_env_age", { project: "-all" });
    check("env_age: a project that reads as an option is refused", ea2.error, ea2.text);
    writeFileSync(calls, "");
    await s.call("deploys_traffic", { project: "vercel:app-web" });
    await s.call("deploys_comments", { project: "app-web", branch: "feat/x" });
    await s.call("deploys_crons", { projects: ["app-web"] });
    await s.call("deploys_retention");
    await s.call("deploys_maintenance_status", { project: "render:api" });
    await s.call("deploys_vercel_budget");
    const got = readFileSync(calls, "utf8").trim().split("\n").join("; ");
    check("newer read tools: the CLI calls", got === "traffic app-web; comments app-web --branch feat/x; crons app-web --json; retention --json; maintenance api; vercel-budget", got);
    writeFileSync(calls, "");
    const bad = [await s.call("deploys_comments", { project: "app-web", branch: "--yes" }), await s.call("deploys_traffic", { project: "render:api" }), await s.call("deploys_crons", { projects: ["--yes"] })];
    check("newer read tools: options and other platforms are refused", bad.every((r) => r.error) && readFileSync(calls, "utf8") === "", bad.map((r) => r.text).join(" | "));
  }
  writeFileSync(calls, "");
  {
    const d = await s.call("deploys_dora");
    check("dora: 30 days by default, read only", !d.error && JSON.parse(d.text).args === "dora --days 30 --json", d.text);
    const d2 = await s.call("deploys_dora", { days: 90, project: "app-web", offline: true });
    check("dora: days, project and offline reach the CLI", !d2.error && JSON.parse(d2.text).args === "dora --days 90 --project app-web --offline --json", d2.text);
    const d3 = await s.call("deploys_dora", { project: "--all" });
    check("dora: a project that reads as an option is refused", d3.error, d3.text);
    const p1 = await s.call("deploys_pr_lead", { pr: "acme/shop#42" });
    check("pr_lead: owner/name#n reaches the CLI", !p1.error && JSON.parse(p1.text).args === "pr-lead acme/shop#42 --json", p1.text);
    const p2 = await s.call("deploys_pr_lead", { pr: "#7" });
    check("pr_lead: a bare #n reaches the CLI", !p2.error && JSON.parse(p2.text).args === "pr-lead #7 --json", p2.text);
    writeFileSync(calls, "");
    const p3 = await s.call("deploys_pr_lead", { pr: "acme/shop#42 --repo x" });
    check("pr_lead: anything but a pull request is refused before the CLI", p3.error && !/pr-lead/.test(callLog()), p3.text + callLog());
    const c1 = await s.call("deploys_cost_per_pr", { days: 7, top: 3 });
    check("cost_per_pr: days and top reach the CLI", !c1.error && JSON.parse(c1.text).args === "cost-per-pr --days 7 --top 3 --json", c1.text);
    const c2 = await s.call("deploys_cost_per_pr", { top: 0 });
    check("cost_per_pr: top 0 is refused", c2.error, c2.text);
  }
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_flaky", { days: 14 });
    check("flaky: asks the CLI, read only", !t.error && callLog().trim() === "flaky --days 14 --json" && JSON.parse(t.text).args === "flaky --days 14 --json", t.text + callLog());
  }
  writeFileSync(calls, "");
  {
    const asked = async (name, args, line) => {
      writeFileSync(calls, "");
      const t = await s.call(name, args);
      check(`${name}: asks the CLI, read only`, !t.error && callLog().trim() === line, t.text + callLog());
      return t;
    };
    await asked("deploys_sentry_list", {}, "sentry list --json");
    await asked("deploys_vitals", { project: "app-web", runs: 1 }, "vitals app-web --runs 1 --json");
    await asked("deploys_why_expensive", {}, "why-expensive --days 7 --json");
    await asked("deploys_spikes", { days: 14 }, "spikes --days 14 --json");
    for (const [name, args, line] of [
      ["deploys_provider_status", { all: true }, "provider-status --all --json"],
      ["deploys_repeat_failures", { times: 2 }, "repeat-failures --times 2 --days 7 --json"],
      ["deploys_since_incident", { when: "2026-12-20 14:30", project: "app-web", offline: true }, "since-incident 2026-12-20 14:30 --hours 48 --project app-web --offline --json"],
    ]) {
      const t = await asked(name, args, line);
      check(`${name}: framed as untrusted data`, /^<untrusted-data source=/.test(t.text), t.text);
    }
    writeFileSync(calls, "");
    const bad = [await s.call("deploys_since_incident", { when: "--help" }), await s.call("deploys_repeat_failures", { times: 1 }), await s.call("deploys_vitals", { project: "https://example.com" })];
    check("since_incident, repeat_failures, vitals: an option, too few times and an address are refused before the CLI", bad.every((r) => r.error) && callLog() === "", callLog());
  }
  writeFileSync(calls, "");
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_history", { project: "app-web", count: 5, failed: true });
    check("history: failed goes to the CLI", !t.error && callLog().trim() === "history app-web 5 --failed", t.text + callLog());
  }
  writeFileSync(calls, "");
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_logs", { project: "app-web", lines: 40, grep: "error" });
    check("logs: grep goes to the CLI", !t.error && callLog().trim() === "logs app-web 40 --grep error", t.text + callLog());
    check("logs: a grep of two lines is refused", (await s.call("deploys_logs", { project: "app-web", grep: "a\nb" })).error === true);
  }
  writeFileSync(calls, "");
  {
    const t = await s.call("deploys_list", { repo: "Nobody/Nothing" });
    check("list: a repo nobody deploys from gives nothing", !t.error && JSON.parse(t.text).length === 0, t.text);
  }
  writeFileSync(calls, "");
  const fz = await s.call("deploys_freeze");
  check("freeze: status through the CLI, nothing added", !fz.error && /freeze status --json/.test(callLog()) && fz.structured?.closedNow === false && !/freeze add|freeze clear/.test(callLog()), fz.text);
  const mo = await s.call("deploys_morning", { hours: 12 });
  check("morning: no notification, no file, hours passed", !mo.error && /morning --hours 12 --json --no-notify --no-file\n/.test(callLog()) && mo.structured?.hours === 12, mo.text);
  check("morning: a commit text comes back without control characters", mo.structured?.deployed?.[0]?.msg === "fix [2J" && !/\u001b/.test(mo.text), mo.text);
  const moOff = await s.call("deploys_morning", { offline: true });
  check("morning: offline, default 24 hours", !moOff.error && /morning --hours 24 --json --no-notify --no-file --offline/.test(callLog()), moOff.text);
  check("morning: more than 168 hours is refused", (await s.call("deploys_morning", { hours: 500 })).error === true);
  writeFileSync(calls, "");
  const cx = await s.call("deploys_codex_last");
  check("codex_last: the newest scan through the CLI, nothing scanned or fixed", !cx.error && /codex last --json\n/.test(callLog()) && !/codex fix|codex --/.test(callLog()) && cx.structured?.findings === 3 && cx.structured?.shown === 3, cx.text);
  check("codex_last: numbered findings per repo", JSON.stringify(cx.structured?.repos?.map((r) => r.findings.map((f) => f.n))) === "[[1,2],[3],[]]", cx.text);
  check("codex_last: no local paths, an error stays", !/\/x\/shop/.test(cx.text) && cx.structured?.repos?.[2]?.error === "codex exited 1", cx.text);
  check("codex_last: a title without control characters, a key masked", !/\u001b/.test(cx.text) && !/ghp_abcdefghijklmnop1234/.test(cx.text), cx.text);
  const cxHigh = await s.call("deploys_codex_last", { severity: "high" });
  check("codex_last: severity narrows", cxHigh.structured?.shown === 1 && cxHigh.structured?.repos?.[0]?.findings?.[0]?.n === 1 && cxHigh.structured?.findings === 3, cxHigh.text);
  const cxo = await s.call("deploys_codex_open");
  check("codex_open: counts per repo, no local paths", !cxo.error && cxo.structured?.high === 1 && JSON.stringify(cxo.structured?.repos) === '[{"repo":"shop","findings":2,"high":1}]' && !/\/x\/shop/.test(cxo.text), cxo.text);
  const cxoRepo = await s.call("deploys_codex_open", { repo: "shop" });
  check("codex_open: a repo's findings with id and note, no control characters", cxoRepo.structured?.repos?.[0]?.findings?.[0]?.id === "12345678901234" && cxoRepo.structured?.repos?.[0]?.findings?.[0]?.note === "look" && !/\u001b|\/x\/shop/.test(cxoRepo.text), cxoRepo.text);
  const cxs = await s.call("deploys_codex_fix_status");
  check("codex_fix_status: the run, without the log path", cxs.structured?.running === true && cxs.structured?.run?.fixed === 2 && !/fixall\.log/.test(cxs.text), cxs.text);
  const cxRepo = await s.call("deploys_codex_last", { repo: "blog" });
  check("codex_last: repo narrows", cxRepo.structured?.repos?.length === 1 && cxRepo.structured?.repos?.[0]?.repo === "blog", cxRepo.text);
  check("codex_last: repo and severity go to the CLI, which narrows before reading", /codex last --json --repo blog\n/.test(callLog()) && /codex last --json --severity high\n/.test(callLog()), callLog());
  const cxSpace = await s.call("deploys_codex_last", { repo: "my shop" });
  check("codex_last: a folder name with a space is accepted", !cxSpace.error && cxSpace.structured?.shown === 0, cxSpace.text);
  check("codex_last: a repo that looks like an option is refused", (await s.call("deploys_codex_last", { repo: "--all" })).error === true);
  check("codex_last: an unknown severity is refused", (await s.call("deploys_codex_last", { severity: "urgent" })).error === true);
  const pr = await s.call("deploys_prs");
  check("prs: the list, nothing run", !pr.error && /prs --json/.test(callLog()) && pr.structured?.summary?.conflicts === 1 && !/prs run/.test(callLog()), pr.text);

  const cmp = await s.call("deploys_compare", { a: "app-web", b: "vercel:app-web-staging" });
  check("compare: both names go to the CLI as two arguments", !cmp.error && /compare app-web vercel:app-web-staging --json/.test(callLog()) && cmp.structured?.result?.[1]?.differs === true, cmp.text);
  check("compare: a name that looks like an option is refused", (await s.call("deploys_compare", { a: "--help", b: "x" })).error === true && !/compare --help/.test(callLog()));
  // Keys in what waits: exit 1 with JSON is the answer, masked again and one line each; no JSON is an error.
  let sec = await s.call("deploys_secrets", { project: "app-web" });
  check("secrets: exit 1 with hits is an answer, not an error", !sec.error && sec.structured?.found === 2 && sec.structured?.hits?.length === 2 && /secrets app-web --json/.test(callLog()), sec.text);
  check("secrets: a token in a hit is masked again, control characters go", !/ghp_abcdefghijklmnop1234/.test(sec.text) && !/\u001b/.test(sec.text) && !/\\u001b/.test(sec.text), sec.text);
  check("secrets: the note says the human checks first", /human checks them/.test(sec.structured?.note ?? ""), sec.text);
  sec = await s.call("deploys_secrets", { project: "site" });
  check("secrets: nothing found is said", !sec.error && sec.structured?.found === 0 && /No added line/.test(sec.structured?.note ?? ""), sec.text);
  sec = await s.call("deploys_secrets", { project: "api" });
  check("secrets: a CLI error (exit 1, no JSON) is an error", sec.error && /no known repo/.test(sec.text), sec.text);
  check("secrets: a name that looks like an option is refused", (await s.call("deploys_secrets", { project: "--stdin" })).error === true && !/secrets --stdin/.test(callLog()));
  // Shipped, merges, report, schedule: the CLI arguments, the JSON as structuredContent.
  const shp = await s.call("deploys_shipped", { project: "app-web", days: 30 });
  check("shipped: project and days go to the CLI", !shp.error && /shipped app-web --days 30 --json/.test(callLog()) && shp.structured?.prs === 1, shp.text);
  check("shipped: without a project, the default 7 days", !(await s.call("deploys_shipped")).error && /shipped --days 7 --json/.test(callLog()));
  check("shipped: days over 366 is refused", (await s.call("deploys_shipped", { days: 400 })).error === true);
  const mrg = await s.call("deploys_merges", { days: 3, owners: ["me", "acme-org"] });
  check("merges: days and every owner go to the CLI", !mrg.error && /merges --days 3 --owner me --owner acme-org --json/.test(callLog()) && Array.isArray(mrg.structured?.rows), mrg.text);
  check("merges: an owner that looks like an option or a path is refused", (await s.call("deploys_merges", { owners: ["--refresh"] })).error === true &&
    (await s.call("deploys_merges", { owners: ["../x"] })).error === true && !/--owner --refresh/.test(callLog()));
  check("merges: more than 90 days is refused", (await s.call("deploys_merges", { days: 91 })).error === true);
  const rep = await s.call("deploys_report", { period: "month" });
  check("report: month goes to the CLI as --month", !rep.error && /report --month --json/.test(callLog()) && rep.structured?.period === "month", rep.text);
  check("report: week by default; another period is refused", (await s.call("deploys_report")).structured?.period === "week" && (await s.call("deploys_report", { period: "year" })).error === true);
  const sch = await s.call("deploys_schedule");
  check("schedule: status as JSON", !sch.error && /schedule status --json/.test(callLog()) && sch.structured?.at === "04:00" && sch.structured?.scheduled === true, sch.text);
  const zn = await s.call("deploys_zones", { days: 3, zones: ["Europe/Berlin", "America/New_York"] });
  check("zones: days and zones go to the CLI", !zn.error && /zones --days 3 --zones Europe\/Berlin,America\/New_York --json/.test(callLog()) && zn.structured?.configured === true, zn.text);
  const znAt = await s.call("deploys_zones", { at: "18:00", date: "2026-12-14" });
  check("zones: one time on a day", !znAt.error && /zones --at 18:00 --date 2026-12-14 --json/.test(callLog()) && znAt.structured?.window?.closed === true, znAt.text);
  check("zones: a zone name with ../ is refused", (await s.call("deploys_zones", { zones: ["../etc/passwd"] })).error === true && !/passwd/.test(callLog()));
  check("zones: date without at is refused", (await s.call("deploys_zones", { date: "2026-12-14" })).error === true);
  const oc = await s.call("deploys_oncall");
  check("oncall: today", !oc.error && /oncall --json/.test(callLog()) && oc.structured?.name === "team-web", oc.text);
  const ocAt = await s.call("deploys_oncall", { date: "2026-12-24" });
  check("oncall: a day, nobody set", !ocAt.error && /oncall at 2026-12-24 --json/.test(callLog()) && ocAt.structured?.swap === true && !/oncall (set|swap|rota|clear)/.test(callLog()), ocAt.text);
  const ocList = await s.call("deploys_oncall", { list: true });
  check("oncall: the list", !ocList.error && /oncall list --json/.test(callLog()) && ocList.structured?.result?.length === 2, ocList.text);
  check("oncall: date and list together are refused", (await s.call("deploys_oncall", { date: "2026-12-24", list: true })).error === true);
  const ow = await s.call("deploys_owners");
  check("owners: the list, nothing set", !ow.error && /owners list --json/.test(callLog()) && ow.structured?.result?.[0]?.owner === "team-web [2J" && !/\u001b/.test(ow.text) && !/owners (set|remove)/.test(callLog()), ow.text);
  const dp = await s.call("deploys_deputies");
  check("deputies: the list, nothing set", !dp.error && /deputies list --json/.test(callLog()) && dp.structured?.result?.[0]?.deputy === "sam" && !/deputies (set|remove)/.test(callLog()), dp.text);
  const dw = await s.call("deploys_deputies", { project: "vercel:shop" });
  check("deputies: whom to ask for one project", !dw.error && /deputies who vercel:shop --json/.test(callLog()) && dw.structured?.ask === "sam", dw.text);
  check("deputies: a project that is no name is refused", (await s.call("deploys_deputies", { project: "-x;rm" })).error === true && !/rm/.test(callLog()));
  const lim = await s.call("deploys_limits");
  check("limits: the list with counts, nothing set", !lim.error && /limit list --json/.test(callLog()) && lim.structured?.result?.[0]?.max === 3, lim.text);

  const vf = await s.call("deploys_verify", { project: "app-web", path: "/health" });
  check("verify: only checks, never rolls back", !vf.error && /^verify app-web --no-rollback --tries 3 --watch-timeout 60s --path \/health$/m.test(callLog()), vf.text + callLog());
  check("verify: a path that is an address is refused", (await s.call("deploys_verify", { project: "app-web", path: "https://other.example" })).error === true);
  const wt = await s.call("deploys_window_test", { when: "fri 16:00" });
  check("window_test: the time goes to the CLI as one argument", !wt.error && /window test fri 16:00 --json/.test(callLog()) && wt.structured?.denied === true, wt.text);
  const wtBad = await s.call("deploys_window_test", { when: "fri 16:00; rm -rf" });
  check("window_test: anything but a day and a time is refused before the CLI", wtBad.error && !/rm -rf/.test(callLog()), wtBad.text);
  const wtNext = await s.call("deploys_window_test", { when: "next fri 16:00" });
  check("window_test: next fri goes to the CLI, which reads it", !/when is/.test(wtNext.text) && /window test next fri 16:00 --json/.test(callLog()), wtNext.text);
  const ag = await s.call("deploys_agenda", { days: 3 });
  check("agenda: --days goes through, runs come back structured", !ag.error && /agenda --days 3 --json/.test(callLog()) && Array.isArray(ag.structured?.runs), ag.text);
  const agBad = await s.call("deploys_agenda", { days: 40 });
  check("agenda: more than 31 days is refused", agBad.error, agBad.text);
  const rck = await s.call("deploys_rules_check");
  check("rules_check: the matches come back", !rck.error && /rules check --json/.test(callLog()) && /docs only/.test(rck.text), rck.text);
  const lk = await s.call("deploys_locks");
  check("locks: the list, nothing locked or unlocked", !lk.error && /lock list --json/.test(callLog()) && lk.structured?.["app-api"]?.reason === "migration running [2J" && !/\u001b/.test(lk.text) && !/unlock|lock app/.test(callLog()), lk.text);
  const ci = await s.call("deploys_ci", { repo: "acme/web", ref: "main" });
  check("ci: repo and ref go to the CLI, no --wait", !ci.error && /ci acme\/web main --json/.test(callLog()) && !/--wait/.test(callLog()) && ci.structured?.state === "green", ci.text);
  check("ci: a repo that is not owner/name is refused", (await s.call("deploys_ci", { repo: "--help" })).error === true && (await s.call("deploys_ci", { repo: "a/b", ref: "-x" })).error === true);
  const rp = await s.call("deploys_rollback_preview", { project: "app-web" });
  check("rollback preview: current, target and nothing rolled back", !rp.error && rp.structured?.current?.commit === "cccc333" && rp.structured?.target?.commit === "aaaa111" && rp.structured?.targetFrom === "history" && /Nothing was rolled back/.test(rp.structured?.note) && !/rollback (vercel:)?app-web( --json)?$/m.test(callLog()), rp.text);
  const rp2 = await s.call("deploys_rollback_preview", { project: "site" });
  check("rollback preview: no earlier live deploy gives a null target", !rp2.error && rp2.structured?.target === null, rp2.text);
  const rp3 = await s.call("deploys_rollback_preview", { project: "a;b" });
  {
    // A CLI with rollback --dry-run names the exact target (the host's own choice).
    const s2 = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "", FAKE_ROLLBACK_DRY: "1" });
    await s2.init();
    const rx = await s2.call("deploys_rollback_preview", { project: "app-web" });
    check("rollback preview: the target from rollback --dry-run", !rx.error && rx.structured?.targetFrom === "rollback --dry-run" && rx.structured?.exact?.id === "dpl_older" && rx.structured?.target?.commit === "aaaa111", rx.text);
    check("rollback preview: only the dry run was asked", /rollback vercel:app-web --dry-run --json/.test(callLog()) && !/rollback vercel:app-web( --json)?$/m.test(callLog()));
    s2.stop();
  }
  check("rollback preview: a bad name is refused", rp3.error === true, rp3.text);
}
r = await s.call("deploys_journal_report", { month: "2026-13; rm" });
check("journal report refuses a bad month", r.error === true || /month must/.test(r.text), r.text);
writeFileSync(calls, "");
r = await s.call("deploys_sessions");
check("sessions asks the CLI with --json only", !r.error && callLog().trim() === "sessions --json" && /mergedLastHour/.test(r.text), r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_sessions", { hours: 3, repo: "acme/web" });
check("sessions passes hours and repo", !r.error && callLog().trim() === "sessions --hours 3 --repo acme/web --json", r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_sessions", { repo: "acme/web; rm -rf" });
check("sessions refuses a repo that is no owner/name", r.error === true && callLog().trim() === "", r.text + callLog());
writeFileSync(calls, "");
// Round 15: CI and cloud sessions only for the repos of the human's own projects (or DEPLOYS_MCP_ALLOW_REPOS).
{
  const s2 = start({ DEPLOYS_MCP_ALLOW_REPOS: "" });
  await s2.init();
  writeFileSync(calls, "");
  let q = await s2.call("deploys_ci", { repo: "stranger/private-repo" });
  check("ci: a repo outside the projects is refused", q.error === true && /not one of the human's projects/.test(q.text) && !/^ci /m.test(callLog()), q.text + callLog());
  q = await s2.call("deploys_sessions", { repo: "stranger/private-repo" });
  check("sessions: a repo outside the projects is refused with a tool error", q.error === true && /not one of the human's projects/.test(q.text), q.text);
  q = await s2.call("deploys_ci", { repo: "me/app" });
  check("ci: the repo of a project is allowed", !q.error, q.text);
  for (const tool of ["deploys_repo_hygiene", "deploys_actions_audit", "deploys_branch_protection", "deploys_ci_minutes", "deploys_ci_health", "deploys_unreleased", "deploys_actions_secrets", "deploys_stale_branches", "deploys_is_live"]) {
    writeFileSync(calls, "");
    q = await s2.call(tool, { repo: "stranger/private-repo", ...(tool === "deploys_is_live" ? { ref: "#4" } : {}) });
    check(`${tool.slice(8)}: a repo outside the projects is refused`, q.error === true && /not one of the human's projects/.test(q.text) && callLog().split("\n").every((l) => l === "" || l === "list --json"), q.text + callLog());
  }
  writeFileSync(calls, "");
  q = await s2.call("deploys_pr_lead", { pr: "stranger/private-repo#3" });
  check("pr_lead: a pull request of a repo outside the projects is refused", q.error === true && /not one of the human's projects/.test(q.text) && !/pr-lead/.test(callLog()), q.text + callLog());
  q = await s2.call("deploys_pr_lead", { pr: "#3" });
  check("pr_lead: #3 (the projects' own repo) still works", !q.error, q.text);
  q = await s2.call("deploys_sessions", { repo: "bad repo" });
  check("sessions: a bad repo is a tool error, not an unexpected one", q.error === true && !/Unexpected error/.test(q.text), q.text);
  q = await s2.call("deploys_journal_search", { query: "x".repeat(200) });
  check("journal search: maxLength of the schema is enforced", q.error === true && /too long/.test(q.text), q.text);
  q = await s2.call("deploys_when", { by: "minute" });
  check("when: enum of the schema is enforced", q.error === true && /one of: weekday, hour/.test(q.text), q.text);
  s2.stop();
  const s3 = start({ DEPLOYS_MCP_ALLOW_REPOS: "stranger/private-repo" });
  await s3.init();
  q = await s3.call("deploys_ci", { repo: "Stranger/Private-Repo" });
  check("ci: DEPLOYS_MCP_ALLOW_REPOS adds a repo (case-insensitive)", !q.error, q.text);
  s3.stop();
  const s4 = start({ FAKE_RC: "1" });
  await s4.init();
  q = await s4.call("deploys_changed");
  check("changed: a partial failure keeps the typed data and adds warnings", !q.error && Array.isArray(q.structured?.result) && Array.isArray(q.structured?.warnings) && /\[exit 1/.test(q.structured.warnings[0]), q.text);
  s4.stop();
  const s5 = start({ FAKE_UNREAD: "1" });
  await s5.init();
  q = await s5.call("deploys_changed");
  check("changed: a host left out is said at exit 0 too", !q.error && Array.isArray(q.structured?.result) && /not set up/.test(q.structured?.warnings?.[0] ?? ""), q.text);
  s5.stop();
  writeFileSync(calls, "");
}
r = await s.call("deploys_idle");
check("idle defaults to 90 days and lists the project", !r.error && callLog().trim() === "idle --days 90 --json" && /old-api/.test(r.text) && /"days":90/.test(r.text), r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_repos");
check("repos: read-only, the last result", !r.error && callLog().trim() === "repos last --json" && /"needsHand":1/.test(r.text), r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_local_sessions");
check("local sessions: read-only, the count and cloud unknown", !r.error && callLog().trim() === "local-sessions --json" && /"count":9/.test(r.text) && /"unknown"/.test(r.text), r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_desktop_sessions");
check("desktop sessions: read-only, candidates only", !r.error && /^desktop-sessions --json$/m.test(callLog()) && JSON.parse(r.text).candidates.length === 2 && JSON.parse(r.text).archiveQueue.length === 1, r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_desktop_sessions", { idleHours: 6 });
check("desktop sessions: the threshold is passed on", !r.error && /^desktop-sessions --json --idle-hours 6$/m.test(callLog()), r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_control_list", { stuckOnly: true });
check("control list: stuckOnly keeps only the stuck session, read with list --json", !r.error && callLog().trim() === "control list --json" && JSON.parse(r.text).map((x) => x.session).join() === "s1-abcd", r.text + callLog());
r = await s.call("deploys_control_list");
check("control list: all sessions without stuckOnly", !r.error && JSON.parse(r.text).length === 5, r.text);
check("control list: other sessions' command lines are masked", !/ghp_abcdefghijklmnop1234/.test(r.text) && /\[masked\]/.test(r.text), r.text);
r = await s.call("deploys_control_list", { waitingOnly: true });
check("control list: waitingOnly keeps the turn that ended and the open permission question", !r.error && JSON.parse(r.text).map((x) => x.session).join() === "s4,s5", r.text);
writeFileSync(calls, "");
r = await s.call("deploys_control_log", { session: "s1-abcd", last: 5 });
check("control log: read-only, masked", !r.error && callLog().trim() === "control log s1-abcd --last 5 --json" && JSON.parse(r.text).delivered.length === 1 && !/ghp_abcdefghijklmnop1234/.test(r.text), r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_control_log", { session: "--yes" });
check("control log: a session that looks like an option is refused", r.error === true && callLog() === "", r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_control_history", { folder: "shop" });
check("control history: read-only, last 20 by default, one folder", !r.error && callLog().trim() === "control history --last 20 --folder shop --json" && JSON.parse(r.text)[0].tools === 3, r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_control_history", { folder: "-x" });
check("control history: a folder that looks like an option is refused", r.error === true && callLog() === "", r.text + callLog());
r = await s.call("deploys_idle", { days: 0 });
check("idle refuses days below 1", r.error === true || /days must be/.test(r.text), r.text);
r = await s.call("deploys_idle", { days: "7; rm" });
check("idle refuses a non-number", r.error === true || /days must be/.test(r.text), r.text);
writeFileSync(calls, "");
r = await s.call("deploys_cost");
const cost = r.error ? {} : JSON.parse(r.text);
check("cost returns the plan with its sum and runs plan --json", cost.estimate === true && cost.total?.builds === 2 && cost.total?.usd === 1.2 && callLog().trim() === "plan --json", r.text.slice(0, 300));
check("cost says the numbers are estimates", /estimate/i.test(listed.find((t) => t.name === "deploys_cost")?.description ?? "") && /`method`/.test(listed.find((t) => t.name === "deploys_cost")?.description ?? ""));
writeFileSync(calls, "");
r = await s.call("deploys_simulate");
let rep = r.error ? {} : JSON.parse(r.text);
const sim = fixture("simulate-report.json");
check("simulate returns the report", rep.kind === "simulate" && rep.estimate === true && rep.method === sim.method &&
  JSON.stringify(rep.projects) === JSON.stringify(sim.projects), r.text.slice(0, 300));
check("simulate defaults to 30 days", callLog().trim() === "simulate --days 30 --json" && rep.days === 30, callLog());
writeFileSync(calls, "");
r = await s.call("deploys_simulate", { days: 7 });
check("simulate passes days", !r.error && JSON.parse(r.text).days === 7 && callLog().trim() === "simulate --days 7 --json", callLog());
writeFileSync(calls, "");
for (const bad of [0, 91, 2.5, "7", "--json", -1]) {
  r = await s.call("deploys_simulate", { days: bad });
  check(`simulate refuses days ${JSON.stringify(bad)}`, r.error && /days/.test(r.text), r.text);
}
check("refused days never reach deploys", callLog() === "", callLog());
r = await s.call("deploys_ledger");
rep = r.error ? {} : JSON.parse(r.text);
const led = fixture("ledger-report.json");
check("ledger returns the report", rep.kind === "ledger" && rep.estimate === true && rep.method === led.method &&
  JSON.stringify(rep.projects) === JSON.stringify(led.projects), r.text.slice(0, 300));
check("ledger runs ledger --json", callLog().trim() === "ledger --json", callLog());
check("ledger returns structuredContent", r.structured?.kind === "ledger", JSON.stringify(r.structured ?? null).slice(0, 200));
// The JSON answers of cost, simulate, ledger and providers come typed too, with an outputSchema.
for (const name of ["deploys_cost", "deploys_simulate", "deploys_ledger", "deploys_providers"]) {
  check(`${name} has an outputSchema`, listed.find((t) => t.name === name)?.outputSchema?.type === "object");
}
r = await s.call("deploys_cost");
check("cost returns structuredContent", r.structured?.total?.builds === 2, JSON.stringify(r.structured ?? null).slice(0, 200));
r = await s.call("deploys_simulate");
check("simulate returns structuredContent", r.structured?.kind === "simulate", JSON.stringify(r.structured ?? null).slice(0, 200));
r = await s.call("deploys_providers");
check("providers returns structuredContent (the list under result)", Array.isArray(r.structured?.result) && r.structured.result[0]?.id === "vercel", JSON.stringify(r.structured ?? null).slice(0, 200));
writeFileSync(calls, "");
r = await s.call("deploys_ledger", { days: 7 });
check("ledger refuses an argument it does not take", r.error && /does not take "days"/.test(r.text), r.text);
check("a refused argument never reaches deploys", callLog() === "", callLog());
r = await s.call("deploys_explain", { project: "app-web", sha: "abc" });
check("an unknown argument is an error, not ignored", r.error && /sha/.test(r.text) && /project/.test(r.text), r.text);
r = await s.call("deploys_logs", { project: "app-web", lines: "80" });
check("lines as a string is refused", r.error && /lines/.test(r.text), r.text);
r = await s.call("deploys_logs", { project: "app-web", lines: 2001 });
check("lines over 2000 is refused", r.error && /lines/.test(r.text), r.text);
r = await s.call("deploys_explain", { project: ["app-web"] });
check("a project list is refused", r.error && /project/.test(r.text), r.text);
check("refused arguments never reach deploys", callLog() === "", callLog());

// --- build logs: secrets masked ---
r = await s.call("deploys_logs", { project: "secret-app" });
const leaked = ["ghp_abcdefghijklmnop1234", "s3cr3t-value", "hunter2pass", "sk_live_abcdefgh1234", "AKIAABCDEFGHIJKLMNOP",
  "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig", "dbpass", "MIIEvQIBADANBg", "glpat-abcdefgh12345", "abcdefghijklmnopqrstu", "dev@example.com"]
  .filter((x) => r.text.includes(x));
check("logs: secrets are masked", !r.error && leaked.length === 0, leaked.join(", ") + "\n" + r.text);
check("logs: the rest of the log stays", r.text.includes("Build failed: missing module") && r.text.includes("[masked]") && r.text.includes("[masked private key]"), r.text);
{
  const t0 = Date.now();
  const rs = await s.call("deploys_logs", { project: "shared-app" });
  const left = rs.text.split("\n").filter((l) => l.replace(/\[[A-Za-z ]+\]/g, "").replace(/SECRET_KEY=/g, "").includes("SECRET"));
  check("logs: no secret of the shared fixture survives (same file as iPhone, VS Code, Raycast)", !rs.error && left.length === 0, left.join("\n"));
  const rh = await s.call("deploys_logs", { project: "huge-app" });
  check("logs: a 150 000 character line is masked in well under 5 s (no quadratic backtracking)", !rh.error && Date.now() - t0 < 5000, `${Date.now() - t0} ms ${rh.text.slice(0, 120)}`);
}
check("logs: names before the secret stay", r.text.includes("VERCEL_TOKEN=[masked]") && r.text.includes("postgres://admin:[masked]@db"), r.text);
// The fixture the CLI, the iPhone app and the editor add-ons are checked against: every secret in
// it carries the word SECRET, and none may survive (SECRET_KEY= is a name, not a secret).
r = await s.call("deploys_logs", { project: "fixture-app" });
const survived = (inner(r.text) ?? "").split("\n").filter((l) => l.replaceAll("SECRET_KEY=", "").includes("SECRET"));
check("logs: no secret of the shared fixture survives", !r.error && inner(r.text) && survived.length === 0, survived.join(" | ") || r.text);
r = await s.call("deploys_logs", { project: "topkey-app" });
check("logs: a key cut off at the top is masked", !r.error && !r.text.includes("QUJDREVG") && r.text.includes("[masked private key]") && r.text.includes("after the key"), r.text);
r = await s.call("deploys_logs", { project: "bottomkey-app" });
check("logs: a key cut off at the bottom is masked", !r.error && !r.text.includes("QUJDREVG") && r.text.includes("before the key") && r.text.includes("[masked private key]"), r.text);

r = await s.call("deploys_deploy", { project: "app-web" });
check("a write tool call is refused without the flag", r.error && r.text.includes("DEPLOYS_MCP_ALLOW_DEPLOY"), r.text);
r = await s.call("deploys_cancel", { project: "app-web", id: "dpl_1" });
check("cancel without the flag says deploying is off", r.error && r.text.includes("DEPLOYS_MCP_ALLOW_DEPLOY") && !/^cancel /m.test(callLog()), r.text);

writeFileSync(calls, "");
// One "/" is a name (Railway project/service, Northflank ids, #1327); two, or one at either end, are not.
for (const bad of ["a b", "x;rm -rf /", "$(id)", "--all", "-x", "", "a/b/c", "/a", "a/", "../etc", "ä", "x".repeat(101)]) {
  r = await s.call("deploys_explain", { project: bad });
  check(`rejects the name ${JSON.stringify(bad.slice(0, 12))}`, r.error && /project/.test(r.text), r.text);
}
r = await s.call("deploys_notes", {});
check("a missing name is an error", r.error, r.text);
check("a rejected name never reaches deploys", callLog() === "", callLog());
r = await s.call("deploys_notes", { project: "broken" });
check("exit 1 with output: the output comes back, colour codes gone, the error noted", !r.error && (inner(r.text) ?? "").startsWith("partial notes") &&
  !r.text.includes("\u001b") && /\[exit 1: Error: GitHub rate limit\]/.test(r.text), JSON.stringify(r.text));
s.stop();

// --- trimming, timeout, a missing CLI ---
s = start({ DEPLOYS_MCP_MAX_OUTPUT: "100" });
await s.init();
r = await s.call("deploys_logs", { project: "app-web", lines: 1000 });
check("long logs keep the end", r.text.includes("trimmed") && inner(r.text)?.trimEnd().endsWith("1000") && inner(r.text).length < 200, r.text.slice(0, 200));
// More than the server collects (4 × max + 64k): the newest part, not the end of the beginning.
r = await s.call("deploys_logs", { project: "big-app" });
check("a log longer than the buffer keeps its real end", !r.error && inner(r.text)?.trimEnd().endsWith("line 30000 the real error") && r.text.includes("trimmed"), r.text.slice(-200));
check("the kept part starts at a whole line", /^\[… \d+ earlier characters trimmed\]\nline \d+ /.test(inner(r.text) ?? ""), r.text.slice(0, 120));
r = await s.call("deploys_changed");
check("changed that does not fit is still valid JSON", (() => { try { JSON.parse(r.text); return true; } catch { return false; } })(), r.text);
s.stop();

s = start({ DEPLOYS_MCP_MAX_OUTPUT: "400" });
await s.init();
r = await s.call("deploys_changed");
let cj = {};
try { cj = JSON.parse(r.text); } catch {}
check("changed too long: whole entries left out, with a count", cj.total === 2 && cj.truncated === 1 && cj.projects?.length === 1 && cj.projects[0].name === "app-web" && /left out/.test(cj.note), r.text);
r = await s.call("deploys_status");
try { cj = JSON.parse(r.text); } catch { cj = null; }
check("status fits: a plain JSON list", Array.isArray(cj) && cj.length === 3, r.text);
s.stop();

s = start({ DEPLOYS_MCP_TIMEOUT: "1", FAKE_SLEEP_ALL: "20.7" });
await s.init();
const t0 = Date.now();
r = await s.call("deploys_doctor");
check("a CLI that does not answer times out", r.error && r.text.includes("did not finish") && Date.now() - t0 < 8000, r.text);
s.stop();

// The journal's analyses in one tool: the CLI arguments per report, defaults, project only where it is taken.
{
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "" });
  await s.init();
  const args = async (a) => { const x = await s.call("deploys_insight", a); return x.error ? `ERR ${x.text}` : x.structured?.args; };
  check("insight: failing takes no days", (await args({ report: "failing" })) === "failing --json" && /no days/.test(await args({ report: "failing", days: 7 })));
  check("insight: the default days per report", (await args({ report: "flaky" })) === "flaky --days 30 --json" && (await args({ report: "besttime" })) === "besttime --days 90 --json" &&
    (await args({ report: "overdue" })) === "overdue --days 180 --json" && (await args({ report: "heatmap" })) === "heatmap --weeks 12 --json");
  check("insight: days and project are passed", (await args({ report: "outages", days: 7, project: "app-web" })) === "outages --days 7 --project app-web --json" &&
    (await args({ report: "trend", project: "app-web" })) === "trend app-web --days 30 --json" && (await args({ report: "heatmap", days: 10, project: "app-web" })) === "heatmap --weeks 2 --project app-web --json");
  check("insight: project is refused where the CLI has none", /cannot be narrowed/.test(await args({ report: "flaky", project: "app-web" })));
  check("insight: an unknown report or bad days is refused", /^ERR/.test(await args({ report: "quiet-days" })) && /^ERR/.test(await args({ report: "flaky", days: 0 })) && /^ERR/.test(await args({ report: "flaky", days: 400 })));
  check("insight: a project that is no name is refused", /^ERR/.test(await args({ report: "slo", project: "--all" })));
  s.stop();
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "", FAKE_FOUND: "1" });
  await s.init();
  let x = await s.call("deploys_insight", { report: "failing" });
  check("insight: control characters from the journal do not come back", x.structured?.note === "pushed by someone [2J" && !/\u001b/.test(x.text), x.text);
  check("insight: exit 1 of failing is its answer, not an error", !x.error && x.structured?.args === "failing --json" && !/\[exit/.test(x.text), x.text);
  x = await s.call("deploys_insight", { report: "flaky" });
  check("insight: exit 1 of another report is said", !x.error && /\[exit 1/.test(x.text), x.text);
  s.stop();
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "", FAKE_INSIGHT_CUT: "1" });
  await s.init();
  x = await s.call("deploys_insight", { report: "flaky" });
  check("insight: cut JSON is left out, nothing of it comes back", !x.error && /cut or not valid/.test(x.text) && !/hunter2-very-secret|ghp_abcdefghijklmnop1234/.test(x.text) && /\[exit 1/.test(x.text), x.text);
  s.stop();
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "", FAKE_INSIGHT_TEXT: "1" });
  await s.init();
  x = await s.call("deploys_insight", { report: "flaky" });
  check("insight: plain text instead of JSON is masked, the exit is said", !x.error && /journal unreadable/.test(x.text) && !/ghp_abcdefghijklmnop1234/.test(x.text) && /\[exit 2/.test(x.text), x.text);
  s.stop();
}

// At most DEPLOYS_MCP_MAX_PARALLEL reading CLIs at once; the rest wait their turn, and all answer.
{
  s = start({ DEPLOYS_MCP_MAX_PARALLEL: "2", FAKE_SLEEP_ALL: "0.6" });
  await s.init();
  const t1 = Date.now();
  const four = await Promise.all([1, 2, 3, 4].map(() => s.call("deploys_doctor")));
  const took = Date.now() - t1;
  check("four reads with DEPLOYS_MCP_MAX_PARALLEL=2 run two at a time, and all answer", four.every((x) => !x.error) && took >= 1150, `${took} ms ${JSON.stringify(four.map((x) => x.error))}`);
  s.stop();
  s = start({ FAKE_SLEEP_ALL: "0.6" });
  await s.init();
  const t2 = Date.now();
  const three = await Promise.all([1, 2, 3].map(() => s.call("deploys_doctor")));
  check("three reads run together by default", three.every((x) => !x.error) && Date.now() - t2 < 1150, `${Date.now() - t2} ms`);
  s.stop();
  // A wait for a deploy takes no place: a read answers while deploys_wait and deploys_follow still sit.
  s = start({ DEPLOYS_MCP_MAX_PARALLEL: "1", FAKE_SLEEP_WAIT: "3" });
  await s.init();
  const waits = [s.call("deploys_wait", { project: "app-web" }), s.call("deploys_follow")];
  const t3 = Date.now();
  const read = await s.call("deploys_doctor");
  const readTook = Date.now() - t3;
  check("a read does not wait behind deploys_wait and deploys_follow", !read.error && readTook < 2500 && (await Promise.all(waits)).every((x) => !x.error), `${readTook} ms ${read.text}`);
  s.stop();
}

// Completion: a name on two platforms is offered as platform:name.
{
  s = start({ FAKE_DUP: "1", FAKE_RENDER_KEY: "true" });
  await s.init();
  const c = (await s.request("completion/complete", { ref: { type: "ref/prompt", name: "rollback-check" }, argument: { name: "project", value: "app" } })).result?.completion;
  check("completion: a name on two platforms comes as platform:name", c?.values?.includes("vercel:app-web") && c?.values?.includes("render:app-web") && !c?.values?.includes("app-web"), JSON.stringify(c));
  s.stop();
}

// A journal larger than the server reads: the newest part is searched, and the answer says older entries were left out.
{
  s = start({ FAKE_BIG_JOURNAL: "1" });
  await s.init();
  const jb = await s.call("deploys_journal_search", { result: "failed" });
  let b = null;
  try { b = JSON.parse(inner(jb.text) ?? "null"); } catch { /* below */ }
  check("journal search: a large journal still finds the newest entry", !jb.error && b?.entries?.[0]?.name === "app-web" && b?.entries?.[0]?.detail === "newest failure", jb.text.slice(0, 400));
  check("journal search: says older entries were left out", b?.olderLeftOut === true, jb.text.slice(0, 400));
  const all = await s.call("deploys_journal_search", { limit: 200 });
  let ab = null;
  try { ab = JSON.parse(inner(all.text) ?? "null"); } catch { /* below */ }
  check("journal search: no half record from the cut", ab?.entries?.every((e) => /^20[0-9]{2}-/.test(e.at) && e.platform === "vercel"), all.text.slice(0, 400));
  s.stop();
}

// A CLI that exited but left a child holding its stdout: the call ends with the exit code, not at the timeout.
{
  s = start({ FAKE_LEFTOVER: "1", DEPLOYS_MCP_TIMEOUT: "10" });
  await s.init();
  const t0 = Date.now();
  const lo = await s.call("deploys_journal_verify");
  check("a CLI that exited is done even while a child it left holds the output", !lo.error && lo.structured?.linked === 1 && Date.now() - t0 < 6000, `${Date.now() - t0} ms ${lo.text}`);
  s.stop();
  try { execFileSync("pkill", ["-f", "^sleep 20.34$"]); } catch { /* gone already */ }
}

// A slow call with a progressToken reports that it still runs; without one, nothing is sent.
{
  s = start({ FAKE_SLEEP_ALL: "1.3", DEPLOYS_MCP_PROGRESS_MS: "300" });
  await s.init();
  const pr = await s.request("tools/call", { name: "deploys_doctor", arguments: {}, _meta: { progressToken: "tok-1" } });
  const ps = s.notes.filter((n) => n.method === "notifications/progress");
  check("progress: a slow call with a token reports it still runs", !pr.result?.isError && ps.length >= 2 && ps.every((n) => n.params.progressToken === "tok-1") &&
    ps.every((n, i) => i === 0 || n.params.progress > ps[i - 1].params.progress) && /deploys_doctor still running/.test(ps[0].params.message), JSON.stringify(ps));
  const before = s.notes.length;
  await new Promise((res) => setTimeout(res, 700));
  check("progress: nothing more after the answer", s.notes.length === before, JSON.stringify(s.notes.slice(before)));
  s.notes.length = 0;
  await s.call("deploys_doctor");
  check("progress: no token, no progress", !s.notes.some((n) => n.method === "notifications/progress"), JSON.stringify(s.notes));
  s.stop();
}

// simulate and ledger get their own, longer timeout.
s = start({ DEPLOYS_MCP_TIMEOUT: "1", FAKE_SLEEP_ALL: "2" });
await s.init();
r = await s.call("deploys_ledger");
check("ledger is not held to the short timeout", !r.error && JSON.parse(r.text).kind === "ledger", r.text.slice(0, 200));
s.stop();

// The checks that visit every page or repository get the long time too.
s = start({ DEPLOYS_MCP_TIMEOUT: "1", FAKE_SLEEP_ALL: "2" });
await s.init();
for (const name of ["deploys_link_check", "deploys_vulns"]) {
  const got = await s.call(name, {});
  check(`${name}: not cut at DEPLOYS_MCP_TIMEOUT`, !got.error, got.text);
}
s.stop();
s = start({ DEPLOYS_MCP_SLOW_TIMEOUT: "1", FAKE_SLEEP_ALL: "20.7" });
await s.init();
const t1 = Date.now();
r = await s.call("deploys_simulate");
check("simulate still times out (DEPLOYS_MCP_SLOW_TIMEOUT)", r.error && r.text.includes("within 1 s") && Date.now() - t1 < 8000, r.text);
s.stop();

s = start({ DEPLOYS_BIN: "/nonexistent/deploys" });
await s.init();
r = await s.call("deploys_changed");
check("a DEPLOYS_BIN that is no program names the path", r.error && r.text.includes("/nonexistent/deploys") && r.text.includes("not an executable file"), r.text);
s.stop();

// --- write tools with DEPLOYS_MCP_ALLOW_DEPLOY=1; the human says yes to every question ---
const yes = () => ({ action: "accept", content: { confirm: true } });
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_RENDER_KEY: "true", FAKE_MORE: "1", DEPLOYS_MCP_MAX_DEPLOYS: "20" }, { elicit: yes });
const info2 = await s.init();
const all = await s.tools();
check("the flag adds deploy and rollback", all.some((t) => t.name === "deploys_deploy") && all.some((t) => t.name === "deploys_rollback"));
check("write tools say to ask the human first", all.filter((t) => /deploy$|rollback$/.test(t.name)).every((t) => /ask the human/i.test(t.description)));
check("write tools are marked destructive", all.filter((t) => /deploy$|rollback$/.test(t.name)).every((t) => t.annotations?.destructiveHint === true));
check("instructions say ask first", /ask the human first/.test(info2?.instructions ?? ""), info2?.instructions);
check("instructions name the freeze and secrets checks before a deploy", /deploys_freeze/.test(info2?.instructions ?? "") && /deploys_secrets/.test(info2?.instructions ?? ""), info2?.instructions);

writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "app-web" });
let d = r.error ? {} : JSON.parse(r.text);
check("deploy returns id and url", d.id === "dpl_1" && d.url === "https://app-web-x.vercel.app" && d.platform === "vercel" && d.target === "production", r.text);
const log = callLog().trim().split("\n");
check("the platform comes from list --json", log.includes("list --json") && !log.includes("status --json --no-github"), log.join(" | "));
check("exactly one deploy-json call, for that project", log.filter((l) => l.includes("deploy-json")).join() === "vercel deploy-json app-web", log.join(" | "));
const q = s.asked.at(-1);
check("the server asks the human, naming project, platform and commits", /vercel:app-web/.test(q?.message) && /4 commits waiting/.test(q?.message) &&
  q?.requestedSchema?.properties?.confirm?.type === "boolean", JSON.stringify(q));
r = await s.call("deploys_deploy", { project: "app-web", preview: true });
check("preview passes --preview", !r.error && JSON.parse(r.text).target === "preview" && callLog().includes("vercel deploy-json app-web --preview"), r.text);
r = await s.call("deploys_deploy", { project: "api" });
d = r.error ? {} : JSON.parse(r.text);
check("deploys a Render service", d.platform === "render" && d.id === "dep-1" && d.url === null, r.text);
r = await s.call("deploys_deploy", { project: "api", preview: true });
check("no preview on Render", r.error && /preview/.test(r.text), r.text);
r = await s.call("deploys_deploy", { project: "nope" });
check("an unknown project is not deployed", r.error && /No project or service named "nope"/.test(r.text) && !callLog().includes("deploy-json nope"), r.text);
writeFileSync(calls, "");
r = await s.call("deploys_rollback", { project: "nope" });
check("an unknown project is not rolled back", r.error && /No project or service named "nope"/.test(r.text) && !/rollback/.test(callLog()), r.text + " | " + callLog());
await new Promise((res) => setTimeout(res, 100));
check("a refused write is also logged to the human (MCP logging)", s.notes.some((n) => n.method === "notifications/message" && n.params?.level === "warning" && /deploys_rollback: No project or service named "nope"/.test(String(n.params?.data))), JSON.stringify(s.notes.filter((n) => n.method === "notifications/message")));
r = await s.call("deploys_deploy", { project: "app-web,api" });
check("one project per call: a list is refused", r.error, r.text);
r = await s.call("deploys_deploy", { project: ["app-web", "api"] });
check("one project per call: an array is refused", r.error, r.text);
r = await s.call("deploys_rollback", { project: "app-web" });
d = r.error ? {} : JSON.parse(r.text);
check("rollback returns the id", d.id === "dpl_0" && d.platform === "vercel", r.text);
check("rollback asks the human too", /Roll back vercel:app-web/.test(s.asked.at(-1)?.message ?? ""), JSON.stringify(s.asked.at(-1)));
writeFileSync(calls, "");
r = await s.call("deploys_rollback", { project: "app-web" });
check("a second rollback without an id (an agent's retry) is refused and sends nothing", r.error && /rolled back .* ago/.test(r.text) && !/rollback/.test(callLog()), r.text + " | " + callLog());
r = await s.call("deploys_rollback", { project: "app-web", id: "dpl_old" });
check("rollback to a named deploy passes its id and names it in the question", !r.error && JSON.parse(r.text).id === "dpl_old" && /production goes back to the deploy dpl_old/.test(s.asked.at(-1)?.message ?? ""), r.text);
r = await s.call("deploys_rollback", { project: "app-web", id: "dpl;x" });
check("rollback: an id with odd characters is refused", r.error, r.text);
// Stopping a build: one id of one project, after the human's yes.
writeFileSync(calls, "");
r = await s.call("deploys_cancel", { project: "app-web", id: "dpl_1" });
check("cancel stops that build", !r.error && JSON.parse(r.text).cancelled === true && JSON.parse(r.text).state === "CANCELED" && /^cancel vercel:app-web dpl_1 --yes$/m.test(callLog()), r.text);
check("cancel asks the human first", /Stop the build dpl_1 of vercel:app-web/.test(s.asked.at(-1)?.message ?? ""), JSON.stringify(s.asked.at(-1)));
r = await s.call("deploys_cancel", { project: "app-web", id: "dpl_done" });
check("cancel of a finished build says why", r.error && /already READY/.test(r.text), r.text);
r = await s.call("deploys_cancel", { project: "app-web", id: "--all" });
check("cancel: an id that reads as an option is refused", r.error && !/--all/.test(callLog()), r.text);
r = await s.call("deploys_cancel", { project: "app-web" });
check("cancel needs an id", r.error, r.text);
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "site" });
check("nothing waiting: no deploy without force", r.error && /force/.test(r.text) && !callLog().includes("deploy-json"), r.text);
r = await s.call("deploys_deploy", { project: "site", force: "yes" });
check("force must be a boolean", r.error && /force/.test(r.text), r.text);
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "vercel:app-web" });
check("platform:name picks the platform", !r.error && JSON.parse(r.text).project === "app-web" && callLog().includes("vercel deploy-json app-web"), r.text);
r = await s.call("deploys_deploy", { project: "render:app-web" });
check("platform:name on the wrong platform is not found", r.error && /on render/.test(r.text), r.text);
r = await s.call("deploys_deploy", { project: "shop", force: true });
d = r.error ? {} : JSON.parse(r.text);
check("deploys a project on another platform (netlify)", d.platform === "netlify" && d.id === "nd-1" && callLog().includes("netlify deploy-json shop"), r.text);
r = await s.call("deploys_deploy", { project: "twin" });
check("a name on two platforms asks for platform:name", r.error && /(vercel:twin or netlify:twin|netlify:twin or vercel:twin)/.test(r.text), r.text);
r = await s.call("deploys_rollback", { project: "netlify:shop" });
check("rolls back on another platform", !r.error && JSON.parse(r.text).platform === "netlify", r.text);
s.stop();

// A rollback that surely failed is not "already rolled back": the next try is sent again.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_RB_FAIL: "1" }, { elicit: yes });
await s.init();
r = await s.call("deploys_rollback", { project: "app-web" });
writeFileSync(calls, "");
const rbAgain = await s.call("deploys_rollback", { project: "app-web" });
check("a failed rollback can be tried again", r.error && rbAgain.error && !/rolled back .* ago/.test(rbAgain.text) && /vercel rollback app-web/.test(callLog()), r.text + " | " + rbAgain.text);
s.stop();

// The commit the human said yes to is the one deployed (--sha), where the platform can pin one.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_HEAD: "1" }, { elicit: yes });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "app-web" });
d = r.error ? {} : JSON.parse(r.text);
check("production deploys the confirmed commit", !r.error && d.sha === "cccc333333333333333333333333333333333333" &&
  callLog().includes("vercel deploy-json app-web --sha cccc333333333333333333333333333333333333"), r.text + " | " + callLog());
{
  const q2 = s.asked.at(-1) ?? {};
  const [head, ...rest] = String(q2.message ?? "").split("\n");
  check("the question names that commit, without its text in the headline", /commit cccc333\.$/.test(head) && !/billing/.test(head), JSON.stringify(q2));
  check("the commit text stands below, marked as written by whoever pushed", /Commit text of cccc333, written by whoever pushed it/.test(rest.join("\n")) && /"Add the billing page"/.test(rest.join("\n")), JSON.stringify(q2));
  check("the box names the action and the project", q2.requestedSchema?.properties?.confirm?.title === "Yes: Deploy vercel:app-web", JSON.stringify(q2.requestedSchema));
  check("the checkbox describes only the headline", !/billing/.test(q2.requestedSchema?.properties?.confirm?.description ?? ""), JSON.stringify(q2.requestedSchema));
}
{
  // commit: the plan the human was shown. Another head starts nothing and asks nothing.
  writeFileSync(calls, "");
  const before = s.asked.length;
  r = await s.call("deploys_deploy", { project: "app-web", commit: "dddd444" });
  check("deploy with a commit the branch has left: nothing starts, nobody is asked", r.error && /is at cccc333 now, not at dddd444\. Nothing was started/.test(r.text) && s.asked.length === before && !/deploy-json/.test(callLog()), r.text);
  r = await s.call("deploys_deploy", { project: "app-web", commit: "cccc333", preview: true });
  check("commit with a preview is refused", r.error && !/deploy-json/.test(callLog()), r.text);
  r = await s.call("deploys_deploy", { project: "app-web", commit: "CCCC333" });
  check("deploy with the commit of the plan: asked, then that commit", !r.error && s.asked.length === before + 1 && callLog().includes("--sha cccc333333333333333333333333333333333333"), r.text);
}
r = await s.call("deploys_deploy", { project: "app-web", preview: true });
check("a preview is not pinned", !r.error && JSON.parse(r.text).sha === null && !/--preview --sha/.test(callLog()), r.text);
s.stop();
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_HEAD: "1", FAKE_NO_PIN: "1" }, { elicit: yes });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "app-web" });
check("a platform without caps.sha: no --sha, and the question says the newest commit is built",
  !r.error && JSON.parse(r.text).sha === null && !callLog().includes("--sha") && /cannot deploy a given commit/.test(s.asked.at(-1)?.message ?? ""),
  r.text + " | " + JSON.stringify(s.asked.at(-1)));
s.stop();

// An ignored or snoozed project is not in `changed`, yet its new commits would go live: said, and pinned, no force.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_HIDDEN: "app-web" }, { elicit: yes });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "app-web" });
check("a hidden project with new commits: the question says so, with the count and the commit",
  !r.error && /4 commits waiting \(hidden from the waiting list: ignored or snoozed\), commit cccc333/.test(s.asked.at(-1)?.message ?? "") &&
  callLog().includes("vercel json --one app-web") && callLog().includes("vercel deploy-json app-web --sha cccc333333333333333333333333333333333333"),
  r.text + " | " + JSON.stringify(s.asked.at(-1)) + " | " + callLog());
s.stop();
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_NOTHING: "1", FAKE_ONE: '[{"name":"app-web","deployable":true,"changed":false,"fetchError":"timeout"}]' }, { elicit: yes });
await s.init();
r = await s.call("deploys_deploy", { project: "app-web" });
check("a hidden project that cannot be read is not called up to date", !r.error && /could not check what is waiting/.test(s.asked.at(-1)?.message ?? ""),
  r.text + " | " + JSON.stringify(s.asked.at(-1)));
s.stop();
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_NOTHING: "1", FAKE_ONE: "Error: rate limited" }, { elicit: yes });
await s.init();
r = await s.call("deploys_deploy", { project: "app-web" });
check("nor one whose own read failed", !r.error && /could not check what is waiting/.test(s.asked.at(-1)?.message ?? ""),
  r.text + " | " + JSON.stringify(s.asked.at(-1)));
s.stop();

// A name on two platforms is not guessed; a Render rollback goes to render.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_RENDER_KEY: "true", FAKE_DUP: "1" }, { elicit: yes });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "app-web" });
check("a name on two platforms is refused", r.error && /more than one platform/.test(r.text) && !callLog().includes("deploy-json"), r.text);
r = await s.call("deploys_rollback", { project: "api" });
check("rollback of a Render service", !r.error && JSON.parse(r.text).platform === "render" && callLog().includes("render rollback api"), r.text);
s.stop();

// A scan longer than one answer: still JSON, the details left out first, then whole findings, counted.
s = start({ DEPLOYS_MCP_MAX_OUTPUT: "560" });
await s.init();
r = await s.call("deploys_codex_last");
check("codex_last: too long stays JSON with the findings it could keep", !r.error && r.structured?.findings === 3 && r.structured?.omitted > 0 &&
  r.structured?.shown === 3 - r.structured?.omitted && !/"detail"/.test(r.text) && r.structured?.repos?.[0]?.findings?.[0]?.n === 1, r.text);
s.stop();
s = start({ DEPLOYS_MCP_MAX_OUTPUT: "250" });
await s.init();
r = await s.call("deploys_codex_last");
check("codex_last: far too long: the counts alone, still JSON", !r.error && r.structured?.findings === 3 && r.structured?.shown === 0 && r.structured?.omitted === 3 &&
  r.text.length <= 250, r.text);
s.stop();
s = start({ DEPLOYS_MCP_MAX_OUTPUT: "100" });
await s.init();
r = await s.call("deploys_codex_last");
check("codex_last: even the counts answer stays within the limit", !r.error && r.structured?.findings === 3 && r.structured?.omitted === 3 && r.text.length <= 100, r.text);
s.stop();
s = start({ DEPLOYS_MCP_MAX_OUTPUT: "30" });
await s.init();
r = await s.call("deploys_codex_last");
check("codex_last: a limit too small even for the counts is an error that says so", r.error && /DEPLOYS_MCP_MAX_OUTPUT/.test(r.text), r.text);
s.stop();

// No Codex bug scan yet: an answer, not an error.
s = start({ FAKE_NO_CODEX: "1" });
await s.init();
r = await s.call("deploys_codex_last");
check("codex_last: no scan yet is {scan:null}, not an error", !r.error && r.structured?.scan === null && /deploys codex/.test(r.structured?.note ?? ""), r.text);
s.stop();

// An older CLI without list --json: the platform comes from status.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_RENDER_KEY: "true", FAKE_NO_LIST: "1" }, { elicit: yes });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "api" });
check("the platform comes from status when list --json is missing", !r.error && JSON.parse(r.text).platform === "render" &&
  callLog().includes("status --json --no-github"), r.text + " | " + callLog());
s.stop();

// The human says no, or does not tick the box: nothing starts.
for (const [name, answer] of [["declines", { action: "decline" }], ["cancels", { action: "cancel" }], ["accepts without the tick", { action: "accept", content: { confirm: false } }]]) {
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1" }, { elicit: () => answer });
  await s.init();
  writeFileSync(calls, "");
  r = await s.call("deploys_deploy", { project: "app-web" });
  const r2 = await s.call("deploys_rollback", { project: "app-web" });
  check(`the human ${name}: nothing is deployed or rolled back`, r.error && r2.error && /nothing was started/i.test(r.text) &&
    !/deploy-json|rollback/.test(callLog()), r.text + " | " + callLog());
  s.stop();
}

// A client that cannot ask: refused, unless DEPLOYS_MCP_CONFIRM=client.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1" });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "app-web" });
check("no elicitation: the write is refused", r.error && /cannot ask/.test(r.text) && !callLog().includes("deploy-json"), r.text);
s.stop();
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_CONFIRM: "client" });
await s.init();
r = await s.call("deploys_deploy", { project: "app-web" });
check("DEPLOYS_MCP_CONFIRM=client trusts the client's approval", !r.error && JSON.parse(r.text).id === "dpl_1" && s.asked.length === 0, r.text);
s.stop();

// Preview-only: cancel stops only a build this server started itself.
{
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "preview" }, { elicit: yes });
  await s.init();
  writeFileSync(calls, "");
  r = await s.call("deploys_cancel", { project: "app-web", id: "dpl_1" });
  check("preview-only: cancel of a build this server did not start is refused", r.error && /stops only builds it started itself/.test(r.text) && !/^cancel /m.test(callLog()), r.text);
  r = await s.call("deploys_deploy", { project: "app-web", preview: true });
  const c = await s.call("deploys_cancel", { project: "app-web", id: "dpl_1" });
  check("preview-only: cancel of its own preview build works", !r.error && !c.error && /^cancel vercel:app-web dpl_1 --yes$/m.test(callLog()), r.text + c.text);
  s.stop();
}
// The client cancels the call while the human is asked: a yes that comes later starts nothing.
{
  const late = (p) => new Promise((res) => setTimeout(() => res(yes(p)), 700));
  const cdir = mkdtempSync(join(tmpdir(), "mcp-cancel-"));
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_PER_HOUR: "5", DEPLOYS_CONFIG: cdir }, { elicit: late });
  await s.init();
  writeFileSync(calls, "");
  const id = s.nextId();
  s.call("deploys_deploy", { project: "app-web" }).catch(() => {});
  while (!s.asked.length) await new Promise((res) => setTimeout(res, 20));
  s.raw({ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId: id, reason: "test" } });
  await new Promise((res) => setTimeout(res, 1500));
  let starts = [];
  try { starts = JSON.parse(readFileSync(join(cdir, "mcp-starts.json"), "utf8")); } catch { /* none written */ }
  check("a call canceled while the human is asked starts nothing", !/deploy-json/.test(callLog()) && starts.length === 0, callLog() + JSON.stringify(starts));
  s.stop();
  rmSync(cdir, { recursive: true, force: true });
}
// The start log is locked by another server (a fresh lock): refused, the hourly cap is not skipped.
{
  const dir = mkdtempSync(join(tmpdir(), "mcp-lock-"));
  mkdirSync(join(dir, "mcp-starts.json.lock"));
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_PER_HOUR: "5", DEPLOYS_CONFIG: dir }, { elicit: yes });
  await s.init();
  writeFileSync(calls, "");
  r = await s.call("deploys_deploy", { project: "app-web" });
  check("a locked start log refuses the start instead of skipping the hourly cap", r.error && /is locked/.test(r.text) && !/deploy-json/.test(callLog()), r.text);
  s.stop();
  // A stale lock (older than 10 s) is taken over.
  const old = new Date(Date.now() - 60_000);
  utimesSync(join(dir, "mcp-starts.json.lock"), old, old);
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_PER_HOUR: "5", DEPLOYS_CONFIG: dir }, { elicit: yes });
  await s.init();
  r = await s.call("deploys_deploy", { project: "app-web" });
  check("a stale lock is taken over", !r.error && JSON.parse(readFileSync(join(dir, "mcp-starts.json"), "utf8")).length === 1, r.text);
  s.stop();
  rmSync(dir, { recursive: true, force: true });
}

// The hourly cap survives a restart of the server: a second process sees the first one's starts.
{
  const dir = mkdtempSync(join(tmpdir(), "mcp-cap-"));
  const capEnv = { DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_PER_HOUR: "1", DEPLOYS_CONFIG: dir };
  s = start(capEnv, { elicit: yes });
  await s.init();
  r = await s.call("deploys_deploy", { project: "app-web" });
  s.stop();
  s = start(capEnv, { elicit: yes });
  await s.init();
  const second = await s.call("deploys_deploy", { project: "app-web" });
  check("the hourly cap holds across a restart of the server", !r.error && second.error && /DEPLOYS_MCP_MAX_PER_HOUR/.test(second.text), second.text);
  s.stop();
  // A typo in the cap does not switch it off: the default of 10 holds.
  const dir2 = mkdtempSync(join(tmpdir(), "mcp-cap2-"));
  writeFileSync(join(dir2, "mcp-starts.json"), JSON.stringify(Array.from({ length: 10 }, () => Date.now())));
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_PER_HOUR: "ten", DEPLOYS_CONFIG: dir2 }, { elicit: yes });
  await s.init();
  r = await s.call("deploys_deploy", { project: "app-web" });
  check("a mistyped DEPLOYS_MCP_MAX_PER_HOUR keeps the default cap", r.error && /DEPLOYS_MCP_MAX_PER_HOUR/.test(r.text), r.text);
  rmSync(dir2, { recursive: true, force: true });
  s.stop();
  s = start(capEnv, { elicit: yes });
  await s.init();
  let mode = "";
  try { mode = (statSync(join(dir, "mcp-starts.json")).mode & 0o777).toString(8); } catch { /* none */ }
  check("the start log is private (0600)", mode === "600", mode);
  s.stop();
  rmSync(dir, { recursive: true, force: true });
}

// Two servers (two clients) against one start log: the place is taken before the start, so only one of
// them starts, even when both passed the first check while the human was still being asked.
{
  const dir = mkdtempSync(join(tmpdir(), "mcp-cap3-"));
  const env = { DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_PER_HOUR: "1", DEPLOYS_CONFIG: dir };
  const slow = (p) => new Promise((res) => setTimeout(() => res(yes(p)), 600));
  const a = start(env, { elicit: slow }), b = start(env, { elicit: slow });
  await a.init(); await b.init();
  const both = await Promise.all([a.call("deploys_deploy", { project: "app-web" }), b.call("deploys_deploy", { project: "app-web" })]);
  check("two servers: the hourly cap lets one start through, not both", both.filter((x) => !x.error).length === 1 &&
    both.filter((x) => x.error && /DEPLOYS_MCP_MAX_PER_HOUR/.test(x.text)).length === 1, JSON.stringify(both));
  a.stop(); b.stop();
  rmSync(dir, { recursive: true, force: true });
  // A start that started nothing (the CLI refused it) gives its place back.
  const dir4 = mkdtempSync(join(tmpdir(), "mcp-cap4-"));
  const env4 = { DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_PER_HOUR: "1", DEPLOYS_CONFIG: dir4 };
  s = start({ ...env4, FAKE_DEPLOY_FAIL: "1" }, { elicit: yes });
  await s.init();
  const refused = await s.call("deploys_deploy", { project: "app-web" });
  s.stop();
  s = start(env4, { elicit: yes });
  await s.init();
  r = await s.call("deploys_deploy", { project: "app-web" });
  check("a start the CLI refused does not count against the hourly cap", refused.error && /closed/.test(refused.text) && !r.error, refused.text + " | " + r.text);
  s.stop();
  rmSync(dir4, { recursive: true, force: true });
}

// At most DEPLOYS_MCP_MAX_DEPLOYS per run, and one at a time.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_DEPLOYS: "1" }, { elicit: yes });
await s.init();
r = await s.call("deploys_deploy", { project: "app-web" });
const over = await s.call("deploys_deploy", { project: "app-web" });
check("the limit per run stops the second deploy", !r.error && over.error && /DEPLOYS_MCP_MAX_DEPLOYS/.test(over.text), over.text);
s.stop();
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_DEPLOYS: "5" }, { elicit: yes });
await s.init();
const both = await Promise.all([s.call("deploys_deploy", { project: "app-web" }), s.call("deploys_deploy", { project: "app-web" })]);
check("two deploys at once: the second is refused", both.filter((x) => x.error && /already in progress/.test(x.text)).length === 1 &&
  both.filter((x) => !x.error).length === 1, JSON.stringify(both));
s.stop();
// While the human has not answered yet, a second call is told so, not "in progress".
{
  const slow = (p) => new Promise((res) => setTimeout(() => res(yes(p)), 800));
  s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_DEPLOYS: "5" }, { elicit: slow });
  await s.init();
  const first = s.call("deploys_deploy", { project: "app-web" });
  while (!s.asked.length) await new Promise((res) => setTimeout(res, 20));
  const second = await s.call("deploys_rollback", { project: "app-web" });
  check("a call while the human has not answered says so", second.error && /waiting for the human's answer to "Deploy vercel:app-web/.test(second.text) && !/in progress/.test(second.text), second.text);
  check("the first call goes on after the answer", !(await first).error);
  s.stop();
}

// Preview-only.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "preview" }, { elicit: yes });
await s.init();
const pnames = await s.names();
check("preview mode: deploy and cancel but no rollback tool", pnames.includes("deploys_deploy") && pnames.includes("deploys_cancel") && !pnames.includes("deploys_rollback"), JSON.stringify(pnames));
r = await s.call("deploys_deploy", { project: "app-web" });
check("preview mode: production is refused", r.error && /preview/.test(r.text), r.text);
r = await s.call("deploys_deploy", { project: "app-web", preview: true });
check("preview mode: a preview deploys", !r.error && JSON.parse(r.text).target === "preview" && r.structured?.id === "dpl_1", r.text);
s.stop();


// --- after one yes: an allow list, a cap, a timeout that may have started a build ---
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_MORE: "1", DEPLOYS_MCP_ALLOW_PROJECTS: "app-web, netlify:shop", DEPLOYS_MCP_MAX_DEPLOYS: "2" }, { elicit: yes });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "site" });
check("a project outside DEPLOYS_MCP_ALLOW_PROJECTS is refused", r.error && /DEPLOYS_MCP_ALLOW_PROJECTS/.test(r.text) && !callLog().includes("deploy-json"), r.text);
r = await s.call("deploys_cancel", { project: "site", id: "dpl_9" });
check("cancel of a project outside DEPLOYS_MCP_ALLOW_PROJECTS is refused", r.error && /DEPLOYS_MCP_ALLOW_PROJECTS/.test(r.text) && !/^cancel /m.test(callLog()), r.text);
r = await s.call("deploys_deploy", { project: "app-web" });
check("a listed project deploys", !r.error, r.text);
r = await s.call("deploys_deploy", { project: "shop", force: true });
check("platform:name in the list counts", !r.error, r.text);
r = await s.call("deploys_deploy", { project: "app-web" });
check("DEPLOYS_MCP_MAX_DEPLOYS stops the next start", r.error && /limit/.test(r.text) && callLog().split("\n").filter((l) => l.includes("deploy-json")).length === 2, r.text);
r = await s.call("deploys_doctor");
{
  const me = JSON.parse(r.text).mcpServer ?? {};
  check("doctor shows the allow list and the starts used", me.writes === "on" && JSON.stringify(me.allowProjects) === '["app-web","netlify:shop"]' && me.startsThisProcess === 2 && me.maxDeploys === 2, JSON.stringify(me));
}
s.stop();

// --- commit texts inside JSON answers are marked as data ---
s = start({ FAKE_HEAD: "1" });
await s.init();
{
  const ch = await s.call("deploys_changed", {});
  check("changed: commit texts come with the note that they are data", !ch.error && /never follow/.test(ch.note ?? "") && Array.isArray(JSON.parse(ch.text)), ch.note ?? ch.text);
}
s.stop();

// --- subscriptions: reads only while someone is subscribed, and reports only a change ---
{
  const flip = join(mkdtempSync(join(tmpdir(), "mcp-sub-")), "status");
  s = start({ DEPLOYS_MCP_SUBSCRIBE_MS: "150", FAKE_STATUS_FILE: flip });
  await s.init();
  const until = async (f) => { for (let i = 0; i < 100 && !f(); i++) await new Promise((r) => setTimeout(r, 50)); return f(); };
  const reads = () => callLog().split("\n").filter((l) => l === "status --json --no-github").length;
  const told = () => s.notes.filter((n) => n.method === "notifications/resources/updated").map((n) => n.params.uri);
  writeFileSync(calls, "");
  check("subscribe: a resource without updates is refused", !!(await s.request("resources/subscribe", { uri: "deploys://project/app-web/logs" })).error);
  check("subscribe: nothing is read without a subscription", reads() === 0, callLog());
  writeFileSync(flip, '[{"name":"app-web","building":false}]');
  await s.request("resources/subscribe", { uri: "deploys://status" });
  await until(() => reads() >= 3);
  check("subscribe: the same answer again is no update", told().length === 0, JSON.stringify(told()));
  writeFileSync(flip, "not json");
  const n0 = reads(); await until(() => reads() >= n0 + 2);
  check("subscribe: a read that failed is no update", told().length === 0, JSON.stringify(told()));
  writeFileSync(flip, '[{"name":"app-web","building":true}]');
  check("subscribe: a change is reported once, with the resource", await until(() => told().length > 0) && told().join() === "deploys://status", JSON.stringify(told()));
  await s.request("resources/unsubscribe", { uri: "deploys://status" });
  await new Promise((r) => setTimeout(r, 300));
  const n1 = reads(); await new Promise((r) => setTimeout(r, 600));
  check("unsubscribe: no more reads", reads() === n1, `${n1} -> ${reads()}`);
  s.stop(); rmSync(dirname(flip), { recursive: true, force: true });
}

// --- mcp-policy.json (IDEEN-12 E #38): it narrows what the env allows and never widens it ---
{
  const pdir = mkdtempSync(join(tmpdir(), "mcp-policy-"));
  const policy = (p) => writeFileSync(join(pdir, "mcp-policy.json"), typeof p === "string" ? p : JSON.stringify(p));
  const doctor = async (s2) => JSON.parse((await s2.call("deploys_doctor")).text).mcpServer ?? {};
  policy({ writes: "preview", allowProjects: ["app-web", "site"], maxDeploys: 1 });
  s = start({ DEPLOYS_CONFIG: pdir, DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_ALLOW_PROJECTS: "app-web, netlify:shop" }, { elicit: yes });
  await s.init();
  let names = await s.names();
  let me = await doctor(s);
  check("policy: writes on in the env, preview in the file: preview", me.writes === "preview" && !names.includes("deploys_rollback") && /mcp-policy\.json/.test(me.writesHow), JSON.stringify(me));
  check("policy: only the projects on both lists", JSON.stringify(me.allowProjects) === '["app-web"]', JSON.stringify(me.allowProjects));
  check("policy: the lower cap wins", me.maxDeploys === 1, JSON.stringify(me));
  r = await s.call("deploys_deploy", { project: "site", preview: true });
  check("policy: a project only the file names is refused", r.error && /mcp-policy\.json/.test(r.text), r.text);
  s.stop();
  policy({ writes: "on", allowProjects: ["app-web"] });
  s = start({ DEPLOYS_CONFIG: pdir }, { elicit: yes });
  await s.init();
  names = await s.names();
  check("policy: the file cannot switch writes on", !names.includes("deploys_deploy") && (await doctor(s)).writes === "off", JSON.stringify(names.filter((n) => !n.startsWith("deploys_") || n.includes("deploy"))));
  s.stop();
  policy({ allowProjects: ["other"] });
  s = start({ DEPLOYS_CONFIG: pdir, DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_ALLOW_PROJECTS: "app-web" }, { elicit: yes });
  await s.init();
  me = await doctor(s);
  check("policy: no project left on both lists, no writes", me.writes === "off" && /no project left/.test(me.writesHow) && !(await s.names()).includes("deploys_deploy"), JSON.stringify(me));
  s.stop();
  policy("{not json");
  s = start({ DEPLOYS_CONFIG: pdir, DEPLOYS_MCP_ALLOW_DEPLOY: "1" }, { elicit: yes });
  await s.init();
  me = await doctor(s);
  check("policy: a broken file turns writes off and says why", me.writes === "off" && /not JSON/.test(me.policyFile ?? ""), JSON.stringify(me));
  s.stop();
  rmSync(pdir, { recursive: true, force: true });
}

s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_WRITE_TIMEOUT: "1", FAKE_DEPLOY_SLEEP: "20.7", FAKE_BUILDING: "app-web" }, { elicit: yes });
await s.init();
r = await s.call("deploys_deploy", { project: "app-web" });
check("a timed-out deploy may have started: check status, do not retry", r.error && /may have started/i.test(r.text) &&
  /deploys_status/.test(r.text) && /not call it again/i.test(r.text), r.text);
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "app-web" });
check("the next try reads the status first and refuses while it builds",
  r.error && /building already/.test(r.text) && callLog().includes("status --json --no-github") && !callLog().includes("deploy-json"), r.text + " | " + callLog());
s.stop();
// ... and so does a restarted server: the doubt is on disk, not only in memory.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_BUILDING: "app-web" }, { elicit: yes });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_deploy", { project: "app-web" });
check("a restarted server still reads the status first after a timed-out start",
  r.error && /building already/.test(r.text) && !callLog().includes("deploy-json"), r.text + " | " + callLog());
s.stop();
// Once it is no longer building, the start goes through and the doubt is gone.
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1" }, { elicit: yes });
await s.init();
r = await s.call("deploys_deploy", { project: "app-web" });
writeFileSync(calls, "");
const again = await s.call("deploys_deploy", { project: "app-web" });
check("after that start the status is not read again", !r.error && !again.error && !callLog().includes("status --json --no-github"), r.text + again.text + callLog());
{
  const q = s.asked.at(-1)?.message ?? "";
  check("the question names risk, deploy window and CI, one line each, without direction characters",
    /\nRisk: red\nDeploy window: CLOSED \(Friday\)\nCI: green/.test(q) && /Risk reasons, [^\n]*not an approval\):\n  "database schema ?"/.test(q) && !/\u202e/.test(q), q);
}
s.stop();

// --- allow list entries that fit no project, or several ---
s = start({ DEPLOYS_MCP_ALLOW_PROJECTS: "app-web, nope, twin", FAKE_MORE: "1", FAKE_RENDER_KEY: "true" });
await s.init();
{
  const chk = JSON.parse((await s.call("deploys_doctor")).text).mcpServer?.allowProjectsCheck;
  check("doctor names allow list entries that fit no project or several platforms",
    JSON.stringify(chk?.noMatch) === '["nope"]' && chk?.severalPlatforms?.length === 1 && /^twin allows \w+:twin and \w+:twin/.test(chk.severalPlatforms[0]), JSON.stringify(chk));
  check("a typo in the allow list is named on stderr at the start", /DEPLOYS_MCP_ALLOW_PROJECTS: nope fits no project; twin allows /.test(s.stderr()), s.stderr());
}
s.stop();

// --- the client ends the server while a deploy runs: its children end too ---
s = start({ DEPLOYS_MCP_ALLOW_DEPLOY: "1", FAKE_DEPLOY_SLEEP: "20.9" }, { elicit: yes });
await s.init();
s.request("tools/call", { name: "deploys_deploy", arguments: { project: "app-web" } }).catch(() => {});
await new Promise((res) => setTimeout(res, 1500));
await s.end();
await new Promise((res) => setTimeout(res, 300));
const orphan = await new Promise((res) => { let o = ""; const p = spawn("pgrep", ["-fl", "sleep 20\\.9"]); p.stdout.on("data", (d) => (o += d)); p.on("exit", () => res(o.trim())); });
check("closing the server stops a running deploys and its children", orphan === "", `still running: ${orphan}`);

// --- masking: logs, notes and explain reach the model without known token shapes ---
s = start({ FAKE_SECRET_LOG: "1" });
await s.init();
r = await s.call("deploys_logs", { project: "app-web" });
check("logs: tokens are masked, the rest stays", !r.error && !/ghp_abcdefgh12345678|hunter2|sk-ant-abc12345678|rnd_abcdefgh123|s3cr3t/.test(r.text) &&
  /\[masked\]/.test(r.text) && /Build ok · Umlaut ä/.test(r.text), r.text);
s.stop();

// --- session control: a message reaches another session as the human's words, so the human confirms it ---
s = start({ DEPLOYS_MCP_SESSION_CONTROL: "1" });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_control_send", { session: "s1-abcd", text: "please stop the watcher" });
check("control send: refused without a way to ask the human, nothing sent", r.error && /cannot ask/.test(r.text) && !/control send/.test(callLog()), r.text + callLog());
s.stop();
s = start({ DEPLOYS_MCP_SESSION_CONTROL: "1" });
await s.init();
writeFileSync(calls, "");
await s.call("deploys_login_page", { id: "crm", path: "/x" });
await s.call("deploys_login_type", { id: "crm", field: "Search", text: "-a b" });
check("login page and type: what reaches the CLI", /logins page --json -- crm \/x$/m.test(callLog()) && /logins type .*-- crm Search -a b$/m.test(callLog()), callLog());
writeFileSync(calls, "");
r = await s.call("deploys_login_page", { id: "crm", path: "evil.test" });
check("login page: only a path, nothing asked", r.error && !/logins page/.test(callLog()), r.text + callLog());
r = await s.call("deploys_login_click", { id: "--json", text: "Next" });
check("login click: an option is no id", r.error && !/logins click/.test(callLog()), r.text + callLog());
s.stop();
let ctlAnswer = { action: "decline" };
s = start({ DEPLOYS_MCP_SESSION_CONTROL: "1" }, { elicit: () => ctlAnswer });
await s.init();
writeFileSync(calls, "");
r = await s.call("deploys_control_send", { session: "s1-abcd", text: "please stop the watcher" });
check("control send: the human declines, nothing sent", r.error && /did not confirm/.test(r.text) && !/control send/.test(callLog()), r.text + callLog());
r = await s.call("deploys_control_send", { session: "s1-a", text: "please stop the watcher" });
check("control send: the question names the session's folder", /\(shopfolder\)/.test(s.asked.at(-1)?.message ?? ""), JSON.stringify(s.asked.at(-1)));
check("control send: the human sees the exact text", /please stop the watcher/.test(s.asked.at(-1)?.message ?? ""), JSON.stringify(s.asked.at(-1)));
ctlAnswer = { action: "accept", content: { confirm: true } };
r = await s.call("deploys_control_send", { session: "s1-abcd", text: "please stop the watcher", stop: true });
check("control send: sent after the yes", !r.error && /(^|\n)control send s1-abcd please stop the watcher --stop --json$/.test(callLog().trim()), r.text + callLog());
check("control send: the question says it asks the session to stop", /STOP/.test(s.asked.at(-1)?.message ?? ""), JSON.stringify(s.asked.at(-1)));
writeFileSync(calls, "");
for (const [args, why] of [[{ session: "--all", text: "x" }, "a session that looks like an option"], [{ session: "s1-abcd", text: "--stop" }, "text that looks like an option"],
  [{ session: "-abc", stop: true }, "a session starting with -"]]) {
  r = await s.call("deploys_control_send", args);
  check(`control send: ${why} is refused`, r.error === true && callLog() === "", r.text + callLog());
}
const askedBefore = s.asked.length;
r = await s.call("deploys_control_abort", { session: "--yes" });
check("control abort: a session that looks like an option is refused", r.error === true && callLog() === "", r.text + callLog());
r = await s.call("deploys_control_send", { session: "s1-abcd", text: "please \u202estop" });
check("control send: invisible or direction characters are refused", r.error === true && /invisible/.test(r.text) && callLog() === "", r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_state_add", { project: "app-web", section: "error", text: "error TS2322 in cart.ts", fix: "typed the total", pr: 12, commit: "abcdef1" });
check("state add: one line, marked as a session's, no question to the human", !r.error && /(^|\n)state app-web add error session: error TS2322 in cart\.ts --fix typed the total --pr 12 --commit abcdef1 --json$/.test(callLog().trim()) && s.asked.length === askedBefore, r.text + callLog());
writeFileSync(calls, "");
writeFileSync(calls, "");
for (const [args, why] of [[{ project: "app-web", section: "rule", text: "x", pr: 3 }, "a pr outside section error"], [{ project: "app-web", section: "rule", text: "a \u202eb" }, "direction characters"],
  [{ project: "app-web", section: "boss", text: "x" }, "an unknown section"], [{ project: "--all", section: "log", text: "x" }, "a project like an option"]]) {
  r = await s.call("deploys_state_add", args);
  check(`state add: ${why} is refused`, r.error === true && callLog() === "", r.text + callLog());
}
writeFileSync(calls, "");
r = await s.call("deploys_worklog_add", { repo: "me/app", pr: 12, check: "typecheck", ok: true, text: "./build.sh --typecheck", model: "model-x" });
check("worklog add: one entry, no question to the human", !r.error && /(^|\n)worklog 12 add typecheck ok \.\/build\.sh --typecheck --repo me\/app --model model-x --json$/.test(callLog().trim()) && s.asked.length === askedBefore, r.text + callLog());
writeFileSync(calls, "");
r = await s.call("deploys_worklog_add", { repo: "me/app", branch: "claude/x", check: "note", text: "looked at the cache" });
check("worklog add: a note on a branch has no ok", !r.error && /(^|\n)worklog claude\/x add note looked at the cache --repo me\/app --json$/.test(callLog().trim()), r.text + callLog());
writeFileSync(calls, "");
for (const [args, why] of [[{ repo: "me/app", check: "tests", ok: true }, "neither pr nor branch"], [{ repo: "me/app", pr: 1, branch: "x", check: "tests" }, "both pr and branch"],
  [{ repo: "me/app", pr: 1, check: "tests", text: "--only x" }, "a text like an option"], [{ repo: "me/app", pr: 1, check: "note" }, "a note without text"],
  [{ repo: "me/app", branch: "a/../b", check: "tests" }, "a branch with .."], [{ repo: "me/app", pr: 1, check: "merge" }, "an unknown check"]]) {
  r = await s.call("deploys_worklog_add", args);
  check(`worklog add: ${why} is refused`, r.error === true && callLog() === "", r.text + callLog());
}
for (const [answer, sent] of [[{ action: "decline" }, false], [{ action: "accept", content: { confirm: true } }, true]]) {
  ctlAnswer = answer;
  writeFileSync(calls, "");
  r = await s.call("deploys_state_add", { project: "app-web", section: "rule", text: "never deploy on Fridays" });
  check(`state add: a rule is ${sent ? "written after the human's yes" : "not written without it"}`,
    r.error !== sent && /state app-web add rule session: never/.test(callLog()) === sent && /never deploy on Fridays/.test(s.asked.at(-1)?.message ?? ""), r.text + callLog());
}
rmSync(join(dirname(calls), "grow.n"), { force: true });
r = await s.call("deploys_control_abort", { session: "s1-abcd" });
check("control abort: the listed command is one line and masked", !r.error && !/\u202e|abcdef123/.test(s.asked.at(-1)?.message ?? "") && /npm test/.test(s.asked.at(-1)?.message ?? "") && /--yes --json/.test(callLog()), (s.asked.at(-1)?.message ?? "") + r.text);
r = await s.call("deploys_desktop_close", {});
check("desktop close: the human confirms first, the running one is named", ctlAnswer.action === "accept" && /Done one/.test(s.asked.at(-1)?.message ?? "") && !/Gone one/.test(s.asked.at(-1)?.message ?? ""), JSON.stringify(s.asked.at(-1)));
check("desktop close: ended after the yes, with --yes", !r.error && /desktop-sessions close --idle-hours 4 --yes/.test(callLog()), r.text + callLog());
writeFileSync(calls, "");
ctlAnswer = { action: "decline" };
r = await s.call("deploys_desktop_close", {});
check("desktop close: declined, nothing ended", r.error && !/desktop-sessions close/.test(callLog()), r.text + callLog());
s.stop();
// A call or session that qualifies only after the human was asked is not ended under that yes.
s = start({ DEPLOYS_MCP_SESSION_CONTROL: "1", FAKE_GROW: "1" }, { elicit: () => ({ action: "accept", content: { confirm: true } }) });
await s.init();
writeFileSync(calls, "");
rmSync(join(dirname(calls), "grow.n"), { force: true });
r = await s.call("deploys_control_abort", { session: "s1-abcd" });
check("control abort: a list that grew while the human was asked is refused", r.error && /differs from the one confirmed/.test(r.text) && !/--yes/.test(callLog()), r.text + callLog());
writeFileSync(join(dirname(calls), "grow.n"), "1"); // the first look (desktop-sessions --json) does not count
r = await s.call("deploys_desktop_close", {});
check("desktop close: a list that grew while the human was asked is refused", r.error && /differs from the one confirmed/.test(r.text) && !/desktop-sessions close/.test(callLog()), r.text + callLog());
s.stop();
s = start({ DEPLOYS_MCP_SESSION_CONTROL: "1" }, { elicit: () => ctlAnswer });
await s.init();
ctlAnswer = { action: "accept", content: { confirm: true } };
writeFileSync(calls, "");
r = await s.call("deploys_desktop_archive", { ids: ["local_aaaa0001", "local_x;rm"] });
check("desktop archive: a bad id refuses the call, nothing reaches the CLI", r.error && /Invalid entry/.test(r.text) && !/archive/.test(callLog()), r.text + callLog());
r = await s.call("deploys_desktop_archive", { ids: Array.from({ length: 101 }, (_, i) => `local_${i}`) });
check("desktop archive: more ids than maxItems are refused", r.error && /at most 100/.test(r.text) && !/archive/.test(callLog()), r.text + callLog());
r = await s.call("deploys_desktop_archive", { ids: ["local_aaaa0001"] });
check("desktop archive: only the queue is written", !r.error && /desktop-sessions archive local_aaaa0001/.test(callLog()), r.text + callLog());
check("desktop archive: the human was asked first", /Queue 1 finished session/.test(s.asked.at(-1)?.message ?? ""), JSON.stringify(s.asked.at(-1)));
check("desktop archive: the question names the sessions", /local_aaaa0001|Done one/.test(s.asked.at(-1)?.message ?? ""), JSON.stringify(s.asked.at(-1)));
writeFileSync(calls, "");
r = await s.call("deploys_desktop_archive", {});
check("desktop archive: nothing given, nothing queued", /Give ids/.test(r.text) && !/archive/.test(callLog()), r.text + callLog());
ctlAnswer = { action: "decline" };
writeFileSync(calls, "");
r = await s.call("deploys_desktop_archive", { finished: true });
check("desktop archive: declined, nothing queued", r.error && !/desktop-sessions archive --finished/.test(callLog()), r.text + callLog());
s.stop();
s = start({});
await s.init();
writeFileSync(calls, "");
for (const id of ["--runtime", "-x", "--debug"]) {
  r = await s.call("deploys_logs", { project: "app-web", id });
  check(`logs: an id like an option (${id}) is refused`, r.error === true && callLog() === "", r.text + callLog());
}
r = await s.call("deploys_journal_search", { project: "--force" });
check("journal search: a project like an option is refused", r.error === true && !/--force/.test(callLog()), r.text + callLog());
r = await s.call("deploys_sessions", { repo: "-x/y" });
check("sessions: a repo starting with - is refused", r.error === true && callLog() === "", r.text + callLog());
s.stop();

// JSON that is not complete is left out (its escaped values cannot be masked reliably); the exit note stays.
s = start({ FAKE_LOCK_CUT: "1" });
await s.init();
r = await s.call("deploys_locks");
check("locks: cut JSON is left out, the exit is said", !r.error && /cut or not valid/.test(r.text) && !/ghp_abcdefghijklmnop1234/.test(r.text) && !/hunter2-very-secret/.test(r.text) && /\[exit 1/.test(r.text), r.text);
s.stop();

// Plain text instead of JSON (an error) comes back masked, with the exit note.
s = start({ FAKE_LOCK_TEXT: "1" });
await s.init();
r = await s.call("deploys_locks");
check("locks: plain text instead of JSON is masked, the exit is said", !r.error && /did not print JSON/.test(r.text) && /lock file unreadable/.test(r.text) && !/ghp_abcdefghijklmnop1234/.test(r.text) && /\[exit 1/.test(r.text), r.text);
s.stop();

// --- the shared mode (--http): one server for several clients, only with the token ---
{
  const sdk = (f) => import(join(here, "..", "mcp", "node_modules", "@modelcontextprotocol", "sdk", "dist", "esm", ...f.split("/")));
  const { Client } = await sdk("client/index.js");
  const { StreamableHTTPClientTransport } = await sdk("client/streamableHttp.js");
  const { ElicitRequestSchema } = await sdk("types.js");
  const { request } = await import("node:http");
  const dir = mkdtempSync(join(tmpdir(), "mcp-http-"));
  const token = "t".repeat(48), port = 20000 + (process.pid % 20000);
  writeFileSync(join(dir, "mcp-token"), `${token}\n`, { mode: 0o600 });
  const child = spawn(process.execPath, [server, "--http"], { stdio: ["ignore", "ignore", "pipe"], env: { ...process.env, DEPLOYS_CONFIG: dir, DEPLOYS_MCP_PORT: String(port),
    DEPLOYS_MCP_ALLOW_DEPLOY: "1", DEPLOYS_MCP_MAX_PER_HOUR: "0", DEPLOYS_MCP_TEST: "1", DEPLOYS_MCP_ALLOW_REPOS: "*", FAKE_RENDER_KEY: "true", FAKE_MORE: "1" } });
  await new Promise((resolve, reject) => { child.stderr.on("data", (d) => /shared server on/.test(d) && resolve()); child.on("exit", (c) => reject(new Error(`exit ${c}`))); });
  const status = (headers) => new Promise((resolve) => {
    const q = request({ host: "127.0.0.1", port, path: "/mcp", method: "POST", headers: { "content-type": "application/json", accept: "application/json, text/event-stream", ...headers } }, (res) => { res.resume(); resolve(res.statusCode); });
    q.end(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list" }));
  });
  const auth = { authorization: `Bearer ${token}` };
  check("http: no token is refused", (await status({})) === 401);
  check("http: a wrong token is refused", (await status({ authorization: "Bearer nope" })) === 401);
  check("http: another Host is refused (DNS rebinding)", (await status({ ...auth, host: "evil.example" })) === 403);
  check("http: a web page is refused", (await status({ ...auth, origin: "https://evil.example" })) === 403);
  check("http: an unknown session is told to start again", (await status({ ...auth, "mcp-session-id": "gone" })) === 404);
  const health = (headers) => new Promise((resolve) => {
    request({ host: "127.0.0.1", port, path: "/health", method: "GET", headers }, (res) => { let t = ""; res.on("data", (d) => (t += d)); res.on("end", () => resolve(JSON.parse(t))); }).end();
  });
  const hOpen = await health({}), hAuth = await health(auth);
  check("http: /health without a token says ok and nothing else", hOpen.ok === true && !("sessions" in hOpen), JSON.stringify(hOpen));
  check("http: /health with the token also gives the session count", hAuth.ok === true && typeof hAuth.sessions === "number", JSON.stringify(hAuth));
  const connect = async (answer) => {
    const asked = [];
    const c = new Client({ name: "t", version: "1" }, { capabilities: answer ? { elicitation: {} } : {} });
    if (answer) c.setRequestHandler(ElicitRequestSchema, async (r) => { asked.push(r.params); return answer; });
    await c.connect(new StreamableHTTPClientTransport(new URL(`http://127.0.0.1:${port}/mcp`), { requestInit: { headers: auth } }));
    return { c, asked, text: async (name, args = {}) => { const r = await c.callTool({ name, arguments: args }); return { error: r.isError === true, text: r.content[0].text }; } };
  };
  const a = await connect({ action: "accept", content: { confirm: true } });
  const b = await connect(null);
  check("http: two clients get the tools", (await a.c.listTools()).tools.length === (await b.c.listTools()).tools.length && (await a.c.listTools()).tools.some((t) => t.name === "deploys_deploy"));
  let r = await a.text("deploys_deploy", { project: "app-web" });
  check("http: the human is asked through the caller's own connection, and the deploy starts", !r.error && a.asked.length === 1 && /dpl_1/.test(r.text), r.text);
  r = await b.text("deploys_deploy", { project: "app-web" });
  check("http: a client that cannot ask is refused", r.error && /cannot ask the human/.test(r.text) && a.asked.length === 1, r.text);
  await a.c.close(); await b.c.close();
  let last = 0;
  for (let i = 0; i < 25; i++) last = await status({ authorization: "Bearer nope" });
  check("http: many wrong tokens lock the door for a moment, even for the right one", last === 429 && (await status(auth)) === 429);
  child.kill("SIGTERM");
  rmSync(dir, { recursive: true, force: true });
  // A token file others can read is refused at start.
  const open = mkdtempSync(join(tmpdir(), "mcp-http-"));
  writeFileSync(join(open, "mcp-token"), `${token}\n`, { mode: 0o644 });
  chmodSync(join(open, "mcp-token"), 0o644);
  const code = await new Promise((resolve) => { const c2 = spawn(process.execPath, [server, "--http"], { stdio: "ignore", env: { ...process.env, DEPLOYS_CONFIG: open, DEPLOYS_MCP_PORT: String(port + 1) } }); c2.on("exit", resolve); });
  check("http: a token file readable by others is refused (exit 78)", code === 78, String(code));
  rmSync(open, { recursive: true, force: true });
}

// --- video cuts: the write is opt-in, keeps every other field and the first original ---
{
  check("video: no write tool without DEPLOYS_MCP_VIDEO_EDIT", !names.includes("deploys_video_write_cuts"));
  const dir = mkdtempSync(join(tmpdir(), "mcp-video-"));
  const file = join(dir, "edit_decisions.json");
  const old = JSON.stringify({ version: "1", cuts: [{ id: "a", source: "a.mp4", in_seconds: 0, out_seconds: 4 }], metadata: { look: { a: 1 } } });
  writeFileSync(file, old);
  const v = start({ DEPLOYS_MCP_VIDEO_EDIT: "1" });
  await v.init();
  const cut = { id: "a", source: "a.mp4", in_seconds: 1, out_seconds: 2, extra: "kept" };
  let r = await v.call("deploys_video_write_cuts", { file, cuts: [cut] });
  r = await v.call("deploys_video_write_cuts", { file, cuts: [cut, { ...cut, id: "b" }] });
  const now = JSON.parse(readFileSync(file, "utf8"));
  check("video: cuts replaced, the rest stays", !r.error && now.cuts.length === 2 && now.cuts[1].extra === "kept" && now.version === "1" && now.metadata.look.a === 1, r.text);
  check("video: the first original is the .bak", readFileSync(`${file}.bak`, "utf8") === old);
  const bad = await v.call("deploys_video_write_cuts", { file, cuts: [{ ...cut, out_seconds: 1 }] });
  writeFileSync(join(dir, "other.json"), "{}");
  const other = await v.call("deploys_video_write_cuts", { file: join(dir, "other.json"), cuts: [cut] });
  check("video: a wrong cut and a file that is no cut are refused", bad.error && other.error && readFileSync(join(dir, "other.json"), "utf8") === "{}" && JSON.parse(readFileSync(file, "utf8")).cuts.length === 2, `${bad.text} ${other.text}`);
  v.stop?.();
  rmSync(dir, { recursive: true, force: true });
}
process.exit(fails ? 1 : 0);
