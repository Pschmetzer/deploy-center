# shellcheck shell=bash
# lib/autofixbisect.sh — finding the commit that broke a Vercel build, without building on this Mac: from the
# second hand-over of a red streak each autofix run starts one preview build between the last green and the
# first red commit (about log2(commits) + 1 builds), then Claude gets the culprit. A build that runs too
# long is cancelled and counts as broken. Uses from deploys and lib/autofix*.sh: af_history, af_hang_limit,
# af_cancel, af_preview_build, af_preview_status, af_logs, af_mask, atomic_write; from autofix_run: now, dry.

af_bisect_file() { echo "$CONFIG_DIR/autofix-bisect.json"; }
af_bisect_state() { [ -s "$(af_bisect_file)" ] && jq -c 'if type == "object" then . else {} end' "$(af_bisect_file)" 2>/dev/null || echo '{}'; }
af_bisect_save() {  # <key> <entry json or null>
  [ -n "${dry:-}" ] || jq -c --arg k "$1" --argjson e "$2" 'if $e == null then del(.[$k]) else .[$k] = $e end' <<<"$(af_bisect_state)" | atomic_write "$(af_bisect_file)"
}

# The commits after good up to bad, oldest first, first parents only (what main went through).
af_commits() {  # <owner/repo> <good> <bad>
  # All pages: one holds at most 250 commits, and a long red streak has more.
  gh api --paginate "repos/$1/compare/$2...$3?per_page=100" 2>/dev/null | jq -cs '
    [.[].commits[]] as $c | ($c | map({(.sha): (.parents[0].sha // "")}) | add // {}) as $p
    | [($c | last | .sha // empty) | recurse($p[.] // empty | select($p[.] != null))] | reverse'
}

# One step. Returns 0 when Claude should be fired now (what was found is appended to the payload), 1 to wait.
af_bisect_step() {  # <platform> <project> <attempt> <red sha> <payload file> <candidate row json>
  [ "$1" = vercel ] && [ "$3" -gt 1 ] || return 0
  local p="$2" bad="$4" file="$5" k="vercel/$2" e good commits n lo hi i ph limit out id repo
  e="$(af_bisect_state | jq -c --arg k "$k" '.[$k] // null')"
  if [ "$(jq -r '.bad // ""' <<<"$e")" != "$bad" ]; then
    good="$(sed -n 's/^last green commit: \([0-9a-f]\{7,40\}\)$/\1/p' "$file" | tail -n 1)"
    repo="$(jq -r '.repo // ""' <<<"$6")"
    [ -n "$good" ] && [ -n "$repo" ] && commits="$(af_commits "$repo" "$good" "$bad")" \
      && [ "$(jq 'length' <<<"$commits" 2>/dev/null || echo 0)" -gt 0 ] || return 0   # nothing to bisect: hand over as it is
    e="$(jq -nc --arg b "$bad" --arg g "$good" --argjson c "$commits" '{bad:$b, good:$g, commits:$c, lo:-1, hi:($c | length - 1), redChecked:false}')"
  fi
  if [ -n "${dry:-}" ]; then echo "autofix (dry run): would bisect $p with preview builds."; return 1; fi
  if [ "$(jq -r '.done // false' <<<"$e")" != true ] && [ -n "$(jq -r '.id // ""' <<<"$e")" ]; then
    id="$(jq -r .id <<<"$e")"; i="$(jq -r .test <<<"$e")"
    ph="$(af_preview_status "$id" 2>/dev/null </dev/null)" || ph=""
    if [ "$ph" != ready ] && [ "$ph" != failed ] && [ "$ph" != canceled ]; then
      limit="$(af_history vercel "$p" 2>/dev/null </dev/null | af_hang_limit 2>/dev/null)"
      [ $(( ${now:?} - $(jq -r .at <<<"$e") )) -gt "${limit:-2700}" ] || return 1
      af_cancel vercel "$p" "$id" >/dev/null 2>&1 </dev/null || true
      ph=failed; e="$(jq -c '.hung = true' <<<"$e")"
    fi
    case "$ph" in
      ready)
        if [ "$(jq -r .redChecked <<<"$e")" = false ]; then e="$(jq -c '.done = true | .productionOnly = true' <<<"$e")"
        else e="$(jq -c --argjson i "$i" '.lo = $i' <<<"$e")"; fi ;;
      failed) e="$(jq -c --argjson i "$i" --arg id "$id" '.hi = $i | .redChecked = true | .badId = $id' <<<"$e")" ;;
      canceled) e="$(jq -c --argjson i "$i" 'del(.commits[$i]) | .hi -= 1' <<<"$e")" ;;   # skipped by the project: not a commit to judge
    esac
    e="$(jq -c 'del(.id)' <<<"$e")"
  fi
  lo="$(jq -r .lo <<<"$e")"; hi="$(jq -r .hi <<<"$e")"; n="$(jq '.commits | length' <<<"$e")"
  if [ "$(jq -r .redChecked <<<"$e")" = true ] && [ $(( hi - lo )) -le 1 ]; then e="$(jq -c '.done = true' <<<"$e")"; fi
  if [ "$(jq -r '.done // false' <<<"$e")" = true ]; then
    af_bisect_save "$k" "$e"; af_bisect_report "$p" "$e" >> "$file"; return 0
  fi
  # The red end first: if its preview builds, only production fails and halving would find nothing.
  if [ "$(jq -r .redChecked <<<"$e")" = false ]; then i=$(( n - 1 )); else i=$(( (lo + hi) / 2 )); fi
  # One preview build per project at a time, the main check included.
  ! declare -F af_main_state >/dev/null || [ "$(af_main_state | jq -r --arg p "$p" '.[$p].state // ""')" != building ] || return 1
  out="$(af_preview_build "$p" "$(jq -r --argjson i "$i" '.commits[$i]' <<<"$e")" 2>/dev/null </dev/null)" || out=""
  id="$(jq -r '.id // empty' <<<"$out" 2>/dev/null)"
  [ -n "$id" ] || { echo "autofix: the bisect build of $p could not be started; handing over without it." >&2; af_bisect_save "$k" null; return 0; }
  af_bisect_save "$k" "$(jq -c --arg id "$id" --argjson i "$i" --argjson t "$now" '.id = $id | .test = $i | .at = $t' <<<"$e")"
  echo "autofix: bisecting $p, preview build of $(jq -r --argjson i "$i" '.commits[$i][0:7]' <<<"$e")."
  return 1
}

af_bisect_report() {  # <project> <finished entry json>
  if [ "$(jq -r '.productionOnly // false' <<<"$2")" = true ]; then
    printf 'bisect: a preview build of the red commit %s finishes; only the production build fails (environment, settings, size).\n' "$(jq -r '.bad[0:7]' <<<"$2")"
    return 0
  fi
  jq -r '"culprit commit: \(.commits[.hi])\nlast good commit before it: \(if .lo < 0 then .good else .commits[.lo] end)\n(found by preview builds; the preview of the culprit fails\(if .hung then ", one ran past the time limit" else "" end))"' <<<"$2"
  local bid; bid="$(jq -r '.badId // empty' <<<"$2")"
  [ -z "$bid" ] || printf '\nThe failing preview (last lines, secrets masked where recognised):\n%s\n' "$(af_logs "$1" "$bid" 2>/dev/null </dev/null | af_mask | tail -c 15000)"
}

# Cloud or local for this hand-over: Render has no preview builds, so its bisect goes to the routine if set up.
af_bisect_engine() {  # <engine> <platform> <attempt>
  if [ "$1" = local ] && [ "$2" = render ] && [ "$3" -gt 1 ] && [ -n "$(af_routine)" ] && [ -n "$(af_token)" ]; then echo cloud; else echo "$1"; fi
}
