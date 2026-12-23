# shellcheck shell=bash
# lib/x-codexfindings.sh — what you decide about a single Codex finding, and how the scan is set up.
#
#   deploys codex mark <id>[,<id>...] not-a-bug|accepted|open [--why <text>]    your verdict; open takes any verdict back
#   deploys codex mark <id>[,<id>...] later <YYYY-MM-DD> [--why <text>]         not shown before that day
#   deploys codex note <id> [<text>]                                            a hint Claude gets with the finding; none: gone
#   deploys codex settings [--json]                                             model, effort, folders left out, checks
#   deploys codex set <key> <value> [--repo <name>]                             change one of them
#
#   deploys codex blame <id>                                                     the commit that last touched the line
#   deploys codex stats [--json]                                                found and fixed per day, hit rate, hot files
#   deploys codex night on [HH:MM]|off|status                                   scan, fix, cross-check every night, page in the morning
#
# The id of a finding comes from its repo, file and title (`codex open --json`), so it stays the same from scan to scan.
# Verdicts are kept next to those of `codex fix-all` in codex-fixall.json (by: "you"), notes in there as well; settings in
# codex-settings.json: {model, effort, skip: [folder], secondOpinion, review, standIn, proof, parallel, repos: {<path>: {model, effort, skip}}}.
# Sourced by deploys; uses lib/x-codex.sh, lib/x-codexfixall.sh, af_mask, atomic_write and job_lock_wait.

codex_settings_file() { echo "$CONFIG_DIR/codex-settings.json"; }
codex_settings() { { [ -s "$(codex_settings_file)" ] && jq -c 'objects' "$(codex_settings_file)" 2>/dev/null; } || echo '{}'; }
# codex_setting <key> [repo path]: the value for the repo, else the general one; nothing when unset.
codex_setting() { codex_settings | jq -r --arg k "$1" --arg r "${2:-}" '(.repos[$r][$k] // .[$k] // empty) | if type == "array" then .[] else . end'; }

codex_set() {
  local key="" val="" repo="" path="" use="Usage: deploys codex set model|effort|skip|secondOpinion|review|standIn|proof|parallel <value> [--repo <name>]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [ -n "${2:-}" ] || die_usage "$use"; repo="$2"; shift ;;
      *) if [ -z "$key" ]; then key="$1"; else val="$val${val:+ }$1"; fi ;;
    esac; shift
  done
  case "$key" in
    model) case "$val" in *[!A-Za-z0-9._-]*) die_usage "A model name has letters, digits, . _ -" ;; esac ;;
    effort) case "$val" in ''|low|medium|high|xhigh) ;; *) die_usage "effort is low, medium, high, xhigh or empty" ;; esac ;;
    skip) case "/$val/" in *"/../"*) die_usage "A folder inside the repo, without .." ;; esac ;;
    secondOpinion|review|standIn|proof) case "$val" in on|off) ;; *) die_usage "$key is on or off" ;; esac; [ -z "$repo" ] || die_usage "$key is for all repos" ;;
    parallel) case "$val" in 1|2|3|4) ;; *) die_usage "parallel is 1 to 4" ;; esac; [ -z "$repo" ] || die_usage "$key is for all repos" ;;
    *) die_usage "$use" ;;
  esac
  require_write "codex set"
  [ -z "$repo" ] || path="$(codex_only_path "$repo")" || die "No single repo is named that in deploys repos."
  json_keep "$(codex_settings_file)"
  codex_settings | jq -c --arg k "$key" --arg v "$val" --arg r "$path" '
    (if $k == "skip" then ($v | split(",") | map(gsub("^[ /]+|[ /]+$"; "")) | map(select(. != "")))
     elif $k == "parallel" then ($v | tonumber) elif $v == "on" then true elif $v == "off" then false else $v end) as $x
    | if $r == "" then .[$k] = $x else .repos[$r][$k] = $x end
    | walk(if type == "object" then with_entries(select(.value != "" and .value != [] and .value != {})) else . end)' \
    | atomic_write "$(codex_settings_file)" || die "The setting could not be saved."
  echo "Saved: $key ${val:-(default)}${repo:+ for $repo}."
}

# codex_marks <ids> : the findings (open, pending or settled) with these ids, as a JSON array.
codex_by_id() {
  codex_all_findings | jq -s -c --arg ids "$1" '($ids | split(",")) as $w | [.[] | .path as $p | .name as $n | .all[] | select(.id as $i | $w | index($i)) | . + {path: $p, repo: $n}]'
}

codex_mark() {
  local ids="${1:-}" what="${2:-}" until="" why="" use="Usage: deploys codex mark <id>[,<id>...] not-a-bug|accepted|open|later <YYYY-MM-DD> [--why <text>]" f n
  [ -n "$ids" ] && [ -n "$what" ] || die_usage "$use"
  shift 2
  case "$what" in
    later) until="${1:-}"; case "$until" in 20[0-9][0-9]-[01][0-9]-[0-3][0-9]) shift ;; *) die_usage "$use" ;; esac ;;
    not-a-bug|accepted|open) ;;
    *) die_usage "$use" ;;
  esac
  if [ "${1:-}" = --why ]; then why="${2:-}"; shift; [ "$#" = 0 ] || shift; fi
  [ "$#" = 0 ] || die_usage "$use"
  require_write "codex mark"
  f="$(codex_by_id "$ids")"; n="$(jq length <<<"$f")"
  [ "$n" -gt 0 ] || die "No finding has that id: deploys codex open"
  why="$(printf '%s' "$why" | af_mask | tr '\n' ' ' | cut -c1-300)"
  cfa_change 'reduce $f[] as $x (.; .items[$x.key] = (if $w == "open" then {note: .items[$x.key].note} else
      {path: $x.path, file: $x.file, title: $x.title, result: $w, reason: $why, at: $at, by: "you", note: .items[$x.key].note}
      + (if $u == "" then {} else {until: $u} end) end | with_entries(select(.value != null))))
    | .items |= with_entries(select(.value != {}))' \
    --argjson f "$f" --arg w "$what" --arg u "$until" --arg why "$why" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" || return 1
  echo "$n finding(s): $what${until:+ until $until}."
}

codex_note() {
  local id="${1:-}" text f
  [ -n "$id" ] || die_usage "Usage: deploys codex note <id> [<text>]"
  shift; text="$(printf '%s' "$*" | af_mask | tr '\n' ' ' | cut -c1-1000)"
  require_write "codex note"
  f="$(codex_by_id "$id")"; [ "$(jq length <<<"$f")" = 1 ] || die "No finding has that id: deploys codex open"
  cfa_change '.items[$f[0].key] = ((.items[$f[0].key] // {}) + {note: (if $t == "" then null else $t end)} | with_entries(select(.value != null)))
    | .items |= with_entries(select(.value != {}))' --argjson f "$f" --arg t "$text" || return 1
  echo "$([ -n "$text" ] && echo "Noted; Claude gets it with the finding." || echo "The note is gone.")"
}

codex_blame() {
  local f p; f="$(codex_one_finding "${1:-}")" || return 1; p="$(jq -r .path <<<"$f")"
  repos_git -C "$p" --literal-pathspecs blame -L "$(jq -r '"\(.line),\(.line)"' <<<"$f")" --porcelain "$(jq -r '.commit // "HEAD"' <<<"$f")" -- "$(jq -r .file <<<"$f")" 2>/dev/null \
    | awk 'NR == 1 { c = $1 } /^author / { a = substr($0, 8) } /^author-time / { t = $2 } /^summary / { s = substr($0, 9) } END { if (c == "") exit 1; print c "\t" t "\t" a "\t" s }' \
    | jq -Rc 'split("\t") | {commit: .[0], at: (.[1] | tonumber | todate), author: .[2], summary: .[3]}' \
    | { if [ "${json:-0}" = 1 ]; then cat; else jq -r '"\(.commit[0:10])  \(.at[0:10])  \(.author): \(.summary)"'; fi; } || die "The line could not be traced (the commit is not in the checkout any more)."
}

# Everything ever reported, once each, with what became of it. Verdicts are dated by the merge (fixed) or the decision.
codex_stats() {
  local f files=() out; [ "${1:-}" != --json ] || json=1
  for f in "$CONFIG_DIR"/codex/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*.json; do [ -s "$f" ] && files+=("$f"); done
  [ "${#files[@]}" -gt 0 ] || { echo "No bug scan yet. Run one: deploys codex" >&2; return 1; }
  out="$(for f in "${files[@]}"; do jq -c 'objects' "$f" 2>/dev/null || true; done | jq -s -c --slurpfile led <(cfa_state) '
    ($led[0].items // {}) as $items
    | [.[] | select(.dryRun != true) | .at as $at | .repos[]? | {at: $at} + .] as $rows
    | [$rows[] | .at as $at | (.path // .repo) as $p | .repo as $r | .findings[]? | {key: "\($p)|\(.file)|\(.title)", repo: $r, file, severity, category, at: $at}]
    | group_by(.key) | map(min_by(.at)) | map(($items[.key] // {}) as $i | . + {result: $i.result, end: (if $i.result == "fixed" then $i.merged elif ($i.result | IN("not-a-bug", "accepted", "gone")) then $i.at else null end)}) as $all
    | def per(f): map(f) | group_by(.) | map({key: .[0], value: length}) | from_entries;
      ($all | per(.at[0:10])) as $new | ([$all[] | select(.end != null)] | per(.end[0:10])) as $done
    | ([$all[] | select(.result == "fixed")] | length) as $fx | ([$all[] | select(.result == "not-a-bug")] | length) as $nb
    | ([$all[] | select(.result == "fixed" and .end != null) | ((.end[0:19] + "Z" | fromdate) - (.at[0:19] + "Z" | fromdate)) / 3600 | select(. >= 0)] | sort) as $h
    | {total: ($all | length), fixed: $fx, notABug: $nb, hitRate: (if $fx + $nb > 0 then ($fx * 100 / ($fx + $nb) | round) else null end),
       medianHours: (if ($h | length) > 0 then ($h[($h | length) / 2 | floor] * 10 | round / 10) else null end),
       tokens: ([$rows[].tokens // empty] | add // null),
       days: ((($new | keys) + ($done | keys) | unique) | reduce .[] as $d ({open: 0, out: []}; .open += (($new[$d] // 0) - ($done[$d] // 0)) | .out += [{day: $d, found: ($new[$d] // 0), settled: ($done[$d] // 0), open: .open}]) | .out),
       files: ($all | group_by([.repo, .file]) | map({repo: .[0].repo, file: .[0].file, findings: length}) | map(select(.findings > 1)) | sort_by(-.findings) | .[0:20]),
       categories: ([$all[] | select(.category != null)] | per(.category)),
       repos: ($all | group_by(.repo) | map({repo: .[0].repo, found: length, fixed: ([.[] | select(.result == "fixed")] | length)}) | sort_by(-.found))}')" || return 1
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '"\(.total) found, \(.fixed) fixed, \(.notABug) no bug" + (if .hitRate then "; \(.hitRate) % of those decided were real" else "" end) + (if .medianHours then "; from found to merged \(.medianHours) h (median)" else "" end),
    "", "day         found  settled  open", (.days[-14:][] | "\(.day)  \(.found)\t\(.settled)\t\(.open)"),
    (if (.files | length) > 0 then "", "files with the most bugs:", (.files[0:10][] | "  \(.findings)  \(.repo)/\(.file)") else empty end)' <<<"$out"
}

# The night shift is four switches at once; each stays available on its own.
codex_night() {
  case "${1:-status}" in
    on) codex_scan_schedule on "${2:-02:00}"; : > "$CONFIG_DIR/codex-fixall-auto"; codex_set review on >/dev/null; codex_set secondOpinion on >/dev/null
        echo "Every night: Codex scans, Claude checks the high findings and fixes, Codex reads the fixes. The result is in deploys morning. Nothing is deployed." ;;
    off) codex_scan_schedule off; rm -f "$CONFIG_DIR/codex-fixall-auto"; echo "The night shift is off (review and second opinion stay as they are)." ;;
    status) local on=off; if codex_scan_scheduled && cfa_auto && [ "$(codex_setting review)" = true ]; then on=on; fi; echo "$on" ;;
    *) die_usage "Usage: deploys codex night on [HH:MM] | off | status" ;;
  esac
}
