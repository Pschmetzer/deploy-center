# Info Center v2: data contract

The spec the CLI (`deploys overview`, `deploys findings`) and the app (`app/InfoCenter.swift`) code against. Additive only: older apps keep decoding.

**Ground rule for compatibility:** v2 only adds keys. It never changes the type of an existing key, because Swift `Decodable` throws on a type mismatch; it does not fall back to nil. So `check.at` and `nightly.at` stay epoch numbers (`Double`), `tools` values stay `String`, `check.gitleaks` stays `Int` and `prs` stays an array. Every new timestamp is an ISO 8601 UTC string under a new key whose name ends in `At`.

## 1. Fingerprints (`fp`)
Fingerprints are compared per repo, under the lowercased `owner/name`. `file` is relative to the repo with no leading `./`. No line numbers or messages go into a fingerprint.
- **OSV:** `osv|<file>|<ecosystem>|<package>|<version>`. Advisory ids become attributes. When a version is bumped, the old fp disappears, which reads as fixed.
- **Semgrep:** `sg|<check_id>|<file>`. One finding groups all its hits, with `lines[]` and `count`. The message is left out.
- **gitleaks:** `lk|<rule>|<file>` is the unique secret. Each hit keeps `commit` and `line` in `occurrences[]` and gets the occurrence key `lk|<rule>|<file>|<commit7>`.
- **Codex:** `cx|<file>|<slug(title)>`, where slug means lowercase, non-alphanumerics become `-`, and the first 8 words are kept. This is best-effort. An LLM rewording its title makes a new fp, and the old one then reads as fixed.

**Migration (must ship in the same PR):** `nightly-state.json` stores old-style strings in `seen`, `reported` and `leaks`. Add a one-time converter `ng_migrate_fp`:
- `sg|r|f|msg` becomes `sg|r|f`.
- `osv|f|p|v|ids` becomes `osv|f|<eco>|p|v`. The ecosystem is looked up from that repo's latest check file.
- Leak strings stay as occurrence keys.

Until it has run, the comparison must accept both formats. Otherwise every repo's next nightly run reports everything as new and fires fix scans.

## 2. `overview --json` v2
Existing keys keep their meaning. Added keys:
```json
{"schemaVersion":2,"at":"ISO","stage":"local|full","prsAt":"ISO|null","prsError":null,
 "repos":[{ "...existing...":0,
   "urgency":"critical|high|medium|low|none","urgencyReasons":["secret in HEAD: 2"],
   "neverChecked":false,"stale":false,
   "tools":{"codex":{"state":"neverChecked|clean|found|error|missing","checkedAt":"ISO","error":null,
              "total":12,"open":9,"fixing":1,"ignored":2,"new":1,"bySeverity":{"high":3,"medium":6,"low":3}},
            "osv":{"...same...":0},"semgrep":{"...same...":0},
            "gitleaks":{"...same...":0,"hits":154,"unique":61,"inHead":2,"truncated":true,"itemsTotal":154}},
   "fixes":{"open":1,"merged":4,"closed":0},
   "checkedAt":"ISO","nightlyAt":"ISO"}]}
```
- `truncated` and `itemsTotal` exist only for check files written before the caps were removed (`count > items.length`). New files always say `false`.
- The overview carries counts only, no items.
- Per-finding detail comes from a new command, `deploys findings <owner/name> --json`. It is unbounded and reads from the index in section 7:
```json
{"schemaVersion":1,"repo":"o/n","findings":[{"fp":"sg|r|f","tool":"semgrep","severity":"high","file":"f","lines":[4,9],
 "title":"...","rule":"r","ids":[],"inHead":null,"firstSeenAt":"ISO","lastSeenAt":"ISO","new":true,
 "status":"open|fixing|fixed|ignored|falsePositive|accepted","note":null,"statusAt":"ISO",
 "fix":{"branch":"claude/autofix-x-abc1234-codex3","prUrl":"https://...","state":"OPEN|MERGED|CLOSED|fired|failed"}}]}
```
- Fix links: join `codex-fixes.json` (`fixBranch`, plus `file` and `title`, which give the fp) to PRs by `headRefName`. Never parse the fp out of a branch name, because `n` and the sha change on every scan. New `codex-fixes.json` records also store `fp`.

## 3. Cache
- File: `$CONFIG_DIR/cache/overview.json`, where `$CONFIG_DIR` is `~/.config/deploys`. Written with `atomic_write`.
- `deploys overview --json --cached` prints the file instantly, or `{"schemaVersion":2,"stage":"none"}` if there is none.
- `deploys overview refresh` runs under the lock `$CONFIG_DIR/locks/overview-refresh`. If the lock is held, it exits 0 with no output.
  - **Stage 1 (`stage:"local"`):** no PRs. It keeps the previous `prs` and `prsAt`, so PR data is never blanked.
  - **Stage 2 (`stage:"full"`):** PRs, read from the PR index `$CONFIG_DIR/cache/fix-prs.json` (`{repo:{headRefName:PR}}`, never trimmed). The index is updated incrementally (`updated:>=<prsAt>`) with full pagination. A batched `gh api graphql` call across all repos would replace one `gh pr list` per repo (not yet measured).
- The app reads the cache file directly and watches its modification time. If `at` is older than 5 minutes, it starts `refresh` in the background. It shows the age and the stage.

## 4. `$CONFIG_DIR/findings-state.json`
This file stores only user decisions and fixing links. `open`, `fixed` and `fixing` are worked out from the latest scan and the PR index; storing them would let them go stale.
```json
{"schemaVersion":1,"repos":{"o/n":{"<fp>":{"status":"ignored|falsePositive|accepted|open","note":"...","at":"ISO","by":"app|cli",
  "fixBranch":null,"history":[{"status":"accepted","note":"rotated","at":"ISO","by":"app"}]}}}}
```
- **Effective status, first match wins:**
  1. The finding is missing from the tool's latest scan: `fixed`.
  2. A stored decision `ignored`, `falsePositive` or `accepted`: that decision.
  3. A fix PR is `OPEN`, or a hand-over was `fired`: `fixing`.
  4. Otherwise: `open`.
- A finding that comes back after being fixed is open again and is marked `new: true`.
- `history` is append-only. Decisions are also appended to `$CONFIG_DIR/history/findings-events.jsonl`.
- **Writes:** only via `deploys findings set <repo> <fp> <status>`, with the note read from stdin, never from argv. Locked with `job_lock $CONFIG_DIR/locks/findings-state` and written with `atomic_write`. The app never writes the file itself.

## 5. History
- Path: `$CONFIG_DIR/history/overview/YYYY-MM-DD.jsonl`.
- Each line: `{"at":"ISO","repos":{"o/n":{"urgency":"high","counts":{...},"open":["fp",...]}}}`.
- A line is appended only when its content, ignoring `at`, differs from the previous line.
- Day files older than 31 days are gzipped (`.jsonl.gz`) and never deleted. `findings-events.jsonl` gets the same treatment month by month.

## 6. Urgency (fp states `ignored`, `falsePositive`, `accepted` and `fixed` are excluded)
- **critical:** an open unique secret with `inHead > 0`; or `nightly.newLeaks > 0`; or an open OSV finding with CVSS ≥ 9.
- **high:** an open, `new` high-severity finding, meaning `firstSeenAt` is within 7 days and it was not part of the repo's first-scan baseline; or an open OSV finding with CVSS ≥ 7. Findings that are `fixing` do not count here, but a secret marked `fixing` still counts as critical, because a PR does not rotate a key.
- **medium:** any other open high finding, or an open secret found only in history.
- **low:** only medium or low findings are open.
- **none:** nothing is open.
- `neverChecked`, `stale` (newest check older than 14 days) and tool `error` are separate flags, not tiers.
- The app's "Urgent only" means `critical` or `high`. If `urgency` is nil, it falls back to the current `urgent` bool.

`inHead` comes from a second `gitleaks dir --redact` run on the check's work tree, inside `check_run` before `sc_checkin`. A `git cat-file -e HEAD:<file>` check only shows that the file exists, not that the secret is still in it. The OSV CVSS score needs a new item field `severity`, taken from `groups[].max_severity`.

## 7. Removing the caps
- **`[0:100]`** on OSV, gitleaks and semgrep items and on semgrep secrets: remove. Check files are per check on disk, and the overview carries counts.
- **Also remove** `ids[0:5]` and `message[0:300]`. The message is shortened only when shown.
- **`[0:50]` on `scan.json` checks** (deploys:2527): replace. Keep running checks, the newest finished check per repo and checks from the last 30 days. Append older entries to `$SCAN_DIR/checks-archive/YYYY-MM.jsonl`, gzipped by month. Nothing is deleted. This cap is probably why many repos show no check data: their newest records were dropped from `scan.json` while the `checks/<id>.json` files are still on disk.
- **New index:** `$SCAN_DIR/findings/<owner~name>.json` holds the current findings with `fp`, `firstSeenAt` and `lastSeenAt` (the detail format in section 2). Plus `$SCAN_DIR/checks/index.json` = `{repo:{latestId,checkedAt,tools}}`. `check_run` and the Codex scan write both, under a lock. A backfill rebuilds them from the existing check files. `neverChecked` is derived from `checks/index.json`, not from `scan.json`.
- **Other caps found:** `ck_findings_prompt` `[0:30]` should send all findings, in batches if needed. `overview_prs` `--limit 50` and `.[0:10]` are replaced by the PR index in section 3.

## Risks
- Codex fingerprints are best-effort: reworded titles break the link to a stored decision.
- Check files without caps can get large on repos with many Semgrep hits. That is disk only; the overview stays small.
- Most gitleaks hits come from history; only `rotated` plus `accepted` clears them, not a commit.
- The batched GraphQL replacement for the PR fetch is unverified.