# shellcheck shell=bash
# lib/export.sh — `deploys export`: the journal and the Vercel costs as CSV or JSON, with a fixed schema.
#
#   deploys export [--format csv|json|ndjson|sql|atom] [--what journal|costs|all] [--days 30 | --since <date|30d> [--until <date>]] [--project <name>] [--platform <p>] [--result <r>] [--out <file|dir>]
#
# Schema (docs/CLI.md, "export"; these columns never change order, new ones are only added at the end):
#   journal  at, platform, name, result, detail            (UTC, as the journal writes them; detail is masked)
#   costs    day, total_usd, build_usd                      (Vercel billing, one row per day; needs Vercel on)
#   deploys export --format sarif --check <id> [--out <file>]   the findings of one `deploys check` as SARIF 2.1.0, for
#   GitHub code scanning. Secrets (gitleaks, Semgrep's secret rules) are never in it: they do not leave this Mac.
# Keys and tokens in a detail are masked like a log (af_mask). In CSV a cell that starts with = + - @ gets a ' in
# front, so a spreadsheet does not read it as a formula. --out writes the file with mode 0600 (a temp file in the
# same folder, then moved); for --what all with csv, --out is a folder that gets journal.csv and costs.csv.
# Costs are optional: when Vercel is off or its billing cannot be read, costs is null with a reason (json) or has
# no rows (csv, sql), never a failure. sql is a script for sqlite3 (`deploys export --format sql | sqlite3 deploys.db`), the tables
# journal and costs made anew, both in one file. --project, --platform and --result narrow the journal only (billing is per team). Read-only: the
# journal is read, `deploys costs` is asked for, nothing else. Sourced by deploys after lib/insights.sh.

# export_journal_json <now> <days> <project>: stdin is the journal; a JSON array of rows, details not yet masked.
export_journal_json() {
  insights_window "$1" "$2" | jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" "$INSIGHTS_JQ"'
    lines($now; $days) | map(select($project == "" or ((.name // "") | tostring) == $project))
    | sort_by(.t) | map({at:(.at | tostring), platform:((.platform // "") | tostring | clean), name:((.name // "") | tostring | clean),
                         result:((.result // "") | tostring | clean), detail:((.detail // "") | clean)})'
}

# export_mask_details: stdin is a rows array; the same array with every detail masked. When the masker changes the
# number of lines (a private key block), no detail is trusted: they are all replaced.
export_mask_details() {
  local rows n masked
  rows="$(cat)"; n="$(jq length <<<"$rows")"
  [ "$n" != 0 ] || { echo '[]'; return 0; }
  # The end mark keeps empty details at the end: $( ) drops trailing empty lines.
  masked="$( { jq -r '.[].detail' <<<"$rows"; echo '<end>'; } | af_mask)" || return 1
  local whole=0; [ "${masked##*$'\n'}" = '<end>' ] && { whole=1; masked="${masked%$'\n'*}"; }
  if [ "$whole" = 0 ] || [ "$(printf '%s\n' "$masked" | wc -l | tr -d ' ')" != "$n" ]; then
    jq -c 'map(.detail = "[not exported]")' <<<"$rows"
  else
    jq -c --rawfile m <(printf '%s\n' "$masked") '. as $r | ($m | split("\n")) as $d | [range(0; $r | length) | $r[.] + {detail:$d[.]}]' <<<"$rows"
  fi
}

# export_costs_json <days>: {rows:[{day,total_usd,build_usd}], reason:null|text}; never fails.
export_costs_json() {
  local d="$1" c cut=""
  [ "$d" -le 90 ] || { d=90; cut="costs cover the last 90 days at most"; }
  if ! { is_enabled vercel && ( vercel_ready ) >/dev/null 2>&1; } 2>/dev/null; then echo '{"rows":[],"reason":"Vercel is off or not set up here, so there are no costs to read"}'; return 0; fi
  c="$("$SELF" costs "$d" 2>/dev/null </dev/null)" || c=""
  jq -c --arg cut "$cut" 'if (.days | type) == "array" then {rows:(.days | map({day, total_usd:.total, build_usd:.build})), reason:(if (.missingDays // 0) > 0 then "\(.missingDays) days could not be read" elif $cut != "" then $cut else null end)}
         else error("no days") end' <<<"$c" 2>/dev/null || echo '{"rows":[],"reason":"Vercel billing could not be read"}'
}

# export_csv <header> <columns as JSON>: stdin is a rows array; CSV with the header, formulas neutralised.
export_csv() {
  echo "$1"
  jq -r --argjson cols "$2" '.[] | [.[$cols[]]] | map(. // "" | tostring | if test("^[=+@\t\r-]") then ([39] | implode) + . else . end) | @csv'
}

# export_atom <now>: stdin is a rows array; an Atom feed of the newest 100, for a chat or a feed reader. The id of an entry is
# made from its content, so the same line is not shown as new the next time.
export_atom() {
  jq -r --argjson now "$1" '
    def e: tostring | gsub("[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f\\x7f\\x{fffe}\\x{ffff}]"; " ") | @html;
    (sort_by(.at) | reverse | .[0:100]) as $r
    | "<?xml version=\"1.0\" encoding=\"utf-8\"?>", "<feed xmlns=\"http://www.w3.org/2005/Atom\">",
      "  <title>Deploy Center</title>", "  <id>urn:deploy-center:journal</id>", "  <author><name>Deploy Center</name></author>",
      "  <updated>\($r[0].at // ($now | todate) | e)</updated>",
      ($r[] | "  <entry><title>\("\(.name): \(.result)" | e)</title><id>urn:deploy-center:\([.at, .platform, .name, .result, .detail] | tojson | @base64 | gsub("[+/=]"; "") | e)</id><updated>\(.at | e)</updated><category term=\"\(.platform | e)\"/><content type=\"text\">\(.detail | e)</content></entry>"),
      "</feed>"'
}

# export_sql <table> <columns as JSON> <column definitions>: stdin is a rows array; the table made anew with its rows, for
# sqlite3. Text goes in quotes with every quote doubled, a NUL (which sqlite3 cannot read) as a space.
export_sql() {
  printf 'DROP TABLE IF EXISTS %s;\nCREATE TABLE %s (%s);\n' "$1" "$1" "$3"
  jq -r --arg t "$1" --argjson cols "$2" 'def q: ([39] | implode) as $q | $q + (tostring | gsub("\u0000"; " ") | gsub($q; $q + $q)) + $q;
    .[] | [.[$cols[]]] | map(if . == null then "NULL" elif type == "number" then tostring else q end) | "INSERT INTO \($t) VALUES (\(join(", ")));"'
}

# export_write <file> <content>: the file with mode 0600, written whole or not at all.
export_write() {
  local f="$1" t
  t="$(umask 077; mktemp "$(dirname "$f")/.export.XXXXXX" 2>/dev/null)" || die "Could not write in $(dirname "$f")."
  { if [ -n "${3:-}" ] && [ -z "$2" ]; then : ; else printf '%s\n' "$2"; fi; } > "$t" && chmod 600 "$t" && mv -f "$t" "$f" || { rm -f "$t"; die "Could not write $f."; }
}

# export_sarif <check file>: SARIF 2.1.0 on stdout, one run per tool that checked everything. A tool that failed or is
# missing gets no run: an empty or partial one would close its open alerts on GitHub.
export_sarif() {
  jq '
    def uri: split("/") | map(@uri) | join("/");
    def level: ascii_upcase | if . == "ERROR" then "error" elif . == "WARNING" then "warning" else "note" end;
    def loc($f; $l): [{physicalLocation:{artifactLocation:{uri:($f | uri)}, region:{startLine:([($l // 1), 1] | max)}}}];
    . as $c
    | def run($name; $results):
        {tool:{driver:{name:$name, rules:($results | map({id:.ruleId, shortDescription:{text:.ruleId}}
              + (if .score then {properties:{"security-severity":(.score | tostring)}} else {} end)) | group_by(.id) | map(max_by(.properties["security-severity"] // "0" | tonumber)))}},
         automationDetails:{id:"deploys-check/\($name)/"},
         versionControlProvenance:[{repositoryUri:"https://github.com/\($c.repo)", revisionId:$c.sha, branch:$c.base}],
         results:($results | map(del(.score)))};
    {"$schema":"https://json.schemastore.org/sarif-2.1.0.json", version:"2.1.0", runs:[
      (select($c.osv.status == "clean" or $c.osv.status == "found")
        | run("OSV-Scanner"; [$c.osv.items[]? | . as $p | ($p.ids[0] // "vulnerable-package") as $id
            | {ruleId:$id, score:$p.severity,
               level:(if ($p.severity // 0) >= 7 then "error" elif ($p.severity // 0) >= 4 then "warning" else "note" end),
               message:{text:"\($p.package) \($p.version) (\($p.ecosystem)) is vulnerable: \($p.ids | join(", "))"},
               locations:loc($p.file; 1), partialFingerprints:{"package/v1":"\($p.ecosystem)/\($p.package)@\($p.version)"}}])),
      (select($c.semgrep.status == "clean" or $c.semgrep.status == "found")
        | run("Semgrep and linters"; [$c.semgrep.items[]? | {ruleId:.rule, level:((.severity // "") | level),
            message:{text:(if (.message // "") == "" then .rule else .message end)}, locations:loc(.file; .line)}]))
    ]}' "$1"
}

export_sarif_main() {  # export_sarif_main <check id> <out>
  local id="$1" out="$2" f o left t st
  [ -n "$id" ] || die_usage "--format sarif needs --check <id> (deploys check start <owner/repo> prints it)"
  case "$id" in *[!A-Za-z0-9._-]*) die_usage "--check: that is not a check id" ;; esac
  f="$SCAN_DIR/checks/$id.json"
  [ -f "$f" ] || die "No check $id (it may still be running: deploys scan status)"
  o="$(export_sarif "$f")" || die "The check $id could not be read."
  [ "$(jq '.runs | length' <<<"$o")" != 0 ] || die "Neither OSV-Scanner nor Semgrep checked everything in $id, so there is nothing to export (deploys check show $id)."
  for t in osv semgrep; do
    st="$(jq -r --arg t "$t" '.[$t].status // "missing"' "$f")"
    case "$st" in clean|found) ;; *) echo "Note: $t is left out (status: $st): an incomplete run would close its alerts on GitHub." >&2 ;; esac
  done
  left="$(jq '(.gitleaks.items // [] | length) + (.semgrep.secrets // [] | length)' "$f")"
  [ "$left" = 0 ] || echo "Note: $left secret findings are not in the file, they do not leave this Mac (deploys check show $id)." >&2
  if [ -n "$out" ]; then export_write "$out" "$o"; else printf '%s\n' "$o"; fi
}

export_main() {
  local since="" until="" fmt=csv what=journal days=30 project="" platform="" result="" out="" check="" narrow="" jf now rows costs jcsv ccsv
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --format) case "${2:-}" in csv|json|ndjson|sql|sarif|atom) fmt="$2" ;; *) die_usage "--format takes csv, json, ndjson, sql or atom (or sarif, with --check)" ;; esac; shift ;;
      --check) [ -n "${2:-}" ] || die_usage "--check takes a check id (deploys check start prints it)"; check="$2"; shift ;;
      --what) narrow="$1"; case "${2:-}" in journal|costs|all) what="$2" ;; *) die_usage "--what takes journal, costs or all" ;; esac; shift ;;
      --days) narrow="$1"; case "${2:-}" in ''|*[!0-9]*|0|???????*) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --project) narrow="$1"; [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --platform) narrow="$1"; [ -n "${2:-}" ] || die_usage "--platform takes a platform name (deploys providers)"; platform="$2"; shift ;;
      --result) narrow="$1"; [ -n "${2:-}" ] || die_usage "--result takes a result, for example failed or ready"; result="$2"; shift ;;
      --since|--until) narrow="$1"; [ -n "${2:-}" ] || die_usage "$1 takes a date like 2026-12-01"; if [ "$1" = --since ]; then since="$2"; else until="$2"; fi; shift ;;
      --out) [ -n "${2:-}" ] || die_usage "--out takes a file (a folder for --what all with csv)"; out="$2"; shift ;;
      *) die "Unknown option $1. Usage: deploys export [--format csv|json|ndjson|sql|atom|sarif] [--what journal|costs|all] [--days 30 | --since <date|30d> [--until <date>]] [--project <name>] [--platform <p>] [--result <r>] [--check <id>] [--out <file>]" ;;
    esac
    shift
  done
  if [ "$fmt" = sarif ]; then
    [ -z "$narrow" ] || die_usage "$narrow narrows the journal; --format sarif takes --check <id> and --out"
    export_sarif_main "$check" "$out"; return $?
  fi
  [ -z "$check" ] || die_usage "--check goes with --format sarif"
  [ -z "$since$until" ] || [ "$what" = journal ] || die_usage "--since and --until are for the journal; costs are read for the last --days"
  now="$(date +%s)"; [ -z "$since$until" ] || day_range_v "$since" "$until"
  [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [ "${json:-0}" != 1 ] || fmt=json   # deploys takes --json off the words: it means --format json
  [ "$fmt" != atom ] || [ "$what" = journal ] || die_usage "--format atom is for the journal (--what journal)"
  [ "$fmt" != ndjson ] || [ "$what" = journal ] || die_usage "--format ndjson is for the journal (--what journal); costs have json or csv"
  [ "$what" != all ] || [ "$fmt" != csv ] || [ -n "$out" ] || die "csv with --what all is two files: give a folder with --out"
  jf="$(journal_all_file)"; rows='[]'; costs='{"rows":[],"reason":null}'
  if [ "$what" != costs ]; then
    if [ -s "$jf" ]; then rows="$(export_journal_json "$now" "$days" "$project" < "$jf" | export_mask_details)" || die "perl is missing, so secrets in the journal cannot be masked; nothing is exported."
    else rows="$(export_journal_json "$now" "$days" "$project" </dev/null)"; fi
  fi
  if [ -n "$platform$result" ]; then   # after the masking: the rows are plain strings here
    rows="$(jq -c --arg p "$platform" --arg r "$result" 'map(select(($p == "" or .platform == $p) and ($r == "" or .result == $r)))' <<<"$rows")"
  fi
  [ "$what" = journal ] || costs="$(export_costs_json "$days")"
  if [ "$fmt" = ndjson ]; then   # one journal row per line, for jq, Loki and the like
    local o; o="$(jq -c '.[]' <<<"$rows")"
    if [ -n "$out" ]; then export_write "$out" "$o" empty-ok; else [ -z "$o" ] || printf '%s\n' "$o"; fi
    return 0
  fi
  if [ "$fmt" = atom ]; then
    local o; o="$(export_atom "$now" <<<"$rows")"
    if [ -n "$out" ]; then export_write "$out" "$o"; else printf '%s\n' "$o"; fi
    return 0
  fi
  if [ "$fmt" = json ]; then
    local o
    case "$what" in
      journal) o="$(jq -c '{kind:"deploys-export", schema:1, journal:.}' <<<"$rows")" ;;
      costs) o="$(jq -c '{kind:"deploys-export", schema:1, costs:{rows:.rows, reason:.reason}}' <<<"$costs")" ;;
      *) # slurpfile, not --argjson: a long journal is more than one argument may hold ("Argument list too long")
         o="$(jq -cn --slurpfile j <(printf '%s' "$rows") --slurpfile c <(printf '%s' "$costs") '{kind:"deploys-export", schema:1, journal:$j[0], costs:$c[0]}')" ;;
    esac
    o="$(jq . <<<"$o")"
    if [ -n "$out" ]; then export_write "$out" "$o"; else printf '%s\n' "$o"; fi
    return 0
  fi
  if [ "$fmt" = sql ]; then   # one script for sqlite3: the tables asked for, in one transaction
    local o; o="$(echo 'BEGIN;'
      [ "$what" = costs ] || export_sql journal '["at","platform","name","result","detail"]' "at TEXT, platform TEXT, name TEXT, result TEXT, detail TEXT" <<<"$rows"
      [ "$what" = journal ] || jq '.rows' <<<"$costs" | export_sql costs '["day","total_usd","build_usd"]' "day TEXT, total_usd REAL, build_usd REAL"
      echo 'COMMIT;')"
    if [ -n "$out" ]; then export_write "$out" "$o"; else printf '%s\n' "$o"; fi
    return 0
  fi
  jcsv="$(export_csv "at,platform,name,result,detail" '["at","platform","name","result","detail"]' <<<"$rows")"
  ccsv="$(jq '.rows' <<<"$costs" | export_csv "day,total_usd,build_usd" '["day","total_usd","build_usd"]')"
  if [ "$what" = all ]; then
    (umask 077; mkdir -p "$out") || die "Could not make the folder $out."
    export_write "$out/journal.csv" "$jcsv"; export_write "$out/costs.csv" "$ccsv"
  elif [ -n "$out" ]; then
    export_write "$out" "$([ "$what" = journal ] && echo "$jcsv" || echo "$ccsv")"
  else
    if [ "$what" = journal ]; then printf '%s\n' "$jcsv"; else printf '%s\n' "$ccsv"; fi
  fi
}
