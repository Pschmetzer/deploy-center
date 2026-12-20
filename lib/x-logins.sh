# shellcheck shell=bash
# lib/x-logins.sh — `deploys logins`: the login hub. One place that says where you are signed in, so a Claude session can
# test an app without anyone typing a password for it.
#
#   deploys logins list [--json]          every platform and app with its state: signed-in, expired or missing
#   deploys logins check [<id>] [--json]  asks the platforms that can be asked (GitHub, Vercel, Render: is the key accepted?)
#   deploys logins open <id>              opens the login page in the browser; YOU sign in there, nobody types it for you
#   deploys logins schedule on [hours]|off|status   runs watch by itself (default every 4 hours)
#   deploys logins watch                  for a schedule: early warning (notification, exit 1) when a login is about to run out
#   deploys logins mark <id>              you say "I am signed in there" (apps in a browser cannot be asked); starts the clock
#
# Entries: GitHub, each platform that is on, one Vercel app per project of names.json (https://<name>.vercel.app), plus
# ${CONFIG_DIR}/logins.json for your own: [{"id","label","url","role","profile"}] (role: the test account, profile: the
# Chrome profile folder name to open it in). A line there with the id of a derived one replaces it. Nothing here holds a
# secret: passwords and tokens stay in the browser and the keychain; this file set has only names, URLs and dates.
# State: ${CONFIG_DIR}/logins-state.json {id: epoch of the last time it was seen signed in}; an app counts as signed in for
# DEPLOYS_LOGIN_DAYS days (default 14). Sourced by deploys; Sessions that test in Chrome (the Claude extension) share the signed-in Chrome of the user. The state is read from Chrome itself
# (cookie names and expiry, nothing decrypted, nothing copied), else from `mark`. `schedule on` runs `watch` every few hours. Uses CONFIG_DIR, enabled_providers, die, die_usage, atomic_write, table.
# x-command: logins | where you are signed in (platforms and apps), open a login page; never shows or types a secret | deploys logins list|check|open|mark|watch [<id>] [--json]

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
  [ -s "$CONFIG_DIR/logins.json" ] && extra="$(jq -c 'if type == "array" then [.[] | select((.id // "") != "" and (.url // "") != "") | .kind = (.kind // "app") | .label = (.label // .id)] else [] end' "$CONFIG_DIR/logins.json" 2>/dev/null || echo '[]')"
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

logins_print() {  # rows on stdin, json: 0|1
  local rows; rows="$(cat)"
  if [ "${1:-0}" = 1 ]; then echo "$rows"; return 0; fi
  jq -r '.[] | [.label, .kind, (.role // "-"), .state, (if .seen == null then "-" else (.seen | strftime("%Y-%m-%d")) end)] | @tsv' <<<"$rows" \
    | (printf 'NAME\tKIND\tACCOUNT\tSTATE\tLAST SEEN\n'; cat) | table
}

x_logins_main() {
  local sub="${1:-list}" js=0 id="" a usage="Usage: deploys logins list|check|open|mark|watch [<id>] [--json]" rows e url prof
  [ "$#" -eq 0 ] || shift
  for a in "$@"; do case "$a" in --json) js=1 ;; -*) die_usage "Unknown option $a. $usage" ;; *) id="$a" ;; esac; done
  [ "${json:-0}" != 1 ] || js=1
  command -v jq >/dev/null 2>&1 || die "deploys logins needs jq"
  rows="$(logins_rows)"
  case "$sub" in
    -h|--help|help) echo "$usage"; return 0 ;;
    list) logins_print "$js" <<<"$rows" ;;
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
      [ -z "$e" ] && return 0
      echo "$e"; ! declare -F af_notify >/dev/null || af_notify "Sign in again (one place: deploys logins open <id>): $(tr '\n' ' ' <<<"$e")" >/dev/null 2>&1
      return 1 ;;
    mark)
      [ -n "$id" ] || die_usage "$usage"
      jq -e --arg i "$id" 'any(.[]; .id == $i)' <<<"$rows" >/dev/null || die "No login entry '$id'. See: deploys logins list"
      logins_stamp "$id"; logins_rows | logins_print "$js" ;;
    *) die_usage "Unknown subcommand $sub. $usage" ;;
  esac
}
