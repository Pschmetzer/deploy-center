# shellcheck shell=bash
# lib/x-comment-next.sh — `deploys comment-next <project> [--yes]`: before a deploy, "goes live with the next deploy" as a
# comment on each pull request that waits (docs/IDEEN-34-markt.md #10). The counterpart of `deploys comment-live`.
# Never by itself: no deploy calls it. Nothing is written without --yes; observer mode refuses it. One comment per pull
# request and project (comment-next.json remembers them), so a second run adds none. Exit 1 when a comment failed. The list is `changed`'s pendingList
# (GitHub only, at most the 100 newest). Sourced by deploys; uses SELF, CONFIG_DIR, require_write, atomic_write, die,
# die_usage.
# x-command: comment-next | before a deploy: "goes live with the next deploy" on each waiting pull request (only with --yes, once each) | deploys comment-next <project> [--yes]

cn_file() { echo "$CONFIG_DIR/comment-next.json"; }

# comment_next_todo <row json> <done json>: [{n, title, key}] the waiting pull requests without this project's comment.
comment_next_todo() {
  jq -c --argjson d "$2" '. as $r | [ (.pendingList // [])[] | select((.n | type) == "number")
    | {n, title: ((.title // "") | gsub("[\\x00-\\x1f\\x7f]+"; " ")), key: "\($r.repo)#\(.n):\($r.platform)/\($r.name)"}
    | select(($d[.key] // null) == null) ]' <<<"$1"
}

x_comment_next_main() {
  local p="" yes=0 rows row count seen todo repo body n k f failed="" nfail=0 usage="Usage: deploys comment-next <project> [--yes]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  # changed exits 1 when some project could not be read; the one asked for may still be there.
  rows="$(DEPLOYS_ONLY="${p#*:}" "$SELF" changed --json </dev/null)" || true
  rows="$(jq -c --arg p "$p" '[.[] | select(.name == $p or "\(.platform):\(.name)" == $p)]' <<<"$rows" 2>/dev/null)" || rows=""
  [ -n "$rows" ] || die "deploys changed did not answer with a list"
  count="$(jq length <<<"$rows")"
  [ "$count" != 0 ] || die "$p: nothing is waiting, or no such project (see deploys changed)"
  [ "$count" = 1 ] || die "$p is on several platforms: name it as <platform>:$p"
  row="$(jq -c '.[0]' <<<"$rows")"
  repo="$(jq -r '.repo // ""' <<<"$row")"
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "comment-next works with GitHub repositories only"
  f="$(cn_file)"
  # A damaged file would comment twice on what has its comment already: refused, left as it is.
  seen='{}'
  if [ -s "$f" ]; then
    seen="$(jq -c 'if type == "object" then . else error end' "$f" 2>/dev/null)" || seen=""
    [ -n "$seen" ] || die "$f could not be read; it was left as it is (fix or remove it)."
  fi
  todo="$(comment_next_todo "$row" "$seen")"
  body="$(jq -r '"Merged, goes live with the next deploy of \(.platform)/\(.name).\n\n---\n_Written by `deploys comment-next`._"' <<<"$row")"
  if [ "$(jq length <<<"$todo")" = 0 ]; then
    echo "Nothing to comment: $(if [ "$(jq '(.pendingList // []) | length' <<<"$row")" = 0 ]; then echo "no waiting pull request of $p is known"; else echo "every waiting pull request has its comment"; fi)."
    return 0
  fi
  if [ "$yes" != 1 ]; then
    echo "Would comment on $(jq length <<<"$todo") pull request(s) of $repo:"
    jq -r '.[] | "  #\(.n) \(.title)"' <<<"$todo"
    echo "Text: $(head -n 1 <<<"$body")"
    echo "Do it: deploys comment-next $p --yes"
    return 0
  fi
  require_write "comment-next"
  command -v gh >/dev/null 2>&1 || die "comment-next needs the GitHub CLI (gh) and its login"
  while IFS=$'\t' read -r n k; do
    if gh api -X POST "repos/$repo/issues/$n/comments" -f "body=$body" >/dev/null 2>&1 </dev/null; then
      seen="$(jq -c --arg k "$k" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '. + {($k): $t}' <<<"$seen")"
      # Written after each comment: a run that stops here does not comment twice next time.
      printf '%s\n' "$seen" | atomic_write "$f" || die "Could not write $f"
      echo "Commented on #$n."
    else
      echo "Could not comment on #$n (may this login write to $repo?)." >&2
      nfail=$((nfail + 1)); failed="$failed${failed:+, }#$n"
    fi
  done < <(jq -r '.[] | "\(.n)\t\(.key)"' <<<"$todo")
  [ "$nfail" = 0 ] || { echo "$nfail of $(jq length <<<"$todo") comment(s) failed: $failed. Run it again to retry them." >&2; return 1; }
}
