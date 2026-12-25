import { Action, ActionPanel, Detail, Icon, Keyboard, open } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { buildLog, deployCenterURL } from "./deploys";
import { fence, firstErrorBlock, maskSecrets } from "./log";
import { isFailed } from "./text";
import { copyBuildError, errorMessage } from "./ui";

// The newest build log, masked, in a Detail view (what VS Code's "Show log" opens). A failed build's first error
// comes first: the whole log below starts with its oldest line.
export function LogView(props: {
  p: { name: string; platform: string; projectRef: string; state?: string | null; phase?: string | null };
}) {
  const { p } = props;
  const failed = isFailed({ state: p.state ?? null, phase: p.phase });
  const { data, error, isLoading, revalidate } = usePromise(buildLog, [p.projectRef], { onError: () => undefined });
  const log = data === undefined ? "" : maskSecrets(data);
  const block = failed && data ? firstErrorBlock(data) : null;
  const f = fence(log);
  const all = `${f}\n${log || "(empty)"}\n${f}`;
  const markdown = error
    ? `**Could not read the log of ${p.name}.**\n\n${errorMessage(error)}`
    : isLoading
      ? "Reading the build log …"
      : block?.found
        ? `## First error\n\n${fence(block.text)}\n${block.text}\n${fence(block.text)}\n\n## Whole log\n\n${all}`
        : all;
  return (
    <Detail
      isLoading={isLoading}
      navigationTitle={`${p.name} · build log`}
      markdown={markdown}
      actions={
        <ActionPanel>
          {log && failed ? (
            <Action
              title="Copy Build Error"
              icon={Icon.Bug}
              shortcut={{ modifiers: ["cmd", "shift"], key: "e" }}
              onAction={() => copyBuildError(p)}
            />
          ) : null}
          {log ? <Action.CopyToClipboard title="Copy Log" content={log} /> : null}
          <Action
            title="Refresh"
            icon={Icon.ArrowClockwise}
            shortcut={Keyboard.Shortcut.Common.Refresh}
            onAction={revalidate}
          />
          <Action title="Show in Deploy Center" icon={Icon.AppWindow} onAction={() => open(deployCenterURL(p.projectRef))} />
        </ActionPanel>
      }
    />
  );
}
