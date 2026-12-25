# Welche Version was kann

Die Seiten hier beschreiben die neueste Version. Fehlt bei dir ein Befehl oder eine Option, nennt
`deploys --version` deine Version; diese Seite nennt die, die ihn gebracht hat. Aktualisieren:
[Upgrading](UPGRADING.de.md). Geschrieben von `scripts/since.py` aus der Hilfe der CLI, mit jedem Release erneuert.

## Nächstes Release (noch nicht erschienen)

**Neue Befehle:** `deploys affected`, `deploys answers`, `deploys api-shape`, `deploys backlog-check`, `deploys backup-check`, `deploys balances`, `deploys beta-invite`, `deploys brief`, `deploys build-in-public`, `deploys build-machines`, `deploys cache-cost`, `deploys capabilities`, `deploys card`, `deploys checkpoint`, `deploys claude-md`, `deploys claude-perms`, `deploys command-failures`, `deploys companion-sync`, `deploys copies`, `deploys decisions`, `deploys depmap`, `deploys dev`, `deploys diff-check`, `deploys dns-watch`, `deploys done-check`, `deploys effort`, `deploys emergency`, `deploys env-reach`, `deploys i18n-check`, `deploys idea-dice`, `deploys launch-check`, `deploys leak-check`, `deploys leaks`, `deploys legal-check`, `deploys line-cost`, `deploys mac`, `deploys mail-check`, `deploys memo`, `deploys move-cost`, `deploys mute-error`, `deploys netlify`, `deploys new-deps`, `deploys new-errors`, `deploys on-this-day`, `deploys park`, `deploys ports`, `deploys price-radar`, `deploys promise`, `deploys prompt-stats`, `deploys questions`, `deploys quota-pace`, `deploys rate-check`, `deploys rebuilds`, `deploys recall`, `deploys release-name`, `deploys release-page`, `deploys render-expiry`, `deploys render-failures`, `deploys render-maintenance`, `deploys retire`, `deploys revive`, `deploys rollback-drill`, `deploys route-check`, `deploys sentry`, `deploys session-actions`, `deploys session-budget`, `deploys session-proof`, `deploys shot-diff`, `deploys sibling-hold`, `deploys since-incident`, `deploys sleep-session`, `deploys stale-flags`, `deploys subs`, `deploys task-estimate`, `deploys task-export`, `deploys ticket-status`, `deploys transcript-secrets`, `deploys twin-check`, `deploys undo-window`, `deploys unused-subs`, `deploys uptime-badge`, `deploys user-view`, `deploys vercel-deployments`, `deploys video`, `deploys vitals`, `deploys webhook-check`, `deploys whose`

**Neue Optionen:** `attack-mode --json`, `audit --logs`, `audit --out`, `changed --since`, `codex --cloud`, `codex --id`, `config --diff`, `exit-codes --json`, `export --platform`, `export --project`, `export --result`, `guard --days`, `holidays --observed`, `list --limit`, `list --sort`, `list --state`, `logins --all`, `logins --session`, `logs --errors`, `meta-check --path`, `mixed-content --path`, `overview --cached`, `overview --local`, `overview --repo`, `preview-links --repo`, `provider-status --components`, `provider-status --uses`, `render --yes`, `rollback-prs --revert`, `rollback-prs --yes`, `slo --exit-zero`, `waiting --json`

## 0.18.0

**Neue Befehle:** `deploys access-check`, `deploys actions-audit`, `deploys actions-secrets`, `deploys agents`, `deploys apple`, `deploys approvals`, `deploys asof`, `deploys attack-mode`, `deploys audit`, `deploys autofix-stale`, `deploys best-account`, `deploys bot-prs`, `deploys branch-protection`, `deploys build-cache`, `deploys cab`, `deploys cache`, `deploys cache-check`, `deploys change`, `deploys change-log`, `deploys changes`, `deploys ci-health`, `deploys ci-minutes`, `deploys ci-rerun`, `deploys claude`, `deploys claude-quality`, `deploys claude-report`, `deploys claude-usage`, `deploys cloud-fit`, `deploys cloud-move`, `deploys codex`, `deploys comment-live`, `deploys comment-next`, `deploys comments`, `deploys commit-status`, `deploys compact`, `deploys compliance`, `deploys compress-check`, `deploys config-check`, `deploys conflicts`, `deploys cookie-check`, `deploys cost-centers`, `deploys cost-per-pr`, `deploys cpuhog`, `deploys crons`, `deploys deploy-diff`, `deploys deps-drift`, `deploys deputies`, `deploys details`, `deploys dispatch`, `deploys dns-check`, `deploys domains-expiry`, `deploys dora`, `deploys double-builds`, `deploys env-age`, `deploys error-kind`, `deploys error-watch`, `deploys eta`, `deploys export-iac`, `deploys fail-cost`, `deploys fix-job`, `deploys follow`, `deploys footprint`, `deploys freeze-breaches`, `deploys freeze-say`, `deploys git-tune`, `deploys github-budget`, `deploys headers-check`, `deploys health-paths`, `deploys holidays`, `deploys hook-stats`, `deploys host-compare`, `deploys hygiene`, `deploys identity`, `deploys idle-archive`, `deploys image-check`, `deploys incident`, `deploys is-live`, `deploys issue-report`, `deploys journal-tail`, `deploys keys`, `deploys link-check`, `deploys login-items`, `deploys logins`, `deploys long-sessions`, `deploys main-check`, `deploys maintenance`, `deploys mcp-policy`, `deploys mcp-shared`, `deploys memhog`, `deploys meta-check`, `deploys mixed-content`, `deploys model-check`, `deploys new-projects`, `deploys night-queue`, `deploys nightly-tests`, `deploys notfound-check`, `deploys notify`, `deploys notify-test`, `deploys now`, `deploys opus-saver`, `deploys org-hygiene`, `deploys overlap`, `deploys overview`, `deploys page-weight`, `deploys pg-idle`, `deploys phone-feed`, `deploys phone-setup-link`, `deploys pin`, `deploys policy`, `deploys pr-lead`, `deploys pr-size`, `deploys preflight`, `deploys preview-links`, `deploys project-budget`, `deploys project-hygiene`, `deploys prompt`, `deploys provider-check`, `deploys provider-status`, `deploys prs-usage`, `deploys purge`, `deploys quiet-hours`, `deploys recurring`, `deploys redirect-check`, `deploys release-train`, `deploys remote`, `deploys render-job`, `deploys render-scale`, `deploys repeat-failures`, `deploys repo-access`, `deploys repo-check`, `deploys repo-hygiene`, `deploys repo-match`, `deploys retention`, `deploys review-queue`, `deploys rollback-prs`, `deploys runtimes`, `deploys savings-card`, `deploys scan-alerts`, `deploys security-txt`, `deploys seo-check`, `deploys setup`, `deploys share`, `deploys shortcuts`, `deploys sim`, `deploys since`, `deploys site-check`, `deploys sitemap-check`, `deploys spikes`, `deploys stale-branches`, `deploys stale-previews`, `deploys star`, `deploys start-day`, `deploys startup`, `deploys state`, `deploys stuck-checks`, `deploys support`, `deploys sys-watch`, `deploys tag-live`, `deploys tls-check`, `deploys traffic`, `deploys unreleased`, `deploys updates`, `deploys vercel-budget`, `deploys vulns`, `deploys waiting-sessions`, `deploys why`, `deploys why-expensive`, `deploys worklog`, `deploys wrapped`

**Neue Optionen:** `after-hours --project`, `autofix --days`, `changed --why`, `checklist --after`, `checklist --file`, `checklist --git`, `clean --min-free`, `control --days`, `control --summary`, `deploy --ref`, `desktop-sessions --idle-hours`, `disk --include-yellow`, `failing --all`, `history --failed`, `hooks --project`, `hooks --sha`, `hooks --target`, `hooks --yes`, `ledger --card`, `list --repo`, `lock --for`, `logs --grep`, `morning --speak`, `notes --format`, `open --repo`, `outages --open`, `perf --pause-checks`, `perf --stop-finished`, `plan --exclude`, `plan --max`, `plan --only`, `plan --only-green-risk`, `plan --platform`, `report --md`, `report --quarter`, `schedule --name`, `team --json`, `team --strict`, `team --template`, `vercel --dry-run`, `vercel --yes`, `verify --not-contains`, `watch --notify`, `watch --then`, `where --json`, `where --support`

## 0.17.1

**Neue Befehle:** `deploys env-check`, `deploys evening`, `deploys jobs`, `deploys merges`, `deploys shipped`, `deploys speed`, `deploys waiting`, `deploys worktree-deps`

**Neue Optionen:** `deploy-changed --wait-for-window`, `env-diff --cached`, `ledger --platform`, `ledger --project`, `simulate --platform`, `simulate --project`, `status --interval`, `timeline --platform`, `timeline --tz`, `verify --cert-days`, `verify --every`, `verify --header`, `verify --match`, `verify --max-time`, `verify --need`, `verify --retry-connrefused`, `verify --tries`, `verify --url`, `verify --warmup`

## 0.17.0

**Neue Befehle:** `deploys ack`, `deploys after-hours`, `deploys agenda`, `deploys autoship`, `deploys besttime`, `deploys buildtimes`, `deploys bursts`, `deploys by-platform`, `deploys calendar`, `deploys changelog`, `deploys checklist`, `deploys claim`, `deploys compare`, `deploys control`, `deploys deploy-at`, `deploys disk`, `deploys failing`, `deploys flaky`, `deploys handover`, `deploys heatmap`, `deploys journal-check`, `deploys limit`, `deploys lint`, `deploys oncall`, `deploys outages`, `deploys overdue`, `deploys owners`, `deploys pairs`, `deploys quiet-days`, `deploys report`, `deploys settings`, `deploys slo`, `deploys slowbuilds`, `deploys snooze`, `deploys tasks`, `deploys team-budget`, `deploys tips`, `deploys trend`, `deploys whatsnew`, `deploys zones`

**Neue Optionen:** `changed --min-age`, `changed --sort`, `digest --by-owner`, `journal --keep`, `journal --yes`, `rollback --dry-run`, `schedule --days`, `timeline --cost`, `timeline --grep`, `timeline --result`, `weeks --by-project`

## 0.16.0

**Neue Befehle:** `deploys morning`

**Neue Optionen:** `deploy-changed --between`, `deploy-changed --skip-failed`, `plan --skip-failed`, `repos --auto`, `schedule --between`, `schedule --skip-failed`

## 0.15.0

**Neue Befehle:** `deploys clean`, `deploys desktop-sessions`, `deploys local-sessions`, `deploys lock`, `deploys more`, `deploys prs`, `deploys repos`, `deploys sessions`, `deploys unlock`

## 0.14.0

**Neue Befehle:** `deploys domains`, `deploys env-diff`, `deploys export`, `deploys forecast`, `deploys group`, `deploys health`, `deploys perf`, `deploys prepare`, `deploys preview`, `deploys self-update`, `deploys weeks`

## 0.13.0

**Neue Befehle:** `deploys nightly`

## 0.12.0

**Neue Befehle:** `deploys certs`, `deploys creds`, `deploys digest`, `deploys exit-codes`, `deploys freeze`, `deploys idle`, `deploys note`, `deploys recovery`, `deploys secrets`, `deploys streak`, `deploys timeline`, `deploys when`

**Neue Optionen:** `ci --exit-code`, `deploy --timeout`, `doctor --fix`, `doctor --json`, `doctor --strict`, `journal --month`, `journal --project`, `journal --since`, `list --format`, `open --print`, `plan --since`, `schedule --exclude`, `schedule --max`, `schedule --only`, `schedule --platform`, `schedule --weekdays`, `verify --watch-timeout`

## 0.11.0

**Neue Befehle:** `deploys cancel`, `deploys journal`, `deploys metrics`, `deploys rollback`

**Neue Optionen:** `deploy --dry-run`, `deploy-changed --exclude`, `deploy-changed --max`, `deploy-changed --only`, `deploy-changed --platform`, `doctor --text`, `list --auto`, `list --manual`, `list --platform`, `logs --follow`, `watch --and`

## 0.10.0

**Neue Befehle:** `deploys budget`, `deploys check`, `deploys gitlab`, `deploys hooks`, `deploys plan`, `deploys price`, `deploys rules`, `deploys scan`, `deploys schedule`, `deploys triggers`

**Neue Optionen:** `ai --question`, `autofix --again`, `autofix --json`, `autofix --preview`, `deploy-changed --by-rules`, `deploy-changed --strict`, `history --json`, `logs --runtime`, `notes --json`, `vercel --no-check`, `verify --expect`, `verify --follow`, `watch --timeout`

## 0.8.0

**Neue Befehle:** `deploys ai`, `deploys autodeploy`, `deploys autofix`, `deploys ci`, `deploys completion`, `deploys config`, `deploys costs`, `deploys deploy`, `deploys guard`, `deploys history`, `deploys ignore`, `deploys ledger`, `deploys list`, `deploys logs`, `deploys open`, `deploys providers`, `deploys readonly`, `deploys risk`, `deploys simulate`, `deploys status`, `deploys team`, `deploys verify`, `deploys watch`, `deploys where`, `deploys window`

**Neue Optionen:** `deploy-changed --wait`, `deploy-changed --when-green`, `vercel --sha`, `vercel --wait`

## 0.6.0

**Neue Befehle:** `deploys diff`, `deploys explain`, `deploys notes`

## 0.4.0

**Neue Befehle:** `deploys changed`, `deploys deploy-changed`

## 0.1.0

**Neue Befehle:** `deploys doctor`, `deploys render`, `deploys vercel`
