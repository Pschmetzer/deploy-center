// The parts of the extension that need no Raycast API: what the CLI's output means, labels and
// counts. Tested with node --test (test/text.test.ts), like the VS Code extension's model.ts.
import type { ChangedProject } from "./deploys";

export type DeploysErrorKind = "missing" | "auth" | "timeout" | "failed";

export function clean(s: string): string {
  // eslint-disable-next-line no-control-regex
  return s.replace(/\x1b\[[0-9;]*m/g, "").trim();
}

export function lastLines(s: string, n = 3): string {
  return clean(s)
    .split("\n")
    .map((l) => l.trim())
    .filter(Boolean)
    .slice(-n)
    .join("\n");
}

const AUTH_PATTERNS = [
  /not logged in/i,
  /vercel login/i,
  /No Render API key/i,
  /Render did not accept/i,
  /gh auth login/i,
  // An HTTP status, not any 401 (a commit "Fix #401" or a project named api-403 is no login error).
  /\bHTTP\s*(401|403)\b/i,
  /unauthori[sz]ed/i,
  /invalid token/i,
];

// Only stderr: stdout carries commit messages and project names, which can say anything.
export function classify(stderr: string): DeploysErrorKind {
  return AUTH_PATTERNS.some((re) => re.test(stderr)) ? "auth" : "failed";
}

export function isFailedState(state: string | null | undefined): boolean {
  return /fail|error|crash|unhealthy|degraded|abandon|reject/i.test(state ?? "");
}

// The shared phase the CLI gives decides (queued, building, ready, failed, canceled); the platform's own word only
// where a CLI gives none.
export function isFailed(p: { state: string | null; phase?: string | null }): boolean {
  return typeof p.phase === "string" ? p.phase === "failed" : isFailedState(p.state);
}

const LABELS: Record<string, string> = {
  vercel: "Vercel",
  render: "Render",
  netlify: "Netlify",
  cloudflare: "Cloudflare",
  amplify: "AWS Amplify",
  digitalocean: "DigitalOcean",
  coolify: "Coolify",
  hook: "Deploy hook",
};

// "Vercel", "AWS Amplify"; an unknown provider id as it is, first letter upper case.
export function platformLabel(p: string): string {
  return LABELS[p] ?? p.charAt(0).toUpperCase() + p.slice(1);
}

export function plural(n: number, word: string): string {
  return `${n} ${word}${n === 1 ? "" : "s"}`;
}

export function commitsText(p: ChangedProject): string {
  if (p.rewritten) return "branch rewritten";
  if (p.pendingCommits == null) return "? commits";
  return plural(p.pendingCommits, "commit") + (p.pendingPartial ? "+" : "");
}

/** "12 commits", or "12+ commits" when some project's count is not known (the sum is then a floor). */
export function commitsSum(n: number, partial: boolean): string {
  return partial ? `${n}+ commits` : plural(n, "commit");
}

export function prsText(p: ChangedProject): string | undefined {
  if (p.pendingPRs == null || p.pendingPRs === 0) return undefined;
  return plural(p.pendingPRs, "PR");
}

// "4 commits, 2 PRs waiting, the oldest since 3 days" for alerts and toasts.
export function waitingSentence(p: ChangedProject): string {
  const parts = [commitsText(p), prsText(p)].filter(Boolean).join(", ");
  const age = p.oldestPendingAt ? `, oldest from ${new Date(p.oldestPendingAt * 1000).toLocaleString()}` : "";
  return `${parts} waiting${age}.`;
}

// Oldest first: what has waited longest comes first.
// What the AI tool get-waiting says about a project. The commit goes back into the deploy tool as it is.
export function toolRow(p: ChangedProject, mask: (s: string) => string) {
  return {
    project: p.projectRef,
    platform: p.platform,
    waiting: waitingSentence(p),
    commit: p.headSha ?? null,
    commitMessage: p.headMsg ? mask(p.headMsg).slice(0, 200) : null,
  };
}

// The one waiting project an AI asked to deploy, only at the commit it (and so the person) saw. Anything else is a problem.
export function pickWaiting(
  list: ChangedProject[],
  project: string,
  commit: string,
): { project: ChangedProject } | { problem: string } {
  const hits = list.filter((p) => p.projectRef === project);
  if (hits.length !== 1)
    return { problem: "That project is not in the list of waiting projects. Call get-waiting again." };
  if (!/^[0-9a-f]{7,64}$/i.test(commit)) return { problem: "The commit from get-waiting is missing." };
  if (hits[0].headSha !== commit)
    return { problem: "The newest commit of the branch is another one by now. Call get-waiting again." };
  return { project: hits[0] };
}

// The one project an AI asked about, as get-waiting or get-status named it; platform:name works for every project.
export function pickProject<T extends { name: string; platform: string; projectRef: string }>(
  list: T[],
  project: string,
): { project: T } | { problem: string } {
  const hits = list.filter((p) => p.projectRef === project || `${p.platform}:${p.name}` === project);
  if (hits.length !== 1)
    return { problem: "No project, or more than one, has that name. Call get-status and use its \"project\"." };
  return { project: hits[0] };
}

// What get-rollback-preview answers, chosen as the Rollback Preview view chooses: the deploy the platform named,
// otherwise a guess from the history.
export function rollbackAnswer(history: HistoryEntry[], dry: RollbackDry | null) {
  const { current, target } = rollbackPreview(history);
  const named = dry?.known ? dry : null;
  return {
    live: current ? historyLine(current) : null,
    wouldGoBackTo: named ? rollbackDryLine(named) : target ? historyLine(target) : null,
    source: named ? "named by the platform" : target ? "a guess from the history" : null,
    ...(named?.wasLive === false ? { neverLive: true } : {}),
  };
}

// One project as `deploys <platform> json --one <name>` answered it just now.
export type FreshRow = ChangedProject & { changed?: boolean; fetchError?: string | null; headError?: string | null };

// What a deploy is asked about and pinned to: the fresh row, never the cached one (its commit can be hours old, and
// pinning it would put older code live). A read that says too little is a problem, and then nothing is started.
export function freshTarget(
  rows: FreshRow[],
  p: { name: string; platform: string; headSha?: string | null },
): { row: FreshRow } | { problem: string } {
  const row = rows.find((x) => x.name === p.name);
  if (!row) return { problem: `${p.name} was not in the answer of a fresh read.` };
  const error = row.fetchError ?? row.headError;
  if (error) return { problem: error };
  if (p.headSha && !row.headSha) return { problem: "The newest commit of its branch could not be read." };
  return { row };
}

export function sortByAge(list: ChangedProject[]): ChangedProject[] {
  return [...list].sort((a, b) => (a.oldestPendingAt ?? Infinity) - (b.oldestPendingAt ?? Infinity));
}

// What `deploys plan --json` says about the next deploy (only the sum is used here).
// What `deploys idle --json` returns per project.
export interface IdleProject {
  name: string;
  platform: string;
  lastAt: number | null; // Unix seconds, null: never deployed
  days: number | null;
}

/** "never deployed" or "142 days idle" (one day: "1 day idle"). */
export function idleText(days: number | null | undefined): string {
  if (days === null || days === undefined) return "never deployed";
  return `${days} ${days === 1 ? "day" : "days"} idle`;
}

export interface PlanTotal {
  builds: number;
  usd: number | null;
  unpriced?: number;
}

// "≈ $1.20" for the sum of the next deploy; "" when there is no estimate. A sum with unpriced
// builds says so ("≈ $1.20 + 1 unpriced"), as the estimate then covers only part of the run.
export function costText(t: PlanTotal | null | undefined): string {
  if (!t || typeof t.usd !== "number" || !Number.isFinite(t.usd) || t.builds <= 0) return "";
  const usd = `≈ $${(Math.round(t.usd * 100) / 100).toFixed(2)}`;
  return (t.unpriced ?? 0) > 0 ? `${usd} + ${t.unpriced} unpriced` : usd;
}

// The environment for `deploys`: an allowlist, like the MCP server's. Everything else of Raycast's
// (other extensions' tokens, model keys, agents) stays out; GIT_ASKPASS and GIT_SSH_COMMAND run programs.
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
const NEVER_PASS =
  /^(?:BASH_ENV|ENV|SHELLOPTS|BASHOPTS|PS4|IFS|PROMPT_COMMAND|CDPATH|GLOBIGNORE|NODE_OPTIONS|LD_[A-Z_]*|DYLD_[A-Z_]*|BASH_FUNC_.*|GIT_ASKPASS|SSH_ASKPASS|GIT_SSH|GIT_SSH_COMMAND|GIT_EXEC_PATH|GIT_CONFIG_[A-Z_]*)$/;
function passEnv(env: NodeJS.ProcessEnv): Set<string> {
  return new Set(
    String(env.DEPLOYS_PASS_ENV ?? "")
      .split(",")
      .map((x) => x.trim())
      .filter((x) => /^[A-Za-z_][A-Za-z0-9_]{0,99}$/.test(x) && !NEVER_PASS.test(x)),
  );
}
export function cliEnv(env: NodeJS.ProcessEnv): NodeJS.ProcessEnv {
  const out: NodeJS.ProcessEnv = {};
  const pass = passEnv(env);
  for (const [k, v] of Object.entries(env)) if (FOR_CLI.test(k) || pass.has(k)) out[k] = v;
  return out;
}

// What `deploys plan --json` says per project (the next deploy, as an estimate). Read-only.
export interface PlanProject {
  name: string;
  platform: string;
  action?: string | null;
  usd?: number | null;
}

/** "$1.20" with two decimals; "?" when there is no price. */
export function usdText(usd: number | null | undefined): string {
  return typeof usd === "number" && Number.isFinite(usd) ? `$${(Math.round(usd * 100) / 100).toFixed(2)}` : "?";
}

const NOT_STARTED = new Set(["would-skip", "held-by-rule"]);

/** "about $0.80", or "would not start" for a project the plan leaves out. */
export function planRowText(p: PlanProject): string {
  return NOT_STARTED.has(p.action ?? "") ? "would not start" : `about ${usdText(p.usd)}`;
}

// What `deploys history <project> <n> --json` returns per deploy (only the fields used here).
export interface HistoryEntry {
  when?: string | null;
  state?: string | null;
  commit?: string | null;
  at?: number | null; // Unix seconds
  // Vercel: "production" or "preview"; other hosts leave it out and mark a preview below.
  target?: string | null;
  // Cloudflare: "production" or "preview"; Coolify: "production" or "pr-12".
  env?: string | null;
  // Netlify: "production", "deploy-preview" or "branch-deploy". Other hosts: what started the deploy.
  trigger?: string | null;
}

const WENT_LIVE = /^(ready|live|succe|success|active|deactivated|finished|healthy|finalized|superseded)/i;

const isProduction = (d: HistoryEntry) =>
  (d.target == null || d.target === "production") &&
  !/^(preview|pr-\d+)$/.test(d.env ?? "") &&
  d.trigger !== "deploy-preview" &&
  d.trigger !== "branch-deploy";

export interface RollbackPreview {
  // The newest production deploy that went live: what is live now, as far as the history says.
  current: HistoryEntry | null;
  // The newest earlier deploy that went live with another commit: what production would go back to. null: none in the list.
  target: HistoryEntry | null;
}

/**
 * The deploy that is live and the one a rollback would restore (newest first, as the CLI lists them). Previews
 * and failed or running builds are never either: a rollback goes from one production deploy that went live to
 * the one before. An older deploy of the same commit would change nothing, so it is skipped. Nothing is rolled back.
 */
export function rollbackPreview(list: HistoryEntry[] | null | undefined): RollbackPreview {
  const l = (Array.isArray(list) ? list : []).filter((d) => d && isProduction(d) && WENT_LIVE.test(d.state ?? ""));
  const current = l[0] ?? null;
  const target = current ? (l.slice(1).find((d) => !current.commit || d.commit !== current.commit) ?? null) : null;
  return { current, target };
}

// ---- capabilities and the CLI's own rollback answer ----

/** What a platform can do from here, as `deploys providers --json` says (caps). */
export interface Caps {
  preview: boolean;
  rollback: boolean;
  cancel: boolean;
  sha: boolean;
  /** Left out for a new build (and by an older CLI). */
  means?: "rebuild" | "restart" | "release";
}

/** What a deploy does, said before and after it, where it is not a new build; "" for a build. */
export function meansNote(means: Caps["means"]): string {
  if (means === "restart") return "Only a restart: nothing is built, a merged change does not go live.";
  if (means === "rebuild") return "Builds what is already defined there again; your newest commit may not be in it.";
  if (means === "release") return "Releases an existing version: nothing is built.";
  return "";
}

/** `deploys providers --json` read into caps per provider id; null when it is not that list. */
export function parseCaps(stdout: string): Map<string, Caps> | null {
  let v: unknown;
  try {
    v = JSON.parse(stdout);
  } catch {
    return null;
  }
  if (!Array.isArray(v)) return null;
  const out = new Map<string, Caps>();
  for (const row of v) {
    if (!row || typeof row !== "object") continue;
    const { id, caps, deployMeans } = row as { id?: unknown; caps?: unknown; deployMeans?: unknown };
    if (typeof id !== "string" || !caps || typeof caps !== "object") continue;
    const c = caps as Record<string, unknown>;
    out.set(id, {
      preview: c.preview === true,
      rollback: c.rollback === true,
      cancel: c.cancel === true,
      sha: c.sha === true,
      ...(deployMeans === "rebuild" || deployMeans === "restart" || deployMeans === "release" ? { means: deployMeans } : {}),
    });
  }
  return out.size ? out : null;
}

/**
 * Whether this CLI knows `rollback <p> --dry-run` (0.17.0 and later), from its own help. An older one passed every
 * argument on to the platform's rollback, so `--dry-run` there could really roll back: never send it unless named.
 */
export function helpHasRollbackDry(help: string): boolean {
  return /^\s*deploys rollback <p>[^\n]*--dry-run/m.test(help);
}

/** What `deploys rollback <p> --dry-run --json` says. known: the platform named the deploy its rollback picks. */
export interface RollbackDry {
  known: boolean;
  id: string | null;
  sha: string | null;
  createdAt: number | null; // Unix seconds
  wasLive: boolean | null;
  liveId: string | null;
}

/** Null unless it is that answer and says nothing started. */
export function parseRollbackDry(stdout: string): RollbackDry | null {
  let v: unknown;
  try {
    v = JSON.parse(stdout.trim());
  } catch {
    return null;
  }
  if (!v || typeof v !== "object" || Array.isArray(v)) return null;
  const o = v as Record<string, unknown>;
  if (o.started !== false || typeof o.known !== "boolean") return null;
  const tg = o.target && typeof o.target === "object" ? (o.target as Record<string, unknown>) : {};
  const s = (x: unknown) => (typeof x === "string" && x ? x : null);
  return {
    known: o.known && s(tg.id) !== null,
    id: s(tg.id),
    sha: s(tg.sha),
    createdAt: typeof tg.createdAt === "number" && Number.isFinite(tg.createdAt) ? tg.createdAt : null,
    wasLive: typeof tg.wasLive === "boolean" ? tg.wasLive : null,
    liveId: s(tg.liveId),
  };
}

/** "dpl_old · aaaa111 · 16.11.2025, 08:30" for the deploy the platform named. */
export function rollbackDryLine(d: RollbackDry): string {
  const when = d.createdAt !== null ? new Date(d.createdAt * 1000).toLocaleString() : "";
  return [d.sha ? d.sha.slice(0, 7) : "", d.id ?? "", when].filter(Boolean).join(" · ");
}

/** "abc1234 · READY · 2 h ago"-style line for one deploy: commit (7 characters), state, and the time when known. */
export function historyLine(d: HistoryEntry): string {
  const when = typeof d.at === "number" && d.at > 0 ? new Date(d.at * 1000).toLocaleString() : (d.when ?? "");
  return [(d.commit ?? "").slice(0, 7), d.state ?? "", when].filter(Boolean).join(" · ");
}

// ---- what `deploys preview <p> --json` says before a deploy (it starts nothing) ----

export interface DeployPreview {
  verdict: string;
  risk: { level: string; reasons: string[] };
  freeze: { denied: boolean; reason: string | null };
  rule: { name: string; action: string } | null;
  budget: { monthlyUsd: number | null; spentUsd: number | null; over: boolean } | null;
  checklist: string[];
}

/** Null unless it is that answer and says it started nothing. */
export function parseDeployPreview(stdout: string): DeployPreview | null {
  let v: unknown;
  try {
    v = JSON.parse(stdout.trim());
  } catch {
    return null;
  }
  if (!v || typeof v !== "object" || Array.isArray(v)) return null;
  const o = v as Record<string, unknown>;
  if (o.startedNothing !== true || typeof o.verdict !== "string") return null;
  const obj = (x: unknown) => (x && typeof x === "object" && !Array.isArray(x) ? (x as Record<string, unknown>) : null);
  const str = (x: unknown) => (typeof x === "string" && x ? x : null);
  const num = (x: unknown) => (typeof x === "number" && Number.isFinite(x) ? x : null);
  const strs = (x: unknown) =>
    Array.isArray(x) ? x.filter((y): y is string => typeof y === "string" && y !== "") : [];
  const risk = obj(o.risk);
  const freeze = obj(o.freeze);
  const rule = obj(o.rule);
  const budget = obj(o.budget);
  const ruleName = str(rule?.name);
  const ruleAction = str(rule?.action);
  return {
    verdict: o.verdict,
    risk: { level: str(risk?.level) ?? "unknown", reasons: strs(risk?.reasons).slice(0, 5) },
    freeze: { denied: freeze?.denied === true, reason: str(freeze?.reason) },
    rule: ruleName && ruleAction ? { name: ruleName, action: ruleAction } : null,
    budget: budget
      ? { monthlyUsd: num(budget.monthlyUsd), spentUsd: num(budget.spentUsd), over: budget.over === true }
      : null,
    checklist: strs(o.checklist).slice(0, 8),
  };
}

/** The lines the deploy question adds: what would stop it, the risk with its reasons, the checklist. */
export function deployPreviewLines(pv: DeployPreview | null): string[] {
  if (!pv) return [];
  const out: string[] = [];
  if (pv.freeze.denied)
    out.push(`The deploy window is closed (${pv.freeze.reason ?? "closed time"}): the start will be refused.`);
  if (pv.rule?.action === "hold") out.push(`Rule "${pv.rule.name}" says hold.`);
  if (pv.budget?.over)
    out.push(`Over the monthly budget: ${usdText(pv.budget.spentUsd)} of ${usdText(pv.budget.monthlyUsd)} spent.`);
  const word = { red: "high", yellow: "medium", green: "low" }[pv.risk.level];
  if (word) out.push(`Risk: ${word}${pv.risk.reasons.length ? ` · ${pv.risk.reasons.join(" · ")}` : ""}`);
  if (pv.checklist.length) out.push(`Your checklist: ${pv.checklist.join(" · ")}`);
  return out;
}

// `deploys domains --json`: every address of every project with the days its TLS certificate has left.
export type CertState = "expired" | "warn" | "unknown" | "ok";
export interface DomainCert {
  platform: string;
  name: string;
  host: string;
  kind: "custom" | "platform";
  daysLeft: number | null;
  state: CertState;
}
const CERT_ORDER: CertState[] = ["expired", "warn", "unknown", "ok"];

// The rows, the ones to act on first: expired, then renew soon (fewest days first), unknown, ok. Anything malformed
// is left out; a state the CLI does not send is read from the days.
export function parseDomains(v: unknown): { warnDays: number; domains: DomainCert[] } | null {
  if (!v || typeof v !== "object" || !Array.isArray((v as { domains?: unknown }).domains)) return null;
  const o = v as { warnDays?: unknown; domains: unknown[] };
  const warnDays = typeof o.warnDays === "number" && o.warnDays > 0 ? o.warnDays : 30;
  const domains: DomainCert[] = [];
  for (const d of o.domains) {
    if (!d || typeof d !== "object") continue;
    const r = d as Record<string, unknown>;
    if (typeof r.host !== "string" || !r.host || typeof r.name !== "string" || typeof r.platform !== "string") continue;
    const daysLeft = typeof r.daysLeft === "number" && Number.isFinite(r.daysLeft) ? r.daysLeft : null;
    const state: CertState = CERT_ORDER.includes(r.state as CertState)
      ? (r.state as CertState)
      : daysLeft === null
        ? "unknown"
        : daysLeft < 0
          ? "expired"
          : daysLeft < warnDays
            ? "warn"
            : "ok";
    domains.push({
      platform: r.platform,
      name: r.name,
      host: r.host,
      kind: r.kind === "platform" ? "platform" : "custom",
      daysLeft,
      state,
    });
  }
  domains.sort(
    (a, b) =>
      CERT_ORDER.indexOf(a.state) - CERT_ORDER.indexOf(b.state) ||
      (a.daysLeft ?? Infinity) - (b.daysLeft ?? Infinity) ||
      a.host.localeCompare(b.host),
  );
  return { warnDays, domains };
}

export function certDaysText(d: DomainCert): string {
  if (d.daysLeft === null) return "could not be read";
  if (d.daysLeft < 0) return `expired ${plural(-d.daysLeft, "day")} ago`;
  if (d.daysLeft === 0) return "expires today";
  return `${plural(d.daysLeft, "day")} left`;
}

// A project `changed` leaves out on purpose. `key` is what was snoozed or ignored (a name, or platform:name) and
// takes it back; `until` (Unix seconds) is set for a snooze only.
export interface Hidden {
  key: string;
  until?: number;
}

// The answers of `deploys ignore --list --json` and `snooze --list --json`, ignored first: it is for good.
export function parseHidden(ignored: unknown, snoozed: unknown): Hidden[] {
  const list = <T>(v: unknown) => (Array.isArray(v) ? (v as T[]) : []);
  return [
    ...list<unknown>(ignored).flatMap((key) => (typeof key === "string" ? [{ key }] : [])),
    ...list<{ name?: unknown; until?: unknown }>(snoozed).flatMap((s) =>
      typeof s?.name === "string" && typeof s.until === "number" ? [{ key: s.name, until: s.until }] : [],
    ),
  ];
}

export function hiddenBy(p: { platform: string; name: string }, hidden: Hidden[]): Hidden | undefined {
  return hidden.find((h) => h.key === p.name || h.key === `${p.platform}:${p.name}`);
}

export function hiddenText(h: Hidden): string {
  return h.until === undefined
    ? "Ignored"
    : `Snoozed until ${localDayTime(new Date(h.until * 1000).toISOString()).join(" ")}`;
}

// "app-web is left out of changed and deploy-changed until 2026-12-13 09:00; back sooner: …" → "until 2026-12-13 09:00".
export function snoozeUntil(said: string): string | undefined {
  const m = /until (\d{4}-\d{2}-\d{2} \d{2}:\d{2})/.exec(said);
  return m ? `until ${m[1]}` : undefined;
}

// The journal's ISO time as day and time on this computer: ["2026-11-19", "10:30"]. An unreadable time stays as it is.
export function localDayTime(at: string): [string, string] {
  const d = new Date(at);
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/.test(at) || Number.isNaN(d.getTime()))
    return [at.slice(0, 10), at.slice(11, 16)];
  const two = (n: number) => String(n).padStart(2, "0");
  return [
    `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`,
    `${two(d.getHours())}:${two(d.getMinutes())}`,
  ];
}

// One look at a started build: keep waiting, or how it ended. Eight looks (two minutes) for the build to show up,
// so the deploy before is not reported as this one.
export function followStep(
  p: { building: boolean; state: string | null; phase?: string | null } | undefined,
  seenBuilding: boolean,
  looks: number,
): "wait" | "live" | "failed" | "canceled" | "gone" {
  if (!p) return "gone";
  if (p.building || (!seenBuilding && looks < 8)) return "wait";
  if (typeof p.phase === "string" ? p.phase === "canceled" : /cancel/i.test(p.state ?? "")) return "canceled";
  return isFailed(p) ? "failed" : "live";
}

// What a run of deploy-changed did beyond the shown list: started without being shown, and shown but not started.
export function planDrift(
  shown: { platform: string; name: string }[],
  rows: { platform: string; name: string; action: string }[],
): { extra: string[]; missing: string[] } {
  const key = (p: { platform: string; name: string }) => `${p.platform}/${p.name}`;
  const want = new Set(shown.map(key));
  const got = new Set(rows.map(key));
  return {
    extra: rows.filter((r) => r.action === "started" && !want.has(key(r))).map((r) => r.name),
    missing: shown.filter((p) => !got.has(key(p))).map((p) => p.name),
  };
}

// The GitHub compare address in `deploys diff`'s text, if it prints one.
export function compareURL(diff: string | null | undefined): string | null {
  return /https:\/\/github\.com\/[\w.-]+\/[\w.-]+\/compare\/[\w./~^-]+/.exec(diff ?? "")?.[0] ?? null;
}

// ---- is it live yet (`deploys is-live <ref> --exit-zero --json`) ----

export type LiveState = "live" | "waiting" | "unknown";
export interface LiveRow {
  project: string;
  platform: string;
  state: LiveState;
  liveSince: string | null;
}
export interface LiveAnswer {
  commit: string | null;
  pr: string | null;
  merged: boolean;
  projects: LiveRow[];
}

// A commit (7 to 40 hex digits) or a pull request (#42 or 42), as `deploys is-live` takes it; null for anything else.
export function isLiveRef(s: string): string | null {
  const x = s.trim();
  if (/^[0-9]{1,7}$/.test(x)) return `#${x}`;
  return /^([0-9a-f]{7,40}|#[0-9]{1,7})$/i.test(x) ? x : null;
}

// The answer, live first, then waiting, then unknown; malformed rows are left out.
export function parseIsLive(v: unknown): LiveAnswer | null {
  if (!v || typeof v !== "object" || !Array.isArray((v as { projects?: unknown }).projects)) return null;
  const o = v as { commit?: unknown; pr?: unknown; merged?: unknown; projects: unknown[] };
  const order: LiveState[] = ["live", "waiting", "unknown"];
  const projects: LiveRow[] = [];
  for (const p of o.projects) {
    if (!p || typeof p !== "object") continue;
    const r = p as Record<string, unknown>;
    if (typeof r.project !== "string" || !r.project) continue;
    const state: LiveState = r.state === "live" || r.state === "waiting" ? r.state : "unknown";
    projects.push({
      project: r.project,
      platform: typeof r.platform === "string" ? r.platform : "",
      state,
      liveSince: typeof r.liveSince === "string" && r.liveSince ? r.liveSince : null,
    });
  }
  projects.sort((a, b) => order.indexOf(a.state) - order.indexOf(b.state) || a.project.localeCompare(b.project));
  return {
    commit: typeof o.commit === "string" && o.commit ? o.commit : null,
    pr: typeof o.pr === "string" && o.pr ? o.pr : null,
    merged: o.merged !== false,
    projects,
  };
}

// One line for the navigation title and the copied summary.
export function isLiveSummary(a: LiveAnswer, asked: string): string {
  if (!a.merged) return `${asked} is not merged: nothing of it can be live`;
  if (!a.projects.length) return `No project's repo holds ${asked}`;
  const live = a.projects.filter((p) => p.state === "live").length;
  return live === a.projects.length
    ? `${asked} is live on every project (${live})`
    : `${asked} is live on ${live} of ${plural(a.projects.length, "project")}`;
}

// ---- site checks (`deploys site-check --exit-zero --json`) ----

export interface SiteCheckRow {
  title: string;
  detail: string;
  // The page and the project this row is about, where the check says.
  url?: string;
  project?: string;
}

/** The address and project of one problem row, from the site or domain the check listed under its title. */
export function siteRowTarget(x: Record<string, unknown>, title: string): { url?: string; project?: string } {
  const all = [x.sites, x.domains].flatMap((v) => (Array.isArray(v) ? (v as Record<string, unknown>[]) : []));
  const s = all.find((e) => e && [e.host, e.name, e.project].includes(title));
  if (!s) return {};
  const text = (v: unknown) => (typeof v === "string" ? v : "");
  const url = /^https?:\/\/\S+$/.test(text(s.url))
    ? text(s.url)
    : /^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$/.test(text(s.host))
      ? `https://${text(s.host)}`
      : "";
  const project = text(s.project) || text(s.name);
  return { ...(url ? { url } : {}), ...(project ? { project } : {}) };
}
export interface SiteCheck {
  id: string;
  title: string;
  command: string;
  ran: boolean;
  summary: string;
  rows: SiteCheckRow[];
}
export interface SiteChecks {
  checks: SiteCheck[];
  problems: number;
}

type Obj = Record<string, unknown>;
const scObj = (v: unknown): Obj | null => (v && typeof v === "object" && !Array.isArray(v) ? (v as Obj) : null);
const scList = (v: unknown): Obj[] => (Array.isArray(v) ? v.map(scObj).filter((x): x is Obj => x !== null) : []);
const scStr = (v: unknown): string => (typeof v === "string" ? v : "");
const scNum = (v: unknown): number => (typeof v === "number" && Number.isFinite(v) ? v : 0);
const scStrs = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string") : []);

// The checks, each with what needs a look; a check that could not run says so. Null for anything else.
export function parseSiteCheck(v: unknown): SiteChecks | null {
  const o = scObj(v);
  if (!o || !("dns" in o) || !("seo" in o)) return null;
  const checks: SiteCheck[] = [];
  const add = (
    id: string,
    title: string,
    command: string,
    f: (x: Obj) => { summary: string; rows: SiteCheckRow[] },
  ) => {
    const x = scObj(o[id]);
    if (!(id in o) && id !== "dns" && id !== "seo") return; // an older CLI without this check
    if (!x) {
      checks.push({ id, title, command, ran: false, summary: `Could not run (deploys ${command})`, rows: [] });
      return;
    }
    const out = f(x);
    checks.push({
      id,
      title,
      command,
      ran: true,
      ...out,
      rows: out.rows.map((r) => ({ ...r, ...siteRowTarget(x, r.title) })),
    });
  };
  add("dns", "DNS", "dns-check", (x) => {
    const all = scList(x.domains);
    const bad = all.filter((d) => d.state === "elsewhere" || d.state === "none");
    return {
      summary: bad.length
        ? `${bad.length} of ${plural(all.length, "domain")} not pointing at their host`
        : `${plural(all.length, "domain")}, all point at their host`,
      rows: bad.map((d) => ({
        title: scStr(d.host),
        detail:
          d.state === "none"
            ? "No record: the name does not resolve"
            : `Points at ${scStrs(d.pointsTo).join("/")}, not ${scStr(d.platform)}`,
      })),
    };
  });
  add("seo", "Search engines", "seo-check", (x) => {
    const all = scList(x.sites);
    const bad = all.filter((s) => s.state === "hidden");
    return {
      summary: bad.length
        ? `${bad.length} of ${plural(all.length, "site")} hidden from search engines`
        : `${plural(all.length, "site")}, all indexable`,
      rows: bad.map((s) => ({ title: scStr(s.name), detail: `Hidden: ${scStrs(s.hidden).join(", ")}` })),
    };
  });
  add("headers", "Security headers", "headers-check", (x) => {
    const all = scList(x.sites).filter((s) => s.state !== "down");
    const bad = all.filter((s) => s.state === "weak");
    const grades = all.map((s) => `${scStr(s.name)} ${scStr(s.grade) || "–"}`).join(", ");
    return {
      summary:
        (grades || "No site answered") + (bad.length ? ` (${bad.length} without HSTS and frame protection)` : ""),
      rows: bad.map((s) => ({
        title: scStr(s.name),
        detail: `Grade ${scStr(s.grade) || "–"}, missing: ${scStrs(s.missing).join(", ")}`,
      })),
    };
  });
  add("redirects", "Redirects", "redirect-check", (x) => {
    const all = scList(x.domains);
    const bad = all.filter((d) => d.state === "problem");
    return {
      summary: bad.length
        ? `${bad.length} of ${plural(all.length, "domain")} redirect badly`
        : `${plural(all.length, "domain")}, each leads to one https address`,
      rows: bad.map((d) => ({ title: scStr(d.host), detail: scStrs(d.problems).join("; ") })),
    };
  });
  add("mixed", "Mixed content", "mixed-content", (x) => {
    const bad = scList(x.sites).filter((s) => scList(s.blocked).length + scList(s.warned).length > 0);
    return {
      summary:
        scNum(x.blocked) + scNum(x.warned)
          ? `${scNum(x.blocked)} blocked, ${scNum(x.warned)} warned`
          : "No http:// resources",
      rows: bad.map((s) => ({
        title: scStr(s.project),
        detail: `${scList(s.blocked).length} blocked, ${scList(s.warned).length} warned`,
      })),
    };
  });
  add("cookies", "Cookies", "cookie-check", (x) => {
    const bad = scList(x.sites).filter((s) => scNum(s.weak) > 0);
    return {
      summary: scNum(x.weak)
        ? `${scNum(x.weak)} of ${plural(scNum(x.cookies), "cookie")} weak`
        : `${plural(scNum(x.cookies), "cookie")}, none weak`,
      rows: bad.map((s) => ({
        title: scStr(s.project),
        detail: `Weak: ${scList(s.cookies)
          .filter((c) => c.state === "weak")
          .map((c) => scStr(c.name))
          .join(", ")}`,
      })),
    };
  });
  add("cache", "Caching", "cache-check", (x) => {
    const bad = scList(x.sites).filter((s) => scNum(s.problems) > 0);
    return {
      summary: scNum(x.problems)
        ? `${plural(scNum(x.problems), "cache")} too long`
        : "A deploy reaches browsers at once",
      rows: bad.map((s) => ({
        title: scStr(s.project),
        detail: `${plural(scNum(s.problems), "problem")}: deploys cache-check ${scStr(s.project)}`,
      })),
    };
  });
  add("compression", "Compression", "compress-check", (x) => {
    const bad = scList(x.sites).filter((s) => scNum(s.problems) > 0);
    return {
      summary: scNum(x.problems)
        ? `${plural(scNum(x.problems), "file")} sent uncompressed`
        : "Text files are sent compressed",
      rows: bad.map((s) => ({
        title: scStr(s.project),
        detail: `${plural(scNum(s.problems), "file")} sent uncompressed`,
      })),
    };
  });
  add("meta", "Head tags", "meta-check", (x) => {
    const bad = scList(x.sites).filter((s) => scStrs(s.problems).length > 0);
    return {
      summary: scNum(x.problems)
        ? `${plural(scNum(x.problems), "tag")} to fix`
        : "Title, viewport, canonical and preview image in order",
      rows: bad.map((s) => ({ title: scStr(s.project), detail: scStrs(s.problems).join("; ") })),
    };
  });
  add("tls", "TLS versions", "tls-check", (x) => {
    const bad = scList(x.sites).filter((s) => scStrs(s.problems).length > 0);
    return {
      summary: scNum(x.problems)
        ? `${plural(bad.length || scNum(x.problems), "site")} accepting TLS 1.0 or 1.1`
        : "No site accepts TLS 1.0 or 1.1",
      rows: bad.map((s) => ({ title: scStr(s.project), detail: scStrs(s.problems).join("; ") })),
    };
  });
  add("notfound", "Missing pages", "notfound-check", (x) => {
    const bad = scList(x.sites).filter((s) => scStrs(s.problems).length > 0);
    return {
      summary: scNum(x.problems)
        ? `${plural(bad.length || scNum(x.problems), "site")} not answering 404`
        : "A missing page answers 404",
      rows: bad.map((s) => ({ title: scStr(s.project), detail: scStrs(s.problems).join("; ") })),
    };
  });
  add("securitytxt", "security.txt", "security-txt", (x) => {
    const bad = scList(x.sites).filter((s) => scStrs(s.problems).length > 0);
    const missing = scNum(x.missing);
    return {
      summary: scNum(x.problems)
        ? `${plural(scNum(x.problems), "thing")} to fix`
        : missing
          ? `Valid where there is one; ${plural(missing, "site")} without`
          : "Valid on every site",
      rows: bad.map((s) => ({ title: scStr(s.project), detail: scStrs(s.problems).join("; ") })),
    };
  });
  add("images", "Images", "image-check", (x) => {
    const bad = scList(x.sites).filter((s) => scNum(s.problems) > 0);
    return {
      summary: scNum(x.problems)
        ? `${plural(scNum(x.problems), "image problem")}`
        : `${plural(scNum(x.images), "image")}, each with alt text, loading, under 500 KB`,
      rows: bad.map((s) => ({ title: scStr(s.project), detail: plural(scNum(s.problems), "image problem") })),
    };
  });
  add("sitemap", "Sitemap", "sitemap-check", (x) => {
    const bad = scList(x.sites).filter((s) => scStrs(s.problems).length > 0);
    const without = scNum(x.without);
    return {
      summary: scNum(x.problems)
        ? `${plural(scNum(x.problems), "thing")} to fix`
        : without
          ? `In order where there is one; ${plural(without, "site")} without`
          : "Every site has one, its addresses answer",
      rows: bad.map((s) => ({ title: scStr(s.project), detail: scStrs(s.problems).join("; ") })),
    };
  });
  add("a11y", "Accessibility", "access-check", (x) => {
    const bad = scList(x.sites).filter((s) => scStrs(s.problems).length > 0);
    return {
      summary: scNum(x.problems)
        ? `${plural(scNum(x.problems), "thing")} to fix`
        : "Links, buttons and fields named, zoom allowed",
      rows: bad.map((s) => ({ title: scStr(s.project), detail: scStrs(s.problems).join("; ") })),
    };
  });
  // A check a newer CLI adds: its name and how many problems it counts.
  const known = new Set([...checks.map((c) => c.id), "problems", "failed"]);
  for (const id of Object.keys(o).filter((k) => !known.has(k))) {
    const x = scObj(o[id]);
    const n = x ? scNum(x.problems) + scNum(x.weak) + scNum(x.hidden) + scNum(x.blocked) : 0;
    checks.push({
      id,
      title: id.charAt(0).toUpperCase() + id.slice(1),
      command: "site-check",
      ran: x !== null,
      summary: x
        ? n
          ? `${plural(n, "problem")}: deploys site-check`
          : "Nothing to look at"
        : "Could not run (deploys site-check)",
      rows: [],
    });
  }
  return { checks, problems: scNum(o.problems) };
}

// One line for the navigation title and the copied summary.
export function siteCheckSummary(s: SiteChecks): string {
  const failed = s.checks.filter((c) => !c.ran).length;
  const head =
    s.problems === 0 ? "Site checks: nothing to look at" : `Site checks: ${plural(s.problems, "thing")} to look at`;
  return failed ? `${head} (${failed} could not run)` : head;
}

// The whole answer as Markdown, to paste into an issue or a chat.
export function siteCheckMarkdown(s: SiteChecks): string {
  const out = [`## ${siteCheckSummary(s)}`, ""];
  for (const c of s.checks) {
    out.push(`- **${c.title}**: ${c.summary}`);
    for (const r of c.rows) out.push(`  - ${r.title}: ${r.detail}`);
  }
  return out.join("\n");
}

// ---- why not live (`deploys why <project> --json`) ----

export interface WhyCheck {
  check: string;
  holds: boolean;
  says: string;
  clear: string | null;
}
export interface WhyNotLive {
  project: string;
  offline: boolean;
  upToDate?: boolean;
  checks: WhyCheck[];
}

// Each check with whether it holds the project back and the command that clears it. Null for anything else.
export function parseWhy(v: unknown): WhyNotLive | null {
  const o = scObj(v);
  if (!o || !Array.isArray(o.checks)) return null;
  const checks: WhyCheck[] = [];
  for (const x of o.checks) {
    const r = scObj(x);
    const says = r ? scStr(r.says) : "";
    if (!r || !says) continue;
    checks.push({ check: scStr(r.check), holds: r.holds === true, says, clear: scStr(r.clear) || null });
  }
  return { project: scStr(o.project), offline: o.offline === true, upToDate: o.upToDate === true, checks };
}

const whyEsc = (s: string) => s.replace(/[\\`*_[\]<>#|]/g, "\\$&");

// What holds the project back first (with the command that clears it), then what does not.
export function whyMarkdown(name: string, w: WhyNotLive): string {
  const held = w.checks.filter((c) => c.holds);
  const out = [
    `## ${whyEsc(name)} · ${w.upToDate ? "up to date: nothing new to deploy" : held.length ? `${plural(held.length, "thing")} ${held.length === 1 ? "holds" : "hold"} it back` : "nothing holds it back"}`,
    "",
  ];
  for (const c of held) {
    out.push(`- ✗ ${whyEsc(c.says)}`);
    if (c.clear) out.push(`  - \`${c.clear.replace(/`/g, "'")}\``);
  }
  for (const c of w.checks.filter((x) => !x.holds)) out.push(`- ✓ ${whyEsc(c.says)}`);
  if (!held.length && !w.upToDate) {
    out.push(
      "",
      w.offline ? "Nothing on this Mac holds it back." : "Nothing holds it back: deploy it when you are ready.",
    );
  }
  return out.join("\n");
}

// The commands that clear what holds, one per line ("" when nothing holds).
export function whyCommands(w: WhyNotLive): string {
  return w.checks
    .filter((c) => c.holds && c.clear)
    .map((c) => c.clear as string)
    .join("\n");
}
