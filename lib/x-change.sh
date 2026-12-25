# shellcheck shell=bash
# lib/x-change.sh — `deploys change`: the change-management records of the team journal for an audit
# (IDEEN-74-ios-enterprise K848–K871). Reads the team journal; writes only a follow-up note (ack).
#
#   deploys change verify [--json]                   the hash chain of the team journal (each line carries prevHash, the
#                                                    SHA-256 of the line before, as the deploy journal; deploys journal verify)
#   deploys change breakglass [--hours 48] [--all] [--json]
#                                                    --force deploys without a follow-up note; exit 1 when one is older than
#                                                    --hours (the emergency policy of docs/COMPLIANCE.md); --all: with the noted ones
#   deploys change ack <id> "what was checked"       the follow-up note of a --force deploy (its id from breakglass)
#   deploys change sod [--days 90] [--json]          deploys of one's own commits without a second person's approval
#                                                    (segregation of duties); asks GitHub for the authors of each commit
#   deploys change tickets [--days 90] [--json]      the deploys of the team journal grouped by ticket
#
# For every deploy (hooks in lib/team.sh, so this file needs no line in deploys): change_seal writes each team-journal line
# with prevHash and the ticket (--ticket OPS-123, DEPLOYS_TICKET, or one named in the --force reason or the commit);
# change_gate holds a production deploy back when deploy-center.json says requireTicket and no ticket is named
# anywhere, or when the newest commit is younger than cooldownMinutes (a team of one: time to look once more). --force
# goes past both, with its reason, as for approvals.
# Sourced by deploys; uses CONFIG_DIR, TEAM_JOURNAL, journal_verify_main, identity_file, team_now, af_mask, die, die_usage, json.
# x-command: change | change records of the team journal: hash chain, --force deploys without a follow-up, follow-up notes, own commits deployed without a second person, deploys by ticket | deploys change verify [--json] | breakglass [--hours 48] [--all] [--json] | ack <id> "note" | sod [--days 90] [--json] | tickets [--days 90] [--json]

change_hasher() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# Every ticket key (OPS-123) in a text; UTF-8, ISO-8601 and the like are none. Also used by lib/x-ticket-status.sh.
CHANGE_KEYS_JQ='def ticket_keys: [scan("\\b([A-Z][A-Z0-9]{1,9}-[0-9]+)\\b")[]]
  | map(select((split("-")[0]) as $p | ["UTF","ISO","SHA","RFC","TLS","SSL","HTTP","IPV","MD","ES","WCAG"] | index($p) | not));
'

# change_ticket_in <text>: the first ticket named in the text (OPS-123 or #42; UTF-8, ISO-8601 and the like are none,
# as policy_has_ticket and Policy.hasTicket). The number of the pull request itself, as GitHub puts it in a squash or merge
# commit ("(#12)" at the end of a line, "Merge pull request #12"), is none. Pure; prints nothing when there is none.
change_ticket_in() {
  jq -nr --arg t "$1" "$CHANGE_KEYS_JQ"'
    ($t | gsub("\\(#[0-9]+\\)[ \\t\\r]*(?=\n|$)|Merge pull request #[0-9]+"; "")) as $t
    | (($t | ticket_keys) | .[0])
    // ([$t | scan("#[0-9]+\\b")] | .[0]) // empty'
}

# change_ticket: the ticket of this run: --ticket / DEPLOYS_TICKET, else one named in the --force reason.
change_ticket() {
  local t="${DEPLOYS_TICKET:-}"
  [ -n "$t" ] || t="$(change_ticket_in "${DEPLOYS_FORCE_REASON:-${force_reason:-}}")"
  printf '%s' "$t" | tr -d '\r\n' | cut -c1-80
}

# change_seal <json object>: append it to the team journal with at, the ticket and prevHash (the line before, hashed with
# its newline, as journal_add does). Called by team_journal (lib/team.sh).
change_seal() {
  local prev="" last
  mkdir -p "$CONFIG_DIR"
  # Read the last line and append under one lock: two deploys at once would otherwise name the same prevHash.
  file_lock "$TEAM_JOURNAL" || true
  # A last line cut off by a crash or a full disk: end it first, or this entry would be glued to it and unreadable.
  if [ -s "$TEAM_JOURNAL" ] && [ -n "$(tail -c 1 "$TEAM_JOURNAL" | tr -d '\n')" ]; then printf '\n' >> "$TEAM_JOURNAL"; fi
  if [ -s "$TEAM_JOURNAL" ]; then last="$(tail -n 1 "$TEAM_JOURNAL")"; prev="$(printf '%s\n' "$last" | change_hasher)"; fi
  jq -c --argjson at "$(date +%s)" --arg h "$prev" --arg t "$(change_ticket)" --arg p "${CHANGE_PROJECT:-}" --arg r "${CHANGE_REPO:-}" \
    '{at:$at} + del(.prevHash) + (if $r != "" and (.repo // "") == "" and .project == $p then {repo:$r} else {} end)
     + (if $t != "" and (.ticket // "") == "" then {ticket:$t} else {} end) + (if $h != "" then {prevHash:$h} else {} end)' <<< "$1" >> "$TEAM_JOURNAL"
  local rc=$?; file_unlock "$TEAM_JOURNAL"; return "$rc"
}

# change_rules_from <team file JSON> <project>: {requireTicket, cooldownMinutes, ticketExcepted}; the project's entry
# replaces the top one; an exception for the rule "ticket" that has not ended lifts it. Pure.
change_rules_from() {
  jq -c --arg n "$2" --argjson now "$(team_now 2>/dev/null || date +%s)" '. as $c | (($c.projects // {})[$n] // {}) as $p
    | def end_of: tostring | if test("T") then (sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null) else ((. + "T23:59:59Z") | try fromdateiso8601 catch null) end;
    def pick($k): if ($p | has($k)) then $p[$k] else $c[$k] end;
    {requireTicket:(pick("requireTicket") == true),
     cooldownMinutes:(pick("cooldownMinutes") | if type == "number" and . > 0 then floor else 0 end),
     ticketExcepted:([($c.exceptions // [])[] | select(type == "object" and .rule == "ticket" and (.project == $n or .project == "*")
       and ((.reason // "") | tostring | gsub("\\s"; "") != "") and ((.until // null) == null or ((.until | end_of) // 0) >= $now))] | length > 0)}' <<< "$1"
}

# change_rules_all <[{repo, config}]> <project>: the strictest of every team file, so none can switch another's rule off:
# a ticket if any file asks for one (and does not except it itself), the longest cooldown.
change_rules_all() {
  local f one all=""
  while IFS= read -r f; do
    one="$(change_rules_from "$f" "$2")" || return 1
    all="$all$one "
  done < <(jq -c '.[].config' <<< "$1")
  jq -cs '{requireTicket:any(.[]; .requireTicket and (.ticketExcepted | not)), cooldownMinutes:([.[].cooldownMinutes] | max // 0)}' <<< "$all"
}

# change_gate <me> <project> <owner/repo> <sha or branch>: called by team_gate before approvals are read.
change_gate() {
  local p="$2" repo="$3" ref="${4:-main}" rules need cool t c msg at now
  CHANGE_PROJECT="$p"; CHANGE_REPO="$repo"   # change_seal names the repo on this deploy's journal lines (for sod)
  if ! rules="$(change_rules_all "$(identity_policy_files 2>/dev/null || echo '[]')" "$p" 2>/dev/null)"; then
    [ -n "${DEPLOYS_FORCE_REASON:-}" ] && return 0
    die "$p: the rules in deploy-center.json could not be read (requireTicket, cooldownMinutes). Fix the file (deploys policy rules), or deliberately: --force \"reason\". Nothing was started."
  fi
  need="$(jq -r '.requireTicket' <<< "$rules")"
  cool="$(jq -r '.cooldownMinutes' <<< "$rules")"
  [ "$need" = true ] || [ "$cool" -gt 0 ] || return 0
  c=""; [ -z "$repo" ] || c="$(gh api "repos/$repo/commits/$(ref_enc "$ref")" --jq '{message:.commit.message, at:(.commit.committer.date // .commit.author.date)}' 2>/dev/null | head -n 1)"
  if [ "$cool" -gt 0 ] && [ -n "$repo" ] && [ -z "$c" ] && [ -z "${DEPLOYS_FORCE_REASON:-}" ]; then
    die "$p: the newest commit could not be read (gh), so the $cool min cooldown (cooldownMinutes) cannot be checked. Try again, or deliberately: --force \"reason\". Nothing was started."
  fi
  if [ "$need" = true ]; then
    t="$(change_ticket)"
    if [ -z "$t" ] && [ -n "$c" ]; then msg="$(jq -r '.message // ""' <<< "$c")"; t="$(change_ticket_in "$msg")"; fi
    [ -z "$t" ] || export DEPLOYS_TICKET="$t"
    if [ -z "$t" ] && [ -z "${DEPLOYS_FORCE_REASON:-}" ]; then
      die "$p needs a ticket for a production deploy (requireTicket in deploy-center.json), and none is named in the commit. Name one: deploys deploy $p --ticket OPS-123. Nothing was started."
    fi
  fi
  if [ "$cool" -gt 0 ] && [ -n "$c" ] && [ -z "${DEPLOYS_FORCE_REASON:-}" ]; then
    at="$(jq -r '.at // "" | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch ""' <<< "$c")"; now="$(team_now 2>/dev/null || date +%s)"
    if [ -n "$at" ] && [ "$((now - at))" -lt "$((cool * 60))" ]; then
      die "$p: the newest commit is $(( (now - at) / 60 )) min old; deploy-center.json asks for $cool min (cooldownMinutes) before a production deploy. Try again in $(( (cool * 60 - now + at + 59) / 60 )) min, or deliberately: --force \"reason\". Nothing was started."
    fi
  fi
  return 0
}

# change_entries: the team journal as one JSON array (lines that are not JSON left out).
change_entries() { if [ -s "$TEAM_JOURNAL" ]; then jq -cRs '[split("\n")[] | fromjson? | select(type == "object")]' < "$TEAM_JOURNAL"; else echo '[]'; fi; }

# change_breakglass_from <entries> <now> <hours>: [{id, at, project, by, reason, ticket, ageHours, overdue, notes:[…]}] of
# the --force entries; a followup entry with ref = the id (or an ack of `deploys team ack`, ref = its at) is its note. The id is the line's time and project. Pure.
change_breakglass_from() {
  jq -c --argjson now "$2" --argjson h "$3" '. as $all
    | [$all[] | select(.kind == "followup" or .kind == "ack")] as $f
    | [$all[] | select(.kind == "forced") | ("\(.at)-\(.project // "")") as $id
       | {id:$id, at, project:(.project // ""), by:(.by // ""), reason:(.reason // ""), ticket:(.ticket // null),
          ageHours:((($now - .at) / 3600) | floor), notes:[. as $e | $f[] | select(.ref == $id or (.kind == "ack" and .ref == $e.at and (.project // "") == ($e.project // ""))) | {at, by:(.by // ""), note}]}
       | . + {open:((.notes | length) == 0)} | . + {overdue:(.open and .ageHours >= $h)}]' <<< "$1"
}

change_breakglass() {
  local hours=48 all="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --hours) case "${2:-}" in ''|*[!0-9]*) die_usage "--hours takes a number" ;; esac; hours="$2"; shift ;;
      --all) all=1 ;;
      *) die_usage "Usage: deploys change breakglass [--hours 48] [--all] [--json]" ;;
    esac
    shift
  done
  out="$(change_breakglass_from "$(change_entries)" "$(date +%s)" "$hours")"
  [ -n "$all" ] || out="$(jq -c 'map(select(.open))' <<< "$out")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r --argjson h "$hours" 'if length == 0 then "No --force deploy without a follow-up note." else
      (.[] | "\(.id)  \(.project)  by \(.by)  \(.ageHours) h ago\(if .overdue then "  OVERDUE (over \($h) h)" elif .open then "  open" else "  noted" end)\(if .ticket then "  " + .ticket else "" end)\n    reason: \(.reason)" + ([.notes[] | "\n    note: \(.note) (\(.by))"] | join(""))),
      "Note the follow-up: deploys change ack <id> \"what was checked\"" end' <<< "$out" | { if declare -F af_mask >/dev/null; then af_mask; else cat; fi; }
  fi
  [ "$(jq '[.[] | select(.overdue)] | length' <<< "$out")" = 0 ]
}

change_ack() {
  local id="${1:-}" note="${2:-}" e
  [ -n "$id" ] && [ -n "${note// /}" ] || die_usage "Usage: deploys change ack <id> \"what was checked\" (the id from deploys change breakglass)"
  e="$(jq -c --arg id "$id" '[.[] | select(.kind == "forced" and "\(.at)-\(.project // "")" == $id)] | .[0] // empty' <<< "$(change_entries)")"
  [ -n "$e" ] || die "No --force deploy with the id $id in the team journal (deploys change breakglass --all lists them)."
  note="$(printf '%s' "$note" | tr -d '\r' | tr '\n' ' ' | cut -c1-500)"
  if declare -F af_mask >/dev/null; then note="$(printf '%s\n' "$note" | af_mask)" || die "The note could not be masked, so it was not written."; fi
  change_seal "$(jq -c --arg id "$id" --arg n "$note" --arg me "$(team_me 2>/dev/null)" '{kind:"followup", ref:$id, project, platform, sha, by:$me, note:$n, ticket} | with_entries(select(.value != null))' <<< "$e")"
  echo "Noted the follow-up of $id in $TEAM_JOURNAL."
}

# change_sod_from <entries> <authors {sha: [logins]}>: the deploys (approved, forced) whose deployer wrote commits of it,
# with whether a second person approved. own: the deployer is an author; alone: and no approval by someone else. Pure.
change_sod_from() {
  jq -c --argjson a "$2" '[.[] | select(.kind == "approved" or .kind == "forced") | select((.sha // "") != "")
    | ($a[.sha] // null) as $au | select($au != null)
    | (.by // "") as $by | [.approvals[]?.user | select(. != $by)] as $others
    | {at, project:(.project // ""), sha:.sha[0:12], by:$by, kind, authors:$au, own:(($au | map(ascii_downcase)) | index($by | ascii_downcase) != null),
       approvedBy:$others} | . + {alone:(.own and (.approvedBy | length) == 0)} | select(.own)]' <<< "$1"
}

change_since() {   # change_since <days>: the entries of the last days
  jq -c --argjson s "$(( $(date +%s) - $1 * 86400 ))" '[.[] | select((.at | type) == "number" and .at >= $s)]' <<< "$(change_entries)"
}

# change_sod_ranges_from <all entries> <since epoch>: "repo, sha, sha of the project's deploy before" (TSV, the last
# one empty for a first deploy), for each deploy since then whose repo is named. Pure.
change_sod_ranges_from() {
  jq -r --argjson s "$2" '[.[] | select((.kind == "approved" or .kind == "forced") and (.sha // "") != "" and (.at | type) == "number")] as $d
    | [$d[] | select(.at >= $s and (.repo // "") != "") | . as $e
       | ([$d[] | select(.project == $e.project and (.repo // $e.repo) == $e.repo and .at < $e.at and .sha != $e.sha)] | max_by(.at)) as $p
       | [$e.repo, $e.sha, ($p.sha // "")]] | unique[] | @tsv' <<< "$1"
}

# change_sod_authors <repo> <sha> [<sha deployed before>]: who wrote what this deploy brought: the commit, the commits
# of its pull request and every commit since the deploy before (a merge commit alone names only who merged). Prints
# the logins as JSON, nothing when the commit cannot be read; status 1 when a part is missing.
change_sod_authors() {
  local repo="$1" sha="$2" prev="${3:-}" q='(.author.login // empty), (.committer.login // empty)' all more nums n rc=0
  # A commit whose e-mail is linked to no account names nobody: still read, its pull request is asked too.
  all="$(gh api "repos/$repo/commits/$sha" --jq "$q" 2>/dev/null)" || return 1
  if nums="$(gh api "repos/$repo/commits/$sha/pulls" --jq '.[].number' 2>/dev/null)"; then
    for n in $nums; do
      if more="$(gh api "repos/$repo/pulls/$n/commits?per_page=100" --paginate --jq ".[] | $q" 2>/dev/null)"; then all="$all"$'\n'"$more"; else rc=1; fi
    done
  else rc=1; fi
  if [ -n "$prev" ]; then
    if more="$(gh api "repos/$repo/compare/$prev...$sha?per_page=100" --paginate --jq ".commits[] | $q" 2>/dev/null)"; then all="$all"$'\n'"$more"; else rc=1; fi
  fi
  jq -Rsc 'split("\n") | map(select(. != "" and . != "web-flow")) | unique' <<< "$all"
  return "$rc"
}

change_sod() {
  local days=90 es repo sha prev au authors='{}' out unread=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number, 1 or more" ;; esac; days="$2"; shift ;;
      *) die_usage "Usage: deploys change sod [--days 90] [--json]" ;;
    esac
    shift
  done
  es="$(change_since "$days")"
  type -P gh >/dev/null 2>&1 || die "deploys change sod reads the commit authors from GitHub and needs the gh CLI."
  while IFS=$'\t' read -r repo sha prev; do
    [ -n "$repo" ] && [ -n "$sha" ] || continue
    au="$(change_sod_authors "$repo" "$sha" "$prev")" || unread=$((unread + 1))
    [ -z "$au" ] || authors="$(jq -c --arg s "$sha" --argjson a "$au" '.[$s] = ((.[$s] // []) + $a | unique)' <<< "$authors")"
  done < <(change_sod_ranges_from "$(change_entries)" "$(( $(date +%s) - days * 86400 ))")
  out="$(change_sod_from "$es" "$authors")"
  [ "$unread" = 0 ] || echo "$unread deployed commit(s) could not be read from GitHub (gh) and were not fully checked." >&2
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; [ "$unread" = 0 ]; return; fi
  if [ "$unread" != 0 ] && [ "$(jq length <<< "$out")" = 0 ]; then return 1; fi
  jq -r 'if length == 0 then "Nobody deployed a commit of their own in the period, or the team journal does not name the repos." else
    (.[] | "\(.at | strftime("%Y-%m-%d %H:%M"))  \(.project)  \(.sha[0:7])  \(.by)\(if .alone then "  ALONE (no second approval\(if .kind == "forced" then ", --force" else "" end))" else "  approved by " + (.approvedBy | join(", ")) end)"),
    "\([.[] | select(.alone)] | length) of \(length) deploy(s) of own commits had no second person." end' <<< "$out"
  [ "$unread" = 0 ]
}

# change_tickets_from <entries>: {ticket: [{at, kind, project, by}]}, the lines without a ticket under "(none)". Pure.
change_tickets_from() {
  jq -c '[.[] | select(.kind == "approved" or .kind == "forced" or .kind == "followup")] | group_by(.ticket // "(none)")
    | map({key:(.[0].ticket // "(none)"), value:map({at, kind, project:(.project // ""), by:(.by // "")})}) | from_entries' <<< "$1"
}

change_tickets() {
  local days=90 out
  case "${1:-}" in --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number, 1 or more" ;; esac; days="$2" ;; '') ;; *) die_usage "Usage: deploys change tickets [--days 90] [--json]" ;; esac
  out="$(change_tickets_from "$(change_since "$days")")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if length == 0 then "No approved or forced deploy in the period." else
    (to_entries[] | "\(.key): \(.value | length) deploy(s)", (.value[] | "  \(.at | strftime("%Y-%m-%d %H:%M"))  \(.kind)  \(.project)  \(.by)")) end' <<< "$out"
}

# change_evidence <dir> <days>: more files for `deploys compliance evidence` (each written with compliance_write, offline:
# the commit authors of `change sod` need GitHub and stay out). Prints the names written, one per line.
change_evidence() {
  local d="$1" days="$2" s; s="$(( $(date +%s) - days * 86400 ))"
  json=1 journal_verify_main "$TEAM_JOURNAL" 2>/dev/null | jq . 2>/dev/null | compliance_write "$d/team-journal-verify.json" && echo team-journal-verify.json
  change_breakglass_from "$(change_entries)" "$(date +%s)" 48 | jq --argjson s "$s" 'map(select(.at >= $s or .open))' \
    | { if declare -F af_mask >/dev/null; then af_mask; else cat; fi; } | compliance_write "$d/breakglass.json" && echo breakglass.json
  change_tickets_from "$(change_since "$days")" | jq . | compliance_write "$d/tickets.json" && echo tickets.json
  change_rollbacks_from "$s" < "$(f="$(journal_all_file 2>/dev/null)"; [ -s "$f" ] && echo "$f" || echo /dev/null)" | jq . | compliance_write "$d/rollbacks.json" && echo rollbacks.json
  # Each of these is its own command; one that is missing or has nothing to read leaves its file out.
  change_evidence_one "$d/freeze-breaches.json" freeze-breaches --days "$days" --json --exit-zero
  change_evidence_one "$d/access-review.json" keys review --json --exit-zero
  change_evidence_one "$d/audit.json" audit list --days "$days" --json
  change_evidence_one "$d/audit-imports.json" audit imports --json
}

# change_rollbacks_from <since epoch>: stdin the journal; the rollbacks since then, each with the deploy it undid (the last
# "live" of the project before it) and the minutes between them: how long the bad version was out. Pure.
change_rollbacks_from() {
  jq -cRs --argjson s "$1" 'def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    [split("\n")[] | fromjson? | select(type == "object") | . + {t:ts} | select(.t != null)] | sort_by(.t) as $all
    | [$all[] | select(.result == "rollback" and .t >= $s) | . as $r
       | ([$all[] | select(.result == "live" and .name == $r.name and .t < $r.t)] | last) as $l
       | {at:$r.at, project:($r.name // ""), platform:($r.platform // ""), undid:($l.at // null),
          minutesOut:(if $l then (($r.t - $l.t) / 60 | floor) else null end)}]'
}

change_evidence_one() {   # change_evidence_one <file> <deploys arguments...>: the JSON it prints, into the file
  local f="$1" out; shift
  out="$("$SELF" "$@" 2>/dev/null)" && jq -e . >/dev/null 2>&1 <<<"$out" || return 0
  jq . <<<"$out" | compliance_write "$f" && echo "${f##*/}"
}

x_change_main() {
  local sub="${1:-}"; [ "$#" = 0 ] || shift
  case "$sub" in
    verify) journal_verify_main "$TEAM_JOURNAL" ;;
    breakglass) change_breakglass "$@" ;;
    ack) change_ack "$@" ;;
    sod) change_sod "$@" ;;
    tickets) change_tickets "$@" ;;
    *) die_usage "Usage: deploys change verify | breakglass [--hours 48] [--all] | ack <id> \"note\" | sod [--days 90] | tickets [--days 90]  (each with --json)" ;;
  esac
}
