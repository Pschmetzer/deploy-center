# Deploy Center in a company

What Deploy Center offers a team or a company, what it does not, and where each part is described. German:
[ENTERPRISE.de.md](ENTERPRISE.de.md).

Deploy Center has no server and no accounts of its own. The Mac app, the `deploys` CLI and the iPhone app each talk to
the hosts (Vercel, Render, GitHub …) with keys that stay on the device. Team rules live in a file in your repos,
`deploy-center.json`, which every Mac and iPhone reads for itself.

## What there is

| Page | What it covers |
| --- | --- |
| [TEAM.md](TEAM.md) | The shared team file: approvals, windows, freezes, observers, roles, the iPhone's limits, `deploys team` |
| [POLICY.md](POLICY.md) | One decision on the iPhone and the Mac: the order of the checks, the reason codes, exceptions with an end |
| [CHANGE-MANAGEMENT.md](CHANGE-MANAGEMENT.md) | Change classes, the change log, approvals and the four-eyes rule in daily work |
| [MDM.md](MDM.md) | Managed iPhones: the AppConfig keys, the setup link, distribution, when a phone leaves |
| [KEYS.md](KEYS.md) | Which permissions the host keys need, one key per device, end dates, rotation, single sign-on |
| [COMPLIANCE.md](COMPLIANCE.md) | SOC 2, ISO 27001, NIS2 and DORA; logs for a SIEM; the iPhone's audit log on the Mac |
| [PRIVACY-ENTERPRISE.md](PRIVACY-ENTERPRISE.md) | Personal data, the data processing questions, what a works council asks |
| [IPHONE-DATA.md](IPHONE-DATA.md) | The iPhone app's data flow: every API call, what stays on the device, team data from the Mac |
| [SECURITY-MODEL.md](SECURITY-MODEL.md) | What the app reads, stores and sends, and where |
| [SECURITY-QUESTIONNAIRE.md](SECURITY-QUESTIONNAIRE.md) | Answers for a purchasing team's security questionnaire |
| [ARCHITECTURE.md](ARCHITECTURE.md) | How the parts fit together, with a diagram of iPhone, hosts and Mac |

The threat model is in [SECURITY.md](../SECURITY.md#threat-model), which also says how to report a vulnerability. The
website has a short page for teams: [/teams/](https://deploycenter.app/teams/).

## Roles

Roles come from your GitHub teams (`roles` in the team file); there are three: viewer, deployer and admin. The full
table of who may do what is in [TEAM.md › Who may do what](TEAM.md#who-may-do-what); a check keeps it in step with the
iPhone app. In short: a viewer looks, a deployer deploys, rolls back and cancels, an admin may also break glass (deploy
in a freeze or without approvals) and change the team file. Observers are viewers whatever their role.

## Rolling it out in 30 minutes

1. **Team file (10 minutes).** `deploys team init --template small owner/repo` prints a starting file (`--template
   regulated` for stricter rules). Shorten it, commit it as `deploy-center.json` on the default branch, and check it
   with `deploys team validate deploy-center.json`.
2. **Protect the file (5 minutes).** Branch protection on the default branch and a `CODEOWNERS` line for
   `deploy-center.json`, so a change to the rules needs an admin's review ([TEAM.md](TEAM.md)).
3. **Check it (5 minutes).** `deploys team doctor` shows your login, where each file is read from, the protection and
   the code owners. `deploys policy explain <project>` says what a deploy would need right now and why.
4. **iPhones (10 minutes).** Push the app and its configuration with your MDM ([MDM.md](MDM.md)); send the setup link
   to the people without one. Each person makes their own keys with the permissions in [KEYS.md](KEYS.md).

## Before production

- [ ] `deploy-center.json` on the default branch of each production repo, valid (`deploys team validate`)
- [ ] Branch protection and `CODEOWNERS` for the file (`deploys team doctor` shows both)
- [ ] `approvals` set for production, and `roles` mapped to your GitHub teams
- [ ] A deploy window and the freezes you know of (holidays, release days)
- [ ] Auto-deploy of production branches off at the host, so deploys go through the rules
- [ ] iPhones: MDM configuration pushed, app lock on (`requireAppLock`), phone deploys only for `phoneUsers`
- [ ] Keys: one per person and device, least permissions, an end date ([KEYS.md](KEYS.md))
- [ ] Audit: the journal kept at least 12 months; iPhone audit logs imported (`deploys audit import`), or sent to the
  SIEM ([COMPLIANCE.md](COMPLIANCE.md))
- [ ] A break-glass team named, and who looks at its use afterwards

## Own CA and proxy

The CLI talks to the platforms with `curl`, so curl's variables work:

| What | Set |
| --- | --- |
| A TLS inspection proxy or an internal CA | `CURL_CA_BUNDLE=/path/ca.pem` (or `SSL_CERT_FILE`). The file replaces curl's own list, so it needs the public roots as well |
| Git clones of `scan` and `check` | `GIT_SSL_CAINFO=/path/ca.pem` |
| A proxy | `HTTPS_PROXY=http://proxy.example.com:8080`, and `NO_PROXY` for hosts to reach directly |
| One Coolify instance with its own CA | `deploys coolify set-url https://coolify.example.com --cacert /path/ca.pem` |

A scheduled job (launchd) does not see the variables of your shell; `--cacert` is kept in the settings and works there too. `gh` and the `vercel` CLI are programs of their own with their own settings (Node: `NODE_EXTRA_CA_CERTS`).

## Known limits

- **No server, no central admin console.** Rules are a file in your repos; there is nothing to log in to and no place
  that pushes settings, except your MDM for the iPhones.
- **No central audit log.** Each Mac keeps its journal and each iPhone its audit log. Collect them yourself:
  `deploys audit import` on a Mac, or JSON lines into your SIEM.
- **No SAML or SCIM in the app.** Sign-in is the hosts' own (GitHub, Vercel, Render). Single sign-on and directory sync
  work through them: GitHub teams synced from your directory give the roles.
- **Rules are only as strong as the hosts' own rights.** Someone with a Vercel login can deploy past Deploy Center;
  turn off auto-deploy and limit who has host access.
- **The iPhone app reads the team file itself.** The Mac's copy is a supplement and counts only when under an hour
  old ([IPHONE-DATA.md](IPHONE-DATA.md)).

## What comes next

The open ideas for teams and companies, with what is built and what was left out and why, are in
[ROADMAP.md](ROADMAP.md) (mostly German). Release notes for admins: lines that start
with `Admin:` or `Security:` in the [changelog](../CHANGELOG.md); the website's changelog page can show only those.
