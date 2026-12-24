# shellcheck shell=bash
# lib/x-comment-live.sh — `deploys comment-live <project> [--yes]`: "Live since …" as a comment on each pull request the
# newest deploy of a project took live (IDEEN-4 #123). The deploy comes from the journal (live_last, lib/x-tag-live.sh).
# Nothing is written without --yes; observer mode refuses it. A comment is written once per pull request and commit
# (comment-live.json remembers them), so a second run adds none. Sourced by deploys; uses live_last_or_die, CONFIG_DIR,
# require_write, atomic_write, die, die_usage.
# x-command: comment-live | "Live since …" on each pull request the newest deploy took live (only with --yes, once each) | deploys comment-live <project> [--yes]

cl_file() { echo "$CONFIG_DIR/comment-live.json"; }

# comment_live_todo <live json> <done json>: [{n, title, key}] the pull requests without a comment for this commit yet.
comment_live_todo() {
  jq -c --argjson d "$2" '. as $l | [ .prs[] | . + {key: "\($l.repo)#\(.n)@\($l.sha[0:12])"} | select(($d[.key] // null) == null) ]' <<<"$1"
}

# cl_site_url <live json>: the production address of the project when the host names one and it is https, else nothing.
cl_site_url() {
  local plat name u
  plat="$(jq -r .platform <<<"$1")"; name="$(jq -r .name <<<"$1")"
  is_provider "$(pin_id "$plat")" || return 0
  u="$(DEPLOYS_ONLY="$name" "$SELF" "$(pin_id "$plat")" json </dev/null 2>/dev/null \
    | jq -r --arg n "$name" '[.[] | select(.name == $n or .id == $n)][0].url // empty' 2>/dev/null)" || return 0
  case "$u" in https://*[!A-Za-z0-9._~:/?#@!$\&\'\(\)*+,\;=%-]*|*[[:space:]]*) return 0 ;; https://?*) echo "$u" ;; esac
}

x_comment_live_main() {
  local p="" yes=0 l seen todo repo body n k f site
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      -*) die_usage "Usage: deploys comment-live <project> [--yes]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys comment-live <project> [--yes]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys comment-live <project> [--yes]"
  l="$(live_last_or_die "$p")" || exit 1
  f="$(cl_file)"
  # A damaged file would comment twice on what has its comment already: refused, left as it is.
  seen='{}'
  if [ -s "$f" ]; then
    seen="$(jq -c 'if type == "object" then . else error end' "$f" 2>/dev/null)" || seen=""
    [ -n "$seen" ] || die "$f could not be read; it was left as it is (fix or remove it)."
  fi
  todo="$(comment_live_todo "$l" "$seen")"
  repo="$(jq -r .repo <<<"$l")"
  site="$(cl_site_url "$l")"
  body="$(jq -r --arg u "$site" '"Live on \(.platform)/\(.name) since \(.at) (commit \(.sha[0:7]))." + (if $u != "" then "\n\nSite: \($u)" else "" end) + "\n\n---\n_Written by `deploys comment-live`._"' <<<"$l")"
  if [ "$(jq length <<<"$todo")" = 0 ]; then
    echo "Nothing to comment: $(if [ "$(jq '.prs | length' <<<"$l")" = 0 ]; then echo "the newest deploy of $p names no pull request"; else echo "every pull request of this deploy has its comment"; fi)."
    return 0
  fi
  if [ "$yes" != 1 ]; then
    echo "Would comment on $(jq length <<<"$todo") pull request(s) of $repo:"
    jq -r '.[] | "  #\(.n)\(if .title then " \(.title)" else "" end)"' <<<"$todo"
    echo "Text:"; sed 's/^/  /' <<<"$body"
    echo "Do it: deploys comment-live $p --yes"
    return 0
  fi
  require_write "comment-live"
  command -v gh >/dev/null 2>&1 || die "comment-live needs the GitHub CLI (gh) and its login"
  local failed=0
  while IFS=$'\t' read -r n k; do
    if gh api -X POST "repos/$repo/issues/$n/comments" -f "body=$body" >/dev/null 2>&1 </dev/null; then
      seen="$(jq -c --arg k "$k" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '. + {($k): $t}' <<<"$seen")"
      # Written after each comment: a run that stops here does not comment twice next time.
      printf '%s\n' "$seen" | atomic_write "$f" || die "Could not write $f"
      echo "Commented on #$n."
    else
      echo "Could not comment on #$n (may this login write to $repo?)." >&2; failed=$((failed + 1))
    fi
  done < <(jq -r '.[] | "\(.n)\t\(.key)"' <<<"$todo")
  [ "$failed" = 0 ]
}
