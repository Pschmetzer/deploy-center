# shellcheck shell=bash
# lib/x-logins.sh — `deploys logins`: the login hub. One place that says where you are signed in, so a Claude session can
# test an app without anyone typing a password for it.
#
#   deploys logins list [--json]          every platform and app with its state: signed-in, expired or missing
#   deploys logins check [<id>] [--json]  asks the platforms that can be asked (GitHub, Vercel, Render: is the key accepted?)
#   deploys logins open <id>              opens the login page in the browser; YOU sign in there, nobody types it for you
#   deploys logins schedule on [hours]|off|status   runs watch by itself (default every 4 hours)
#   deploys logins watch                  for a schedule: early warning (notification, exit 1) when a login is about to run out
#   deploys logins test list|show|suggest|init|create <project>|--all|remove <project>|approve <project>   a test account per project (lib/logintests.sh)
#   deploys logins account                which account belongs to which service (the plugin hands this to every new session)
#   deploys logins account <id> <account|-> [--url https://…] [--note "text"]   keep it (- forgets it); a new id needs --url
#   deploys logins mark <id>              you say "I am signed in there" (apps in a browser cannot be asked); starts the clock
#
# Entries: GitHub, each platform that is on, one Vercel app per project of names.json (https://<name>.vercel.app), plus
# ${CONFIG_DIR}/logins.json for your own: [{"id","label","url","role","profile"}] (role: the account to use there, profile: the
# Chrome profile folder name to open it in). A line there with the id of a derived one replaces it. Nothing here holds a
# secret: passwords and tokens stay in the browser and the keychain; this file set has only names, URLs and dates.
# State: ${CONFIG_DIR}/logins-state.json {id: epoch of the last time it was seen signed in}; an app counts as signed in for
# DEPLOYS_LOGIN_DAYS days (default 14). Sourced by deploys; Sessions that test in Chrome (the Claude extension) share the signed-in Chrome of the user. The state is read from Chrome itself
# (cookie names and expiry, nothing decrypted, nothing copied), else from `mark`. `schedule on` runs `watch` every few hours. Uses CONFIG_DIR, enabled_providers, die, die_usage, atomic_write, table.
# In Deploy Center's own browser a session can ask for a sign-in (request), read a page (page) and use it (click, type). The app
# answers through the bridge of x-claude.sh and asks the person first (app/SessionLogins.swift); no secret comes back, only
# whether it worked and the visible text. ACCESS in the list: is a login stored in the keychain (yes, no, unknown: app closed).
# request also takes an https address: a site not listed yet becomes an entry (proposed, by) without a login, which the person
# stores in the window that opens; `discarded` there means never propose it again.
# `logins test` makes and keeps a test account per project (lib/logintests.sh): the password only in the keychain, never shown.
# x-command: logins | where you are signed in (platforms and apps), open a login page, let a session ask for a sign-in, test accounts per project; never shows a secret | deploys logins list|check|account|open|mark|watch|request|page|click|type [<id>|https://…] [--session NAME] [--json] | logins test list|show|suggest|init|create <project>|--all|remove <project>|approve <project>

# shellcheck source=lib/logintests.sh
if [ -f "${LIB_DIR:-}/logintests.sh" ]; then . "$LIB_DIR/logintests.sh"; fi

logins_entries() {  # the entries as a JSON array of {id, label, kind, url, role, profile}
  local base="[]" p extra="[]" names="[]"
  base="$(jq -nc '[{id:"github",label:"GitHub",kind:"platform",url:"https://github.com/login"}]')"
  for p in $(enabled_providers 2>/dev/null); do
    case "$p" in
      vercel) base="$(jq -c '. + [{id:"vercel",label:"Vercel",kind:"platform",url:"https://vercel.com/login"}]' <<<"$base")" ;;
      render) base="$(jq -c '. + [{id:"render",label:"Render",kind:"platform",url:"https://dashboard.render.com/login"}]' <<<"$base")" ;;
    esac
  done
  [ -s "$CONFIG_DIR/names.json" ] && names="$(jq -c 'if type == "array" then . else [] end' "$CONFIG_DIR/names.json" 2>/dev/null || echo '[]')"
  base="$(jq -c --argjson n "$names" '. + [$n[] | select(.platform == "vercel" and (.name // "") != "")
    | {id: "vercel:\(.name)", label: .name, kind: "app", url: "https://\(.name).vercel.app"}]' <<<"$base")"
  [ -s "$CONFIG_DIR/logins.json" ] && extra="$(jq -c 'if type == "array" then [.[] | select((.id // "") != "" and (.url // "") != "" and .discarded != true) | .kind = (.kind // "app") | .label = (.label // .id)] else [] end' "$CONFIG_DIR/logins.json" 2>/dev/null || echo '[]')"
  jq -nc --argjson b "$base" --argjson x "$extra" '($x | map(.id)) as $over | [$b[] | select(.id as $i | $over | index($i) | not)] + $x'
}

logins_probe() {  # <id>: 0 when the platform accepts its key; the key is never printed
  case "$1" in
    github) command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1 ;;
    vercel) declare -F vercel_ready >/dev/null && ( vercel_ready ) >/dev/null 2>&1 ;;
    render) declare -F render_ready >/dev/null && ( render_ready ) >/dev/null 2>&1 ;;
    *) return 2 ;;   # an app in a browser cannot be asked
  esac
}

# What Chrome itself says, without decrypting anything: the cookie file lists host, name and expiry in the clear (only the
# values are encrypted). A cookie that looks like a login (session, auth, token, sid, login) and has not expired means "signed in
# in Chrome": ok, soon (runs out within 3 days) or gone. It is a hint, not proof: the site may have ended that session.
# {"<id>": "ok|soon|gone"}; empty when there is no Chrome or no sqlite3.
logins_chrome() {  # <entries JSON>
  local dir="${DEPLOYS_CHROME_DIR:-$HOME/Library/Application Support/Google/Chrome}" t f n=0 out
  command -v sqlite3 >/dev/null 2>&1 || { echo '{}'; return 0; }
  t="$(mktemp -d)" || { echo '{}'; return 0; }
  for f in "$dir"/Default/Network/Cookies "$dir"/Profile*/Network/Cookies "$dir"/Default/Cookies "$dir"/Profile*/Cookies; do
    [ -f "$f" ] || continue
    n=$((n + 1)); cp "$f" "$t/c$n.db" 2>/dev/null && sqlite3 "$t/c$n.db" "select host_key, name, expires_utc from cookies" 2>/dev/null | tr '|' '\t' >> "$t/all.tsv"
  done
  if [ -s "$t/all.tsv" ]; then
    out="$(jq -Rn --argjson ents "$1" --argjson now "$(date +%s)" '
      [inputs | split("\t") | select(length == 3) | select(.[1] | test("sess|auth|token|sid|login|logged"; "i")) | {h: .[0], e: (.[2] | tonumber)}] as $c
      | def covers($host): (.h | ltrimstr(".")) as $k | ($host == $k) or (($host | endswith("." + $k)) and (($k | split(".") | length) >= 2) and ((["vercel.app","onrender.com","github.io"] | index($k)) | not));
        def exp: if .e == 0 then $now + 99999999 else (.e / 1000000 - 11644473600) end;
        [$ents[] | . as $en | (.url | capture("^https?://(?<h>[^/:]+)").h) as $host
          | ([$c[] | select(covers($host)) | exp]) as $x
          | select($x | length > 0)
          | {key: $en.id, value: (if ($x | max) > $now + 259200 then "ok" elif ($x | max) > $now then "soon" else "gone" end)}] | from_entries' < "$t/all.tsv" 2>/dev/null)" || out='{}'
  else out='{}'; fi
  rm -rf "$t"; [ -n "$out" ] || out='{}'; echo "$out"
}

logins_rows() {  # entries + state → rows with .state (signed-in|expiring|expired|missing) and .seen (epoch or null)
  local st="{}" days="${DEPLOYS_LOGIN_DAYS:-14}"
  case "$days" in ''|*[!0-9]*) days=14 ;; esac
  [ -s "$CONFIG_DIR/logins-state.json" ] && st="$(jq -c 'if type == "object" then . else {} end' "$CONFIG_DIR/logins-state.json" 2>/dev/null || echo '{}')"
  local ents ch; ents="$(logins_entries)"; ch="$(logins_chrome "$ents")"
  jq -c --argjson c "$ch" --argjson s "$st" --argjson d "$days" --argjson now "$(date +%s)" \
    '[.[] | .seen = ($s[.id] // null) | .source = (if $c[.id] then "chrome" else "mark" end) | .state = (if $c[.id] == "ok" then "signed-in" elif $c[.id] == "soon" then "expiring" elif $c[.id] == "gone" then "expired" elif .seen == null then "missing" elif ($now - .seen) > ($d * 86400) then "expired" elif ($now - .seen) > (($d - 3) * 86400) then "expiring" else "signed-in" end)]' <<<"$ents"
}

logins_stamp() {  # <id>: now as the last time it was seen signed in
  local st="{}"; [ -s "$CONFIG_DIR/logins-state.json" ] && { st="$(jq -c 'if type == "object" then . else {} end' "$CONFIG_DIR/logins-state.json" 2>/dev/null)" || die "$CONFIG_DIR/logins-state.json could not be read (damaged JSON): fix it or move it away."; }
  jq -c --arg i "$1" --argjson t "$(date +%s)" '.[$i] = $t' <<<"$st" | atomic_write "$CONFIG_DIR/logins-state.json"
  chmod 600 "$CONFIG_DIR/logins-state.json" 2>/dev/null || true
}

# logins_notify: rows on stdin. One notification per entry and state (expiring, expired), not one per run;
# signed in again, and the next time it runs out is news again. What was said: logins-notified.json.
logins_notify() {
  local f="$CONFIG_DIR/logins-notified.json" rows old new news
  rows="$(cat)"
  old="$(jq -c 'objects' "$f" 2>/dev/null)" || old=""; [ -n "$old" ] || old='{}'
  news="$(jq -r --argjson o "$old" '.[] | select((.seen != null or .source == "chrome") and .state != "signed-in" and $o[.id] != .state) | "\(.label): \(.state)"' <<<"$rows")"
  new="$(jq -c --argjson o "$old" 'reduce .[] as $r ($o; if $r.state == "signed-in" then del(.[$r.id]) elif $r.seen != null or $r.source == "chrome" then .[$r.id] = $r.state else . end)' <<<"$rows")"
  [ "$new" = "$old" ] || atomic_write "$f" <<<"$new"
  [ -z "$news" ] || ! declare -F af_notify >/dev/null || af_notify "Sign in again (one place: deploys logins open <id>): $(tr '\n' ' ' <<<"$news")" >/dev/null 2>&1
}

logins_print() {  # rows on stdin, json: 0|1
  local rows; rows="$(cat)"
  if [ "${1:-0}" = 1 ]; then echo "$rows"; return 0; fi
  jq -r '.[] | [.label, .kind, (.role // "-"), .state, (if .seen == null then "-" else (.seen | strftime("%Y-%m-%d")) end), (.access // "-")] | @tsv' <<<"$rows" \
    | (printf 'NAME\tKIND\tACCOUNT\tSTATE\tLAST SEEN\tACCESS\n'; cat) | table
}

logins_access() {  # sets rows: + .access (yes|no|unknown: login stored in the keychain) and .browser (state in the app's browser)
  local a='{}'
  # The app itself asks with DEPLOYS_CALLER=app and knows both.
  if [ "${DEPLOYS_CALLER:-}" != app ] && [ -d "$(xclaude_dir)/inbox" ] && xclaude_app \
     && xclaude_ask 5 "$(jq -c '{cmd: "login-stored", entries: [.[] | {id, url}]}' <<<"$rows")" 2>/dev/null; then
    a="$(jq -c 'if .ok then . else {} end' <<<"$XCLAUDE_OUT" 2>/dev/null || echo '{}')"
  fi
  rows="$(jq -c --argjson a "$a" 'map(.id as $i | .access = (if .kind != "app" then null elif $a.stored[$i] == true then "yes" elif $a.stored[$i] == false then "no" else "unknown" end)
    | .browser = ($a.browser[$i] // null)
    # What a page in the app really showed beats the guess from cookie names.
    | if $a.checked[$i] then .checked = $a.checked[$i] | .state = (if $a.checked[$i] == "signed-in" then "signed-in" elif .state == "missing" and .browser != "expired" then "missing" else "expired" end) else . end)' <<<"$rows")"
}

logins_propose() {  # <host> <url> <session> <discarded true|false>: a site a session asked for becomes an entry, never with a secret
  local f="$CONFIG_DIR/logins.json" have="[]"
  [ ! -s "$f" ] || have="$(cat "$f")"
  jq --arg h "$1" --arg u "$2" --arg s "$3" --argjson d "$4" \
    '. + [{id: $h, label: $h, url: $u, proposed: true, by: $s} + (if $d then {discarded: true} else {} end)]' <<<"$have" | atomic_write "$f"
  chmod 600 "$f" 2>/dev/null || true
}

logins_wait() {  # <id> [--timeout SEC]: until the site is really signed in. One sign-in request at most; a waiting page is not reloaded.
  local js="${json:-0}" who="" id="" max=100 url req r="" asked=false end left said=0 u="Usage: deploys logins wait <id> [--timeout SEC] [--session NAME] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) js=1 ;;
      --timeout) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; max="$2"; shift ;;
      --session) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; who="$2"; shift ;;
      -*) die_usage "Unknown option $1. $u" ;;
      *) [ -z "$id" ] || die_usage "$u"; id="$1" ;;
    esac
    shift
  done
  case "$max" in ''|*[!0-9]*) die_usage "--timeout takes seconds. $u" ;; esac
  [ -n "$id" ] || die_usage "$u"
  url="$(logins_url "$id")"; [ -n "$url" ] || die "No login entry '$id'. See: deploys logins list"
  [ -n "$who" ] || who="$(basename "$PWD")"
  req="$(jq -nc --arg u "$url" --arg s "$who" --arg a "$(logins_entries | jq -r --arg i "$id" '[.[] | select(.id == $i) | .role // ""][0] // ""')" \
    '{cmd: "login-check", url: $u, session: $s, account: $a, proposed: false, reload: false}')"
  end=$(($(date +%s) + max))
  while :; do
    xclaude_ask 60 "$req" || return 1
    r="$(jq -r '.result // "failed"' <<<"$XCLAUDE_OUT")"
    case "$r" in
      signed-in) if [ "$js" = 1 ]; then printf '%s\n' "$XCLAUDE_OUT"; else echo "Signed in: $id"; fi; return 0 ;;
      signed-out|needs-person|unknown) ;;
      *) echo "logins wait: $(jq -r '.error // "failed"' <<<"$XCLAUDE_OUT")" >&2; return 1 ;;
    esac
    left=$((end - $(date +%s))); [ "$left" -gt 0 ] || break
    # A line at once and every 30 s, so a waiting session sees what it waits for.
    if [ "$(date +%s)" -ge "$said" ]; then
      said=$(($(date +%s) + 30))
      echo "logins wait: $id is $r$([ "$r" != needs-person ] || printf ' (%s)' "$(jq -r '.error // ""' <<<"$XCLAUDE_OUT")"), waiting up to $left s more" >&2
    fi
    # "needs-person": the page already waits for the person, asking again would load it anew.
    if [ "$r" = signed-out ] && [ "$asked" = false ]; then
      asked=true
      require_write "logins wait"
      [ "$left" -le 720 ] || left=720
      if xclaude_ask "$left" "$(jq -c '.cmd = "login-request"' <<<"$req")"; then
        r="$(jq -r '.result // "failed"' <<<"$XCLAUDE_OUT")"
        case "$r" in denied|discarded|refused) echo "logins wait: $(jq -r '.error // "refused"' <<<"$XCLAUDE_OUT")" >&2; return 1 ;; esac
      fi
      continue
    fi
    sleep "${DEPLOYS_LOGIN_POLL:-5}"
  done
  if [ "$js" = 1 ]; then printf '%s\n' "$XCLAUDE_OUT"; else echo "logins wait: $id is not signed in after $max seconds ($r)." >&2; fi
  return 3
}

logins_session() {  # <request|page|click|type> <json 0|1> <session name> <id> [args…]: one request to the app
  local sub="$1" js="$2" who="$3" id="${4:-}" acc="" path="" field="" text="" url="" host="" new=false re req u="Usage: deploys logins request <id>|https://… [/path] | page <id> [/path] | click <id> <text> [<text in the same row>] | type <id> <field> <text> | show <id>"
  [ "$#" -ge 4 ] && [ -n "$id" ] || die_usage "$u"
  shift 4
  case "$sub" in
    request|page) [ "$#" -le 1 ] || die_usage "$u"; path="${1:-}"; case "$path" in ''|/*) ;; *) die_usage "The path starts with /. $u" ;; esac ;;
    click) [ "$#" -ge 1 ] && [ "$#" -le 2 ] && [ -n "$1" ] || die_usage "$u"; text="$1"; field="${2:-}" ;;
    type) [ "$#" -eq 2 ] && [ -n "$1" ] || die_usage "$u"; field="$1"; text="$2" ;;
    show) [ "$#" -eq 0 ] || die_usage "$u" ;;
  esac
  [ "$sub" = page ] || [ "$sub" = show ] || require_write "logins $sub"
  case "$sub:$id" in request:http://*|request:https://*)
    url="${id%%[?#]*}"; re='^https://([A-Za-z0-9-]+\.)+[A-Za-z][A-Za-z0-9-]+(/[^[:space:]]*)?$'
    [[ "$url" =~ $re ]] || die "Only a plain https address of a site can be asked for."
    host="$(cut -d/ -f3 <<<"$url" | tr '[:upper:]' '[:lower:]')"
    [ ! -s "$CONFIG_DIR/logins.json" ] || jq -e 'type == "array"' "$CONFIG_DIR/logins.json" >/dev/null 2>&1 \
      || die "$CONFIG_DIR/logins.json could not be read (damaged JSON): fix it or move it away."
    id="$(logins_entries | jq -r --arg h "$host" '[.[] | select((.url | split("/")[2] // "" | ascii_downcase) == $h) | .id][0] // ""')"
    if [ -z "$id" ]; then
      [ ! -s "$CONFIG_DIR/logins.json" ] || ! jq -e --arg h "$host" 'any(.[]; .id == $h and .discarded == true)' "$CONFIG_DIR/logins.json" >/dev/null \
        || die "The person discarded $host: do not ask for it again."
      new=true; id="$host"
    fi ;;
  esac
  [ -n "$url" ] || url="$(logins_url "$id")"
  [ -n "$url" ] || die "No login entry '$id'. See: deploys logins list"
  [ -z "$path" ] || url="$(logins_origin "$url")$path"
  [ -n "$who" ] || who="$(basename "$PWD")"
  acc="$(logins_entries | jq -r --arg i "$id" '[.[] | select(.id == $i) | .role // ""][0] // ""')"
  req="$(jq -nc --arg a "$acc" --arg c "login-$sub" --arg u "$url" --arg s "$who" --arg t "$text" --arg f "$field" --argjson r "$([ -n "$path" ] && echo true || echo false)" --argjson p "$new" \
    '{cmd: $c, url: $u, session: $s, text: $t, field: $f, reload: $r, proposed: $p, account: $a}')"
  # The person has five minutes for each question; click may ask two.
  xclaude_ask 720 "$req" || return 1
  if [ "$new" = true ]; then
    case "$(jq -r '.result // "refused"' <<<"$XCLAUDE_OUT")" in
      refused) ;;
      discarded) logins_propose "$host" "$url" "$who" true ;;
      *) logins_propose "$host" "$url" "$who" false ;;
    esac
  fi
  if [ "$js" = 1 ]; then printf '%s\n' "$XCLAUDE_OUT"; jq -e '.ok' >/dev/null <<<"$XCLAUDE_OUT"; return $?; fi
  jq -e '.ok' >/dev/null <<<"$XCLAUDE_OUT" || { echo "logins $sub: $(jq -r '.error // "failed"' <<<"$XCLAUDE_OUT")" >&2; return 1; }
  case "$sub" in
    request) if [ "$(jq -r .result <<<"$XCLAUDE_OUT")" = signed-in ]; then echo "Signed in. See the page: deploys logins page $id"
             elif [ "$(jq -r .result <<<"$XCLAUDE_OUT")" = filled-user ]; then echo "Filled in the user name; there is no password field on that page yet. The person goes on in Deploy Center."
             else echo "Filled in. The person presses the sign-in button themselves."; fi ;;
    page) jq -r '"\(.title)\n\(.url)\n\(if .signInForm then "(a password field is on this page: only the person acts here)\n" else "" end)\n\(.text)\(if .truncated then "\n(cut)" else "" end)\(if (.fields | length) > 0 then "\n\nFields: " + (.fields | join(" | ")) else "" end)\(if (.buttons // [] | length) > 0 then "\n\nButtons without a text: " + (.buttons | join(" | ")) else "" end)"' <<<"$XCLAUDE_OUT" ;;
    click) echo "Clicked. See the page: deploys logins page $id" ;;
    type) echo "Typed. Nothing was submitted." ;;
    show) echo "Shown in Deploy Center: $id" ;;
  esac
}

logins_handover() {  # <from id> </path> <to id> </path> --show T --field T --save T: the app moves a key; this only learns whether it worked
  local js="${json:-0}" who="" show="" field="" save="" from to req p args u="Usage: deploys logins handover <from id> </path> <to id> </path> --show <button that shows the key> --field <password field> --save <button> [--session NAME] [--json]"
  args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) js=1 ;;
      --show|--field|--save|--session) [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "$1 needs a value"
        case "$1" in --show) show="$2" ;; --field) field="$2" ;; --save) save="$2" ;; *) who="$2" ;; esac; shift ;;
      -*) die_usage "Unknown option $1. $u" ;;
      *) args=(${args[@]+"${args[@]}"} "$1") ;;
    esac
    shift
  done
  [ "${#args[@]}" -eq 4 ] && [ -n "$show" ] && [ -n "$field" ] && [ -n "$save" ] || die_usage "$u"
  for p in "${args[1]}" "${args[3]}"; do case "$p" in /*) ;; *) die_usage "The path starts with /. $u" ;; esac; done
  require_write "logins handover"
  from="$(logins_url "${args[0]}")"; [ -n "$from" ] || die "No login entry '${args[0]}'. See: deploys logins list"
  to="$(logins_url "${args[2]}")"; [ -n "$to" ] || die "No login entry '${args[2]}'. See: deploys logins list"
  req="$(jq -nc --arg u "$(logins_origin "$from")${args[1]}" --arg t "$(logins_origin "$to")${args[3]}" --arg s "${who:-$(basename "$PWD")}" --arg b "$show" --arg f "$field" --arg v "$save" \
    '{cmd: "login-handover", url: $u, to: $t, session: $s, show: $b, field: $f, save: $v}')"
  xclaude_ask 720 "$req" || return 1
  if [ "$js" = 1 ]; then printf '%s\n' "$XCLAUDE_OUT"; jq -e '.ok' >/dev/null <<<"$XCLAUDE_OUT"; return $?; fi
  jq -e '.ok' >/dev/null <<<"$XCLAUDE_OUT" || { echo "logins handover: $(jq -r '.error // "failed"' <<<"$XCLAUDE_OUT")" >&2; return 1; }
  echo "Handed over and pressed \"$save\". See whether the page took it: deploys logins page ${args[2]} ${args[3]}"
}

logins_url() { logins_entries | jq -r --arg i "$1" '[.[] | select(.id == $i) | .url][0] // ""'; }  # <id>
logins_origin() { sed 's|^\([a-z]*://[^/?#]*\).*|\1|' <<<"$1"; }  # <url>

logins_accounts() {  # <entries JSON>: one line per entry with an account or a note
  jq -r '.[] | select((.role // "") != "" or (.note // "") != "") | "- \(.label) (\(.id)): \(.role // "account not known")\(if (.url // "") != "" then " · \(.url)" else "" end)\(if (.note // "") != "" then " · \(.note)" else "" end)"' <<<"$1"
}

logins_account() {  # [<id> <account|-> [--url URL] [--note TEXT]]: which account belongs to a service; never a password
  local f="$CONFIG_DIR/logins.json" ents have="[]" id="" acc="" url="" note="" n=0 u="Usage: deploys logins account [<id> <account|-> [--url https://…] [--note TEXT]] [--json]" re='^https://[^[:space:]]+$'
  ents="$(logins_entries)"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --url) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; url="$2"; shift ;;
      --note) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; note="$2"; shift ;;
      --*) die_usage "Unknown option $1. $u" ;;
      *) n=$((n + 1)); case "$n" in 1) id="$1" ;; 2) acc="$1" ;; *) die_usage "$u" ;; esac ;;
    esac
    shift
  done
  if [ "$n" = 0 ]; then
    [ -z "$url$note" ] || die_usage "$u"
    if [ "${json:-0}" = 1 ]; then jq -c '[.[] | select((.role // "") != "" or (.note // "") != "") | {id, label, url, account: (.role // null), note: (.note // null)}]' <<<"$ents"
    else logins_accounts "$ents"; fi
    return 0
  fi
  [ "$n" = 2 ] && [ -n "$id" ] && [ -n "$acc" ] || die_usage "$u"
  require_write "logins account"
  case "$id$acc$url$note" in *[[:cntrl:]]*) die "One line each, please." ;; esac
  [ -z "$url" ] || [[ "$url" =~ $re ]] || die "The address must start with https://"
  if [ -s "$f" ]; then
    jq -e 'type == "array"' "$f" >/dev/null 2>&1 || die "$f could not be read (damaged JSON): fix it or move it away."
    have="$(cat "$f")"
  fi
  [ -n "$url" ] || jq -e --arg i "$id" 'any(.[]; .id == $i)' <<<"$ents" >/dev/null || die "No login entry '$id'. Add it with --url https://…"
  # An entry deploys derives itself (a platform, a Vercel app) is copied once, then the line here replaces it.
  jq --argjson e "$ents" --arg i "$id" --arg a "$acc" --arg u "$url" --arg n "$note" '
    (first(.[] | select(.id == $i)) // first($e[] | select(.id == $i)) // {id: $i, label: $i}) as $old
    | ($old + (if $u != "" then {url: $u} else {} end) + (if $n != "" then {note: $n} else {} end)
        | if $a == "-" then del(.role, .note) else .role = $a end | del(.discarded)) as $new
    | if any(.[]; .id == $i) then map(if .id == $i then $new else . end) else . + [$new] end' <<<"$have" | atomic_write "$f"
  chmod 600 "$f" 2>/dev/null || true
  if [ "$acc" = - ]; then echo "Forgotten: the account of $id."; else echo "Kept: $id uses $acc."; fi
}

x_logins_main() {
  local sub="${1:-list}" js=0 id="" a who="" usage="Usage: deploys logins list|check|account|open|mark|watch|request|wait|page|click|type|show|handover [<id>] [--session NAME] [--json]" rows e url prof
  [ "$#" -eq 0 ] || shift
  if [ "$sub" = test ]; then declare -F logins_test_main >/dev/null || die "logins test needs lib/logintests.sh next to deploys."; logins_test_main "$@"; return $?; fi
  if [ "$sub" = account ]; then command -v jq >/dev/null 2>&1 || die "deploys logins needs jq"; logins_account "$@"; return $?; fi
  if [ "$sub" = wait ]; then command -v jq >/dev/null 2>&1 || die "deploys logins needs jq"; logins_wait "$@"; return $?; fi
  if [ "$sub" = handover ]; then command -v jq >/dev/null 2>&1 || die "deploys logins needs jq"; logins_handover "$@"; return $?; fi
  case "$sub" in request|page|click|type|show)
    local args; args=()
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --json) js=1 ;;
        --session) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; who="$2"; shift ;;
        --session=*) who="${1#*=}" ;;
        # deploys itself takes the "--" away and leaves endopts=1.
        -*) [ "${endopts:-0}" = 1 ] || die_usage "Unknown option $1 (a text that starts with - goes after --). $usage"
            args=(${args[@]+"${args[@]}"} "$1") ;;
        *) args=(${args[@]+"${args[@]}"} "$1") ;;
      esac
      shift
    done
    [ "${json:-0}" != 1 ] || js=1
    logins_session "$sub" "$js" "$who" ${args[@]+"${args[@]}"}; return $? ;;
  esac
  for a in "$@"; do case "$a" in --json) js=1 ;; -*) die_usage "Unknown option $a. $usage" ;; *) id="$a" ;; esac; done
  [ "${json:-0}" != 1 ] || js=1
  command -v jq >/dev/null 2>&1 || die "deploys logins needs jq"
  rows="$(logins_rows)"
  case "$sub" in
    -h|--help|help) echo "$usage"; echo "Sessions: check the sign-in yourself (logins page <id>, logins wait <id>); do not ask the person whether they are signed in."; return 0 ;;
    list) logins_access; logins_print "$js" <<<"$rows" ;;
    check)
      local ids; ids="$(jq -r '.[] | select(.kind == "platform") | .id' <<<"$rows")"
      [ -z "$id" ] || ids="$id"
      for a in $ids; do jq -e --arg i "$a" 'any(.[]; .id == $i)' <<<"$rows" >/dev/null || die "No login entry '$a'. See: deploys logins list"
        if logins_probe "$a"; then logins_stamp "$a"; fi; done
      logins_rows | logins_print "$js" ;;
    open)
      [ -n "$id" ] || die_usage "$usage"
      e="$(jq -c --arg i "$id" '.[] | select(.id == $i)' <<<"$rows")"; [ -n "$e" ] || die "No login entry '$id'. See: deploys logins list"
      url="$(jq -r '.url' <<<"$e")"; prof="$(jq -r '.profile // ""' <<<"$e")"
      case "$url" in https://*|http://localhost*) ;; *) die "Only https addresses are opened ($url)." ;; esac
      command -v open >/dev/null 2>&1 || die "deploys logins open needs macOS (open)"
      # The user's own Chrome (the Claude extension lives there too), in the entry's profile if it names one.
      if [ -n "$prof" ]; then open -na "Google Chrome" --args "--profile-directory=$prof" "$url"; else open -a "Google Chrome" "$url"; fi
      echo "Opened $url. Sign in there yourself, then: deploys logins mark $id" ;;
    schedule)   # schedule on [hours, default 4] | off | status: runs `logins watch` by itself (launchd, or the cron line it prints)
      case "$id" in
        off) job_off app.deploycenter.logins; echo "logins watch: schedule off." ;;
        status) if [ -f "$(job_plist app.deploycenter.logins)" ]; then echo "logins watch: scheduled."; else echo "logins watch: not scheduled."; fi ;;
        *) case "${id:-on}" in on) hrs=4 ;; *[!0-9]*|0) die_usage "Usage: deploys logins schedule on|off|status" ;; *) hrs="$id" ;; esac
           job_on app.deploycenter.logins "$((hrs * 3600))" DeployCenter-logins logins watch && echo "logins watch: every $hrs hours." ;;
      esac ;;
    watch)   # for a schedule: warns early (notification, exit 1) about anything that was signed in and is about to run out or has
      for a in $(jq -r '.[] | select(.kind == "platform") | .id' <<<"$rows"); do if logins_probe "$a"; then logins_stamp "$a"; fi; done
      rows="$(logins_rows)"
      e="$(jq -r '.[] | select((.seen != null or .source == "chrome") and .state != "signed-in") | "\(.label): \(.state)"' <<<"$rows")"
      logins_notify <<<"$rows"
      [ -z "$e" ] && return 0
      echo "$e"; return 1 ;;
    mark)
      [ -n "$id" ] || die_usage "$usage"
      jq -e --arg i "$id" 'any(.[]; .id == $i)' <<<"$rows" >/dev/null || die "No login entry '$id'. See: deploys logins list"
      logins_stamp "$id"; logins_rows | logins_print "$js" ;;
    *) die_usage "Unknown subcommand $sub. $usage" ;;
  esac
}
