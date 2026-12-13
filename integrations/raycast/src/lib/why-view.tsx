import { Action, ActionPanel, Detail, Icon } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { whyNotLive } from "./deploys";
import { whyCommands, whyMarkdown } from "./text";
import { errorMessage } from "./ui";

// "Why Is It Not Live?": what holds a project back, each with the command that clears it (`deploys why`).
// Reads only; "Copy Commands" copies those commands and runs none.
export function WhyView(props: { name: string; projectRef: string }) {
  const { name, projectRef } = props;
  const { data, error, isLoading, revalidate } = usePromise(whyNotLive, [projectRef], { onError: () => undefined });
  const commands = data ? whyCommands(data) : "";
  const markdown = error
    ? `**Could not ask why ${name} is not live.**\n\n${errorMessage(error)}`
    : !data
      ? "Asking …"
      : whyMarkdown(name, data);
  return (
    <Detail
      isLoading={isLoading}
      navigationTitle={`${name} · why not live`}
      markdown={markdown}
      actions={
        <ActionPanel>
          {commands ? <Action.CopyToClipboard title="Copy Commands" content={commands} /> : null}
          <Action title="Refresh" icon={Icon.ArrowClockwise} onAction={revalidate} />
        </ActionPanel>
      }
    />
  );
}
