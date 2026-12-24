# Compliance: how Deploy Center helps with SOC 2, ISO 27001, NIS2 and DORA

Deploy Center is not certified, and using it does not make anyone compliant. What it does give a team: deploys that need a
deliberate tap or command, approvals, freezes, a hash-chained journal, an audit log on the iPhone, and commands that
collect the evidence an auditor asks for. This page maps those to common controls, so a team can say where its evidence
comes from. Your auditor decides what counts.

The commands for the checks themselves: [TEAM.md](TEAM.md#checking-the-controls-for-an-audit) (`deploys compliance`,
`deploys compliance evidence`), [JOURNAL.md](JOURNAL.md) and `deploys audit`.

## Shared responsibility

| Part | Responsible for |
|---|---|
| Deploy Center (Mac app, CLI, iPhone app) | asking before a deploy, rollback or cancel; checking the team rules it is given; writing the journal and the audit log; keeping keys out of logs and exports |
| The hosts (Vercel, Render, GitHub) | their platform's security, their own audit logs, access to your accounts, data residency, availability |
| Your company | who gets which key and role, the team rules (`deploy-center.json`), branch protection, reviews, the MDM settings of phones, keeping and reviewing the evidence |

What the app does not do: it is no SIEM, keeps no central log (each Mac and phone keeps its own), enforces nothing at the
host (someone with a key can still deploy from the host's dashboard; `deploys compliance` finds such deploys afterwards),
and runs no identity management. Observer mode stops slips; it is not access control.

## SOC 2 (Trust Services Criteria 2017, revised points of focus 2022)

| Criterion | What Deploy Center contributes |
|---|---|
| CC6.1 logical access | keys per person and device, kept in the keychain (`…ThisDeviceOnly` on the iPhone); Face ID before every change on the phone; roles in the team config and by MDM (viewer, deployer, admin); key handling in [KEYS.md](KEYS.md#for-auditors-soc-2-cc61) |
| CC6.2 granting and removing access | `deploys keys` (which key, where from, how old, last review); key age on the iPhone with a reminder after 90 days; observers in `deploy-center.json` |
| CC6.3 least privilege | the role matrix of [TEAM.md](TEAM.md); keys made only for the phone; the phone cannot change env variables, domains, members or keys ([IPHONE-DATA.md](IPHONE-DATA.md#api-calls)) |
| CC6.6 external threats | the app talks only to the listed API hosts (checked in CI); App Transport Security without exceptions; deep links start nothing |
| CC6.7 data in transit | TLS only, to three hosts from the phone (plus `github.com` for the sign-in with a code); keys only in the `Authorization` header |
| CC6.8 unauthorized software | `deploys branch-protection` (required reviews and checks, no force push), `deploys org-hygiene`, `deploys repo-access`, `deploys actions-audit`, `deploys vulns`, `deploys scan-alerts` |
| CC7.1 detecting configuration changes | the [guard](GUARD.md) notices auto-deploy switched back on and turns it off again; `deploys env-check` and `deploys env-age` for env changes |
| CC7.2 monitoring | notifications of failed builds, the journal, the audit log of the phone, `deploys error-watch` |
| CC7.3, CC7.4 incidents | `deploys incident` (freeze, hold, note), rollback from the phone with Face ID, the journal as timeline |
| CC8.1 change management | approvals (two-person rule), approvals that expire, freezes and deploy windows, `--force` only with a reason, the hash-chained journal, `deploys cab` |
| A1.2 availability | rollback from the iPhone, on-call notes, `deploys slo` |

## ISO/IEC 27001:2022 (Annex A)

| Control | What Deploy Center contributes |
|---|---|
| A.5.15 access control, A.5.18 access rights | team config with observers and roles, `deploys keys` review, MDM role on the phone |
| A.8.2 privileged access | deploy, rollback and auto-deploy switches only after Face ID; `--force` written with a reason |
| A.8.15 logging | the journal (hash-chained, `deploys journal verify`), the team journal, the iPhone audit log (same chain, `deploys audit verify`, its events in [AUDIT.md](AUDIT.md)) |
| A.8.16 monitoring | `deploys compliance` (deploys past the rules), notifications, `deploys audit summary`, `deploys audit gaps` |
| A.8.25–A.8.28 secure development | branch protection and required reviews (`deploys branch-protection`, `deploys org-hygiene`), dependency and code scanning alerts |
| A.8.32 change management | approvals, freezes, deploy windows, the journal, `deploys compliance evidence` |

## NIS2 (Directive (EU) 2022/2555, Art. 21)

Art. 21(2) asks for risk management measures. Deploy Center helps with: (d) supply chain security (branch protection,
dependency alerts, no third-party libraries in the iPhone app), (e) security in development and maintenance (approvals,
freezes, the journal), (b) incident handling (`deploys incident`, rollback from the phone), (i) access control
(keys per device, roles, Face ID) and (j) multi-factor authentication (the hosts' own; the app adds Face ID on the phone).

## DORA (Regulation (EU) 2022/2554, financial sector)

Art. 9(4)(e) asks for documented ICT change management with recorded approvals. The journal and the team journal record
who deployed what, when, with which approvals or with which `--force` reason; `deploys compliance evidence` puts the
period, the rules that applied and a reproducible sample of production deploys with their approvals into one folder with
SHA-256 checksums. With `gh` it also holds the branch protection of each repo as it is that day
(`branch-protection.json`) and the commits that changed a team file in the period (`team-file-changes.json`). Art. 12 (backup) is helped by `deploys journal backup`.

## BSI IT-Grundschutz

OPS.1.1.6 (software tests and approvals): approvals before production (`"approvals"`), CI checks shown before a deploy,
`--when-green` in the CLI, and the journal as the record of the approval. CON.8 (software development): branch protection
and reviews (`deploys branch-protection`).

## Logs for a SIEM

The app keeps no central log. To get the deploy records into Splunk, Elastic or Sentinel, write them on a Mac (or a CI
runner) that sees the journals, and let the SIEM's file forwarder read the file:

```bash
deploys audit list --days 1 --ecs >> /var/log/deploycenter/audit.ndjson
```

`--ecs` writes one JSON line per entry with Elastic Common Schema field names:

| ECS field | From |
|---|---|
| `@timestamp` | when it happened (UTC) |
| `event.action` | deploy, rollback, cancel, refused, approval, force, key, settings, note |
| `event.outcome` | success or failure, where known |
| `event.code` | the iPhone's event code (`deploy.started`, `policy.refused` …) |
| `event.dataset` | `deploycenter.audit` |
| `user.name` | who (login) |
| `service.name` | the project |
| `labels.platform`, `labels.source`, `labels.origin`, `labels.result` | host, where the entry came from (mac, iphone, team, ci), how it was started, the journal's result word |
| `message` | the detail, masked |

CEF or LEEF are not written: modern SIEMs read JSON lines directly. iPhone audit logs come in with
`deploys audit import <file>` (the chain must hold).

### The iPhone's audit log on the Mac

1. Get the log file from the iPhone to the Mac. This version of the app has no export screen and the Files app cannot
   see the log, so this is not possible yet; the app writes nothing to iCloud on its own. The next two steps work on a
   log file once you have one.
2. `deploys audit import <file>` checks the chain and copies the file to `~/.config/deploys/audit`. The same log
   again is skipped; a log that has grown since adds only its new entries.
3. `deploys audit imports` lists the imported logs and, per log, the devices. A device is a 12-digit hash of the app's
   install ID, never a name or a serial number, so two iPhones of one person show as two devices.

## Approvals and SOC 2 CC8.1

CC8.1 asks that changes to production are authorized, tested and approved before they go live. With a
`deploy-center.json` that sets `approvals`:

- a production deploy with `deploys deploy` (the Mac, CI) needs approvals by people other than the deployer, who may
  push, on the commit that goes live (reviews on GitHub, or a label set by the approver) ([TEAM.md](TEAM.md#3-two-person-rule));
- the approved commit is the one the CLI deploys (pinned), approvals can expire (`approvalsValidHours`), count only for the
  newest commit (`dismissStale`), need a reason (`approvalComment`), green checks on the branch (`requireGreenMain`), an owner of the
  changed code (`requireCodeOwner`) or one more for sensitive paths and more on some days (`sensitivePaths`, `approvalsByDay`);
- bots never approve, and `membersOnly` keeps out people outside the organization;
- a deploy past a missing approval needs `--force` with a reason and is written to the team journal;
- `deploys compliance` and `deploys audit gaps` list production deploys that had no approval near them, such as one
  started in the host's dashboard.

The iPhone app applies the same rules before Face ID (`approvals`, `approvalsValidHours`, `blockOnChangesRequested`,
`approvalsFromGroups`, `approvalsByDay`, `iphone.approvals`): it reads the reviews and labels of the commit that would go
live and deploys exactly that commit. GitHub not readable is a refusal, never "approved"; each refusal is in the phone's
audit log with its code ([POLICY.md](POLICY.md)). It has no `--force`. It does not apply `requireCodeOwner`,
`hotfixApprovals`, `approvalComment`, `sensitivePaths`, `requireSignedCommits` or `cooldownMinutes` yet: where a team
relies on those, deploy production from the Mac or CI, or switch off deploys from the phone with a managed configuration
(`allowDeployFromPhone: false`) ([MDM.md](MDM.md)).

Evidence: the team journal (`approved`, `forced`, `asked`), `deploys audit export`, `deploys compliance evidence`.

## The audit log, SOC 2 CC7.2 and ISO 27001 A.8.15

CC7.2 asks that the system is monitored for anomalies; A.8.15 that activities are logged, the logs protected and
reviewed. Deploy Center keeps the journal, the team journal and the iPhone audit log ([AUDIT.md](AUDIT.md)):

- each line of the journal and of the iPhone log carries the SHA-256 of the line before; `deploys audit verify` names
  the line where a change or a removal broke the chain;
- texts are masked before they are written: no key, token or password reaches a log, and nothing biometric is stored;
- the phone's log stays in the app's own container; this version has no screen yet that exports it;
- on the Mac, refusals (a missing approval, a freeze, an observer) and forced deploys are journal lines, so attempts are
  visible as well as actions. The iPhone log defines the same entries and more (key changes, failed unlocks, MDM
  changes), but this version writes only incidents, refusals and the approvals a production deploy was checked with; the "Written now" column of [AUDIT.md](AUDIT.md) says which;
- `deploys audit list --ecs` gives one JSON line per entry for a SIEM, `deploys audit summary` a monthly count.

## Retention and time

SOC 2 auditors commonly look at a 12-month period; keep the journal and the team journal at least that long. The journal
is never pruned on its own; `deploys journal backup --keep 400 --dir <archive>` keeps copies. Imported iPhone logs stay in
`~/.config/deploys/audit` until removed: `deploys audit retention` lists them by age, `--days 400 --prune --yes` deletes
older ones. Timestamps come from the device clock: keep automatic time on (macOS: System
Settings → General → Date & Time, which uses NTP; iOS: Set Automatically).

## Policy templates for small teams

Copy, shorten, and put your names in. A policy nobody follows is worse than a short one everyone does.

### Change management

1. Production deploys go through Deploy Center (Mac, CLI with `--yes`, or the iPhone app). Auto-deploy of production
   branches stays off.
2. Every production deploy of a project marked `"approvals": 1` needs an approval from a second person with write access,
   on the newest commit, given within `approvalsValidHours`.
3. No deploys during a freeze (`deploy-center.json` `"freeze"`) or outside the deploy window, except under the emergency
   policy.
4. Production deploys name their ticket (`--ticket OPS-123`, or the ticket in the commit); `"requireTicket": true` makes
   it a rule. `deploys change tickets` lists the deploys of each ticket.
5. Nobody deploys a commit of their own to production without a second person's approval, except under the emergency
   policy; `deploys change sod` lists the exceptions.
6. The journal is checked monthly with `deploys compliance`; failures are followed up. The team journal is chained like
   the journal (`deploys change verify`).

### Access

1. Every person uses their own keys, one per device, with the least rights the host offers. Keys for the phone are made
   for the phone.
2. Keys are rotated at least every 90 days and revoked the day someone leaves.
3. `deploys keys` is reviewed and confirmed each quarter; observers are listed in `deploy-center.json`.
4. Company phones get the MDM settings for the app (app lock, role, hidden names where needed).

### Emergency deploy (break glass)

1. In an incident, one person may deploy past a missing approval or a freeze with `--force` and a reason.
2. The reason names the incident or ticket.
3. Within 48 hours a second person reviews the change and notes it with `deploys change ack <id> "what was checked"`;
   `deploys change breakglass` lists every `--force` deploy still without a note and exits 1 for one older than 48 hours
   (a scheduled run is the reminder); `deploys compliance` lists every `--force` of the period with its reason.

### A team of one

Two-person rules need two people. A team of one can still: keep auto-deploy off, wait a fixed time between the last
commit and a production deploy (time to look at it once more: `"cooldownMinutes": 30` in `deploy-center.json`), deploy only with green CI (`--when-green`), keep freezes,
and keep the journal. Write that down as the control and say so to the auditor; that is honest and usually accepted for
very small teams.

## Supply chain (SLSA)

[SLSA](https://slsa.dev) describes how far you can trust where a build came from. Deploy Center does not build anything
itself, so it does not reach a SLSA level; it shows what the host and GitHub already record:

| What | Where it comes from | What Deploy Center shows |
| --- | --- | --- |
| Provenance of a build | GitHub attestations (`actions/attest-build-provenance`) | attested, not attested or not known |
| Pinned actions | `deploys actions-audit` | actions not pinned to a commit |
| Open alerts | Dependabot, secret scanning, code scanning | counts by severity, never the content |
| What changed | the waiting commits | lockfiles, CI workflows, the team file, CODEOWNERS, `vercel.json`/`render.yaml`, `[skip ci]` |
| A rewritten branch | the compare of the live commit with the branch | "may have been force-pushed" |
| Software bill of materials | `sbomUrl` in `deploy-center.json` | the link, in `deploys changes` |

`blockOnCriticalAlerts` in the team file holds production deploys while a critical alert is open. A build level (SLSA
Build L2 or L3) is a property of your CI and host, not of Deploy Center.

## What not to claim

Do not write "SOC 2 certified" or "ISO 27001 certified" about Deploy Center, and do not put a badge on a site for it.
These standards certify organisations and their processes, not a tool. The website's checks refuse such wording.
