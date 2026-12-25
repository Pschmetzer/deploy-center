import { Action, ActionPanel, Color, Icon, List, open } from "@raycast/api";
import { useCachedPromise } from "@raycast/utils";
import { deployCenterURL, siteChecks } from "./lib/deploys";
import { siteCheckMarkdown, siteCheckSummary } from "./lib/text";
import { ErrorView } from "./lib/ui";

// "Site Checks": DNS, search engines, security headers, redirects, mixed content, cookies, caching, compression
// and head tags of the production sites in one run (`deploys site-check --exit-zero --json`), each with what needs a look. Only reads.
export default function SiteChecks() {
  const { data, error, isLoading, revalidate } = useCachedPromise(siteChecks, [], { onError: () => undefined });
  const summary = data ? siteCheckSummary(data) : "";
  const markdown = data ? siteCheckMarkdown(data) : "";
  return (
    <List
      isLoading={isLoading}
      navigationTitle={summary || "Site Checks"}
      searchBarPlaceholder="Filter checks and sites"
    >
      {error ? (
        <ErrorView error={error} onRetry={revalidate} />
      ) : (
        <>
          <List.EmptyView
            icon={{ source: Icon.Globe }}
            title={isLoading ? "Checking the production sites …" : "Nothing to show"}
          />
          {data?.checks.map((c) => (
            <List.Section key={c.id} title={c.title} subtitle={c.summary}>
              {c.rows.length === 0 ? (
                <List.Item
                  icon={
                    c.ran
                      ? { source: Icon.CheckCircle, tintColor: Color.Green }
                      : { source: Icon.QuestionMarkCircle, tintColor: Color.SecondaryText }
                  }
                  title={c.summary}
                  keywords={[c.title, c.command]}
                  actions={
                    <ActionPanel>
                      <Action.CopyToClipboard title="Copy as Markdown" content={markdown} />
                      <Action.CopyToClipboard title="Copy Command" content={`deploys ${c.command}`} />
                      <Action title="Check Again" icon={Icon.ArrowClockwise} onAction={revalidate} />
                    </ActionPanel>
                  }
                />
              ) : (
                c.rows.map((r, i) => (
                  <List.Item
                    key={`${c.id}-${i}`}
                    icon={{ source: Icon.Warning, tintColor: Color.Orange }}
                    title={r.title}
                    subtitle={r.detail}
                    keywords={[c.title, c.command]}
                    actions={
                      <ActionPanel>
                        {r.url ? <Action.OpenInBrowser title="Open Site" url={r.url} /> : null}
                        {r.project ? (
                          <Action
                            title="Show in Deploy Center"
                            icon={Icon.AppWindow}
                            onAction={() => open(deployCenterURL(r.project as string))}
                          />
                        ) : null}
                        <Action.CopyToClipboard title="Copy This Problem" content={`${c.title}: ${r.title} – ${r.detail}`} />
                        <Action.CopyToClipboard title="Copy as Markdown" content={markdown} />
                        <Action.CopyToClipboard title="Copy Command" content={`deploys ${c.command}`} />
                        <Action title="Check Again" icon={Icon.ArrowClockwise} onAction={revalidate} />
                      </ActionPanel>
                    }
                  />
                ))
              )}
            </List.Section>
          ))}
        </>
      )}
    </List>
  );
}
