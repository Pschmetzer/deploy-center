#!/bin/bash
# lib/dryrun.sh — `deploys --dry-run <command>`: reads go out as always, a call that would change
# something is printed (method, address, body without secrets) and not sent.
#
# Every host is reached through curl, aws, gh, glab, vercel or git, so the one place for this is a
# folder of stand-ins at the front of PATH: it holds for every provider, child processes and
# whatever is added later, without any of them knowing. A stand-in passes a read on to the real
# tool and refuses a write, so the command stops there and reports that nothing was sent.
# Only calls to hosts are held back: settings on this computer are written as always.
#
#   dryrun_setup            (sourced by deploys) writes the stand-ins, extends PATH
#   dryrun.sh <tool> args   (what a stand-in runs)

DRYRUN_TOOLS="curl aws gh glab vercel git"

dryrun_setup() {
  local dir t real self
  self="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/dryrun.sh"
  [ -z "${DEPLOYS_DRY_RUN:-}" ] || return 0
  dir="$(mktemp -d "${TMPDIR:-/tmp}/deploys-dry-run.XXXXXX")" || return 1
  for t in $DRYRUN_TOOLS; do
    real="$(type -P "$t")" || continue
    printf '#!/bin/bash\nexec /bin/bash %q %q %q "$@"\n' "$self" "$t" "$real" > "$dir/$t" && chmod 700 "$dir/$t" || return 1
  done
  export DEPLOYS_DRY_RUN=1 PATH="$dir:$PATH"
  # The report goes to the terminal's stderr even where a caller keeps the tool's stderr to itself.
  exec 6>&2
}

dry_say() { { printf '%s\n' "$@" >&6; } 2>/dev/null || printf '%s\n' "$@" >&2; }

# Secrets out of a JSON body: by the name of the field, and by the shape of a known token.
DRYRUN_REDACT='
  def secret: test("(?i)token|secret|passw|passphrase|authorization|credential|private_?key|api_?key|^key$|^value$|^envs?$|env_?vars|environment_?variables|connection_?string|database_?url|^dsn$");
  def mask: gsub("(sk-|sk_live_|gh[pousr]_|github_pat_|glpat-|xox[abprs]-|rnd_|vcp_|npm_|nfp_|dop_v1_|AKIA|ya29\\.|eyJ)[A-Za-z0-9_.-]{8,}"; "***")
    | gsub("://[^/@ ]*@"; "://***@");
  def r: if type == "object" then with_entries(if (.key | secret) and .value != null and (.value | type) != "boolean" then .value = "***" else .value |= r end)
    elif type == "array" then map(r) elif type == "string" then mask else . end;
  r'

# The address without what could be a secret. A URL the caller fed on stdin is a secret link
# (a deploy hook, a signed address): only its host is shown.
dry_url() {
  local u="$1" hidden="$2" h
  if [ "$hidden" = 1 ]; then h="${u#*://}"; h="${h%%[/?#]*}"; printf '%s://%s/… (secret link)' "${u%%://*}" "${h##*@}"; return 0; fi
  printf '%s' "$u" | sed -E 's#://[^/@]*@#://***@#; s#([?&][^=&]*(token|secret|key|sig|signature|password|auth)[^=&]*=)[^&]*#\1***#g; s#(hooks\.slack\.com/services/|/webhooks/[0-9]+/|api\.telegram\.org/bot)[^?]*#\1***#'
}

# What a curl config value was before it was quoted.
dry_unq() { local v="$1"; v="${v#\"}"; v="${v%\"}"; v="${v//\\\"/\"}"; printf '%s' "${v//\\\\/\\}"; }

# dry_curl <real> args: GET and HEAD pass, and so does a GraphQL query (sent as POST).
dry_curl() {
  local real="$1"; shift
  local a method="" url="" body="" hasbody=0 cfg="" usecfg=0 hidden=0 out="" hdr="" wfmt="" stdinbody="" i n get=0
  local argv=("$@"); n=${#argv[@]}
  i=0
  while [ "$i" -lt "$n" ]; do
    a="${argv[$i]}"
    case "$a" in
      -K|--config) i=$((i + 1)); if [ "${argv[$i]:-}" = - ]; then usecfg=1; cfg="$(cat)"; else cfg="$(cat "${argv[$i]}")"; usecfg=2; fi ;;
      -X|--request) i=$((i + 1)); method="${argv[$i]:-}" ;;
      -X?*) method="${a#-X}" ;;
      -d|--data|--data-binary|--data-raw|--data-urlencode|--data-ascii|--json) i=$((i + 1)); body="${argv[$i]:-}"; hasbody=1 ;;
      -F|--form|--form-string|-T|--upload-file) i=$((i + 1)); body="(a file or form)"; hasbody=1; case "$a" in -T|--upload-file) method="${method:-PUT}" ;; esac ;;
      -o|--output) i=$((i + 1)); out="${argv[$i]:-}" ;;
      -D|--dump-header) i=$((i + 1)); hdr="${argv[$i]:-}" ;;
      -w|--write-out) i=$((i + 1)); wfmt="${argv[$i]:-}" ;;
      --url) i=$((i + 1)); url="${argv[$i]:-}" ;;
      -H|--header|-A|--user-agent|-e|--referer|-u|--user|--proto|--proto-redir|--connect-timeout|--max-time|-m|--max-redirs|--retry|--retry-delay|--retry-max-time|--cacert|--resolve|-r|--range|-b|-c|--cookie|--cookie-jar|--limit-rate|-x|--proxy|-E|--cert|--key|--interface|--max-filesize) i=$((i + 1)) ;;
      -I|--head) method="${method:-HEAD}" ;;
      -G|--get) get=1 ;;
      --*) ;;
      -?*) # a cluster like -sSfX: the last letter may take the next argument
           case "$a" in
             *X) i=$((i + 1)); method="${argv[$i]:-}" ;;
             *d) i=$((i + 1)); body="${argv[$i]:-}"; hasbody=1 ;;
             *o) i=$((i + 1)); out="${argv[$i]:-}" ;;
             *D) i=$((i + 1)); hdr="${argv[$i]:-}" ;;
             *w) i=$((i + 1)); wfmt="${argv[$i]:-}" ;;
             *[KHAmubcxeErTF]) i=$((i + 1)) ;;
             *I*) method="${method:-HEAD}" ;;
           esac ;;
      *) case "$a" in *://*) url="$a" ;; *) [ -n "$url" ] || url="$a" ;; esac ;;
    esac
    i=$((i + 1))
  done
  if [ "$usecfg" != 0 ]; then
    local line k v
    while IFS= read -r line; do
      case "$line" in *=*) ;; *) continue ;; esac
      k="${line%%=*}"; k="${k//[[:space:]]/}"; v="${line#*=}"; v="${v# }"
      case "$k" in
        url) url="$(dry_unq "$v")"; hidden=1 ;;
        request) method="$(dry_unq "$v")" ;;
        data|data-binary|data-raw) body="$(dry_unq "$v")"; hasbody=1 ;;
        output) out="$(dry_unq "$v")" ;;
        write-out) wfmt="$(dry_unq "$v")" ;;
      esac
    done <<< "$cfg"
  fi
  if [ "$hasbody" = 1 ]; then
    case "$body" in
      @-) if [ "$usecfg" != 1 ]; then stdinbody="$(cat)"; fi; body="$stdinbody" ;;
      @*) body="$(cat "${body#@}" 2>/dev/null)" || body="(a file)" ;;
    esac
  fi
  if [ -z "$method" ]; then if [ "$hasbody" = 1 ] && [ "$get" = 0 ]; then method=POST; else method=GET; fi; fi
  method="$(printf '%s' "$method" | tr '[:lower:]' '[:upper:]')"
  local read=0
  case "$method" in
    GET|HEAD|OPTIONS) read=1 ;;
    POST) case "$url" in *graphql*)
            printf '%s' "$body" | jq -e '(.query | type) == "string" and (.query | test("(^|\\})\\s*(mutation|subscription)\\b") | not)' >/dev/null 2>&1 && read=1 ;;
          esac ;;
  esac
  if [ "$read" = 1 ]; then
    if [ "$usecfg" = 1 ]; then printf '%s\n' "$cfg" | "$real" "$@"; exit $?; fi
    if [ -n "$stdinbody" ]; then printf '%s' "$stdinbody" | "$real" "$@"; exit $?; fi
    exec "$real" "$@"
  fi
  local shown=""
  if [ "$hasbody" = 1 ] && [ -n "$body" ]; then
    shown="$(printf '%s' "$body" | jq -c "$DRYRUN_REDACT" 2>/dev/null)" || shown=""
    [ -n "$shown" ] || shown="(${#body} characters, not JSON: not shown)"
  fi
  dry_say "DRY RUN, not sent: $method $(dry_url "$url" "$hidden")"
  [ -z "$shown" ] || dry_say "  body: $shown"
  # To the caller this is a clear refusal (400: not retried, nothing counts as started).
  local answer='{"message":"dry run: nothing was sent"}'
  [ -z "$hdr" ] || [ "$hdr" = - ] || printf 'HTTP/1.1 400 Dry Run\r\n\r\n' > "$hdr"
  if [ -n "$out" ] && [ "$out" != - ]; then [ "$out" = /dev/null ] || printf '%s' "$answer" > "$out"; answer=""; fi
  if [ -n "$wfmt" ]; then
    printf '%s' "$answer"
    wfmt="${wfmt//'%{http_code}'/400}"; wfmt="${wfmt//'%{time_total}'/0}"
    printf '%b' "$wfmt"
    case " $* " in *" --fail "*|*" -f "*|*" -sSf "*|*" -fsS "*|*" -fsSL "*|*" -sSfL "*) exit 22 ;; esac
    exit 0
  fi
  printf '%s' "$answer"
  exit 22
}

# dry_args_read <tool> args: whether a command line tool only reads.
dry_args_read() {
  local tool="$1"; shift
  local a prev="" m="" fields=0 q="" w1="" w2=""
  for a in "$@"; do
    case "$prev" in -X|--method) m="$a" ;; -f|-F|--field|--raw-field) fields=1; case "$a" in query=*) q="${a#query=}" ;; esac ;; --input) fields=1 ;; esac
    case "$a" in
      --method=*) m="${a#*=}" ;;
      -X?*) m="${a#-X}" ;;
      --field=*|--raw-field=*|--input=*) fields=1 ;;
      -*) ;;
      *) case "$prev" in --profile|--region|--output|-R|--repo|--hostname|--scope|--token|--cwd|-X|--method|-f|-F|--field|--raw-field|-H|--header|--input|--jq|-q) ;;
           *) if [ -z "$w1" ]; then w1="$a"; elif [ -z "$w2" ]; then w2="$a"; fi ;;
         esac ;;
    esac
    prev="$a"
  done
  case "$tool" in
    aws) case "$w2" in list-*|get-*|describe-*|head-*|batch-get-*|filter-log-events|ls|tail) return 0 ;; esac
         case "$w1:$w2" in sso:login|configure:list) return 0 ;; esac; return 1 ;;
  esac
  if [ "$w1" = api ]; then
    if [ "$w2" = graphql ]; then case "$q" in *mutation*) return 1 ;; esac; return 0; fi
    case "$m" in GET|get|HEAD) return 0 ;; "") [ "$fields" = 0 ]; return ;; esac
    return 1
  fi
  [ -n "$w1" ] || return 0   # --version, --help
  case "$w1" in auth|whoami|version|help|status|search|ls|list|inspect|logs) return 0 ;; esac
  case "$w2" in view|list|ls|status|checks|diff|watch|get|inspect|download|clone) return 0 ;; esac
  return 1
}

# git: only a push writes to a host.
dry_git() {
  local real="$1"; shift
  local a skip=0
  for a in "$@"; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    case "$a" in -C|-c|--git-dir|--work-tree|--namespace) skip=1 ;; -*) ;; *) break ;; esac
    a=""
  done
  if [ "${a:-}" = push ]; then
    dry_say "DRY RUN, not run: git $(printf '%s ' "$@" | sed -E 's#://[^/@ ]*@#://***@#g')"
    echo "dry run: nothing was sent" >&2; exit 1
  fi
  exec "$real" "$@"
}

dry_tool() {
  local tool="$1" real="$2"; shift 2
  if dry_args_read "$tool" "$@"; then exec "$real" "$@"; fi
  local a shown=""
  for a in "$@"; do
    case "$a" in *=*) case "$(printf '%s' "${a%%=*}" | tr '[:upper:]' '[:lower:]')" in *token*|*secret*|*password*|*key*|*value*) a="${a%%=*}=***" ;; esac ;; esac
    shown="$shown $a"
  done
  dry_say "DRY RUN, not run: $tool$(printf '%s' "$shown" | sed -E 's#://[^/@ ]*@#://***@#g; s#(--(token|secret|password|value)[= ])[^ ]+#\1***#g')"
  echo "dry run: nothing was sent" >&2
  exit 254
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  tool="${1:-}"; real="${2:-}"; shift 2 || exit 2
  case "$tool" in
    curl) dry_curl "$real" "$@" ;;
    aws|gh|glab|vercel) dry_tool "$tool" "$real" "$@" ;;
    git) dry_git "$real" "$@" ;;
    *) exit 2 ;;
  esac
fi
