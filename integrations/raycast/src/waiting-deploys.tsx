import { Action, ActionPanel, Icon, LaunchProps, List } from "@raycast/api";
import { useCachedPromise } from "@raycast/utils";
import { changed, hiddenProjects, planCost, plural } from "./lib/deploys";
import { commitsSum, costText } from "./lib/text";
import { changedItemProps, sortByAge, waitingSentence } from "./lib/changed";
import { ChangesView } from "./lib/changes-view";
import { WhyView } from "./lib/why-view";
import { ErrorView, ProjectActions, SnoozeAction, WarningItem, confirmAndDeploy } from "./lib/ui";

export default function WaitingDeploys(props: LaunchProps<{ launchContext?: { select?: string } }>) {
  // The last list shows at once and is read again in the background (a read can take a minute).
  const { data, error, isLoading, revalidate } = useCachedPromise(changed, [], {
    keepPreviousData: true,
    // Errors are shown in the list itself, not as an extra toast.
    onError: () => undefined,
  });
  // The estimate is read apart from the list, so a slow or failing plan never holds the list back.
  const { data: plan } = useCachedPromise(planCost, [], { keepPreviousData: true, onError: () => undefined });
  const { data: hidden } = useCachedPromise(hiddenProjects, [], { keepPreviousData: true });
  const left = new Set((hidden ?? []).map((h) => h.key)).size;
  const cost = costText(plan);
  const list = sortByAge(data?.data ?? []);
  const commits = list.reduce((n, p) => n + (p.pendingCommits ?? 0), 0);
  // A project whose count is not known makes the sum a floor: "12+ commits", not a number that looks exact.
  const commitsPartial = list.some((p) => p.pendingCommits == null || p.pendingPartial);

  return (
    <List
      isLoading={isLoading}
      searchBarPlaceholder="Filter projects with waiting commits"
      // Opened from the menu bar: the clicked project is selected, so Deploy and its changes are one key away.
      selectedItemId={list.length ? props.launchContext?.select : undefined}
    >
      {error ? (
        <ErrorView error={error} onRetry={revalidate} />
      ) : (
        <>
          <List.EmptyView
            icon={{ source: Icon.CheckCircle }}
            title={isLoading ? "Reading your projects …" : "Nothing waiting"}
            description={
              isLoading
                ? "Asking your hosts and GitHub."
                : left
                  ? `${plural(left, "project")} snoozed or ignored and not checked: see Search Projects.`
                  : "Every project is on its newest commit."
            }
            actions={
              <ActionPanel>
                <Action title="Refresh" icon={Icon.ArrowClockwise} onAction={revalidate} />
              </ActionPanel>
            }
          />
          <WarningItem warning={data?.warning} onRetry={revalidate} />
          <List.Section
            title="Waiting"
            subtitle={
              list.length
                ? `${plural(list.length, "project")}, ${commitsSum(commits, commitsPartial)}${cost ? `, next deploy ${cost}` : ""}`
                : undefined
            }
          >
            {list.map((p) => (
              <List.Item
                key={`${p.platform}/${p.name}`}
                id={`${p.platform}/${p.name}`}
                {...changedItemProps(p)}
                actions={
                  <ActionPanel title={p.name}>
                    <Action
                      title="Deploy"
                      icon={Icon.Upload}
                      onAction={() => confirmAndDeploy(p, waitingSentence(p), revalidate)}
                    />
                    <Action.Push
                      title="Show Waiting Changes"
                      icon={Icon.List}
                      shortcut={{ modifiers: ["cmd", "shift"], key: "w" }}
                      target={<ChangesView name={p.name} projectRef={p.projectRef} />}
                    />
                    <SnoozeAction name={p.name} projectRef={p.projectRef} onDone={revalidate} />
                    <Action.Push
                      title="Why Is It Not Live?"
                      icon={Icon.QuestionMarkCircle}
                      shortcut={{ modifiers: ["cmd", "shift"], key: "y" }}
                      target={<WhyView name={p.name} projectRef={p.projectRef} />}
                    />
                    <ProjectActions name={p.name} projectRef={p.projectRef} onRefresh={revalidate} />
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
