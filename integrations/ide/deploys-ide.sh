#!/bin/bash
# deploys-ide.sh — Deploy Center for editors that run a command and show its output: JetBrains IDEs (External Tools),
# Zed (tasks), Sublime Text (build systems) and the like. Read-only: it never starts a build, a deploy or a rollback.
#
#   deploys-ide.sh status                  what builds or failed, then what has commits that are not live
#   deploys-ide.sh why [<project>]         why a project is not live, with the command that clears each reason
#   deploys-ide.sh logs [<project>]        the end of the newest build log, keys masked
#   deploys-ide.sh is-live [<commit>|#42]  is it live yet, and where (default: HEAD of the folder's repo)
#
# Without a project, the one project that deploys from the current folder's git repo (its remotes, "upstream" left
# out); when several do, it lists them. Run it with the project folder as the working directory.
#
# Env: DEPLOYS       the CLI (default: the app bundle, then deploys on PATH)
#      DEPLOYS_LANG  de: messages in German
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

de=false
case "${DEPLOYS_LANG:-${LANG:-}}" in de*) de=true ;; esac
say() { if $de; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi; }
usage() { sed -n '5,8p' "$0" | sed 's/^# \{0,1\}//'; }

bin="${DEPLOYS:-}"
if [ -z "$bin" ]; then
  for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
    [ -x "$c" ] && { bin="$c"; break; }
  done
  [ -n "$bin" ] || bin="$(command -v deploys 2>/dev/null)"
fi

# "host/owner/name" in lower case from a remote URL in any spelling (git@host:path, https://, ssh://); the CLI's repos
# as it writes them: "owner/name" is GitHub, "gitlab.com/group/name" names its host first.
repo_key() {
  local s="$1" host path
  s="${s%/}"; s="${s%.git}"
  case "$s" in
    *://*) s="${s#*://}"; s="${s#*@}"; host="${s%%/*}"; path="${s#*/}"; host="${host%%:*}" ;;
    *@*:*) s="${s#*@}"; host="${s%%:*}"; path="${s#*:}" ;;
    *.*/*/*) host="${s%%/*}"; path="${s#*/}" ;;
    */*) host=github.com; path="$s" ;;
    *) return 1 ;;
  esac
  host="${host#www.}"
  case "$path" in */*) ;; *) return 1 ;; esac
  printf '%s/%s\n' "$host" "$path" | tr '[:upper:]' '[:lower:]'
}

# The projects ("platform:name") that deploy from the current folder's repo, one per line.
this_repo() {
  local keys="" url k list
  command -v git >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 1
  while read -r name url _; do
    [ "$name" = upstream ] && continue
    k="$(repo_key "$url")" && keys="$keys $k"
  done < <(git remote -v 2>/dev/null)
  [ -n "$keys" ] || return 1
  list="$("$bin" status --json --no-github </dev/null 2>/dev/null)" || return 1
  printf '%s' "$list" | jq -r '.[] | select(type == "object" and (.repo // "") != "") | "\(.repo)\t\(.platform):\(.name)"' 2>/dev/null \
    | while IFS="$(printf '\t')" read -r repo ref; do
        k="$(repo_key "$repo")" || continue
        case " $keys " in *" $k "*) echo "$ref" ;; esac
      done
}

project_or_this() {
  local p="${1:-}" found n
  if [ -n "$p" ]; then echo "$p"; return 0; fi
  found="$(this_repo)"
  n="$(printf '%s' "$found" | grep -c . || true)"
  if [ "$n" = 1 ]; then echo "$found"; return 0; fi
  if [ "$n" -gt 1 ]; then
    say "Several projects deploy from this repo; name one:" "Mehrere Projekte deployen aus diesem Repo; nenne eins:" >&2
    printf '%s\n' "$found" | sed 's/^/  /' >&2
  else
    say "No project deploys from this folder's repo; name one (deploys list shows them)." \
        "Kein Projekt deployt aus dem Repo dieses Ordners; nenne eins (deploys list zeigt sie)." >&2
  fi
  return 2
}

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  -h|--help|"") usage; [ -n "$cmd" ]; exit $? ;;
esac
if [ -z "$bin" ] || ! command -v "$bin" >/dev/null 2>&1; then
  say "The deploys CLI was not found. Install Deploy Center, or set DEPLOYS to the CLI." \
      "Die deploys-CLI wurde nicht gefunden. Installiere Deploy Center oder setze DEPLOYS auf die CLI." >&2
  exit 127
fi

case "$cmd" in
  status)
    "$bin" status --no-github </dev/null; rc=$?
    echo
    "$bin" changed </dev/null || rc=$?
    exit "$rc" ;;
  why|logs)
    p="$(project_or_this "${1:-}")" || exit 2
    exec "$bin" "$cmd" "$p" </dev/null ;;
  is-live)
    ref="${1:-}"
    if [ -z "$ref" ]; then
      ref="$(git rev-parse HEAD 2>/dev/null)" || {
        say "Not in a git repo. Give a commit or #42." "Kein Git-Repo. Gib einen Commit oder #42 an." >&2; exit 2; }
    fi
    case "$ref" in
      \#[0-9]*) case "${ref#\#}" in *[!0-9]*) ref=bad ;; esac ;;
      *[!0-9a-fA-F]*) ref=bad ;;
      *) [ "${#ref}" -ge 7 ] && [ "${#ref}" -le 40 ] || ref=bad ;;
    esac
    if [ "$ref" = bad ]; then say "A commit (7 to 40 hex characters) or #42." "Ein Commit (7 bis 40 Hex-Zeichen) oder #42." >&2; exit 2; fi
    exec "$bin" is-live "$ref" </dev/null ;;
  *)
    say "Unknown command: $cmd" "Unbekannter Befehl: $cmd" >&2; usage >&2; exit 2 ;;
esac
