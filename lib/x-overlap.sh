# shellcheck shell=bash
# lib/x-overlap.sh — `deploys overlap`: two pieces of work that may be the same work: open pull requests, session
# branches without a pull request and Claude Code sessions on this Mac that change the same files or have nearly the
# same title.
#
#   deploys overlap [--repo <owner/name>]... [--similar 0.5] [--hours 72] [--notify] [--json]
#
# What is compared, per repo:
#   pull requests   your open ones (the GitHub query of `deploys prs`, the first 100 files of each)
#   branches        branches under the prefix of `deploys sessions` (claude/) in its watched repos that have no open pull
#                   request and a commit within --hours: their files against the default branch (GitHub's compare, the
#                   newest 30 a repo), their title is the subject of their first commit
#   local sessions  the Claude Code sessions running on this Mac (`deploys local-sessions`): the files changed in their
#                   folder (uncommitted, or committed since the default branch), their title, the repo of origin
# Two pull requests or branches also overlap when each adds its own migration with the same number to the same
# migrations folder (0010_a.sql and 0010_b.sql, migrations/, migrate/; the whole timestamp for timestamped names).
# Two of them overlap when they share a file, or when their titles are alike: the words of three letters or more,
# without common words (fix, add, update, ...), as a Jaccard index of at least --similar (0.5) and two words in common.
# A local session on the branch of a pull request is the same work and is not compared with it.
# --notify tells each new overlap once (desktop, DEPLOYS_NOTIFY_CMD and the push webhook of `deploys notify`, which
# reaches a phone); overlap-state.json in the config folder keeps what was told. Only a display and a notice: nothing is
# held back, closed, merged or stopped. Sourced by deploys; uses prs_fetch (lib/prs.sh), sessions_conf, sessions_fetch (lib/sessions.sh),
# lsess_snapshot, lsess_changed (lib/localsessions.sh), notify_send (lib/x-notify.sh), atomic_write, die, die_usage, json.
# Tests (DEPLOYS_TESTING=1 only): DEPLOYS_OVERLAP_LOCAL = a JSON file with the local sessions [{pid, title, repo, branch, files}].
# x-command: overlap | double work: open pull requests, session branches and local sessions with the same files, the same new migration number or a similar title; --notify tells new ones once | deploys overlap [--repo <owner/name>]... [--similar 0.5] [--hours 72] [--notify] [--json]

OVERLAP_USAGE="Usage: deploys overlap [--repo <owner/name>]... [--similar 0.5] [--hours 72] [--notify] [--json]"

# overlap_from <items [{kind, repo, ref, title, url, branch, base, files, added}]> <similar>: {items, pairs: [{repo, key, a, b,
# files, sharedFiles, similarity, migrations, why}]}, the pairs with the most shared files first. Pure.
overlap_from() {
  jq -c --argjson min "$2" '
    def stop: ["the","and","for","with","from","into","that","this","fix","fixes","fixed","add","adds","added","update",
      "updates","make","use","new","more","when","not","der","die","das","und","mit","für","von","bei","ein","eine","als",
      "auf","neu","claude","wip","feat","chore","docs","refactor","test","tests"];
    def words: ascii_downcase | [scan("[a-z0-9äöüß]+")] | map(select(length >= 3)) | unique | . - stop;
    # the numbered migrations among the added files: the folder with the whole number, and the name behind it
    def migs: [.added[]? | capture("^(?<dir>(?:[^/]+/)*(?:migrations?|migrate))/(?<n>[0-9]{4}[-_][0-9]{2}[-_][0-9]{2}(?:[-_][0-9]+)?|[0-9]+)[-_](?<name>[^/]*)")
      | {at: "\(.dir) \(.n)", name}] | unique;
    def ref: if .kind == "pr" then "#\(.ref)" elif .kind == "local" then "session \(.ref)" else .ref end;
    [.[] | select((.repo // "") != "") | . + {repo: (.repo | ascii_downcase), files: ((.files // []) | unique), words: ((.title // "") | words), migs: migs}] as $all
    | [range(0; $all | length) as $i | range($i + 1; $all | length) as $j | $all[$i] as $a | $all[$j] as $b
        | select($a.repo == $b.repo)
        # the same work twice: a local session on the branch of the pull request, or the same branch
        | select(($a.branch // "") == "" or ($a.branch != $b.branch))
        | ($a.files - ($a.files - $b.files)) as $shared
        | ($a.words - ($a.words - $b.words) | length) as $common
        | (($a.words + $b.words | unique | length)) as $union
        | (if $union == 0 then 0 else ($common / $union * 100 | round / 100) end) as $sim
        | ([$a.migs[] as $x | $b.migs[] | select(.at == $x.at and .name != $x.name) | .at] | unique) as $migs
        | select(($shared | length) > 0 or ($sim >= $min and $common >= 2) or ($migs | length) > 0)
        | {repo: $a.repo, key: ([$a.repo, ($a | ref), ($b | ref)] + $migs | join("|")),
           a: ($a | {kind, ref, title, url} + {label: ref}), b: ($b | {kind, ref, title, url} + {label: ref}),
           files: ($shared | length), sharedFiles: $shared[:10], similarity: $sim, migrations: $migs,
           why: [(if ($migs | length) > 0 then "migration" else empty end), (if ($shared | length) > 0 then "files" else empty end), (if $sim >= $min and $common >= 2 then "title" else empty end)]}]
    | {items: ($all | length), byKind: ($all | group_by(.kind) | map({key: .[0].kind, value: length}) | from_entries),
       pairs: (sort_by([-(.migrations | length), -.files, -.similarity, .key]))}' <<<"$1"
}

overlap_print() {
  if [ "$(jq '.pairs | length' <<<"$1")" = 0 ]; then
    jq -r '"No double work found (\(.items) open pull requests, branches and local sessions compared)."' <<<"$1"
  else
    jq -r '"Possible double work: \(.pairs | length) pair\(if (.pairs | length) == 1 then "" else "s" end) (\(.items) compared)",
      (.pairs | group_by(.repo)[] | "", "  \(.[0].repo)",
        (.[] | "    \(.a.label) and \(.b.label): "
          + ([(if (.migrations | length) > 0 then "same migration number (\(.migrations | join(", ")))" else empty end),
              (if .files > 0 then "\(.files) shared file\(if .files == 1 then "" else "s" end) (\(.sharedFiles[:3] | join(", "))\(if .files > 3 then ", ..." else "" end))" else empty end),
              (if (.why | index("title")) then "similar title (\(.similarity * 100 | round) %)" else empty end)] | join(", ")),
               "      \(.a.title // "" | .[0:70])", "      \(.b.title // "" | .[0:70])"))' <<<"$1"
  fi
  jq -r '(.errors // [])[] | "Not read: \(.)"' <<<"$1"
  jq -r 'if (.told // null) != null then "Told: \(.told | length) new" else empty end' <<<"$1"
  echo "Only a display: nothing is held back, closed or stopped."
}

# overlap_branches <owner/name> <prefix> <hours> <now> <open heads JSON array>: {items: [{kind: "branch", ...}], errors}
# for the branches without an open pull request and with a commit within <hours>, the newest 30. GitHub does not order
# branches by date, so all are read first (sessions_fetch); what is cut or cannot be read is named in errors.
overlap_branches() {
  local r="$1" data list b cmp main out='[]' errors
  data="$(sessions_fetch "$r" "$2" "$4")"
  if jq -e '.error' >/dev/null 2>&1 <<<"$data"; then
    jq -c --arg r "$r" '{items: [], errors: ["branches of \($r): \(.error | .[0:200])"]}' <<<"$data"; return 0
  fi
  list="$(jq -c --arg p "$2" --arg r "$r" --argjson from "$(($4 - $3 * 3600))" --argjson heads "$5" '
    (.defaultBranchRef.name // "main") as $main
    | [.refsPrefix as $rp | .refs.nodes[]?
        | {b: ($rp + .name), at: (.target.committedDate // "" | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0)}
        | select((.b | startswith($p)) and .b != $main and .at >= $from) | select(.b as $b | $heads | index($b) == null)]
    | {main: $main, branches: (sort_by(-.at) | .[0:30] | map(.b)),
       errors: ([if length > 30 then "\(length - 30) older branches of \($r) (30 a repo are compared)" else empty end])}' <<<"$data")"
  main="$(jq -r .main <<<"$list")"; errors="$(jq -c .errors <<<"$list")"
  [ "$(jq '.refs.nodes | length' <<<"$data")" -lt 1000 ] || errors="$(jq -c --arg r "$r" '. + ["branches of \($r) past the first 1000"]' <<<"$errors")"
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    cmp="$(gh api "repos/$r/compare/$main...$b" --jq '{files: [.files[]?.filename], added: [.files[]? | select(.status == "added") | .filename], subject: ((.commits[0].commit.message // "") | split("\n")[0]), url: .html_url}' 2>/dev/null)" \
      || { errors="$(jq -c --arg e "branch $b of $r" '. + [$e]' <<<"$errors")"; continue; }
    out="$(jq -c --argjson c "$cmp" --arg r "$r" --arg b "$b" 'if ($c.files | length) > 0
      then . + [{kind: "branch", repo: $r, ref: $b, branch: $b, title: (if $c.subject == "" then $b else $c.subject end), url: $c.url, files: $c.files, added: $c.added}]
      else . end' <<<"$out")"
  done <<<"$(jq -r '.branches[]' <<<"$list")"
  jq -cn --argjson i "$out" --argjson e "$errors" '{items: $i, errors: $e}'
}

# overlap_local: [{kind: "local", ...}] for the Claude Code sessions on this Mac whose folder is a GitHub checkout.
overlap_local() {
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_OVERLAP_LOCAL:-}" ]; then
    jq -c '[.[] | . + {kind: "local", ref: (.pid | tostring), url: ""}]' "$DEPLOYS_OVERLAP_LOCAL"; return
  fi
  declare -F lsess_snapshot >/dev/null || { echo '[]'; return 0; }
  local pid cwd title top repo branch rows=""
  while IFS=$'\t' read -r pid cwd title; do
    top="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)" || continue
    repo="$(git -C "$top" remote get-url origin 2>/dev/null | sed -E -n 's#^(https://|git@|ssh://git@)github\.com[:/]([^/]+/[^/]+)$#\2#p' | sed 's/\.git$//')"
    [ -n "$repo" ] || continue
    branch="$(git -C "$top" rev-parse --abbrev-ref HEAD 2>/dev/null)" || branch=""
    rows="$rows$(lsess_changed "$top" | jq -Rsc --arg p "$pid" --arg t "$title" --arg r "$repo" --arg b "$branch" \
      '{kind: "local", ref: $p, title: $t, repo: $r, branch: (if $b == "HEAD" then "" else $b end), url: "", files: (split("\n") | map(select(length > 0)))}')"$'\n'
  done < <(lsess_snapshot 2>/dev/null | jq -r '.sessions[]? | [.pid, .cwd, (.title // "" | gsub("[\t\n]"; " "))] | @tsv')
  printf '%s' "$rows" | jq -sc '.'
}

# overlap_tell <report>: each pair not told before, through notify_send; prints the report with "told" (the new keys).
overlap_tell() {
  local st f="$CONFIG_DIR/overlap-state.json" new sent='[]' loc='[]' t k done_local
  st="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null || echo '{}')"
  new="$(jq -c --argjson s "$st" '[.pairs[] | select(.key as $k | ($s.told // []) | index($k) | not)]' <<<"$1")"
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    k="$(jq -r .key <<<"$t")"
    done_local=0; jq -e --arg k "$k" '(.local // []) | index($k) != null' <<<"$st" >/dev/null 2>&1 && done_local=1
    # Desktop and own command said it once; a failed webhook is the only thing tried again.
    if declare -F notify_send >/dev/null; then DEPLOYS_NOTIFY_LOCAL_DONE="$done_local" notify_send "$(jq -r '"Possible double work in \(.repo): \(.a.label) and \(.b.label)" + (if (.migrations | length) > 0 then ", same migration number" elif .files > 0 then ", \(.files) shared file(s)" else ", similar title" end) + ". deploys overlap"' <<<"$t")" || { loc="$(jq -c --arg k "$k" '. + [$k]' <<<"$loc")"; continue; }
    else af_notify "$(jq -r '"Possible double work in \(.repo): \(.a.label) and \(.b.label)"' <<<"$t")" >/dev/null; fi
    sent="$(jq -c --arg k "$k" '. + [$k]' <<<"$sent")"
  done < <(jq -c '.[]' <<<"$new")
  mkdir -p "$CONFIG_DIR" 2>/dev/null || true
  # A pair that is gone drops out, so it is told again when it comes back.
  jq -n --argjson s "$st" --argjson sent "$sent" --argjson loc "$loc" --argjson r "$1" '{told: ((($s.told // []) + $sent) | unique | map(select(. as $k | [$r.pairs[].key] | index($k)))), local: ((($s.local // []) + $loc) | unique | map(select(. as $k | ([$r.pairs[].key] | index($k)) and (($sent | index($k)) | not))))}' \
    | atomic_write "$f" 2>/dev/null || true
  jq -c --argjson sent "$sent" '. + {told: $sent}' <<<"$1"
}

x_overlap_main() {
  local repos=() sim=0.5 hours=72 notify=0 raw nodes items conf prefix now r heads br errors='[]' out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo|-r) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/name"; repos+=("$2"); shift ;;
      --similar) [[ "${2:-}" =~ ^(0(\.[0-9]+)?|1(\.0+)?)$ ]] || die_usage "--similar takes a number from 0 to 1"; sim="$2"; shift ;;
      --hours) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "--hours takes 1 to 9999"; hours="$2"; shift ;;
      --notify) notify=1 ;;
      --json) json=1 ;;
      -h|--help) echo "$OVERLAP_USAGE"; return 0 ;;
      *) die_usage "Unknown option $1. $OVERLAP_USAGE" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "overlap needs the GitHub CLI (gh), signed in."
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  raw="$(prs_fetch)"
  if jq -e '.error' >/dev/null 2>&1 <<<"$raw"; then
    errors="$(jq -c --arg e "pull requests: $(jq -r '.error' <<<"$raw" | head -c 200)" '. + [$e]' <<<"$errors")"; nodes='[]'
  else nodes="$(jq -c '.search.nodes // []' <<<"$raw")"; fi
  items="$(jq -c '[.[] | select(.number != null) | {kind: "pr", repo: (.repository.nameWithOwner // ""), ref: .number, title: (.title // ""),
      url: (.url // ""), branch: (.headRefName // ""), files: [.files.nodes[]?.path | strings],
      added: [.files.nodes[]? | select(.changeType == "ADDED") | .path | strings]}]' <<<"$nodes")"
  conf="$(sessions_conf 2>/dev/null)" || conf='{"repos":[],"prefix":"claude/"}'
  prefix="$(jq -r '.prefix // "claude/"' <<<"$conf")"
  for r in $(jq -r '.repos[]?' <<<"$conf"); do
    heads="$(jq -c --arg r "$r" '[.[] | select((.repo | ascii_downcase) == ($r | ascii_downcase)) | .branch]' <<<"$items")"
    br="$(overlap_branches "$r" "$prefix" "$hours" "$now" "$heads")"
    items="$(jq -c --argjson b "$br" '. + $b.items' <<<"$items")"
    errors="$(jq -c --argjson b "$br" '. + $b.errors' <<<"$errors")"
  done
  items="$(jq -c --argjson l "$(overlap_local)" '. + $l' <<<"$items")"
  if [ "${#repos[@]}" -gt 0 ]; then
    items="$(jq -c --argjson r "$(printf '%s\n' "${repos[@]}" | jq -Rsc 'split("\n") | map(select(length > 0) | ascii_downcase)')" \
      '[.[] | select((.repo // "" | ascii_downcase) as $n | $r | index($n))]' <<<"$items")"
  fi
  out="$(overlap_from "$items" "$sim" | jq -c --argjson e "$errors" '. + {errors: $e}')" || die "Could not compare the work."
  [ "$notify" = 0 ] || out="$(overlap_tell "$out")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  overlap_print "$out"
}
