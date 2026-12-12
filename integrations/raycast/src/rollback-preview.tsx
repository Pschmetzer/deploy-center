import { Action, ActionPanel, Icon, List, useNavigation } from "@raycast/api";
import { useCachedPromise, usePromise } from "@raycast/utils";
import { plural, providerCaps, status } from "./lib/deploys";
import { Preview } from "./lib/rollback-view";
import { ErrorView, WarningItem, platformIcon, platformTag } from "./lib/ui";

// Pick a project, see what a rollback would do: the deploy that is live and the one production would go back to.
// The CLI's own answer where the platform names it (`deploys rollback <p> --dry-run --json`), otherwise a guess
// from `deploys history`. Reading changes nothing; "Roll Back Production…" asks before it rolls anything back.
export default function RollbackPreview() {
  const { data, error, isLoading, revalidate } = useCachedPromise(() => status({ github: false }), [], {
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
