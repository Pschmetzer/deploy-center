# shellcheck shell=bash
# lib/x-audit.sh — `deploys audit`: one view of who did what, from this Mac's journal, the team journal and the audit logs
# of iPhones (ios/App/AuditLog.swift writes them in the journal's format, with the same hash chain).
#
#   deploys audit verify <file> [--json]       the hash chain of a journal or an iPhone audit log (as `journal verify`)
#   deploys audit import <file>                 keep a log here: an iPhone audit log, a Mac's journal or team journal, or
#                                               the file of export --logs (chains must hold; a log seen before is not added
#                                               twice, a longer copy of it replaces the shorter one)
#   deploys audit imports [--json]              the imported logs
#   deploys audit list [--days 30 | --since <date>] [--until <date>] [--by <login>] [--project <p>] [--action a,b]
#                      [--source mac|iphone|team|ci|...] [--json|--csv|--ecs]
#   deploys audit summary [--month YYYY-MM] [--json]   counts per action and source, refusals and --force deploys
#   deploys audit gaps [--days 30 | --since <date>] [--until <date>] [--project <p>] [--json] [--exit-zero]
#                                               production deploys of projects that need approvals (deploy-center.json
#                                               "approvals") with no approval near them in the team journal. The deploys
#                                               come from the journals and from each host (its last 100), so those
#                                               started in a dashboard or on another Mac count too. A --force is listed
#                                               apart (deliberate, with its reason). Exit 1 when there is a gap, 3 when
#                                               there is none but a host could not be read for the whole period.
#   deploys audit approvals [--days 90] [--names] [--json|--csv]
#                                               approvals from the team journal: per project how many and how long the
#                                               wait was (from the first "Waiting for approval" of a commit in the journal
#                                               to its approval), and how many each person gave (numbered unless --names);
#                                               --csv lists each approval, for an auditor
#   deploys audit retention [--days 365] [--json] [--prune --yes]
#                                               the imported logs by the age of their newest entry; --prune --yes deletes
#                                               the ones older than --days (the same period as the team's journal policy)
#   deploys audit export --from <date> --to <date> [--project <p>]   CSV for an auditor, after # lines naming the period
#   deploys audit export --logs [--out <file>]  this Mac's journal and team journal in one file, for `import` elsewhere
#
# An entry: {at, source, by, project, platform, action, outcome, detail, origin}. action: deploy, rollback, cancel,
# refused, approval, force, key, settings, note … (the iPhone's event code says more: `event`). --csv puts a ' before a
# field that would start a formula; --ecs writes one JSON line per entry with Elastic Common Schema names, for a SIEM.
# Imported logs live in <config>/audit (folder 0700, files 0600). Nothing is deployed and the journal is not changed.
# Sourced by deploys; uses CONFIG_DIR, TEAM_JOURNAL, journal_file, journal_verify_main, af_mask, atomic_write, die,
# die_usage, json, file_lock, file_unlock, team_effective, SELF (history).
# x-command: audit | one view of who did what: this Mac's journal, the team journal and imported logs (iPhones, other Macs); verify, import, list (filters, CSV, ECS), summary | deploys audit verify <file> | import <file> | imports | list [--days 30] [--since <date>] [--by <login>] [--project <p>] [--action a,b] [--source <s>] [--json|--csv|--ecs] | summary [--month YYYY-MM] | gaps [--days 30] [--project <p>] [--exit-zero] | approvals [--days 90] [--names] [--csv] | retention [--days 365] [--prune --yes] | export --from <date> --to <date> [--project <p>] / --logs [--out <file>]

audit_dir() { echo "$CONFIG_DIR/audit"; }
audit_lines() { grep -c '' "$1" 2>/dev/null || echo 0; }   # also counts a last line without a newline
audit_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# The jq that turns one source's lines into entries. $origin: mac (the journal), team, or an imported log (audit/<id>):
# an iPhone's lines name source "iphone", another Mac's journal does not, and team journal lines have a kind.
AUDIT_NORM_JQ='
  def ts: (.at // "" | if type == "number" then . else tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null end);
  def jaction: (.event // "") as $e
    | if $e != "" then ({"deploy.started":"deploy","rollback.started":"rollback","deploy.cancelled":"cancel","deploy.verified":"verify","policy.refused":"refused",
                        "key.added":"key","key.removed":"key","key.checked":"key","key.replaced":"key","key.rewritten":"key","key.suspected":"key","access.reviewed":"review",
                        "identity.changed":"key","access.lost":"key","settings.imported":"settings","settings.exported":"settings",
                        "managed.changed":"settings","lock.changed":"settings","unlock.failed":"unlock","audit.exported":"export",
                        "role.changed":"settings","deploy.breakglass":"force",
                        "incident.started":"incident","incident.ended":"incident",
                        "deploy.followup":"followup","data.deleted":"delete","deploy.unclear":"deploy","deploy.clarified":"deploy","account.relabeled":"settings",
                        "chain.restarted":"chain","app.updated":"update","team.loaded":"settings","observer.changed":"settings","autodeploy.on":"settings",
                        "approval.seen":"approval","mac.paired":"settings","diagnostics.exported":"export"}[$e] // "note")
      else ({"live":"deploy","preview":"deploy","forced":"deploy","failed":"deploy","rollback":"rollback","cancelled":"cancel","skipped":"refused",
             "shed":"refused","locked":"lock","unlocked":"lock","ack":"note","note":"note"}[if (.platform | IN("cli", "claude", "disk")) and .result == "live" then "" else .result // "" end]
            // (if (.result // "") == "other" and ((.detail // "") | tostring | test("^Started")) then "deploy" else "other" end)) end;
  def entry($origin):
    if $origin == "team" or (has("kind") and (.at | type) == "number") then
      {t: ts, source:"team", by:(.by // ""), project:(.project // ""), platform:(.platform // ""),
       sha:(.sha // "" | tostring), action:(if .kind == "forced" then "force" elif .kind == "approved" then "approval" else (.kind // "other") end),
       outcome:(.kind // ""), detail:(.reason // .note // (if .approvals then "approvals: \([.approvals[]? | .user // empty] | join(", "))" else "" end)),
       event:"", origin:(if $origin == "team" then "team-journal" else $origin end)}
    else
      {t: ts, source:(.source // "mac"), by:(.by // ""), project:(.name // ""),
       platform:(.platform // ""), action:jaction, outcome:(.result // ""), detail:(.detail // ""), event:(.event // ""), origin:$origin, sha:(.sha // "" | tostring)}
    end | if .sha == "" then del(.sha) else . end;
  [ split("\n")[] | fromjson? | select(type == "object") | entry($origin) | select(.t != null) ]'

audit_entries() {   # all entries as one JSON array, oldest first
  local jf f tmp; jf="$(journal_all_file)"; tmp="$(mktemp)"
  { if [ -s "$jf" ]; then jq -cRs --arg origin mac "$AUDIT_NORM_JQ" "$jf"; else echo '[]'; fi
    if [ -s "$TEAM_JOURNAL" ]; then jq -cRs --arg origin team "$AUDIT_NORM_JQ" "$TEAM_JOURNAL"; else echo '[]'; fi
    for f in "$(audit_dir)"/*.jsonl; do [ -s "$f" ] || continue; jq -cRs --arg origin "audit/${f##*/}" "$AUDIT_NORM_JQ" "$f"; done
  } > "$tmp" 2>/dev/null
  # An entry two logs hold (your own export imported back, or two exports that overlap) counts once.
  jq -cs 'add // [] | group_by(del(.origin)) | map(group_by(.origin) | max_by(length)[]) | sort_by(.t)
          | map(. + {at:(.t | todate)})' "$tmp"; rm -f "$tmp"
}

# audit_all team|journal: the lines of this Mac's team journal (or journal) and of that kind in the imported logs, each once.
audit_all() {
  local own f files=()
  if [ "$1" = team ]; then own="$TEAM_JOURNAL"; else own="$(journal_all_file)"; fi  # with the monthly archives
  [ ! -s "$own" ] || files+=("$own")
  for f in "$(audit_dir)"/*.jsonl; do [ ! -s "$f" ] || files+=("$f"); done
  [ "${#files[@]}" -gt 0 ] || return 0
  awk '!seen[$0]++' "${files[@]}" | jq -rR --arg k "$1" '. as $l | fromjson? | select(type == "object")
    | select((has("kind") and (.at | type) == "number") == ($k == "team")) | $l'
}

audit_verify() {
  local f="${1:-}"; [ -n "$f" ] || die_usage "Usage: deploys audit verify <file> [--json]"
  [ -f "$f" ] || die "No file $f"
  journal_verify_main "$f"
}

audit_import() {
  local f="${1:-}" n
  [ -n "$f" ] || die_usage "Usage: deploys audit import <file>"
  [ -s "$f" ] || die "No audit log at $f (or it is empty)"
  case "$(head -n 1 "$f")" in '{"kind":"deploy-center-audit-bundle"'*) audit_import_bundle "$f"; return ;; esac
  n="$(audit_check "$f" "$f")" || exit 1
  audit_keep "$f" "$n"
}

# The file of `export --logs`: a header line naming each log and its length, then the log's lines as written. Every log is
# checked before the first is kept.
audit_import_bundle() {
  local f="$1" t part name want n i kept=0
  t="$(mktemp -d)"; trap_fn exit_rmrf "$t"
  awk -v d="$t" 'index($0, "{\"kind\":\"deploy-center-audit-bundle\"") == 1 { print > (d "/" ++i ".head"); next }
                 { print > (d "/" i ".log") }' "$f" || die "$f could not be read"
  i=1
  while [ -s "$t/$i.head" ]; do
    part="$t/$i.log"
    name="$(jq -r '.log // "log"' "$t/$i.head" 2>/dev/null)"; want="$(jq -r '.lines // 0' "$t/$i.head" 2>/dev/null)"
    [ -s "$part" ] && [ "$(audit_lines "$part")" -eq "${want:-0}" ] 2>/dev/null \
      || die "The $name in $f is not the $want lines its header names: cut off or changed. Nothing was imported."
    n="$(audit_check "$part" "the $name in $f")" || exit 1
    echo "$n" > "$t/$i.n"; i=$((i + 1))
  done
  i=1
  while [ -s "$t/$i.head" ]; do audit_keep "$t/$i.log" "$(cat "$t/$i.n")" || kept=1; i=$((i + 1)); done
  return "$kept"
}

# audit_check <file> <name>: the number of entries, when the file is a log whose chain holds and that holds no key.
audit_check() {
  local f="$1" as="$2" n bad have texts
  n="$(jq -Rs '[split("\n")[] | select(length > 0)] | length' "$f")" || die "$as could not be read"
  [ "$n" -gt 0 ] || die "$as holds no entries (only empty lines). Nothing was imported."
  bad="$(jq -Rsr 'split("\n") | to_entries[] | select(.value | length > 0) | (try (.value | fromjson) catch null) as $o
    | select(($o | type) != "object" or (($o.at // "") == "")) | .key + 1' "$f" | head -n 1)"
  [ -z "$bad" ] || die "$as is no journal or audit log: line $bad is no entry. Nothing was imported."
  json=1 journal_verify_main "$f" >/dev/null || die "The chain of $as does not hold (deploys audit verify). Nothing was imported."
  # The phone masks what it writes; a line that still looks like a key is not kept here.
  # Its texts (detail, name, by) one a line, as the masking reads them: the hashes and codes around them are no secret.
  texts="$(jq -r '[.detail, .name, .by, .reason, .note] | map(select(type == "string" and length > 0) | gsub("[\r\n]+"; " ")) | .[]' "$f")"
  have="$(printf '%s\n' "$texts" | af_mask 2>/dev/null)" || die "Masking is not available here (perl), so the log was not checked for keys. Nothing was imported."
  [ "$have" = "$texts" ] || die "A line of $as looks like it holds a key or a password. Nothing was imported."
  echo "$n"
}

audit_keep() {   # audit_keep <checked file> <entries>
  local f="$1" n="$2" d first id dest
  first="$(head -n 1 "$f")"; id="$(printf '%s\n' "$first" | audit_sha | cut -c1-16)"
  d="$(audit_dir)"; ( umask 077; mkdir -p "$d" ) || die "Could not make $d"; chmod 700 "$d" 2>/dev/null || true
  dest="$d/$id.jsonl"
  # Two imports of the same log at once: the check and the write under one lock, or the second could overwrite the first.
  file_lock "$dest" || die "${dest##*/} is busy: another import is writing it. Try again in a moment; nothing was imported."
  local rc=0; audit_store "$f" "$dest" "$n" || rc=$?
  file_unlock "$dest"; return "$rc"
}

audit_store() {   # audit_store <file> <dest> <entries>: under the lock of <dest>
  local f="$1" dest="$2" n="$3"
  if [ -f "$dest" ]; then
    local old new; old="$(audit_lines "$dest")"; new="$(audit_lines "$f")"
    if cmp -s "$f" "$dest"; then echo "Already imported ($n entries): $dest"; return 0; fi
    # The same log, grown: the kept copy must be its beginning, or it is another log that starts the same way.
    if [ "$new" -gt "$old" ] && [ "$(head -n "$old" "$f")" = "$(cat "$dest")" ]; then
      ( umask 077; atomic_write "$dest" < "$f" ) || { echo "Error: could not write $dest" >&2; return 1; }
      echo "Updated: $((new - old)) new entries, $new in all: $dest"; return 0
    fi
    if [ "$new" -le "$old" ] && [ "$(head -n "$new" "$dest")" = "$(cat "$f")" ]; then echo "Already imported (the copy here is longer): $dest"; return 0; fi
    echo "Error: a different log with the same first line is already imported ($dest). Nothing was imported." >&2; return 1
  fi
  ( umask 077; atomic_write "$dest" < "$f" ) || { echo "Error: could not write $dest" >&2; return 1; }
  chmod 600 "$dest" 2>/dev/null || true
  echo "Imported $n entries: $dest"
}

audit_imports() {
  local d f rows="" n first last dev
  d="$(audit_dir)"
  for f in "$d"/*.jsonl; do
    [ -s "$f" ] || continue
    n="$(audit_lines "$f")"; first="$(head -n 1 "$f" | jq -r '.at // "" | if type == "number" then todate else . end' 2>/dev/null)"
    last="$(tail -n 1 "$f" | jq -r '.at // "" | if type == "number" then todate else . end' 2>/dev/null)"
    # The phones a log came from (the anonymous device hash each line carries, ios/App/AuditLog.swift), 1279.
    dev="$(jq -Rsc '[split("\n")[] | fromjson? | select(type == "object") | .device // empty | tostring] | unique' "$f" 2>/dev/null)" || dev='[]'
    rows="$rows$(jq -nc --arg f "${f##*/}" --argjson n "$n" --arg a "$first" --arg b "$last" --argjson d "${dev:-[]}" '{file:$f, entries:$n, from:$a, to:$b, devices:$d}')"$'\n'
  done
  if [ "${json:-0}" = 1 ]; then printf '%s' "$rows" | jq -cs '.'
  elif [ -z "$rows" ]; then echo "No audit log imported yet (deploys audit import <file>)."
  else printf '%s' "$rows" | jq -r '"\(.file)  \(.entries) entries  \(.from) … \(.to)\(if (.devices | length) > 0 then "  device " + (.devices | join(", ")) else "" end)"'
       printf '%s' "$rows" | jq -rs '[.[].devices[]] | unique | if length > 0 then "\(length) device(s): \(join(", "))" else empty end'; fi
}

# audit_retention_from <imports JSON> <now> <days>: each import with ageDays (from its newest entry) and old. Pure.
audit_retention_from() {
  jq -c --argjson now "$2" --argjson d "$3" 'map(. + {ageDays:((.to | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null) as $t
    | if $t == null then null else (($now - $t) / 86400 | floor) end)} | . + {old:(.ageDays != null and .ageDays > $d)})' <<<"$1"
}

audit_retention() {
  local days=365 prune="" yes="" out f n=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --prune) prune=1 ;;
      --yes) yes=1 ;;
      *) die_usage "Usage: deploys audit retention [--days 365] [--json] [--prune --yes]" ;;
    esac
    shift
  done
  out="$(audit_retention_from "$(json=1 audit_imports)" "$(date +%s)" "$days")"
  if [ -n "$prune" ]; then
    [ -n "$yes" ] || die_usage "--prune deletes imported logs: add --yes (deploys audit retention lists them first)"
    for f in $(jq -r '.[] | select(.old) | .file' <<<"$out"); do
      case "$f" in */*|..*) continue ;; esac
      rm -f "$(audit_dir)/$f" && n=$((n + 1)) && echo "Deleted $f"
    done
    echo "Deleted $n imported log(s) older than $days day(s) from $(audit_dir)."
    return 0
  fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r --argjson d "$days" 'if length == 0 then "No audit log imported yet (deploys audit import <file>)." else
    (.[] | "\(.file)  \(.entries) entries  newest \(.to)  \(if .ageDays == null then "age unknown" else "\(.ageDays) day(s)" end)\(if .old then "  OLDER THAN \($d) DAYS" else "" end)"),
    (if any(.old) then "Delete the old ones: deploys audit retention --days \($d) --prune --yes" else empty end) end' <<<"$out"
}

# The texts of the journals as they leave in a list or an export: a key someone typed into a --force reason is masked.
# Only the decoded detail goes through af_mask, one line per entry (so who did it stays as it is and the JSON stays whole);
# a private key block is replaced here first, as af_mask would drop the lines after its start.
audit_masked() {
  local tmp mf m n; tmp="$(mktemp)"; mf="$(mktemp)"
  jq -c 'map(.detail |= (tostring | gsub("[\r\n]+"; " ")
                         | if test("-----BEGIN [A-Z0-9 ]*PRIVATE KEY") then "[masked private key]" else .[0:3900] end))' > "$tmp"
  # A closing "." keeps empty details at the end: $(...) would drop their newlines and the count would not match.
  m="$( { jq -r '.[].detail' "$tmp"; echo .; } | af_mask)" || { rm -f "$tmp" "$mf"; die "Masking is not available here (perl), so nothing is listed."; }
  m="${m%.}"; m="${m%$'\n'}"
  n="$(jq length "$tmp")"
  if [ "$n" = 0 ]; then echo '[]'
  # One entry with no detail leaves "": split makes no line of that, so it is one empty line here.
  else printf '%s' "$m" > "$mf"
       # The masked texts go in by file: as one argument they hit "Argument list too long" at about 1 MB of details.
       jq -c --rawfile m "$mf" '(if $m == "" then [""] else $m | split("\n") end) as $d | if ($d | length) != length then error("masking changed the number of lines")
         else to_entries | map(.value + {detail: ($d[.key] | .[0:1000])}) end' "$tmp" \
         || { rm -f "$tmp" "$mf"; die "The details could not be masked, so nothing is listed."; }
  fi
  rm -f "$tmp" "$mf"
}

# audit_range <days> <since> <until>: "from to" in seconds (--days back from now, or from --since; --until ends the day).
audit_range() {
  local days="$1" since="$2" until_="$3" now from to
  case "$days" in ''|*[!0-9]*) die_usage "--days takes a whole number of days" ;; esac
  days=$((10#$days))   # 08 is eight days, not a bad octal number
  now="$(date +%s)"; from=$((now - days * 86400)); to="$now"
  if [ -n "$since" ]; then from="$(jq -nr --arg d "$since" '($d + "T00:00:00Z") | try fromdateiso8601 catch "bad"')"; [ "$from" != bad ] || die_usage "--since takes a date (YYYY-MM-DD)"; to=4102444800; fi
  if [ -n "$until_" ]; then to="$(jq -nr --arg d "$until_" '($d + "T23:59:59Z") | try fromdateiso8601 catch "bad"')"; [ "$to" != bad ] || die_usage "--until takes a date (YYYY-MM-DD)"; fi
  echo "$from $to"
}

audit_list() {
  local days=30 since="" until_="" by="" project="" action="" source="" fmt=text from to r
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; days="$2"; shift ;;
      --since) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; since="$2"; shift ;;
      --until) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; until_="$2"; shift ;;
      --by) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; by="$2"; shift ;;
      --project) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; project="$2"; shift ;;
      --action) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; action="$2"; shift ;;
      --source) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; source="$2"; shift ;;
      --csv) fmt=csv ;;
      --ecs) fmt=ecs ;;
      *) die_usage "Usage: deploys audit list [--days 30 | --since <date>] [--until <date>] [--by <login>] [--project <p>] [--action a,b] [--source <s>] [--json|--csv|--ecs]" ;;
    esac
    shift
  done
  local a; for a in ${action//,/ }; do
    case "$a" in deploy|rollback|cancel|verify|refused|key|review|settings|unlock|lock|export|force|approval|incident|followup|delete|chain|update|note|other|ack|asked|hotfix|revert) ;;
      *) die_usage "Unknown --action $a. Known: deploy, rollback, cancel, verify, refused, force, approval, followup, incident, key, review, settings, lock, unlock, export, delete, chain, update, note, other, ack, asked, hotfix, revert" ;; esac
  done
  r="$(audit_range "$days" "$since" "$until_")" || exit 2; read -r from to <<<"$r"
  [ "${json:-0}" != 1 ] || fmt=json
  audit_entries | jq -c --argjson from "$from" --argjson to "$to" --arg by "$by" --arg p "$project" --arg a "$action" --arg s "$source" '
    map(select(.t >= $from and .t <= $to)
        | select($by == "" or .by == $by) | select($p == "" or .project == $p)
        | select($a == "" or (.action as $x | $a | split(",") | index($x)))
        | select($s == "" or .source == $s) | del(.t))' \
  | audit_masked \
  | case "$fmt" in
      json) cat ;;
      csv) jq -r 'def f: tostring | gsub("[\r\n]+"; " ") | (if test("^[=+@\t\r-]") then "\u0027" + . else . end) | "\"" + gsub("\""; "\"\"") + "\"";
                  "at,source,by,project,platform,action,outcome,event,detail,origin",
                  (.[] | [.at, .source, .by, .project, .platform, .action, .outcome, .event, .detail, .origin] | map(f) | join(","))' ;;
      ecs) jq -c '.[] | {"@timestamp":.at, event:{action:.action, outcome:(if .outcome == "failed" then "failure" elif (.outcome | IN("live", "preview", "forced", "approved")) then "success" else null end), dataset:"deploycenter.audit", code:(if .event == "" then null else .event end)},
                        user:{name:(if .by == "" then null else .by end)}, service:{name:(if .project == "" then null else .project end)},
                        labels:{platform:.platform, source:.source, origin:.origin, result:(if .outcome == "" then null else .outcome end)}, message:.detail} | del(..|nulls)' ;;
      *) jq -r 'if length == 0 then "Nothing in that time." else
                (.[] | "\(.at)  \(.source | . + (" " * ([6 - length, 1] | max)))\(.action | . + (" " * ([9 - length, 1] | max)))\(if .project != "" then .project + "  " else "" end)\(if .by != "" then "by " + .by + "  " else "" end)\(.detail | gsub("[\r\n]+"; " ") | .[0:120])"),
                "\(length) entr\(if length == 1 then "y" else "ies" end)." end' ;;
    esac
}

audit_summary() {
  local month="" from to
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --month) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; month="$2"; shift ;;
      *) die_usage "Usage: deploys audit summary [--month YYYY-MM] [--json]" ;;
    esac
    shift
  done
  [ -n "$month" ] || month="$(date -u +%Y-%m)"
  from="$(jq -nr --arg m "$month" '($m + "-01T00:00:00Z") | try fromdateiso8601 catch "bad"')"
  [ "$from" != bad ] && [[ "$month" =~ ^[0-9]{4}-[0-9]{2}$ ]] || die_usage "--month takes YYYY-MM"
  to="$(jq -nr --argjson f "$from" '$f + 32 * 86400 | strftime("%Y-%m") + "-01T00:00:00Z" | fromdateiso8601')"
  audit_entries | jq -c --argjson from "$from" --argjson to "$to" --arg m "$month" '
    map(select(.t >= $from and .t < $to)) as $e
    | {month:$m, entries:($e | length),
       byAction:($e | group_by(.action) | map({key:.[0].action, value:length}) | from_entries),
       bySource:($e | group_by(.source) | map({key:.[0].source, value:length}) | from_entries),
       refused:($e | map(select(.action == "refused")) | length),
       forced:($e | map(select(.action == "force" or .outcome == "forced")) | length),
       people:($e | map(.by) | map(select(. != "")) | unique)}' \
  | if [ "${json:-0}" = 1 ]; then cat; else jq -r '
      "Audit \(.month): \(.entries) entr\(if .entries == 1 then "y" else "ies" end)",
      "  by action: \(.byAction | to_entries | map("\(.key) \(.value)") | join(", ") | if . == "" then "none" else . end)",
      "  by source: \(.bySource | to_entries | map("\(.key) \(.value)") | join(", ") | if . == "" then "none" else . end)",
      "  refused: \(.refused), forced: \(.forced), people: \(.people | length)"'; fi
}

# The same rule as `deploys compliance` (change.unapproved): an approval or a --force of the project in the team journal
# from 15 minutes before a deploy to 5 minutes after it counts (when both name a commit, only for that commit). iPhone logs count once imported (deploys audit import).
# The app has the same rule in ios/App/ApprovalGaps.swift.
# Whether a team journal mark (its time and commit) counts for a deploy (its time and commit): 15 minutes before to 5
# after it, and the same commit when both name one (short or long). Shared with deploys compliance (lib/x-compliance.sh).
AUDIT_NEAR_JQ='def near($mt; $ms; $dt; $ds): $mt >= ($dt - 900) and $mt <= ($dt + 300)
  and (($ms // "" | tostring | ascii_downcase) as $m | ($ds // "" | tostring | ascii_downcase) as $d
       | $m == "" or $d == "" or ($d | startswith($m)) or ($m | startswith($d)));'

# What a host knows of a project's deploys (dashboard, other Macs and auto-deploy too). Its own call, for the tests.
audit_host_history() { "$SELF" history "$1" 100 --json </dev/null; }

# audit_host_entries <history JSON> <project>: the production deploys in it that did not fail, as audit entries. Pure.
# Hosts name the target "target" (Vercel), "env" (Cloudflare, Coolify) or, on Netlify, the trigger's context.
# Anything but one list (an empty answer) fails: that is "not read", never "no deploys".
audit_host_entries() {
  jq -cs --arg p "$2" 'if length != 1 or (.[0] | type) != "array" then error("no history") else .[0] end
    | map(select(.at != null
      and ((.target // .env // (if .platform == "netlify" then .trigger else null end) // "production") == "production")
      and ((.state // "") | test("fail|error|cancel|skip|abort|reject"; "i") | not)
      and ((.trigger // "") | IN("rollback", "config", "addon", "restart") | not))
    | {t:.at, at:(.at | todate), source:"host", by:(.by // ""), project:$p, platform, sha:(.commit // ""), action:"deploy",
       outcome:(.state // ""), detail:"", event:"", origin:"host"})' <<<"$1"
}

audit_gaps() {
  local days=30 since="" until_="" project="" zero=0 from to r eff need out p raw h old host="" unread=() partial=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; days="$2"; shift ;;
      --since) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; since="$2"; shift ;;
      --until) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; until_="$2"; shift ;;
      --project) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; project="$2"; shift ;;
      --exit-zero) zero=1 ;;
      *) die_usage "Usage: deploys audit gaps [--days 30 | --since <date>] [--until <date>] [--project <p>] [--json] [--exit-zero]" ;;
    esac
    shift
  done
  r="$(audit_range "$days" "$since" "$until_")" || exit 2; read -r from to <<<"$r"
  # Rules that cannot be read are no "no project needs approvals": say so instead.
  eff="$(DEPLOYS_NO_GITHUB=1 team_effective 2>/dev/null)" || die "The team rules could not be read (deploys team show), so no gaps are listed."
  [ -n "$eff" ] || eff='{}'
  need="$(jq -c '[(.projects // {}) | to_entries[] | select((.value.ignored.value // false) != true)
                  | {key, value:((.value.approvals.value // 0) | tonumber? // 0)} | select(.value >= 1)] | from_entries' <<<"$eff" 2>/dev/null)" && [ -n "$need" ] || die "The team rules could not be read (deploys team show), so no gaps are listed."
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if raw="$(audit_host_history "$p" 2>/dev/null)" && h="$(audit_host_entries "$raw" "$p" 2>/dev/null)"; then
      host="$host$h"$'\n'
      # A full page whose oldest deploy is younger than the start of the period: what came before was not seen.
      old="$(jq -r --argjson from "$from" 'select(length >= 100) | ([.[].at | numbers] | min) | select(. != null and . > $from) | todate[0:10]' <<<"$raw")" || old=""
      [ -z "$old" ] || partial+=("$p"$'\t'"$old")
    else unread+=("$p"); fi
  done < <(jq -r --arg p "$project" 'keys[] | select($p == "" or . == $p)' <<<"$need")
  out="$(audit_entries | jq -c --argjson from "$from" --argjson to "$to" --arg p "$project" --argjson need "$need" --slurpfile host <(printf '%s' "$host") "$AUDIT_NEAR_JQ"'
    def ran: .action == "deploy" and ((.outcome | IN("preview", "failed", "cancelled", "skipped")) | not);
    [ .[] | select(.source == "team" and (.action == "approval" or .action == "force")) ] as $marks
    # One deploy can leave several lines in the journals (Started, then --force or live): lines of one project and commit
    # within two hours, each with another result, are one deploy and take one host deploy between them. One that failed
    # or was cancelled takes none: the host deploy of it is left out already.
    # A rollback takes a host deploy only when it names the commit: one without it must not hide the deploy it rolled back.
    | (reduce (.[] | select(.source != "team" and $need[.project] != null and .t >= $from - 9000 and .t <= $to + 7200
            and (((.action == "deploy" or .action == "cancel") and .outcome != "preview" and .outcome != "skipped")
                 or (.action == "rollback" and (.sha // "") != "")))) as $j ([];
          . as $g
          | ([ range(0; length) | . as $i | $g[$i] as $x
               | select($x.project == $j.project and ($j.t - $x.t) <= 7200 and near($x.t; $x.sha; $x.t; $j.sha)
                        and ($x.results | index($j.outcome) | not)) | $i ] | last) as $i
          | if $i == null then . + [{project:$j.project, t:$j.t, sha:$j.sha, results:[$j.outcome]}]
            else .[$i].results += [$j.outcome] | .[$i].sha //= $j.sha end)
       | map(select(.results | any(. == "failed" or . == "cancelled") | not))) as $journaled
    # Such a deploy is the host deploy nearest to it (journals write when it started or when it was done).
    # near() with the host time on both sides asks only for the same commit.
    | (reduce $journaled[] as $j (($host | add) // []; . as $h
         | ([ range(0; length) | . as $i | $h[$i] as $x
              | select($x.project == $j.project and $j.t >= ($x.t - 900) and $j.t <= ($x.t + 7200)
                       and near($x.t; $j.sha; $x.t; $x.sha)) | $i ] | min_by(($h[.].t - $j.t) | fabs)) as $i
         | if $i == null then . else del(.[$i]) end)) as $elsewhere
    | [ (.[] | select(.source != "team" and ran)), $elsewhere[]
        | select(.t >= $from and .t <= $to and $need[.project] != null and ($p == "" or .project == $p)) ] | sort_by(.t)
    | . as $deploys
    | [ $deploys[] | . as $d
        | [ $marks[] | select(.project == $d.project and near(.t; .sha; $d.t; $d.sha)) ] as $near
        | if any($near[]; .action == "approval") then empty
          else ([$near[] | select(.action == "force")] | first) as $f
               | {at, source, by, project, platform, origin, event, need:$need[.project]}
                 + (if $f then {kind:"forced", detail:$f.detail, forcedBy:$f.by} else {kind:"gap", detail:""} end)
          end ] as $rows
    | {from:($from | todate), to:([$to, now | floor] | min | todate), projects:($need | keys), checked:($deploys | length),
       gaps:($rows | map(select(.kind == "gap")) | length), forced:($rows | map(select(.kind == "forced")) | length), rows:$rows}')" \
    || die "The audit entries could not be read, so no gaps are listed."
  out="$(jq -c --argjson r "$(jq -c .rows <<<"$out" | audit_masked)" \
      --argjson u "$(printf '%s\n' ${unread[@]+"${unread[@]}"} | jq -Rnc '[inputs | select(. != "")]')" \
      --argjson s "$(printf '%s\n' ${partial[@]+"${partial[@]}"} | jq -Rnc '[inputs | select(. != "") | split("\t") | {project:.[0], since:.[1]}]')" \
      '.rows = $r | .unread = $u | .partial = $s' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else jq -r '
      if (.projects | length) == 0 then "No project needs approvals (deploy-center.json \"approvals\"), so no deploy can be outside the rule."
      else "Production deploys of \(.projects | join(", ")) from \(.from[0:10]) to \(.to[0:10]): \(.checked) checked",
        (.rows[] | "  \(if .kind == "gap" then "NO APPROVAL" else "--force    " end)  \(.at)  \(.project)  \(.source)\(if .by != "" then "  by " + .by else "" end)\(if .kind == "forced" then "  (" + (.detail | .[0:100]) + ")" else "" end)"),
        "\(.gaps) without an approval, \(.forced) with --force (a reason in the team journal)."
        + (if .gaps > 0 then " A deploy without one was started past Deploy Center: in the host dashboard, on another Mac or from an iPhone whose log is not imported." else "" end),
        (.unread[] | "Could not read the host\u0027s deploys of \(.) (try: deploys history \(.)): only the journals were checked for it."),
        (.partial[] | "\(.project): the host lists its last 100 deploys, back to \(.since): before that only the journals were checked.") end' <<<"$out"
  fi
  [ "$zero" = 1 ] && return 0
  [ "$(jq .gaps <<<"$out")" = 0 ] || exit 1
  [ "$(jq '.unread + .partial | length' <<<"$out")" = 0 ] || exit 3
}

# The wait of an approval: from the first refusal "Waiting for approval: … for <sha>" of that project and commit in this Mac's
# journal to the team journal's `approved` line. An approval with no refusal before it (approved before anyone tried) has no
# wait and is not in the median. The app has the same rule in ios/App/ApprovalStats.swift.
audit_approvals() {
  local days=90 names=0 fmt=text now out tjf
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; days="$2"; shift ;;
      --names) names=1 ;;
      --csv) fmt=csv ;;
      *) die_usage "Usage: deploys audit approvals [--days 90] [--names] [--json|--csv]" ;;
    esac
    shift
  done
  case "$days" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac
  now="$(date +%s)"
  # line by line: one broken line must not make every deploy look unapproved.
  # The team journal goes in by file (--slurpfile): as an argument a big journal hits "Argument list too long".
  tjf="$(mktemp)"; audit_all team | jq -cRs '[split("\n")[] | fromjson?]' > "$tjf" 2>/dev/null || echo '[]' > "$tjf"
  out="$(audit_all journal | jq -cRs --argjson now "$now" --argjson days "$((10#$days))" --slurpfile tjs "$tjf" --argjson names "$names" '
    def ts: (.at // "" | if type == "number" then . else tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null end);
    def median: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else (.[length / 2 - 1] + .[length / 2]) / 2 end;
    ($now - $days * 86400) as $from
    | [ split("\n")[] | fromjson? | select(type == "object" and .result == "skipped") | . + {t: ts}
        | select(.t != null) | ((.detail // "") | tostring | capture("^Waiting for approval: .* for (?<sha>[0-9a-f]{7,40})")?) as $m
        | select($m != null) | {project:(.name // ""), sha:$m.sha, t} ] as $asked
    | [ $tjs[0][] | select(.kind == "approved" and (.at | type) == "number" and .at >= $from and .at <= $now) ] as $ok
    | [ $ok[] | . as $a
        | ([ $asked[] | select(.project == $a.project and .t <= $a.at and ((.sha | ascii_downcase) as $s | ($a.sha // "") | ascii_downcase | startswith($s))) ] | map(.t) | min) as $first
        | {at:($a.at | todate), project:($a.project // ""), sha:(($a.sha // "") | .[0:12]), by:($a.by // ""), need:($a.need // null),
           approvers:[ $a.approvals[]? | .user // empty ], waitMinutes:(if $first == null then null else (($a.at - $first) / 60 | floor) end)} ] as $rows
    | ([ $rows[].approvers[] ] | group_by(.) | map({login:.[0], count:length}) | sort_by(-.count, .login)) as $who
    | {days:$days, approvals:($rows | length),
       projects:($rows | group_by(.project) | map({project:.[0].project, approvals:length,
                 measured:(map(.waitMinutes | select(. != null)) | length),
                 medianWaitMinutes:(map(.waitMinutes | select(. != null)) | median),
                 maxWaitMinutes:(map(.waitMinutes | select(. != null)) | max)})),
       approvers:(if $names == 1 then $who else ($who | to_entries | map({login:"approver \(.key + 1)", count:.value.count})) end),
       rows:(if $names == 1 then $rows else
               ($who | to_entries | map({key:.value.login, value:"approver \(.key + 1)"}) | from_entries) as $alias
               | $rows | map(.approvers |= map($alias[.] // "approver") | .by = (if .by == "" then "" else "deployer" end)) end)}')" \
    || { rm -f "$tjf"; die "The journals could not be read, so no approval figures are shown."; }
  rm -f "$tjf"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  if [ "$fmt" = csv ]; then
    jq -r 'def f: tostring | gsub("[\r\n]+"; " ") | (if test("^[=+@\t\r-]") then "\u0027" + . else . end) | "\"" + gsub("\""; "\"\"") + "\"";
           "at,project,sha,by,need,approvers,wait_minutes",
           (.rows[] | [.at, .project, .sha, .by, (.need // ""), (.approvers | join(" ")), (.waitMinutes // "")] | map(f) | join(","))' <<<"$out"
    return 0
  fi
  jq -r 'if .approvals == 0 then "No approval in the team journal in the last \(.days) days." else
      "Approvals in the last \(.days) days: \(.approvals)",
      (.projects[] | "  \(.project): \(.approvals) approved\(if .medianWaitMinutes != null then ", median wait \(.medianWaitMinutes | floor) min, longest \(.maxWaitMinutes) min (\(.measured) measured)" else ", no wait measured" end)"),
      "By person: \(.approvers | map("\(.login) \(.count)") | join(", "))" end' <<<"$out"
}

# IDEEN-74 287: an export for an auditor: the CSV of `audit list`, after three # lines that say what it holds.
audit_export() {
  local from="" to="" project="" out="" logs="" body n
  local u="Usage: deploys audit export --from <YYYY-MM-DD> --to <YYYY-MM-DD> [--project <p>] [--out <file>] | export --logs [--out <file>]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --from|--to|--project|--out)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "$1 needs a value. $u"
        case "$1" in --from) from="$2" ;; --to) to="$2" ;; --out) out="$2" ;; *) project="$2" ;; esac; shift ;;
      --logs) logs=1 ;;
      *) die_usage "$u" ;;
    esac
    shift
  done
  if [ -n "$logs" ]; then [ -z "$from$to$project" ] || die_usage "$u"; audit_export_logs "$out"; return; fi
  [[ "$from" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && [[ "$to" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die_usage "$u"
  # A real day: 2026-02-30 would roll over to March and name a period the rows do not cover.
  local d; for d in "$from" "$to"; do
    [ "$(jq -nr --arg d "$d" 'try ($d + "T00:00:00Z" | fromdateiso8601 | strftime("%Y-%m-%d")) catch ""')" = "$d" ] || die_usage "$d is no calendar day (YYYY-MM-DD)"
  done
  [[ ! "$from" > "$to" ]] || die_usage "--from is after --to"
  body="$(json=0 audit_list --since "$from" --until "$to" ${project:+--project "$project"} --csv)" || exit 1
  n=$(( $(printf '%s\n' "$body" | grep -c '') - 1 ))
  if [ -n "$out" ]; then audit_private "$out"; audit_export_text > "$out" || die "Could not write $out"; echo "Wrote $out"
  else audit_export_text; fi
}

# Who did what: for this user only. chmod too, for a file that was there before.
audit_private() { ( umask 077; : > "$1" ) 2>/dev/null && chmod 600 "$1" || die "Could not write $1"; }

# export --logs: this Mac's journal and team journal, lines as written (their chains hold on their own), a header before
# each. Checked as `import` checks them, so nothing is handed over that would be refused there.
audit_export_logs() {
  local out="$1" t log f
  t="$(mktemp -d)"; trap_fn exit_rmrf "$t"
  : > "$t/all"
  for log in journal team-journal; do
    if [ "$log" = journal ]; then f="$(journal_file)"; else f="$TEAM_JOURNAL"; fi
    [ -s "$f" ] || continue
    awk 1 "$f" > "$t/$log" || die "$f could not be read"
    audit_check "$t/$log" "$f" >/dev/null || exit 1
    jq -nc --arg l "$log" --argjson n "$(audit_lines "$t/$log")" '{kind:"deploy-center-audit-bundle", log:$l, lines:$n}' >> "$t/all"
    cat "$t/$log" >> "$t/all"
  done
  [ -s "$t/all" ] || die "No journal and no team journal here yet: nothing to export."
  if [ -n "$out" ]; then audit_private "$out"; cat "$t/all" > "$out" || die "Could not write $out"; echo "Wrote $out"
  else cat "$t/all"; fi
}

audit_export_text() {   # uses from, to, project, n and body of audit_export
  printf '# Deploy Center audit export: %s to %s (UTC days, both included)%s\n' "$from" "$to" "${project:+, project $project}"
  printf '# %s entr%s from this Mac'"'"'s journal, the team journal and imported iPhone logs; made %s\n' "$n" "$([ "$n" = 1 ] && echo y || echo ies)" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf '# Check the chains with: deploys audit verify <file> (the journal and each iPhone log)\n'
  printf '%s\n' "$body"
}

x_audit_main() {
  local sub="${1:-list}"; [ "$#" = 0 ] || shift
  case "$sub" in
    verify) audit_verify "$@" ;;
    import) audit_import "$@" ;;
    imports) audit_imports ;;
    list) audit_list "$@" ;;
    summary) audit_summary "$@" ;;
    gaps) audit_gaps "$@" ;;
    export) audit_export "$@" ;;
    approvals) audit_approvals "$@" ;;
    retention) audit_retention "$@" ;;
    -*) audit_list "$sub" "$@" ;;
    *) die_usage "Usage: deploys audit verify <file> | import <file> | imports | list [filters] [--json|--csv|--ecs] | summary [--month YYYY-MM] | gaps [--days 30] [--project <p>] | approvals [--days 90] [--names] [--csv] | retention [--days 365] [--prune --yes] | export --from <date> --to <date> [--project <p>] [--out <file>] | export --logs [--out <file>]" ;;
  esac
}
