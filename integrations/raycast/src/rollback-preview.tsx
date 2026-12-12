import { Action, ActionPanel, Color, Icon, Keyboard, List, open, useNavigation } from "@raycast/api";
import { useCachedPromise, usePromise } from "@raycast/utils";
import { capsOf, deployCenterURL, history, plural, providerCaps, rollbackDry, status } from "./lib/deploys";
import { historyLine, rollbackDryLine, rollbackPreview } from "./lib/text";
import { ErrorView, WarningItem, confirmAndRollback, errorMessage, platformIcon, platformTag } from "./lib/ui";

// Pick a project, see what a rollback would do: the deploy that is live and the one production would go back to.
// The CLI's own answer where the platform names it (`deploys rollback <p> --dry-run --json`), otherwise a guess
// from `deploys history`. Reading changes nothing; "Roll Back Production…" asks before it rolls anything back.
export default function RollbackPreview() {
  const { data, error, isLoading, revalidate } = useCachedPromise(status, [], {
    keepPreviousData: true,
    onError: () => undefined,
  });
  const { data: caps } = usePromise(providerCaps, []);
  const all = data?.data ?? [];
  // Only platforms that can roll back from here; before the caps are read, every project shows.
  const list = caps ? all.filter((p) => caps.get(p.platform)?.rollback === true) : all;
  const hidden = all.length - list.length;
  const { push } = useNavigation();

  return (
    <List isLoading={isLoading} searchBarPlaceholder="Pick a project to preview its rollback">
      {error ? (
        <ErrorView error={error} onRetry={revalidate} />
      ) : (
        <>
          <List.EmptyView
            icon={{ source: Icon.Tray }}
            title={isLoading ? "Reading your projects …" : "No project can be rolled back from here"}
            description={
              isLoading
                ? "Asking your hosts."
                : hidden
                  ? `${plural(hidden, "project")} on platforms without a rollback in deploys.`
                  : "No project is set up in Deploy Center."
            }
          />
          <WarningItem warning={data?.warning} onRetry={revalidate} />
          <List.Section
            title="Projects"
            subtitle={
              list.length ? plural(list.length, "project") + (hidden ? ` (${hidden} cannot roll back)` : "") : undefined
            }
          >
            {list.map((p) => (
              <List.Item
                key={`${p.platform}/${p.name}`}
                icon={platformIcon(p.platform)}
                title={p.name}
                keywords={[p.platform]}
                accessories={[platformTag(p.platform)]}
                actions={
                  <ActionPanel title={p.name}>
                    <Action
                      title="Preview Rollback"
                      icon={Icon.ArrowLeft}
                      onAction={() => push(<Preview name={p.name} platform={p.platform} projectRef={p.projectRef} />)}
                    />
                    <Action title="Refresh" icon={Icon.ArrowClockwise} onAction={revalidate} />
                  </ActionPanel>
                }
              />
            ))}
          </List.Section>
        </>
      )}
    </List>
  );
}

function Preview(props: { name: string; platform: string; projectRef: string }) {
  const hist = useCachedPromise(history, [props.projectRef], { onError: () => undefined });
  // The platform's own answer; null with an older CLI. Its error (no earlier deploy) is shown, not hidden.
  const dry = usePromise(rollbackDry, [props.projectRef], { onError: () => undefined });
  const { data: caps } = usePromise(capsOf, [props.platform]);
  const recent = hist.data?.data ?? [];
  const { current, target } = rollbackPreview(recent);
  const named = dry.data?.known ? dry.data : null;
  const targetText = named ? rollbackDryLine(named) : target ? historyLine(target) : "";
  const refresh = () => {
    hist.revalidate();
    dry.revalidate();
  };

  const actions = (
    <ActionPanel>
      {caps?.rollback ? (
        <Action
          title="Roll Back Production…"
          icon={{ source: Icon.ArrowCounterClockwise, tintColor: Color.Red }}
          style={Action.Style.Destructive}
          shortcut={{ modifiers: ["cmd", "shift"], key: "r" }}
          onAction={() =>
            confirmAndRollback(
              { name: props.name, platform: props.platform, projectRef: props.projectRef },
              targetText,
              refresh,
            )
          }
        />
      ) : null}
      <Action
        title="Show in Deploy Center"
        icon={Icon.AppWindow}
        onAction={() => open(deployCenterURL(props.projectRef))}
      />
      <Action
        title="Refresh"
        icon={Icon.ArrowClockwise}
        shortcut={Keyboard.Shortcut.Common.Refresh}
        onAction={refresh}
      />
    </ActionPanel>
  );

  return (
    <List isLoading={hist.isLoading || dry.isLoading} navigationTitle={`Rollback preview: ${props.name}`}>
      {hist.error && !named ? (
        <ErrorView error={hist.error} onRetry={refresh} />
      ) : (
        <>
          <List.EmptyView icon={{ source: Icon.Tray }} title="No deploys to show" actions={actions} />
          {dry.error ? (
            <List.Section title="The platform says">
              <List.Item
                icon={{ source: Icon.XMarkCircle, tintColor: Color.Red }}
                title={errorMessage(dry.error).split("\n")[0]}
                accessories={[{ tooltip: errorMessage(dry.error), icon: Icon.Info }]}
                actions={actions}
              />
            </List.Section>
          ) : null}
          {current && (
            <List.Section title="Live now">
              <List.Item
                icon={Icon.Dot}
                title={named?.liveId ? `${historyLine(current)} · ${named.liveId}` : historyLine(current)}
                actions={actions}
              />
            </List.Section>
          )}
          <List.Section
            title="A rollback would go back to"
            subtitle={
              named
                ? "named by the platform; nothing is rolled back here"
                : "a guess from the history; nothing is rolled back here"
            }
          >
            {targetText ? (
              <List.Item
                icon={Icon.ArrowLeft}
                title={targetText}
                accessories={named?.wasLive === false ? [{ tag: { value: "never live", color: Color.Orange } }] : []}
                actions={actions}
              />
            ) : (
              <List.Item
                icon={Icon.XMarkCircle}
                title="No earlier production deploy that went live in the newest ten"
                actions={actions}
              />
            )}
          </List.Section>
          <List.Section title="Newest deploys">
            {recent.map((d, i) => (
              <List.Item
                key={`${i}-${d.commit ?? d.when ?? ""}`}
                title={historyLine(d)}
                accessories={d.target && d.target !== "production" ? [{ tag: d.target }] : []}
                actions={actions}
              />
            ))}
          </List.Section>
        </>
      )}
    </List>
  );
}
