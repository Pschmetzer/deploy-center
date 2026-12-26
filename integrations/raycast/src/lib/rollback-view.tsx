import { Action, ActionPanel, Color, Icon, Keyboard, List, open } from "@raycast/api";
import { useCachedPromise, usePromise } from "@raycast/utils";
import { capsOf, deployCenterURL, history, rollbackDry } from "./deploys";
import { historyLine, rollbackDryLine, rollbackPreview, rollbackTargetArg } from "./text";
import { ErrorView, confirmAndRollback, errorMessage } from "./ui";

// What a rollback of one project would do: the CLI's own answer where the platform names it
// (`deploys rollback <p> --dry-run --json`), otherwise a guess from `deploys history`. Reading changes nothing;
// "Roll Back Production…" asks before it rolls anything back.
export function Preview(props: { name: string; platform: string; projectRef: string }) {
  const hist = useCachedPromise(history, [props.projectRef], { onError: () => undefined });
  // The platform's own answer; null with an older CLI. Its error (no earlier deploy) is shown, not hidden.
  const dry = usePromise(rollbackDry, [props.projectRef], { onError: () => undefined });
  const { data: caps } = usePromise(capsOf, [props.platform]);
  const recent = hist.data?.data ?? [];
  const { current, target } = rollbackPreview(recent);
  // Named only when the rollback can be told to go exactly there.
  const arg = dry.data ? rollbackTargetArg(props.platform, dry.data) : null;
  const named = arg ? dry.data : null;
  const targetText = named ? rollbackDryLine(named) : target ? historyLine(target) : "";
  const refresh = () => {
    hist.revalidate();
    dry.revalidate();
  };

  // Until both answers are in there is no target to name: nothing to roll back to is offered before that.
  const reading = hist.isLoading || dry.isLoading;
  const actions = (
    <ActionPanel>
      {caps?.rollback && !reading ? (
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
              arg,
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
    <List isLoading={reading} navigationTitle={`Rollback preview: ${props.name}`}>
      {reading ? (
        <List.EmptyView icon={{ source: Icon.Tray }} title="Reading …" actions={actions} />
      ) : hist.error && !named ? (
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
