import { Action, ActionPanel, Detail, Icon } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { buildLog } from "./deploys";
import { fence, maskSecrets } from "./log";
import { copyBuildError, errorMessage } from "./ui";

// The newest build log, masked, in a Detail view (what VS Code's "Show log" opens).
export function LogView(props: { p: { name: string; platform: string; projectRef: string; state?: string | null } }) {
  const { p } = props;
  const { data, error, isLoading } = usePromise(buildLog, [p.projectRef], { onError: () => undefined });
  const log = data === undefined ? "" : maskSecrets(data);
  const f = fence(log);
  const markdown = error
    ? `**Could not read the log of ${p.name}.**\n\n${errorMessage(error)}`
    : isLoading
      ? "Reading the build log …"
      : `${f}\n${log || "(empty)"}\n${f}`;
  return (
    <Detail
      isLoading={isLoading}
      navigationTitle={`${p.name} · build log`}
      markdown={markdown}
      actions={
        <ActionPanel>
          {log ? (
            <Action
              title="Copy Build Error"
              icon={Icon.Bug}
              shortcut={{ modifiers: ["cmd", "shift"], key: "e" }}
              onAction={() => copyBuildError(p)}
            />
          ) : null}
          {log ? <Action.CopyToClipboard title="Copy Log" content={log} /> : null}
        </ActionPanel>
      }
    />
  );
}
