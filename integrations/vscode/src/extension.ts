// Deploy Center for VS Code, Cursor and Windsurf: what waits to go live, and a deploy by hand.
// Everything goes through the deploys CLI; nothing deploys without a click and a confirmation.

import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import * as vscode from "vscode";
import { cancelArgs, canCancel, canPreview, canRollback, deployArgs, deployFailure, errorLine, findCli, loadFreeze, loadOutages, loadDeployPreview, loadApprovals, DeployPreview, loadHistory, loadIsLive, loadSiteChecks, loadTimeline, loadWhy, loadRepoChecks, loadCaps, capsOf, loadMonthCost, loadRollbackDry, loadStates, parseRollbackDry, rollbackDryArgs, loadPlanTotal, loadProjects, makeRunner, parseDeploy, projectArgs, rollbackArgs, Runner, setCaps, snoozeArgs, snoozeUntil, urlIn } from "./cli";
import { costStatusText, costTooltip, deployPreviewLines, Freeze, freezeStatusText, freezeTooltip, isLiveRef, isLiveText, MonthCost, OpenOutage, outageStatusText, outageTooltip, pendingDetails, plain, pendingLabel, pendingRows, PendingRow, pendingSummary, rollbackDryText, rollbackPreview, rollbackPreviewText, siteCheckText, whyText, repoCheckText, projectOf, localTime, timelineFor, timelineIcon, timelineWhen } from "./insights";
import { count, setTranslator, t } from "./i18n";
import { coalesce } from "./coalesce";
import { aiPrompt, clean, firstErrorBlock, isErrorLine, maskSecrets } from "./log";
import { lmAnswer, LM_TOOLS } from "./lmtools";
import { taskProvider } from "./tasks";
import { backendsFirst, costLine, describe, platformLabel, Project, statusText, summarize, followStep, watchStep, safeExternalUrl } from "./model";
import { parseRemotes, Scope, scopeProjects } from "./repo";

// Every text for people in the editor's language (l10n/bundle.l10n.<lang>.json), English otherwise.
setTranslator((m, ...a) => vscode.l10n.t(m, ...a));

type ViewState = "loading" | "missing" | "error" | "empty" | "nomatch" | "ok";

const SITE = "https://deploycenter.app";
/** A refresh on focus only when the last one is older than this. */
const FOCUS_STALE_MS = 60_000;
/** How long a start may take (as Raycast and the MCP server allow): ending it sooner can cut an upload off. */
const DEPLOY_TIMEOUT_MS = 300_000;
const alreadyBuilding = () => t("A build is running already. A second one costs again.");
/** Build logs open as documents of this scheme: read-only, never saved, no "unsaved" prompt. */
const LOG_SCHEME = "deploy-center-log";
/** One line for a platform where a deploy is not a new build, so nobody thinks a merge went live; else nothing. */
function meansLines(platform: string): string[] {
  switch (capsOf(platform).means) {
    case "restart": return [t("Only a restart: nothing is built, a merged change does not go live.")];
    case "rebuild": return [t("Builds what is already defined there again; your newest commit may not be in it.")];
    case "release": return [t("Releases an existing version: nothing is built.")];
    default: return [];
  }
}

/** Colours errors, warnings and links in them (syntaxes/build-log.tmLanguage.json). */
const LOG_LANGUAGE = "deploycenter-log";
/** The estimate of the next deploy is read again when another commit waits, otherwise at most this often: `plan` reads everything anew. */
const PLAN_STALE_MS = 30 * 60_000;
/** The month's costs are read at most this often: the CLI asks the billing API once per day of the month. */
const COST_STALE_MS = 30 * 60_000;
const COST_RETRY_MS = 5 * 60_000;

function cfg() {
  const c = vscode.workspace.getConfiguration("deployCenter");
  return {
    cliPath: c.get<string>("cliPath", ""),
    scope: c.get<Scope>("scope", "auto"),
    pollMs: Math.max(1, c.get<number>("pollMinutes", 5)) * 60_000,
    timeoutMs: Math.max(10, c.get<number>("timeoutSeconds", 120)) * 1000,
    logLines: Math.max(20, Math.floor(c.get<number>("logLines", 200))),
    showCosts: c.get<boolean>("showCosts", true),
    previewBeforeDeploy: c.get<boolean>("previewBeforeDeploy", true),
  };
}

/** The remotes of every open folder (`git remote -v`), for matching projects to this window. */
function workspaceRemotes(): Promise<string[]> {
  const folders = (vscode.workspace.workspaceFolders ?? []).filter((f) => f.uri.scheme === "file");
  return Promise.all(folders.map((f) => new Promise<string[]>((resolve) => {
    execFile("git", ["-C", f.uri.fsPath, "remote", "-v"], { timeout: 5000, windowsHide: true },
      (err, stdout) => resolve(err ? [] : parseRemotes(String(stdout))));
  }))).then((all) => [...new Set(all.flat())]);
}

/** The commit checked out in the first open folder (`git rev-parse HEAD`), or "" outside a git folder. */
function workspaceHead(): Promise<string> {
  const f = (vscode.workspace.workspaceFolders ?? []).find((x) => x.uri.scheme === "file");
  if (!f) return Promise.resolve("");
  return new Promise((resolve) => execFile("git", ["-C", f.uri.fsPath, "rev-parse", "HEAD"], { timeout: 5000, windowsHide: true },
    (err, stdout) => resolve(err ? "" : String(stdout).trim())));
}

export class Controller implements vscode.TreeDataProvider<Project> {
  private readonly changed = new vscode.EventEmitter<Project | undefined>();
  readonly onDidChangeTreeData = this.changed.event;
  readonly output = vscode.window.createOutputChannel("Deploy Center", { log: true }); // a log channel: time stamps, levels, "Set Log Level"
  readonly status = vscode.window.createStatusBarItem("deployCenter.status", vscode.StatusBarAlignment.Left, 50);

  private cli: string | null = null;
  /** For the task provider: the CLI found, and the projects of this repo by reference. */
  cliPath(): string | null { return this.cli; }
  refs(): string[] { return this.all.map((p) => p.ref); }
  private run: Runner | null = null;
  /** The CLI whose `providers --json` was read (what each platform can do); read again when the CLI changes. */
  private capsFor: string | null = null;
  /** The CLI knows `rollback --dry-run` (its help says so); never assumed, see helpHasRollbackDry. */
  private rollbackDry = false;
  private all: Project[] = [];
  shown: Project[] = [];
  /** Told how many shown projects wait, after every render (the Activity Bar badge). */
  onShown?: (waiting: number) => void;
  matched = false;
  private warning: string | null = null;
  /** The estimate of the next deploy, read after the list so a slow plan never holds it back. */
  private cost = "";
  /** The running cost read; tests wait for it so no call outlives them. */
  costLoad: Promise<void> = Promise.resolve();
  /** What the estimate was read for (CLI and waiting commits), and when. */
  private costFor = "";
  private costReadAt = 0;
  /** This month's Vercel charges and the deploy freeze: read-only extras, each in its own status bar item. */
  readonly costItem = vscode.window.createStatusBarItem("deployCenter.cost", vscode.StatusBarAlignment.Left, 49);
  readonly freezeItem = vscode.window.createStatusBarItem("deployCenter.freeze", vscode.StatusBarAlignment.Left, 48);
  private monthCost: MonthCost | null = null;
  private freeze: Freeze | null = null;
  readonly outageItem = vscode.window.createStatusBarItem("deployCenter.outages", vscode.StatusBarAlignment.Left, 47);
  private outages: OpenOutage[] | null = null;
  /** When the month's costs are read next; after a failure in 5, then 30 minutes. */
  private costsNext = 0;
  private costFails = 0;
  /** The running read of costs and freeze; tests wait for it so no call outlives them. */
  extrasLoad: Promise<void> = Promise.resolve();
  /** Told after every render, for the "waiting commits" view. */
  readonly pendingChanged = new vscode.EventEmitter<void>();
  private state: ViewState = "loading";
  private lastRefresh = 0;
  /** One read at a time; a call during one (a changed setting) reads once more after it. */
  readonly refresh = coalesce(() => this.load());
  /** Build logs, shown as read-only documents (deploy-center-log:/…), so the output channel keeps its history. */
  private readonly logs = new Map<string, string>();
  private readonly logChanged = new vscode.EventEmitter<vscode.Uri>();
  readonly logProvider: vscode.TextDocumentContentProvider = {
    onDidChange: this.logChanged.event,
    provideTextDocumentContent: (uri) => this.logs.get(uri.path) ?? "",
  };
  private timer: ReturnType<typeof setInterval> | undefined;

  /** Timers of follow-ups (refresh later, follow a deploy); dispose clears them. */
  private readonly pending = new Set<ReturnType<typeof setTimeout>>();
  private disposed = false;
  /** Whether each project's newest build had failed at the last full read, by "platform:name". */
  private readonly wasFailed = new Map<string, boolean>();
  /** Deploys being followed: follow() says their failure itself. */
  private readonly following = new Set<string>();

  /** followMs: the pause between two looks at a started deploy (tests make it short). */
  constructor(private readonly followMs = 15_000) {
    this.status.name = "Deploy Center";
    this.costItem.name = t("Deploy Center: costs"); this.costItem.command = "deployCenter.costs";
    this.freezeItem.name = t("Deploy Center: deploy freeze"); this.freezeItem.command = "deployCenter.showFreeze";
    this.outageItem.name = t("Deploy Center: open outages"); this.outageItem.command = "deployCenter.showOutages";
    this.status.command = "deployCenter.menu";
    this.status.text = "$(sync~spin) Deploy Center";
    this.status.show();
    this.locate();
  }

  locate(): void {
    this.cli = findCli({ setting: cfg().cliPath });
    this.run = this.cli ? makeRunner(this.cli) : null;
  }

  schedule(): void {
    if (this.timer) clearInterval(this.timer);
    // Gently: only while this window has focus. Coming back to it refreshes if it is stale.
    this.timer = setInterval(() => { if (vscode.window.state.focused) void this.refresh(); }, cfg().pollMs);
  }

  onFocus(): void {
    if (Date.now() - this.lastRefresh > FOCUS_STALE_MS) void this.refresh();
  }

  /** A pause that ends early (false) when the controller is disposed. */
  private sleep(ms: number): Promise<boolean> {
    return new Promise((resolve) => {
      if (this.disposed) return resolve(false);
      const id = setTimeout(() => { this.pending.delete(id); resolve(!this.disposed); }, ms);
      this.pending.add(id);
    });
  }

  private refreshLater(ms = 10_000): void {
    void this.sleep(ms).then((go) => { if (go) void this.refresh(); });
  }

  dispose(): void {
    this.disposed = true;
    setCaps(null);
    for (const t of this.pending) clearTimeout(t);
    this.pending.clear();
    if (this.timer) clearInterval(this.timer);
    this.costItem.dispose(); this.freezeItem.dispose(); this.outageItem.dispose(); this.pendingChanged.dispose();
    this.status.dispose(); this.output.dispose(); this.changed.dispose(); this.logChanged.dispose();
  }

  private async load(): Promise<void> {
    this.lastRefresh = Date.now();
    // Also when the CLI found earlier is gone (the app was moved): look again.
    if (!this.run || (this.cli && !existsSync(this.cli))) this.locate();
    if (!this.run) { this.all = []; this.warning = null; return this.render("missing"); }
    if (this.state === "loading" || this.state === "missing") this.render("loading");
    this.status.text = this.status.text.replace(/^\$\([^)]*\)/, "$(sync~spin)");
    this.extrasLoad = this.loadExtras();
    const [loaded, remotes] = await Promise.all([loadProjects(this.run, cfg().timeoutMs), workspaceRemotes(), this.loadCapsOnce()]);
    this.all = loaded.projects;
    this.warning = loaded.warning;
    if (loaded.warning) this.output.warn(loaded.warning);
    const scoped = scopeProjects(this.all, remotes, cfg().scope);
    this.shown = scoped.projects;
    this.matched = scoped.matched;
    if (loaded.failed) return this.render("error");
    this.noticeFailures();
    if (!this.shown.length) { this.cost = ""; this.costFor = ""; return this.render(this.all.length && cfg().scope === "repo" ? "nomatch" : "empty"); }
    this.render("ok");
    this.costLoad = this.loadCost();
  }

  /** A build that failed since the last read, whoever started it (an agent, a colleague, the app): said once, never at the first read. */
  private noticeFailures(): void {
    for (const p of this.all) {
      const key = `${p.platform}:${p.name}`;
      // Not awaited: the message stays until someone answers, and the next read must not wait for that.
      if (p.failed && this.wasFailed.get(key) === false && this.shown.includes(p) && !this.following.has(key)) void this.sayFailed(p);
      // A state the host did not answer with is not "fine": an old failure would count as new at the next read.
      if (p.state || p.building) this.wasFailed.set(key, p.failed);
    }
  }

  private async sayFailed(p: Project): Promise<void> {
    const ai = t("Copy for AI"), logBtn = t("Show log");
    const btn = await vscode.window.showErrorMessage(t("{0}: the build failed.", p.name), ai, logBtn);
    if (btn === ai) await this.copyForAi(p);
    if (btn === logBtn) await this.showLog(p);
  }

  /** What each platform can do (preview, rollback, cancel, --sha), once per CLI: a local read, no network. Unreadable: the built-in list. */
  private async loadCapsOnce(): Promise<void> {
    const run = this.run, cli = this.cli;
    if (!run || !cli || this.capsFor === cli) return;
    const ms = Math.min(cfg().timeoutMs, 30_000);
    const [m, dry] = await Promise.all([loadCaps(run, ms).catch(() => null), loadRollbackDry(run, ms).catch(() => false)]);
    if (this.disposed || this.cli !== cli) return;
    setCaps(m);
    this.rollbackDry = dry;
    this.capsFor = cli;
  }

  private async loadCost(): Promise<void> {
    const run = this.run;
    if (!run) return;
    const waits = this.all.filter((p) => p.waiting).map((p) => `${p.platform}:${p.name}:${p.headSha ?? p.pendingCommits}`);
    const shown = this.matched ? new Set(this.shown.map((p) => `${p.platform}:${p.name}`)) : null;
    const key = [this.cli, ...(shown ?? []), ...waits.sort()].join();
    if (key === this.costFor && Date.now() - this.costReadAt < PLAN_STALE_MS) return;
    this.costFor = key;
    this.costReadAt = Date.now();
    const only = shown ? (platform: string, name: string) => shown.has(`${platform.toLowerCase()}:${name}`) : undefined;
    const line = costLine(await loadPlanTotal(run, cfg().timeoutMs, only).catch(() => null));
    if (this.disposed || line === this.cost) return;
    this.cost = line;
    if (this.state === "ok") this.render("ok");
  }

  /** The freeze (a local file) at every read, the month's costs at most every 30 minutes and only if the setting is
   *  on; `asked` (the "Show costs" command) reads them now, whatever the setting. */
  private async loadExtras(asked = false): Promise<void> {
    const run = this.run;
    if (!run) return;
    const ms = cfg().timeoutMs;
    const read = asked || (cfg().showCosts && Date.now() >= this.costsNext);
    if (read) this.costsNext = Date.now() + COST_STALE_MS;
    const [freeze, outages, cost] = await Promise.all([
      loadFreeze(run, ms).catch(() => null),
      loadOutages(run, ms).catch(() => null),
      read ? loadMonthCost(run, ms).catch(() => null) : Promise.resolve(undefined),
    ]);
    if (this.disposed) return;
    this.freeze = freeze;
    this.outages = outages;
    if (cost !== undefined) {
      this.monthCost = cost;
      if (cost) this.costFails = 0;
      // A token that can never read billing must not ask at every focus (one call per day of the month).
      else if (this.costFails++ === 0) this.costsNext = Date.now() + COST_RETRY_MS;
    }
    this.paintExtras();
    if (this.state === "ok") this.render("ok");
  }

  private paintExtras(): void {
    const c = cfg().showCosts ? this.monthCost : null;
    if (c) { this.costItem.text = costStatusText(c); this.costItem.tooltip = costTooltip(c); this.costItem.show(); }
    else this.costItem.hide();
    const ft = freezeStatusText(this.freeze);
    if (ft && this.freeze) {
      this.freezeItem.text = ft; this.freezeItem.tooltip = freezeTooltip(this.freeze);
      this.freezeItem.backgroundColor = this.freeze.closedNow ? new vscode.ThemeColor("statusBarItem.warningBackground") : undefined;
      this.freezeItem.show();
    } else this.freezeItem.hide();
    const ot = outageStatusText(this.outages);
    if (ot && this.outages) {
      this.outageItem.text = ot; this.outageItem.tooltip = outageTooltip(this.outages);
      this.outageItem.backgroundColor = new vscode.ThemeColor("statusBarItem.errorBackground");
      this.outageItem.show();
    } else this.outageItem.hide();
  }

  private render(state: ViewState): void {
    this.state = state;
    this.pendingChanged.fire();
    void vscode.commands.executeCommand("setContext", "deployCenter.state", state);
    void vscode.commands.executeCommand("setContext", "deployCenter.waitingUnknown", this.shown.some((p) => p.waitingUnknown));
    void vscode.commands.executeCommand("setContext", "deployCenter.repoWaiting", this.matched && this.shown.some((p) => p.waiting));
    this.changed.fire(undefined);
    this.onShown?.(state === "ok" ? this.shown.filter((p) => p.waiting).length : 0);
    const s = this.status;
    s.backgroundColor = undefined;
    if (state === "missing") {
      s.text = t("$(warning) deploys not found");
      s.tooltip = t("Deploy Center: the deploys command was not found. Click for options.");
      return;
    }
    if (state === "loading") { s.text = "$(sync~spin) Deploy Center"; s.tooltip = t("Reading projects…"); return; }
    if (state === "error") {
      s.text = "$(warning) Deploy Center";
      s.tooltip = t("Could not read the projects: {0}", this.warning ?? t("unknown error"));
      s.backgroundColor = new vscode.ThemeColor("statusBarItem.warningBackground");
      return;
    }
    const sum = summarize(this.shown);
    // Without a project there is nothing to call up to date.
    s.text = this.shown.length ? statusText(sum) : state === "nomatch" ? t("$(info) No project for this repo") : t("$(info) No projects");
    if (sum.failed) s.backgroundColor = new vscode.ThemeColor("statusBarItem.errorBackground");
    const md = new vscode.MarkdownString(undefined, true);
    md.appendMarkdown(`**Deploy Center** · ${this.matched ? t("this repo") : t("all projects")}\n\n`);
    if (!this.shown.length) md.appendMarkdown((state === "nomatch" ? t("No project deploys from this folder's repo.") : t("No projects found.")) + "\n\n");
    for (const p of this.shown.slice(0, 15)) md.appendText(`${p.name}: ${describe(p)}\n`).appendMarkdown("\n");
    if (this.shown.length > 15) md.appendText(t("… and {0} more", this.shown.length - 15) + "\n");
    if (this.cost) md.appendText(this.cost + "\n").appendMarkdown("\n");
    if (this.freeze?.closedNow) md.appendText(t("$(lock) Deploys are closed now (deploy freeze).") + "\n").appendMarkdown("\n");
    if (this.warning) md.appendMarkdown("\n").appendText(`⚠ ${this.warning}`);
    s.tooltip = md;
  }

  // ---- tree ----

  getChildren(el?: Project): Project[] {
    return el || this.state !== "ok" ? [] : this.shown;
  }

  getTreeItem(p: Project): vscode.TreeItem {
    const item = new vscode.TreeItem(p.name, vscode.TreeItemCollapsibleState.None);
    item.id = `${p.platform}:${p.name}`;
    item.description = describe(p);
    item.tooltip = `${p.name} (${platformLabel(p.platform)})${p.repo ? `\n${p.repo}` : ""}\n${describe(p)}`;
    item.iconPath = p.failed ? new vscode.ThemeIcon("error", new vscode.ThemeColor("errorForeground"))
      : p.building ? new vscode.ThemeIcon("sync~spin")
      : p.waiting ? new vscode.ThemeIcon("clock", new vscode.ThemeColor("charts.yellow"))
      : p.waitingUnknown ? new vscode.ThemeIcon("question")
      : new vscode.ThemeIcon("check", new vscode.ThemeColor("charts.green"));
    item.contextValue = ["project", p.waiting && "waiting", p.failed && "failed", p.building && "building",
      canPreview(p) && "can-preview", canRollback(p) && "can-rollback", p.building && canCancel(p) && "can-cancel"].filter(Boolean).join(" ");
    item.command = { command: "deployCenter.menu", title: t("Actions"), arguments: [p] };
    // Screen readers: the name and the state in words, not only a colour and an icon.
    item.accessibilityInformation = { label: `${p.name}, ${describe(p)}`, role: "treeitem" };
    return item;
  }

  // ---- actions ----

  /** What the window shows, for the test in a real editor (e2e/): the status bar text and the tree's context values. */
  snapshot(): { state: string; statusText: string; items: { name: string; contextValue: string }[] } {
    return { state: this.state, statusText: this.status.text,
      items: this.shown.map((p) => ({ name: p.name, contextValue: this.getTreeItem(p).contextValue ?? "" })) };
  }

  private need(): Runner | null {
    if (this.run) return this.run;
    void this.missingMenu();
    return null;
  }

  async missingMenu(): Promise<void> {
    const pick = await vscode.window.showQuickPick([
      { label: t("$(globe) Get Deploy Center"), detail: t("The free Mac app includes the deploys command. {0}", SITE), id: "site" },
      { label: t("$(gear) Set the path to deploys"), detail: t("Settings: Deploy Center › Cli Path"), id: "settings" },
      { label: t("$(refresh) Look again"), id: "again" },
    ], { title: t("Deploy Center: the deploys command was not found") });
    if (pick?.id === "site") void vscode.env.openExternal(vscode.Uri.parse(SITE));
    if (pick?.id === "settings") void vscode.commands.executeCommand("workbench.action.openSettings", "deployCenter.cliPath");
    if (pick?.id === "again") { this.locate(); void this.refresh(); }
  }

  /** The status bar click: one project's actions, or first which project. */
  async menu(project?: Project): Promise<void> {
    if (!this.run && this.state === "missing") return this.missingMenu();
    if (project) return this.projectMenu(project);
    if (this.state === "error") {
      const show = t("$(output) Show output"), again = t("$(refresh) Refresh");
      const pick = await vscode.window.showQuickPick([{ label: show }, { label: again }],
        { title: "Deploy Center", placeHolder: t("Could not read the projects: {0}", this.warning ?? t("unknown error")) });
      if (pick?.label === show) this.output.show();
      if (pick?.label === again) return this.refresh();
      return;
    }
    if (this.shown.length === 1) return this.projectMenu(this.shown[0], true);
    type Item = vscode.QuickPickItem & { project?: Project; id?: string };
    const items: Item[] = [];
    const waiting = this.shown.filter((p) => p.waiting);
    if (this.matched && waiting.length) items.push({ label: count(waiting.length, "$(rocket) Deploy {0} waiting project of this repo…", "$(rocket) Deploy {0} waiting projects of this repo…"), id: "repo" });
    for (const p of this.shown) items.push({ label: p.name, description: describe(p), project: p });
    items.push({ label: t("$(history) Recent deploys…"), description: t("the last 7 days, from the journal"), id: "recent" });
    items.push({ label: t("$(refresh) Refresh"), id: "refresh" });
    const pick = await vscode.window.showQuickPick(items, { title: "Deploy Center", placeHolder: this.shown.length ? t("Pick a project") : t("Nothing to show") });
    if (pick?.id === "repo") return this.deployRepo();
    if (pick?.id === "recent") return this.recent();
    if (pick?.id === "refresh") return this.refresh();
    if (pick?.project) return this.projectMenu(pick.project);
  }

  /** `only`: the status bar opened it for the one project shown, so what the list would offer is here too. */
  async projectMenu(p: Project, only = false): Promise<void> {
    type Item = vscode.QuickPickItem & { id: string };
    const items: Item[] = [
      { label: t("$(link-external) Open site"), id: "open" },
      { label: t("$(dashboard) Open dashboard"), description: t("the project's page at {0}", platformLabel(p.platform)), id: "dashboard" },
      { label: t("$(output) Show log"), description: p.failed ? t("the newest build failed") : undefined, id: "log" },
      { label: t("$(markdown) Copy release notes"), id: "notes" },
    ];
    if (p.waiting) items.push({ label: t("$(git-compare) Show waiting changes"), description: t("commits and files that are not live yet"), id: "changes" });
    if (p.waiting) items.push({ label: t("$(clock) Snooze…"), description: t("leave it out of waiting for a while"), id: "snooze" });
    if (p.waiting || p.failed) items.push({ label: t("$(question) Why is it not live?"), description: t("what holds it back, and what clears it"), id: "why" });
    const preview: Item | null = canPreview(p) ? { label: t("$(eye) Deploy preview…"), description: t("production stays as it is"), id: "preview" } : null;
    if (p.waiting && preview) items.unshift(preview);
    if (p.failed) items.unshift({ label: t("$(copy) Copy for AI"), description: t("the first error block, ready to paste"), id: "ai" });
    if (canRollback(p)) items.push({ label: t("$(history) Preview a rollback"), description: t("what it would go back to; changes nothing"), id: "rollback-preview" });
    if (canRollback(p)) items.push({ label: t("$(history) Roll back…"), description: t("production to the deploy before"), id: "rollback" });
    // With something waiting, deploying is what the menu is for: first. With nothing waiting it
    // only rebuilds the same commit (a paid build), so it goes last with the preview, where a
    // quick Enter misses both.
    if (p.waiting) items.unshift({ label: t("$(rocket) Deploy…"), description: p.building ? alreadyBuilding() : describe(p), id: "deploy" });
    else {
      if (preview) items.push(preview);
      items.push({ label: t("$(rocket) Deploy again…"), description: p.building ? alreadyBuilding() : p.waitingUnknown ? t("waiting unknown") : t("nothing waiting: rebuilds the newest commit"), id: "deploy" });
    }
    // A running build: stopping it comes first, as it is why the menu was opened; it asks before it stops anything.
    if (p.building && canCancel(p)) items.unshift({ label: t("$(debug-stop) Stop build…"), description: t("the build that is running now"), id: "cancel" });
    if (only) items.push({ label: t("$(history) Recent deploys…"), description: t("the last 7 days, from the journal"), id: "recent" }, { label: t("$(refresh) Refresh"), id: "refresh" });
    const pick = await vscode.window.showQuickPick(items, { title: `${p.name} (${platformLabel(p.platform)})` });
    switch (pick?.id) {
      case "recent": return this.recent();
      case "refresh": return this.refresh();
      case "deploy": return this.deploy(p);
      case "open": return this.open(p, false);
      case "dashboard": return this.open(p, true);
      case "cancel": return this.cancelBuild(p);
      case "log": return this.showLog(p);
      case "ai": return this.copyForAi(p);
      case "notes": return this.copyNotes(p);
      case "changes": return this.showChanges(p);
      case "snooze": return this.snooze(p);
      case "why": return this.whyNotLive(p);
      case "preview": return this.deployPreview(p);
      case "rollback": return this.rollback(p);
      case "rollback-preview": return this.rollbackPreview(p);
    }
  }

  private async startOne(run: Runner, p: Project): Promise<{ ok: boolean; text: string; url: string | null; id?: string | null; unsure?: boolean }> {
    const r = await run(deployArgs(p, false, p.headSha), DEPLOY_TIMEOUT_MS);
    const d = parseDeploy(r.stdout);
    if (r.code === 0 && d) return { ok: true, text: [t("{0}: started ({1})", p.name, d.state ?? t("queued")), ...meansLines(p.platform)].join(" "), url: d.url, id: d.id };
    return { ok: false, text: `${p.name}: ${deployFailure(r)}`, url: null, unsure: r.timedOut };
  }

  /** Projects whose deploy dialog or start is open: a second click does not open a second one. */
  private readonly starting = new Set<string>();

  async deploy(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    const key = `${p.platform}:${p.name}`;
    if (this.starting.has(key)) { void vscode.window.showInformationMessage(t("{0} is being started already.", p.name)); return; }
    this.starting.add(key);
    try { await this.deployOne(run, p); } finally { this.starting.delete(key); }
  }

  /** What the CLI says about one deploy (risk, window, rule, budget), read before the question; it starts nothing. Turned off, slow or unreadable: null. */
  private async previewsOf(run: Runner, list: Project[]): Promise<(DeployPreview | null)[]> {
    if (!cfg().previewBeforeDeploy) return list.map(() => null);
    return vscode.window.withProgress({ location: vscode.ProgressLocation.Window, title: t("Checking {0}…", list.map((p) => p.name).join(", ")) },
      () => Promise.all(list.map((p) => loadDeployPreview(run, p, Math.min(cfg().timeoutMs, 30_000)).catch(() => null))));
  }

  /** Without a preview, the deploy window already read for the status bar still says "closed". */
  private closedLines(): string[] {
    return this.freeze?.configured && this.freeze.closedNow
      ? [t("The deploy window is closed ({0}): the start will be refused.", this.freeze.reason ? plain(this.freeze.reason, 80) : t("closed time"))] : [];
  }

  private async deployOne(run: Runner, p: Project): Promise<void> {
    // A building project never counts as waiting, so "nothing is waiting" would be wrong while one runs.
    const what = [
      ...meansLines(p.platform),
      ...(p.waiting ? [describe(p)] : p.building ? [] : [t("Nothing is known to be waiting; this deploys the newest commit again.")]),
      ...(p.building ? [alreadyBuilding()] : []),
    ];
    const [pv] = await this.previewsOf(run, [p]);
    const go = t("Deploy");
    const closed = pv ? [] : this.closedLines();
    const approvals = pv ? await loadApprovals(run, p, Math.min(cfg().timeoutMs, 30_000)).catch(() => null) : null;
    const signed = approvals ? [t("Approvals: {0} of {1} given.", approvals.have, approvals.need)] : [];
    const ok = await vscode.window.showWarningMessage(t("Deploy {0} to production on {1}?", p.name, platformLabel(p.platform)),
      { modal: true, detail: [...what, ...closed, ...signed, ...deployPreviewLines(pv)].join("\n") }, go);
    if (ok !== go) return;
    const res = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: t("Starting {0}…", p.name) }, () => this.startOne(run, p));
    this.output.appendLine(res.text);
    if (res.ok) {
      // Following starts now, not once the toast is closed (it waits for a click), and the start lock is let go.
      void this.follow(p, false, res.id);
      const openIt = t("Open deploy");
      void (res.url ? vscode.window.showInformationMessage(res.text, openIt) : vscode.window.showInformationMessage(res.text)).then((btn) => {
        if (btn === openIt && safeExternalUrl(res.url)) void vscode.env.openExternal(vscode.Uri.parse(safeExternalUrl(res.url) as string));
      });
    } else {
      void vscode.window.showErrorMessage(res.text);
      this.refreshLater();
    }
  }

  /**
   * After a start or a rollback: look every 15 s (at most 60 looks) until the build is live or failed, then say so.
   * Each look reads the states only (no GitHub calls); the full read comes once, at the end.
   * A start that named its deploy is followed by that id instead (followStarted).
   */
  private async follow(p: Project, afterRollback = false, id?: string | null): Promise<void> {
    const key = `${p.platform}:${p.name}`;
    this.following.add(key);
    try { await (id ? this.followStarted(p, id) : this.followBuild(p, afterRollback)); } finally { this.following.delete(key); }
  }

  /** The end of the deploy that was started, not of whatever is newest: `deploys watch` follows that one. It only reads. */
  private async followStarted(p: Project, id: string): Promise<void> {
    const run = this.run;
    if (!run) return;
    this.refreshLater(3_000); // the tree shows the build
    const r = await run(["watch", p.ref, id, "--timeout", "15m", "--json", "--quiet"], 16 * 60_000);
    if (this.disposed) return;
    await this.refresh();
    const now = this.all.find((x) => x.platform === p.platform && x.name === p.name) ?? p;
    const step = watchStep(r.stdout);
    if (step === "live") this.sayLive(now);
    if (step === "failed") void this.sayFailed(now);
    if (step === "canceled") void vscode.window.showWarningMessage(t("{0}: the build was canceled.", p.name));
    if (step === "building") void vscode.window.showInformationMessage(t("{0} is still building; I stopped watching after 15 minutes.", p.name));
    if (step === "unknown") await this.unknownResult(p);
  }

  private sayLive(p: Project): void {
    const site = t("Open site");
    void vscode.window.showInformationMessage(t("{0} is live.", p.name), site).then((b) => { if (b === site) void this.open(p, false); });
  }

  private async followBuild(p: Project, afterRollback: boolean): Promise<void> {
    let seen = false;
    let now: Project | undefined = p;
    for (let looks = 1; looks <= 60; looks++) {
      if (!await this.sleep(this.followMs)) return;
      const read = await this.readStates();
      if (!read) continue;
      now = read.list.find((x) => x.platform === p.platform && x.name === p.name);
      // Missing from a list a host did not fully answer: not gone, look again.
      if (!now && !read.complete) continue;
      if (now?.building) seen = true;
      const step = followStep(now, seen, looks);
      if (step === "wait") continue;
      await this.refresh();
      // A rollback that built nothing: the newest attempt is still the one rolled back from, so its state says nothing.
      if (afterRollback && !seen) return;
      if (step === "live") this.sayLive(now ?? p);
      if (step === "canceled") void vscode.window.showWarningMessage(t("{0}: the build was canceled.", p.name));
      if (step === "gone") await this.unknownResult(p);
      if (step === "failed" && now) void this.sayFailed(now);
      return;
    }
    await this.refresh();
    // A long build is not an unknown result: say that it still runs.
    if (now?.building) void vscode.window.showInformationMessage(t("{0} is still building; I stopped watching after 15 minutes.", p.name));
    else if (!afterRollback || seen) await this.unknownResult(p);
  }

  /** Every project's newest state, shown in the tree; null when it cannot be read. Deploys followed at once share
   *  one `status` run: it reads every project of every platform anyway. */
  private states: Promise<{ list: Project[]; complete: boolean } | null> | null = null;
  private readStates(): Promise<{ list: Project[]; complete: boolean } | null> {
    return (this.states ??= this.loadAllStates().finally(() => { this.states = null; }));
  }

  private async loadAllStates(): Promise<{ list: Project[]; complete: boolean } | null> {
    const run = this.run;
    if (!run) return null;
    const read = await loadStates(run, cfg().timeoutMs);
    if (!read || this.disposed) return null;
    const states = read.list;
    const find = (x: Project) => states.find((y) => y.platform === x.platform && y.name === x.name);
    for (const list of [this.all, this.shown]) {
      for (const x of list) {
        const y = find(x);
        if (y) Object.assign(x, { building: y.building, failed: y.failed, canceled: y.canceled, state: y.state });
      }
    }
    if (this.state === "ok") this.render("ok");
    return read;
  }

  private async unknownResult(p: Project): Promise<void> {
    const logBtn = t("Show log");
    const btn = await vscode.window.showWarningMessage(t("{0}: the result is not known. Look at its log or refresh.", p.name), logBtn);
    if (btn === logBtn) await this.showLog(p);
  }

  /** A preview deploy (Vercel): asked first, not followed (the tree shows production). */
  async deployPreview(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    if (!canPreview(p)) { void vscode.window.showInformationMessage(t("{0} has no preview deploys here.", p.name)); return; }
    const go = t("Deploy preview");
    const ok = await vscode.window.showWarningMessage(t("Deploy a preview of {0}?", p.name),
      { modal: true, detail: t("Builds the newest commit at a preview address. Production stays as it is.") }, go);
    if (ok !== go) return;
    const r = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: t("Starting a preview of {0}…", p.name) },
      () => run(deployArgs(p, true), DEPLOY_TIMEOUT_MS));
    const d = parseDeploy(r.stdout);
    if (r.code !== 0 || !d) { const msg = `${p.name}: ${deployFailure(r)}`; this.output.error(msg); void vscode.window.showErrorMessage(msg); return; }
    const text = t("{0}: preview started ({1})", p.name, d.state ?? t("queued"));
    this.output.appendLine(text);
    if (d.id) void this.followPreview(run, p, d.id);
    const openIt = t("Open preview");
    const btn = await (d.url ? vscode.window.showInformationMessage(text, openIt) : vscode.window.showInformationMessage(text));
    if (btn === openIt) this.openUrl(d.url);
  }

  private openUrl(url: string | null): void {
    if (safeExternalUrl(url)) void vscode.env.openExternal(vscode.Uri.parse(safeExternalUrl(url) as string));
  }

  /** The end of a preview build, which the tree does not show: `deploys watch` follows that one deploy. It only reads. */
  private async followPreview(run: Runner, p: Project, id: string): Promise<void> {
    const r = await run(["watch", p.ref, id, "--preview", "--timeout", "15m", "--json", "--quiet"], 16 * 60_000);
    if (this.disposed) return;
    let w: { phase?: unknown; url?: unknown } = {};
    try { w = JSON.parse(r.stdout) as typeof w; } catch { /* an older CLI, or it could not say */ }
    if (w.phase === "ready") {
      const openIt = t("Open preview"), url = typeof w.url === "string" ? w.url : null;
      const msg = t("{0}: the preview is ready.", p.name);
      if (await (url ? vscode.window.showInformationMessage(msg, openIt) : vscode.window.showInformationMessage(msg)) === openIt) this.openUrl(url);
    } else if (w.phase === "failed") {
      const logBtn = t("Show log");
      if (await vscode.window.showErrorMessage(t("{0}: the preview build failed.", p.name), logBtn) === logBtn) await this.showLog(p, id);
    } else if (w.phase === "canceled") void vscode.window.showWarningMessage(t("{0}: the build was canceled.", p.name));
    else void vscode.window.showWarningMessage(t("{0}: the preview's result is not known. Look at the dashboard.", p.name));
  }

  /** What a rollback would do, from the deploy history. It only reads; going back is the separate "Roll back…" after it. */
  async rollbackPreview(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    if (!canRollback(p)) { void vscode.window.showInformationMessage(t("{0} cannot be rolled back from here: {1} has no rollback in deploys.", p.name, platformLabel(p.platform))); return; }
    await this.loadCapsOnce();
    // The CLI's own answer where it has one (the deploy the rollback really picks); a guess from the history otherwise.
    if (this.rollbackDry) {
      const r = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: t("Reading the deploys of {0}…", p.name) },
        () => run(rollbackDryArgs(p), cfg().timeoutMs));
      const d = r.code === 0 ? parseRollbackDry(r.stdout) : null;
      if (r.code !== 0) { void vscode.window.showInformationMessage(`${p.name}: ${errorLine(r, "rollback --dry-run")}`, { modal: true, detail: t("Nothing was changed. Refresh and try again, or run this in a terminal to see why: {0}", `deploys rollback ${p.ref} --dry-run`) }); return; }
      if (d) return this.offerRollback(p, rollbackDryText(p.name, platformLabel(p.platform), d));
    }
    const rows = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: t("Reading the deploys of {0}…", p.name) },
      () => loadHistory(run, p, cfg().timeoutMs).catch(() => null));
    if (!rows) { void vscode.window.showErrorMessage(t("{0}: the deploy history could not be read.", p.name)); return; }
    const prev = rollbackPreview(rows);
    const text = rollbackPreviewText(p.name, prev);
    if (!prev) { void vscode.window.showInformationMessage(text.message, { modal: true, detail: text.detail }); return; }
    return this.offerRollback(p, text);
  }

  private async offerRollback(p: Project, { message, detail }: { message: string; detail: string }): Promise<void> {
    const go = t("Roll back…");
    // The button only opens the usual confirmation of "Roll back"; nothing changes before that one is confirmed.
    const pick = await vscode.window.showInformationMessage(message, { modal: true, detail }, go);
    if (pick === go) await this.rollback(p);
  }

  async showFreeze(): Promise<void> {
    if (!this.run) { await this.missingMenu(); return; }
    await this.loadExtras();
    if (!this.freeze || !this.freeze.configured) { void vscode.window.showInformationMessage(t("No closed times are set. Deploys are allowed at any time."), { detail: t("Set one in a terminal: deploys freeze add fri 15:00") }); return; }
    void vscode.window.showInformationMessage(freezeStatusText(this.freeze) ?? "", { modal: true, detail: freezeTooltip(this.freeze) });
  }

  /** The open outages as a list (the status bar item's click); one of them opens its project's actions. */
  async showOutages(): Promise<void> {
    if (!this.run) { await this.missingMenu(); return; }
    if (!this.outages?.length) return this.menu();
    const items = this.outages.map((o) => ({ label: `$(error) ${o.name}`, description: [o.platform && platformLabel(o.platform.toLowerCase()), o.since && (localTime(Date.parse(o.since)) || o.since)].filter(Boolean).join(" · "), outage: o }));
    const pick = await vscode.window.showQuickPick(items, { title: t("Open outages"), placeHolder: t("A failed deploy with no deploy after it:") });
    // By name and host: two hosts may hold the name, and the actions include deploy and rollback.
    const p = pick && projectOf(pick.outage, this.all, platformLabel);
    if (p) return this.projectMenu(p);
  }

  /**
   * Whether a commit or pull request is live yet, per project (`deploys is-live --exit-zero --json`). The box starts with
   * the commit checked out here; #42 asks for a pull request. Reads GitHub and the journal; starts nothing.
   */
  async isLive(): Promise<void> {
    const run = this.need(); if (!run) return;
    const head = await workspaceHead();
    const typed = await vscode.window.showInputBox({
      title: t("Is it live yet?"),
      prompt: t("A commit, or a pull request like #42"),
      value: /^[0-9a-f]{40}$/i.test(head) ? head.slice(0, 12) : "",
      validateInput: (v) => (isLiveRef(v) ? null : t("A commit (7 to 40 hex characters) or #42")),
    });
    const ref = typed === undefined ? null : isLiveRef(typed);
    if (!ref) return;
    const r = await vscode.window.withProgress({ location: vscode.ProgressLocation.Window, title: t("Checking {0}…", ref) },
      () => loadIsLive(run, ref, cfg().timeoutMs).catch(() => null));
    if (!r) { void vscode.window.showWarningMessage(t("Could not tell. In a terminal: deploys is-live {0}", ref.startsWith("#") ? `'${ref}'` : ref)); return; }
    const { message, detail } = isLiveText(r, ref);
    void vscode.window.showInformationMessage(message, { modal: true, detail });
  }

  /**
   * The checks of the production sites in one run (`deploys site-check --exit-zero --json`): DNS, search engines, security
   * headers, redirects, mixed content, cookies, caching, compression and head tags, each with what needs a look. Reads only; "Copy" copies the text.
   */
  async siteChecks(): Promise<void> {
    const run = this.need(); if (!run) return;
    const r = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: t("Checking the production sites…") },
      () => loadSiteChecks(run, Math.max(cfg().timeoutMs, 300_000)).catch(() => null));
    if (!r) { void vscode.window.showWarningMessage(t("The sites could not be checked. In a terminal: deploys site-check")); return; }
    const { message, detail } = siteCheckText(r);
    const copy = t("Copy");
    if (await vscode.window.showInformationMessage(message, { modal: true, detail }, copy) === copy) await vscode.env.clipboard.writeText(`${message}\n\n${detail}`);
  }

  /**
   * The checks of the projects' GitHub repos in one run (`deploys repo-check --markdown --exit-zero`): security alerts,
   * secret and code scanning, branch protection, risky workflows, runtimes, hygiene and bot pull requests. Reads only;
   * "Copy" copies the Markdown list.
   */
  async repoChecks(): Promise<void> {
    const run = this.need(); if (!run) return;
    const md = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: t("Checking the repos…") },
      () => loadRepoChecks(run, Math.max(cfg().timeoutMs, 300_000)).catch(() => null));
    const r = md ? repoCheckText(md) : null;
    if (!md || !r) { void vscode.window.showWarningMessage(t("The repos could not be checked. In a terminal: deploys repo-check")); return; }
    const copy = t("Copy");
    if (await vscode.window.showInformationMessage(r.message, { modal: true, detail: r.detail }, copy) === copy) await vscode.env.clipboard.writeText(md + "\n");
  }

  /** The month's costs, read again now (the status bar item's click). */
  async showCosts(): Promise<void> {
    if (!this.run) { await this.missingMenu(); return; }
    await this.loadExtras(true);
    if (!this.monthCost) { void vscode.window.showInformationMessage(t("The costs could not be read (Vercel's charges only; Vercel must be on).")); return; }
    void vscode.window.showInformationMessage(costTooltip(this.monthCost).split("\n").join(" "));
  }

  /**
   * What happened in the last 7 days (deploys, failures, rollbacks, stops), newest first, for the projects of this
   * window; with no project of this repo, every project's. The local journal only; picking an entry opens its project's actions.
   */
  async recent(): Promise<void> {
    const run = this.need(); if (!run) return;
    if (this.state === "loading") await this.refresh();
    const all = await vscode.window.withProgress({ location: vscode.ProgressLocation.Window, title: t("Reading the journal…") },
      () => loadTimeline(run, 7, cfg().timeoutMs).catch(() => null));
    if (!all) { void vscode.window.showErrorMessage(t("The journal could not be read (deploys timeline).")); return; }
    const list = this.matched ? timelineFor(all, this.shown, platformLabel) : all;
    if (!list.length) {
      void vscode.window.showInformationMessage(this.matched ? t("Nothing happened to this repo's projects in the last 7 days.") : t("Nothing happened in the last 7 days."));
      return;
    }
    type Item = vscode.QuickPickItem & { project?: Project };
    const items: Item[] = list.slice(0, 100).map((e) => ({
      label: `${timelineIcon(e.kind)} ${e.name}`,
      description: `${e.kind} · ${timelineWhen(e.at)}`,
      detail: e.detail || undefined,
      project: projectOf(e, this.all, platformLabel),
    }));
    const pick = await vscode.window.showQuickPick(items, {
      title: this.matched ? t("Recent deploys of this repo") : t("Recent deploys"),
      placeHolder: t("{0} entries in the last 7 days; pick one for its project's actions", list.length),
      matchOnDescription: true, matchOnDetail: true,
    });
    if (pick?.project) return this.projectMenu(pick.project);
  }

  get pendingList(): PendingRow[] { return this.state === "ok" ? pendingRows(this.shown) : []; }

  /** Projects whose rollback dialog or run is open: a second one would go back one more deploy. */
  private readonly rolling = new Set<string>();

  /** Production back to the deploy before the current one: a live site changes, so asked first. */
  async rollback(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    if (!canRollback(p)) { void vscode.window.showInformationMessage(t("{0} cannot be rolled back from here: {1} has no rollback in deploys.", p.name, platformLabel(p.platform))); return; }
    const key = `${p.platform}:${p.name}`;
    if (this.rolling.has(key)) { void vscode.window.showInformationMessage(t("{0} is being rolled back already.", p.name)); return; }
    this.rolling.add(key);
    try { await this.rollbackOne(run, p); } finally { this.rolling.delete(key); }
  }

  /** The line of the confirmation that names the target, from the CLI's dry run; "" when it does not say. */
  private async rollbackTarget(run: Runner, p: Project): Promise<string> {
    await this.loadCapsOnce();
    if (!this.rollbackDry) return "";
    const r = await vscode.window.withProgress({ location: vscode.ProgressLocation.Window, title: t("Reading the deploys of {0}…", p.name) },
      () => run(rollbackDryArgs(p), Math.min(cfg().timeoutMs, 30_000)));
    const d = r.code === 0 ? parseRollbackDry(r.stdout) : null;
    if (!d?.known || !d.id) return "";
    const what = d.sha ? d.sha.slice(0, 7) : d.id;
    return t("Goes back to: {0}", d.createdAt !== null ? `${what} · ${localTime(d.createdAt * 1000)}` : what);
  }

  private async rollbackOne(run: Runner, p: Project): Promise<void> {
    const target = await this.rollbackTarget(run, p);
    const go = t("Roll back");
    const ok = await vscode.window.showWarningMessage(t("Roll back {0} on {1}?", p.name, platformLabel(p.platform)),
      { modal: true, detail: [t("Production goes back to the deploy before the current one. The site changes at once."), target].filter(Boolean).join("\n") }, go);
    if (ok !== go) return;
    const r = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: t("Rolling back {0}…", p.name) },
      () => run(rollbackArgs(p), DEPLOY_TIMEOUT_MS));
    const d = parseDeploy(r.stdout);
    // Exit 0 without an answer it can read: it most likely rolled back. Saying "failed" would
    // invite a second rollback, which goes back one more deploy.
    if (r.code === 0 && !d) {
      const msg = t("{0}: the rollback ran, but its answer could not be read. Check its state (Refresh) before you roll back again.", p.name);
      this.output.warn(msg); void vscode.window.showWarningMessage(msg); this.refreshLater(3_000); return;
    }
    if (r.code !== 0 || !d) { const msg = `${p.name}: ${r.timedOut ? t("the rollback did not answer in time. Check its state (Refresh) before you try again.") : errorLine(r, "rollback")}`; this.output.error(msg); void vscode.window.showErrorMessage(msg); return; }
    const to = d.id ?? t("the deploy before");
    const text = d.state ? t("{0}: rolled back to {1} ({2})", p.name, to, d.state) : t("{0}: rolled back to {1}", p.name, to);
    this.output.appendLine(text);
    void vscode.window.showInformationMessage(text);
    // Already live (an instant rollback): nothing to follow. Otherwise it builds: say when it is done.
    if (d.state && !/^(ready|live)$/i.test(d.state)) void this.follow(p, true); else this.refreshLater(3_000);
  }

  /** Stops the running build: the newest deploy goes, production stays as it is. Asked first. */
  async cancelBuild(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    if (!canCancel(p)) { void vscode.window.showInformationMessage(t("{0}: {1} cannot stop a build from here.", p.name, platformLabel(p.platform))); return; }
    if (!p.building) { void vscode.window.showInformationMessage(t("{0} is not building right now.", p.name)); return; }
    const go = t("Stop build");
    const ok = await vscode.window.showWarningMessage(t("Stop the build of {0} on {1}?", p.name, platformLabel(p.platform)),
      { modal: true, detail: t("The build that is running now is canceled. Production stays on the deploy it has.") }, go);
    if (ok !== go) return;
    const r = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: t("Stopping the build of {0}…", p.name) },
      () => run(cancelArgs(p), 60_000));
    if (r.code !== 0) {
      const msg = `${p.name}: ${r.timedOut ? t("stopping did not answer in time. Check its state (Refresh).") : errorLine(r, "cancel")}`;
      this.output.error(msg); void vscode.window.showErrorMessage(msg); this.refreshLater(3_000); return;
    }
    const text = t("{0}: the build was stopped.", p.name);
    this.output.appendLine(text);
    void vscode.window.showInformationMessage(text);
    this.refreshLater(3_000);
  }

  /** Leaves a waiting project out of "waiting" (and of deploy-changed) for a while with `deploys snooze`; it comes back
   *  by itself. Deploys nothing, so it does not ask first; the message that follows offers Undo. */
  async snooze(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    const choices = [
      { label: t("6 hours"), d: "6h" }, { label: t("1 day"), d: "1d" }, { label: t("3 days"), d: "3d" }, { label: t("1 week"), d: "7d" },
    ];
    const pick = await vscode.window.showQuickPick(choices, { title: t("Snooze {0}: leave it out of waiting for…", p.name) });
    if (!pick) return;
    const r = await this.quietly(t("Snoozing {0}…", p.name), () => run(snoozeArgs(p, pick.d), 30_000));
    if (r.code !== 0) { void vscode.window.showErrorMessage(`${p.name}: ${errorLine(r, "deploys snooze")}`); return; }
    const until = snoozeUntil(r.stdout);
    const text = until ? t("{0} is snoozed until {1}.", p.name, until) : t("{0} is snoozed.", p.name);
    this.output.info(text);
    void this.refresh();
    const undo = t("Undo");
    if (await vscode.window.showInformationMessage(text, undo) !== undo) return;
    const u = await run(snoozeArgs(p, null), 30_000);
    if (u.code !== 0) { void vscode.window.showErrorMessage(`${p.name}: ${errorLine(u, "deploys snooze --undo")}`); return; }
    void vscode.window.showInformationMessage(t("{0} counts as waiting again.", p.name));
    void this.refresh();
  }

  async deployRepo(): Promise<void> {
    const run = this.need(); if (!run) return;
    if (this.state === "loading") await this.refresh();
    const waiting = this.matched ? backendsFirst(this.shown.filter((p) => p.waiting)) : [];
    if (!waiting.length) {
      void vscode.window.showInformationMessage(!this.matched ? t("No project deploys from this folder's repo.")
        : this.shown.some((p) => p.waitingUnknown) ? t("What waits could not be read: {0}", this.warning ?? t("unknown error")) : t("Nothing of this repo is waiting."));
      return;
    }
    // The same lock as a single deploy: what is being started already is left out.
    const free = waiting.filter((p) => !this.starting.has(`${p.platform}:${p.name}`));
    if (!free.length) { void vscode.window.showInformationMessage(t("{0} is being started already.", waiting.map((p) => p.name).join(", "))); return; }
    for (const p of free) this.starting.add(`${p.platform}:${p.name}`);
    try { await this.deployMany(run, free); } finally { for (const p of free) this.starting.delete(`${p.platform}:${p.name}`); }
  }

  private async deployMany(run: Runner, waiting: Project[]): Promise<void> {
    const previews = await this.previewsOf(run, waiting);
    const lines = waiting.flatMap((p, i) => [`• ${p.name}: ${describe(p)}`,
      ...[...meansLines(p.platform), ...(p.building ? [alreadyBuilding()] : []), ...deployPreviewLines(previews[i])].map((l) => `    ${l}`)]);
    const go = t("Deploy");
    const ok = await vscode.window.showWarningMessage(count(waiting.length, "Deploy {0} project of this repo to production?", "Deploy {0} projects of this repo to production?"),
      { modal: true, detail: [...(previews.includes(null) ? this.closedLines() : []), ...lines].join("\n") }, go);
    if (ok !== go) return;
    const results = await vscode.window.withProgress({ location: vscode.ProgressLocation.Notification, title: t("Starting deploys…") }, async (prog) => {
      const out = [];
      for (const p of waiting) { prog.report({ message: p.name }); out.push(await this.startOne(run, p)); }
      return out;
    });
    for (const r of results) this.output.appendLine(r.text);
    // A failed build of one of them is said at its end, as after a single deploy.
    results.forEach((r, i) => { if (r.ok) void this.follow(waiting[i], false, r.id); });
    const bad = results.filter((r) => !r.ok);
    // No answer in time is not a failed start: it may have started, and is counted on its own.
    const unsure = bad.filter((r) => r.unsure).length;
    const msg = unsure
      ? t("{0} started, {1} did not answer in time (may have started), {2} failed to start.", results.length - bad.length, unsure, bad.length - unsure)
      : t("{0} started, {1} failed to start.", results.length - bad.length, bad.length);
    if (bad.length) void vscode.window.showErrorMessage(`${msg} ${bad.map((b) => b.text).join("; ")}`, t("Show output")).then((b) => { if (b) this.output.show(); });
    else void vscode.window.showInformationMessage(msg);
    this.refreshLater();
  }

  private async readLog(run: Runner, p: Project, lines = cfg().logLines, id?: string): Promise<string | null> {
    const r = await vscode.window.withProgress({ location: vscode.ProgressLocation.Window, title: t("Reading the log of {0}", p.name) },
      () => run(projectArgs("logs", p, String(lines), ...(id ? ["--id", id] : [])), 60_000));
    if (r.code !== 0) { void vscode.window.showErrorMessage(`${p.name}: ${errorLine(r, "deploys logs")}`); return null; }
    return r.stdout;
  }

  /** The newest build's log, or that of one deploy (`id`, a preview). */
  async showLog(p: Project, id?: string): Promise<void> {
    const run = this.need(); if (!run) return;
    const raw = await this.readLog(run, p, cfg().logLines, id); if (raw === null) return;
    // What the editor shows is masked like what is copied: a log may print keys.
    const log = maskSecrets(raw);
    // A read-only document per project: the output channel keeps its warnings and deploy results.
    const head = `── ${p.name} (${platformLabel(p.platform)}) · ${id ? plain(id, 80) : `${t("newest build log")}${p.state ? ` · ${p.state}` : ""}`} ·${new Date().toLocaleTimeString()} ──\n`;
    const uri = vscode.Uri.from({ scheme: LOG_SCHEME, path: `/${p.platform}/${p.name}.log` });
    this.logs.set(uri.path, head + (log.endsWith("\n") ? log : log + "\n"));
    this.logChanged.fire(uri);
    const doc = await vscode.languages.setTextDocumentLanguage(await vscode.workspace.openTextDocument(uri), LOG_LANGUAGE);
    // A failed build opens at its first error, by the rules of "Copy for AI"; any other log at the top.
    const at = p.failed || id ? this.firstErrorIn(uri) : -1;
    await vscode.window.showTextDocument(doc, { preview: true, preserveFocus: true, ...(at >= 0 ? { selection: new vscode.Range(at, 0, at, 0) } : {}) });
    this.output.info(`${t("Opened the build log of {0}.", p.name)}`);
    if (p.failed && !id) {
      const b = await vscode.window.showWarningMessage(t("The newest build of {0} failed.", p.name), t("Copy for AI"));
      if (b) await this.copyForAi(p);
    }
  }

  /** The line of the first error in an open log, or -1. The first line is our own heading. */
  private firstErrorIn(uri: vscode.Uri): number {
    return (this.logs.get(uri.path) ?? "").split("\n").findIndex((l, i) => i > 0 && isErrorLine(clean(l)));
  }

  /** "Go to first error" in the title of a build log: moves the cursor there. */
  async goToFirstError(): Promise<void> {
    const ed = vscode.window.activeTextEditor;
    if (!ed || ed.document.uri.scheme !== LOG_SCHEME) return;
    const at = this.firstErrorIn(ed.document.uri);
    if (at < 0) { void vscode.window.showInformationMessage(t("No error line found in this log.")); return; }
    await vscode.window.showTextDocument(ed.document, { preview: true, selection: new vscode.Range(at, 0, at, 0) });
  }

  /** An answer for the editor's agent (lmtools.ts): reads only, no dialog when the CLI is missing. */
  toolAnswer(tool: (typeof LM_TOOLS)[number], input: unknown): Promise<string> {
    return lmAnswer(tool, input, this.run, cfg().timeoutMs);
  }

  /** What holds one project back (`deploys why <project> --json`): snooze, lock, window, a failed build, a hold rule or
   *  nothing new, each with the command that clears it. Reads only; "Copy commands" copies those commands, it runs none. */
  async whyNotLive(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    const w = await vscode.window.withProgress({ location: vscode.ProgressLocation.Window, title: t("Asking why {0} is not live…", p.name) },
      () => loadWhy(run, p, cfg().timeoutMs).catch(() => null));
    if (!w) { void vscode.window.showWarningMessage(t("That could not be read. In a terminal: deploys why {0}", p.ref)); return; }
    const { message, detail, commands } = whyText(w, p.name);
    const copy = t("Copy commands");
    if (await vscode.window.showInformationMessage(message, { modal: true, detail }, ...(commands ? [copy] : [])) === copy) await vscode.env.clipboard.writeText(commands + "\n");
  }

  /** What waits for one project: why it counts as changed (`deploys explain`) and the commits and files between what is
   *  live and the branch (`deploys diff`), as a read-only document like the build log. Reads only. */
  async showChanges(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    const [why, diff] = await vscode.window.withProgress(
      { location: vscode.ProgressLocation.Window, title: t("Reading the changes of {0}…", p.name) },
      () => Promise.all([run(projectArgs("explain", p), cfg().timeoutMs), run(projectArgs("diff", p), cfg().timeoutMs)]));
    if (diff.code !== 0 && why.code !== 0) { void vscode.window.showErrorMessage(`${p.name}: ${errorLine(diff, "deploys diff")}`); return; }
    const head = `── ${p.name} (${platformLabel(p.platform)}) · ${t("waiting changes")} · ${new Date().toLocaleTimeString()} ──\n`;
    const whyLine = why.code === 0 && why.stdout.trim() ? `${t("Counted as changed?")} ${why.stdout.trim()}\n\n` : "";
    const body = diff.code === 0 ? (diff.stdout.trim() || t("No commits between what is live and the branch.")) : errorLine(diff, "deploys diff");
    const uri = vscode.Uri.from({ scheme: LOG_SCHEME, path: `/${p.platform}/${p.name}.changes` });
    this.logs.set(uri.path, head + whyLine + body + "\n");
    this.logChanged.fire(uri);
    const doc = await vscode.workspace.openTextDocument(uri);
    await vscode.window.showTextDocument(doc, { preview: true, preserveFocus: true });
  }

  async copyForAi(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    // Read far back, whatever the shown length: the first error is often far above the end.
    const text = await this.readLog(run, p, Math.max(2000, cfg().logLines)); if (text === null) return;
    await vscode.env.clipboard.writeText(aiPrompt(p, text));
    void vscode.window.showInformationMessage(firstErrorBlock(text).found
      ? t("Copied the first error of {0}, ready to paste into Claude Code, Cursor or a chat.", p.name)
      : t("No error line found in the log of {0}; copied its last lines.", p.name));
  }

  /** A read that takes a while shows in the status bar, or a second click seems called for. */
  private quietly<T>(title: string, task: () => Promise<T>): Thenable<T> {
    return vscode.window.withProgress({ location: vscode.ProgressLocation.Window, title }, task);
  }

  async copyNotes(p: Project): Promise<void> {
    const run = this.need(); if (!run) return;
    const r = await this.quietly(t("Reading the release notes of {0}…", p.name), () => run(projectArgs("notes", p), cfg().timeoutMs));
    if (r.code !== 0 || !r.stdout.trim()) { void vscode.window.showErrorMessage(`${p.name}: ${errorLine(r, "deploys notes")}`); return; }
    // Commit texts can hold a pasted token: masked like the build log and the MCP server's notes.
    await vscode.env.clipboard.writeText(maskSecrets(r.stdout.trim()) + "\n");
    void vscode.window.showInformationMessage(t("Copied the release notes of {0}.", p.name));
  }

  async open(p: Project, dashboard: boolean): Promise<void> {
    const run = this.need(); if (!run) return;
    const r = await this.quietly(t("Opening {0}…", p.name), () => run(projectArgs("open", p, ...(dashboard ? ["--dashboard"] : [])), 30_000));
    if (r.code !== 0) { void vscode.window.showErrorMessage(`${p.name}: ${errorLine(r, "deploys open")}`); return; }
    // On a Mac the CLI has opened the browser already; elsewhere it prints the address.
    const url = urlIn(r.stdout);
    if (safeExternalUrl(url)) void vscode.env.openExternal(vscode.Uri.parse(safeExternalUrl(url) as string));
  }

  /** A project from a tree item or command argument; asked for when called from the palette. */
  async pick(arg: unknown, filter: (p: Project) => boolean = () => true): Promise<Project | undefined> {
    if (arg && typeof arg === "object") {
      // The "Waiting commits" view hands over its row, not the project.
      if ("row" in arg) return (arg as { row: PendingRow }).row.project;
      if ("name" in arg && "platform" in arg) return arg as Project;
    }
    const list = this.shown.filter(filter);
    if (list.length === 1) return list[0];
    // An empty quick pick would look broken: say why there is nothing to choose.
    if (!list.length) { void vscode.window.showInformationMessage(t("No project fits this command right now.")); return undefined; }
    const pick = await vscode.window.showQuickPick(list.map((p) => ({ label: p.name, description: describe(p), p })), { placeHolder: t("Pick a project") });
    return pick?.p;
  }
}

type PendingNode = { row: PendingRow } | { line: string; id: string };

/** The "Waiting commits" view: each waiting project with its commit count, most first; its lines say what waits. */
export class PendingProvider implements vscode.TreeDataProvider<PendingNode> {
  readonly onDidChangeTreeData: vscode.Event<PendingNode | undefined | void>;
  constructor(private readonly c: Controller) { this.onDidChangeTreeData = c.pendingChanged.event; }

  getChildren(el?: PendingNode): PendingNode[] {
    if (!el) return this.c.pendingList.map((row) => ({ row }));
    if ("row" in el) return pendingDetails(el.row).map((line, i) => ({ line, id: `${el.row.project.platform}:${el.row.project.name}:${i}` }));
    return [];
  }

  getTreeItem(n: PendingNode): vscode.TreeItem {
    if ("line" in n) {
      const item = new vscode.TreeItem(n.line, vscode.TreeItemCollapsibleState.None);
      item.id = n.id;
      return item;
    }
    const p = n.row.project;
    const item = new vscode.TreeItem(p.name, vscode.TreeItemCollapsibleState.Collapsed);
    item.id = `pending:${p.platform}:${p.name}`;
    item.description = pendingLabel(n.row);
    item.iconPath = new vscode.ThemeIcon("git-commit");
    item.contextValue = ["project", "waiting", p.failed && "failed", canPreview(p) && "can-preview", canRollback(p) && "can-rollback",
      p.building && canCancel(p) && "can-cancel"].filter(Boolean).join(" ");
    item.accessibilityInformation = { label: `${p.name}, ${pendingLabel(n.row)}`, role: "treeitem" };
    return item;
  }
}

export function activate(context: vscode.ExtensionContext): { snapshot(): ReturnType<Controller["snapshot"]> } | undefined {
  const c = new Controller();
  if (vscode.tasks?.registerTaskProvider) context.subscriptions.push(vscode.tasks.registerTaskProvider("deploys", taskProvider(() => c.cliPath(), () => c.refs())));
  const reg = (id: string, fn: (...a: unknown[]) => unknown) => context.subscriptions.push(vscode.commands.registerCommand(id, fn));
  reg("deployCenter.refresh", () => c.refresh());
  reg("deployCenter.menu", (p) => c.menu(p as Project | undefined));
  reg("deployCenter.deployRepo", () => c.deployRepo());
  reg("deployCenter.showOutages", () => c.showOutages());
  reg("deployCenter.deployProject", async (a) => { const p = await c.pick(a); if (p) await c.deploy(p); });
  reg("deployCenter.deployPreview", async (a) => { const p = await c.pick(a, canPreview); if (p) await c.deployPreview(p); });
  reg("deployCenter.rollbackPreview", async (a) => { const p = await c.pick(a, canRollback); if (p) await c.rollbackPreview(p); });
  reg("deployCenter.cancelBuild", async (a) => { const p = await c.pick(a, (x) => x.building && canCancel(x)); if (p) await c.cancelBuild(p); });
  reg("deployCenter.showFreeze", () => c.showFreeze());
  reg("deployCenter.recent", () => c.recent());
  reg("deployCenter.costs", () => c.showCosts());
  reg("deployCenter.isLive", () => c.isLive());
  reg("deployCenter.siteChecks", () => c.siteChecks());
  reg("deployCenter.repoChecks", () => c.repoChecks());
  reg("deployCenter.rollback", async (a) => { const p = await c.pick(a, canRollback); if (p) await c.rollback(p); });
  reg("deployCenter.openSite", async (a) => { const p = await c.pick(a); if (p) await c.open(p, false); });
  reg("deployCenter.openDashboard", async (a) => { const p = await c.pick(a); if (p) await c.open(p, true); });
  reg("deployCenter.showLog", async (a) => { const p = await c.pick(a, (x) => x.failed || !c.shown.some((y) => y.failed)); if (p) await c.showLog(p); });
  reg("deployCenter.firstError", () => c.goToFirstError());
  reg("deployCenter.copyForAi", async (a) => { const p = await c.pick(a, (x) => x.failed || !c.shown.some((y) => y.failed)); if (p) await c.copyForAi(p); });
  reg("deployCenter.showChanges", async (a) => { const p = await c.pick(a, (x) => x.waiting); if (p) await c.showChanges(p); });
  reg("deployCenter.snooze", async (a) => { const p = await c.pick(a, (x) => x.waiting); if (p) await c.snooze(p); });
  reg("deployCenter.whyNotLive", async (a) => { const p = await c.pick(a, (x) => x.waiting || x.failed); if (p) await c.whyNotLive(p); });
  reg("deployCenter.copyNotes", async (a) => { const p = await c.pick(a, (x) => x.waiting || !c.shown.some((y) => y.waiting)); if (p) await c.copyNotes(p); });

  const tree = vscode.window.createTreeView("deployCenter.projects", { treeDataProvider: c, showCollapseAll: false });
  const pendingProvider = new PendingProvider(c);
  const pendingTree = vscode.window.createTreeView("deployCenter.pending", { treeDataProvider: pendingProvider, showCollapseAll: true });
  c.pendingChanged.event(() => { pendingTree.description = pendingSummary(c.pendingList) || undefined; });
  c.onShown = (waiting) => {
    // The Activity Bar icon shows how many projects wait; nothing (undefined) when none does.
    tree.badge = waiting > 0 ? { value: waiting, tooltip: count(waiting, "{0} project waiting", "{0} projects waiting") } : undefined;
  };
  context.subscriptions.push(c, tree, pendingTree,
    vscode.workspace.registerTextDocumentContentProvider(LOG_SCHEME, c.logProvider),
    vscode.window.onDidChangeWindowState((s) => { if (s.focused) c.onFocus(); }),
    vscode.workspace.onDidChangeWorkspaceFolders(() => void c.refresh()),
    vscode.workspace.onDidChangeConfiguration((e) => {
      if (!e.affectsConfiguration("deployCenter")) return;
      if (e.affectsConfiguration("deployCenter.cliPath")) c.locate();
      if (e.affectsConfiguration("deployCenter.pollMinutes")) c.schedule();
      void c.refresh();
    }));
  registerTools(context, c);
  c.schedule();
  void c.refresh();
  // Handed out only to a test run in a real editor, never to other extensions.
  return vscode.ExtensionMode && context.extensionMode === vscode.ExtensionMode.Test ? { snapshot: () => c.snapshot() } : undefined;
}

/** The parts of vscode.lm used here: it came with VS Code 1.95, and the extension still runs on 1.85 without it. */
interface LmApi {
  lm?: { registerTool?: (name: string, tool: { invoke(o: { input: unknown }): Promise<unknown> }) => vscode.Disposable };
  LanguageModelToolResult?: new (parts: unknown[]) => unknown;
  LanguageModelTextPart?: new (text: string) => unknown;
}
function registerTools(context: vscode.ExtensionContext, c: Controller): void {
  const { lm, LanguageModelToolResult: Result, LanguageModelTextPart: Text } = vscode as unknown as LmApi;
  if (!lm?.registerTool || !Result || !Text) return;
  for (const name of LM_TOOLS) {
    context.subscriptions.push(lm.registerTool(name, { invoke: async (o) => new Result([new Text(await c.toolAnswer(name, o.input))]) }));
  }
}

export function deactivate(): void {}
