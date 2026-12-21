# shellcheck shell=bash
# lib/x-lint.sh — `deploys lint`: the settings files of the config folder, checked for syntax and for what each one expects.
#
#   deploys lint [--json]       exit 1 when a file has a problem; files that are not there are skipped
#
# Checked: window.json (deny rules: days, dates, from/to), budget.json (monthlyUsd), slo.json (percent), checklists.json
# (lists of short texts), limits, oncall, snoozed, deploy-at, owners, autoship, tasks, prs, speed and merges (their fields), and for rules, prices, ignored, groups, guard, providers, clean, nightly, prepare and sessions that
# the file is valid JSON. Read-only. `deploys doctor` checks tools and access; this checks your files. Sourced by deploys;
# uses CONFIG_DIR and die.
# x-command: lint | check the settings files (window, budget, slo, checklists, rules …) for syntax and the fields each expects | deploys lint [--json]

LINT_FILES="window rules budget prices ignored groups guard providers clean nightly prepare autofix-limits slo checklists sessions schedule limits oncall owners claims team-budgets zones snoozed deploy-at project-locks autoship tasks prs speed merges project-budgets seen-projects comment-live comment-next"

# lint_check <name> <file>: the problems of one file, one per line (nothing when it is fine).
lint_check() {
  local name="$1" f="$2" err
  if ! err="$(jq -e . "$f" 2>&1 >/dev/null)"; then
    printf 'not valid JSON: %s\n' "$(printf '%s' "$err" | head -n 1 | cut -c1-120)"; return 0
  fi
  case "$name" in
    window) jq -r '
      def hm: type == "string" and test("^([01][0-9]|2[0-3]):[0-5][0-9]$|^24:00$");
      if type != "object" then "must be an object with a \"deny\" list"
      elif ((.deny // []) | type) != "array" then "\"deny\" must be a list"
      else (.deny // []) | to_entries[] | .key as $i | .value as $r
        | if ($r | type) != "object" then "rule \($i + 1) must be an object" else
            ( (($r.days // []) | if type != "array" then "rule \($i + 1): \"days\" must be a list" else .[] | select(IN("mon","tue","wed","thu","fri","sat","sun") | not) | "rule \($i + 1): \"\(.)\" is not mon, tue, wed, thu, fri, sat or sun" end),
              (($r.dates // []) | if type != "array" then "rule \($i + 1): \"dates\" must be a list" else .[] | select((type == "string" and test("^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$")) | not) | "rule \($i + 1): date \(tojson) is not YYYY-MM-DD" end),
              (["from", "to"][] as $k | select($r | has($k)) | select(($r[$k] | hm) | not) | "rule \($i + 1): \"\($k)\" must be HH:MM") ) end end' "$f" ;;
    budget) jq -r 'if type != "object" then "must be an object" elif (.monthlyUsd | type) != "number" or .monthlyUsd <= 0 then "\"monthlyUsd\" must be a number above 0" else empty end' "$f" ;;
    slo) jq -r 'if type != "object" then "must be an object" elif (.percent | type) != "number" or .percent < 1 or .percent > 100 then "\"percent\" must be a number from 1 to 100" else empty end' "$f" ;;
    project-budgets) jq -r 'if type != "object" or ((.projects // {}) | type) != "object" then "must be an object: {\"projects\": {\"<name>\": {\"monthlyUsd\": 10}}}" else ((.projects // {}) | to_entries[] | select((.value | type) != "object" or (.value.monthlyUsd | type) != "number" or .value.monthlyUsd <= 0) | "\"\(.key)\": \"monthlyUsd\" must be a number above 0") end' "$f" ;;
    seen-projects) jq -r 'if type != "array" then "must be a list of platform:id texts" else (.[] | select(type != "string") | "every entry must be a text (platform:id)") end' "$f" | sort -u ;;
    comment-live|comment-next) jq -r 'if type != "object" then "must be an object: {\"owner/repo#12@<commit>\": \"<time>\"}" else empty end' "$f" ;;
    checklists) jq -r 'if type != "object" then "must be an object: {\"project\": [\"point\"]}" else to_entries[] | .key as $k | if (.value | type) != "array" then "\"\($k)\" must be a list of texts" else (.value[] | select((type == "string" and length > 0 and length <= 200) | not) | "\"\($k)\": a point must be a text of 1 to 200 characters") end end' "$f" ;;
    # IDEEN-23-cli-b #6: the fields of the files of limit, oncall, snooze, deploy-at and owners, not only the syntax.
    limits) jq -r 'if type != "object" then "must be an object: {\"project\": {\"max\": 3, \"per\": \"h\"}}" else to_entries[] | .key as $k | .value
      | if type != "object" then "\"\($k)\" must be an object with max and per"
        else (if (.max | type) != "number" or .max < 1 or .max != (.max | floor) then "\"\($k)\": \"max\" must be a whole number of 1 or more" else empty end),
             (if .per != "h" and .per != "d" then "\"\($k)\": \"per\" must be \"h\" or \"d\"" else empty end) end end' "$f" ;;
    oncall) jq -r 'def day: type == "string" and test("^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$");
      if type != "object" then "must be an object with an \"oncall\" list"
      else ((.oncall // []) | if type != "array" then "\"oncall\" must be a list" else to_entries[] | .key as $i | .value
              | if type != "object" then "entry \($i + 1) must be an object with from and name"
                else (if (.from | day) | not then "entry \($i + 1): \"from\" must be YYYY-MM-DD" else empty end),
                     (if (.name | type) != "string" or .name == "" then "entry \($i + 1): \"name\" must be a text" else empty end) end end),
           ((.swaps // {}) | if type != "object" then "\"swaps\" must be an object: {\"YYYY-MM-DD\": \"name\"}"
              else to_entries[] | (if (.key | day) | not then "swap \(.key | tojson): the key must be YYYY-MM-DD" else empty end),
                (if (.value | type) != "string" or .value == "" then "swap \(.key): the name must be a text" else empty end) end) end' "$f" ;;
    snoozed) jq -r 'if type != "object" then "must be an object: {\"project\": <until, epoch seconds>}" else to_entries[] | select((.value | type) != "number") | "\"\(.key)\": the end must be a number (epoch seconds)" end' "$f" ;;
    deploy-at) jq -r 'if type != "array" then "must be a list" else to_entries[] | .key as $i | .value
      | if type != "object" then "entry \($i + 1) must be an object"
        else (if (.name | type) != "string" or .name == "" or (.platform | type) != "string" then "entry \($i + 1): \"name\" and \"platform\" must be texts" else empty end),
             (if (.at | type) != "number" then "entry \($i + 1): \"at\" must be a number (epoch seconds)" else empty end) end end' "$f" ;;
    owners) jq -r 'if type != "object" or (has("owners") | not) or (.owners | type) != "object" then "must be an object with an \"owners\" object: {\"owners\": {\"project\": \"team\"}}"
      else .owners | to_entries[] | select((.value | type) != "string" or .value == "") | "\"\(.key)\": the owner must be a text" end' "$f" ;;
    autoship) jq -r 'if type != "object" then "must be an object" else (("projects", "patterns", "authors") as $k | select(has($k) and .[$k] != null and (.[$k] | type) != "array") | "\"\($k)\" must be a list"),
        (("intervalMinutes", "quietMinutes", "maxPerDay") as $k | select(has($k) and (.[$k] | type) != "number") | "\"\($k)\" must be a number") end' "$f" ;;
    tasks) jq -r 'if type != "object" then "must be an object" else (("tasks", "blocks") as $k | select(has($k) and (.[$k] | type) != "array") | "\"\($k)\" must be a list") end' "$f" ;;
    prs) jq -r 'if type != "object" then "must be an object" else (("autoResolve", "autoMerge", "mergeWithoutChecks") as $k | select(has($k) and (.[$k] | type) != "boolean") | "\"\($k)\" must be true or false"),
        (("perRun", "perDay", "mergesPerRun") as $k | select(has($k) and (.[$k] | type) != "number") | "\"\($k)\" must be a number"),
        (("allow", "deny") as $k | select(has($k) and (.[$k] | type) != "array") | "\"\($k)\" must be a list") end' "$f" ;;
    speed) jq -r 'if type != "object" then "must be an object" else empty end' "$f" ;;
    merges) jq -r 'if type != "object" then "must be an object with \"owners\" and \"repos\" lists" else (("owners", "repos") as $k | select(has($k) and (.[$k] | type) != "array") | "\"\($k)\" must be a list") end' "$f" ;;
    *) : ;;
  esac
}

# lint_doctor_lines: `deploys doctor --text` (IDEEN-21-cli-b #9) — the settings files in the same "ok"/"FIX" form, so a broken
# window.json shows up where people look first. One "ok" line when all are fine, one FIX line per file with a problem (its
# first problem), nothing when there are no settings files. A FIX makes `doctor --text --strict` exit 1.
lint_doctor_lines() {
  local name f probs checked=0 bad=0
  for name in $LINT_FILES; do
    f="$CONFIG_DIR/$name.json"; [ -f "$f" ] || continue
    checked=$((checked + 1))
    probs="$(lint_check "$name" "$f" | head -n 1)"
    [ -n "$probs" ] || continue
    bad=$((bad + 1)); printf 'FIX  settings: %s.json: %s   -> deploys lint\n' "$name" "$probs"
  done
  if [ "$checked" -gt 0 ] && [ "$bad" = 0 ]; then printf 'ok   settings files (%s checked, deploys lint)\n' "$checked"; fi
  return 0
}

x_lint_main() {
  local name f probs rows="[]" bad=0 checked=0
  [ "$#" -eq 0 ] || die "Unknown option $1. Usage: deploys lint [--json]"
  for name in $LINT_FILES; do
    f="$CONFIG_DIR/$name.json"; [ -f "$f" ] || continue
    checked=$((checked + 1))
    probs="$(lint_check "$name" "$f")"
    if [ -n "$probs" ]; then bad=$((bad + 1)); fi
    rows="$(jq -c --arg n "$name.json" --arg p "$probs" '. + [{file:$n, ok:($p == ""), problems:($p | split("\n") | map(select(. != "")))}]' <<<"$rows")"
  done
  if [ "${json:-0}" = 1 ]; then jq -n --argjson c "$checked" --argjson b "$bad" --argjson r "$rows" '{checked:$c, withProblems:$b, files:$r}'
  else
    [ "$checked" -gt 0 ] || echo "No settings files in $CONFIG_DIR: nothing to check."
    jq -r '.[] | if .ok then "  ok       \(.file)" else "  PROBLEM  \(.file)", (.problems[] | "             \(.)") end' <<<"$rows"
    [ "$checked" = 0 ] || echo "$checked files checked, $bad with problems."
  fi
  [ "$bad" = 0 ]
}
