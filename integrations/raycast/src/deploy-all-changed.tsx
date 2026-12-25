import { Action, ActionPanel, Alert, Color, Icon, List, Toast, confirmAlert, showToast } from "@raycast/api";
import { useCachedPromise } from "@raycast/utils";
import { useState } from "react";
import {
  ChangedProject,
  UNKNOWN_HINT,
  changed,
  deployChanged,
  mayHaveStarted,
  planCost,
  platformLabel,
  providerCaps,
  plural,
} from "./lib/deploys";
import { costText, meansNote, planDrift } from "./lib/text";
import { changedItemProps, commitsText, sortByAge } from "./lib/changed";
import { ErrorView, ProjectActions, WarningItem, errorMessage } from "./lib/ui";

type Outcome = { ok: true; detail: string } | { ok: false; detail: string };

// One `deploys deploy-changed --yes --json`, only when it would start exactly the confirmed list.
// The CLI starts them with its own rules (freeze, deploy window, start lock, journal).
async function deployAll(list: ChangedProject[], onEach: (key: string, o: Outcome) => void) {
  const toast = await showToast({ style: Toast.Style.Animated, title: `Deploying ${plural(list.length, "project")}` });
  try {
    const { data, warning } = await deployChanged(list);
    let ok = 0;
    const failed: string[] = [];
    for (const r of data) {
      const started = r.action === "started";
      if (started) ok++;
      else failed.push(`${r.platform}/${r.name}`);
      onEach(`${r.platform}/${r.name}`, {
        ok: started,
        detail: started ? (r.url ?? r.id ?? "started") : (r.reason ?? warning ?? r.action),
      });
    }
    toast.style = failed.length ? Toast.Style.Failure : Toast.Style.Success;
    toast.title = failed.length ? `${ok} started, ${failed.length} did not start` : `${plural(ok, "deploy")} started`;
    // The CLI plans again right before it starts: say where the run differs from the list that was confirmed.
    const { extra, missing } = planDrift(list, data);
    toast.message =
      [
        failed.length ? `Not started: ${failed.join(", ")}` : "",
        extra.length ? `Also started, not on the list: ${extra.join(", ")}` : "",
        missing.length ? `On the list, not in the run: ${missing.join(", ")}` : "",
      ]
        .filter(Boolean)
        .join(". ") || "Follow them in Deploy Status.";
    if (extra.length || missing.length) toast.style = Toast.Style.Failure;
  } catch (e) {
    toast.style = Toast.Style.Failure;
    toast.title = mayHaveStarted(e) ? "Result not known" : "Nothing was started";
    toast.message = mayHaveStarted(e) ? UNKNOWN_HINT : errorMessage(e);
  }
}

export default function DeployAllChanged() {
  const { data, error, isLoading, revalidate } = useCachedPromise(changed, [], { onError: () => undefined });
  const [outcomes, setOutcomes] = useState<Record<string, Outcome>>({});
  const [running, setRunning] = useState(false);
  // While the fresh list and the cost are read before the question: a second start would ask twice.
  const [reading, setReading] = useState(false);
  // After a run the list is read again, and "Deploy All" stays off for this command: what was
  // just started may still look waiting while it builds. Open the command again to deploy more.
  const [ran, setRan] = useState(false);
  const list = sortByAge(data?.data ?? []);
  const commits = list.reduce((n, p) => n + (p.pendingCommits ?? 0), 0);

  async function start() {
    // Read the list again: the window may have been open for a while, and some projects may be
    // live or ignored by now. The alert shows, and the loop deploys, the fresh list only.
    let fresh: ChangedProject[];
    setReading(true);
    const toast = await showToast({ style: Toast.Style.Animated, title: "Reading what is waiting …" });
    try {
      fresh = sortByAge((await changed()).data ?? []);
    } catch (e) {
      setReading(false);
      await showToast({
        style: Toast.Style.Failure,
        title: "Could not read what is waiting",
        message: errorMessage(e),
      });
      return;
    }
    if (!fresh.length) {
      setReading(false);
      await showToast({ style: Toast.Style.Success, title: "Nothing is waiting any more" });
      revalidate();
      return;
    }
    const key = (p: ChangedProject) => `${p.platform}/${p.name}`;
    const gone = list.filter((p) => !fresh.some((f) => key(f) === key(p))).map((p) => p.name);
    const platforms = await providerCaps();
    const lines = fresh
      .map((p) => {
        const means = meansNote(platforms.get(p.platform)?.means);
        return `• ${p.name} (${platformLabel(p.platform)}, ${commitsText(p)})${means ? `: ${means}` : ""}`;
      })
      .join("\n");
    const note = gone.length ? `\n\nNo longer waiting, left out: ${gone.join(", ")}` : "";
    // An estimate for the confirmed run, when the CLI can work it out; never a reason to hold back.
    const cost = costText(await planCost());
    await toast.hide();
    setReading(false);
    const costLine = cost ? `\n\nEstimated cost of the next deploy: ${cost}` : "";
    const ok = await confirmAlert({
      title: `Deploy ${plural(fresh.length, "project")}?`,
      message: `Each one builds its newest commit to production:\n\n${lines}${note}${costLine}`,
      icon: { source: "extension-icon.png" },
      primaryAction: { title: `Deploy ${fresh.length}`, style: Alert.ActionStyle.Destructive },
    });
    if (!ok) return;
    setRunning(true);
    setOutcomes({});
    try {
      await deployAll(fresh, (key, o) => setOutcomes((prev) => ({ ...prev, [key]: o })));
    } finally {
      setRunning(false);
      setRan(true);
      revalidate();
    }
  }

  const deployAllAction = list.length > 0 && !running && !reading && !ran && (
    <Action
      title={`Deploy All ${list.length}`}
      icon={Icon.Upload}
      style={Action.Style.Destructive}
      shortcut={{ modifiers: ["cmd", "shift"], key: "enter" }}
      onAction={start}
    />
  );

  return (
    <List isLoading={isLoading || running} searchBarPlaceholder="Projects that would be deployed">
      {error ? (
        <ErrorView error={error} onRetry={revalidate} />
      ) : (
        <>
          <List.EmptyView
            icon={{ source: Icon.CheckCircle }}
            title={isLoading ? "Reading your projects …" : "Nothing waiting"}
            description={isLoading ? "Asking your hosts and GitHub." : "Nothing to deploy: every project is live."}
            actions={
              <ActionPanel>
                <Action title="Refresh" icon={Icon.ArrowClockwise} onAction={revalidate} />
              </ActionPanel>
            }
          />
          <WarningItem warning={data?.warning} onRetry={revalidate} />
          <List.Section
            title={list.length ? "Would Deploy" : undefined}
            subtitle={
              list.length
                ? `${plural(list.length, "project")}, ${plural(commits, "commit")} · ${
                    ran ? "run done: open the command again to deploy more" : "⌘⇧↵ to deploy all"
                  }`
                : undefined
            }
          >
            {list.map((p) => {
              const key = `${p.platform}/${p.name}`;
              const o = outcomes[key];
              const props = changedItemProps(p);
              return (
                <List.Item
                  key={key}
                  {...props}
                  // Why a project did not start, where it can be read (not only in the tag's tooltip).
                  subtitle={o && !o.ok ? `Not started: ${o.detail}` : props.subtitle}
                  accessories={
                    o
                      ? [
                          {
                            tag: { value: o.ok ? "started" : "not started", color: o.ok ? Color.Green : Color.Red },
                            tooltip: o.detail,
                          },
                          ...props.accessories,
                        ]
                      : props.accessories
                  }
                  actions={
                    <ActionPanel title={p.name}>
                      {/* Enter on a row is not "deploy everything": that is ⌘⇧↵. */}
                      <ProjectActions name={p.name} projectRef={p.projectRef} onRefresh={revalidate} />
                      {o && <Action.CopyToClipboard title="Copy Result" content={o.detail} />}
                      {deployAllAction}
                    </ActionPanel>
                  }
                />
              );
            })}
          </List.Section>
        </>
      )}
    </List>
  );
}
