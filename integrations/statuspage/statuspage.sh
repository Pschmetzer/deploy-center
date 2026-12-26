#!/bin/bash
# statuspage.sh — a static "what shipped when" page: index.html, feed.xml (Atom), feed.json (JSON Feed) and status.json.
#
#   integrations/statuspage/statuspage.sh [--config statuspage.json] [--out public] [--no-check] [--no-notes]
#
# Only the projects named in the config are shown (an allowlist: nothing else leaks). For each:
# the live deploy, its state and time, and what is merged but not live yet (`deploys notes`).
# Below that, the last deploys from the app's journal. With a `url` for a project, the site is
# checked once while the page is made. Nothing is deployed; the files go to any static host.
#
# A project may list `components` (each a name and a url, checked on its own), and the config may list
# `maintenance` windows (title, start, end, optional id, note, projects). Both feeds carry stable ids.
# A hand-written note per project: notes/<name>.txt next to the config, shown on its card (and as `notice` in status.json).
#
# Env: DEPLOYS            the CLI to call (default: deploys on PATH)
#      DEPLOYS_JOURNAL    the journal (default: the app's, in ~/Library/Application Support)
#      STATUSPAGE_NOW     the time to make the page for, in seconds since 1970 (tests; default: now)
set -euo pipefail
DEPLOYS="${DEPLOYS:-deploys}"
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../lib/projects.sh
. "$here/../lib/projects.sh"

config="statuspage.json"; out="public"; check=1; notes=1
now="${STATUSPAGE_NOW:-$(date +%s)}"; case "$now" in ''|*[!0-9]*) echo "STATUSPAGE_NOW must be seconds since 1970." >&2; exit 1 ;; esac
while [ $# -gt 0 ]; do
  case "$1" in
    --config) config="${2:?--config needs a file}"; shift ;;
    --out) out="${2:?--out needs a folder}"; shift ;;
    --no-check) check=0 ;;
    --no-notes) notes=0 ;;
    -h|--help) sed -n '2,/^set /p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option $1" >&2; exit 1 ;;
  esac
  shift
done

[ -f "$config" ] || { echo "No config at $config. Start from integrations/statuspage/statuspage.example.json." >&2; exit 1; }
cfg="$(jq -c '
  if type != "object" then error("the config must be a JSON object") else . end
  | {title: (.title // "Deploys"),
     description: (.description // ""),
     # Only an http(s) address without spaces or quotes: it goes into the links and ids of the feed.
     baseUrl: ((.baseUrl // "") | if . == "" or test("^https?://[^\\s\"<>]+$") then . else error("baseUrl must be an http(s) address") end),
     # strict: for a page anyone may see. Implies hideMessages, no inline script (status.js beside the page,
     # so a Content-Security-Policy of script-src 'self' holds) and a noindex robots tag.
     strict: (.strict // false),
     hideMessages: ((.hideMessages // false) or (.strict // false)),
     showAuthors: (.showAuthors // false),
     # Opt-in: per project the titles of the pull requests that went live lately (from the journal), never with hideMessages.
     shipped: (.shipped == true and ((.hideMessages // false) or (.strict // false) | not)),
     timeline: (.timeline // 30),
     # At most this many entries per project, so one busy project does not push the others out of the list.
     timelinePerProject: (.timelinePerProject // 10),
     # A bar of the last days per project from the same entries (each day: deploys and failures), 0 for none; 90 at most.
     historyDays: ((.historyDays // 30) | if type == "number" and . >= 0 and . <= 90 then floor else error("historyDays must be a number from 0 to 90") end),
     # The language of the page: its texts, the feed titles and "Updated" in status.json. A list (["en", "de"])
     # makes one page each from the same checks: the first beside the others, each other one in a folder of its name.
     lang: ((.lang // "en") | if type == "array" then . else [.] end
       | if length > 0 and all(.[]; . == "en" or . == "de") and (unique | length) == length then . else error("lang must be en, de or a list of them, each once") end),
     # Your own wording for any text of the page (keys as in the text table below, e.g. "live", "failed",
     # "recent", "noDeploys"): replaces the text of the chosen language. Plain strings only.
     texts: ((.texts // {}) | if type == "object" and all(.[]; type == "string") then . else error("texts must map text keys to strings") end),
     # After this many hours the page warns that it is old (it is made by a job that may have stopped).
     staleHours: ((.staleHours // 48) | if type == "number" and . > 0 then . else error("staleHours must be a positive number") end),
     journal: (.journal // null),
     # Days of site checks kept in checks.jsonl beside the page, for the uptime on each card (0: none kept).
     # Opt-in: the days left on the TLS certificate of each url (deploys certs), on its card.
     certs: (.certs == true),
     uptimeDays: ((.uptimeDays // 90) | if type == "number" and . >= 0 and . <= 365 then floor else error("uptimeDays must be a number from 0 to 365") end),
     # Planned maintenance: {title, start, end, id?, note?, projects?}. Times like 2027-01-05T22:00:00Z.
     # Without projects the window concerns every project. The id keeps the feed entry the same when
     # the title changes; without one it is made from the title and the start day.
     maintenance: ((.maintenance // []) | if type == "array" then . else error("maintenance must be a list") end
       | map(if type == "object" and (.title | type) == "string" and (.start | type) == "string" and (.end | type) == "string" then
               {id: (.id // null | if . == null or (type == "string" and test("^[A-Za-z0-9._-]+$")) then . else error("a maintenance id may hold letters, digits and . _ - only") end),
                title, note: (.note // ""),
                start: (.start | sub("\\.[0-9]+Z$"; "Z") | (fromdateiso8601? // error("maintenance start must look like 2027-01-05T22:00:00Z"))),
                end: (.end | sub("\\.[0-9]+Z$"; "Z") | (fromdateiso8601? // error("maintenance end must look like 2027-01-05T22:00:00Z"))),
                projects: ((.projects // []) | map(tostring))}
               | if .end <= .start then error("a maintenance window must end after it starts") else . end
             else error("each maintenance window needs a title, a start and an end") end)),
     # "name", "platform/name" or {name, platform?, label?, url?, components?}
     projects: ((.projects // []) | map(
        if type == "string" then
          (if test("^[a-z][a-z0-9]*/[^/]") then {platform: split("/")[0], name: (split("/")[1:] | join("/"))} else {name: .} end) + {components: []}
        elif type == "object" and (.name | type) == "string" then {name, platform: (.platform // null), label: (.label // null), url: (.url // null),
          # What "up" means for its url beyond the HTTP code: {status: 200, contains: "Welcome", maxMs: 1500}.
          expect: ((.expect // null) | if . == null then null
            elif type == "object" and ((.status // 200) | type) == "number" and ((.contains // "") | type) == "string" and ((.maxMs // 0) | type) == "number"
            then {status: (.status // null), contains: (.contains // null | if . == "" then null else . end), maxMs: (.maxMs // null)}
            else error("expect must be {status?: number, contains?: text, maxMs?: number}") end),
          # Parts of one project (website, API, login ...), each with an address that is checked on its own.
          components: ((.components // []) | if type == "array" and all(.[]; type == "object" and (.name | type) == "string" and (.url | type) == "string") then map({name, url}) else error("components must be a list of {name, url}") end)}
        else error("each project is a name or an object with a name") end))}' "$config")" \
  || { echo "Could not read $config" >&2; exit 1; }
[ "$(jq '.projects | length' <<<"$cfg")" -gt 0 ] || { echo "No projects in $config: the page shows only the ones listed there." >&2; exit 1; }

journal="${DEPLOYS_JOURNAL:-$(jq -r '.journal // empty' <<<"$cfg")}"
# The CLI's own default: the app's folder on a Mac, the config folder elsewhere (a Linux runner, the Docker cron image).
if [ -z "$journal" ]; then
  if [ "$(uname)" = Darwin ]; then journal="$HOME/Library/Application Support/app.deploycenter.mac/journal.jsonl"
  else journal="${DEPLOYS_CONFIG:-$HOME/.config/deploys}/journal.jsonl"; fi
fi
journal="${journal/#\~/$HOME}"

# Every project the CLI can read, kept to the allowlist (in its order). Only the fields listed
# here go any further: no repo, no commit SHA, no error text.
picked="$(all_projects | jq -c --argjson cfg "$cfg" '. as $all | [$cfg.projects[] as $p
  | ($all | map(select(.name == $p.name and ($p.platform == null or .platform == $p.platform))) | .[0]) as $x
  | if $x == null then {name: $p.name, label: ($p.label // $p.name), platform: $p.platform, url: $p.url, found: false}
    else {name: $x.name, label: ($p.label // $x.name), platform: $x.platform, url: $p.url, found: true,
          at: (($x.liveAt // $x.lastAt // 0) | if . > 0 then . else null end),
          message: $x.lastMsg, changed: ($x.changed // false), pendingCommits: $x.pendingCommits,
          state: ((($x.lastState // "") | ascii_downcase) as $s
            | if $x.building then "building"
              elif ($x.liveAt // $x.lastAt // 0) == 0 then "never"
              # Render: the newest attempt failed, the one before is still live.
              elif ($x.phase // "") == "failed" or ($s | test("fail|error|crash|unhealthy|degraded|abandon|reject")) then (if $x.liveAt then "live-failed" else "failed" end)
              else "live" end)} end]')"

# What is merged but not live: `deploys notes` lines "- message (#12) – author".
notes_of() {
  local md
  md="$("$DEPLOYS" notes "$1" 2>/dev/null </dev/null)" || return 0
  printf '%s\n' "$md" | awk '/^Dependency updates:/ {dep=1; next} /^- / {sub(/^- /, ""); print (dep ? "dep\t" : "msg\t") $0}'
}
# A redirect target that points into this machine or its network (localhost, loopback, link-local, private
# ranges, .local/.internal names, a bare host name) is not followed: the page's author lists public sites,
# a redirect must not be able to make the runner call an address behind its firewall.
public_url() {
  local host
  case "$1" in https://*|http://*) ;; *) return 1 ;; esac
  host="$(printf '%s' "$1" | sed -E 's#^[a-zA-Z]+://([^/?#]*@)?##; s#[/?#].*$##')"
  case "$host" in \[*) return 1 ;; esac
  host="$(printf '%s' "${host%%:*}" | tr 'A-Z' 'a-z')"; host="${host%.}"
  # An address written as numbers must be the plain a.b.c.d form: curl also reads 0x7f.1, 0177.0.0.1 or 2130706433
  # as 127.0.0.1, and those would slip past the ranges below. (A name that resolves to a private address is not
  # caught here but by redirect_pin, for redirect targets; the page's author picks the first URL.)
  if printf '%s' "$host" | grep -Eq '^[0-9a-fx.]+$' && ! printf '%s' "$host" | grep -Eq '[g-wyz]|[a-f][a-f0-9]*[a-f]$'; then
    printf '%s' "$host" | grep -Eq '^(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])(\.(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])){3}$' || return 1
  fi
  case "$host" in
    ''|localhost|*.localhost|*.local|*.internal|*.lan|*.home|*.corp|127.*|10.*|192.168.*|169.254.*|0.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*) return 1 ;;
    *.*) return 0 ;;
    *) return 1 ;;
  esac
}
# The addresses a name has, one per line; nothing without a resolver or an answer (curl may still reach it by a proxy).
addresses_of() {
  if command -v getent >/dev/null 2>&1; then getent ahosts "$1" 2>/dev/null | awk '{ print $1 }' | sort -u || true
  elif command -v dscacheutil >/dev/null 2>&1; then dscacheutil -q host -a name "$1" 2>/dev/null | awk '/^ip(v6)?_address:/ { print $2 }' | sort -u || true
  fi
}
private_address() {
  case "$1" in
    ::ffff:*.*) private_address "${1#::ffff:}" ;;
    *:*) case "$1" in ::*|f[cd]*|fe[89a-f]*|ff*|64:ff9b:*|2002:*) return 0 ;; *) return 1 ;; esac ;;
    *) ! public_url "http://$1/" ;;
  esac
}
# redirect_pin <url>: a redirect target's name can point anywhere (127.0.0.1.nip.io, or DNS that answers differently the
# second time). Fails when an address of it is private, or none can be looked up (nothing was checked then); else prints
# curl's --connect-to values that hold curl to the addresses checked here, one a line, IPv4 and IPv6 in turn (four at most).
# Nothing for an address written as numbers: public_url has judged it.
redirect_pin() {
  local a host port ip v4="" v6=""
  case "$1" in https://*) port=443 ;; *) port=80 ;; esac
  a="${1#*://}"; a="${a%%[/?#]*}"; a="${a##*@}"; host="${a%%:*}"; [ "$host" = "$a" ] || port="${a##*:}"
  case "$port" in ""|*[!0-9]*) return 0 ;; esac
  [[ ! "$host" =~ ^[0-9.]+$ ]] || return 0
  for ip in $(addresses_of "$host"); do
    ! private_address "$ip" || return 1
    case "$ip" in *:*) v6="$v6$host:$port:[$ip]:$port"$'\n' ;; *) v4="$v4$host:$port:$ip:$port"$'\n' ;; esac
  done
  [ -n "$v4$v6" ] || return 1
  # In turn, so that many addresses of one family cannot push the other one out of the four.
  { printf '%s' "$v4" | awk '{ print 2 * NR - 1, $0 }'; printf '%s' "$v6" | awk '{ print 2 * NR, $0 }'; } | sort -n | head -n 4 | cut -d' ' -f2-
}
# The host of an address, lower case, without user and port.
host_of() { local a="${1#*://}"; a="${a%%[/?#]*}"; a="${a##*@}"; printf '%s' "${a%%:*}" | tr 'A-Z' 'a-z'; }
# Whether the configured page itself is inside (a name that resolves to a private address): then redirects there are the operator's own.
inside_page() { local ip; for ip in $(addresses_of "$(host_of "$1")"); do ! private_address "$ip" || return 0; done; return 1; }
# One site check: HTTP code and seconds. 2xx and 3xx count as up, and 401/403 too (a login
# wall answers, so the site is up). At most 5 redirects, followed by hand: http and https only, and only to public hosts.
check_of() {  # check_of <url> [file for the body]: the body only when the config asks to look for a text in it
  local r code try url hop out secs total body="${2:-/dev/null}" pins pin args inside=0 first
  first="$(host_of "$1")"; ! inside_page "$1" || inside=1
  for try in 1 2; do
    url="$1"; total=0; r="000 0"; pins=""
    for hop in 1 2 3 4 5 6; do
      # One try per checked address, until one answers (no pin: a single try).
      out=""
      while IFS= read -r pin; do
        args=(); [ -z "$pin" ] || args=(--connect-to "$pin")
        out="$(curl -sS ${args[@]+"${args[@]}"} -o "$body" --max-filesize 5000000 -A 'deploy-center-statuspage' --proto '=http,https' --max-time 10 \
          -w '%{http_code} %{time_total} %{redirect_url}' -- "$url" 2>/dev/null </dev/null)" && break
        out=""
      done <<< "$pins"
      [ -n "$out" ] || { r="000 $total"; break; }
      code="${out%% *}"; secs="${out#* }"; secs="${secs%% *}"
      total="$(awk -v a="$total" -v b="$secs" 'BEGIN { printf "%.3f", a + b }')"
      r="$code $total"
      case "$code" in
        301|302|303|307|308)
          url="${out#* * }"
          # No Location (or none worth following): the answer is the redirect itself, which counts as up.
          if [ "$hop" = 6 ] || [ -z "$url" ] || [ "$url" = "$out" ]; then break; fi
          public_url "$url" || { r="000 $total"; break; }
          pins=""
          if [ "$inside" = 0 ] && [ "$(host_of "$url")" != "$first" ]; then
            pins="$(redirect_pin "$url")" || { r="000 $total"; break; }
          fi ;;
        *) break ;;
      esac
    done
    code="${r%% *}"
    # Up (2xx, 3xx, 401, 403) answers at once; anything else gets one more try after a pause, so one
    # dropped packet does not put "not reachable" on a public page.
    case "$code" in 2??|3??|401|403) break ;; esac
    [ "$try" = 1 ] && sleep "${STATUSPAGE_RETRY_WAIT:-2}"
  done
  echo "$r"
}

# The newest entries first, at most timelinePerProject of each project, then timeline in all.
cap_timeline='sort_by(.at) | reverse
  | (reduce .[] as $e ({n: {}, out: []}; ($e.name + "/" + ($e.platform // "")) as $k
      | if (.n[$k] // 0) < $cfg.timelinePerProject then .n[$k] += 1 | .out += [$e] else . end) | .out) | .[0:$cfg.timeline]'
tmp_hist="$(mktemp)"; trap 'rm -f "$tmp_hist"' EXIT
extra='{}'
# Site checks run eight at a time, each up to about two minutes in the worst case: the whole
# round gets a budget (STATUSPAGE_CHECK_BUDGET seconds, default 480); a site not reached by then
# is left unchecked (no card line) and said on stderr, so the job still ends in time.
check_start=$SECONDS; budget="${STATUSPAGE_CHECK_BUDGET:-480}"; case "$budget" in ''|*[!0-9]*) budget=480 ;; esac
# One site check as JSON ({up, code, ms}), or null when nothing is checked: --no-check, no address, or the budget is used up.
site_check() {  # site_check <what> <url> [expect JSON]
  local code secs found=null exp="${3:-null}" bodyf=""
  if [ "$check" != 1 ] || [ -z "$2" ]; then echo null; return 0; fi
  if [ $((SECONDS - check_start)) -ge "$budget" ]; then
    echo "Site check of $1 skipped: the ${budget}s budget for site checks is used up (STATUSPAGE_CHECK_BUDGET)." >&2
    echo null; return 0
  fi
  # The config's own address is checked anyway (an intranet page is fine), but a slipped-in localhost should be seen.
  public_url "$2" || echo "Site check of $1: its url points into this machine or a private network; checked anyway." >&2
  [ "$exp" = null ] || [ "$(jq -r '.contains // empty' <<<"$exp")" = "" ] || bodyf="$(mktemp)"
  read -r code secs <<<"$(check_of "$2" "${bodyf:-/dev/null}")"
  if [ -n "$bodyf" ]; then
    if grep -qF -- "$(jq -r .contains <<<"$exp")" "$bodyf" 2>/dev/null; then found=true; else found=false; fi
    rm -f "$bodyf"
  fi
  # Up: 2xx, 3xx, 401, 403, or exactly the status the config expects; and the text, when one is expected. Slower
  # than maxMs is still up, but "slow" on the card.
  jq -n -c --arg code "$code" --arg s "$secs" --argjson e "$exp" --argjson found "$found" '($code | tonumber? // 0) as $c
    | (($s | tonumber? // 0) * 1000 | round) as $ms
    | (if $e != null and $e.status != null then $c == $e.status else (($c >= 200 and $c < 400) or $c == 401 or $c == 403) end) as $codeok
    | {up: ($codeok and $found != false), code: $c, ms: $ms}
    + (if $codeok and $found == false then {reason: "text"} elif ($codeok | not) and $e != null and $e.status != null and $c > 0 then {reason: "status"} else {} end)
    + (if $e != null and $e.maxMs != null and $codeok and $found != false and $ms > $e.maxMs then {slow: true} else {} end)'
}
# Every check first, eight at a time, each answer into its own file ("<project>" or "<project>.<component>").
checks="$(mktemp -d)"; trap 'rm -f "$tmp_hist"; rm -rf "$checks"' EXIT
jobs_run=0
jq -r --argjson c "$cfg" 'def line: map(tostring | gsub("[\n\u001f]"; " ")) | join("\u001f");
    to_entries[] | .key as $i | $c.projects[$i] as $conf
    | ([$i, .value.name, (.value.url // ""), ($conf.expect // null | tojson)] | line),
      ($conf.components | to_entries[] | ["\($i).\(.key)", "\($conf.name) / \(.value.name)", .value.url, "null"] | line)' <<<"$picked" > "$checks/jobs"
while IFS=$'\x1f' read -r key what curl_ expect; do
  site_check "$what" "$curl_" "$expect" > "$checks/$key" &
  jobs_run=$((jobs_run + 1)); [ $((jobs_run % 8)) != 0 ] || wait
done < "$checks/jobs"
wait
checked() { if [ -s "$checks/$1" ]; then cat "$checks/$1"; else echo null; fi; }
cert_jq='to_entries | map(.key as $i | .value as $v
        | (($v.url // "") | sub("^[a-z]+://"; "") | sub("[/?#].*$"; "") | sub(":[0-9]*$"; "")) as $h
        | first($certs[] | select(.host == $h and .name == $v.name and .platform == $v.platform and .daysLeft != null))
        | {($i | tostring): .daysLeft}) | add // {}'
# Only the certificate of a configured url's own host: the platform's other addresses stay off the page.
certdays='{}'
if [ "$check" = 1 ] && [ "$(jq -r .certs <<<"$cfg")" = true ]; then
  # Exit 1 means one runs out soon; the list is there all the same.
  certs="$("$DEPLOYS" certs --json 2>/dev/null </dev/null)" || true
  if jq -e 'type == "array"' >/dev/null 2>&1 <<<"$certs"; then
    certdays="$(jq -c --argjson certs "$certs" "$cert_jq" <<<"$picked")"
  else
    echo "The certificates could not be read (deploys certs --json); the page leaves them out." >&2
  fi
fi

while IFS=$'\t' read -r i name changed plat url; do
  n='[]'; comps='[]'
  # platform:name, as the history below asks: a name on two platforms must not bring the other one's commits.
  ref="$name"; [ "$plat" = - ] || ref="$plat:$name"
  if [ "$notes" = 1 ] && [ "$changed" = true ]; then
    # A CLI with `notes --json` gives the author as a field; an older one only Markdown lines.
    if nj="$("$DEPLOYS" notes "$ref" --json 2>/dev/null </dev/null)" && jq -e '.commits | type == "array"' >/dev/null 2>&1 <<<"$nj"; then
      n="$(jq -c '[.commits[] | {kind: (if .bot then "dep" else "msg" end),
            text: ((.message // "") + (if .pr and .bot != true then " (#\(.pr))" else "" end)), author: (.author // null)}]' <<<"$nj")"
    else
      n="$(notes_of "$ref" | jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t") | {kind: .[0], text: (.[1:] | join("\t")), author: false})')"
    fi
  fi
  c="$(checked "$i")"
  # The components of this project (the config's list is in the order of the projects), each checked on its own.
  j=0
  while IFS= read -r cname; do
    comps="$(jq -c --arg n "$cname" --argjson c "$(checked "$i.$j")" '. + [{name: $n, check: $c}]' <<<"$comps")"
    j=$((j + 1))
  done < <(jq -r --argjson i "$i" '.projects[$i].components[].name | gsub("\n"; " ")' <<<"$cfg")
  # A note you write by hand (IDEEN-12 E #59): notes/<name>.txt next to the config ("Known issue: …"), plain text, the
  # first 1000 characters; a name with other characters than letters, digits, . _ - has none.
  notice=""; nf="$(dirname "$config")/notes/$name.txt"
  if [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] && [ -f "$nf" ] && [ ! -L "$nf" ]; then notice="$(head -c 1000 "$nf" | tr -d '\000-\010\013-\037')"; fi
  extra="$(jq -c --arg i "$i" --argjson n "$n" --argjson c "$c" --argjson k "$comps" --arg t "$notice" '. + {($i): {notes: $n, check: $c, components: $k, notice: (if ($t | gsub("\\s"; "")) == "" then null else ($t | sub("\\s+$"; "")) end)}}' <<<"$extra")"
done < <(jq -r 'to_entries[] | [.key, .value.name, (.value.changed // false), ((.value.platform // "") | if . == "" then "-" else . end), (.value.url // "")] | @tsv' <<<"$picked")

# The journal: one JSON object per line, oldest first (app/Journal.swift). Lines that do not
# read are skipped. Only live and failed deploys of listed projects; never the `detail` text.
timeline='[]'; allrows='[]'
if [ ! -f "$journal" ]; then
  # No journal (CI, another machine): the platforms' own history, from a CLI with history --json.
  # live and failed only; a provider without a history, or an older CLI, adds nothing. Production only: a preview is
  # marked in target (Vercel), env (Cloudflare preview, Coolify pr-12) or trigger (Netlify). More than 10 are read,
  # so previews do not crowd out the real deploys.
  : > "$tmp_hist"
  while IFS=$'\t' read -r name plat label; do
    h="$("$DEPLOYS" history "$plat:$name" 50 --json 2>/dev/null </dev/null)" || continue
    jq -c --arg n "$name" --arg p "$plat" --arg l "$label" '.[]? | select(type == "object" and (.at | type) == "number")
      | select((.target // "production") == "production" and ((.env // "") | test("^(preview|pr-[0-9]+)$") | not)
          and .trigger != "deploy-preview" and .trigger != "branch-deploy")
      | ((.state // "") | ascii_downcase) as $s
      # deactivated (Render) and superseded (DigitalOcean) were live once, so not the phase: it calls them canceled.
      | (if ($s | test("fail|error|crash|unhealthy|degraded|abandon|reject")) then "failed" elif ($s | test("^(ready|live|success|succeeded|succeed|deployed|active|healthy|finished|finalized|deactivated|superseded)$")) then "live" else empty end) as $r
      | {at, name: $n, platform: $p, result: $r, seconds: null, label: $l}' <<<"$h" >> "$tmp_hist" 2>/dev/null || true
  done < <(jq -r '.[] | select(.found) | [.name, .platform, .label] | @tsv' <<<"$picked")
  allrows="$(jq -s -c '.' "$tmp_hist")"
  timeline="$(jq -c --argjson cfg "$cfg" "$cap_timeline" <<<"$allrows")"
elif [ -f "$journal" ]; then
  allrows="$(jq -R -c 'fromjson? // empty' "$journal" | jq -s -c --argjson cfg "$cfg" '
    map(select(type == "object" and (.result == "live" or .result == "failed")) | . as $e
        | select(any($cfg.projects[]; .name == $e.name and (.platform == null or .platform == $e.platform)))
        | {at: ((.at // "") | sub("\\.[0-9]+"; "") | fromdateiso8601? // null), name, platform, result,
           seconds: (.seconds | if type == "number" then round else null end),
           label: ((.name as $n | .platform as $pl | $cfg.projects | map(select(.name == $n and (.platform == null or .platform == $pl))) | .[0].label) // .name)}
        | select(.at != null))')"
  timeline="$(jq -c --argjson cfg "$cfg" "$cap_timeline" <<<"$allrows")"
fi

# "shipped": true adds the titles of the newest merged pull requests that went live, per project name.
shipped='{}'
if [ "$(jq -r .shipped <<<"$cfg")" = true ] && [ -f "$journal" ]; then
  shipped="$(jq -R -c 'fromjson? // empty' "$journal" | jq -s -c '
    map(select(type == "object" and (.prs | type) == "array" and .result != "failed" and .result != "cancelled" and .result != "skipped"))
    | group_by(.name) | map({key: (.[0].name // "" | tostring),
        value: ([.[] | (.at // "") as $at | .prs[] | {n, title: ((.title // "") | tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:120]), at: $at}]
                | unique_by(.n) | sort_by(.at, .n) | reverse | .[0:10] | map(.title) | map(select(length > 0)))}) | from_entries')" || shipped='{}'
  [ -n "$shipped" ] || shipped='{}'
fi

# The page's texts, English and German (config "lang").
texts='{
 "en": {"updated":"Updated","depUpdate":"Dependency update: ","never":"never","live":"Live","liveFailed":"Live · last deploy failed",
        "failed":"Failed","building":"Deploying","notYet":"Not deployed yet","unknown":"Unknown","feed":"Feed","projects":"Projects",
        "unread":"Could not be read just now.","lastDeploy":"Last deploy","siteUp":"Site up","siteDown":"Site not reachable","siteSlow":"Site slow","siteNoText":"Site answers, but not with the expected page","certLeft":"TLS certificate: {n} days left","certExpired":"TLS certificate has expired",
        "uptime":"{p} % up in {n} days","lastDown":"last down",
        "maintenance":"Maintenance","maintScheduled":"Scheduled","maintActive":"In progress","maintCompleted":"Completed","maintAffects":"Affects",
        "maintAll":"all projects","siteMaint":"Not reachable during planned maintenance","maintVerb":"maintenance","jsonFeed":"JSON feed",
        "next":"Coming next","shipped":"Recently shipped","waiting":"Changes waiting to ship.","recent":"Recent deploys","noDeploys":"No deploys recorded yet.",
        "wentLive":"went live","deployFailed":"deploy failed","siteDownVerb":"is not reachable","tookSeconds":"took","footerUtc":"Made with Deploy Center. Times in UTC.",
        "footer":"Made with Deploy Center.","stale":"This page was last made {n} hours ago and may be out of date.",
        "staleDays":"This page was last made {n} days ago and may be out of date.",
        "historyOf":"The last {n} days","historyFailed":"{k} of {n} days with a failed deploy","historyClean":"No failed deploy in {n} days",
        "dayDeploys":"deploys","dayFailed":"failed","dayNone":"no deploy"},
 "de": {"updated":"Aktualisiert","depUpdate":"Abhängigkeit aktualisiert: ","never":"nie","live":"Live","liveFailed":"Live · letzter Deploy fehlgeschlagen",
        "failed":"Fehlgeschlagen","building":"Wird deployt","notYet":"Noch nicht deployt","unknown":"Unbekannt","feed":"Feed","projects":"Projekte",
        "unread":"Ließ sich gerade nicht lesen.","lastDeploy":"Letzter Deploy","siteUp":"Seite erreichbar","siteDown":"Seite nicht erreichbar","siteSlow":"Seite langsam","siteNoText":"Seite antwortet, aber nicht mit der erwarteten Seite","certLeft":"TLS-Zertifikat: noch {n} Tage","certExpired":"TLS-Zertifikat ist abgelaufen",
        "uptime":"{p} % erreichbar in {n} Tagen","lastDown":"zuletzt nicht erreichbar",
        "maintenance":"Wartung","maintScheduled":"Geplant","maintActive":"Läuft","maintCompleted":"Abgeschlossen","maintAffects":"Betrifft",
        "maintAll":"alle Projekte","siteMaint":"Während der geplanten Wartung nicht erreichbar","maintVerb":"Wartung","jsonFeed":"JSON-Feed",
        "next":"Als Nächstes","shipped":"Zuletzt ausgeliefert","waiting":"Änderungen warten darauf, live zu gehen.","recent":"Letzte Deploys","noDeploys":"Noch keine Deploys aufgezeichnet.",
        "wentLive":"ging live","deployFailed":"Deploy fehlgeschlagen","siteDownVerb":"ist nicht erreichbar","tookSeconds":"dauerte","footerUtc":"Erstellt mit Deploy Center. Zeiten in UTC.",
        "footer":"Erstellt mit Deploy Center.","stale":"Diese Seite wurde vor {n} Stunden zuletzt erstellt und ist vielleicht nicht aktuell.",
        "staleDays":"Diese Seite wurde vor {n} Tagen zuletzt erstellt und ist vielleicht nicht aktuell.",
        "historyOf":"Die letzten {n} Tage","historyFailed":"An {k} von {n} Tagen ein fehlgeschlagener Deploy","historyClean":"Kein fehlgeschlagener Deploy in {n} Tagen",
        "dayDeploys":"Deploys","dayFailed":"fehlgeschlagen","dayNone":"kein Deploy"}}'
mkdir -p "$out"
# Uptime: every run adds its site checks (one line per project with a url) to checks.jsonl beside the page and keeps
# uptimeDays of them; each card then says how often its site was up over 30 and 90 days, and when it was last down.
# A check during planned maintenance does not count against it. --no-check reads the file but adds nothing.
udays="$(jq .uptimeDays <<<"$cfg")"; uhist='[]'
if [ "$udays" -gt 0 ]; then
  unew='[]'
  [ "$check" != 1 ] || unew="$(jq -n -c --argjson p "$picked" --argjson x "$extra" --argjson now "$now" \
    '[$p | to_entries[] | ($x[.key | tostring].check) as $c | select($c != null) | {at: $now, p: .value.label, pl: (.value.platform // ""), up: $c.up, ms: $c.ms}]')"
  uhist="$( { [ ! -f "$out/checks.jsonl" ] || jq -R -c 'fromjson? // empty' "$out/checks.jsonl"; jq -c '.[]' <<<"$unew"; } \
    | jq -s -c --argjson now "$now" --argjson d "$udays" 'map(select(type == "object" and (.at | type) == "number" and (.p | type) == "string"
        and (.up | type) == "boolean" and .at > $now - $d * 86400 and .at <= $now))')"
fi
# The files are made in a folder of their own inside --out and moved over at the end, each with one mv: a web
# server never serves a half-written page, and a step that fails leaves the old page as it was.
stage="$(mktemp -d "$out/.statuspage.XXXXXX")"; trap 'rm -f "$tmp_hist"; rm -rf "$stage" "$checks"' EXIT
[ "$udays" = 0 ] || jq -c '.[]' <<<"$uhist" > "$stage/checks.jsonl"
# render <folder> <config for this language> <links to the other pages>: status.json, the page and the feeds.
render() {
local dir="$1" cfg="$2" other="$3" L
L="$(jq -c --argjson o "$(jq -c .texts <<<"$cfg")" --arg l "$(jq -r .lang <<<"$cfg")" '.[$l] + $o' <<<"$texts")"
mkdir -p "$dir"
# status.json is the source for the page and the feed.
jq -n --argjson cfg "$cfg" --argjson p "$picked" --argjson x "$extra" --argjson t "$timeline" --argjson all "$allrows" --argjson shipped "$shipped" --argjson L "$L" --argjson now "$now" --slurpfile uh "$([ "$udays" = 0 ] && echo /dev/null || echo "$stage/checks.jsonl")" --argjson certdays "$certdays" '
  def updated: $L.updated;
  # A card is a platform and a label: two projects of one name on two platforms never share days or uptime.
  # A row without a platform (checks.jsonl of an older version) is matched by the label alone.
  def of($v): . == null or . == "" or ($v.platform // "") == "" or ascii_downcase == ($v.platform | ascii_downcase);
  def pct: if length == 0 then null else ((map(select(.up)) | length) * 1000 / length | round / 10) end;
  def slug: ascii_downcase | gsub("[^a-z0-9]+"; "-") | sub("^-+"; "") | sub("-+$"; "");
  # A window is scheduled, active or completed; a completed one stays for a week.
  def mstate: if $now < .start then "scheduled" elif $now < .end then "active" else "completed" end;
  def concerns($v): (.projects | length) == 0 or any(.projects[]; . == $v.label or . == $v.name);
  [$cfg.maintenance[] | . + {state: mstate} | select(.state != "completed" or $now - .end <= 604800)] as $maint
  # A check that failed while a window is active is planned, not an outage.
  | def during($v; $c): if $c != null and $c.up == false and any($maint[]; .state == "active" and concerns($v)) then $c + {maintenance: true} else $c end;
  # author false: a Markdown line "msg – author" (an older CLI), cut at the last " – ".
  def strip_author($a): if $a == false then (if $cfg.showAuthors then . else sub(" – [^–]*$"; "") end)
                        elif $cfg.showAuthors and $a != null then . + " – " + $a else . end;
  {schema: 1, "$schema": "https://deploycenter.app/schema/statuspage-status.schema.json", title: $cfg.title, description: $cfg.description, generatedAt: $now, lang: $cfg.lang, staleHours: $cfg.staleHours,
   url: ($cfg.baseUrl | if . != "" and (endswith("/") | not) then . + "/" else . end),
   projects: [$p | to_entries[] | .value as $v | ($x[.key | tostring] // {notes: [], check: null}) as $e
     | {name: $v.label, platform: $v.platform, state: (if $v.found then $v.state else "unknown" end),
        at: $v.at,
        message: (if $v.found | not then null elif $cfg.hideMessages then (if $v.at then updated else null end) else $v.message end),
        waiting: ($v.changed // false),
        notice: ($e.notice // null),
        shipped: ($shipped[$v.name] // []),
        next: (if $cfg.hideMessages then (if ($e.notes | length) > 0 then [updated] else [] end)
               else ($e.notes | map(if .kind == "dep" then $L.depUpdate + (.author as $a | .text | strip_author($a)) else (.author as $a | .text | strip_author($a)) end)) end),
        check: during($v; $e.check),
        certDays: $certdays[.key | tostring],
        # Share of site checks that were up (per cent, one decimal) over 30 and 90 days, from checks.jsonl.
        uptime: ([$uh[] | select(.p == $v.label and (.pl | of($v)))] | if length == 0 then null else
          {d30: (map(select(.at > $now - 30 * 86400)) | pct), d90: (map(select(.at > $now - 90 * 86400)) | pct),
           checks: length, lastDown: (map(select(.up | not) | .at) | max)} end),
        # Parts of the project that are checked on their own.
        components: [($e.components // [])[] | {name, check: during($v; .check)}],
        maintenance: any($maint[]; .state == "active" and concerns($v)),
        # The last historyDays days (UTC), oldest first: deploys that went live and failures of each day.
        history: (if $cfg.historyDays == 0 then null
          else ((($now / 86400 | floor) - $cfg.historyDays + 1) * 86400) as $from
          | [$all[] | select(.label == $v.label and (.platform | of($v)) and .at >= $from and .at <= $now)] as $mine
          | [range(0; $cfg.historyDays) | ($from + . * 86400) as $d | ($d | strftime("%Y-%m-%d")) as $day
              | {day: $day, live: ([$mine[] | select(.result == "live" and (.at | strftime("%Y-%m-%d")) == $day)] | length),
                 failed: ([$mine[] | select(.result == "failed" and (.at | strftime("%Y-%m-%d")) == $day)] | length)}] as $bars
          | {days: $cfg.historyDays, failedDays: ([$bars[] | select(.failed > 0)] | length),
             deployDays: ([$bars[] | select(.live > 0)] | length), bars: $bars} end)}],
   maintenance: [$maint[] | . as $m | {id: (.id // ((.title | slug) + "-" + (.start | strftime("%Y%m%d")))), title, note, start, end, state,
                  projects: [$p[] | . as $pv | select($m | concerns($pv)) | .label]}],
   timeline: [$t[] | {name: .label, platform, result, at, seconds}]}' > "$dir/status.json"

# --- index.html: one file, no external assets, light and dark, readable on a phone ---
jq -r --arg css "$(cat "$here/page.css")" --argjson L "$L" --arg lang "$(jq -r .lang <<<"$cfg")" --argjson other "$other" '
  def h: tostring | @html;
  # 99.5 on an English page, 99,5 on a German one
  def pct: tostring | if $lang == "de" then sub("\\."; ",") else . end;
  def iso: todate;
  def when: if . then "<time datetime=\"\(iso)\">\(strftime("%Y-%m-%d %H:%M UTC"))</time>" else $L.never end;
  def dur: if . == null then "" elif . < 60 then "\(.) s" else "\((. / 60) | floor) min \(. % 60) s" end;
  def badge: {live: ["ok", $L.live], "live-failed": ["warn", $L.liveFailed], failed: ["bad", $L.failed],
               building: ["busy", $L.building], never: ["muted", $L.notYet], unknown: ["muted", $L.unknown]}[.]
             // ["muted", .];
  "<!doctype html>",
  "<html lang=\"\(.lang)\"><head><meta charset=\"utf-8\">",
  "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">",
  "<meta name=\"color-scheme\" content=\"light dark\">",
  "<title>\(.title | h)</title>",
  (if .description != "" then "<meta name=\"description\" content=\"\(.description | h)\">" else empty end),
  "<link rel=\"alternate\" type=\"application/atom+xml\" title=\"\(.title | h)\" href=\"feed.xml\">",
  "<link rel=\"alternate\" type=\"application/feed+json\" title=\"\(.title | h)\" href=\"feed.json\">",
  "<style>\($css)</style></head><body><main>",
  "<header><h1>\(.title | h)</h1>",
  (if .description != "" then "<p class=\"lead\">\(.description | h)</p>" else empty end),
  "<p class=\"meta\">\($L.updated | h) \(.generatedAt | when) · <a href=\"feed.xml\">\($L.feed | h)</a> · <a href=\"feed.json\">\($L.jsonFeed | h)</a> · <a href=\"status.json\">JSON</a>" + ($other | map(" · <a href=\"\(.href)\" hreflang=\"\(.lang)\" lang=\"\(.lang)\">\(.name)</a>") | join("")) + "</p>",
  # Shown by the script below when the page is older than staleHours (the job that makes it may have stopped).
  "<p class=\"stale\" role=\"alert\" hidden data-generated=\"\(.generatedAt)\" data-hours=\"\(.staleHours)\" data-text=\"\($L.stale | h)\" data-text-days=\"\($L.staleDays | h)\"></p></header>",
  (if (.maintenance | length) > 0 then
    "<section aria-labelledby=\"mt\"><h2 id=\"mt\">\($L.maintenance | h)</h2><ul class=\"cards\">",
    (.maintenance[] | ({scheduled: ["busy", $L.maintScheduled], active: ["warn", $L.maintActive], completed: ["muted", $L.maintCompleted]}[.state]) as $b |
      "<li class=\"card maint \(.state)\"><div class=\"row\"><h3>\(.title | h)</h3><span class=\"pill \($b[0])\">\($b[1] | h)</span></div>",
      "<p class=\"when\">\(.start | when) – \(.end | when)</p>",
      (if .note != "" then "<p class=\"msg\">\(.note | h)</p>" else empty end),
      "<p class=\"muted\">\($L.maintAffects | h): \(if (.projects | length) == 0 then $L.maintAll else (.projects | map(h) | join(", ")) end)</p></li>"),
    "</ul></section>" else empty end),
  "<section aria-labelledby=\"now\"><h2 id=\"now\">\($L.projects | h)</h2><ul class=\"cards\">",
  (.projects[] | (.state | badge) as $b |
    "<li class=\"card\"><div class=\"row\"><h3>\(.name | h)</h3><span class=\"pill \($b[0])\">\($b[1] | h)</span></div>",
    (if .history then .history as $hi | ($L.historyOf | sub("\\{n\\}"; "\($hi.days)")) as $lab |
       "<ol class=\"days\" aria-label=\"\($lab | h)\">"
       + ($hi.bars | map("<li aria-hidden=\"true\" class=\"\(if .failed > 0 then "bad" elif .live > 0 then "ok" else "none" end)\" title=\"\(.day): "
          + (if .live + .failed == 0 then $L.dayNone else "\(.live) \($L.dayDeploys)\(if .failed > 0 then ", \(.failed) \($L.dayFailed)" else "" end)" end | h) + "\"></li>") | join(""))
       + "</ol><p class=\"days-note muted\">\(if $hi.failedDays > 0 then ($L.historyFailed | sub("\\{k\\}"; "\($hi.failedDays)") | sub("\\{n\\}"; "\($hi.days)")) else ($L.historyClean | sub("\\{n\\}"; "\($hi.days)")) end | h)</p>"
     else empty end),
    (if .notice then "<p class=\"notice\">\(.notice | h | gsub("\n"; "<br>"))</p>" else empty end),
    (if .maintenance then "<p class=\"maintnote\"><span class=\"pill warn\">\($L.maintenance | h)</span></p>" else empty end),
    (if .state == "unknown" then "<p class=\"when\">\($L.unread | h)</p>" else "<p class=\"when\">\($L.lastDeploy | h) \(.at | when)</p>" end),
    (if .message then "<p class=\"msg\">\(.message | h)</p>" else empty end),
    (if .check then "<p class=\"check \(if .check.up and .check.slow then "slow" elif .check.up then "up" elif .check.maintenance then "maint" else "down" end)\">\(if .check.up and .check.slow then $L.siteSlow elif .check.up then $L.siteUp elif .check.maintenance then $L.siteMaint elif .check.reason == "text" then $L.siteNoText else $L.siteDown end | h)"
       + (if .check.code > 0 then " · HTTP \(.check.code)" + (if .check.up then " · \(.check.ms) ms" else "" end) else "" end) + "</p>" else empty end),
    (if .certDays == null then empty elif .certDays < 0 then "<p class=\"check down\">\($L.certExpired | h)</p>"
     else .certDays as $d | "<p class=\"uptime muted\">\($L.certLeft | sub("\\{n\\}"; "\($d)") | h)</p>" end),
    (if .uptime and .uptime.d30 != null then .uptime as $u | "<p class=\"uptime muted\">" + ($L.uptime | sub("\\{p\\}"; ($u.d30 | pct)) | sub("\\{n\\}"; "30") | h)
       + (if $u.d90 != null and $u.d90 != $u.d30 then " · " + ($L.uptime | sub("\\{p\\}"; ($u.d90 | pct)) | sub("\\{n\\}"; "90") | h) else "" end)
       + (if $u.lastDown then " · \($L.lastDown | h) \($u.lastDown | when)" else "" end) + "</p>" else empty end),
    (if (.components | length) > 0 then "<ul class=\"comps\">"
       + (.components | map(. as $k | "<li><span>\(.name | h)</span> <span class=\"check \(if $k.check == null then "unchecked" elif $k.check.up then "up" elif $k.check.maintenance then "maint" else "down" end)\">"
          + (if $k.check == null then "–" else (if $k.check.up then $L.siteUp elif $k.check.maintenance then $L.siteMaint else $L.siteDown end | h)
             + (if $k.check.code > 0 then " · HTTP \($k.check.code)" else "" end) end) + "</span></li>") | join(""))
       + "</ul>" else empty end),
    (if (.shipped | length) > 0 then "<details><summary>\($L.shipped | h) (\(.shipped | length))</summary><ul class=\"next\">"
       + (.shipped | map("<li>\(h)</li>") | join("")) + "</ul></details>"
     else empty end),
    (if (.next | length) > 0 then "<details><summary>\($L.next | h) (\(.next | length))</summary><ul class=\"next\">"
       + (.next | map("<li>\(h)</li>") | join("")) + "</ul></details>"
     elif .waiting then "<p class=\"muted\">\($L.waiting | h)</p>" else empty end),
    "</li>"),
  "</ul></section>",
  "<section aria-labelledby=\"tl\"><h2 id=\"tl\">\($L.recent | h)</h2>",
  (if (.timeline | length) == 0 then "<p class=\"muted\">\($L.noDeploys | h)</p>"
   else "<ol class=\"timeline\">",
     (.timeline[] | "<li class=\"\(.result)\"><span class=\"dot\" aria-hidden=\"true\"></span><span class=\"what\"><b>\(.name | h)</b> \(if .result == "live" then $L.wentLive else $L.deployFailed end | h)</span>"
       + "<span class=\"t\">\(.at | when)\(if .seconds then " · " + (.seconds | dur) else "" end)</span></li>"),
     "</ol>" end),
  "</section>",
  "<footer>\($L.footerUtc | h)</footer>",
  "</main>",
  # Local time where scripts run; the UTC text stays where they do not.
  "<script>for(const t of document.querySelectorAll(\"time\")){const d=new Date(t.dateTime);if(!isNaN(d))t.textContent=d.toLocaleString([], {dateStyle:\"medium\",timeStyle:\"short\"})}document.querySelector(\"footer\").textContent=\($L.footer | tojson | gsub("<"; "\\u003c"));"
    + "const s=document.querySelector(\".stale\");if(s){const h=(Date.now()/1000-Number(s.dataset.generated))/3600;if(h>=Number(s.dataset.hours)){s.textContent=(h>=48?s.dataset.textDays:s.dataset.text).replace(\"{n}\",String(Math.floor(h>=48?h/24:h)));s.hidden=false}}</script>",
  "</body></html>"' "$dir/status.json" > "$dir/index.html"

# strict: the script moves into status.js, and the page says what it may load. Not used when strict is off.
if [ "$(jq -r '.strict' <<<"$cfg")" = true ]; then
  sed -n 's#.*<script>\(.*\)</script>.*#\1#p' "$dir/index.html" > "$dir/status.js"
  sed -e 's#<script>.*</script>#<script src="status.js"></script>#' \
      -e "s#<meta charset=\"utf-8\">#<meta charset=\"utf-8\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; script-src 'self'; img-src data:; base-uri 'none'; form-action 'none'\"><meta name=\"robots\" content=\"noindex\">#" \
      "$dir/index.html" > "$dir/index.html.tmp" && mv "$dir/index.html.tmp" "$dir/index.html"
fi

# --- the feeds: one list of entries, written as Atom (feed.xml) and as JSON Feed 1.1 (feed.json) ---
# The ids are stable: a deploy is its platform, name and time; an ongoing outage is one entry (no date in its id, so
# a daily run does not make a new one); a maintenance window keeps its id (or title and start day) while its state
# changes from scheduled to active to completed. A reader that shows each id once therefore never shows a repeat.
entries_jq='
  def slug: ascii_downcase | gsub("[^a-z0-9]+"; "-") | sub("^-+"; "") | sub("-+$"; "");
  def verb($L): if .result == "live" then $L.wentLive else $L.deployFailed end;
  def entries($L): . as $s | (
    ($s.maintenance[] | . as $m | {kind: "maintenance", id: ("urn:deploy-center:maintenance:" + ($m.id | @uri)),
       title: "\($L.maintenance): \($m.title)",
       summary: ({scheduled: $L.maintScheduled, active: $L.maintActive, completed: $L.maintCompleted}[$m.state]
                 + ": " + ($m.start | strftime("%Y-%m-%d %H:%M UTC")) + " – " + ($m.end | strftime("%Y-%m-%d %H:%M UTC"))
                 + (if $m.note != "" then ". " + ($m.note | sub("[.]+$"; "")) else "" end)
                 + ". " + $L.maintAffects + ": " + (if ($m.projects | length) == 0 then $L.maintAll else ($m.projects | join(", ")) end)),
       published: $m.start, updated: (if $m.state == "completed" then $m.end else $m.start end), tag: "maintenance"}),
    ($s.timeline[] | {kind: "deploy", id: "urn:deploy-center:\(.platform | tostring):\(.name | @uri):\(.at)",
       title: "\(.name) \(verb($L))",
       summary: "\(.name) \(verb($L))\(if .seconds then " (\($L.tookSeconds) \(.seconds) s)" else "" end)",
       published: .at, updated: .at, tag: (if .result == "live" then "deploy" else "failure" end)}),
    # A site (or a part of one) that did not answer when the page was made, dated by the page. Not during a window.
    ($s.projects[] | . as $p
      | ([{part: null, check: $p.check}] + [$p.components[] | {part: .name, check: .check}])[]
      | select(.check != null and .check.up == false and (.check.maintenance | not))
      | (if .part then "\($p.name) – \(.part)" else $p.name end) as $what
      | {kind: "outage", id: ("urn:deploy-center:check:" + ($p.platform // "") + ":" + ($p.name | @uri) + (if .part then ":" + (.part | @uri) else "" end)),
         title: "\($what) \($L.siteDownVerb)", summary: "\($what) \($L.siteDownVerb) (HTTP \(.check.code))",
         published: $s.generatedAt, updated: $s.generatedAt, tag: "outage"})
  );'

# --- feed.xml: Atom ---
# Without a baseUrl the feed's id comes from the title: the other languages add theirs, so the two feeds stay apart.
idsuffix=""; [ "$other" = '[]' ] || [ "$dir" = "$stage" ] || idsuffix=":$(jq -r .lang <<<"$cfg")"
jq -r --argjson L "$L" --arg idsuffix "$idsuffix" "$entries_jq"'
  def x: tostring | @html;
  . as $s | ($s.url // "") as $link | [entries($L)] as $e |
  (if $link != "" then $link else "urn:deploy-center:statuspage:" + ($s.title | @uri) + $idsuffix end) as $id |
  "<?xml version=\"1.0\" encoding=\"utf-8\"?>",
  "<feed xmlns=\"http://www.w3.org/2005/Atom\">",
  "  <title>\($s.title | x)</title>",
  "  <id>\($id | x)</id>",
  "  <updated>\((([$e | .[] | select(.kind != "outage") | .updated] | max) // $s.generatedAt) | todate)</updated>",
  "  <author><name>\($s.title | x)</name></author>",
  (if $link != "" then "  <link rel=\"alternate\" href=\"\($link | x)\"/>", "  <link rel=\"self\" href=\"\($link | x)feed.xml\"/>" else empty end),
  ($e | sort_by(-.updated)[] |
    "  <entry>",
    "    <title>\(.title | x)</title>",
    "    <id>\(.id | x)</id>",
    "    <updated>\(.updated | todate)</updated>",
    "    <category term=\"\(.tag | x)\"/>",
    # A summary for readers that show one: what happened and how long it took. No commit text.
    "    <summary type=\"text\">\(.summary | x)</summary>",
    (if $link != "" then "    <link href=\"\($link | x)\"/>" else empty end),
    "  </entry>"),
  "</feed>"' "$dir/status.json" > "$dir/feed.xml"

# --- feed.json: JSON Feed 1.1 (https://jsonfeed.org/version/1.1), the same entries and ids ---
jq --argjson L "$L" "$entries_jq"'
  . as $s | ($s.url // "") as $link |
  {version: "https://jsonfeed.org/version/1.1", title: $s.title, language: $s.lang}
  + (if $s.description != "" then {description: $s.description} else {} end)
  + (if $link != "" then {home_page_url: $link, feed_url: ($link + "feed.json")} else {} end)
  + {items: ([entries($L)] | sort_by(-.updated) | map({id, title, content_text: .summary,
       date_published: (.published | todate), date_modified: (.updated | todate), tags: [.tag]}
       + (if $link != "" then {url: $link} else {} end)))}' "$dir/status.json" > "$dir/feed.json"
}

# One language after the other, from the same checks, times and journal.
langs="$(jq -r '.lang[]' <<<"$cfg")"; first="${langs%%$'\n'*}"
for l in $langs; do
  dir="$stage"; [ "$l" = "$first" ] || dir="$stage/$l"
  render "$dir" "$(jq -c --arg l "$l" --arg f "$first" '.lang = $l
      | if $l != $f and .baseUrl != "" then .baseUrl |= (rtrimstr("/") + "/" + $l + "/") else . end' <<<"$cfg")" \
    "$(jq -c --arg l "$l" --arg f "$first" '[.lang[] | select(. != $l)
      | {lang: ., name: (if . == "de" then "Deutsch" else "English" end),
         href: ((if $l == $f then "" else "../" end) + (if . == $f then "" else . + "/" end) + "index.html")}]' <<<"$cfg")"
done

# status.json first (the page's source), the page last; status.js before the page that loads it. The other
# languages' folders first, so the main page never links to a page that is not there yet.
for l in $langs; do
  [ "$l" != "$first" ] || continue
  mkdir -p "$out/$l"
  for f in status.json feed.xml feed.json status.js index.html; do [ ! -f "$stage/$l/$f" ] || mv -f "$stage/$l/$f" "$out/$l/$f"; done
done
for f in checks.jsonl status.json feed.xml feed.json status.js index.html; do [ ! -f "$stage/$f" ] || mv -f "$stage/$f" "$out/$f"; done
echo "$(jq '.projects | length' "$out/status.json") project(s), $(jq '.timeline | length' "$out/status.json") deploy(s) in $out/"
