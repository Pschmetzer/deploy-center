#!/bin/bash
# providers/hook.sh — a generic "deploy hook" provider for deploys.
#
# Any host that gives you a build-trigger URL: Cloudflare Pages deploy hooks, Netlify build
# hooks, DigitalOcean App Platform, Coolify, Dokploy, Amplify webhooks, a CI's
# workflow_dispatch. A POST to the URL starts a build; there is no status API behind it, so a
# 2xx answer is all we know ("triggered"). See docs/providers/hook.md.
#
# Opt-in: it shows up only once a hook is added.
#
#   deploys hook add <name> <url|-> [--repo owner/name] [--ref main] [--site https://…]
#                    [--status-url https://…] [--method POST] [--header 'Name: value'] [--body '{…}']
#   deploys hook remove <name>
#   deploys hook list
#   deploys hook deploy <name>          trigger the hook
#   deploys hook set-key <name>         replace the stored URL (read from stdin)
#   deploys hook json | doctor          for the app
#
# Config:  $CONFIG_DIR/hooks.json        [{name, method, headers, body, repo, ref, site}]
# State:   $CONFIG_DIR/hook-state.json   {name: {sha, msg, at, ok, http}} of the last trigger
# Secrets: the URL itself is a secret (anyone with it can start builds). It lives in the
#          keychain as deploy-center-hook-<name>, or without a keychain in a 0600 file under
#          $CONFIG_DIR/hook-urls/. Header values hold only references like $TOKEN, read from
#          the environment when the hook fires. No URL or header value is ever printed.
#
# Sourced by deploys (which brings die, with_heads, CONFIG_DIR). Run directly, it loads
# deploys as a library itself.

# Run on its own, without deploys: how many status addresses are asked at once (deploys has the full parallel_limit).
declare -F parallel_limit >/dev/null || parallel_limit() { printf '%s' "${DEPLOYS_PARALLEL:-$1}"; }
HOOK_CAPS='{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}'
HOOK_KEYCHAIN_PREFIX="deploy-center-hook-"

hook_config() { echo "$CONFIG_DIR/hooks.json"; }
# file_lock / file_unlock come from deploys; run alone, this stand-in does the same (noclobber lock file).
_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
hook_state_file() { echo "$CONFIG_DIR/hook-state.json"; }
hook_list_raw() { local f; f="$(hook_config)"; if [ -s "$f" ]; then cat "$f"; else echo '[]'; fi; }
hook_state() { local f; f="$(hook_state_file)"; if [ -s "$f" ]; then cat "$f"; else echo '{}'; fi; }
# Writes go through a temp file in the same folder, so a crash never leaves half a file.
hook_write() { local f="$1" t c; c="$(cat)"; [ -n "$c" ] || return 1; t="$(mktemp "$f.XXXXXX")" && printf '%s\n' "$c" > "$t" && chmod 600 "$t" && mv -f "$t" "$f"; }

hook_valid_name() {
  case "$1" in ''|-*|*[!A-Za-z0-9._-]*) die "A hook name is letters, digits, dot, dash or underscore: \"$1\"";; esac
  [ "${#1}" -le 64 ] || die "A hook name is at most 64 characters"
}
hook_entry() { hook_list_raw | jq -c --arg n "$1" '.[] | select(.name == $n)'; }

# ---------- the URL, a secret ----------

# keychain on a Mac, else files. DEPLOYS_HOOK_STORE=keychain|file forces one.
hook_store() {
  case "${DEPLOYS_HOOK_STORE:-}" in keychain|file) echo "$DEPLOYS_HOOK_STORE"; return;; esac
  if [ "$(uname)" = Darwin ] && command -v security >/dev/null 2>&1; then echo keychain; else echo file; fi
}
hook_url_file() { echo "$CONFIG_DIR/hook-urls/$1"; }

# Shown instead of the URL: scheme and host only. The path is where the secret is.
hook_mask() {
  local u="$1" rest host
  case "$u" in *://*) ;; *) echo "•••"; return;; esac
  rest="${u#*://}"; host="${rest%%[/?#]*}"; host="${host##*@}"
  echo "${u%%://*}://$host/•••"
}

# hook_v6_groups <ipv6>: the eight groups of an address, four hex digits each, one line ("0000:0000:...:0001"); nothing
# when it is no IPv6 text. Resolves "::" and a trailing dotted IPv4, so every spelling of one address looks the same.
hook_v6_groups() {
  local a="$1" left right v4 l r i n out="" g
  case "$a" in *[!0-9a-f:.]*|"") return 1 ;; esac
  case "$a" in *.*)
    v4="${a##*:}"; a="${a%"$v4"}"
    [[ "$v4" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    a="$a$(printf '%x:%x' $(( BASH_REMATCH[1] * 256 + BASH_REMATCH[2] )) $(( BASH_REMATCH[3] * 256 + BASH_REMATCH[4] )))" ;;
  esac
  case "$a" in *::*::*) return 1 ;; esac
  case "$a" in
    *::*) left="${a%%::*}"; right="${a#*::}" ;;
    *) left="$a"; right="" ;;
  esac
  l=(); r=()
  if [ -n "$left" ]; then IFS=: read -r -a l <<< "$left"; fi
  if [ -n "$right" ]; then IFS=: read -r -a r <<< "$right"; fi
  n=$(( 8 - ${#l[@]} - ${#r[@]} ))
  case "$a" in *::*) [ "$n" -ge 1 ] || return 1 ;; *) [ "$n" -eq 0 ] || return 1 ;; esac
  for g in ${l[@]+"${l[@]}"}; do out="$out $g"; done
  i=0; case "$a" in *::*) while [ "$i" -lt "$n" ]; do out="$out 0"; i=$((i + 1)); done ;; esac
  for g in ${r[@]+"${r[@]}"}; do out="$out $g"; done
  local res="" sep=""
  for g in $out; do
    [[ "$g" =~ ^[0-9a-f]{1,4}$ ]] || return 1
    res="$res$sep$(printf '%04x' "0x$g")"; sep=":"
  done
  printf '%s' "$res"
}

# hook_private_host <host>: succeeds when the host is this machine, a private or link-local
# address or a cloud metadata name: a hook URL there is a request into the user's own network
# (an agent could aim `hook add` at http://169.254.169.254/ and read what comes back as an error).
hook_private_host() {
  local h="$1" o o1 o2 o3 o4 rest
  h="$(printf '%s' "$h" | tr '[:upper:]' '[:lower:]')"; h="${h#[}"; h="${h%]}"; h="${h%.}"
  case "$h" in
    localhost|*.localhost|*.local|*.internal|*.localdomain|*.lan|*.home.arpa|metadata|instance-data) return 0 ;;
  esac
  case "$h" in
    *:*)  # IPv6: loopback, unspecified, unique-local, link-local, IPv4-mapped.
      # Also multicast (ff..), site-local (fec0..), NAT64 (64:ff9b::), 6to4 (2002::), Teredo (2001:0::),
      # documentation (2001:db8::) and discard (100::) ranges: they carry or hide an IPv4 or never route.
      case "$h" in ::|::1|fc*|fd*|fe8*|fe9*|fea*|feb*|fec*|fed*|fee*|fef*|ff*|::ffff:*|0:0:0:0:0:0:0:*|64:ff9b:*|2002:*|2001:0:*|2001:db8:*|100::*) return 0 ;; esac
      # Any other spelling of the same address (0:0:0:0:0:ffff:7f00:1, ::127.0.0.1, 0000:...:0001): written out in
      # full, an IPv4 inside (::a.b.c.d, ::ffff:a.b.c.d) is judged as that IPv4. One that cannot be read is refused.
      o="$(hook_v6_groups "$h")" || return 0
      case "$o" in
        0000:0000:0000:0000:0000:0000:*|0000:0000:0000:0000:0000:ffff:*)
          IFS=: read -r _ _ _ _ _ _ o1 o2 <<< "$o"
          hook_private_host "$(( 0x${o1:0:2} )).$(( 0x${o1:2:2} )).$(( 0x${o2:0:2} )).$(( 0x${o2:2:2} ))" && return 0 ;;
        fc*|fd*|fe[89a-f]*|ff*|0064:ff9b:*|2002:*|2001:0000:*|2001:0db8:*|0100:*) return 0 ;;
      esac
      return 1 ;;
  esac
  # An IPv4 written any other way than four decimal numbers (2130706433, 0x7f.1, 017.0.0.1)
  # is the same address to curl: refuse it rather than parse every spelling.
  if [[ "$h" =~ ^[0-9.]+$ ]] || [[ "$h" =~ ^0x[0-9a-f]+ ]] || [[ "$h" =~ \.0x ]]; then
    [[ "$h" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || return 0
    IFS=. read -r o1 o2 o3 o4 <<< "$h"; rest="$o1$o2$o3$o4"
    for o in "$o1" "$o2" "$o3" "$o4"; do case "$o" in 0?*) return 0 ;; esac; [ "$o" -le 255 ] || return 0; done
    case "$o1" in 0|10|127) return 0 ;; esac
    [ "$o1" = 169 ] && [ "$o2" = 254 ] && return 0
    [ "$o1" = 172 ] && [ "$o2" -ge 16 ] && [ "$o2" -le 31 ] && return 0
    [ "$o1" = 192 ] && [ "$o2" = 168 ] && return 0
    [ "$o1" = 100 ] && [ "$o2" -ge 64 ] && [ "$o2" -le 127 ] && return 0
    [ "$o1" = 198 ] && { [ "$o2" = 18 ] || [ "$o2" = 19 ]; } && return 0   # 198.18.0.0/15 benchmarking
    [ "$o1" -ge 224 ] && return 0                                        # multicast, reserved, broadcast
    [ "$o1" = 192 ] && [ "$o2" = 0 ] && [ "$o3" -le 2 ] && return 0      # 192.0.0.0/24, 192.0.2.0/24
    [ "$o1" = 192 ] && [ "$o2" = 88 ] && [ "$o3" = 99 ] && return 0      # 6to4 relay
    [ "$o1" = 198 ] && [ "$o2" = 51 ] && [ "$o3" = 100 ] && return 0
    [ "$o1" = 203 ] && [ "$o2" = 0 ] && [ "$o3" = 113 ] && return 0
    return 1
  fi
  # A name with no dot ("intranet") only resolves inside someone's network.
  case "$h" in *.*) return 1 ;; *) return 0 ;; esac
}

# The addresses a name has, one per line (nothing when there is no resolver or no answer). A seam
# for the tests.
hook_resolve() {  # hook_resolve <host>
  # getent exits 2 for a name with no answer: that is "nothing", which hook_pin explains, not the end of the command.
  if command -v getent >/dev/null 2>&1; then getent ahosts "$1" 2>/dev/null | awk '{ print $1 }' | sort -u || true
  elif command -v dscacheutil >/dev/null 2>&1; then dscacheutil -q host -a name "$1" 2>/dev/null | awk '/^ip(v6)?_address:/ { print $2 }' | sort -u || true
  fi
}

# For an https URL with a name in it: looks the name up, dies when an address is private or local
# (a name like 127.0.0.1.nip.io, or one an attacker's DNS turns around later), and prints the curl
# config line `connect-to = "host:port:address:port"` that makes curl use the address that was checked
# (no second lookup that could answer differently: DNS rebinding). Not `resolve =`: with a proxy
# (HTTPS_PROXY, ALL_PROXY, ~/.curlrc) curl would hand the proxy the name, and the proxy would look it
# up itself; with connect-to the proxy is asked for the checked address (the certificate and Host stay
# the name's). With private targets allowed nothing is being checked: `resolve =`, so a proxy that only
# takes names works. Nothing for an address in the URL.
hook_pin() {  # hook_pin <url>
  local u="$1" a h port=443 addrs ip pick=""
  case "$u" in https://*) ;; *) return 0 ;; esac
  a="${u#*://}"; a="${a%%[/?#]*}"
  case "$a" in \[*\]*) return 0 ;; esac
  h="${a%%:*}"; [ "$h" = "$a" ] || port="${a##*:}"
  case "$port" in ""|*[!0-9]*) return 0 ;; esac
  [[ "$h" =~ ^[0-9.]+$ ]] && return 0
  addrs="$(hook_resolve "$h")"
  # No answer is not "public": without a lookup nothing proves the name is not a private address,
  # and curl would look it up again on its own. Refused unless private targets are allowed.
  if [ -z "$addrs" ]; then
    [ -z "${HOOK_ALLOW_PRIVATE:-}" ] || return 0
    die "The hook address $h could not be looked up, so it cannot be checked for private addresses. Try again, or allow it: deploys hook add <name> - --allow-private (or HOOK_ALLOW_PRIVATE=1)."
  fi
  for ip in $addrs; do
    if [ -z "${HOOK_ALLOW_PRIVATE:-}" ] && hook_private_host "$ip"; then
      die "The hook address $h points at a private or local address ($ip). If that is meant: deploys hook add <name> - --allow-private (or HOOK_ALLOW_PRIVATE=1)."
    fi
    case "$ip" in *:*) [ -n "$pick" ] || pick="[$ip]" ;; *) case "$pick" in ""|"["*) pick="$ip" ;; esac ;; esac
  done
  if [ -n "${HOOK_ALLOW_PRIVATE:-}" ]; then printf 'resolve = "%s:%s:%s"\n' "$h" "$port" "$pick"
  else printf 'connect-to = "%s:%s:%s:%s"\n' "$h" "$port" "$pick" "$port"; fi
}

hook_check_url() {
  local u="$1" a h
  # The host exactly, not a prefix: http://localhost.example.com is someone else's machine.
  # No user@ in the address at all: http://localhost:1@evil.com is evil.com to curl.
  a="${u#*://}"; a="${a%%[/?#]*}"
  h="$a"; case "$h" in \[*\]*) h="${h%%]*}]" ;; *) h="${h%%:*}" ;; esac
  # No user@ at all, http or https: https://evil.com@127.0.0.1/x goes to 127.0.0.1, whatever stands in front.
  case "$u" in http://*|https://*) case "$a" in *@*) die "The hook URL has a user name in front of the host (user@host): not allowed" ;; esac ;; esac
  case "$u" in https://*) ;;
    # Plain http only to this Mac: the host exactly, with or without a port.
    http://*) case "$a" in *@*) h="" ;; esac
      case "$h" in localhost|127.0.0.1|\[::1\]) ;;
        *) die "Use the https:// address of the hook: over http the secret URL travels in the clear (only localhost may use http)";; esac ;;
    *) die "That is not a hook URL (it should start with https://)";; esac
  case "$u" in https://*) if [ -z "${HOOK_ALLOW_PRIVATE:-}" ] && hook_private_host "$h"; then
    die "The hook URL points at a private or local address ($h). If that is meant: deploys hook add <name> - --allow-private (or HOOK_ALLOW_PRIVATE=1)."
  fi ;; esac
  case "$u" in *[[:space:]\"\'\\]*) die "The hook URL contains spaces, quotes or backslashes";; esac
  [ "${#u}" -le 2048 ] || die "The hook URL is longer than 2048 characters"
  hook_pin "$u" >/dev/null
}

hook_url_save() {
  local n="$1" u="$2"
  if [ "$(hook_store)" = keychain ]; then
    # Through `security -i` on stdin: the URL never shows up in the process list.
    printf 'add-generic-password -U -a %s -s %s%s -w "%s"\n' "$USER" "$HOOK_KEYCHAIN_PREFIX" "$n${KC_SUFFIX:-}" "$u" | security -i >/dev/null \
      || die "Could not save the hook URL in the keychain"
  else
    mkdir -p "$CONFIG_DIR/hook-urls" && chmod 700 "$CONFIG_DIR/hook-urls"
    ( umask 077; printf '%s' "$u" > "$(hook_url_file "$n")" ) || die "Could not save the hook URL"
    chmod 600 "$(hook_url_file "$n")"
  fi
}
hook_url_get() {
  if [ "$(hook_store)" = keychain ]; then security find-generic-password -a "$USER" -s "$HOOK_KEYCHAIN_PREFIX$1${KC_SUFFIX:-}" -w 2>/dev/null
  else cat "$(hook_url_file "$1")" 2>/dev/null; fi
}
# Whether one is stored, without reading it out.
hook_url_stored() {
  if [ "$(hook_store)" = keychain ]; then security find-generic-password -a "$USER" -s "$HOOK_KEYCHAIN_PREFIX$1${KC_SUFFIX:-}" >/dev/null 2>&1
  else [ -s "$(hook_url_file "$1")" ]; fi
}
hook_url_forget() {
  if [ "$(hook_store)" = keychain ]; then security delete-generic-password -a "$USER" -s "$HOOK_KEYCHAIN_PREFIX$1${KC_SUFFIX:-}" >/dev/null 2>&1 || true
  else rm -f "$(hook_url_file "$1")"; fi
}

# The host of a URL, lower case, without user and port. Empty when it cannot be told for sure.
hook_host() {
  local a="${1#*://}"; [ "$a" != "$1" ] || return 0
  a="${a%%[/?#]*}"; case "$a" in *\\*) return 0 ;; esac
  a="${a##*@}"; case "$a" in \[*) a="${a%%]*}]" ;; *) a="${a%%:*}" ;; esac
  hook_lc "$a"
}
# Where the platform's own keys may go: the hosts of that platform. Prints nothing and fails for a
# variable that is nobody's platform key. "-" means: to no hook.
hook_key_hosts() {
  local u
  case "$1" in
    RENDER_API_KEY) echo api.render.com ;;
    VERCEL_TOKEN) echo api.vercel.com ;;
    NETLIFY_AUTH_TOKEN) echo api.netlify.com ;;
    CLOUDFLARE_API_TOKEN) echo api.cloudflare.com ;;
    DENO_DEPLOY_TOKEN) echo api.deno.com ;;
    DIGITALOCEAN_TOKEN) echo api.digitalocean.com ;;
    FIREBASE_ACCESS_TOKEN|GOOGLE_OAUTH_ACCESS_TOKEN) echo '*.googleapis.com' ;;
    FLY_API_TOKEN) echo "api.machines.dev api.fly.io" ;;
    GITHUB_PAGES_TOKEN|GH_TOKEN|GITHUB_TOKEN) echo api.github.com ;;
    GITLAB_TOKEN) u="${GITLAB_HOST:-gitlab.com}"; hook_host "https://${u#*://}"; echo ;;
    HEROKU_API_KEY) echo api.heroku.com ;;
    KOYEB_TOKEN) echo app.koyeb.com ;;
    NORTHFLANK_TOKEN) echo api.northflank.com ;;
    RAILWAY_API_TOKEN) echo "backboard.railway.app backboard.railway.com" ;;
    COOLIFY_TOKEN)
      u="${COOLIFY_URL:-}"; [ -n "$u" ] || u="$(jq -r '.url // empty' "$CONFIG_DIR/coolify.json" 2>/dev/null)" || u=""
      case "$u" in "") echo - ;; *://*) hook_host "$u"; echo ;; *) hook_host "https://$u"; echo ;; esac ;;
    ARGOCD_AUTH_TOKEN)
      u="${ARGOCD_SERVER:-}"; [ -n "$u" ] || u="$(jq -r '.url // empty' "$CONFIG_DIR/argocd.json" 2>/dev/null)" || u=""
      case "$u" in "") echo - ;; *://*) hook_host "$u"; echo ;; *) hook_host "https://$u"; echo ;; esac ;;
    ANTHROPIC_API_KEY|OPENAI_API_KEY|AWS_SECRET_ACCESS_KEY|AWS_SESSION_TOKEN) echo - ;;
    *_API_KEY_CMD|*_TOKEN_CMD) echo - ;;
    *) return 1 ;;
  esac
}
# May $<name> go to <url>? A platform key only to its platform, over https, or where
# DEPLOYS_HOOK_ENV_ALLOW="NAME@host ..." says so: that is your environment, which hooks.json cannot write.
hook_env_allowed() {  # hook_env_allowed <name> <url>
  local hosts h host pair
  hosts="$(hook_key_hosts "$1")" || return 0
  host="$(hook_host "$2")"
  case "$2" in https://*) ;; *) return 1 ;; esac
  [ -n "$host" ] || return 1
  for pair in ${DEPLOYS_HOOK_ENV_ALLOW:-}; do [ "$pair" != "$1@$host" ] || return 0; done
  set -f
  for h in $hosts; do
    case "$h" in
      \*.*) case "$host" in *"${h#\*}") set +f; return 0 ;; esac ;;
      *) [ "$host" != "$h" ] || { set +f; return 0; } ;;
    esac
  done
  set +f
  return 1
}
# $TOKEN and ${TOKEN} in a header value, from the environment. Nothing else is expanded
# (no eval, no command substitution). An unset variable stops the trigger (status 1); a key that
# may not go to <url> stops it too (status 2). The reason is on stderr.
hook_expand() {  # hook_expand <value> [<url the header goes to>]
  local s="$1" url="${2:-}" out="" v re='^([^$]*)\$(\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))(.*)$'
  while [[ "$s" =~ $re ]]; do
    v="${BASH_REMATCH[3]:-${BASH_REMATCH[4]}}"
    local pre="${BASH_REMATCH[1]}" rest="${BASH_REMATCH[5]}"
    # The CLI's own tokens (DEPLOYS_TASKS_TOKEN, DEPLOYS_ANTHROPIC_API_KEY ...) never go to a hook host.
    case "$v" in DEPLOYS_*) echo "\$$v (a Deploy Center setting, never sent to a hook)" >&2; return 1;; esac
    hook_env_allowed "$v" "$url" || { echo "\$$v is a platform key and is not sent to $(hook_host "$url"). If that host is meant to get it: export DEPLOYS_HOOK_ENV_ALLOW=\"$v@$(hook_host "$url")\"" >&2; return 2; }
    [ -n "${!v+x}" ] || { echo "\$$v" >&2; return 1; }
    out+="$pre${!v}"; s="$rest"
  done
  printf '%s' "$out$s"
}
# Known token shapes (GitHub, GitLab, npm, OpenAI/Anthropic sk-, Stripe, Slack, AWS, Google, JWT ...).
HOOK_TOKEN_RE='gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|npm_[A-Za-z0-9]{30,}|sk-[A-Za-z0-9_-]{20,}'
HOOK_TOKEN_RE="$HOOK_TOKEN_RE"'|(sk|rk)_(live|test)_[A-Za-z0-9]{16,}|whsec_[A-Za-z0-9]{24,}|AIza[0-9A-Za-z_-]{30,}|(AKIA|ASIA)[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}'
HOOK_TOKEN_RE="$HOOK_TOKEN_RE"'|(vercel|vcp|vck|rnd|nfp|dop_v1|sbp|cfut|cfat|dckr_pat)_[A-Za-z0-9_-]{16,}|eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'
# A name that says "credential", in any letter case: X-API-KEY, AUTHORIZATION, X-Auth-TOKEN ...
HOOK_SECRET_NAME_RE='auth|token|key|secret|passw|pwd|cookie|credential|signature|session'
hook_lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
hook_secret_name() { [[ "$(hook_lc "$1")" =~ $HOOK_SECRET_NAME_RE ]]; }
hook_has_token() { [[ "$1" =~ $HOOK_TOKEN_RE ]]; }
# A --body is stored as written and sent as is (no $VAR expansion), so it may hold no secret:
# no known token shape and no literal value under a credential-looking key.
hook_body_secret() {
  hook_has_token "$1" && return 0
  printf '%s' "$1" | jq -e --arg re "$HOOK_SECRET_NAME_RE" '
    [paths(scalars) as $p | select(($p | map(strings) | join(".") | ascii_downcase | test($re)))
     | getpath($p) | select(type == "string" and . != "")] | length > 0' >/dev/null 2>&1
}
# A --status-url is kept in hooks.json in the clear: no token shape and no credential-named
# query parameter (?token=, &api_key=, ?sig= ...).
hook_url_secret() {
  local q="${1#*\?}" kv k
  hook_has_token "$1" && return 0
  [ "$q" != "$1" ] || return 1
  q="${q%%#*}"
  while [ -n "$q" ]; do
    kv="${q%%&*}"; k="${kv%%=*}"
    [ "$k" = "$kv" ] || [ -z "${kv#*=}" ] || ! hook_secret_name "$k" || return 0
    [ "$kv" = "$q" ] && break; q="${q#*&}"
  done
  return 1
}
# The environment variables a hook's headers send (names only, never values): [names].
hook_env_names() { jq -c '[(.headers // {})[] | scan("\\$\\{?([A-Za-z_][A-Za-z0-9_]*)") | .[0]] | unique'; }
# A value for curl's config file: backslashes and quotes escaped.
# Newlines, returns and tabs as \n, \r, \t (curl reads those escapes): a body over several lines
# would otherwise end the option and leave the rest as garbage.
hook_cq() {
  local s="${1//\\/\\\\}"; s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"; s="${s//$'\r'/\\r}"; s="${s//$'\t'/\\t}"
  printf '"%s"' "$s"
}

# ---------- the contract ----------

# Compact, with printf: deploys greps it (meta_flag, meta_str) and doctor reads it without jq.
# Off by default (defaultOn false). Each hook's URL is its own secret, so there is no keyEnv and
# no single keychain item: the URLs live under deploy-center-hook-<name> (see below).
hook_meta() {
  printf '{"id":"hook","name":"hook","label":"Deploy hook","noun":"hook","deployMeans":"build","defaultOn":false,"keyEnv":[],"keychain":null,"caps":%s,"note":"No status API: a 2xx answer to the hook counts as ready (lastState \\"triggered\\")."}\n' "$HOOK_CAPS"
}

# Set up as soon as one hook is configured.
hook_ready() { [ "$(hook_list_raw | jq 'length' 2>/dev/null || echo 0)" -gt 0 ]; }
# hook_known: a silent check for the functions below. hook_has (the contract) prints the id.
hook_known() { hook_valid_name "$1" >/dev/null 2>&1 || return 1; [ -n "$(hook_entry "$1")" ]; }
hook_has() { hook_known "${1:-}" && echo "$1"; }

# How long after a good trigger the list shows "queued" instead of "ready": a build usually
# takes that long, and green straight away would hide one that fails. HOOK_QUEUED_SECS, else 180.
hook_queued_secs() {
  case "${HOOK_QUEUED_SECS:-}" in ''|*[!0-9]*) echo 180 ;; *) echo "$HOOK_QUEUED_SECS" ;; esac
}

hook_json() {
  local list st stored='{}' n
  list="$(hook_list_raw)"; st="$(hook_state)"
  for n in $(echo "$list" | jq -r '.[].name'); do
    hook_url_stored "$n" && stored="$(echo "$stored" | jq -c --arg n "$n" '.[$n] = true')"
  done
  list="$(echo "$list" | jq --argjson st "$st" --argjson ok "$stored" --argjson now "$(date +%s)" --argjson qs "$(hook_queued_secs)" '[.[] | ($st[.name] // {}) as $s | {
      name, id:.name,
      # Whether a push builds by itself is up to the host; this side cannot tell.
      auto:null,
      deployable:($ok[.name] // false), paused:false,
      repo:(.repo // null), ref:(if .repo then (.ref // "main") else (.ref // null) end),
      domain:((.site // "") | sub("^https?://";"") | sub("/.*$";"") | if . == "" then null else . end),
      url:(.site // null), dashboardUrl:null,
      lastAt:($s.at // null),
      lastState:(if $s.at == null then null elif $s.ok then "triggered" else "trigger failed (\($s.error // "HTTP \($s.http // "?")"))" end),
      # The branch head when the hook fired, not a commit seen live: the host may build another
      # branch or commit. lastSha keeps it for "commits since the last trigger"; triggeredSha
      # says what it is, so the app need not call it live (PRV-077).
      lastSha:($s.sha // null), triggeredSha:($s.sha // null), lastMsg:($s.msg // null),
      fetchError:(if $ok[.name] then null else "the hook URL is not stored here (deploys hook set-key \(.name))" end),
      # No status API: a 2xx answer is as far as anyone can see. For a while after it the build
      # is likely still running, so the list says queued, then ready (PRV-125).
      phase:(if $s.at == null then null elif $s.ok then (if ($now - $s.at) < $qs then "queued" else "ready" end) else "failed" end)}]
    | sort_by((.name // "") | ascii_downcase)')"
  # With a status address, its answer is what the list says (ph empty: no answer, the guess above stays). Asked side
  # by side and for 5 s only: one slow server must not hold up the whole list (`hook status` waits longer).
  local ph tmpd lim i=0 names=() pids=() HOOK_STATUS_MAXTIME=5
  tmpd="$(mktemp -d)"; lim="$(parallel_limit 8)"
  for n in $(hook_list_raw | jq -r '.[] | select(.statusUrl) | .name'); do
    [ "$(echo "$list" | jq -r --arg n "$n" '.[] | select(.name == $n) | .phase // ""')" != "" ] || continue
    ( hook_status "$n" 2>/dev/null | cut -f2,3 > "$tmpd/$i" ) &
    pids+=("$!"); names+=("$n"); i=$((i + 1))
    par_room "$lim"
  done
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  i=0
  for n in ${names[@]+"${names[@]}"}; do
    ph="$(cat "$tmpd/$i" 2>/dev/null)"; i=$((i + 1))
    case "$ph" in *"status address"*) list="$(echo "$list" | jq --arg n "$n" --arg p "${ph%%$'\t'*}" 'map(if .name == $n and (.lastState == "triggered" or ((.lastState // "" | startswith("trigger failed")) and ($p == "failed" or $p == "canceled"))) then .phase = $p
          # The build of this trigger failed: its commit is not live. buildFailed keeps the project waiting (CHANGED_RULE),
          # latestSha lets lib/shafail.sh hold that commit back, so nothing builds it again by itself.
          | if $p == "failed" or $p == "canceled" then . + {buildFailed:true, latestSha:.lastSha} else . end else . end)')" ;; esac
  done
  rm -rf "$tmpd"
  # No GitHub calls here: `deploys hook json` adds the branch heads (provider_json).
  echo "$list"
}

hook_off() {
  hook_known "${1:-}" || die "No hook named \"${1:-}\""
  die "Deploy hook cannot turn off auto-deploy: that is a setting at the host (for example Cloudflare Pages > Settings > Builds > Branch control, Netlify > Build settings > Stop builds, Coolify > Auto Deploy, DigitalOcean > Source > Autodeploy). Turn it off there; the hook keeps working."
}

# The head of the branch right now, so the trigger can say which commit it asked for.
hook_head() {
  local repo="$1" ref="$2"
  type -P gh >/dev/null 2>&1 && [ -z "${DEPLOYS_NO_GITHUB:-}" ] || return 0
  gh api "repos/$repo/commits/$(jq -rn --arg r "$ref" '$r|@uri')" 2>/dev/null \
    | jq -c '{sha, msg:(.commit.message | split("\n")[0])}' 2>/dev/null || true
}

hook_record() {
  local n="$1" rec="$2" st f
  f="$(hook_state_file)"
  # Two triggers at once (a group deploy) must not overwrite each other: file_lock (a lock file
  # made with noclobber), given up after five seconds, a crashed run's lock taken over after a minute.
  file_lock "$f" 60 || { echo "Warning: hook state is locked; the trigger of $n is not recorded" >&2; return 0; }
  # A broken state file is kept aside and started anew, with a warning: the trigger did happen.
  if ! st="$(hook_state | jq -c --arg n "$n" --argjson r "$rec" '.[$n] = $r' 2>/dev/null)"; then
    cp "$f" "$f.bak" 2>/dev/null || true
    echo "Warning: $f was not readable; kept as $f.bak and started anew" >&2
    st="$(jq -nc --arg n "$n" --argjson r "$rec" '{($n): $r}')"
  fi
  echo "$st" | hook_write "$f"
  file_unlock "$f"
}

# Fire the hook once (never again on failure: it may already have started a build).
hook_deploy_json() {
  local n="${1:-}" e u method headers body cfg out errf code rc=0 h hv miss head sha=null msg=null now rec repo ref
  hook_known "$n" || die "No hook named \"$n\""
  local _a; for _a in "${@:2}"; do case "$_a" in --preview|--sha) ;; --no-cache) die "Deploy hook cannot clear the build cache: the hook builds what the host is set to build.";; -*) die "Deploy hook: unknown option $_a";; esac; done
  case " ${*:2} " in
    *" --preview "*) die "Deploy hook cannot start a preview: the hook builds what the host is set to build.";;
    *" --sha "*) die "Deploy hook cannot deploy a given commit: the hook builds what the host is set to build.";;
  esac
  e="$(hook_entry "$n")"
  # A hook added with --allow-private keeps that: its private address is checked as allowed at every start.
  [ "$(echo "$e" | jq -r '.allowPrivate // false' 2>/dev/null)" != true ] || local HOOK_ALLOW_PRIVATE=1
  u="$(hook_url_get "$n")" || u=""
  [ -n "$u" ] || die "The URL of hook $n is not stored here. Store it: pbpaste | deploys hook set-key $n"
  method="$(echo "$e" | jq -r '.method // "POST"')"
  body="$(echo "$e" | jq -r '.body // empty')"
  repo="$(echo "$e" | jq -r '.repo // empty')"; ref="$(echo "$e" | jq -r '.ref // "main"')"
  # curl's errors go to a file of our own too: a name next to $out (out.err) could be a link someone
  # planted in a shared /tmp, and the shell would write through it.
  cfg="$(umask 077; mktemp)"; out="$(umask 077; mktemp)"; errf="$(umask 077; mktemp)"
  # The name is looked up here, checked, and curl is told which address to use (see hook_pin).
  local pin lock=""
  pin="$(hook_pin "$u")" || { rm -f "$cfg" "$out" "$errf"; exit 1; }
  # The URL and the headers go to curl on stdin (a config), never on its command line.
  {
    printf 'url = %s\nrequest = %s\n' "$(hook_cq "$u")" "$(hook_cq "$method")"
    printf 'silent\nshow-error\nmax-time = 30\nproto = "=https,http"\noutput = %s\nwrite-out = "%%{http_code}"\n' "$(hook_cq "$out")"
    printf 'header = "User-Agent: deploy-center"\n'
    [ -z "$pin" ] || printf '%s\n' "$pin"
    [ -z "$body" ] || printf 'header = "Content-Type: application/json"\ndata = %s\n' "$(hook_cq "$body")"
  } > "$cfg"
  headers="$(echo "$e" | jq -r '(.headers // {}) | to_entries[] | "\(.key)\t\(.value)"')"
  while IFS=$'\t' read -r h hv; do
    [ -n "$h" ] || continue
    local erc=0; hv="$(hook_expand "$hv" "$u" 2>&1)" || erc=$?
    if [ "$erc" != 0 ]; then miss="$hv"; rm -f "$cfg" "$out" "$errf"
      [ "$erc" != 2 ] || die "Hook $n did not start: its $h header: $miss"
      die "Hook $n needs $miss in the environment for its $h header"; fi
    printf 'header = %s\n' "$(hook_cq "$h: $hv")" >> "$cfg"
  done <<< "$headers"
  if [ -n "$repo" ]; then head="$(hook_head "$repo" "$ref")"
    [ -z "$head" ] || { sha="$(echo "$head" | jq -c .sha)"; msg="$(echo "$head" | jq -c .msg)"; }
  fi
  # Two clicks or two runs must not build twice: the same one-minute lock as the other providers.
  if declare -F start_lock >/dev/null; then
    # In a subshell: start_lock's die would end the script here and leave the config, which
    # holds the secret URL, in the temp folder.
    lock="$( start_lock "hook-$n" )" || { rm -f "$cfg" "$out" "$errf"; exit 1; }
  fi
  code="$(curl -K - < "$cfg" 2>"$errf")" || rc=$?
  local said=""; said="$(head -c 200 "$out" 2>/dev/null | tr '\n\r\t' '   ')" || said=""
  rm -f "$cfg" "$out"
  now="$(date +%s)"
  # Nothing can have started when the call never left (no such host, no connection: curl 6, 7) or the host
  # refused it (4xx): the lock for a second try is not kept for a minute then. After a 5xx or a timeout it is.
  # A proxy that refused the tunnel: the request never reached the host.
  local tunnel=""; [ "$rc" = 0 ] || ! grep -qE 'CONNECT tunnel failed|from proxy after CONNECT' "$errf" 2>/dev/null || tunnel=1
  case "$tunnel$rc:$code" in 1*|6:*|7:*|0:4[0-9][0-9]) [ -z "$lock" ] || rm -f "$lock" ;; esac
  if [ "$rc" = 0 ] && [[ "$code" =~ ^2[0-9][0-9]$ ]]; then
    rec="$(jq -nc --argjson sha "$sha" --argjson msg "$msg" --argjson at "$now" --arg c "$code" '{ok:true, http:($c|tonumber), at:$at, sha:$sha, msg:$msg}')"
    hook_record "$n" "$rec"; rm -f "$errf"
    jq -nc --arg n "$n" --argjson r "$rec" --arg site "$(echo "$e" | jq -r '.site // empty')" '{name:$n, id:"\($n)@\($r.at)", url:(if $site == "" then null else $site end), phase:"queued", state:"triggered", http:$r.http, sha:$r.sha, at:$r.at,
      note:"The host accepted the trigger; it reports no build status."}'
    return 0
  fi
  # curl's own error, with the URL masked in case it names it.
  local err; err="$(tail -n 1 "$errf" 2>/dev/null | cut -c1-200)"; rm -f "$errf"
  err="${err//"$u"/$(hook_mask "$u")}"
  said="${said//"$u"/$(hook_mask "$u")}"
  if [ "$rc" != 0 ]; then err="no answer (${err:-curl exit $rc})"; else err="HTTP ${code:-000}${said:+: $said}"; fi
  # A failed trigger keeps the sha of the last good one: what is live has not moved.
  rec="$(hook_state | jq -c --arg n "$n" --argjson at "$now" --arg e "$err" --arg c "${code:-0}" '(.[$n] // {}) + {ok:false, http:($c|tonumber? // 0), at:$at, error:$e}')" \
    || rec="$(jq -nc --argjson at "$now" --arg e "$err" '{ok:false, http:0, at:$at, error:$e}')"
  hook_record "$n" "$rec"
  # No answer (curl failed, a timeout): the host may have started a build anyway.
  [ -z "$tunnel" ] || die "Hook $n did not start a build: $err. The proxy refused the connection. It is asked for the checked address, not the name; a proxy that only takes names needs the hook added with --allow-private (no address check)."
  case "$rc" in 6|7) die "Hook $n did not start a build: $err" ;; esac
  [ "$rc" = 0 ] || die "Hook $n: $err. Whether a build started is unknown: look at the host before triggering again"
  case "$code" in 3[0-9][0-9]|5[0-9][0-9]) die "Hook $n: $err. Whether a build started is unknown: look at the host before triggering again" ;; esac
  die "Hook $n did not start a build: $err"
}

# The contract's line: deployId<TAB>phase<TAB>state. The id is name@time of the last trigger,
# "none" when it was never triggered. Always final ("ready" after a 2xx, never "queued"):
# `deploys watch` waits on this line, and no later answer will ever tell it more.
# With a statusUrl: the phase it reports now (ready, building, failed), or nothing when it does not
# answer or says something else. The URL goes to curl on stdin, the address is the one that was checked.
hook_status_grace() {
  case "${HOOK_STATUS_GRACE:-}" in ''|*[!0-9]*) echo 30 ;; *) echo "$HOOK_STATUS_GRACE" ;; esac
}
# scheme://host:port of a URL, lower case.
hook_origin() { local a="${1#*://}"; [ "$a" != "$1" ] || return 0; hook_lc "${1%%://*}://${a%%[/?#]*}"; }
# The hook's own headers go to a status address on the same origin as the hook itself (the host that
# already gets them), and nowhere else. A header that cannot be filled in is left out.
hook_status_headers() {  # hook_status_headers <name> <statusUrl>: prints config lines for -K
  local e hurl h hv
  e="$(hook_entry "$1")"
  [ "$(printf '%s' "$e" | jq -r '(.headers // {}) | length' 2>/dev/null || echo 0)" != 0 ] || return 0
  hurl="$(hook_url_get "$1")" || return 0
  [ -n "$hurl" ] && [ "$(hook_origin "$hurl")" = "$(hook_origin "$2")" ] || return 0
  while IFS=$'\t' read -r h hv; do
    [ -n "$h" ] || continue
    hv="$(hook_expand "$hv" "$2" 2>/dev/null)" || continue
    printf 'header = %s\n' "$(hook_cq "$h: $hv")"
  done <<<"$(printf '%s' "$e" | jq -r '(.headers // {}) | to_entries[] | "\(.key)\t\(.value)"')"
}
# The build a status address reports: a top-level field, or that of the first (newest) entry of a
# list: [..], deployments (DigitalOcean), workflow_runs (GitHub, whose "completed" has a conclusion).
HOOK_STATUS_JQ='(if type == "array" then .[0]
    elif type == "object" and (.workflow_runs | type) == "array" then .workflow_runs[0]
    elif type == "object" and (.deployments | type) == "array" then .deployments[0]
    else . end) // {}
  | (.phase // .status // .state // .deployment.status // "") as $s
  | (if $s == "completed" and (.conclusion // null) != null then .conclusion else $s end) | tostring | ascii_downcase'
hook_remote_phase() {  # hook_remote_phase <statusUrl> [<hook name, for its headers>]
  local u="$1" pin body v
  pin="$(hook_pin "$u" 2>/dev/null)" || return 0
  body="$({ printf 'url = %s\n' "$(hook_cq "$u")"; [ -z "$pin" ] || printf '%s\n' "$pin"
    [ -z "${2:-}" ] || hook_status_headers "$2" "$u"
    printf 'silent\nfail\nmax-time = %s\nproto = "=https,http"\nheader = "Accept: application/json"\n' "${HOOK_STATUS_MAXTIME:-20}"; } | curl -K - 2>/dev/null)" || return 0
  v="$(printf '%s' "$body" | jq -r "$HOOK_STATUS_JQ" 2>/dev/null)" || return 0
  case "$v" in
    ready|success|succeeded|live|active|deployed|completed|passed) echo ready ;;
    building|in_progress|running|deploying|started|initializing|pending_deploy) echo building ;;
    queued|pending|pending_build) echo queued ;;
    failed|failure|error|errored|timed_out|startup_failure) echo failed ;;
    canceled|cancelled|skipped) echo canceled ;;
  esac
}
hook_status() {
  local n="${1:-}" su ph; hook_known "$n" || die "No hook named \"$n\""
  su="$(hook_entry "$n" | jq -r '.statusUrl // empty')"
  [ "$(hook_entry "$n" | jq -r '.allowPrivate // false')" != true ] || local HOOK_ALLOW_PRIVATE=1
  if [ -n "$su" ] && ph="$(hook_remote_phase "$su" "$n")" && [ -n "$ph" ]; then
    # Right after a trigger the address may still report the build before it.
    case "$ph" in ready|failed|canceled) [ "$(hook_state | jq -r --arg n "$n" --argjson now "$(date +%s)" --argjson g "$(hook_status_grace)" '(.[$n] // null) | . != null and .ok == true and ($now - .at) < $g')" != true ] || ph=queued ;; esac
    hook_state | jq -r --arg n "$n" --arg p "$ph" '(.[$n] // null) as $s | ["\($n)@\($s.at // 0)", $p, "reported by the status address"] | @tsv'
    return 0
  fi
  hook_state | jq -r --arg n "$n" '(.[$n] // null) as $s
    | if $s == null then ["none", "", "never triggered"]
      else ["\($n)@\($s.at)", (if $s.ok then "ready" else "failed" end), (if $s.ok then "triggered" else "trigger failed" end)] end | @tsv'
}
hook_latest() { hook_status "$1"; }
# deploys hook status <name>: as JSON, for people and scripts, with the phase the list shows
# (queued for a while after a trigger, see hook_queued_secs).
hook_cli_status() {
  local n="${1:-}"; hook_known "$n" || die "No hook named \"$n\""
  hook_state | jq -c --arg n "$n" --argjson now "$(date +%s)" --argjson qs "$(hook_queued_secs)" '(.[$n] // null) as $s | {name:$n,
    phase:(if $s == null then null elif $s.ok then (if ($now - $s.at) < $qs then "queued" else "ready" end) else "failed" end),
    state:(if $s == null then "never triggered" elif $s.ok then "triggered" else "trigger failed" end),
    at:($s.at // null), sha:($s.sha // null)}'
}
hook_cancel() { die "Deploy hook cannot cancel a build: there is no API behind it. Cancel it at the host."; }
hook_rollback() { die "Deploy hook cannot roll back: there is no API behind it. Roll back at the host."; }
hook_logs() { die "Deploy hook cannot show logs: there is no API behind it. The build log is at the host."; }

# A hook has no dashboard: hook_url is the site itself, which is not where its log is.
hook_log_url() { return 1; }
hook_url() {
  local n="${1:-}" s; hook_known "$n" || die "No hook named \"$n\""
  s="$(hook_entry "$n" | jq -r '.site // empty')"
  [ -n "$s" ] || die "Hook $n has no site address (deploys hook add $n - --site https://…)"
  echo "$s"
}

# Replace the stored URL, read from stdin (a new hook URL after rotating it at the host).
hook_set_key() {
  local n="${1:-}" u; hook_known "$n" || die "No hook named \"$n\". Add it: deploys hook add $n -"
  IFS= read -r u || true
  [ -n "$u" ] || die "Pipe the hook URL in: pbpaste | deploys hook set-key $n"
  [ "$(hook_entry "$n" | jq -r '.allowPrivate // false')" != true ] || local HOOK_ALLOW_PRIVATE=1
  hook_check_url "$u"; hook_url_save "$n" "$u"
  echo "URL of hook $n saved ($(hook_mask "$u"))."
}

# Its fields join `deploys doctor`, so each is named for the hook (no bare "ready").
hook_doctor() {
  local list n u items='[]' ok
  list="$(hook_list_raw)"
  for n in $(echo "$list" | jq -r '.[].name'); do
    ok=false; u="$(hook_url_get "$n" 2>/dev/null || true)"; [ -n "$u" ] && ok=true
    items="$(echo "$items" | jq -c --arg n "$n" --arg m "$( [ -n "$u" ] && hook_mask "$u")" --argjson ok "$ok" \
      --argjson e "$(echo "$list" | jq -c --arg n "$n" '.[] | select(.name == $n)')" \
      '. + [{name:$n, stored:$ok, url:(if $ok then $m else null end), method:($e.method // "POST"),
             headers:(($e.headers // {}) | keys), env:([($e.headers // {})[] | scan("\\$\\{?([A-Za-z_][A-Za-z0-9_]*)") | .[0]] | unique),
             repo:($e.repo // null), site:($e.site // null)}]')"
  done
  jq -nc --arg store "$(hook_store)" --argjson h "$items" --argjson curl "$(command -v curl >/dev/null && echo true || echo false)" \
    '{hookReady:($h | length > 0), hookStore:$store, hookCurl:$curl, hooks:$h}'
}

# ---------- commands ----------

hook_add() {
  local n="${1:-}" u="${2:-}" repo="" ref="" site="" status_url="" method="" body="" headers='{}' h k v
  [ -n "$n" ] && [ -n "$u" ] || die "Usage: deploys hook add <name> <url|-> [--repo owner/name] [--ref main] [--site https://…] [--status-url https://…] [--method POST] [--header 'Name: value'] [--body '{…}'] [--no-header Name] [--no-body] [--no-status-url] [--allow-private]"
  hook_valid_name "$n"; shift 2
  local drop='[]' nobody="" nostatus=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-header) drop="$(echo "$drop" | jq -c --arg k "${2:?--no-header <name>}" '. + [$k]')"; shift;;
      --no-body) nobody=1;;
      --no-status-url) nostatus=1;;
      --repo) repo="${2:?--repo owner/name}"; shift;;
      --ref) ref="${2:?--ref <branch>}"; shift;;
      --site) site="${2:?--site https://…}"; shift;;
      --status-url) status_url="${2:?--status-url https://…}"; shift;;
      --allow-private) HOOK_ALLOW_PRIVATE=1;;
      --method) method="$(echo "${2:?--method POST}" | tr '[:lower:]' '[:upper:]')"; shift;;
      --body) body="${2:?--body '{…}'}"; shift;;
      --header) h="${2:?--header 'Name: value'}"; shift
        k="${h%%:*}"; v="${h#*:}"; v="${v# }"
        [ "$k" != "$h" ] && [[ "$k" =~ ^[A-Za-z0-9-]+$ ]] || die "A header is 'Name: value'"
        # Secrets stay out of the file: a credential-looking header must name a variable.
        # A reference is the whole secret part: "$TOKEN", "${TOKEN}" or "<scheme> $TOKEN".
        local ref_re='^([A-Za-z]+ )?\$(\{[A-Za-z_][A-Za-z0-9_]*\}|[A-Za-z_][A-Za-z0-9_]*)$'
        if { hook_secret_name "$k" || hook_has_token "$v"; } && ! [[ "$v" =~ $ref_re ]]; then
          die "The $k header looks like a secret. Put it in the environment and write a reference: --header '$k: Bearer \$TOKEN'"
        fi
        case "$v" in *'$DEPLOYS_'*|*'${DEPLOYS_'*) die "The $k header names a Deploy Center setting (\$DEPLOYS_…): those are never sent to a hook";; esac
        headers="$(echo "$headers" | jq -c --arg k "$k" --arg v "$v" '.[$k] = $v')";;
      *) die "Unknown option $1";;
    esac; shift
  done
  case "$method" in ""|POST|GET|PUT|PATCH) ;; *) die "--method is POST, GET, PUT or PATCH";; esac
  [ -z "$repo" ] || [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "--repo is owner/name"
  [ -z "$site" ] || [[ "$site" =~ ^https?://[^[:space:]]+$ ]] || die "--site is an http(s) address"
  # statusUrl: an address that answers JSON with the state of the last build (see hook_remote_phase).
  [ -z "$status_url" ] || hook_check_url "$status_url"
  [ -z "$status_url" ] || ! hook_url_secret "$status_url" || die "The --status-url carries a token or key: it would be stored in the clear in hooks.json. Use an address without one"
  [ -z "$body" ] || echo "$body" | jq -e . >/dev/null 2>&1 || die "--body is JSON"
  [ -z "$body" ] || ! hook_body_secret "$body" || die "The --body looks like it holds a secret: it is stored and sent as written. Put the secret in a header that names a variable: --header 'Authorization: Bearer \$TOKEN'"
  # "-" reads the URL from stdin: it then stays out of the shell history.
  if [ "$u" = - ]; then IFS= read -r u || true; [ -n "$u" ] || die "No URL on stdin"; fi
  hook_check_url "$u"
  # An existing hook is updated, not replaced: what is not given again (method, headers, body,
  # repo, ref, site) stays as it was, and the answer names what was kept. Given headers are added
  # to the ones there.
  local old existed=0 kept
  old="$(hook_entry "$n")"; [ -n "$old" ] && existed=1; [ -n "$old" ] || old='{}'
  old="$(echo "$old" | jq -c --argjson d "$drop" --arg nb "$nobody" --arg ns "$nostatus" '
    (if .headers then .headers |= with_entries(select(.key as $k | $d | any(ascii_downcase == ($k | ascii_downcase)) | not)) else . end)
    | (if $nb != "" then del(.body) else . end) | (if $ns != "" then del(.statusUrl) else . end)')"
  hook_url_save "$n" "$u"
  local ap=""; [ -z "${HOOK_ALLOW_PRIVATE:-}" ] || ap=1
  hook_list_raw | jq --arg n "$n" --arg m "$method" --argjson h "$headers" --arg b "$body" --arg r "$repo" --arg f "$ref" --arg s "$site" --arg su "$status_url" --arg ap "$ap" --argjson o "$old" '
      (($o.headers // {}) + $h) as $hs
      | map(select(.name != $n)) + [{name:$n, method:(if $m != "" then $m else ($o.method // "POST") end)}
        + (if ($hs | length) > 0 then {headers:$hs} else {} end)
        + (if $b != "" then {body:$b} elif $o.body then {body:$o.body} else {} end)
        + (if $r != "" then {repo:$r, ref:(if $f != "" then $f else ($o.ref // "main") end)}
           elif $o.repo then {repo:$o.repo, ref:(if $f != "" then $f else ($o.ref // "main") end)}
           elif $f != "" then {ref:$f} elif $o.ref then {ref:$o.ref} else {} end)
        + (if $s != "" then {site:$s} elif $o.site then {site:$o.site} else {} end)
        + (if $su != "" then {statusUrl:$su} elif $o.statusUrl then {statusUrl:$o.statusUrl} else {} end)
        + (if $ap != "" or $o.allowPrivate == true then {allowPrivate:true} else {} end)]
      | sort_by(.name)' | hook_write "$(hook_config)"
  if [ "$existed" = 1 ]; then
    local old_su; old_su="$(echo "$old" | jq -r '.statusUrl // ""')"
    [ -z "$old_su" ] || old_su="$(hook_mask "$old_su")"
    kept="$(echo "$old" | jq -r --arg msu "$old_su" --arg m "$method" --argjson h "$headers" --arg b "$body" --arg r "$repo" --arg f "$ref" --arg s "$site" --arg su "$status_url" '
      [ (if $su == "" and .statusUrl then "statusUrl \($msu)" else empty end),
        (if $m == "" and .method then "method \(.method)" else empty end),
        (((.headers // {}) | keys) - ($h | keys) | select(length > 0) | "headers \(join(", "))"),
        (if $b == "" and .body then "body" else empty end),
        (if $r == "" and .repo then "repo \(.repo)" else empty end),
        (if $f == "" and .ref then "ref \(.ref)" else empty end),
        (if $s == "" and .site then "site \(.site)" else empty end) ] | join("; ")')"
    echo "Hook $n updated ($(hook_mask "$u"))${kept:+; kept: $kept}."
  else echo "Hook $n added ($(hook_mask "$u"))."; fi
  # Say which variables leave this machine, and to which host: a header can send any of them.
  local envs; envs="$(hook_entry "$n" | hook_env_names | jq -r 'map("$" + .) | join(", ")')"
  [ -z "$envs" ] || echo "Each trigger sends $envs from the environment to $(hook_mask "$u" | sed 's#/•••$##')."
}

hook_remove() {
  local n="${1:-}"; [ -n "$n" ] || die "Usage: deploys hook remove <name>"
  hook_known "$n" || die "No hook named \"$n\""
  hook_list_raw | jq --arg n "$n" 'map(select(.name != $n))' | hook_write "$(hook_config)"
  # The secret URL goes first: whatever happens to the state below, a removed hook keeps no URL here.
  hook_url_forget "$n"
  # Under the lock hook_record takes: a trigger at this moment must not bring the removed entry back.
  local sf lk="" st; sf="$(hook_state_file)"; if file_lock "$sf" 60; then lk=1; fi
  # A broken state file is kept aside and started anew (as hook_record does), never written over with nothing.
  if ! st="$(hook_state | jq -c --arg n "$n" 'del(.[$n])' 2>/dev/null)" || [ -z "$st" ]; then
    cp "$sf" "$sf.bak" 2>/dev/null || true
    echo "Warning: $sf was not readable; kept as $sf.bak and started anew" >&2; st='{}'
  fi
  echo "$st" | hook_write "$sf" || echo "Warning: could not write $sf" >&2
  [ -z "$lk" ] || file_unlock "$sf"
  echo "Hook $n removed. The URL still works at the host until you delete or rotate it there."
}

hook_list() {
  local list n u rows=""
  list="$(hook_list_raw)"
  [ "$(echo "$list" | jq length)" -gt 0 ] || { echo "No hooks yet. Add one: deploys hook add <name> -  (URL on stdin)"; return 0; }
  for n in $(echo "$list" | jq -r '.[].name'); do
    u="$(hook_url_get "$n" 2>/dev/null || true)"
    rows+="$(echo "$list" | jq -r --arg n "$n" --arg m "$( if [ -n "$u" ]; then hook_mask "$u"; else echo "(not stored)"; fi)" --argjson st "$(hook_state)" \
      '.[] | select(.name == $n) | ($st[.name] // {}) as $s | [.name, (.method // "POST"), $m,
        (if .repo then "\(.repo)@\(.ref // "main")" else "-" end), (.site // "-"),
        ([(.headers // {})[] | scan("\\$\\{?([A-Za-z_][A-Za-z0-9_]*)") | .[0]] | unique | if length == 0 then "-" else map("$" + .) | join(",") end),
        (if $s.at == null then "never" elif $s.ok then ($s.at | strftime("%Y-%m-%d %H:%M")) + " ok" else ($s.at | strftime("%Y-%m-%d %H:%M")) + " failed" end)] | @tsv')"$'\n'
  done
  printf 'NAME\tMETHOD\tURL\tREPO\tSITE\tSENDS\tLAST TRIGGER (UTC)\n%s' "$rows" \
    | if command -v column >/dev/null 2>&1; then column -t -s $'\t'; else cat; fi
}

hook_cli() {
  local c="${1:-list}"; [ $# -eq 0 ] || shift
  case "$c" in
    add) hook_add "$@";;
    remove|rm) hook_remove "$@";;
    list) hook_list;;
    json) hook_json;;
    deploy) hook_deploy_json "$@" | jq -r '"Triggered \(.name) (HTTP \(.http)). The host reports no build status; watch it there."';;
    deploy-json) hook_deploy_json "$@";;
    status) hook_cli_status "$@";;
    open|url) hook_url "$@";;
    set-key) hook_set_key "$@";;
    autodeploy-off|off) hook_off "$@";;
    cancel) hook_cancel;; rollback) hook_rollback;; logs) hook_logs;;
    doctor) hook_doctor;;
    meta) hook_meta;;
    *) die "Usage: deploys hook add|remove|list|deploy|set-key|json|doctor";;
  esac
}

# Commands people type that are not the contract's: deploys hook add|remove|list|deploy.
hook_cli_add() { hook_add "$@"; }
hook_cli_remove() { hook_remove "$@"; }
hook_cli_rm() { hook_remove "$@"; }
hook_cli_list() { hook_list; }
hook_cli_deploy() { hook_cli deploy "$@"; }

# Run directly: load deploys as a library. deploys sources this file again; HOOK_DIRECT keeps
# that inner load from running the commands a second time.
if [ "${BASH_SOURCE[0]}" = "$0" ] && [ -z "${HOOK_DIRECT:-}" ]; then
  HOOK_DIRECT=1
  _hook_args=("$@"); set --
  # shellcheck source=../deploys
  DEPLOYS_LIB=1 . "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/deploys"
  hook_cli ${_hook_args[@]+"${_hook_args[@]}"}
fi
