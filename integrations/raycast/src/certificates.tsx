import { Action, ActionPanel, Color, Icon, List } from "@raycast/api";
import { useCachedPromise } from "@raycast/utils";
import { domainCerts, plural, deployCenterURL } from "./lib/deploys";
import { CertState, DomainCert, certDaysText, linkRef } from "./lib/text";
import { ErrorView, WarningItem, platformTag } from "./lib/ui";

const SECTIONS: { state: CertState; title: string }[] = [
  { state: "expired", title: "Expired" },
  { state: "warn", title: "Renew soon" },
  { state: "unknown", title: "Could not be read" },
  { state: "ok", title: "Valid" },
];

function stateIcon(s: CertState) {
  if (s === "expired") return { source: Icon.XMarkCircle, tintColor: Color.Red };
  if (s === "warn") return { source: Icon.Warning, tintColor: Color.Orange };
  if (s === "unknown") return { source: Icon.QuestionMarkCircle, tintColor: Color.SecondaryText };
  return { source: Icon.Lock, tintColor: Color.Green };
}

// The TLS certificate of every project's address, custom domains and the platform's own, with the days it has left
// (`deploys domains --json`). Only reads: renewing is the host's or yours to do.
export default function Certificates() {
  const { data, error, isLoading, revalidate } = useCachedPromise(domainCerts, [], {
    keepPreviousData: true,
    onError: () => undefined,
  });
  const list = data?.data.domains ?? [];
  const warnDays = data?.data.warnDays ?? 30;

  return (
    <List isLoading={isLoading} searchBarPlaceholder="Filter addresses and projects">
      {error ? (
        <ErrorView error={error} onRetry={revalidate} />
      ) : (
        <>
          <List.EmptyView
            icon={{ source: Icon.Lock }}
            title={isLoading ? "Reading the certificates …" : "No addresses"}
            description={
              isLoading ? "Asking each address in turn; this can take a minute." : "No project has a known address."
            }
          />
          <WarningItem warning={data?.warning} onRetry={revalidate} />
          {SECTIONS.map(({ state, title }) => {
            const rows = list.filter((d) => d.state === state);
            if (!rows.length) return null;
            return (
              <List.Section
                key={state}
                title={title}
                subtitle={
                  state === "warn"
                    ? `${plural(rows.length, "address")}, under ${warnDays} days`
                    : plural(rows.length, "address")
                }
              >
                {rows.map((d) => (
                  <CertItem key={`${d.platform}/${d.name}/${d.host}`} d={d} onRefresh={revalidate} />
                ))}
              </List.Section>
            );
          })}
        </>
      )}
    </List>
  );
}

function CertItem(props: { d: DomainCert; onRefresh: () => void }) {
  const { d } = props;
  const days = certDaysText(d);
  return (
    <List.Item
      icon={stateIcon(d.state)}
      title={d.host}
      subtitle={d.name}
      keywords={[d.name, d.platform, d.kind]}
      accessories={[
        { text: days, tooltip: "TLS certificate" },
        ...(d.kind === "platform" ? [{ tag: "platform address" }] : []),
        platformTag(d.platform),
      ]}
      actions={
        <ActionPanel title={d.host}>
          {/^[a-z0-9.-]+$/i.test(d.host) ? (
            <Action.OpenInBrowser title="Open Address" url={`https://${d.host}`} />
          ) : null}
          <Action.OpenInBrowser title="Show in Deploy Center" url={deployCenterURL(linkRef(d.platform, d.name))} />
          <Action.CopyToClipboard title="Copy Address" content={d.host} />
          <Action title="Refresh" icon={Icon.ArrowClockwise} onAction={props.onRefresh} />
        </ActionPanel>
      }
    />
  );
}
