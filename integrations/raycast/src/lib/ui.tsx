import {
  Action,
  ActionPanel,
  Alert,
  Clipboard,
  Color,
  Icon,
  Image,
  Keyboard,
  List,
  Toast,
  confirmAlert,
  getPreferenceValues,
  open,
  openExtensionPreferences,
  showToast,
} from "@raycast/api";
import { aiPrompt, firstErrorBlock } from "./log";
import {
  Hidden,
  FreshRow,
  deployPreviewLines,
  followStep,
  freshTarget,
  plural,
  snoozeUntil,
  waitingSentence,
  meansNote,
} from "./text";
import {
  ChangedProject,
  StatusProject,
  runJson,
  DeploysError,
  DeploysErrorKind,
  UNKNOWN_HINT,
  buildLog,
  cancelBuild,
  deploy,
  deployCenterURL,
  watchDeploy,
  deployPreview,
  mayHaveStarted,
  openProject,
  pinsCommit,
  platformLabel,
  capsOf,
  projectStates,
  releaseNotes,
  rollback,
  snooze,
  unsnooze,
  unignore,
} from "./deploys";

export const INSTALL_URL = "https://github.com/Pschmetzer/deploy-center#readme";

export function errorKind(error: unknown): DeploysErrorKind {
  return error instanceof DeploysError ? error.kind : "failed";
}

export function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

const ERROR_TITLE: Record<DeploysErrorKind, string> = {
  missing: "Deploy Center's CLI was not found",
  auth: "Not logged in",
  timeout: "deploys took too long",
  failed: "deploys could not read your projects",
};

const AUTH_HINT =
  "Log in to your host (for example vercel login, or deploys render set-key for Render; Netlify, Cloudflare Pages, " +
  "AWS Amplify, DigitalOcean and Coolify have their own keys) and to GitHub (gh auth login). " +
  "Run deploys doctor, or open Deploy Center's window: both show which login is missing.";

export function ErrorView(props: { error: unknown; onRetry: () => void }) {
  const kind = errorKind(props.error);
  const message = errorMessage(props.error);
  return (
    <List.EmptyView
      icon={{ source: Icon.Warning, tintColor: Color.Red }}
      title={ERROR_TITLE[kind]}
      description={kind === "auth" ? `${message}\n\n${AUTH_HINT}` : message}
      actions={
        <ActionPanel>
          <Action title="Try Again" icon={Icon.ArrowClockwise} onAction={props.onRetry} />
          <Action title="Open Extension Preferences" icon={Icon.Gear} onAction={openExtensionPreferences} />
          {kind === "missing" && <Action.OpenInBrowser title="Get Deploy Center" url={INSTALL_URL} />}
          {kind === "auth" && <Action.Open title="Open Deploy Center" target="deploycenter://" icon={Icon.AppWindow} />}
        </ActionPanel>
      }
    />
  );
}

// A row at the top of a list for "some of it could not be read".
export function WarningItem(props: { warning?: string; onRetry: () => void }) {
  if (!props.warning) return null;
  return (
    <List.Item
      icon={{ source: Icon.Warning, tintColor: Color.Orange }}
      title="Some projects could not be read"
      subtitle={props.warning.split("\n")[0]}
      accessories={[{ tooltip: props.warning, icon: Icon.Info }]}
      actions={
        <ActionPanel>
          <Action title="Try Again" icon={Icon.ArrowClockwise} onAction={props.onRetry} />
          <Action.CopyToClipboard title="Copy Message" content={props.warning} />
        </ActionPanel>
      }
    />
  );
}

// Vercel and Render keep their look; every other platform gets a neutral one, never Render's purple.
export function platformIcon(platform: string): Image.ImageLike {
  if (platform === "vercel") return { source: Icon.Globe };
  if (platform === "hook") return { source: Icon.Link };
  if (platform === "render") return { source: Icon.Cloud };
  return { source: Icon.HardDrive };
}

const TAG_COLORS: Record<string, Color> = {
  vercel: Color.PrimaryText,
  render: Color.Purple,
  netlify: Color.Green,
  cloudflare: Color.Orange,
  amplify: Color.Yellow,
  digitalocean: Color.Blue,
  coolify: Color.Magenta,
  hook: Color.SecondaryText,
};

export function platformTag(platform: string): List.Item.Accessory {
  return { tag: { value: platformLabel(platform), color: TAG_COLORS[platform] ?? Color.SecondaryText } };
}

async function openWithToast(name: string, projectRef: string, dashboard: boolean) {
  const toast = await showToast({
    style: Toast.Style.Animated,
    title: dashboard ? "Opening dashboard" : "Opening site",
  });
  try {
    const url = await openProject(projectRef, dashboard);
    if (url) await open(url);
    await toast.hide();
  } catch (e) {
    toast.style = Toast.Style.Failure;
    toast.title = `Could not open ${name}`;
    toast.message = errorMessage(e);
  }
}

export async function copyNotes(name: string, projectRef: string) {
  const toast = await showToast({ style: Toast.Style.Animated, title: `Reading release notes for ${name}` });
  try {
    const notes = await releaseNotes(projectRef);
    await Clipboard.copy(notes);
    toast.style = Toast.Style.Success;
    toast.title = "Release notes copied";
    const entries = notes.split("\n").filter((l) => l.startsWith("- ")).length;
    toast.message = `${entries} ${entries === 1 ? "entry" : "entries"}`;
  } catch (e) {
    toast.style = Toast.Style.Failure;
    toast.title = "Could not read release notes";
    toast.message = errorMessage(e);
  }
}

// The first error block of the newest build log, as a prompt for Claude Code, Cursor or a chat
// (the same excerpt and masking as the Mac app and the VS Code extension).
export async function copyBuildError(p: {
  name: string;
  // platform:name when the name is on two platforms.
  projectRef?: string;
  platform: string;
  repo?: string | null;
  state?: string | null;
}) {
  const toast = await showToast({ style: Toast.Style.Animated, title: `Reading the build log of ${p.name}` });
  try {
    const log = await buildLog(p.projectRef ?? p.name);
    await Clipboard.copy(
      aiPrompt({ name: p.name, platform: p.platform, repo: p.repo ?? null, state: p.state ?? null }, log),
    );
    toast.style = Toast.Style.Success;
    toast.title = firstErrorBlock(log).found ? "Build error copied" : "No error line found: last 40 lines copied";
    toast.message = "Ready to paste into Claude Code, Cursor or a chat";
  } catch (e) {
    toast.style = Toast.Style.Failure;
    toast.title = "Could not read the build log";
    toast.message = errorMessage(e);
  }
}

// Projects with a deploy, rollback or stop under way in this command: a second trigger does not start another.
const busy = new Set<string>();
async function once(p: { name: string; platform: string }, action: () => Promise<void>): Promise<void> {
  const key = `${p.platform}/${p.name}`;
  if (busy.has(key)) {
    await showToast({
      style: Toast.Style.Failure,
      title: `${p.name}: already running`,
      message: "Nothing else was started.",
    });
    return;
  }
  busy.add(key);
  try {
    await action();
  } finally {
    busy.delete(key);
  }
}

// How a followed build ended, in the toast that said it started.
async function sayEnd(
  name: string,
  step: "live" | "failed" | "canceled" | "building" | "unknown",
  toast: Toast,
  onDone?: () => void,
) {
  const titles = {
    live: `${name} is live`,
    failed: `${name}: build failed`,
    canceled: `${name}: build canceled`,
    building: `${name} is still building`,
    unknown: `${name}: result not known`,
  };
  toast.style = step === "live" ? Toast.Style.Success : Toast.Style.Failure;
  toast.title = titles[step];
  if (step === "unknown") toast.message = "Check its state in Deploy Status.";
  await toast.show();
  onDone?.();
}

// After a start that named its deploy: that one is followed, so the deploy before is never reported as this one.
async function followStarted(p: { name: string; platform: string }, id: string, toast: Toast, onDone?: () => void) {
  await sayEnd(p.name, await watchDeploy(p, id).catch(() => "unknown" as const), toast, onDone);
}

// After a start without an id: look every 15 s (at most 15 minutes, while the command stays loaded) and say how the build ended.
async function followBuild(p: { name: string; platform: string }, toast: Toast, onDone?: () => void) {
  let seen = false;
  let missing = 0;
  for (let looks = 1; looks <= 60; looks++) {
    await new Promise((resolve) => setTimeout(resolve, 15_000));
    let now;
    try {
      now = (await projectStates()).find((x) => x.platform === p.platform && x.name === p.name);
    } catch {
      continue;
    }
    // A platform that could not be read this once (a rate limit) leaves its projects out of the list:
    // only four looks in a row without it end the watch.
    missing = now ? 0 : missing + 1;
    if (!now && missing < 4) continue;
    if (now?.building) seen = true;
    const step = followStep(now, seen, looks);
    if (step === "wait") continue;
    if (step === "gone") break;
    await sayEnd(p.name, step, toast, onDone);
    return;
  }
  await sayEnd(p.name, "unknown", toast);
}

// One project, after the person confirmed. Shows a toast with what deploy-json answered.
export async function deployOne(
  p: { name: string; platform: string; headSha?: string | null; projectRef?: string },
  onDone?: () => void,
) {
  const toast = await showToast({
    style: Toast.Style.Animated,
    title: `Deploying ${p.name}`,
    message: platformLabel(p.platform),
  });
  try {
    const r = await deploy(p);
    toast.style = Toast.Style.Success;
    toast.title = `${p.name}: deploy started`;
    toast.message = [r.state, r.url ?? r.id].filter(Boolean).join(" · ");
    if (r.url) {
      toast.primaryAction = { title: "Open Deploy", onAction: () => open(r.url as string) };
    }
    toast.secondaryAction = {
      title: "Show in Deploy Center",
      onAction: () => open(deployCenterURL(p.projectRef ?? p.name)),
    };
    void (r.id ? followStarted(p, r.id, toast, onDone) : followBuild(p, toast, onDone));
  } catch (e) {
    toast.style = Toast.Style.Failure;
    toast.title = mayHaveStarted(e) ? `${p.name}: result not known` : `${p.name}: deploy did not start`;
    toast.message = mayHaveStarted(e) ? UNKNOWN_HINT : errorMessage(e);
  } finally {
    onDone?.();
  }
}

// Every "Deploy" of one project. The list on screen may be hours old, so the project is read again first: the
// question says what waits now and pins that commit. When that read fails, nothing is started.
// `note` goes before what waits; `otherwise` is said when nothing waits.
export function confirmAndDeploy(
  p: { name: string; platform: string; headSha?: string | null; projectRef?: string; building?: boolean },
  onDone?: () => void,
  words: { note?: string; otherwise?: string } = {},
) {
  return once(p, async () => {
    const toast = await showToast({ style: Toast.Style.Animated, title: `Reading ${p.name} …` });
    const read = await runJson<FreshRow[]>([p.platform, "json", "--one", p.name]).then(
      (r) => freshTarget(Array.isArray(r.data) ? r.data : [], p),
      (e) => ({ problem: errorMessage(e) }),
    );
    if ("problem" in read) {
      toast.style = Toast.Style.Failure;
      toast.title = `${p.name}: could not be read, nothing was started`;
      toast.message = read.problem;
      return;
    }
    await toast.hide();
    const fresh = { ...read.row, platform: p.platform, projectRef: p.projectRef ?? read.row.projectRef, building: p.building };
    const detail =
      fresh.changed === false
        ? (words.otherwise ?? "Nothing is waiting any more: this deploys the newest commit again.")
        : `${words.note ?? ""}${waitingSentence(fresh)}`;
    await askAndDeploy(fresh, detail, onDone);
  });
}

async function askAndDeploy(
  p: { name: string; platform: string; headSha?: string | null; projectRef?: string; building?: boolean },
  detail: string,
  onDone?: () => void,
) {
  // The commit that is pinned (where the platform takes one), so the question names what goes live.
  const sha = p.headSha && (await pinsCommit(p.platform).catch(() => false)) ? p.headSha.slice(0, 7) : null;
  // What the CLI knows about this deploy (risk, window, rule, budget, checklist), read first; it starts nothing.
  let extra: string[] = [];
  if (getPreferenceValues<{ previewBeforeDeploy?: boolean }>().previewBeforeDeploy !== false) {
    const toast = await showToast({ style: Toast.Style.Animated, title: `Checking ${p.name}` });
    extra = deployPreviewLines(await deployPreview(p.projectRef ?? p.name));
    await toast.hide();
  }
  const ok = await confirmAlert({
    title: `Deploy ${p.name}?`,
    message:
      (meansNote((await capsOf(p.platform)).means) ||
        `${platformLabel(p.platform)} builds ${sha ? `commit ${sha}` : "the newest commit"} to production.`) +
      [p.building ? "A build is already running. Starting again costs a second build." : "", detail, ...extra]
        .filter(Boolean)
        .map((l) => `\n\n${l}`)
        .join(""),
    icon: { source: "extension-icon.png" },
    primaryAction: { title: "Deploy", style: Alert.ActionStyle.Destructive },
  });
  if (ok) await deployOne(p, onDone);
}

// Production back to the deploy before the live one, after a destructive confirmation. `what` names the target
// when it is known ("aaaa111 from 16.11."), so the person sees what goes live.
export function confirmAndRollback(
  p: { name: string; platform: string; projectRef?: string },
  what: string,
  onDone?: () => void,
) {
  return once(p, () => askAndRollback(p, what, onDone));
}

async function askAndRollback(
  p: { name: string; platform: string; projectRef?: string },
  what: string,
  onDone?: () => void,
) {
  const ok = await confirmAlert({
    title: `Roll back ${p.name}?`,
    message:
      `Production on ${platformLabel(p.platform)} goes back to the deploy before the live one${what ? ` (${what})` : ""}. ` +
      "The site changes at once.",
    icon: { source: Icon.ArrowCounterClockwise },
    primaryAction: { title: "Roll Back", style: Alert.ActionStyle.Destructive },
  });
  if (!ok) return;
  const toast = await showToast({ style: Toast.Style.Animated, title: `Rolling back ${p.name}` });
  try {
    const r = await rollback(p);
    toast.style = Toast.Style.Success;
    toast.title = r.id ? `${p.name}: rolled back to ${r.id}` : `${p.name}: rolled back`;
    toast.message = r.state ?? "Check its state before you roll back again.";
    toast.primaryAction = {
      title: "Show in Deploy Center",
      onAction: () => open(deployCenterURL(p.projectRef ?? p.name)),
    };
  } catch (e) {
    toast.style = Toast.Style.Failure;
    toast.title = mayHaveStarted(e) ? `${p.name}: result not known` : `${p.name}: not rolled back`;
    toast.message = mayHaveStarted(e) ? UNKNOWN_HINT : errorMessage(e);
  } finally {
    onDone?.();
  }
}

// Stops the build that is running, after a confirmation. Production stays on the deploy it has.
export function confirmAndCancel(p: { name: string; platform: string }, onDone?: () => void) {
  return once(p, () => askAndCancel(p, onDone));
}

async function askAndCancel(p: { name: string; platform: string }, onDone?: () => void) {
  const ok = await confirmAlert({
    title: `Stop the build of ${p.name}?`,
    message: `The build that is running on ${platformLabel(p.platform)} is canceled. Production stays on the deploy it has.`,
    icon: { source: Icon.Stop },
    primaryAction: { title: "Stop Build", style: Alert.ActionStyle.Destructive },
  });
  if (!ok) return;
  const toast = await showToast({ style: Toast.Style.Animated, title: `Stopping the build of ${p.name}` });
  try {
    await cancelBuild(p);
    toast.style = Toast.Style.Success;
    toast.title = `${p.name}: build stopped`;
  } catch (e) {
    toast.style = Toast.Style.Failure;
    toast.title = `${p.name}: build not stopped`;
    toast.message = errorMessage(e);
  } finally {
    onDone?.();
  }
}

// The actions every project row shares, below the row's own primary action. projectRef is the
// name, or platform:name for a name on two platforms; the Deploy Center link takes the same reference.
export function ProjectActions(props: { name: string; projectRef?: string; onRefresh: () => void }) {
  const projectRef = props.projectRef ?? props.name;
  return (
    <>
      <ActionPanel.Section>
        <Action
          title="Open Site"
          icon={Icon.Globe}
          shortcut={Keyboard.Shortcut.Common.Open}
          onAction={() => openWithToast(props.name, projectRef, false)}
        />
        <Action
          title="Open Dashboard"
          icon={Icon.AppWindowGrid2x2}
          shortcut={Keyboard.Shortcut.Common.OpenWith}
          onAction={() => openWithToast(props.name, projectRef, true)}
        />
        <Action
          title="Copy Release Notes"
          icon={Icon.Clipboard}
          shortcut={Keyboard.Shortcut.Common.Copy}
          onAction={() => copyNotes(props.name, projectRef)}
        />
        <Action.Open
          title="Show in Deploy Center"
          icon={{ source: "extension-icon.png" }}
          target={deployCenterURL(projectRef)}
          shortcut={{ modifiers: ["cmd"], key: "d" }}
        />
      </ActionPanel.Section>
      <ActionPanel.Section>
        <Action.CopyToClipboard
          title="Copy Project Name"
          content={props.name}
          shortcut={Keyboard.Shortcut.Common.CopyName}
        />
        <Action
          title="Refresh"
          icon={Icon.ArrowClockwise}
          shortcut={Keyboard.Shortcut.Common.Refresh}
          onAction={props.onRefresh}
        />
      </ActionPanel.Section>
    </>
  );
}

const SNOOZE_FOR: { title: string; duration: string }[] = [
  { title: "6 Hours", duration: "6h" },
  { title: "1 Day", duration: "1d" },
  { title: "3 Days", duration: "3d" },
  { title: "1 Week", duration: "7d" },
];

// "Snooze…": leave a waiting project out of Waiting Deploys, the menu bar and Deploy All Changed for a while
// (`deploys snooze`). It deploys nothing and is undone from the toast (or with `deploys snooze <p> --undo`).
export function SnoozeAction(props: { name: string; projectRef: string; onDone: () => void }) {
  return (
    <ActionPanel.Submenu title="Snooze…" icon={Icon.Clock} shortcut={{ modifiers: ["cmd", "shift"], key: "z" }}>
      {SNOOZE_FOR.map((s) => (
        <Action
          key={s.duration}
          title={s.title}
          onAction={() => snoozeWithToast(props.name, props.projectRef, s.duration, props.onDone)}
        />
      ))}
    </ActionPanel.Submenu>
  );
}

// Takes a snooze or an ignore back: the project counts as waiting again. Deploys nothing.
export function UnhideAction(props: { name: string; hidden: Hidden; onDone: () => void }) {
  const { key, until } = props.hidden;
  return (
    <Action
      title={until === undefined ? "Stop Ignoring" : "Unsnooze"}
      icon={Icon.Eye}
      onAction={async () => {
        try {
          await (until === undefined ? unignore(key) : unsnooze(key));
          await showToast({ style: Toast.Style.Success, title: `${props.name} counts as waiting again` });
        } catch (e) {
          await showToast({ style: Toast.Style.Failure, title: `${props.name} is still left out`, message: errorMessage(e) });
        } finally {
          props.onDone();
        }
      }}
    />
  );
}

async function snoozeWithToast(name: string, projectRef: string, duration: string, onDone: () => void) {
  const toast = await showToast({ style: Toast.Style.Animated, title: `Snoozing ${name}` });
  try {
    const said = await snooze(projectRef, duration);
    toast.style = Toast.Style.Success;
    toast.title = `${name} snoozed`;
    toast.message = snoozeUntil(said);
    toast.primaryAction = {
      title: "Undo",
      onAction: async (t) => {
        try {
          await unsnooze(projectRef);
          t.style = Toast.Style.Success;
          t.title = `${name} counts as waiting again`;
          t.message = undefined;
          t.primaryAction = undefined;
        } catch (e) {
          t.style = Toast.Style.Failure;
          t.title = `${name} is still snoozed`;
          t.message = errorMessage(e);
        } finally {
          onDone();
        }
      },
    };
  } catch (e) {
    toast.style = Toast.Style.Failure;
    toast.title = `${name} not snoozed`;
    toast.message = errorMessage(e);
  } finally {
    onDone();
  }
}
