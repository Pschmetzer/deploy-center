import { getPreferenceValues } from "@raycast/api";
import { ChildProcess, spawn } from "node:child_process";
import { accessSync, constants, statSync } from "node:fs";
import { homedir } from "node:os";
import { delimiter, join } from "node:path";
import {
  Costs,
  Freeze,
  Guard,
  JournalRow,
  TimelineEntry,
  parseTimeline,
  parseCosts,
  parseFreeze,
  parseGuard,
  parseJournal,
  sinceDate,
} from "./insights";
import {
  Hidden,
  parseHidden,
  Caps,
  DeploysErrorKind,
  HistoryEntry,
  RollbackDry,
  IdleProject,
  PlanProject,
  PlanTotal,
  classify,
  clean,
  cliEnv,
  helpHasRollbackDry,
  lastLines,
  DeployPreview,
  parseCaps,
  parseDeployPreview,
  parseRollbackDry,
  DomainCert,
  parseDomains,
  LiveAnswer,
  parseIsLive,
  SiteChecks,
  parseSiteCheck,
  WhyNotLive,
  parseWhy,
  watchStep,
} from "./text";

// Pure helpers (no Raycast API) live in ./text, so they can be tested with node --test.
export { isFailed, platformLabel, plural } from "./text";
export type { DeploysErrorKind } from "./text";

// A provider id as the CLI spells it: vercel, render, netlify, cloudflare, amplify, hook, …
export type Platform = string;

// What `deploys changed --json` returns per project (only the fields used here).
export interface ChangedProject {
  name: string;
  platform: Platform;
  // The name, or platform:name when the name is on two platforms (set here, not by the CLI).
  projectRef: string;
  repo?: string | null;
  ref?: string | null;
  pendingCommits?: number | null;
  pendingPRs?: number | null;
  pendingPartial?: boolean;
  oldestPendingAt?: number | null; // Unix seconds
  headMsg?: string | null;
  headSha?: string | null;
  headAt?: number | null;
  lastAt?: number | null;
  rewritten?: boolean;
  compareStatus?: string | null;
}

// What `deploys status --json` returns per project.
export interface StatusProject {
  name: string;
  platform: Platform;
  projectRef: string;
  repo?: string | null;
  building: boolean;
  state: string | null;
  // queued, building, ready, failed, canceled. Missing from older CLIs.
  phase?: string | null;
  changed: boolean;
}

// What `deploys vercel|render deploy-json <name>` prints when a deploy started.
export interface DeployStarted {
  // null: the host took the start but has not listed the new build yet (Netlify, GitHub Pages, Railway).
  id: string | null;
  url?: string;
  serviceId?: string;
  state?: string;
}

export class DeploysError extends Error {
  constructor(
    readonly kind: DeploysErrorKind,
    message: string,
  ) {
    super(message);
    this.name = "DeploysError";
  }
}

// A start that ran into the time limit may have started all the same (a build, a rollback, several builds):
// "try again" could start a second one, so the toast says to look first.
export function mayHaveStarted(e: unknown): boolean {
  return e instanceof DeploysError && e.kind === "timeout";
}
export const UNKNOWN_HINT = "It may have started anyway: check Deploy Status before you try again.";

interface Preferences {
  deploysPath?: string;
  extraPath?: string;
}

const APP_CLI = "Deploy Center.app/Contents/Resources/deploys";

// Timeouts per kind of call. Reading every project asks Vercel, Render and GitHub.
export const TIMEOUT = {
  read: 120_000,
  deploy: 180_000,
  // deploy-changed starts one project after the other.
  many: 600_000,
  quick: 60_000,
};

function expandHome(p: string): string {
  return p === "~" || p.startsWith("~/") ? join(homedir(), p.slice(1)) : p;
}

function isExecutable(p: string): boolean {
  try {
    if (!statSync(p).isFile()) return false;
    accessSync(p, constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

// Raycast starts commands with a short PATH. deploys needs jq, vercel and gh, which usually sit
// in Homebrew's folders, so those are always added, plus whatever the preference names.
export function searchPath(): string {
  const { extraPath } = getPreferenceValues<Preferences>();
  const extra = (extraPath ?? "")
    .split(":")
    .map((s) => s.trim())
    .filter(Boolean)
    .map(expandHome);
  const parts = [
    ...extra,
    "/opt/homebrew/bin",
    "/opt/homebrew/sbin",
    "/usr/local/bin",
    join(homedir(), ".local/bin"),
    ...(process.env.PATH ?? "").split(delimiter),
    "/usr/bin",
    "/bin",
    "/usr/sbin",
    "/sbin",
  ];
  return [...new Set(parts.filter(Boolean))].join(delimiter);
}

// The preference first, then the copy inside the app, then PATH.
export function findDeploys(): string {
  const { deploysPath } = getPreferenceValues<Preferences>();
  const fromPref = deploysPath?.trim();
  if (fromPref) {
    const p = expandHome(fromPref);
    if (isExecutable(p)) return p;
    throw new DeploysError(
      "missing",
      `The path in the extension's preferences (${p}) is not an executable deploys. Fix it, or clear it to search the usual places.`,
    );
  }
  const candidates = [
    join("/Applications", APP_CLI),
    join(homedir(), "Applications", APP_CLI),
    ...searchPath()
      .split(delimiter)
      .map((dir) => join(dir, "deploys")),
  ];
  const found = candidates.find(isExecutable);
  if (found) return found;
  throw new DeploysError(
    "missing",
    "The deploys CLI was not found. Install Deploy Center in /Applications, or set the path to deploys in the extension's preferences.",
  );
}

// The CLI colours "Error:" on a terminal; strip any escape codes that slip through.

export interface RunResult {
  stdout: string;
  stderr: string;
  code: number;
}

const MAX_OUTPUT = 16 * 1024 * 1024;
// After `deploys` exits, how long the last output may take before the pipes are let go (a helper may keep them open).
const EXIT_GRACE_MS = 1500;

// The CLI runs in its own process group: a timeout ends it and what it started (vercel, gh, curl).
function killGroup(child: ChildProcess, signal: NodeJS.Signals) {
  try {
    if (child.pid) process.kill(-child.pid, signal);
  } catch {
    try {
      child.kill(signal);
    } catch {
      // gone already
    }
  }
}

// Runs deploys with an argument array (no shell), stdin closed, a timeout and the wider PATH.
// Resolves for every exit code; rejects only when it could not run or ran out of time.
export function run(args: string[], timeout = TIMEOUT.read): Promise<RunResult> {
  const bin = findDeploys();
  return new Promise((resolve, reject) => {
    let child: ChildProcess;
    try {
      child = spawn(bin, args, {
        detached: true,
        stdio: ["ignore", "pipe", "pipe"],
        env: { ...cliEnv(process.env), PATH: searchPath(), NO_COLOR: "1", TERM: "dumb", DEPLOYS_SOURCE: "raycast" },
      });
    } catch (e) {
      reject(new DeploysError("missing", `Could not start ${bin}: ${(e as Error).message}`));
      return;
    }
    const out: Buffer[] = [];
    const err: Buffer[] = [];
    let size = 0;
    let timedOut = false;
    let tooBig = false;
    let done = false;
    const take = (into: Buffer[]) => (b: Buffer) => {
      size += b.length;
      if (size > MAX_OUTPUT) {
        tooBig = true;
        killGroup(child, "SIGKILL");
      } else into.push(b);
    };
    child.stdout?.on("data", take(out));
    child.stderr?.on("data", take(err));
    let hard: ReturnType<typeof setTimeout> | undefined;
    const timer = setTimeout(() => {
      timedOut = true;
      killGroup(child, "SIGTERM");
      hard = setTimeout(() => killGroup(child, "SIGKILL"), 2000);
    }, timeout);
    const end = () => {
      done = true;
      clearTimeout(timer);
      if (hard) clearTimeout(hard);
    };
    child.on("error", (e: NodeJS.ErrnoException) => {
      if (done) return;
      end();
      reject(new DeploysError("missing", `Could not start ${bin}: ${e.message}`));
    });
    const closed = (code: number | null) => {
      if (done) return;
      end();
      if (timedOut) {
        killGroup(child, "SIGKILL");
        reject(
          new DeploysError(
            "timeout",
            `deploys ${args.join(" ")} did not finish within ${Math.round(timeout / 1000)} s. A platform or GitHub may be slow; try again.`,
          ),
        );
        return;
      }
      if (tooBig) {
        reject(
          new DeploysError(
            "failed",
            `deploys ${args.join(" ")} printed more than ${MAX_OUTPUT / 1024 / 1024} MB and was stopped. Narrow it (a project, --since) or run it in Terminal.`,
          ),
        );
        return;
      }
      resolve({
        stdout: Buffer.concat(out).toString(),
        stderr: Buffer.concat(err).toString(),
        code: typeof code === "number" ? code : 1,
      });
    };
    child.on("close", (code) => closed(code));
    // `deploys` has exited, but a helper it left behind (of vercel or gh) may still hold the pipes open: "close"
    // would wait for the timeout, and a finished deploy would read as "did not finish". After a short grace for the
    // last output the pipes are let go and the call ends with the exit code (as the MCP server does). The helper is
    // not killed: it is not this call's to stop.
    child.on("exit", (code, signal) => {
      const t = setTimeout(() => {
        if (done) return;
        child.stdout?.destroy();
        child.stderr?.destroy();
        closed(code ?? (signal ? 1 : 0));
      }, EXIT_GRACE_MS);
      t.unref?.();
    });
  });
}

function failure(args: string[], r: RunResult): DeploysError {
  const msg = lastLines(r.stderr) || lastLines(r.stdout) || `deploys ${args.join(" ")} ended with code ${r.code}`;
  return new DeploysError(classify(r.stderr), msg.replace(/^Error:\s*/gm, ""));
}

export interface WaitingChanges {
  why: string | null;
  diff: string | null;
  diffError: string | null;
}

export interface JsonResult<T> {
  data: T;
  // Set when deploys answered but also said some of it could not be read (exit code 1 with a list).
  warning?: string;
  warningKind?: DeploysErrorKind;
  // The exit code was not 0: the list may leave projects out.
  partial?: boolean;
}

// Runs a --json command. A list that comes with errors on stderr is kept, with the errors as a warning:
// deploys leaves out what it could not read and says so.
export async function runJson<T>(args: string[], timeout = TIMEOUT.read): Promise<JsonResult<T>> {
  const r = await run(args, timeout);
  let data: T | undefined;
  try {
    data = r.stdout.trim() ? (JSON.parse(r.stdout) as T) : undefined;
  } catch {
    data = undefined;
  }
  if (data === undefined) throw failure(args, r);
  // With --json a failed command prints {"error":{code,message}} on stdout: that is the error, not the data.
  if (r.code !== 0 && data && typeof data === "object" && !Array.isArray(data) && "error" in (data as object)) {
    const e = (data as { error?: { message?: unknown } }).error;
    throw new DeploysError(classify(r.stderr), typeof e?.message === "string" ? e.message : failure(args, r).message);
  }
  if (r.code !== 0 || r.stderr.trim()) {
    const warning = lastLines(r.stderr, 4).replace(/^Error:\s*/gm, "");
    if (warning) return { data, warning, warningKind: classify(r.stderr), partial: r.code !== 0 };
  }
  return { data, ...(r.code !== 0 ? { partial: true } : {}) };
}

// Runs a command for its text output. Any exit code other than 0 is an error.
export async function runText(args: string[], timeout = TIMEOUT.quick): Promise<string> {
  const r = await run(args, timeout);
  if (r.code !== 0) throw failure(args, r);
  return clean(r.stdout);
}

// notes, open and logs take the name, or platform:name when the name is on two platforms (as the
// VS Code extension does), so a twin never opens or reads the other platform's project.
// `all` is every project (from status), since a list of waiting ones may hold only one twin.
export function withRefs<T extends { name: string; platform: string }>(
  list: Omit<T, "projectRef">[],
  all: { name: string; platform: string }[] = list,
): (T & { projectRef: string })[] {
  const count = new Map<string, number>();
  const seen = new Set<string>();
  for (const p of [...all, ...list]) {
    const k = `${p.platform}/${p.name}`;
    if (seen.has(k)) continue;
    seen.add(k);
    count.set(p.name, (count.get(p.name) ?? 0) + 1);
  }
  return list.map(
    (p) =>
      ({ ...p, projectRef: (count.get(p.name) ?? 0) > 1 ? `${p.platform}:${p.name}` : p.name }) as T & {
        projectRef: string;
      },
  );
}

export async function changed(): Promise<JsonResult<ChangedProject[]>> {
  // Every project's name and platform too (no GitHub calls), to know which names are on two
  // platforms. Without it, only the waiting list itself is counted.
  const [r, all] = await Promise.all([
    runJson<Omit<ChangedProject, "projectRef">[]>(["changed", "--json"]),
    runJson<{ name: string; platform: string }[]>(["status", "--json", "--no-github"]).then(
      (s) => (Array.isArray(s.data) ? s.data : []),
      () => [],
    ),
  ]);
  return { ...r, data: withRefs<ChangedProject>(r.data, all) };
}

// For the menu bar: what waits (`deploys changed --json`, which leaves ignored and snoozed projects out, as Waiting
// Deploys does) and what builds or failed (`deploys status --json --no-github`, no GitHub calls). `status --json` alone
// would count an ignored or snoozed project with new commits as waiting. One of the two may fail: the other is kept,
// with a warning; both failing is an error.
export async function overview(): Promise<
  JsonResult<{ waiting: ChangedProject[]; all: StatusProject[]; waitingKnown: boolean }>
> {
  const [c, s] = await Promise.allSettled([
    runJson<Omit<ChangedProject, "projectRef">[]>(["changed", "--json"]),
    runJson<Omit<StatusProject, "projectRef">[]>(["status", "--json", "--no-github"]),
  ]);
  if (c.status === "rejected" && s.status === "rejected") throw c.reason;
  const allRaw = s.status === "fulfilled" && Array.isArray(s.value.data) ? s.value.data : [];
  const waitRaw = c.status === "fulfilled" && Array.isArray(c.value.data) ? c.value.data : [];
  const warnings = [
    c.status === "rejected" ? `Waiting: ${(c.reason as Error)?.message ?? c.reason}` : c.value.warning,
    s.status === "rejected" ? `Builds: ${(s.reason as Error)?.message ?? s.reason}` : s.value.warning,
  ].filter(Boolean);
  return {
    data: {
      waiting: withRefs<ChangedProject>(waitRaw, allRaw),
      all: withRefs<StatusProject>(allRaw),
      waitingKnown: c.status === "fulfilled" && Array.isArray(c.value.data) && !c.value.partial,
    },
    ...(warnings.length ? { warning: warnings.join("\n") } : {}),
  };
}

// The estimate for the next deploy (`deploys plan --json`). Starts nothing. null when it cannot
// be worked out: the cost is an extra, never a reason to hide the list.
export async function planCost(): Promise<PlanTotal | null> {
  try {
    const r = await runJson<{ total?: PlanTotal }>(["plan", "--json"]);
    const total = (r.data as { total?: PlanTotal } | undefined)?.total;
    return total && typeof total.builds === "number" ? total : null;
  } catch {
    return null;
  }
}

// The next deploy, per project, with the estimate (`deploys plan --json`). Starts nothing.
export async function planDetails(): Promise<JsonResult<{ total: PlanTotal | null; projects: PlanProject[] }>> {
  const r = await runJson<{ total?: PlanTotal; projects?: PlanProject[] }>(["plan", "--json"]);
  const total = r.data?.total && typeof r.data.total.builds === "number" ? r.data.total : null;
  return { ...r, data: { total, projects: Array.isArray(r.data?.projects) ? r.data.projects : [] } };
}

// The newest deploys of one project, newest first (`deploys history <project> 10 --json`). Read-only:
// it is what a rollback would go back to (previews and failed builds in it are skipped for that).
export async function history(projectRef: string): Promise<JsonResult<HistoryEntry[]>> {
  const r = await runJson<HistoryEntry[]>(["history", projectRef, "10", "--json"]);
  return { ...r, data: Array.isArray(r.data) ? r.data : [] };
}

// Projects with no deploy for 90 days or more (`deploys idle --json`): candidates to pause. Read-only.
export async function idleProjects(): Promise<JsonResult<IdleProject[]>> {
  return runJson<IdleProject[]>(["idle", "--json"]);
}

// Every project with its state. `github: false` leaves out the GitHub calls (commits, pull requests): enough where
// only names and platforms matter, and quicker.
export async function status(opts: { github?: boolean } = {}): Promise<JsonResult<StatusProject[]>> {
  const args = opts.github === false ? ["status", "--json", "--no-github"] : ["status", "--json"];
  const r = await runJson<Omit<StatusProject, "projectRef">[]>(args);
  return { ...r, data: withRefs<StatusProject>(r.data) };
}

const NO_CAPS: Caps = { preview: false, rollback: false, cancel: false, sha: false };

// What each platform can do (`deploys providers --json`: local files, no network), read once per command run.
// A CLI that cannot say leaves every platform at "no": nothing is offered that might not work.
let capsRead: Promise<Map<string, Caps>> | null = null;
export function providerCaps(): Promise<Map<string, Caps>> {
  capsRead ??= run(["providers", "--json"], TIMEOUT.quick).then(
    (r) => parseCaps(r.stdout) ?? new Map(),
    () => new Map(),
  );
  return capsRead;
}

export async function capsOf(platform: string): Promise<Caps> {
  return (await providerCaps()).get(platform) ?? NO_CAPS;
}

// Whether the platform can deploy a given commit. Unknown counts as no.
export async function pinsCommit(platform: string): Promise<boolean> {
  return (await capsOf(platform)).sha;
}

// `deploys <platform> deploy-json <name>`: the CLI's provider id as it is (vercel, netlify, …).
// With `sha` (the branch head the person was asked about) the platform deploys that commit, not a later push,
// where it can (deploys providers --json: caps.sha); elsewhere the newest commit is built, as before.
export async function deploy(p: { name: string; platform: string; headSha?: string | null }): Promise<DeployStarted> {
  const sha =
    typeof p.headSha === "string" && /^[0-9a-f]{7,40}$/i.test(p.headSha) && (await pinsCommit(p.platform))
      ? p.headSha
      : null;
  const { data } = await runJson<DeployStarted>(
    [p.platform, "deploy-json", p.name, ...(sha ? ["--sha", sha] : [])],
    TIMEOUT.deploy,
  );
  // A start is a deploy id, or null with a state when the host has not listed the new build yet.
  // Anything else ({} or a list) is not "started", whatever the exit code.
  const id = data && typeof data === "object" && !Array.isArray(data) ? (data as { id?: unknown; state?: unknown }) : null;
  if (!id || !(typeof id.id === "string" || (id.id === null && typeof id.state === "string"))) {
    throw new Error(`deploys ${p.platform} deploy-json ${p.name} gave no deploy id`);
  }
  return data;
}

// What `deploys deploy-changed --json` lists (without --yes) and reports (with --yes).
export interface DeployChangedRow {
  platform: Platform;
  name: string;
  action: "would-deploy" | "started" | "failed" | "skipped";
  reason?: string | null;
  id?: string | null;
  url?: string | null;
  sha?: string | null; // the preview's rows: the branch head that would go out
}

// Several projects at once go through the CLI's own deploy-changed, as the daily job does: one run
// with its rules (freeze, deploy window, start lock, journal). It first shows what it would start; if
// that is not exactly the confirmed list, nothing starts. The start itself names every confirmed project
// with --only platform:name, so a push between the two calls cannot add one that was never confirmed.
export async function deployChanged(
  confirmed: { name: string; platform: string; headSha?: string | null }[],
): Promise<JsonResult<DeployChangedRow[]>> {
  const key = (p: { name: string; platform: string }) => `${p.platform}/${p.name}`;
  const plan = await runJson<DeployChangedRow[]>(["deploy-changed", "--json"], TIMEOUT.read);
  const want = new Set(confirmed.map(key));
  const got = new Set(plan.data.map(key));
  const same = want.size === got.size && [...want].every((k) => got.has(k));
  // A push since the list was shown: the confirmed commit is no longer the one that would go out.
  const head = new Map(plan.data.map((p) => [key(p), p.sha]));
  const moved = confirmed.some((p) => p.headSha && head.get(key(p)) && head.get(key(p)) !== p.headSha);
  if (!same || moved) {
    throw new DeploysError(
      "failed",
      "What waits changed since the list was shown (a push or a finished build). Nothing was started; refresh and confirm again.",
    );
  }
  if (want.size === 0) return plan; // nothing confirmed: nothing to start (deploy-changed --yes alone would take all)
  const only = confirmed.flatMap((p) => ["--only", `${p.platform}:${p.name}`]);
  return runJson<DeployChangedRow[]>(["deploy-changed", "--yes", "--json", ...only], TIMEOUT.many);
}

// What a rollback or a stop answered: {id, state, phase} by the provider contract (docs/PROVIDERS.md).
export interface ChangeResult {
  id?: string;
  state?: string;
  phase?: string;
}

// Every project's newest state (no GitHub calls), for following a started build.
export async function projectStates(): Promise<Omit<StatusProject, "projectRef">[]> {
  const { data } = await runJson<Omit<StatusProject, "projectRef">[]>(["status", "--json", "--no-github"]);
  return Array.isArray(data) ? data : [];
}

// Follows the one deploy that was started until it ends, 15 minutes at most (`deploys watch <p> <id>`). Reads only.
export async function watchDeploy(p: { name: string; platform: string }, id: string) {
  const r = await run(["watch", `${p.platform}:${p.name}`, id, "--timeout", "15m", "--json", "--quiet"], 16 * 60_000);
  return watchStep(r.stdout);
}

// Production back to the deploy before the live one: `deploys <platform> rollback <name>`. Only after the person
// confirmed (ui.tsx asks); the CLI's window, observer mode and journal apply as in a terminal.
export async function rollback(p: { name: string; platform: string }): Promise<ChangeResult> {
  const { data } = await runJson<ChangeResult>([p.platform, "rollback", p.name, "--yes"], TIMEOUT.deploy);
  return data && typeof data === "object" && !Array.isArray(data) ? data : {};
}

// Stops the build that is running: `deploys <platform> cancel <name>`. Only after the person confirmed.
export async function cancelBuild(p: { name: string; platform: string }): Promise<ChangeResult> {
  const { data } = await runJson<ChangeResult>([p.platform, "cancel", p.name, "--yes"], TIMEOUT.quick);
  return data && typeof data === "object" && !Array.isArray(data) ? data : {};
}

// Leaves a project out of "waiting" for a while (`deploys snooze <ref> <6h|1d|…>`); it comes back by itself. Deploys
// nothing. Returns the CLI's sentence ("… until 2026-12-13 09:00; back sooner: …").
export function snooze(ref: string, duration: string): Promise<string> {
  return runText(["snooze", ref, duration], TIMEOUT.quick);
}

// Counts a snoozed project as waiting again (`deploys snooze <ref> --undo`).
export function unsnooze(ref: string): Promise<string> {
  return runText(["snooze", ref, "--undo"], TIMEOUT.quick);
}

export function unignore(ref: string): Promise<string> {
  return runText(["ignore", ref, "--undo"], TIMEOUT.quick);
}

// What `changed` leaves out on purpose. Empty when it cannot be read (an older CLI has no snooze).
export async function hiddenProjects(): Promise<Hidden[]> {
  const read = (cmd: string) =>
    runJson<unknown>([cmd, "--list", "--json"], TIMEOUT.quick).then(
      (r) => r.data,
      () => [],
    );
  const [ignored, snoozed] = await Promise.all([read("ignore"), read("snooze")]);
  return parseHidden(ignored, snoozed);
}

// Whether this CLI's help names `rollback --dry-run` (helpHasRollbackDry), read once per command run.
let dryKnown: Promise<boolean> | null = null;
function knowsRollbackDry(): Promise<boolean> {
  dryKnown ??= run(["help"], TIMEOUT.quick).then(
    (r) => helpHasRollbackDry(r.stdout),
    () => false,
  );
  return dryKnown;
}

// The CLI's own answer to "which deploy would a rollback go back to" (`deploys rollback <ref> --dry-run --json`).
// null with a CLI that does not know --dry-run (then the history's guess is all there is). Starts nothing.
export async function rollbackDry(ref: string): Promise<RollbackDry | null> {
  if (!(await knowsRollbackDry())) return null;
  const args = ["rollback", ref, "--dry-run", "--json"];
  const r = await run(args, TIMEOUT.read);
  if (r.code !== 0) throw failure(args, r);
  return parseRollbackDry(r.stdout);
}

// What a production deploy of one project would do (`deploys preview <ref> --json`): risk, window, rule, budget,
// checklist. It starts nothing. null when it cannot be read in time (an older CLI has no preview).
export async function deployPreview(ref: string): Promise<DeployPreview | null> {
  try {
    const r = await run(["preview", ref, "--json"], 30_000);
    return r.code === 0 ? parseDeployPreview(r.stdout) : null;
  } catch {
    return null;
  }
}

// The last lines of the newest build log (deploys logs). Raw: mask it before it leaves Raycast.
export function buildLog(ref: string, lines = 200): Promise<string> {
  return runText(["logs", ref, String(lines)], TIMEOUT.read);
}

// What waits for one project: why it counts as changed (`deploys explain`) and the commits and files between what is
// live and the branch (`deploys diff`). Reads only. One of the two may fail and the other is still shown; both failing
// is an error.
export async function waitingChanges(ref: string): Promise<WaitingChanges> {
  const [why, diff] = await Promise.allSettled([
    runText(["explain", ref], TIMEOUT.read),
    runText(["diff", ref], TIMEOUT.read),
  ]);
  if (why.status === "rejected" && diff.status === "rejected") throw diff.reason;
  return {
    why: why.status === "fulfilled" ? why.value.trim() || null : null,
    diff: diff.status === "fulfilled" ? diff.value : null,
    diffError: diff.status === "rejected" ? ((diff.reason as Error)?.message ?? String(diff.reason)) : null,
  };
}

export function releaseNotes(ref: string): Promise<string> {
  return runText(["notes", ref], TIMEOUT.read);
}

// `deploys open` opens the address itself on a Mac; elsewhere it prints it. The printed address
// (if any) is returned so the caller can open it.
export async function openProject(ref: string, dashboard: boolean): Promise<string | undefined> {
  const out = await runText(dashboard ? ["open", ref, "--dashboard"] : ["open", ref]);
  return out.match(/https?:\/\/\S+/)?.[0];
}

export function deployCenterURL(name: string): string {
  return `deploycenter://select?project=${encodeURIComponent(name)}`;
}

// ---- read-only extras: costs, journal, guard, deploy freeze (src/lib/insights.ts reads their answers) ----

async function readParsed<T>(args: string[], parse: (stdout: string) => T | null, timeout = TIMEOUT.read): Promise<T> {
  const r = await run(args, timeout);
  const v = r.code === 0 ? parse(r.stdout) : null;
  if (v === null) throw failure(args, r);
  return v;
}

// Every address of every project with the days its TLS certificate has left (`deploys domains --json`). The CLI exits 1
// when one is inside the warning days or expired: that is an answer, not a failure. It asks each host in turn, so it
// gets more time than a plain read. Only reads (a TLS handshake per address).
export async function domainCerts(): Promise<JsonResult<{ warnDays: number; domains: DomainCert[] }>> {
  const args = ["domains", "--json"];
  const r = await run(args, 300_000);
  let v: { warnDays: number; domains: DomainCert[] } | null = null;
  try {
    v = parseDomains(JSON.parse(r.stdout));
  } catch {
    v = null;
  }
  if (!v) throw failure(args, r);
  const warning = r.stderr.trim() ? lastLines(r.stderr, 4).replace(/^Error:\s*/gm, "") : "";
  return warning ? { data: v, warning, warningKind: classify(r.stderr) } : { data: v };
}

// Whether a commit or pull request is live yet, per project (`deploys is-live <ref> --exit-zero --json`). Reads GitHub
// (through gh) and the journal; starts nothing.
export async function isLive(ref: string): Promise<LiveAnswer> {
  const args = ["is-live", ref, "--exit-zero", "--json"];
  const r = await run(args, 120_000);
  let v: LiveAnswer | null = null;
  try {
    v = parseIsLive(JSON.parse(r.stdout));
  } catch {
    v = null;
  }
  if (!v) throw failure(args, r);
  return v;
}

// The checks of the production sites in one run (`deploys site-check --exit-zero --json`). Reads only:
// DNS answers and ordinary requests to the sites.
export async function siteChecks(): Promise<SiteChecks> {
  const args = ["site-check", "--exit-zero", "--json"];
  const r = await run(args, 300_000);
  let v: SiteChecks | null = null;
  try {
    v = parseSiteCheck(JSON.parse(r.stdout));
  } catch {
    v = null;
  }
  if (!v) throw failure(args, r);
  return v;
}

// The seven checks of the projects' GitHub repos as a Markdown list (`deploys repo-check --markdown --exit-zero`).
// They run side by side in the CLI and each asks GitHub, so this gets more time than a plain read. Only reads.
export function repoChecks(): Promise<string> {
  return runText(["repo-check", "--markdown", "--exit-zero"], 300_000);
}

// What holds a project back (`deploys why <project> --json`): snooze, lock, window, a failed build, a hold rule or
// nothing new, each with the command that clears it. Reads only (the platform and GitHub, as `explain` does).
export function whyNotLive(ref: string): Promise<WhyNotLive> {
  return readParsed(["why", ref, "--json"], (s) => {
    try {
      return parseWhy(JSON.parse(s));
    } catch {
      return null;
    }
  });
}

// This month's Vercel charges and the days and projects behind them (`deploys costs 31`: 31 days always
// cover the current month). Reads Vercel's billing API only.
export function monthCosts(): Promise<Costs> {
  return readParsed(["costs", "31"], (s) => parseCosts(s));
}

// The journal of the last `days` days (`deploys journal export --since`), newest first. A local file; no network.
export function journalRows(days = 90): Promise<JournalRow[]> {
  return readParsed(
    ["journal", "export", "--since", sinceDate(new Date(), days)],
    (s) => (/^\s*"?at"?,/i.test(s) ? parseJournal(s) : null),
    TIMEOUT.quick,
  );
}

// `deploys guard status --json`: is the guard on, what it did last, the allowances. Reads only; it never runs the guard.
export function guardStatus(): Promise<Guard> {
  return readParsed(["guard", "status", "--json"], parseGuard, TIMEOUT.quick);
}

// `deploys freeze --json`: the closed times of window.json and whether deploys are closed now. A local file.
export function freezeStatus(): Promise<Freeze> {
  return readParsed(["freeze", "--json"], parseFreeze, TIMEOUT.quick);
}

// `deploys timeline --days 7 --json`: what happened, newest first. A local file; no network.
export function timelineEntries(days = 7): Promise<TimelineEntry[]> {
  return readParsed(["timeline", "--days", String(days), "--limit", "1000", "--json"], parseTimeline, TIMEOUT.quick);
}
