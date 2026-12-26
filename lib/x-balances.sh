# shellcheck shell=bash
# lib/x-balances.sh — `deploys balances`: the prepaid credit of every service account in one list (Anthropic, OpenAI, ...),
# which projects spend it, and a warning before or as soon as one runs dry.
#
#   deploys balances [list] [--json]      every account: amount, as of when, expiry, projects, state
#   deploys balances set <id> [...]       add or change one: --service --account --amount --currency --low --expires --url --projects --read
#   deploys balances remove <id>          take one off the list (nothing changes at the service)
#   deploys balances open <id>            its billing page in Chrome: YOU sign in and top up there
#   deploys balances scan [--json]        finds the services your Vercel projects use (variable NAMES only), then checks the logs
#   deploys balances watch                asks the production logs for "out of credit" answers; notifies when something is new (exit 1)
#   deploys balances schedule on|off|status   runs watch every hour
#   deploys balances key <id> <project>   the key of that account, from stdin, into the project's production variable at Vercel
#
# Most services offer no way to ask for the balance with a normal key, so an amount is what was entered (--amount) or what the
# app read on the billing page you are signed in to (--read, app/BalanceConnect.swift), with its date. That
# a service refuses for lack of credit is seen in the logs: this needs no key and names the project it happened in.
# Files: ${CONFIG_DIR}/balances.json (the accounts), ${CONFIG_DIR}/balances-state.json (hits, last check, last warning).
# No secret in either. States: empty, key (refused although the billing page showed credit after the refusal: check the key), expired, low, expiring, unknown (no amount entered), old (entered over 14 days ago), ok.
# Tests: DEPLOYS_BALANCES_FIXTURE (<project>.env variable names, <project>.log log lines, key.answer, <project>.key what was stored). Sourced by deploys; uses CONFIG_DIR,
# die, die_usage, atomic_write, json_keep, table, job_on, job_off, af_notify, vercel_env_names, vercel_run, vercel_team, ai_http, require_write.
# x-command: balances | prepaid credit per service account, the projects that spend it, a warning when it runs out | deploys balances [list|scan|watch] [--json] | set <id> [--service <s>] [--account <a>] [--amount <n>] [--currency <c>] [--low <n>] [--expires <date>] [--url <u>] [--projects <a,b>] | open|remove <id> | key <id> <project> | schedule on|off|status

# service, label, variable names that mean "used here", what the service answers without credit, billing page
BALANCES_SERVICES='[
 {"id":"anthropic","label":"Anthropic (Claude API)","env":"^ANTHROPIC_(API_KEY|AUTH_TOKEN)$","says":"credit balance is too low","url":"https://platform.claude.com/spending/billing"},
 {"id":"openai","label":"OpenAI","env":"^OPENAI_API_KEY$","says":"insufficient_quota","url":"https://platform.openai.com/settings/organization/billing/overview"},
 {"id":"gemini","label":"Google Gemini","env":"^(GEMINI_API_KEY|GOOGLE_GENERATIVE_AI_API_KEY)$","says":"credits are depleted","url":"https://aistudio.google.com/billing"},
 {"id":"openrouter","label":"OpenRouter","env":"^OPENROUTER_API_KEY$","says":"Insufficient credits","url":"https://openrouter.ai/settings/credits"},
 {"id":"dataforseo","label":"DataForSEO","env":"^DATAFORSEO_(LOGIN|USERNAME)$","says":"Insufficient Funds","url":"https://app.dataforseo.com/"}
]'

balances_file() { echo "$CONFIG_DIR/balances.json"; }
balances_state() { echo "$CONFIG_DIR/balances-state.json"; }
balances_read() { if [ -s "$(balances_file)" ]; then json_keep "$(balances_file)" 'type == "array"'; cat "$(balances_file)"; else echo '[]'; fi; }
balances_state_read() { if [ -s "$(balances_state)" ]; then json_keep "$(balances_state)"; cat "$(balances_state)"; else echo '{}'; fi; }

balances_rows() {  # the accounts with .state, .hits (projects refused since the amount was entered or rose, or the project got its key) and .checked
  local rows st; rows="$(balances_read)" || return 1; st="$(balances_state_read)" || return 1
  jq -c --argjson st "$st" --argjson svc "$BALANCES_SERVICES" --argjson now "${DEPLOYS_NOW:-$(date +%s)}" '
    ($now | strftime("%Y-%m-%d")) as $today | (($now + 7 * 86400) | strftime("%Y-%m-%d")) as $soon
    | ["empty", "key", "expired", "low", "expiring", "unknown", "old", "ok"] as $order
    | map(. as $r | (.seen // 0) as $seen | (.entered // $seen) as $since
      | .label = (([$svc[] | select(.id == $r.service) | .label][0]) // .service)
      | .projects = (.projects // []) | .currency = (.currency // "USD") | .low = (.low // 10) | .checked = ($st.checked // null)
      | .hits = [.projects[] | . as $p | ($st.hits["\($p):\($r.service)"] // 0) as $h | select($h > ([$since, $st.keyed["\($p):\($r.service)"] // 0] | max)) | $p]
      | ([.projects[] | $st.hits["\(.):\($r.service)"] // 0] | max // 0) as $lastHit
      | .state = (if (.hits | length) > 0 then (if .fromBilling == true and (.amount // 0) > 0 and $seen > $lastHit then "key" else "empty" end)
          elif .amount == 0 then "empty"
          elif .amount == null then "unknown"
          elif .expires != null and .expires < $today then "expired"
          elif .amount <= .low then "low"
          elif .expires != null and .expires <= $soon then "expiring"
          elif $seen < $now - 14 * 86400 then "old" else "ok" end))
    | sort_by(.state as $s | ($order | index($s)), .label, .id)' <<<"$rows"
}

balances_print() {  # <json 0|1>, rows on stdin
  local rows; rows="$(cat)"
  if [ "$1" = 1 ]; then echo "$rows"; return 0; fi
  if [ "$rows" = "[]" ]; then echo "No accounts yet. Find the services your projects use: deploys balances scan"; return 0; fi
  jq -r '.[] | [.id, .label, (.account // "-"), (if .amount == null then "-" else "\(.amount) \(.currency)" end), (if .seen == null then "-" else (.seen | strftime("%Y-%m-%d")) end),
      (.expires // "-"), .state, (.projects | join(", "))] | @tsv' <<<"$rows" | (printf 'ID\tSERVICE\tACCOUNT\tCREDIT\tAS OF\tEXPIRES\tSTATE\tPROJECTS\n'; cat) | table
}

balances_env() {  # <project>: [{key, targets}], names only
  if [ -n "${DEPLOYS_BALANCES_FIXTURE:-}" ]; then cat "$DEPLOYS_BALANCES_FIXTURE/$1.env" 2>/dev/null; else ( vercel_env_names "$1" ) 2>/dev/null; fi
}
balances_log() {  # <project> <phrase> <since>: JSON lines of the matching production log entries; fails when the logs cannot be read
  if [ -n "${DEPLOYS_BALANCES_FIXTURE:-}" ]; then [ -f "$DEPLOYS_BALANCES_FIXTURE/$1.log" ] || return 1; grep -F -- "$2" "$DEPLOYS_BALANCES_FIXTURE/$1.log" || true; return 0; fi
  local team args=(logs --project "$1" --environment production --since "$3" --query "$2" --limit 1 --json) out
  team="$(vercel_team 2>/dev/null)" || team=""; [ -z "$team" ] || args+=(--scope "$team")
  out="$(vercel_run "${args[@]}" 2>/dev/null)" || return 1
  jq -Rce 'fromjson? | select(.type == "summary")' <<<"$out" >/dev/null || return 1
  jq -Rc 'fromjson? | select(.type == "log")' <<<"$out"
}

balances_lock() { mkdir -p "$CONFIG_DIR/locks"; job_lock_wait "$CONFIG_DIR/locks/balances" 30 || die "balances.json is being changed by another run. Try again."; }
balances_unlock() { job_unlock "$CONFIG_DIR/locks/balances"; }

balances_scan() {  # adds each service a Vercel project uses and no account of that service has yet, as "<service>-unassigned"
  local rows p envs found="[]" n=0 bad=0
  balances_read >/dev/null || return 1
  for p in $(jq -r 'if type == "array" then .[] | select(.platform == "vercel") | .name else empty end' "$CONFIG_DIR/names.json" 2>/dev/null); do
    n=$((n + 1))
    if ! envs="$(balances_env "$p")" || [ -z "$envs" ]; then bad=$((bad + 1)); continue; fi
    found="$(jq -c --arg p "$p" --argjson e "$envs" --argjson svc "$BALANCES_SERVICES" '. + [$svc[] | . as $s
      | select(any($e[]; ((.targets // []) | length == 0 or index("production") != null) and (.key | test($s.env)))) | {service: .id, url, project: $p}]' <<<"$found")"
  done
  [ "$n" -gt 0 ] || die "No Vercel project is known yet. Run: deploys vercel list"
  [ "$bad" -lt "$n" ] || die "The variable names of no project could be read. Check: deploys creds"
  [ "$bad" = 0 ] || echo "Not readable, left out: $bad of $n projects." >&2
  # Read again now, under the lock: the queries above took long, and amounts or projects saved meanwhile must stay.
  balances_lock
  rows="$(balances_read)" || { balances_unlock; return 1; }
  jq -c --argjson f "$found" 'reduce $f[] as $x (.; if any(.[]; .service == $x.service and ((.projects // []) | index($x.project))) then .
      elif any(.[]; .id == $x.service + "-unassigned") then map(if .id == $x.service + "-unassigned" then .projects += [$x.project] else . end)
      else . + [{id: ($x.service + "-unassigned"), service: $x.service, url: $x.url, projects: [$x.project]}] end)' <<<"$rows" | atomic_write "$(balances_file)"
  balances_unlock
}

# balances_since: how far back the hourly check reads the logs: since the last complete check plus an hour of margin, at least
# 2h, at most 72h. A Mac that slept overnight would otherwise miss the refusals of the night and still set "checked" to now.
balances_since() {
  local st c now h; st="$(balances_state_read)" || { echo 2h; return 0; }
  c="$(jq -r '.checked // 0 | if type == "number" then floor else 0 end' <<<"$st" 2>/dev/null)"; now="${DEPLOYS_NOW:-$(date +%s)}"
  case "$c" in ''|*[!0-9]*|0) echo 2h; return 0 ;; esac
  h=$(( (now - c) / 3600 + 2 )); [ "$h" -ge 2 ] || h=2; [ "$h" -le 72 ] || h=72
  echo "${h}h"
}

balances_check() {  # <since>: asks the logs of every project on the list, keeps the time of the newest refusal per project and service
  local rows st p s says line t asked=0 bad=0 newhits='{}'
  rows="$(balances_read)" || return 1; st="$(balances_state_read)" || return 1
  while IFS=$'\t' read -r p s says; do
    [ -n "$p" ] || continue
    asked=$((asked + 1))
    if ! line="$(balances_log "$p" "$says" "$1")"; then bad=$((bad + 1)); echo "The logs of $p could not be read." >&2; continue; fi
    [ -n "$line" ] || continue
    t="$(jq -rs 'map(.data.timestamp | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) | max' <<<"$line" 2>/dev/null)" || continue
    case "$t" in ''|*[!0-9]*) continue ;; esac
    newhits="$(jq -c --arg k "$p:$s" --argjson t "$t" '.[$k] = ([.[$k] // 0, $t] | max)' <<<"$newhits")"
  done < <(jq -r --argjson svc "$BALANCES_SERVICES" '[.[] | . as $r | $svc[] | select(.id == $r.service) as $s | ($r.projects // [])[] | [., $s.id, $s.says]] | unique[] | @tsv' <<<"$rows")
  # Only a check that saw every project counts as one: "checked" must not calm anyone after a failure.
  # The state is read again before it is saved and only hits and checked are mixed in: a key saved while the logs were asked
  # (balances_key writes keyed) must not be overwritten with the old state.
  st="$(balances_state_read)" || return 1
  st="$(jq -c --argjson h "$newhits" '.hits = ((.hits // {}) as $o | reduce ($h | keys[]) as $k ($o; .[$k] = ([.[$k] // 0, $h[$k]] | max)))' <<<"$st")"
  [ "$bad" != 0 ] || [ "$asked" = 0 ] || st="$(jq -c --argjson n "${DEPLOYS_NOW:-$(date +%s)}" '.checked = $n' <<<"$st")"
  atomic_write "$(balances_state)" <<<"$st"
  [ "$bad" = 0 ]
}

balances_set() {  # <id> <option> <value> ...
  local id="$1" k v rows patch='{}'; shift
  [[ "$id" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die_usage "An id has letters, digits, dots, dashes and underscores: $id"
  while [ $# -gt 0 ]; do
    k="${1#--}"; [ $# -ge 2 ] || die_usage "--$k needs a value"; v="$2"; shift 2
    case "$k" in
      amount|low) [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die_usage "--$k needs a number such as 12.50"
        patch="$(jq -c --arg k "$k" --arg v "$v" --argjson n "${DEPLOYS_NOW:-$(date +%s)}" '.[$k] = ($v | tonumber) | if $k == "amount" then .seen = $n | .entered = $n | .fromBilling = false else . end' <<<"$patch")" ;;
      read) [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die_usage "--read needs a number such as 12.50"
        patch="$(jq -c --arg v "$v" --argjson n "${DEPLOYS_NOW:-$(date +%s)}" '.amount = ($v | tonumber) | .seen = $n | .read = true | .fromBilling = true' <<<"$patch")" ;;
      expires) case "$v" in none) v="" ;; [0-9][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9]) ;; *) die_usage "--expires needs a date such as 2027-01-31, or none" ;; esac
        patch="$(jq -c --arg v "$v" '.expires = (if $v == "" then null else $v end)' <<<"$patch")" ;;
      currency) [[ "$v" =~ ^[A-Z]{3}$ ]] || die_usage "--currency needs a code such as USD or EUR"; patch="$(jq -c --arg v "$v" '.currency = $v' <<<"$patch")" ;;
      url) case "$v" in https://*) ;; *) die_usage "--url needs an https address" ;; esac; patch="$(jq -c --arg v "$v" '.url = $v' <<<"$patch")" ;;
      service|account) patch="$(jq -c --arg k "$k" --arg v "$v" '.[$k] = $v' <<<"$patch")" ;;
      projects) patch="$(jq -c --arg v "$v" '.projects = ($v | split(",") | map(gsub("^ +| +$"; "")) | map(select(. != "")) | unique)' <<<"$patch")" ;;
      *) die_usage "Unknown option --$k. See: deploys help balances" ;;
    esac
  done
  balances_lock
  rows="$(balances_read)" || { balances_unlock; return 1; }
  # A new account's service: named, or the first part of the id when that is a known one. Anything else ("my-anthropic")
  # would be saved as a service scan and check never look for.
  if ! jq -e --arg id "$id" --argjson p "$patch" --argjson svc "$BALANCES_SERVICES" 'any(.[]; .id == $id) or (($p.service // "") != "")
      or any($svc[]; .id == ($id | split("-")[0]))' <<<"$rows" >/dev/null; then
    balances_unlock
    die_usage "Which service is '$id'? Say it with --service: $(jq -r 'map(.id) | join(", ")' <<<"$BALANCES_SERVICES"), or a name of your own for another one."
  fi
  # A project spends from one account per service: named here, it leaves the others. An "-unassigned" row left without a project goes.
  # An amount read by the app ends a refusal only when it rose: the page is read every hour, and the same number is no top-up.
  jq -c --arg id "$id" --argjson p "$patch" --argjson svc "$BALANCES_SERVICES" '. as $all
    | (([$all[] | select(.id == $id)][0]) // {id: $id, service: ($id | split("-")[0])}) as $old
    | ($old + ($p | del(.read)) | if $p.read then .entered = (if .amount > ($old.amount // 0) then .seen else ($old.entered // $old.seen // .seen) end) else . end) as $n
    | ($n | .url = (.url // ([$svc[] | select(.id == $n.service) | .url][0]))) as $new
    | [$all[] | select(.id != $id) | if .service == $new.service then .projects = ((.projects // []) - ($new.projects // [])) else . end
        | select((.id | endswith("-unassigned") | not) or (.projects | length) > 0)] + [$new]' <<<"$rows" | atomic_write "$(balances_file)"
  balances_unlock
}

# balances_env_value <project> <variable>: its production value; fails for one Vercel keeps hidden (sensitive).
balances_env_value() {
  local id
  vercel_project_ok "${1:-}"
  id="$(vercel_call "/v10/projects/$1/env" | jq -re --arg k "$2" '[.envs[] | select(.key == $k and ((.target // []) | index("production") != null) and (.gitBranch // "") == "")][0].id')" || return 1
  vercel_call "/v1/projects/$1/env/$id" | jq -re 'select(.type != "sensitive" and .decrypted != false) | .value | strings | select(. != "")'
}
balances_workspace() {  # <project>: the workspace it names with every request to Anthropic
  if [ -n "${DEPLOYS_BALANCES_FIXTURE:-}" ]; then cat "$DEPLOYS_BALANCES_FIXTURE/$1.workspace" 2>/dev/null; else ( balances_env_value "$1" ANTHROPIC_WORKSPACE_ID ) 2>/dev/null; fi
}
balances_workspace_drop() {  # <project>: takes ANTHROPIC_WORKSPACE_ID out of production
  if [ -n "${DEPLOYS_BALANCES_FIXTURE:-}" ]; then rm "$DEPLOYS_BALANCES_FIXTURE/$1.workspace"; return; fi
  local team args=(env rm ANTHROPIC_WORKSPACE_ID --environment production --project "$1" --yes)
  team="$(vercel_team 2>/dev/null)" || team=""; [ -z "$team" ] || args+=(--scope "$team")
  vercel_run "${args[@]}" >/dev/null 2>&1
}
balances_key_ask() {  # <key> [workspace]: "<code>\t<body>" of the smallest question there is; only that shows whether the account has credit
  if [ -n "${DEPLOYS_BALANCES_FIXTURE:-}" ]; then
    if [ -n "${2:-}" ] && [ -f "$DEPLOYS_BALANCES_FIXTURE/key.answer.$2" ]; then cat "$DEPLOYS_BALANCES_FIXTURE/key.answer.$2"; else cat "$DEPLOYS_BALANCES_FIXTURE/key.answer"; fi; return
  fi
  # shellcheck disable=SC2034  # read by ai_key
  local DEPLOYS_ANTHROPIC_API_KEY="$1" AI_WORKSPACE="${2:-}" body; body="$(mktemp)" || return 1
  jq -nc --arg m "$AI_DEFAULT_MODEL" '{model: $m, max_tokens: 1, messages: [{role: "user", content: "Hi"}]}' > "$body"
  ai_http POST /messages "$body"; rm -f "$body"
}
balances_key_put() {  # <project> <variable> <secret 0|1>, the key on stdin
  if [ -n "${DEPLOYS_BALANCES_FIXTURE:-}" ]; then { printf '%s %s ' "$2" "$3"; cat; } > "$DEPLOYS_BALANCES_FIXTURE/$1.key"; return; fi
  local team args=(env update "$2" --environment production --project "$1" --yes)
  [ "$3" = 0 ] || args+=(--sensitive)
  team="$(vercel_team 2>/dev/null)" || team=""; [ -z "$team" ] || args+=(--scope "$team")
  vercel_run "${args[@]}" >/dev/null 2>&1
}
balances_key() {  # <id> <project>, the key on stdin: checked, put into the variable the project already has, never kept here
  local id="$1" p="$2" rows svc envs var secret key ans st ws="" drop=0
  rows="$(balances_read)" || return 1
  svc="$(jq -r --arg i "$id" '.[] | select(.id == $i) | .service' <<<"$rows")"; [ -n "$svc" ] || die "No account '$id'. See: deploys balances"
  [ "$svc" != dataforseo ] || die "DataForSEO takes a login and a password, not one key. Set both at Vercel."
  jq -e --arg p "$p" 'type == "array" and any(.[]; .name == $p and .platform == "vercel")' "$CONFIG_DIR/names.json" >/dev/null 2>&1 || die "No Vercel project '$p'. See: deploys vercel list"
  envs="$(balances_env "$p")" && [ -n "$envs" ] || die "The variable names of $p could not be read. Check: deploys creds"
  IFS=$'\t' read -r var secret < <(jq -r --arg s "$svc" --argjson svc "$BALANCES_SERVICES" '($svc[] | select(.id == $s) | .env) as $re
    | [.[] | select((.key | test($re)) and ((.targets // []) | index("production") != null))][0] // empty
    | [.key, (if (.targets | index("development")) then 0 else 1 end)] | @tsv' <<<"$envs") || true
  [ -n "${var:-}" ] || die "$p has no production variable for this service yet. Create it at Vercel once, then it can be changed here."
  if [ -t 0 ]; then printf 'New key for %s: ' "$var" >&2; IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf '%s' "$key" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  { [ -n "$key" ] && token_chars_ok "$key"; } || die "That does not look like a key. Pipe it in: pbpaste | deploys balances key $id $p"
  if [ "$svc" = anthropic ]; then
    # Asked the way the project asks: a key from another workspace than the one it names is refused there.
    if jq -e 'any(.[]; .key == "ANTHROPIC_WORKSPACE_ID" and ((.targets // []) | index("production") != null))' <<<"$envs" >/dev/null; then
      ws="$(balances_workspace "$p" | tr -d '[:space:]')" && [ -n "$ws" ] && token_chars_ok "$ws" || die "ANTHROPIC_WORKSPACE_ID of $p could not be read, so the key cannot be checked the way $p uses it. Nothing was changed."
    fi
    ans="$(balances_key_ask "$key" "$ws")" || ans=""
    # A key scoped to one workspace needs no ID: another workspace's ID goes with the old key. Only where it is production's alone.
    case "$ans" in 404*[Ww]orkspace*)
      if jq -e '[.[] | select(.key == "ANTHROPIC_WORKSPACE_ID") | .targets] == [["production"]]' <<<"$envs" >/dev/null; then
        ans="$(balances_key_ask "$key")" || ans=""; drop=1
      fi ;;
    esac
    case "$ans" in
      200*) ;;
      *"credit balance is too low"*) die "The account of this key has no credit. Nothing was changed." ;;
      404*[Ww]orkspace*) die "This key does not work in the workspace $p names (ANTHROPIC_WORKSPACE_ID). Nothing was changed. Create the key in that workspace, or remove ANTHROPIC_WORKSPACE_ID from $p at Vercel and save a key scoped to one workspace." ;;
      400*anthropic-workspace-id*) die "This key needs a valid ANTHROPIC_WORKSPACE_ID in $p. Nothing was changed. Create a key scoped to one workspace instead, or set that variable at Vercel." ;;
      401*|403*) die "Anthropic does not accept this key. Nothing was changed." ;;
      *) die "The key could not be checked at Anthropic (answer ${ans%%[!0-9]*}). Nothing was changed." ;;
    esac
  fi
  printf '%s' "$key" | balances_key_put "$p" "$var" "$secret" || die "Vercel did not take the key for $p. Nothing was changed."
  if [ "$drop" = 1 ]; then
    balances_workspace_drop "$p" || die "The key is saved, but ANTHROPIC_WORKSPACE_ID of $p could not be removed. Remove it at Vercel before the next deploy, or the key is refused there."
    echo "ANTHROPIC_WORKSPACE_ID of $p ($ws) belonged to another workspace and is removed." >&2
  fi
  st="$(balances_state_read)" || return 1
  jq -c --arg k "$p:$svc" --argjson n "${DEPLOYS_NOW:-$(date +%s)}" '.keyed[$k] = $n' <<<"$st" | atomic_write "$(balances_state)"
  balances_set "$id" --projects "$(jq -r --arg i "$id" --arg p "$p" '[.[] | select(.id == $i) | (.projects // [])[]] + [$p] | join(",")' <<<"$rows")" || return 1
  echo "$var of $p is changed. It counts from the next production deploy on: deploys deploy $p" >&2
}

x_balances_main() {
  local sub=list js="${json:-0}" id="" a rows e url msg st args=()
  for a in "$@"; do if [ "$a" = --json ]; then js=1; else args+=("$a"); fi; done
  set -- ${args[@]+"${args[@]}"}
  [ $# -eq 0 ] || { sub="$1"; shift; }
  command -v jq >/dev/null 2>&1 || die "deploys balances needs jq"
  case "$sub" in set|remove|open|key) id="${1:-}"; [ -n "$id" ] || die_usage "Usage: deploys balances $sub <id>"; shift ;; esac
  case "$sub" in
    list) rows="$(balances_rows)" || return 1; balances_print "$js" <<<"$rows" ;;
    set) balances_set "$id" "$@" || return 1; rows="$(balances_rows)" || return 1; balances_print "$js" <<<"$rows" ;;
    key)
      [ $# -eq 1 ] || die_usage "Usage: deploys balances key <id> <project>   (the key on stdin)"
      require_write "balances key"
      balances_key "$id" "$1" || return 1; rows="$(balances_rows)" || return 1; balances_print "$js" <<<"$rows" ;;
    remove)
      rows="$(balances_read)" || return 1
      jq -e --arg i "$id" 'any(.[]; .id == $i)' <<<"$rows" >/dev/null || die "No account '$id'. See: deploys balances"
      jq -c --arg i "$id" 'map(select(.id != $i))' <<<"$rows" | atomic_write "$(balances_file)"
      rows="$(balances_rows)" || return 1; balances_print "$js" <<<"$rows" ;;
    open)
      e="$(balances_read | jq -c --arg i "$id" '.[] | select(.id == $i)')"; [ -n "$e" ] || die "No account '$id'. See: deploys balances"
      url="$(jq -r '.url // ""' <<<"$e")"
      case "$url" in https://*) ;; *) die "'$id' has no billing page. Set it: deploys balances set $id --url https://..." ;; esac
      command -v open >/dev/null 2>&1 || die "deploys balances open needs macOS (open)"
      open -a "Google Chrome" "$url" 2>/dev/null || open "$url" || die "The browser could not be opened. The page: $url"
      echo "Opened $url. Sign in there yourself, then enter the credit: deploys balances set $id --amount <n>" ;;
    scan) balances_scan || return 1; balances_check 20h || true; rows="$(balances_rows)" || return 1; balances_print "$js" <<<"$rows" ;;
    watch)
      balances_check "$(balances_since)" || true
      rows="$(balances_rows)" || return 1
      msg="$(jq -r '[.[] | select(.state == "empty" or .state == "key" or .state == "expired" or .state == "low" or .state == "expiring")
        | "\(.label)\(if .account then " (\(.account))" else "" end): \(.state)\(if (.hits | length) > 0 then ", refused in \(.hits | join(", "))" else "" end)"] | join("; ")' <<<"$rows")"
      st="$(balances_state_read)" || return 1
      # The same warning once, not every hour; when it is over, the next one counts as new.
      if [ "$msg" != "$(jq -r '.warned // ""' <<<"$st")" ]; then
        jq -c --arg m "$msg" '.warned = $m' <<<"$st" | atomic_write "$(balances_state)"
        [ -z "$msg" ] || ! declare -F af_notify >/dev/null || af_notify "Credit: $msg" >/dev/null 2>&1
      fi
      [ -z "$msg" ] || { echo "$msg"; return 1; } ;;
    schedule)
      case "${1:-status}" in
        on) job_on app.deploycenter.balances 3600 DeployCenter-balances balances watch && echo "balances watch: every hour." ;;
        off) job_off app.deploycenter.balances; echo "balances watch: schedule off." ;;
        status) if [ -f "$(job_plist app.deploycenter.balances)" ]; then echo "balances watch: scheduled."; else echo "balances watch: not scheduled."; fi ;;
        *) die_usage "Usage: deploys balances schedule on|off|status" ;;
      esac ;;
    *) die_usage "Unknown subcommand $sub. See: deploys help balances" ;;
  esac
}
