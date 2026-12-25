# shellcheck shell=bash
# lib/export.sh — `deploys export`: the journal and the Vercel costs as CSV, JSON or SQLite, with a fixed schema.
#
#   deploys export [--format csv|json|ndjson|sqlite] [--what journal|costs|all] [--days 30] [--project <name>] [--platform <p>] [--result <r>] [--out <file|dir>]
#
# Schema (docs/CLI.md, "export"; these columns never change order, new ones are only added at the end):
#   journal  at, platform, name, result, detail            (UTC, as the journal writes them; detail is masked)
#   costs    day, total_usd, build_usd                      (Vercel billing, one row per day; needs Vercel on)
# Keys and tokens in a detail are masked like a log (af_mask). In CSV a cell that starts with = + - @ gets a ' in
# front, so a spreadsheet does not read it as a formula. --out writes the file with mode 0600 (a temp file in the
# same folder, then moved); for --what all with csv, --out is a folder that gets journal.csv and costs.csv.
# Costs are optional: when Vercel is off or its billing cannot be read, costs is null with a reason (json) or has
# no rows (csv, sqlite), never a failure. --project, --platform and --result narrow the journal only (billing is per team). Read-only: the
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

# export_write <file> <content>: the file with mode 0600, written whole or not at all.
export_write() {
  local f="$1" t
  t="$(umask 077; mktemp "$(dirname "$f")/.export.XXXXXX" 2>/dev/null)" || die "Could not write in $(dirname "$f")."
  { if [ -n "${3:-}" ] && [ -z "$2" ]; then : ; else printf '%s\n' "$2"; fi; } > "$t" && chmod 600 "$t" && mv -f "$t" "$f" || { rm -f "$t"; die "Could not write $f."; }
}

# export_sqlite <file> <what> <journal rows> <costs>: the tables journal and/or costs, mode 0600, written whole or
# not at all. The values go in through json_each on a file, never as SQL text.
export_sqlite() {
  local f="$1" d sql="" rc=0
  command -v sqlite3 >/dev/null 2>&1 || die "--format sqlite needs sqlite3, which is not installed here."
  [ ! -d "$f" ] || die "--format sqlite takes a file, $f is a folder."
  d="$(umask 077; mktemp -d "$(dirname "$f")/.export.XXXXXX" 2>/dev/null)" || die "Could not write in $(dirname "$f")."
  [ "$2" = costs ] || sql="CREATE TABLE journal(at TEXT, platform TEXT, name TEXT, result TEXT, detail TEXT);
    INSERT INTO journal SELECT json_extract(value,'\$.at'), json_extract(value,'\$.platform'), json_extract(value,'\$.name'),
      json_extract(value,'\$.result'), json_extract(value,'\$.detail') FROM json_each(CAST(readfile('journal.json') AS TEXT));"
  [ "$2" = journal ] || sql="$sql CREATE TABLE costs(day TEXT, total_usd REAL, build_usd REAL);
    INSERT INTO costs SELECT json_extract(value,'\$.day'), json_extract(value,'\$.total_usd'), json_extract(value,'\$.build_usd')
      FROM json_each(CAST(readfile('costs.json') AS TEXT));"
  { printf '%s' "$3" > "$d/journal.json" && jq -c '.rows' <<<"$4" > "$d/costs.json" \
      && ( umask 077; cd "$d" && sqlite3 -batch -bail db "$sql" >/dev/null ) && chmod 600 "$d/db" && mv -f "$d/db" "$f"; } || rc=$?
  rm -rf "$d"
  [ "$rc" = 0 ] || die "Could not write $f."
}

export_main() {
  local fmt=csv what=journal days=30 project="" platform="" result="" out="" jf now rows costs jcsv ccsv
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --format) case "${2:-}" in csv|json|ndjson|sqlite) fmt="$2" ;; *) die_usage "--format takes csv, json, ndjson or sqlite" ;; esac; shift ;;
      --what) case "${2:-}" in journal|costs|all) what="$2" ;; *) die_usage "--what takes journal, costs or all" ;; esac; shift ;;
      --days) case "${2:-}" in ''|*[!0-9]*|0|???????*) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --platform) [ -n "${2:-}" ] || die_usage "--platform takes a platform name (deploys providers)"; platform="$2"; shift ;;
      --result) [ -n "${2:-}" ] || die_usage "--result takes a result, for example failed or ready"; result="$2"; shift ;;
      --out) [ -n "${2:-}" ] || die_usage "--out takes a file (a folder for --what all with csv)"; out="$2"; shift ;;
      *) die "Unknown option $1. Usage: deploys export [--format csv|json|ndjson|sqlite] [--what journal|costs|all] [--days 30] [--project <name>] [--platform <p>] [--result <r>] [--out <file>]" ;;
    esac
    shift
  done
  [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [ "${json:-0}" != 1 ] || fmt=json   # deploys takes --json off the words: it means --format json
  [ "$fmt" != ndjson ] || [ "$what" = journal ] || die_usage "--format ndjson is for the journal (--what journal); costs have json, csv or sqlite"
  [ "$fmt" != sqlite ] || [ -n "$out" ] || die_usage "--format sqlite writes a file: give one with --out"
  [ "$what" != all ] || [ "$fmt" = json ] || [ -n "$out" ] || die "csv with --what all is two files: give a folder with --out"
  jf="$(journal_all_file)"; now="$(date +%s)"; rows='[]'; costs='{"rows":[],"reason":null}'
  if [ "$what" != costs ]; then
    if [ -s "$jf" ]; then rows="$(export_journal_json "$now" "$days" "$project" < "$jf" | export_mask_details)" || die "perl is missing, so secrets in the journal cannot be masked; nothing is exported."
    else rows="$(export_journal_json "$now" "$days" "$project" </dev/null)"; fi
  fi
  if [ -n "$platform$result" ]; then   # after the masking: the rows are plain strings here
    rows="$(jq -c --arg p "$platform" --arg r "$result" 'map(select(($p == "" or .platform == $p) and ($r == "" or .result == $r)))' <<<"$rows")"
  fi
  [ "$what" = journal ] || costs="$(export_costs_json "$days")"
  if [ "$fmt" = sqlite ]; then export_sqlite "$out" "$what" "$rows" "$costs"; return 0; fi
  if [ "$fmt" = ndjson ]; then   # one journal row per line, for jq, Loki and the like
    local o; o="$(jq -c '.[]' <<<"$rows")"
    if [ -n "$out" ]; then export_write "$out" "$o" empty-ok; else [ -z "$o" ] || printf '%s\n' "$o"; fi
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
