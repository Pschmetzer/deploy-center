# shellcheck shell=bash
# lib/x-compare.sh — `deploys compare <A> <B> [--json]`: two projects side by side (staging against production, two
# regions, a project and its copy): platform, repo and branch, auto-deploy, the commit that is live, its state and age,
# and the branch head. Differing rows are marked with `*`. Read only: nothing is started.
# Sourced by deploys; uses die, die_usage, resolve, table, PLAT, PID, PNAME, SELF, json.
# x-command: compare | two projects side by side: platform, branch, live commit, state, age (read only) | deploys compare <A> <B> [--json]

# compare_rows <jsonA> <jsonB> [<now>]: [{field, a, b, differs}] from two project rows ("-" where a value is not known).
compare_rows() {
  jq -nc --argjson a "$1" --argjson b "$2" --argjson now "${3:-$(date +%s)}" '
    def s: if . == null or . == "" then "-" else tostring end;
    def sha: if . == null or . == "" then "-" else .[0:7] end;
    def onoff: if . == null then "-" elif . then "on" else "off" end;
    def age: if . == null then "-" else ((($now - .) / 3600) | floor) as $h
      | (if $h < 1 then "under 1 h" elif $h < 48 then "\($h) h" else "\($h / 24 | floor) days" end) end;
    [ ["platform", ($a.platform|s), ($b.platform|s)],
      ["repo", ($a.repo|s), ($b.repo|s)],
      ["branch", ($a.ref|s), ($b.ref|s)],
      ["auto-deploy", ($a.auto|onoff), ($b.auto|onoff)],
      ["live commit", ($a.lastSha|sha), ($b.lastSha|sha)],
      ["state", ($a.lastState|s), ($b.lastState|s)],
      ["last deploy", ($a.lastAt|age), ($b.lastAt|age)],
      ["branch head", ($a.headSha|sha), ($b.headSha|sha)] ]
    | map({field:.[0], a:.[1], b:.[2], differs:(.[1] != .[2])})'
}

# compare_one <name>: the project's row from its provider (no call for any other project).
compare_one() {
  local p j
  resolve "$1"; p="$PNAME"
  j="$(DEPLOYS_ONLY="$p" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json | jq -c --arg p "$p" --arg id "$PID" --arg pl "$PLAT" '[.[] | select(.id == $id or .name == $p)][0] // empty | . + {platform:$pl}')"
  [ -n "$j" ] || die "$p not found"
  printf '%s' "$j"
}

x_compare_main() {
  local a="" b="" n=0 ja jb rows
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -*) die_usage "Unknown option $1. Usage: deploys compare <A> <B> [--json]" ;;
      *) n=$((n + 1)); if [ "$n" = 1 ]; then a="$1"; elif [ "$n" = 2 ]; then b="$1"; fi ;;
    esac
    shift
  done
  [ "$n" = 2 ] || die_usage "Usage: deploys compare <A> <B> [--json]"
  [ "$a" != "$b" ] || die "Compare two different projects (A and B are both \"$a\")"
  local bf be brc=0 bp
  bf="$(mktemp)" && be="$(mktemp)" || die "Could not make a temporary file"
  compare_one "$b" > "$bf" 2> "$be" & bp=$!
  ja="$(compare_one "$a")" || { brc=$?; wait "$bp" 2>/dev/null || true; rm -f "$bf" "$be"; exit "$brc"; }
  wait "$bp" || brc=$?
  jb="$(cat "$bf")"; cat "$be" >&2; rm -f "$bf" "$be"
  [ "$brc" = 0 ] || exit "$brc"
  rows="$(compare_rows "$ja" "$jb")" || die "Could not compare"
  if [ "${json:-0}" = 1 ]; then
    jq -nc --arg a "$a" --arg b "$b" --argjson r "$rows" '{a:$a, b:$b, rows:$r, same:(($r | map(select(.differs)) | length) == 0)}'
    return 0
  fi
  printf '%s\n' "$rows" | jq -r --arg a "$a" --arg b "$b" '(["", $a, $b] | @tsv), (.[] | [(.field + (if .differs then " *" else "" end)), .a, .b] | @tsv)' | table
  if [ "$(printf '%s' "$rows" | jq '[.[] | select(.differs)] | length')" = 0 ]; then echo "No difference."; else echo "* differs"; fi
}
