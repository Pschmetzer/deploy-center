import { Action, ActionPanel, Color, Icon, Image, List } from "@raycast/api";
import { useCachedPromise, usePromise } from "@raycast/utils";
import { ChangedProject, StatusProject, isFailed, overview, plural, providerCaps, hiddenProjects } from "./lib/deploys";
import { ChangesView } from "./lib/changes-view";
import { WhyView } from "./lib/why-view";
import { LogView } from "./lib/log-view";
import { Preview } from "./lib/rollback-view";
import { Hidden, commitsText, hiddenBy, hiddenText, prsText, waitingSentence } from "./lib/text";
import {
  ErrorView,
  ProjectActions,
  SnoozeAction,
  UnhideAction,
  WarningItem,
  confirmAndCancel,
  confirmAndDeploy,
  copyBuildError,
  platformIcon,
  platformTag,
} from "./lib/ui";

type Row = StatusProject & { waiting: ChangedProject | null; waitingKnown: boolean; hidden?: Hidden };

function stateOf(r: Row): { text: string; icon: Image.ImageLike; rank: number } {
  if (r.building) return { text: "Building", icon: { source: Icon.CircleProgress50, tintColor: Color.Blue }, rank: 1 };
  if (isFailed(r))
    return { text: "Newest deploy failed", icon: { source: Icon.XMarkCircle, tintColor: Color.Red }, rank: 0 };
  if (r.waiting)
    return { text: waitingSentence(r.waiting), icon: { source: Icon.Clock, tintColor: Color.Yellow }, rank: 2 };
  // `changed` leaves these out: new commits may well be there.
  if (r.hidden)
    return { text: hiddenText(r.hidden), icon: { source: Icon.EyeDisabled, tintColor: Color.SecondaryText }, rank: 3 };
  // Missing from a list that was not read in full: that says nothing about the project.
  if (!r.waitingKnown)
    return { text: "Waiting state unknown", icon: { source: Icon.QuestionMarkCircle, tintColor: Color.SecondaryText }, rank: 3 };
  return { text: "Up to date", icon: { source: Icon.CheckCircle, tintColor: Color.Green }, rank: 3 };
}

function deployAction(r: Row, w: ChangedProject | null, onDone: () => void) {
  return (
    <Action
      title={w || r.hidden ? "Deploy…" : "Deploy Again…"}
      icon={Icon.Upload}
      shortcut={{ modifiers: ["cmd", "shift"], key: "d" }}
      onAction={() =>
        confirmAndDeploy(
          w ?? r,
          w
            ? waitingSentence(w)
            : r.hidden
              ? "Snoozed and ignored projects are not checked for new commits; this deploys the newest one."
              : "Nothing is known to be waiting; this deploys the newest commit again.",
          onDone,
        )
      }
    />
  );
}

// Every project on every platform that is on, with its state and every action in one place: deploy (asks first),
// stop a running build (asks first), the build log, a rollback preview (its rollback asks first), site, dashboard,
// release notes. What waits comes from `deploys changed --json` (ignored and snoozed projects left out), the rest
// from `deploys status --json --no-github`.
export default function Projects() {
  const { data, error, isLoading, revalidate } = useCachedPromise(overview, [], {
    keepPreviousData: true,
    onError: () => undefined,
  });
  const { data: caps } = usePromise(providerCaps, []);
  const { data: hidden, revalidate: rereadHidden } = usePromise(hiddenProjects, []);
  const refresh = () => {
    revalidate();
    rereadHidden();
  };
  const waiting = new Map((data?.data.waiting ?? []).map((w) => [`${w.platform}/${w.name}`, w]));
  const rows: Row[] = (data?.data.all ?? [])
    .map((p) => ({
      ...p,
      waiting: waiting.get(`${p.platform}/${p.name}`) ?? null,
      waitingKnown: data?.data.waitingKnown !== false,
      hidden: hiddenBy(p, hidden ?? []),
    }))
    .sort((a, b) => stateOf(a).rank - stateOf(b).rank || a.name.localeCompare(b.name));

  return (
    <List isLoading={isLoading} searchBarPlaceholder="Search every project by name or platform">
      {error ? (
        <ErrorView error={error} onRetry={revalidate} />
      ) : (
        <>
          <List.EmptyView
            icon={{ source: Icon.Tray }}
            title={isLoading ? "Reading your projects …" : "No projects"}
            description={isLoading ? "Asking your hosts and GitHub." : "No project is set up in Deploy Center."}
          />
          <WarningItem warning={data?.warning} onRetry={revalidate} />
          <List.Section title="Projects" subtitle={rows.length ? plural(rows.length, "project") : undefined}>
            {rows.map((r) => {
              const st = stateOf(r);
              const c = caps?.get(r.platform);
              const failed = !r.building && isFailed(r);
              const prs = r.waiting ? prsText(r.waiting) : undefined;
              return (
                <List.Item
                  key={`${r.platform}/${r.name}`}
                  icon={platformIcon(r.platform)}
                  title={r.name}
                  subtitle={r.repo ?? undefined}
                  keywords={[r.platform, r.repo ?? "", st.text]}
                  accessories={[
                    ...(r.waiting ? [{ text: commitsText(r.waiting), tooltip: "Commits not live yet" }] : []),
                    ...(prs ? [{ text: prs, tooltip: "Pull requests among them" }] : []),
                    { icon: st.icon, tooltip: `${st.text}${r.state ? ` (${r.state})` : ""}` },
                    platformTag(r.platform),
                  ]}
                  actions={
                    <ActionPanel title={r.name}>
                      <ActionPanel.Section>
                        {r.hidden ? <UnhideAction name={r.name} hidden={r.hidden} onDone={refresh} /> : null}
                        {r.hidden && !r.waiting ? deployAction(r, null, refresh) : null}
                        {failed ? (
                          <Action
                            title="Copy Build Error"
                            icon={Icon.Bug}
                            shortcut={{ modifiers: ["cmd", "shift"], key: "e" }}
                            onAction={() => copyBuildError(r)}
                          />
                        ) : null}
                        {r.building && c?.cancel ? (
                          <Action
                            title="Stop Build…"
                            icon={{ source: Icon.Stop, tintColor: Color.Red }}
                            style={Action.Style.Destructive}
                            shortcut={{ modifiers: ["ctrl"], key: "x" }}
                            onAction={() => confirmAndCancel(r, revalidate)}
                          />
                        ) : null}
                        {r.waiting ? deployAction(r, r.waiting, revalidate) : null}
                        {r.waiting ? (
                          <Action.Push
                            title="Show Waiting Changes"
                            icon={Icon.List}
                            shortcut={{ modifiers: ["cmd", "shift"], key: "w" }}
                            target={<ChangesView name={r.name} projectRef={r.projectRef} />}
                          />
                        ) : null}
                        {r.waiting ? (
                          <SnoozeAction name={r.name} projectRef={r.projectRef} onDone={refresh} />
                        ) : null}
                        {r.waiting || failed ? (
                          <Action.Push
                            title="Why Is It Not Live?"
                            icon={Icon.QuestionMarkCircle}
                            shortcut={{ modifiers: ["cmd", "shift"], key: "y" }}
                            target={<WhyView name={r.name} projectRef={r.projectRef} />}
                          />
                        ) : null}
                        <Action.Push
                          title="Show Log"
                          icon={Icon.Terminal}
                          shortcut={{ modifiers: ["cmd"], key: "l" }}
                          target={<LogView p={r} />}
                        />
                        {c?.rollback ? (
                          <Action.Push
                            title="Preview Rollback"
                            icon={Icon.ArrowCounterClockwise}
                            shortcut={{ modifiers: ["cmd", "shift"], key: "b" }}
                            target={<Preview name={r.name} platform={r.platform} projectRef={r.projectRef} />}
                          />
                        ) : null}
                      </ActionPanel.Section>
                      <ProjectActions name={r.name} projectRef={r.projectRef} onRefresh={refresh} />
                      {/* Nothing waits: a deploy only builds the same commit again (a paid build), so it comes last. */}
                      {r.waiting || r.hidden ? null : (
                        <ActionPanel.Section>{deployAction(r, null, revalidate)}</ActionPanel.Section>
                      )}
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
