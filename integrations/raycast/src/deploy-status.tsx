import { Action, ActionPanel, Color, Icon, List } from "@raycast/api";
import { useCachedPromise, usePromise } from "@raycast/utils";
import { LogView } from "./lib/log-view";
import { Preview } from "./lib/rollback-view";
import { StatusProject, isFailedState, overview, platformLabel, providerCaps } from "./lib/deploys";
import { plural } from "./lib/text";
import { ErrorView, ProjectActions, WarningItem, confirmAndCancel, copyBuildError, platformTag } from "./lib/ui";

function StatusItem(props: {
  p: StatusProject;
  waiting: boolean;
  canCancel: boolean;
  canRollback?: boolean;
  onRefresh: () => void;
}) {
  const { p } = props;
  const building = p.building;
  return (
    <List.Item
      icon={
        building
          ? { source: Icon.CircleProgress50, tintColor: Color.Blue }
          : { source: Icon.XMarkCircle, tintColor: Color.Red }
      }
      title={p.name}
      subtitle={building ? "Building" : "Newest deploy failed"}
      keywords={[p.platform]}
      accessories={[
        ...(p.state ? [{ tag: { value: p.state, color: building ? Color.Blue : Color.Red }, tooltip: "State" }] : []),
        ...(props.waiting ? [{ icon: Icon.Dot, text: "changes waiting" }] : []),
        platformTag(p.platform),
      ]}
      actions={
        <ActionPanel title={`${p.name} (${platformLabel(p.platform)})`}>
          {building && props.canCancel ? (
            <ActionPanel.Section>
              <Action
                title="Stop Build…"
                icon={{ source: Icon.Stop, tintColor: Color.Red }}
                style={Action.Style.Destructive}
                shortcut={{ modifiers: ["ctrl"], key: "x" }}
                onAction={() => confirmAndCancel(p, props.onRefresh)}
              />
            </ActionPanel.Section>
          ) : null}
          {building ? null : (
            <ActionPanel.Section>
              <Action
                title="Copy Build Error"
                icon={Icon.Bug}
                shortcut={{ modifiers: ["cmd", "shift"], key: "e" }}
                onAction={() => copyBuildError(p)}
              />
              <Action.Push title="Show Log" icon={Icon.Terminal} target={<LogView p={p} />} />
              {props.canRollback ? (
                <Action.Push
                  title="Rollback Preview"
                  icon={Icon.ArrowCounterClockwise}
                  target={<Preview name={p.name} platform={p.platform} projectRef={p.projectRef} />}
                />
              ) : null}
            </ActionPanel.Section>
          )}
          <ProjectActions name={p.name} projectRef={p.projectRef} onRefresh={props.onRefresh} />
        </ActionPanel>
      }
    />
  );
}

export default function DeployStatus() {
  // The last list shows at once and is read again in the background (a read can take a minute).
  // Building and failed from `status --json --no-github`; "changes waiting" from `changed --json`, which leaves ignored
  // and snoozed projects out (overview reads both).
  const { data, error, isLoading, revalidate } = useCachedPromise(overview, [], {
    keepPreviousData: true,
    onError: () => undefined,
  });
  // Which platforms can stop a build from here (`deploys providers --json`, a local read).
  const { data: caps } = usePromise(providerCaps, []);
  const all = data?.data.all ?? [];
  const waiting = new Set((data?.data.waiting ?? []).map((w) => `${w.platform}/${w.name}`));
  const building = all.filter((p) => p.building);
  const failed = all.filter((p) => !p.building && isFailedState(p.state));

  return (
    <List isLoading={isLoading} searchBarPlaceholder="Filter building and failed projects">
      {error ? (
        <ErrorView error={error} onRetry={revalidate} />
      ) : (
        <>
          <List.EmptyView
            icon={{ source: Icon.CheckCircle }}
            title={isLoading ? "Reading your projects …" : "Nothing building, nothing failed"}
            description={
              isLoading ? "Asking your hosts and GitHub." : `${plural(all.length, "project")}, all quiet. Refresh with ⌘R.`
            }
            actions={
              <ActionPanel>
                <Action title="Refresh" icon={Icon.ArrowClockwise} onAction={revalidate} />
              </ActionPanel>
            }
          />
          <WarningItem warning={data?.warning} onRetry={revalidate} />
          <List.Section title="Building" subtitle={building.length ? String(building.length) : undefined}>
            {building.map((p) => (
              <StatusItem
                key={`${p.platform}/${p.name}`}
                p={p}
                waiting={waiting.has(`${p.platform}/${p.name}`)}
                canCancel={caps?.get(p.platform)?.cancel === true}
                onRefresh={revalidate}
              />
            ))}
          </List.Section>
          <List.Section title="Failed" subtitle={failed.length ? String(failed.length) : undefined}>
            {failed.map((p) => (
              <StatusItem
                key={`${p.platform}/${p.name}`}
                p={p}
                waiting={waiting.has(`${p.platform}/${p.name}`)}
                canCancel={false}
                canRollback={caps?.get(p.platform)?.rollback === true}
                onRefresh={revalidate}
              />
            ))}
          </List.Section>
        </>
      )}
    </List>
  );
}
