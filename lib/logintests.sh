# shellcheck shell=bash
# lib/logintests.sh — `deploys logins test`: a test account for each project, made and kept by Deploy Center, so nobody has to
# sign in to test. Sourced by lib/x-logins.sh.
#
#   deploys logins test show <project> [--json]  what the project says (command, address, user, a hash of that text); runs nothing
#   deploys logins test suggest [<project>|--all] [--json]  what a repo could say, from its local files only (lib/logintests-suggest.sh)
#   deploys logins test init <project>|--all           writes that suggestion to <checkout>/.deploy-center/test-login.json (never over a file, no commit)
#   deploys logins test list [--json]            per project: user name, address, state, date. Never a password.
#   deploys logins test approve <project> [--yes] you read the command a repo wants run and confirm exactly that text, once
#   deploys logins test create <project>|--all   user name + random password; the password goes into the keychain only, the
#                                                 repo's command makes the account in the app itself
#   deploys logins test remove <project>         deletes this test account's keychain item and its line; no other login
#
# What a project says about its test account (a small file in the repo, or your own settings, which win):
#   <checkout>/.deploy-center/test-login.json   {"command": "npm run seed:test-user", "url": "http://localhost:3000"}
#   ${CONFIG_DIR}/test-logins-config.json       {"<project>": {"command": "...", "url": "...", "path": "~/Code/x", "user": "...", "passwordEnv": "NAME"}}
# In your own settings also: {"<project>": {"login": false}} (it has no sign-in) and {"<project>": {"sameAs": "<other project>"}} (it uses
# the account of that one). Projects deployed from one repo share its account by themselves, unless one says its own.
# command: runs in the checkout (bash -c). The password is its first stdin line; with passwordEnv also that variable, of this
# process only. DEPLOY_CENTER_TEST_USER and DEPLOY_CENTER_TEST_URL are set too. user (optional) must contain "test".
# A command that comes from a repo (or any file) runs only after `approve` of exactly this text, address and user name; a
# change asks again. Nothing ever starts it by itself.
# The address must be a test address (tl_address): localhost, 127.0.0.1, [::1], *.localhost, *.test, or a name with staging,
# dev, test, qa, sandbox or preview as a part of its own (not as the ending). Anything else is refused, in code.
# Stored: ${CONFIG_DIR}/test-logins.json (project, user, host, address, date; no password) and test-logins-approved.json
# (a hash). The password only in the keychain: an internet password labelled "Deploy Center test login", written through
# `security -i` (stdin), never an argument. A login that already exists for that host and user is never touched.
# Uses CONFIG_DIR, die, die_usage, atomic_write, sha256_stdin, with_timeout, repos_list, require_write.

TL_LABEL="Deploy Center test login"

tl_file() { echo "$CONFIG_DIR/test-logins.json"; }

# <url>: 0 and the lower-case host on stdout when a test account may live there; else 1 and TL_WHY says why.
tl_address() {
  local u="$1" re host rest w
  re='^https?://(\[::1\]|[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?)(:[0-9]{1,5})?(/[^[:space:]?#]*)?$'
  [[ "$u" =~ $re ]] || { TL_WHY="not a plain http or https address (no user name, query or spaces)"; return 1; }
  host="$(printf '%s' "${BASH_REMATCH[1]}" | tr 'A-Z' 'a-z')"
  case "$host" in *..*|*-.*|*.-*) TL_WHY="not a valid host name"; return 1 ;; esac
  case "$host" in localhost|127.0.0.1|"[::1]"|*.localhost|*.test) printf '%s\n' "$host"; return 0 ;; esac
  case ".$host." in
    *.github.com.|*.githubusercontent.com.|*.gitlab.com.|*.bitbucket.org.|*.google.com.|*.googleapis.com.|*.microsoft.com.|*.apple.com.|*.amazon.com.|*.amazonaws.com.|*.facebook.com.|*.meta.com.|*.x.com.|*.twitter.com.|*.linkedin.com.|*.stripe.com.|*.paypal.com.|*.anthropic.com.|*.openai.com.|*.claude.ai.|*.vercel.com.|*.render.com.|*.netlify.com.|*.cloudflare.com.|*.heroku.com.|*.dev.to.)
      TL_WHY="a service of someone else"; return 1 ;;
  esac
  [[ "$host" =~ ^[0-9.]+$ ]] && { TL_WHY="an IP address other than 127.0.0.1"; return 1; }
  case "$host" in *.*) ;; *) TL_WHY="not a test address"; return 1 ;; esac
  rest="${host%.*}"   # the ending (.dev, .app) does not count as a test word
  case "$rest" in staging|dev|test|qa|sandbox|preview) TL_WHY="$host is a plain domain of someone else, not a test address of yours"; return 1 ;; esac
  for w in $(printf '%s' "$rest" | tr '.-' '  '); do
    case "$w" in staging|dev|test|qa|sandbox|preview) printf '%s\n' "$host"; return 0 ;; esac
  done
  TL_WHY="$host is not a test address (localhost, *.test, or a name with staging, dev, test, qa, sandbox or preview as its own part)"
  return 1
}

# shellcheck source=lib/logintests-suggest.sh
if [ -f "${LIB_DIR:-}/logintests-suggest.sh" ]; then . "$LIB_DIR/logintests-suggest.sh"; fi

tl_slug() { printf '%s' "$1" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' '-' | sed 's/--*/-/g; s/^-//; s/-$//'; }

# Every project name the config knows, one per line, once each, none without a name. Two spellings of one name: the one an account was
# made under wins, then the one you confirmed a command for, then the first in byte order, never the order of names.json (it changes, and
# the app keeps the names it was given).
tl_projects() {
  local names="" ok="$CONFIG_DIR/test-logins-approved.json"
  if [ -s "$CONFIG_DIR/names.json" ]; then names="$(jq -r 'if type == "array" then .[] | (if type == "object" then .name else empty end) | strings else empty end' "$CONFIG_DIR/names.json" 2>/dev/null | LC_ALL=C sort)" || true; fi
  {
    if [ -s "$(tl_file)" ]; then jq -r '.[]? | .project | strings' "$(tl_file)" 2>/dev/null || true; fi
    if [ -s "$ok" ]; then grep -xF -f <(jq -r 'keys[]?' "$ok" 2>/dev/null) <<<"$names" || true; fi
    printf '%s\n' "$names"
  } | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -E '^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$' | awk '!seen[tolower($0)]++' | sort || true
}

tl_project_ok() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$ ]] && tl_projects | grep -qixF "$1"; }   # any spelling: the app may still hold the other one

# Every checkout on this Mac as "<folder> TAB <owner/repo of origin>", read once per run (a list asks for each project).
tl_index() {
  local d
  declare -F repos_list >/dev/null || return 0
  while IFS= read -r d; do
    printf '%s\t%s\n' "$d" "$(awk '/^\[/ { o = ($0 == "[remote \"origin\"]") } o && $1 == "url" { u = $3; sub(/\/$/, "", u); sub(/\.git$/, "", u); n = split(u, p, /[\/:]/); if (n > 1) print p[n-1] "/" p[n]; exit }' "$d/.git/config" 2>/dev/null)"
  done < <(repos_list 2>/dev/null || true)
}

# <project>: the folder of its checkout, or nothing. In this order: a folder named exactly like the project, a checkout of the repo the
# project deploys from (vercel-repos.json), a folder with the same name in other letters (Shop for shop), a repo with that name.
tl_checkout() {
  local repo=""
  [ -n "${TL_INDEX+x}" ] || TL_INDEX="$(tl_index)"
  [ ! -s "$CONFIG_DIR/vercel-repos.json" ] || repo="$(jq -r --arg p "$1" '.[$p]? | select(.org and .repo) | "\(.org)/\(.repo)"' "$CONFIG_DIR/vercel-repos.json" 2>/dev/null)" || repo=""
  P="$1" R="$repo" awk -F '\t' '
    BEGIN { p = ENVIRON["P"]; lp = tolower(p); r = tolower(ENVIRON["R"]); best = 9 }
    NF { name = $1; sub(/.*\//, "", name); o = tolower($2); on = o; sub(/.*\//, "", on)
         k = (name == p) ? 1 : (r != "" && o == r) ? 2 : (tolower(name) == lp) ? 3 : (on == lp) ? 4 : 9
         if (k < best) { best = k; dir = $1 } }
    END { if (best < 9) print dir }' <<<"$TL_INDEX"
}

# <project>: sets TL_CMD TL_URL TL_USER TL_PENV TL_DIR TL_SRC from the personal settings or the repo's file; 1 and TL_WHY if none.
tl_describe() {
  local j="" f d p
  TL_CMD=""; TL_URL=""; TL_USER=""; TL_PENV=""; TL_DIR=""; TL_SRC=""
  f="$CONFIG_DIR/test-logins-config.json"
  if [ -s "$f" ]; then j="$(jq -c --arg p "$1" 'if type == "object" and (.[$p] | type) == "object" then .[$p] else empty end' "$f" 2>/dev/null)"; [ -z "$j" ] || TL_SRC=personal; fi
  # an entry that only says how to run the dev server (deploys dev) does not hide the repo's description
  if [ -n "$j" ] && jq -e 'has("run") and (has("command") or has("url") | not)' <<<"$j" >/dev/null; then j=""; TL_SRC=""; fi
  d="$(tl_checkout "$1")"
  if [ -z "$j" ] && [ -n "$d" ] && [ -f "$d/.deploy-center/test-login.json" ]; then
    [ "$(wc -c < "$d/.deploy-center/test-login.json")" -le 4096 ] || { TL_WHY=".deploy-center/test-login.json is larger than 4 KB"; return 1; }
    j="$(jq -c 'if type == "object" then . else empty end' "$d/.deploy-center/test-login.json" 2>/dev/null)"; [ -z "$j" ] && { TL_WHY=".deploy-center/test-login.json is not a JSON object"; return 1; }
    TL_SRC=repo
  fi
  if [ -z "$j" ]; then
    TL_WHY="no description: put {\"command\": \"…\", \"url\": \"http://localhost:3000\"} into <checkout>/.deploy-center/test-login.json, or into $f under \"$1\" (see docs/CLI.md, Test logins)"
    return 1
  fi
  TL_CMD="$(jq -r '.command | strings' <<<"$j")"; TL_URL="$(jq -r '.url | strings' <<<"$j")"; TL_USER="$(jq -r '.user | strings' <<<"$j")"
  TL_PENV="$(jq -r '.passwordEnv | strings' <<<"$j")"
  p="$(jq -r '.path | strings' <<<"$j")"; if [ -n "$p" ] && [ "$TL_SRC" = personal ]; then d="${p/#\~/$HOME}"; fi   # a repo's file cannot move the checkout
  TL_DIR="$d"
  if [ -z "$TL_CMD" ] || [ -z "$TL_URL" ]; then TL_WHY="the description needs a \"command\" and a \"url\""; return 1; fi
  case "$TL_CMD" in *[[:cntrl:]]*) TL_WHY="the command must be one line"; return 1 ;; esac
  [ "${#TL_CMD}" -le 500 ] || { TL_WHY="the command is longer than 500 characters"; return 1; }
  [ -n "$TL_USER" ] || TL_USER="dctest-$(tl_slug "$1")"
  [[ "$TL_USER" =~ ^[A-Za-z0-9._@+-]{3,64}$ ]] || { TL_WHY="the user name has characters other than letters, digits and . _ @ + -"; return 1; }
  case "$(printf '%s' "$TL_USER" | tr 'A-Z' 'a-z')" in *test*) ;; *) TL_WHY="the user name must contain \"test\" (so it cannot be a real account)"; return 1 ;; esac
  [ -z "$TL_PENV" ] || [[ "$TL_PENV" =~ ^[A-Z_][A-Z0-9_]{0,63}$ ]] || { TL_WHY="passwordEnv is not a variable name"; return 1; }
  return 0
}

tl_hash() { printf '%s\n%s\n%s\n%s\n%s\n' "$TL_CMD" "$TL_URL" "$TL_USER" "$TL_PENV" "$TL_DIR" | sha256_stdin; }

tl_kc() { command -v security >/dev/null 2>&1 || die "Test logins need the macOS keychain (the security command)."; }
tl_kc_has() { security find-internet-password -s "$1" -a "$2" >/dev/null 2>&1; }   # no -w, no -g: no password is read
tl_kc_add() {  # <host> <user> <password>: through stdin of security -i, never an argument; no -U, so nothing existing is replaced
  printf 'add-internet-password -a "%s" -s "%s" -r htps -l "%s" -w "%s"\n' "$2" "$1" "$TL_LABEL" "$3" | security -i >/dev/null 2>&1
  tl_kc_has "$1" "$2"
}
tl_kc_del() { security delete-internet-password -s "$1" -a "$2" -l "$TL_LABEL" >/dev/null 2>&1; }

tl_rec() {  # the record of a project (one JSON line), or nothing
  if [ -s "$(tl_file)" ]; then jq -c --arg p "$1" '[.[]? | select(.project == $p)][0] // empty' "$(tl_file)" 2>/dev/null || true; fi
  return 0
}

# <project> <key>: one value of your own settings for it (false too), or nothing.
tl_own() { [ ! -s "$CONFIG_DIR/test-logins-config.json" ] || jq -r --arg p "$1" --arg k "$2" 'if type == "object" and (.[$p] | type) == "object" then .[$p][$k] | select(. != null) else empty end' "$CONFIG_DIR/test-logins-config.json" 2>/dev/null || true; }

# <project>: another project with a ready account that this one shares: the one your settings name (sameAs), else one deployed from the
# same repo. Prints that project's record.
tl_shared() {
  local same rec
  [ -s "$(tl_file)" ] || return 0
  same="$(tl_own "$1" sameAs)"
  [ -n "${TL_REPOS+x}" ] || TL_REPOS="$(tl_repos)"
  while IFS= read -r rec; do
    [ -n "$rec" ] || continue
    if tl_kc_has "$(jq -r .host <<<"$rec")" "$(jq -r .user <<<"$rec")"; then printf '%s\n' "$rec"; return 0; fi
  done < <(jq -c --arg p "$1" --arg same "$same" --argjson repos "$TL_REPOS" '($p | ascii_downcase) as $me | $repos[$me] as $r | .[]?
    | (.project | ascii_downcase) as $o | select($o != $me and (if $same != "" then $o == ($same | ascii_downcase) else $r != null and $repos[$o] == $r end))' "$(tl_file)" 2>/dev/null)
  return 0
}

# {"<project in lower case>": "owner/repo in lower case"} from names.json and vercel-repos.json, read once per run.
tl_repos() {
  local n='[]' v='{}'
  [ ! -s "$CONFIG_DIR/names.json" ] || n="$(jq -c 'if type == "array" then . else [] end' "$CONFIG_DIR/names.json" 2>/dev/null)" || n='[]'
  [ ! -s "$CONFIG_DIR/vercel-repos.json" ] || v="$(jq -c 'if type == "object" then . else {} end' "$CONFIG_DIR/vercel-repos.json" 2>/dev/null)" || v='{}'
  jq -nc --argjson n "$n" --argjson v "$v" '([$n[] | objects | select((.name | type) == "string" and (.repo | type) == "string") | {key: .name, value: .repo}]
    + [$v | to_entries[] | select((.value | type) == "object" and .value.org and .value.repo) | {key, value: "\(.value.org)/\(.value.repo)"}])
    | map({key: (.key | ascii_downcase), value: (.value | ascii_downcase)}) | from_entries'
}

# <project>: TL_STATE = shared|ready|lost|missing|needs-approval|changed|no-description|no-login|address-refused (and the TL_* of tl_describe).
tl_state() {
  local rec approved
  TL_STATE=""; TL_WHY=""; TL_HOST=""; TL_REC=""
  rec="$(tl_rec "$1")"
  if [ -n "$rec" ]; then
    TL_REC="$rec"; TL_USER="$(jq -r .user <<<"$rec")"; TL_URL="$(jq -r .url <<<"$rec")"; TL_HOST="$(jq -r .host <<<"$rec")"
    if tl_kc_has "$TL_HOST" "$TL_USER"; then TL_STATE=ready; else TL_STATE=lost; TL_WHY="the password is no longer in the keychain; remove it and create it again"; fi
    return 0
  fi
  if [ "$(tl_own "$1" login)" = false ]; then TL_STATE=no-login; TL_USER=""; TL_URL=""; TL_WHY="your settings say it has no sign-in"; return 0; fi
  if ! tl_describe "$1"; then
    rec="$(tl_shared "$1")"
    if [ -n "$rec" ]; then
      TL_USER="$(jq -r .user <<<"$rec")"; TL_URL="$(jq -r .url <<<"$rec")"; TL_HOST="$(jq -r .host <<<"$rec")"
      TL_STATE=shared; TL_WHY="it uses the test account of $(jq -r .project <<<"$rec")"; return 0
    fi
    TL_STATE=no-description
    # a repo that has no sign-in at all (a plain website) is not "open": there is nothing to make
    if declare -F ts_suggest >/dev/null && [[ "$TL_WHY" == "no description"* ]]; then
      local w="$TL_WHY"; ts_suggest "$1"
      if [ "$TS_KIND" = no-login ]; then TL_STATE=no-login; TL_WHY="no sign-in found in the checkout, so there is no test account to make"; else TL_WHY="$w"; fi
          fi
    return 0
  fi
  # validated in this shell, not in a substitution, so TL_WHY survives; the host comes from a second, quiet call
  tl_address "$TL_URL" >/dev/null || { TL_STATE=address-refused; return 0; }
  TL_HOST="$(tl_address "$TL_URL")"
  approved=""; [ ! -s "$CONFIG_DIR/test-logins-approved.json" ] || approved="$(jq -r --arg p "$1" '.[$p].hash // empty' "$CONFIG_DIR/test-logins-approved.json" 2>/dev/null)"
  if [ -z "$approved" ]; then TL_STATE=needs-approval; TL_WHY="the command has not been confirmed: deploys logins test approve $1"
  elif [ "$approved" != "$(tl_hash)" ]; then TL_STATE=changed; TL_WHY="the command, address or user name changed since you confirmed it: deploys logins test approve $1"
  else TL_STATE=missing; fi
}

tl_list() {  # [json 0|1]
  local p rows="[]" r
  for p in $(tl_projects); do
    tl_state "$p"
    r="$(jq -nc --arg p "$p" --arg u "$TL_USER" --arg a "$TL_URL" --arg s "$TL_STATE" --argjson c "$(jq -c '.created // null' <<<"${TL_REC:-null}" 2>/dev/null || echo null)" \
      --arg w "$TL_WHY" '{project: $p, user: (if $u == "" then null else $u end), url: (if $a == "" then null else $a end), state: $s, created: $c, why: (if $w == "" then null else $w end)}')"
    rows="$(jq -c --argjson r "$r" '. + [$r]' <<<"$rows")"
  done
  if [ "${1:-0}" = 1 ]; then printf '%s\n' "$rows"; return 0; fi
  if [ "$(jq length <<<"$rows")" = 0 ]; then echo "No projects yet. Run deploys list first, then: deploys logins test create <project>"; return 0; fi
  jq -r '.[] | [.project, (.user // "-"), (.url // "-"), .state, (if .created == null then "-" else (.created | strftime("%Y-%m-%d")) end)] | @tsv' <<<"$rows" \
    | (printf 'PROJECT\tUSER\tADDRESS\tSTATE\tCREATED\n'; cat) | table
  jq -r 'map(.state) as $s | "\([$s[] | select(. == "ready" or . == "shared")] | length) ready, \([$s[] | select(. != "ready" and . != "shared" and . != "no-login")] | length) open, \([$s[] | select(. == "no-login")] | length) without sign-in"' <<<"$rows"
}

# <project> <json 0|1>: what a project says about its account, with a hash of exactly that text (for the app, which shows it
# and then confirms with `approve --hash`). Nothing is run or stored.
tl_show() {
  local ok=1
  tl_project_ok "$1" || die "No project '$1'. See: deploys list"
  tl_describe "$1" || ok=0
  if [ "$ok" = 1 ]; then tl_address "$TL_URL" >/dev/null || ok=0; fi
  tl_state "$1"
  if [ "$2" = 1 ]; then
    jq -nc --arg p "$1" --arg s "$TL_STATE" --arg c "$TL_CMD" --arg u "$TL_URL" --arg n "$TL_USER" --arg d "$TL_DIR" --arg src "$TL_SRC" --arg h "$([ "$ok" = 1 ] && tl_hash || true)" --arg w "$TL_WHY" \
      '{project: $p, state: $s, command: (if $c == "" then null else $c end), url: (if $u == "" then null else $u end), user: $n, dir: (if $d == "" then null else $d end), source: $src, hash: (if $h == "" then null else $h end), why: (if $w == "" then null else $w end)}'
  else
    echo "Project:  $1"; echo "State:    $TL_STATE"; [ -z "$TL_CMD" ] || { echo "Runs in:  ${TL_DIR:-(no checkout found)}"; echo "Address:  $TL_URL"; echo "User:     $TL_USER"; echo "Source:   $TL_SRC"; echo "Command:  $TL_CMD"; }
    [ -z "$TL_WHY" ] || echo "Why:      $TL_WHY"
  fi
  return 0
}

tl_approve() {  # <project> <yes 0|1> [<hash of the text the person saw>]
  local a="" f="$CONFIG_DIR/test-logins-approved.json" cur="{}"
  tl_project_ok "$1" || die "No project '$1'. See: deploys list"
  tl_describe "$1" || die "$TL_WHY"
  tl_address "$TL_URL" >/dev/null || die "The address $TL_URL is refused: $TL_WHY"
  [ -z "${3:-}" ] || [ "$3" = "$(tl_hash)" ] || die "The description of $1 changed while you looked at it. Nothing was confirmed; look again."
  echo "Project:  $1"; echo "Runs in:  ${TL_DIR:-(no checkout found)}"; echo "Address:  $TL_URL"; echo "User:     $TL_USER"; echo "Source:   $TL_SRC"
  echo "Command:  $TL_CMD"
  [ -n "$TL_DIR" ] && [ -d "$TL_DIR" ] || die "No checkout of $1 found to run it in. Name its folder in test-logins-config.json (\"path\") or add it to repos.json."
  if [ "$2" != 1 ]; then
    [ -t 0 ] || die "Read the command above and confirm it with: deploys logins test approve $1 --yes"
    printf 'Run exactly this command to make the test account? [y/N] '; read -r a
    case "$a" in y|Y|yes) ;; *) echo "Not confirmed."; return 1 ;; esac
  fi
  [ ! -s "$f" ] || cur="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null || echo '{}')"
  jq -c --arg p "$1" --arg h "$(tl_hash)" --argjson t "$(date +%s)" '.[$p] = {hash: $h, at: $t}' <<<"$cur" | atomic_write "$f"; chmod 600 "$f" 2>/dev/null || true
  echo "Confirmed. This text and no other will run: deploys logins test create $1"
}

# <project>: 0 when the account is there afterwards (made now or before), 1 with the reason on stderr when it is not.
tl_create() {
  local p="$1" pw out rc line n
  tl_project_ok "$p" || { echo "No project '$p'. See: deploys list" >&2; return 1; }
  json_keep "$(tl_file)" 'type == "array"'   # before anything is made: a damaged list would be written over
  tl_state "$p"
  case "$TL_STATE" in
    ready) echo "$p: the test account $TL_USER exists already. Nothing changed."; return 0 ;;
    shared) echo "$p: nothing to make: $TL_WHY ($TL_USER)."; return 0 ;;
    lost) echo "$p: $TL_WHY" >&2; return 1 ;;
    no-description) echo "$p: no test account made. $TL_WHY" >&2; return 1 ;;
    no-login) echo "$p: nothing to make: $TL_WHY" >&2; return 1 ;;
    address-refused) TL_WHY="the address $TL_URL is refused: $TL_WHY"; echo "$p: no test account made; $TL_WHY" >&2; return 1 ;;
    needs-approval|changed) echo "$p: no test account made; $TL_WHY" >&2; return 1 ;;
  esac
  [ -n "$TL_DIR" ] && [ -d "$TL_DIR" ] || { echo "$p: no checkout found to run the command in (\"path\" in test-logins-config.json, or repos.json)" >&2; return 1; }
  tl_kc_has "$TL_HOST" "$TL_USER" && { echo "$p: a login for $TL_HOST and $TL_USER exists already and is not a test account of Deploy Center. Left alone; nothing was made." >&2; return 1; }
  pw="$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom 2>/dev/null | head -c 24)" || true
  [ "${#pw}" = 24 ] || { echo "$p: no random password could be made" >&2; return 1; }
  tl_kc_add "$TL_HOST" "$TL_USER" "$pw" || { echo "$p: the keychain did not take the password; nothing was made" >&2; return 1; }
  rc=0
  out="$( ( cd "$TL_DIR" || exit 1
      export DEPLOY_CENTER_TEST_USER="$TL_USER" DEPLOY_CENTER_TEST_URL="$TL_URL"
      [ -z "$TL_PENV" ] || export "$TL_PENV=$pw"
      printf '%s\n' "$pw" | with_timeout 120 bash -c "$TL_CMD" ) 2>&1 )" || rc=$?
  line="$pw"; out="${out//$line/[hidden]}"
  if [ "$rc" != 0 ]; then
    tl_kc_del "$TL_HOST" "$TL_USER"
    echo "$p: the command failed (exit $rc); the account does not exist in the app and the password was removed again." >&2
    [ -z "$out" ] || printf '%s\n' "$out" | tail -n 15 | sed 's/^/  | /' >&2
    return 1
  fi
  n="$(jq -nc --arg p "$p" --arg u "$TL_USER" --arg h "$TL_HOST" --arg a "$TL_URL" --argjson t "$(date +%s)" '{project: $p, user: $u, host: $h, url: $a, created: $t}')"
  { [ ! -s "$(tl_file)" ] && echo '[]' || cat "$(tl_file)"; } | jq -c --argjson n "$n" '(if type == "array" then . else [] end) + [$n]' | atomic_write "$(tl_file)"
  chmod 600 "$(tl_file)" 2>/dev/null || true
  # A worktree made for this holds the local settings of the account: locked, no cleanup takes it once its branch is merged.
  git -C "$TL_DIR" worktree lock --reason "Deploy Center test account" "$TL_DIR" >/dev/null 2>&1 || true
  echo "$p: test account $TL_USER made by the repo's command; the password is in the keychain only. Address: $TL_URL"
}

tl_remove() {  # <project>
  local rec u h rc=0
  rec="$(tl_rec "$1")"; [ -n "$rec" ] || die "$1 has no test account made by Deploy Center. Nothing removed."
  u="$(jq -r .user <<<"$rec")"; h="$(jq -r .host <<<"$rec")"
  # Exit 44 = item not found (a lost entry): fine, still drop the record. Any other failure keeps the record.
  security delete-internet-password -s "$h" -a "$u" -l "$TL_LABEL" >/dev/null 2>&1 || rc=$?
  if [ "$rc" != 0 ] && [ "$rc" != 44 ]; then die "$1: the keychain item of $u could not be deleted (security exit $rc). The record was kept."; fi
  jq -c --arg p "$1" 'map(select(.project != $p))' "$(tl_file)" | atomic_write "$(tl_file)"; chmod 600 "$(tl_file)" 2>/dev/null || true
  echo "$1: the keychain item of $u is deleted. The account in the app itself stays: remove it there."
}

logins_test_main() {
  local sub="${1:-list}" js="${json:-0}" yes=0 all=0 a name="" hash="" usage="Usage: deploys logins test list [--json] | show <project> [--json] | suggest [<project>|--all] [--json] | init <project>|--all | create <project>|--all | remove <project> | approve <project> [--yes]"
  [ "$#" -eq 0 ] || shift
  while [ "$#" -gt 0 ]; do
    a="$1"; shift
    case "$a" in --json) js=1 ;; --yes) yes=1 ;; --all) all=1 ;; --hash) [ "$#" -ge 1 ] || die_usage "--hash needs a value"; hash="$1"; shift ;; -*) die_usage "Unknown option $a. $usage" ;; *) name="$a" ;; esac
  done
  command -v jq >/dev/null 2>&1 || die "deploys logins test needs jq"
  case "$sub" in show|approve|create|remove)   # the listed spelling (Shop for shop), so records and approvals sit under one name
    if [ -n "$name" ] && tl_project_ok "$name"; then name="$(tl_projects | grep -ixF -- "$name" | head -n 1)"; fi ;;
  esac
  TL_REPOS="$(tl_repos)"; TL_INDEX="$(tl_index)"   # here, not in tl_checkout: that runs in a subshell and would read it again for each project
  case "$sub" in
    -h|--help|help) echo "$usage"; return 0 ;;
    list) tl_list "$js" ;;
    show) [ -n "$name" ] || die_usage "$usage"; tl_show "$name" "$js" ;;
    suggest|init) declare -F ts_suggest_main >/dev/null || die "logins test $sub needs lib/logintests-suggest.sh next to deploys."
      if [ "$sub" = init ]; then require_write "logins test init"; ts_init_main "$name" "$all"; else ts_suggest_main "$name" "$all" "$js"; fi ;;
    approve) [ -n "$name" ] || die_usage "$usage"; require_write "logins test approve"; tl_approve "$name" "$yes" "$hash" ;;
    create)
      require_write "logins test create"; tl_kc
      if [ "$all" = 1 ]; then
        local bad=0 p made=0 skipped=0
        for p in $(tl_projects); do
          tl_state "$p"
          case "$TL_STATE" in
            missing) if tl_create "$p"; then made=$((made + 1)); else bad=1; fi ;;
            ready|shared) ;;
            *) skipped=$((skipped + 1)); echo "$p: skipped ($TL_STATE${TL_WHY:+; $TL_WHY})" ;;
          esac
        done
        echo "Made $made test account(s); $skipped project(s) skipped."
        return "$bad"
      fi
      [ -n "$name" ] || die_usage "$usage"
      tl_create "$name" ;;
    remove) [ -n "$name" ] || die_usage "$usage"; require_write "logins test remove"; tl_kc; tl_remove "$name" ;;
    *) die_usage "Unknown test subcommand $sub. $usage" ;;
  esac
}
