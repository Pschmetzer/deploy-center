// Finding the deploys CLI and running it: an argument array (no shell), its own process group
// with a timeout that ends the whole group, and stdin closed so nothing can wait for input.

import { ChildProcess, spawn } from "node:child_process";
import { accessSync, constants, statSync } from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { Freeze, HistoryRow, IsLive, MonthCost, OpenOutage, parseFreeze, parseHistory, parseIsLive, parseMonthCost, parseOutages, parseSiteCheck, parseTimeline, parseWhy, SiteChecks, TimelineEntry, Why } from "./insights";
import { mergeProjects, parseArray, PlanTotal, Project } from "./model";
import { t } from "./i18n";

export const APP_CLI = "/Applications/Deploy Center.app/Contents/Resources/deploys";

function isExecutable(p: string): boolean {
  try {
    if (!statSync(p).isFile()) return false;
    accessSync(p, constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

export interface FindOptions {
  setting?: string;
  home?: string;
  envPath?: string;
  exists?: (p: string) => boolean;
}

/** Where to look, in order: the setting, the app in /Applications, in ~/Applications, then PATH. */
export function candidates(o: FindOptions = {}): string[] {
  const home = o.home ?? os.homedir();
  const list: string[] = [];
  const set = (o.setting ?? "").trim();
  if (set) list.push(set.startsWith("~/") ? path.join(home, set.slice(2)) : set);
  list.push(APP_CLI, path.join(home, "Applications/Deploy Center.app/Contents/Resources/deploys"));
  for (const dir of (o.envPath ?? process.env.PATH ?? "").split(path.delimiter)) {
    if (dir) list.push(path.join(dir, "deploys"));
  }
  // Apps opened from the Dock may start with a short PATH; Homebrew's folders are tried too.
  list.push("/opt/homebrew/bin/deploys", "/usr/local/bin/deploys");
  return [...new Set(list)];
}

/** The first candidate that is an executable file, or null. A set but wrong setting is not skipped silently: it is null. */
export function findCli(o: FindOptions = {}): string | null {
  const exists = o.exists ?? isExecutable;
  const set = (o.setting ?? "").trim();
  const list = candidates(o);
  if (set) return exists(list[0]) ? list[0] : null;
  return list.find(exists) ?? null;
}

export interface RunResult {
  code: number;
  stdout: string;
  stderr: string;
  timedOut: boolean;
}

export type Runner = (args: string[], timeoutMs: number) => Promise<RunResult>;

// What the CLI gets of the editor's environment: an allowlist, like the MCP server's and Raycast's. Editors
// and their other extensions often hold tokens in their environment (model keys, NPM_TOKEN); GIT_ASKPASS and
// GIT_SSH_COMMAND run programs.
const FOR_CLI = new RegExp(
  "^(?:PATH|HOME|USER|LOGNAME|SHELL|TMPDIR|TERM|TZ|LANG|LANGUAGE|LC_[A-Z_]+|XDG_[A-Z_]+|" +
    "(?:HTTPS?|NO|ALL)_PROXY|(?:https?|no|all)_proxy|SSL_CERT_(?:FILE|DIR)|NODE_EXTRA_CA_CERTS|CURL_CA_BUNDLE|" +
    "DEPLOYS_[A-Z0-9_]+|VERCEL_[A-Z0-9_]+|RENDER_[A-Z0-9_]+|NETLIFY_[A-Z0-9_]+|CLOUDFLARE_[A-Z0-9_]+|CF_[A-Z0-9_]+|" +
    "COOLIFY_[A-Z0-9_]+|DIGITALOCEAN_[A-Z0-9_]+|DO_[A-Z0-9_]+|AWS_[A-Z0-9_]+|GH_[A-Z0-9_]+|GITHUB_TOKEN(?:_CMD)?|GITLAB_[A-Z0-9_]+|" +
    "FLY_[A-Z0-9_]+|HEROKU_[A-Z0-9_]+|ARGOCD_[A-Z0-9_]+|RAILWAY_[A-Z0-9_]+|KOYEB_[A-Z0-9_]+|NORTHFLANK_[A-Z0-9_]+|AZURESWA_[A-Z0-9_]+|AZURE_ACCESS_TOKEN(?:_CMD)?|AZURE_SUBSCRIPTION_ID|CLOUDRUN_[A-Z0-9_]+|SCALINGO_[A-Z0-9_]+|CC_API_TOKEN(?:_CMD)?|CLEVERCLOUD_[A-Z0-9_]+|PLATFORMSH_[A-Z0-9_]+|UPSUN_[A-Z0-9_]+|DENO_DEPLOY_[A-Z0-9_]+|" +
    "FIREBASE_[A-Z0-9_]+|GOOGLE_OAUTH_ACCESS_TOKEN(?:_CMD)?|GITHUB_PAGES_[A-Z0-9_]+|" +
    "GIT_TERMINAL_PROMPT|GIT_SSL_CAINFO|GIT_SSL_CAPATH|GIT_CONFIG_NOSYSTEM)$",
);

// DEPLOYS_PASS_ENV=OP_SERVICE_ACCOUNT_TOKEN,VAULT_ADDR: more names passed on as they are, for what a <NAME>_CMD key
// command needs (1Password's op, Vault, pass, an ssh agent). Never names that make bash or git run code.
const NEVER_PASS = /^(?:BASH_ENV|ENV|SHELLOPTS|BASHOPTS|PS4|IFS|PROMPT_COMMAND|CDPATH|GLOBIGNORE|NODE_OPTIONS|LD_[A-Z_]*|DYLD_[A-Z_]*|BASH_FUNC_.*|GIT_ASKPASS|SSH_ASKPASS|GIT_SSH|GIT_SSH_COMMAND|GIT_EXEC_PATH|GIT_CONFIG_[A-Z_]*)$/;
function passEnv(env: NodeJS.ProcessEnv): Set<string> {
  return new Set(
    String(env.DEPLOYS_PASS_ENV ?? "")
      .split(",")
      .map((x) => x.trim())
      .filter((x) => /^[A-Za-z_][A-Za-z0-9_]{0,99}$/.test(x) && !NEVER_PASS.test(x)),
  );
}
/** The environment for the CLI: the allowlisted variables, Homebrew's folders on PATH (for jq, gh, vercel), never a colour code. */
export function childEnv(env: NodeJS.ProcessEnv = process.env): NodeJS.ProcessEnv {
  const out: NodeJS.ProcessEnv = {};
  const pass = passEnv(env);
  for (const [k, v] of Object.entries(env)) if (FOR_CLI.test(k) || pass.has(k)) out[k] = v;
  const parts = (out.PATH ?? "").split(path.delimiter).filter(Boolean);
  for (const d of ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]) if (!parts.includes(d)) parts.push(d);
  // DEPLOYS_SOURCE: the journal notes where a start came from.
  return { ...out, PATH: parts.join(path.delimiter), NO_COLOR: "1", DEPLOYS_SOURCE: out.DEPLOYS_SOURCE || "vscode" };
}

const MAX_OUTPUT = 32 * 1024 * 1024;
/** After `deploys` exits, how long the last output may take before the pipes are let go (a helper may keep them open). */
const EXIT_GRACE_MS = 1500;

/** Ends the CLI and everything it started (vercel, gh, curl): it runs in its own process group. */
function killGroup(child: ChildProcess, signal: NodeJS.Signals): void {
  try {
    if (child.pid) process.kill(-child.pid, signal);
  } catch {
    try { child.kill(signal); } catch { /* gone */ }
  }
}

/**
 * Runs the CLI with an argument array (no shell), stdin closed. At the timeout the whole process
 * group gets SIGTERM, then SIGKILL two seconds later, so no vercel or sleep is left behind.
 */
export function makeRunner(cli: string, env: NodeJS.ProcessEnv = childEnv()): Runner {
  return (args, timeoutMs) =>
    new Promise((resolve) => {
      let child: ChildProcess;
      try {
        child = spawn(cli, args, { detached: true, stdio: ["ignore", "pipe", "pipe"], env, windowsHide: true });
      } catch (e) {
        resolve({ code: 1, stdout: "", stderr: (e as Error).message, timedOut: false });
        return;
      }
      const out: Buffer[] = [], err: Buffer[] = [];
      let size = 0, timedOut = false, done = false, spawnError = "", tooBig = false;
      const take = (into: Buffer[]) => (b: Buffer) => {
        size += b.length;
        if (size > MAX_OUTPUT) { tooBig = true; killGroup(child, "SIGKILL"); return; }
        into.push(b);
      };
      child.stdout?.on("data", take(out));
      child.stderr?.on("data", take(err));
      let hard: ReturnType<typeof setTimeout> | undefined;
      const timer = setTimeout(() => {
        timedOut = true;
        killGroup(child, "SIGTERM");
        hard = setTimeout(() => killGroup(child, "SIGKILL"), 2000);
      }, timeoutMs);
      const finish = (code: number) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        if (hard) clearTimeout(hard);
        // Children that outlived a timed-out CLI (a sleep, a stuck curl) go too.
        if (timedOut) killGroup(child, "SIGKILL");
        // Too much output: say so plainly instead of handing on a cut-off text that would not parse.
        if (tooBig && !timedOut) {
          resolve({ code: code || 1, stdout: "", stderr: `deploys ${args.join(" ")} printed more than ${MAX_OUTPUT / 1024 / 1024} MB and was stopped. Narrow it (a project, --since) or run it in a terminal.`, timedOut });
          return;
        }
        resolve({ code, stdout: Buffer.concat(out).toString(), stderr: Buffer.concat(err).toString() || spawnError, timedOut });
      };
      child.on("error", (e) => { spawnError = e.message; finish(1); });
      child.on("close", (code) => finish(typeof code === "number" ? code : 1));
      // `deploys` has exited, but a helper it left behind (of vercel or gh) may still hold the pipes open: "close"
      // would wait for the timeout, and a finished deploy would read as "did not answer in time". After a short
      // grace for the last output the pipes are let go (as the MCP server does); the helper is not killed.
      child.on("exit", (code, signal) => {
        const g = setTimeout(() => {
          if (done) return;
          child.stdout?.destroy();
          child.stderr?.destroy();
          finish(typeof code === "number" ? code : (signal ? 1 : 0));
        }, EXIT_GRACE_MS);
        g.unref?.();
      });
    });
}

/**
 * What a deploy start that failed says. A start that timed out may still have reached the
 * platform, so it says so: deploying again at once could start a second build.
 */
export function deployFailure(r: RunResult): string {
  if (r.timedOut) return t("did not answer in time. It may have started anyway: check its state (Refresh) before you deploy again.");
  return errorLine(r, "deploy");
}

/** The last useful line of stderr, for a message: "Error: " and colour codes gone. */
export function errorLine(r: RunResult, what: string): string {
  if (r.timedOut) return t("{0} did not answer in time.", what);
  const line = r.stderr.split("\n").map((l) => l.trim()).filter(Boolean).pop() ?? "";
  return line.replace(/\u001B\[[0-9;]*m/g, "").replace(/^Error:\s*/, "") || t("{0} failed (exit {1}).", what, r.code);
}

export interface Loaded {
  projects: Project[];
  /** Something could not be read; the list may be short. Null when all was read. */
  warning: string | null;
  /** Nothing could be read at all. */
  failed: boolean;
}

/**
 * Both reads at once: `changed --json` (what waits, from GitHub) and `status --json --no-github`
 * (every project's newest state, no GitHub calls). Either may exit 1 and still print a list.
 */
export async function loadProjects(run: Runner, timeoutMs: number): Promise<Loaded> {
  const [c, s] = await Promise.all([
    run(["changed", "--json"], timeoutMs),
    run(["status", "--json", "--no-github"], timeoutMs),
  ]);
  const changed = parseArray(c.stdout), status = parseArray(s.stdout);
  const warnings: string[] = [];
  if (c.code !== 0 || !changed) warnings.push(errorLine(c, "deploys changed"));
  if (s.code !== 0 || !status) warnings.push(errorLine(s, "deploys status"));
  const projects = mergeProjects(changed, status);
  // `changed` names what it left out only as prose on stderr: then no project it did not list is known to be up to date.
  if (c.code !== 0 || !changed) for (const p of projects) if (!p.waiting) p.waitingUnknown = true;
  return {
    projects,
    warning: warnings.length ? [...new Set(warnings)].join(" ") : null,
    // An empty list from a `status` that failed is not "no projects": no host answered.
    failed: !projects.length && (!status || s.code !== 0),
  };
}

/**
 * `status --json --no-github` alone: every project's newest state, for following a build. Null when it cannot be read.
 * `complete` is false when the CLI exited non-zero: a host that did not answer leaves its projects out of the list.
 */
export async function loadStates(run: Runner, timeoutMs: number): Promise<{ list: Project[]; complete: boolean } | null> {
  const r = await run(["status", "--json", "--no-github"], timeoutMs);
  const status = parseArray(r.stdout);
  return status ? { list: mergeProjects([], status), complete: r.code === 0 } : null;
}

/**
 * `deploys plan --json`: what the next deploy would cost (an estimate). Null when it cannot be read. With `only`,
 * the sum of those projects' builds (a window that shows one repo must not name what every project would cost).
 */
export async function loadPlanTotal(run: Runner, timeoutMs: number, only?: (platform: string, name: string) => boolean): Promise<PlanTotal | null> {
  const r = await run(["plan", "--json"], timeoutMs);
  try {
    const plan = JSON.parse(r.stdout) as { total?: PlanTotal; projects?: { platform?: unknown; name?: unknown; action?: unknown; usd?: unknown }[] } | null;
    const total = plan?.total;
    if (!total || typeof total.builds !== "number") return null;
    if (!only) return total;
    if (!Array.isArray(plan.projects)) return null;
    const go = plan.projects.filter((p) => p.action !== "would-skip" && p.action !== "held-by-rule" && only(String(p.platform), String(p.name)));
    const priced = go.flatMap((p) => (typeof p.usd === "number" ? [p.usd] : []));
    return { builds: go.length, usd: priced.reduce((a, b) => a + b, 0), unpriced: go.length - priced.length };
  } catch {
    return null;
  }
}

/** `deploys costs 31`: this month's Vercel charges (31 days always cover the current month). Null when unreadable. */
export async function loadMonthCost(run: Runner, timeoutMs: number, now = new Date()): Promise<MonthCost | null> {
  const r = await run(["costs", "31"], timeoutMs);
  return r.code === 0 ? parseMonthCost(r.stdout, now) : null;
}

/** `deploys freeze --json`: the closed times and whether deploys are closed now. Reads a local file. */
export async function loadFreeze(run: Runner, timeoutMs: number): Promise<Freeze | null> {
  const r = await run(["freeze", "--json"], timeoutMs);
  return r.code === 0 ? parseFreeze(r.stdout) : null;
}

/** `deploys recovery --json`: the projects with a failure that no deploy followed. Reads the journal only. */
export async function loadOutages(run: Runner, timeoutMs: number): Promise<OpenOutage[] | null> {
  const r = await run(["recovery", "--days", "30", "--json"], timeoutMs);
  return r.code === 0 ? parseOutages(r.stdout) : null;
}

/** `deploys timeline --days <n> --limit 200 --json`: what happened, newest first. Reads the local journal only. */
export async function loadTimeline(run: Runner, days: number, timeoutMs: number): Promise<TimelineEntry[] | null> {
  const r = await run(["timeline", "--days", String(days), "--limit", "200", "--json"], timeoutMs);
  return r.code === 0 ? parseTimeline(r.stdout) : null;
}

/** `deploys is-live <commit>|#<n> --exit-zero --json`: whether it is live, per project. Reads GitHub and the journal. */
export async function loadIsLive(run: Runner, ref: string, timeoutMs: number): Promise<IsLive | null> {
  const r = await run(["is-live", ref, "--exit-zero", "--json"], timeoutMs);
  return r.code === 0 ? parseIsLive(r.stdout) : null;
}

/** `deploys repo-check --markdown --exit-zero`: the seven checks of the projects' GitHub repos as a Markdown list.
 *  Null when it fails (a CLI too old for it, or gh missing). Reads GitHub only. */
export async function loadRepoChecks(run: Runner, timeoutMs: number): Promise<string | null> {
  const r = await run(["repo-check", "--markdown", "--exit-zero"], timeoutMs);
  return r.code === 0 && r.stdout.trim() ? r.stdout.trim() : null;
}

/** `deploys why <project> --json`: what holds a project back, each with the command that clears it. Reads only; null when the CLI is too old. */
export async function loadWhy(run: Runner, p: { ref: string }, timeoutMs: number): Promise<Why | null> {
  const r = await run(["why", p.ref, "--json"], timeoutMs);
  return r.code === 0 ? parseWhy(r.stdout) : null;
}

/** `deploys site-check --exit-zero --json`: the checks of the production sites. DNS answers and ordinary requests to the sites. */
export async function loadSiteChecks(run: Runner, timeoutMs: number): Promise<SiteChecks | null> {
  const r = await run(["site-check", "--exit-zero", "--json"], timeoutMs);
  return r.code === 0 ? parseSiteCheck(r.stdout) : null;
}

/** `deploys history <project> 20 --json`: the newest deploys, for the rollback preview. Null when unreadable. */
export async function loadHistory(run: Runner, p: { ref: string }, timeoutMs: number): Promise<HistoryRow[] | null> {
  const r = await run(["history", p.ref, "20", "--json"], timeoutMs);
  return r.code === 0 ? parseHistory(r.stdout) : null;
}

/** What a platform can do from here, as `deploys providers --json` says it (caps). */
export interface Caps { preview: boolean; rollback: boolean; cancel: boolean; sha: boolean; means?: DeployMeans }
/** What a deploy does where it is not a new build (`deployMeans`); left out for "build" and by an older CLI. */
export type DeployMeans = "rebuild" | "restart" | "release";

const NONE: Caps = { preview: false, rollback: false, cancel: false, sha: false };
const caps4 = (preview: boolean, rollback: boolean, cancel: boolean, sha: boolean): Caps => ({ preview, rollback, cancel, sha });
/** The caps of the providers that ship with deploys, for a CLI too old for `providers --json` (or while it is read). */
export const KNOWN_CAPS: Readonly<Record<string, Caps>> = {
  vercel: caps4(true, true, true, true),
  render: caps4(false, true, true, true),
  amplify: caps4(true, true, true, true),
  cloudflare: caps4(true, true, false, false),
  coolify: caps4(false, true, true, true),
  digitalocean: caps4(false, true, true, false),
  netlify: caps4(false, true, true, false),
  railway: caps4(false, true, true, false),
  heroku: caps4(false, true, false, false),
  firebase: caps4(false, true, false, false),
  ghpages: caps4(false, false, true, false),
  northflank: caps4(false, false, false, true),
  clevercloud: caps4(false, false, true, true),
  platformsh: caps4(false, false, true, false),
};

/** The caps the CLI reported, per provider id; null until read (then KNOWN_CAPS answers). */
let reported: Map<string, Caps> | null = null;

/** Sets (or with null, forgets) the caps read from the CLI. */
export function setCaps(m: Map<string, Caps> | null): void { reported = m; }

/** `deploys providers --json` read into caps per provider id; null when it is not that list. */
export function parseCaps(stdout: string): Map<string, Caps> | null {
  let v: unknown;
  try { v = JSON.parse(stdout); } catch { return null; }
  if (!Array.isArray(v)) return null;
  const out = new Map<string, Caps>();
  for (const row of v) {
    if (!row || typeof row !== "object") continue;
    const { id, caps, deployMeans } = row as { id?: unknown; caps?: unknown; deployMeans?: unknown };
    if (typeof id !== "string" || !caps || typeof caps !== "object") continue;
    const c = caps as Record<string, unknown>;
    const means = deployMeans === "rebuild" || deployMeans === "restart" || deployMeans === "release" ? { means: deployMeans as DeployMeans } : {};
    out.set(id, { preview: c.preview === true, rollback: c.rollback === true, cancel: c.cancel === true, sha: c.sha === true, ...means });
  }
  return out.size ? out : null;
}

/** Reads `deploys providers --json` (local files, no network) and keeps the caps; null when it cannot be read. */
export async function loadCaps(run: Runner, timeoutMs: number): Promise<Map<string, Caps> | null> {
  const r = await run(["providers", "--json"], timeoutMs);
  return parseCaps(r.stdout);
}

/** What the platform can do: the CLI's answer when it gave one, else the list above; an unknown platform can do none of it. */
export function capsOf(platform: string): Caps {
  return reported?.get(platform) ?? KNOWN_CAPS[platform] ?? NONE;
}

/** What `deploys preview <p> --json` says about a production deploy of one project. It starts nothing. */
export interface DeployPreview {
  verdict: string;
  commits: number | null;
  risk: { level: string; reasons: string[] };
  freeze: { denied: boolean; reason: string | null };
  rule: { name: string; action: string } | null;
  budget: { monthlyUsd: number | null; spentUsd: number | null; over: boolean } | null;
  checklist: string[];
  /** Why the verdict is not "ok", in the CLI's words. */
  blockers?: string[];
}

/** Null unless it is that answer and says it started nothing. */
export function parseDeployPreview(stdout: string): DeployPreview | null {
  let v: unknown;
  try { v = JSON.parse(stdout.trim()); } catch { return null; }
  if (!v || typeof v !== "object" || Array.isArray(v)) return null;
  const o = v as Record<string, unknown>;
  if (o.startedNothing !== true || typeof o.verdict !== "string") return null;
  const obj = (x: unknown) => (x && typeof x === "object" && !Array.isArray(x) ? x as Record<string, unknown> : null);
  const str = (x: unknown) => (typeof x === "string" && x ? x : null);
  const num = (x: unknown) => (typeof x === "number" && Number.isFinite(x) ? x : null);
  const strs = (x: unknown) => (Array.isArray(x) ? x.filter((y): y is string => typeof y === "string" && y !== "") : []);
  const risk = obj(o.risk), freeze = obj(o.freeze), rule = obj(o.rule), budget = obj(o.budget), commits = obj(o.commits);
  return {
    verdict: o.verdict,
    commits: num(commits?.count),
    risk: { level: str(risk?.level) ?? "unknown", reasons: strs(risk?.reasons).slice(0, 5) },
    freeze: { denied: freeze?.denied === true, reason: str(freeze?.reason) },
    rule: rule && str(rule.name) && str(rule.action) ? { name: str(rule.name) as string, action: str(rule.action) as string } : null,
    budget: budget ? { monthlyUsd: num(budget.monthlyUsd), spentUsd: num(budget.spentUsd), over: budget.over === true } : null,
    checklist: strs(o.checklist).slice(0, 8),
    ...(strs(o.blockers).length ? { blockers: strs(o.blockers).slice(0, 5) } : {}),
  };
}

/** `deploys preview <ref> --json`: risk, rule, window and budget for the deploy question. Null when it cannot be read. */
export async function loadDeployPreview(run: Runner, p: { ref: string }, timeoutMs: number): Promise<DeployPreview | null> {
  const r = await run(["preview", p.ref, "--json"], timeoutMs);
  return r.code === 0 ? parseDeployPreview(r.stdout) : null;
}

/** `deploys team ask <project> --json`: the approvals a production deploy has and needs. Only reads; null without a team rule or an answer. */
export async function loadApprovals(run: Runner, p: { name: string }, timeoutMs: number): Promise<{ have: number; need: number } | null> {
  const r = await run(["team", "ask", p.name, "--no-journal", "--json"], timeoutMs);
  if (r.code !== 0) return null;
  try {
    const o = JSON.parse(r.stdout) as { need?: unknown; have?: unknown };
    return typeof o.need === "number" && o.need > 0 ? { have: Array.isArray(o.have) ? o.have.length : 0, need: o.need } : null;
  } catch { return null; }
}

/** The arguments that start one deploy: `deploys <provider> deploy-json <name> [--preview]`. */
export function deployArgs(p: { platform: string; name: string }, preview = false, sha?: string | null): string[] {
  // --sha: the commit the person saw in the question, not whatever was pushed since (hex only).
  // Only where the platform can deploy a given commit (caps.sha).
  const pin = !preview && capsOf(p.platform).sha && sha && /^[0-9a-f]{7,40}$/i.test(sha) ? ["--sha", sha] : [];
  return [p.platform, "deploy-json", p.name, ...(preview ? ["--preview"] : []), ...pin];
}

/** Preview deploys: the platforms whose caps say preview (Vercel, Cloudflare Pages, Amplify). */
export function canPreview(p: { platform: string }): boolean {
  return capsOf(p.platform).preview;
}

/** Production back to the deploy before the current one: the platforms whose caps say rollback. */
export function canRollback(p: { platform: string }): boolean {
  return capsOf(p.platform).rollback;
}

/** Stopping a running build: the platforms whose caps say cancel. */
export function canCancel(p: { platform: string }): boolean {
  return capsOf(p.platform).cancel;
}

/**
 * Whether this CLI knows `rollback <p> --dry-run` (0.17.0 and later), from its own help. An older one
 * passed every argument on to the platform's rollback, so `--dry-run` there could really roll back:
 * it is never sent to a CLI whose help does not name it.
 */
export function helpHasRollbackDry(help: string): boolean {
  return /^\s*deploys rollback <p>[^\n]*--dry-run/m.test(help);
}

/** Reads `deploys help` (local, no network) for helpHasRollbackDry; false when it cannot be read. */
export async function loadRollbackDry(run: Runner, timeoutMs: number): Promise<boolean> {
  const r = await run(["help"], timeoutMs);
  return helpHasRollbackDry(r.stdout);
}

/** What `deploys rollback <p> --dry-run --json` says: the deploy a rollback would go back to, when the platform names it. */
export interface RollbackDry { known: boolean; id: string | null; sha: string | null; createdAt: number | null; wasLive: boolean | null; liveId: string | null }

/** Null unless it is that answer and says nothing started. */
export function parseRollbackDry(stdout: string): RollbackDry | null {
  let v: unknown;
  try { v = JSON.parse(stdout.trim()); } catch { return null; }
  if (!v || typeof v !== "object" || Array.isArray(v)) return null;
  const o = v as Record<string, unknown>;
  if (o.started !== false || typeof o.known !== "boolean") return null;
  const tg = o.target && typeof o.target === "object" ? o.target as Record<string, unknown> : {};
  const s = (x: unknown) => (typeof x === "string" && x ? x : null);
  return {
    known: o.known && s(tg.id) !== null, id: s(tg.id), sha: s(tg.sha),
    createdAt: typeof tg.createdAt === "number" && Number.isFinite(tg.createdAt) ? tg.createdAt : null,
    wasLive: typeof tg.wasLive === "boolean" ? tg.wasLive : null, liveId: s(tg.liveId),
  };
}

/** The read-only rollback question: `deploys rollback <ref> --dry-run --json`. Only for a CLI with helpHasRollbackDry. */
export function rollbackDryArgs(p: { ref: string }): string[] {
  return ["rollback", p.ref, "--dry-run", "--json"];
}

/**
 * What `rollback <p> <target>` takes for the deploy the dry run named, so what is confirmed is what runs, also when a
 * deploy lands in between. Coolify rolls back to a commit; the others take the deploy's id. Null: not named.
 */
export function rollbackTargetArg(platform: string, d: RollbackDry): string | null {
  const v = platform === "coolify" ? d.sha : d.id;
  return d.known && v && !v.startsWith("-") ? v : null;
}

export function rollbackArgs(p: { platform: string; name: string }, target?: string | null): string[] {
  return [p.platform, "rollback", p.name, ...(target ? [target] : []), "--yes"];
}

export function cancelArgs(p: { platform: string; name: string }): string[] {
  return [p.platform, "cancel", p.name, "--yes"];
}

/** logs, notes and open take the name, or platform:name when it is on two platforms. */
export function projectArgs(verb: "logs" | "notes" | "open" | "diff" | "explain", p: { ref: string }, ...rest: string[]): string[] {
  return [verb, p.ref, ...rest];
}

/** `deploys snooze <ref> <6h|1d|…>` leaves a project out of "waiting" for a while; null undoes it (`--undo`). Deploys nothing. */
export function snoozeArgs(p: { ref: string }, duration: string | null): string[] {
  return ["snooze", p.ref, duration ?? "--undo"];
}

/** The local time from the CLI's sentence "… until 2026-12-13 09:00; back sooner: …", or null. */
export function snoozeUntil(stdout: string): string | null {
  return /until (\d{4}-\d{2}-\d{2} \d{2}:\d{2})/.exec(stdout)?.[1] ?? null;
}

/** What a started deploy says: {id, url?, state}. The id is null when the host took the start but has not
 * listed the new build yet (Netlify, GitHub Pages, Railway): that is still a start, not a failure. */
export function parseDeploy(stdout: string): { id: string | null; url: string | null; state: string | null } | null {
  try {
    const v = JSON.parse(stdout.trim());
    if (v && typeof v === "object" && !Array.isArray(v) && (typeof v.id === "string" || (v.id === null && typeof v.state === "string")))
      return { id: v.id, url: typeof v.url === "string" ? v.url : null, state: typeof v.state === "string" ? v.state : null };
  } catch { /* not JSON */ }
  return null;
}

/** `deploys open` opens the browser itself on a Mac and prints nothing; elsewhere it prints the address. */
export function urlIn(stdout: string): string | null {
  const m = /https?:\/\/\S+/.exec(stdout);
  return m ? m[0] : null;
}
