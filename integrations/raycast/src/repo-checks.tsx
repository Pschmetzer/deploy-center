import { Action, ActionPanel, Detail, Icon } from "@raycast/api";
import { useCachedPromise } from "@raycast/utils";
import { repoChecks } from "./lib/deploys";
import { errorMessage } from "./lib/ui";

// "Repo Checks": security alerts, secret and code scanning, branch protection, risky workflows, runtimes, hygiene and
// bot pull requests of the projects' GitHub repos in one run (`deploys repo-check --markdown --exit-zero`). Only reads.
export default function RepoChecks() {
  const { data, error, isLoading, revalidate } = useCachedPromise(repoChecks, [], { onError: () => undefined });
  const markdown = error
    ? `**Could not check the repos.**\n\n${errorMessage(error)}\n\nIn a terminal: \`deploys repo-check\``
    : (data ?? "Checking the repos …");
  return (
    <Detail
      isLoading={isLoading}
      navigationTitle="Repo Checks"
      markdown={markdown}
      actions={
        <ActionPanel>
          {data ? <Action.CopyToClipboard title="Copy as Markdown" content={data} /> : null}
          <Action.CopyToClipboard title="Copy Command" content="deploys repo-check" />
          <Action title="Check Again" icon={Icon.ArrowClockwise} onAction={revalidate} />
        </ActionPanel>
      }
    />
  );
}
