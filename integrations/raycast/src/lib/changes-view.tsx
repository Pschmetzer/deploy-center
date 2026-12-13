import { Action, ActionPanel, Detail, Icon } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { waitingChanges } from "./deploys";
import { changesMarkdown } from "./changes";
import { compareURL } from "./text";
import { copyNotes, errorMessage } from "./ui";

// "Show Waiting Changes": why a project counts as changed and the commits and files that are not live yet
// (`deploys explain` and `deploys diff`). Reads only; deploying stays in the list's own action.
export function ChangesView(props: { name: string; projectRef: string }) {
  const { name, projectRef } = props;
  const { data, error, isLoading, revalidate } = usePromise(waitingChanges, [projectRef], { onError: () => undefined });
  const compare = compareURL(data?.diff);
  const markdown = error
    ? `**Could not read the changes of ${name}.**\n\n${errorMessage(error)}`
    : !data
      ? "Reading the changes …"
      : changesMarkdown(name, data);
  return (
    <Detail
      isLoading={isLoading}
      navigationTitle={`${name} · waiting changes`}
      markdown={markdown}
      actions={
        <ActionPanel>
          {compare ? <Action.OpenInBrowser title="Open Compare" url={compare} /> : null}
          {data?.diff ? <Action.CopyToClipboard title="Copy Changes" content={data.diff.trim()} /> : null}
          <Action title="Copy Release Notes" icon={Icon.Clipboard} onAction={() => copyNotes(name, projectRef)} />
          <Action title="Refresh" icon={Icon.ArrowClockwise} onAction={revalidate} />
        </ActionPanel>
      }
    />
  );
}
