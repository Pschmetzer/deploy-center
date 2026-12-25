// What the keys show and when a deploy starts. No Stream Deck and no process in here: test/model.test.ts runs it.
import type { Run } from "./cli.ts";

/** How long an armed key waits for the second press, and how soon a press counts as one (not a bounce). */
export const ARM_MS = 10_000;
export const BOUNCE_MS = 400;

let german = false;
/** The language of the key titles: Stream Deck's own. */
export function setLanguage(code: string): void {
  german = code.startsWith("de");
}
const t = (en: string, de: string): string => (german ? de : en);

const parse = (text: string): unknown => {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
};

/** "platform:name", or null: the setting of a deploy key is never passed on unless it looks like a project. */
export function target(value: unknown): { platform: string; name: string } | null {
  const m = typeof value === "string" ? /^([a-z][a-z0-9]*):([A-Za-z0-9._][A-Za-z0-9._-]*(?:\/[A-Za-z0-9._-]+)?)$/.exec(value.trim()) : null;
  return m && !m[2].includes("..") ? { platform: m[1], name: m[2] } : null;
}

/** "Waiting (3)". A list that could not be read in full gets a "?": never a count that looks complete. */
export async function waitingTitle(run: Run): Promise<string> {
  const r = await run(["changed", "--json"]);
  const list = parse(r.stdout);
  if (!Array.isArray(list)) return `${t("Waiting", "Wartet")}\n?`;
  return `${t("Waiting", "Wartet")}\n(${list.length}${r.code === 0 ? "" : "?"})`;
}

export async function failedTitle(run: Run): Promise<string> {
  const data = parse((await run(["failing", "--json"])).stdout) as { failing?: unknown } | null;
  return `${t("Failed", "Fehler")}\n${typeof data?.failing === "number" ? `(${data.failing})` : "?"}`;
}

type Row = { name?: unknown; platform?: unknown; pendingCommits?: unknown; headSha?: unknown };
type Armed = { at: number; sha: string | null };

/**
 * One deploy key. The first press reads what waits and arms; only a second press within ARM_MS starts it, and with
 * the commit seen at the first one where the platform takes a commit. Anything unclear arms nothing.
 */
export class DeployKey {
  private armed: Armed | null = null;
  private busy = false;
  private readonly run: Run;
  private readonly now: () => number;

  constructor(run: Run, now: () => number = Date.now) {
    this.run = run;
    this.now = now;
  }

  get isArmed(): boolean {
    return this.armed !== null && this.now() - this.armed.at <= ARM_MS;
  }

  reset(): void {
    this.armed = null;
  }

  /** Returns the title to show, or null to leave it (a press while busy, or a bounce). */
  async press(setting: unknown): Promise<string | null> {
    const at = target(setting);
    if (this.busy) return null;
    if (!at) return t("Set the\nproject", "Projekt\nwählen");
    if (this.armed && this.now() - this.armed.at < BOUNCE_MS) return null;
    this.busy = true;
    try {
      if (this.isArmed) return await this.start(at);
      return await this.arm(at);
    } finally {
      this.busy = false;
    }
  }

  private async arm(p: { platform: string; name: string }): Promise<string> {
    this.armed = null;
    const r = await this.run(["changed", "--json", "--one", p.name], { DEPLOYS_ONLY_PLATFORM: p.platform });
    const list = parse(r.stdout);
    if (!Array.isArray(list)) return t("Cannot\nread", "Nicht\nlesbar");
    const row = (list as Row[]).find((x) => x.name === p.name && x.platform === p.platform);
    if (!row) return r.code === 0 ? t("Nothing\nwaiting", "Nichts\nwartet") : t("Cannot\nread", "Nicht\nlesbar");
    const sha = typeof row.headSha === "string" && /^[0-9a-f]{40}$/.test(row.headSha) ? row.headSha : null;
    this.armed = { at: this.now(), sha };
    const n = typeof row.pendingCommits === "number" ? ` ${row.pendingCommits}` : "";
    return t(`Again to\ndeploy${n}`, `Nochmal:\nDeploy${n}`);
  }

  private async start(p: { platform: string; name: string }): Promise<string> {
    const sha = this.armed?.sha ?? null;
    this.armed = null; // one yes, one start
    let pin: string[] = [];
    if (sha) {
      const list = parse((await this.run(["providers", "--json"])).stdout);
      if (!Array.isArray(list)) return t("Not\nstarted", "Nicht\ngestartet");
      if (list.find((x) => x?.id === p.platform)?.caps?.sha === true) pin = ["--sha", sha];
    }
    const r = await this.run([p.platform, "deploy-json", p.name, ...pin], {}, 180_000);
    // No answer in time (code null) may still have started: say so instead of inviting a second start.
    return r.code === 0 ? t("Started", "Gestartet") : r.code === null ? t("Unknown:\ncheck app", "Unklar:\nApp prüfen") : t("Not\nstarted", "Nicht\ngestartet");
  }
}
