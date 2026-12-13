import { Action, ActionPanel, Color, Icon, LaunchProps, List } from "@raycast/api";
import { useCachedPromise } from "@raycast/utils";
import { isLive } from "./lib/deploys";
import { LiveRow, isLiveRef, isLiveSummary } from "./lib/text";
import { ErrorView, platformTag } from "./lib/ui";

function rowIcon(r: LiveRow) {
  if (r.state === "live") return { source: Icon.CheckCircle, tintColor: Color.Green };
  if (r.state === "waiting") return { source: Icon.Clock, tintColor: Color.Orange };
  return { source: Icon.QuestionMarkCircle, tintColor: Color.SecondaryText };
}

const STATE_TEXT: Record<LiveRow["state"], string> = { live: "Live", waiting: "Not live yet", unknown: "Unknown" };

// "Is It Live?": a commit or pull request, per project: live since when, or not yet (`deploys is-live --json`).
// Only reads. A project that waits shows the command that would take it live, to copy; nothing runs from here.
export default function IsLive(props: LaunchProps<{ arguments: { ref: string } }>) {
  const asked = props.arguments.ref.trim();
  const ref = isLiveRef(asked);
  const { data, error, isLoading, revalidate } = useCachedPromise((r: string) => isLive(r), [ref ?? ""], {
    execute: ref !== null,
    keepPreviousData: false,
    onError: () => undefined,
  });
  if (!ref) {
    return (
      <List>
        <List.EmptyView
          icon={{ source: Icon.Warning, tintColor: Color.Orange }}
          title={`Not a commit or pull request: ${asked.slice(0, 40)}`}
          description="Give a commit (7 to 40 hex characters) or a pull request like #42."
        />
      </List>
    );
  }
  const summary = data ? isLiveSummary(data, ref) : "";
  return (
    <List isLoading={isLoading} navigationTitle={summary || `Is ${ref} live?`} searchBarPlaceholder="Filter projects">
      {error ? (
        <ErrorView error={error} onRetry={revalidate} />
      ) : (
        <>
          <List.EmptyView
            icon={{ source: Icon.MagnifyingGlass }}
            title={isLoading ? `Asking GitHub about ${ref} …` : summary || "Nothing to show"}
          />
          {data?.projects.map((r) => (
            <List.Item
              key={`${r.platform}/${r.project}`}
              icon={rowIcon(r)}
              title={r.project}
              subtitle={STATE_TEXT[r.state]}
              keywords={[r.platform, r.state]}
              accessories={[...(r.liveSince ? [{ text: `since ${r.liveSince}` }] : []), platformTag(r.platform)]}
              actions={
                <ActionPanel>
                  <Action.CopyToClipboard title="Copy Summary" content={summary} />
                  {r.state === "waiting" && (
                    <Action.CopyToClipboard
                      title="Copy Deploy Command"
                      content={`deploys deploy ${r.platform}:${r.project}`}
                    />
                  )}
                  <Action title="Ask Again" icon={Icon.ArrowClockwise} onAction={revalidate} />
                </ActionPanel>
              }
            />
          ))}
        </>
      )}
    </List>
  );
}
