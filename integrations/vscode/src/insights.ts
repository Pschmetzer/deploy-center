// What the read-only extras show: this month's costs, the deploy freeze, the commits waiting per
// project, and a preview of a rollback. Parsers and texts only (no vscode), so plain node tests them.
// None of this starts anything: it reads `deploys costs`, `freeze --json` and `history --json`.

import { count, t } from "./i18n";
import { age, platformLabel, Project } from "./model";

function rec(v: unknown): Record<string, unknown> | null {
  return v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
}
function obj(stdout: string): Record<string, unknown> | null {
  try { return rec(JSON.parse(stdout.trim())); } catch { return null; }
}
const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);
const str = (v: unknown): string | null => (typeof v === "string" && v !== "" ? v : null);
/** Text from a CLI or a commit message is shown as a label: no control characters, not too long. */
export function plain(s: string, max = 120): string {
  const x = s.replace(/[\u0000-\u001f\u007f]+/g, " ").replace(/\s+/g, " ").trim();
  return x.length > max ? x.slice(0, max - 1) + "…" : x;
}

// ---- costs ----

export interface MonthCost {
  /** "2026-11", UTC like the CLI's days. */
  month: string;
  usd: number;
  /** The part of it that is build time. */
  buildUsd: number | null;
  /** Days of the month the CLI could read. */
  days: number;
  /** Some days could not be read: the sum is a floor. */
  partial: boolean;
  currency: string;
}

/** The month of `now` as the CLI names it (UTC). */
export function monthKey(now: Date): string { return now.toISOString().slice(0, 7); }

/** `deploys costs 31`: the sum of the month of `now`. Null when the answer is not the CLI's or has no such month. */
export function parseMonthCost(stdout: string, now: Date = new Date()): MonthCost | null {
  const o = obj(stdout);
  if (!o || !Array.isArray(o.months)) return null;
  const key = monthKey(now);
  const m = o.months.map(rec).find((x) => x && x.month === key);
  const total = m ? num(m.total) : null;
  if (!m || total === null) return null;
  return {
    month: key, usd: total, buildUsd: num(m.build), days: num(m.days) ?? 0,
    partial: (num(o.missingDays) ?? 0) > 0, currency: str(o.currency) ?? "USD",
  };
}

const money = (n: number) => `$${(Math.round(n * 100) / 100).toFixed(2)}`;

/** The status bar text: "$(credit-card) $12.40". A floor gets a "+". */
export function costStatusText(c: MonthCost): string {
  return `$(credit-card) ${money(c.usd)}${c.partial ? "+" : ""}`;
}

export function costTooltip(c: MonthCost): string {
  const lines = [t("Vercel charges in {0}: {1}", c.month, money(c.usd))];
  if (c.buildUsd !== null) lines.push(t("of which builds: {0}", money(c.buildUsd)));
  if (c.partial) lines.push(t("Some days could not be read: the sum is a floor."));
  return lines.join("\n");
}

// ---- deploy freeze ----

export interface FreezeRule { n: number; days: string[] | null; from: string; to: string; reason: string | null }
export interface Freeze { configured: boolean; closedNow: boolean; reason: string | null; rules: FreezeRule[] }

/** `deploys freeze --json`. */
export function parseFreeze(stdout: string): Freeze | null {
  const o = obj(stdout);
  if (!o || typeof o.closedNow !== "boolean" || !Array.isArray(o.rules)) return null;
  const rules: FreezeRule[] = [];
  for (const r of o.rules) {
    const x = rec(r);
    if (!x) continue;
    rules.push({
      n: num(x.n) ?? rules.length + 1,
      days: Array.isArray(x.days) ? x.days.filter((d): d is string => typeof d === "string") : null,
      from: str(x.from) ?? "00:00", to: str(x.to) ?? "24:00", reason: str(x.reason),
    });
  }
  return { configured: o.configured === true || rules.length > 0, closedNow: o.closedNow, reason: str(o.reason), rules };
}

/** "fri 15:00–24:00 (release freeze)", or "every day …". */
export function ruleText(r: FreezeRule): string {
  const days = r.days && r.days.length ? r.days.join(",") : t("every day");
  return `${days} ${r.from}–${r.to}${r.reason ? ` (${plain(r.reason, 60)})` : ""}`;
}

/** The freeze status bar item: null when no closed time is set (nothing to show). */
export function freezeStatusText(f: Freeze | null): string | null {
  if (!f || !f.configured) return null;
  return f.closedNow ? t("$(lock) Deploys closed") : t("$(unlock) Deploy window open");
}

export function freezeTooltip(f: Freeze): string {
  const lines: string[] = [];
  lines.push(f.closedNow
    ? (f.reason ? t("Closed now: {0}. A deploy needs --force with a reason.", plain(f.reason, 80)) : t("Closed now. A deploy needs --force with a reason."))
    : t("Deploys are allowed now."));
  for (const r of f.rules) lines.push(`${r.n}. ${ruleText(r)}`);
  return lines.join("\n");
}

// ---- open outages: `deploys recovery --json` ----

export interface OpenOutage { name: string; platform: string; since: string | null }

/** The projects whose newest failure has no later deploy. Null when the text is not that answer. */
export function parseOutages(stdout: string): OpenOutage[] | null {
  const o = obj(stdout);
  if (!o || !Array.isArray(o.projects)) return null;
  const out: OpenOutage[] = [];
  for (const p of o.projects) {
    const x = rec(p);
    if (!x || num(x.open) !== 1) continue;
    out.push({ name: plain(str(x.name) ?? "?", 60), platform: plain(str(x.platform) ?? "", 20), since: str(x.openSince) });
  }
  return out;
}

/** The status bar text for open outages; null when there are none (nothing to show). */
export function outageStatusText(list: OpenOutage[] | null): string | null {
  if (!list || list.length === 0) return null;
  return `$(error) ${count(list.length, "{0} open outage", "{0} open outages")}`;
}

export function outageTooltip(list: OpenOutage[]): string {
  const lines = [t("A failed deploy with no deploy after it:")];
  for (const o of list.slice(0, 10)) lines.push(`${o.name}${o.since ? ` · ${timelineWhen(o.since)}` : ""}`);
  if (list.length > 10) lines.push(t("… and {0} more", list.length - 10));
  return lines.join("\n");
}

// ---- waiting commits per project ----

export interface PendingRow {
  project: Project;
  /** Null: waiting, count unknown. */
  commits: number | null;
  prs: number;
  /** Seconds the oldest waiting commit has waited, or null. */
  waitedSeconds: number | null;
}

/** The waiting projects, most commits first (unknown counts last), then oldest wait, then name. */
export function pendingRows(projects: Project[], now = Date.now() / 1000): PendingRow[] {
  return projects.filter((p) => p.waiting).map((p) => ({
    project: p, commits: p.pendingCommits, prs: p.pendingPRs ?? 0,
    waitedSeconds: p.oldestPendingAt ? Math.max(0, now - p.oldestPendingAt) : null,
  })).sort((a, b) =>
    (b.commits ?? -1) - (a.commits ?? -1) || (b.waitedSeconds ?? -1) - (a.waitedSeconds ?? -1)
    || a.project.name.localeCompare(b.project.name, undefined, { sensitivity: "base" }));
}

export function pendingLabel(r: PendingRow): string {
  return r.commits === null ? t("commits waiting (count unknown)") : count(r.commits, "{0} commit", "{0} commits");
}

/** The lines under a project: what the newest waiting commit says, PRs, how long it waited, the platform. */
export function pendingDetails(r: PendingRow): string[] {
  const lines: string[] = [];
  const p = r.project;
  if (p.headMsg) lines.push(`${p.headSha ? p.headSha.slice(0, 7) + " " : ""}${plain(p.headMsg)}`);
  else if (p.headSha) lines.push(p.headSha.slice(0, 7));
  if (r.prs > 0) lines.push(count(r.prs, "{0} pull request waiting", "{0} pull requests waiting"));
  if (r.waitedSeconds !== null) lines.push(t("waiting for {0}", age(r.waitedSeconds)));
  lines.push(platformLabel(p.platform) + (p.repo ? ` · ${p.repo}` : ""));
  return lines;
}

/** The total over the shown projects, for the view's description: "7 commits in 3 projects". */
export function pendingSummary(rows: PendingRow[]): string {
  if (!rows.length) return "";
  const known = rows.reduce((n, r) => n + (r.commits ?? 0), 0);
  const unknown = rows.some((r) => r.commits === null);
  const projects = count(rows.length, "{0} project", "{0} projects");
  return unknown ? t("{0}+ commits in {1}", known, projects) : known === 1 ? t("{0} commit in {1}", known, projects) : t("{0} commits in {1}", known, projects);
}

// ---- rollback preview ----

export interface HistoryRow { when: string | null; target: string | null; state: string | null; commit: string | null; source: string | null }
export interface RollbackPreview { current: HistoryRow; target: HistoryRow }

/** `deploys history <p> n --json`: every row the CLI gives, read as far as it goes. */
export function parseHistory(stdout: string): HistoryRow[] | null {
  let v: unknown;
  try { v = JSON.parse(stdout.trim()); } catch { return null; }
  if (!Array.isArray(v)) return null;
  return v.map(rec).filter((x): x is Record<string, unknown> => !!x).map((x) => ({
    when: str(x.when), state: str(x.state), commit: str(x.commit),
    // Cloudflare and Coolify mark a preview in env (preview, pr-12), Netlify in trigger.
    target: str(x.target) ?? (/^(preview|pr-\d+)$/.test(str(x.env) ?? "") || /^(deploy-preview|branch-deploy)$/.test(str(x.trigger) ?? "") ? "preview" : null),
    // Vercel says "source", Render "trigger".
    source: str(x.source) ?? str(x.trigger),
  }));
}

const GOOD = /^(ready|live|deactivated|succeed|succeeded|success|active|finished|healthy|finalized|superseded)$/i;

/**
 * What a rollback would do, worked out from the history only (newest first): the live deploy is the newest
 * good production one, and the rollback goes to the next good one of a different commit (an older deploy of
 * the same commit would change nothing). An estimate: the rollback command reads the platform again.
 * Null when there is nothing to go back to.
 */
export function rollbackPreview(rows: HistoryRow[]): RollbackPreview | null {
  // parseHistory gives every host's previews a target; Render has no previews in its history.
  const prod = rows.filter((r) => (r.target === null || r.target === "production") && r.state !== null && GOOD.test(r.state));
  const current = prod[0];
  if (!current) return null;
  const target = prod.slice(1).find((r) => !current.commit || r.commit !== current.commit);
  return target ? { current, target } : null;
}

/** The history's "when" is UTC without a zone; shown in local time, as every other time here. */
const whenLocal = (when: string) => localTime(Date.parse(`${when.replace(" ", "T")}Z`)) || when;
const row = (r: HistoryRow) => [r.commit ?? t("unknown commit"), r.when ? whenLocal(r.when) : null, r.source].filter(Boolean).join(" · ");

export function rollbackPreviewText(name: string, p: RollbackPreview | null): { message: string; detail: string } {
  if (!p) return {
    message: t("{0}: there is no earlier production deploy to go back to.", name),
    detail: t("Read from the newest deploys. Nothing was changed."),
  };
  return {
    message: t("Rolling back {0} would put {1} live again.", name, p.target.commit ?? t("the deploy before")),
    detail: [t("Live now: {0}", row(p.current)), t("Would go back to: {0}", row(p.target)),
      t("An estimate from the deploy history; the rollback reads the platform again. Nothing was changed.")].join("\n"),
  };
}

/** The words for what `deploys rollback <p> --dry-run --json` said (the platform's own answer, not a guess). */
export function rollbackDryText(name: string, platform: string, d: { known: boolean; id: string | null; sha: string | null; createdAt: number | null; wasLive: boolean | null; liveId: string | null }): { message: string; detail: string } {
  if (!d.known || !d.id) return {
    message: t("{0} does not say ahead which deploy a rollback of {1} goes back to.", platform, name),
    detail: t("Its rollback picks the deploy before the live one. Nothing was changed."),
  };
  const made = d.createdAt !== null ? localTime(d.createdAt * 1000) : null;
  return {
    message: t("Rolling back {0} would put {1} live again.", name, d.sha ? d.sha.slice(0, 7) : d.id),
    detail: [
      t("Would go back to: {0}", [d.id, made].filter(Boolean).join(" · ")),
      d.liveId ? t("Live now: {0}", d.liveId) : null,
      d.wasLive === false ? t("That deploy was never live in production.") : null,
      t("{0} names this deploy itself: it is the one its rollback picks. Nothing was changed.", platform),
    ].filter(Boolean).join("\n"),
  };
}

/**
 * The lines the deploy question adds from `deploys preview` (risk, what stops it, the rule, the budget, the checklist).
 * Words from the CLI (reasons, checklist points) are shown as they are: they come from your own settings and repo checks.
 */
export function deployPreviewLines(pv: { verdict: string; risk: { level: string; reasons: string[] }; freeze: { denied: boolean; reason: string | null }; rule: { name: string; action: string } | null; budget: { monthlyUsd: number | null; spentUsd: number | null; over: boolean } | null; checklist: string[]; blockers?: string[] } | null): string[] {
  if (!pv) return [];
  const out: string[] = [];
  // Not checked is not "no concerns".
  if (pv.verdict === "unknown") out.push(t("Risk not checked: {0}", pv.blockers?.join("; ") || t("unknown error")));
  if (pv.freeze.denied) out.push(t("The deploy window is closed ({0}): the start will be refused.", pv.freeze.reason ?? t("closed time")));
  if (pv.rule?.action === "hold") out.push(t("Rule \"{0}\" says hold.", pv.rule.name));
  if (pv.budget?.over) out.push(t("Over the monthly budget: ${0} of ${1} spent.", pv.budget.spentUsd ?? "?", pv.budget.monthlyUsd ?? "?"));
  const level = pv.risk.level;
  if (level === "red" || level === "yellow" || level === "green") {
    const word = level === "red" ? t("high") : level === "yellow" ? t("medium") : t("low");
    out.push(t("Risk: {0}", word) + (pv.risk.reasons.length ? ` · ${pv.risk.reasons.join(" · ")}` : ""));
  }
  if (pv.checklist.length) out.push(t("Your checklist: {0}", pv.checklist.join(" · ")));
  return out;
}

// ---- recent deploys (deploys timeline --json, the local journal) ----

export interface TimelineEntry { at: string; platform: string; name: string; kind: string; detail: string }

/** The entries of `deploys timeline --json`, newest first; null when it is not that answer. */
export function parseTimeline(stdout: string): TimelineEntry[] | null {
  let v: unknown;
  try { v = JSON.parse(stdout.trim()); } catch { return null; }
  const o = rec(v);
  if (!o || !Array.isArray(o.entries)) return null;
  const out: TimelineEntry[] = [];
  for (const e of o.entries) {
    const r = rec(e);
    const at = r && str(r.at);
    if (!r || !at) continue;
    out.push({ at, platform: str(r.platform) ?? "", name: str(r.name) ?? "?", kind: str(r.kind) ?? "other", detail: plain(str(r.detail) ?? "") });
  }
  return out;
}

/** The journal names a platform by its id or its label ("vercel", "Vercel", "AWS Amplify"). */
function samePlatform(journal: string, id: string, label: string): boolean {
  const j = journal.toLowerCase();
  return j === "" || j === id || j === label.toLowerCase();
}

/** Only the entries of the projects shown in this window (this repo's), unless every project is shown. */
export function timelineFor(entries: TimelineEntry[], shown: { name: string; platform: string }[], label: (id: string) => string): TimelineEntry[] {
  return entries.filter((e) => shown.some((p) => p.name === e.name && samePlatform(e.platform, p.platform, label(p.platform))));
}

/** The project an entry is about: the only one of that name, or the one on the entry's platform. */
export function projectOf<P extends { name: string; platform: string }>(e: { name: string; platform: string }, list: P[], label: (id: string) => string): P | undefined {
  const named = list.filter((p) => p.name === e.name);
  return named.length === 1 ? named[0] : named.find((p) => e.platform !== "" && samePlatform(e.platform, p.platform, label(p.platform)));
}

/** A codicon for a kind of entry: deploy, failed, rollback, cancelled, forced, note … */
export function timelineIcon(kind: string): string {
  if (/fail|error/i.test(kind)) return "$(error)";
  if (/^rollback/i.test(kind)) return "$(history)";
  if (/^cancel/i.test(kind)) return "$(debug-stop)";
  if (/^forced/i.test(kind)) return "$(warning)";
  if (kind === "deploy" || kind === "live") return "$(rocket)";
  return "$(circle-small)";
}

/** "2026-11-19 10:30" in this computer's time zone; "" for no time. */
export function localTime(ms: number): string {
  if (!Number.isFinite(ms)) return "";
  const d = new Date(ms), two = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())} ${two(d.getHours())}:${two(d.getMinutes())}`;
}

/** The journal's ISO time in local time. */
export function timelineWhen(at: string): string {
  return (/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/.test(at) && localTime(Date.parse(at))) || at;
}

// ---- is it live yet ----

export interface IsLiveRow { project: string; platform: string; state: "live" | "waiting" | "unknown"; liveSince: string | null }
export interface IsLive { commit: string | null; pr: string | null; merged: boolean; projects: IsLiveRow[] }

/** A commit (7 to 40 hex digits) or a pull request (#42), what `deploys is-live` takes. */
export function isLiveRef(s: string): string | null {
  const x = s.trim();
  return /^([0-9a-f]{7,40}|#[0-9]{1,7})$/i.test(x) ? x : null;
}

/** `deploys is-live <ref> --exit-zero --json`; null for anything else. */
export function parseIsLive(stdout: string): IsLive | null {
  const o = obj(stdout);
  if (!o || !Array.isArray(o.projects)) return null;
  const projects: IsLiveRow[] = [];
  for (const v of o.projects) {
    const r = rec(v); const project = r && str(r.project);
    if (!r || !project) continue;
    const st = r.state === "live" || r.state === "waiting" ? r.state : "unknown";
    projects.push({ project, platform: str(r.platform) ?? "", state: st, liveSince: str(r.liveSince) });
  }
  return { commit: str(o.commit), pr: str(o.pr), merged: o.merged !== false, projects };
}

/** The message and the lines under it. */
export function isLiveText(r: IsLive, asked: string): { message: string; detail: string } {
  if (!r.merged) return { message: t("{0} is not merged: nothing of it can be live.", plain(asked, 20)), detail: "" };
  if (!r.projects.length) return { message: t("No project's repo holds {0}.", plain(asked, 20)), detail: "" };
  const live = r.projects.filter((p) => p.state === "live").length;
  const message = live === r.projects.length
    ? t("{0} is live on every project ({1}).", plain(asked, 20), r.projects.length)
    : r.projects.length === 1 ? t("{0} is not live on its one project yet.", plain(asked, 20))
    : t("{0} is live on {1} of {2} projects.", plain(asked, 20), live, r.projects.length);
  const lines = r.projects.map((p) => {
    const who = `${plain(p.project, 60)}${p.platform ? ` (${plain(p.platform, 20)})` : ""}`;
    if (p.state === "live") return p.liveSince ? t("{0}: live since {1}", who, plain(p.liveSince, 30)) : t("{0}: live", who);
    if (p.state === "waiting") return t("{0}: not live yet", who);
    return t("{0}: unknown (no live commit known, or GitHub did not answer)", who);
  });
  return { message, detail: lines.join("\n") };
}

// ---- repo checks ----

/** `deploys repo-check --markdown`: "## Repo checks: N problems" and one "- **Title** (needs a look): text" line per
 *  check, as the message and plain lines under it. Null for anything else. */
export function repoCheckText(md: string): { message: string; detail: string } | null {
  const lines = md.split("\n");
  const head = /^## Repo checks: (\d+) problems?$/.exec((lines[0] ?? "").trim());
  if (!head) return null;
  const n = Number(head[1]);
  const rows: string[] = [];
  for (const l of lines.slice(1)) {
    const m = /^- \*\*(.+?)\*\*( \(needs a look\))?: (.*)$/.exec(l.trim());
    if (m) rows.push(`${m[2] ? "⚠" : "✓"} ${plain(m[1], 40)}: ${plain(m[3], 300)}`);
  }
  const message = n ? count(n, "Repo checks: {0} problem.", "Repo checks: {0} problems.") : t("Repo checks: nothing to fix.");
  return { message, detail: rows.join("\n") };
}

// ---- why not live ----

export interface WhyCheck { check: string; holds: boolean; says: string; clear: string | null }
export interface Why { project: string; offline: boolean; upToDate?: boolean; held: number; checks: WhyCheck[] }

/** `deploys why <project> --json`: each check, whether it holds the project back, and the command that clears it. */
export function parseWhy(stdout: string): Why | null {
  const o = obj(stdout);
  if (!o || !Array.isArray(o.checks)) return null;
  const checks: WhyCheck[] = [];
  for (const v of o.checks) {
    const r = rec(v); const says = r && str(r.says);
    if (!r || !says) continue;
    checks.push({ check: str(r.check) ?? "", holds: r.holds === true, says, clear: str(r.clear) });
  }
  return { project: str(o.project) ?? "", offline: o.offline === true, upToDate: o.upToDate === true, held: checks.filter((c) => c.holds).length, checks };
}

/** The message, the lines under it (what holds first) and the commands that clear them, for the Copy button. */
export function whyText(w: Why, name: string): { message: string; detail: string; commands: string } {
  const n = plain(name, 60);
  const held = w.checks.filter((c) => c.holds);
  const message = w.upToDate ? t("{0} is up to date: nothing new to deploy.", n)
    : held.length ? (held.length === 1 ? t("{0} thing holds {1} back.", 1, n) : t("{0} things hold {1} back.", held.length, n))
    : t("Nothing holds {0} back.", n);
  const line = (c: WhyCheck) => `${c.holds ? "✗" : "✓"} ${plain(c.says, 200)}${c.holds && c.clear ? `\n    → ${plain(c.clear, 120)}` : ""}`;
  const lines = [...held, ...w.checks.filter((c) => !c.holds)].map(line);
  if (!held.length && !w.upToDate) lines.push("", w.offline ? t("Nothing on this Mac holds it back.") : t("Deploy it when you are ready."));
  const commands = held.map((c) => c.clear).filter((c): c is string => !!c).map((c) => plain(c, 120)).join("\n");
  return { message, detail: lines.join("\n"), commands };
}

// ---- site checks ----

export interface SiteCheckRow { title: string; detail: string }
export interface SiteCheck { id: string; title: string; command: string; ran: boolean; summary: string; rows: SiteCheckRow[] }
export interface SiteChecks { checks: SiteCheck[]; problems: number }

const recs = (v: unknown): Record<string, unknown>[] => (Array.isArray(v) ? v.map(rec).filter((x): x is Record<string, unknown> => x !== null) : []);
const strs = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string").map((x) => plain(x, 60)) : []);
const n0 = (v: unknown): number => num(v) ?? 0;
const s0 = (v: unknown, max = 60): string => plain(str(v) ?? "", max);

/** `deploys site-check --exit-zero --json`: the checks with what needs a look; a check that could not run says so. Null for anything else. */
export function parseSiteCheck(stdout: string): SiteChecks | null {
  const o = obj(stdout);
  if (!o || !("dns" in o) || !("seo" in o)) return null;
  const checks: SiteCheck[] = [];
  const add = (id: string, title: string, command: string, f: (x: Record<string, unknown>) => { summary: string; rows: SiteCheckRow[] }) => {
    if (!(id in o)) return; // an older CLI without this check
    const x = rec(o[id]);
    checks.push(x ? { id, title, command, ran: true, ...f(x) } : { id, title, command, ran: false, summary: t("Could not run (deploys {0})", command), rows: [] });
  };
  add("dns", t("DNS"), "dns-check", (x) => {
    const all = recs(x.domains), bad = all.filter((d) => d.state === "elsewhere" || d.state === "none");
    return {
      summary: bad.length ? t("{0} of {1} domains not pointing at their host", bad.length, all.length) : count(all.length, "{0} domain, pointing at its host", "{0} domains, all pointing at their host"),
      rows: bad.map((d) => ({ title: s0(d.host), detail: d.state === "none" ? t("No record: the name does not resolve") : t("Points at {0}, not {1}", strs(d.pointsTo).join("/"), s0(d.platform, 20)) })),
    };
  });
  add("seo", t("Search engines"), "seo-check", (x) => {
    const all = recs(x.sites), bad = all.filter((s) => s.state === "hidden");
    return {
      summary: bad.length ? t("{0} of {1} sites hidden from search engines", bad.length, all.length) : count(all.length, "{0} site, indexable", "{0} sites, all indexable"),
      rows: bad.map((s) => ({ title: s0(s.name), detail: t("Hidden: {0}", strs(s.hidden).join(", ")) })),
    };
  });
  add("headers", t("Security headers"), "headers-check", (x) => {
    const all = recs(x.sites).filter((s) => s.state !== "down"), bad = all.filter((s) => s.state === "weak");
    const grades = all.map((s) => `${s0(s.name)} ${s0(s.grade, 2) || "–"}`).join(", ");
    return {
      summary: (grades || t("No site answered")) + (bad.length ? " " + t("({0} without HSTS and frame protection)", bad.length) : ""),
      rows: bad.map((s) => ({ title: s0(s.name), detail: t("Grade {0}, missing: {1}", s0(s.grade, 2) || "–", strs(s.missing).join(", ")) })),
    };
  });
  add("redirects", t("Redirects"), "redirect-check", (x) => {
    const all = recs(x.domains), bad = all.filter((d) => d.state === "problem");
    return {
      summary: bad.length ? t("{0} of {1} domains redirect badly", bad.length, all.length) : count(all.length, "{0} domain, leading to one https address", "{0} domains, each leading to one https address"),
      rows: bad.map((d) => ({ title: s0(d.host), detail: strs(d.problems).join("; ") })),
    };
  });
  add("mixed", t("Mixed content"), "mixed-content", (x) => {
    const bad = recs(x.sites).filter((s) => recs(s.blocked).length + recs(s.warned).length > 0);
    return {
      summary: n0(x.blocked) + n0(x.warned) ? t("{0} blocked, {1} warned", n0(x.blocked), n0(x.warned)) : t("No http:// resources"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: t("{0} blocked, {1} warned", recs(s.blocked).length, recs(s.warned).length) })),
    };
  });
  add("cookies", t("Cookies"), "cookie-check", (x) => {
    const bad = recs(x.sites).filter((s) => n0(s.weak) > 0);
    return {
      summary: n0(x.weak) ? t("{0} of {1} cookies weak", n0(x.weak), n0(x.cookies)) : count(n0(x.cookies), "{0} cookie, not weak", "{0} cookies, none weak"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: t("Weak: {0}", recs(s.cookies).filter((c) => c.state === "weak").map((c) => s0(c.name)).join(", ")) })),
    };
  });
  add("cache", t("Caching"), "cache-check", (x) => {
    const bad = recs(x.sites).filter((s) => n0(s.problems) > 0);
    return {
      summary: n0(x.problems) ? t("{0} cached too long", n0(x.problems)) : t("A deploy reaches browsers at once"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: count(n0(s.problems), "{0} file cached too long", "{0} files cached too long") })),
    };
  });
  add("compression", t("Compression"), "compress-check", (x) => {
    const bad = recs(x.sites).filter((s) => n0(s.problems) > 0);
    return {
      summary: n0(x.problems) ? count(n0(x.problems), "{0} file sent uncompressed", "{0} files sent uncompressed") : t("Text files are sent compressed"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: count(n0(s.problems), "{0} file sent uncompressed", "{0} files sent uncompressed") })),
    };
  });
  add("meta", t("Head tags"), "meta-check", (x) => {
    const bad = recs(x.sites).filter((s) => strs(s.problems).length > 0);
    return {
      summary: n0(x.problems) ? count(n0(x.problems), "{0} tag to fix", "{0} tags to fix") : t("Title, viewport, canonical and preview image in order"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: strs(s.problems).join("; ") })),
    };
  });
  add("tls", t("TLS versions"), "tls-check", (x) => {
    const bad = recs(x.sites).filter((s) => strs(s.problems).length > 0);
    const n = bad.length || n0(x.problems);
    return {
      summary: n0(x.problems) ? count(n, "{0} site accepts TLS 1.0 or 1.1", "{0} sites accept TLS 1.0 or 1.1") : t("No site accepts TLS 1.0 or 1.1"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: strs(s.problems).join("; ") })),
    };
  });
  add("notfound", t("Missing pages"), "notfound-check", (x) => {
    const bad = recs(x.sites).filter((s) => strs(s.problems).length > 0);
    const n = bad.length || n0(x.problems);
    return {
      summary: n0(x.problems) ? count(n, "{0} site does not answer 404", "{0} sites do not answer 404") : t("A missing page answers 404"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: strs(s.problems).join("; ") })),
    };
  });
  add("securitytxt", "security.txt", "security-txt", (x) => {
    const bad = recs(x.sites).filter((s) => strs(s.problems).length > 0);
    const missing = n0(x.missing);
    return {
      summary: n0(x.problems)
        ? count(n0(x.problems), "{0} thing to fix", "{0} things to fix")
        : missing ? count(missing, "Valid where there is one; {0} site without", "Valid where there is one; {0} sites without") : t("Valid on every site"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: strs(s.problems).join("; ") })),
    };
  });
  add("images", t("Images"), "image-check", (x) => {
    const bad = recs(x.sites).filter((s) => n0(s.problems) > 0);
    return {
      summary: n0(x.problems) ? count(n0(x.problems), "{0} image problem", "{0} image problems") : count(n0(x.images), "{0} image, with alt text, loading, under 500 KB", "{0} images, each with alt text, loading, under 500 KB"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: count(n0(s.problems), "{0} image problem", "{0} image problems") })),
    };
  });
  add("sitemap", t("Sitemap"), "sitemap-check", (x) => {
    const bad = recs(x.sites).filter((s) => strs(s.problems).length > 0);
    const without = n0(x.without);
    return {
      summary: n0(x.problems)
        ? count(n0(x.problems), "{0} thing to fix", "{0} things to fix")
        : without ? count(without, "In order where there is one; {0} site without", "In order where there is one; {0} sites without") : t("Every site has one, its addresses answer"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: strs(s.problems).join("; ") })),
    };
  });
  add("a11y", t("Accessibility"), "access-check", (x) => {
    const bad = recs(x.sites).filter((s) => strs(s.problems).length > 0);
    return {
      summary: n0(x.problems) ? count(n0(x.problems), "{0} thing to fix", "{0} things to fix") : t("Links, buttons and fields named, zoom allowed"),
      rows: bad.map((s) => ({ title: s0(s.project), detail: strs(s.problems).join("; ") })),
    };
  });
  // A check a newer CLI adds: its name and how many problems it counts.
  const known = new Set([...checks.map((c) => c.id), "problems", "failed"]);
  for (const id of Object.keys(o).filter((k) => !known.has(k))) {
    const x = rec(o[id]);
    const n = x ? n0(x.problems) + n0(x.weak) + n0(x.hidden) + n0(x.blocked) : 0;
    const title = plain(id, 30);
    checks.push(x
      ? { id, title, command: "site-check", ran: true, summary: n ? count(n, "{0} problem: deploys site-check", "{0} problems: deploys site-check") : t("Nothing to look at"), rows: [] }
      : { id, title, command: "site-check", ran: false, summary: t("Could not run (deploys {0})", "site-check"), rows: [] });
  }
  return { checks, problems: n0(o.problems) };
}

/** The message and the lines under it. */
export function siteCheckText(s: SiteChecks): { message: string; detail: string } {
  const failed = s.checks.filter((c) => !c.ran).length;
  let message = s.problems === 0 ? t("Site checks: nothing to look at.") : count(s.problems, "Site checks: {0} thing to look at.", "Site checks: {0} things to look at.");
  if (failed) message += " " + count(failed, "{0} check could not run.", "{0} checks could not run.");
  const lines: string[] = [];
  for (const c of s.checks) {
    lines.push(`${c.title}: ${c.summary}`);
    for (const r of c.rows) lines.push(`    ${r.title}: ${r.detail}`);
  }
  return { message, detail: lines.join("\n") };
}
