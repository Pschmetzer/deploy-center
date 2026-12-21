# shellcheck shell=bash
# lib/autofixroot.sh — the same kind of failure again and again: once a day the autofix run groups the
# hand-overs of the last 7 days by project and class; three or more of one class start one session that
# looks for the cause (at most one per project and class in 7 days). Uses from deploys and lib/autofix*.sh:
# af_stopped, af_local_fire, af_fire, af_save, af_notify, atomic_write; from autofix_run: all, st, now, dry.

af_root_stamp() { echo "$CONFIG_DIR/autofix-root-checked"; }

# "platform<TAB>project<TAB>class<TAB>count" of what is due (state on stdin).
af_root_due() {  # <now>
  jq -r --argjson t "$1" '.fires as $f
    | [$f[] | select((.kind // "") == "" and .status == "fired" and .at > ($t - 604800) and ((.class // "unknown") != "unknown") and .class != "")]
    | group_by([.platform, .project, .class]) | .[] | select(length >= 3) | .[0] as $x
    | select([$f[] | select(.kind == "rootcause" and .project == $x.project and .class == $x.class and .at > ($t - 604800))] | length == 0)
    | [$x.platform, $x.project, $x.class, length] | @tsv'
}

# What the session is told (state on stdin): the failures of this class and what was tried.
af_root_payload() {  # <platform> <project> <class> <now> <repo> <branch>
  printf 'kind: root cause\nproject: %s\nplatform: %s\nrepo: %s\nbranch: %s\nerror type: %s\n' "$2" "$1" "$5" "$6" "$3"
  printf 'Fix the cause, not the symptom. The last fixes were:\n'
  jq -r --arg pl "$1" --arg p "$2" --arg c "$3" --argjson t "$4" '[.fires[] | select((.kind // "") == "" and .platform == $pl and .project == $p and .class == $c and .at > ($t - 604800))]
    | sort_by(.at) | .[-10:][] | "- \(.at | strftime("%Y-%m-%d")), commit \((.sha // "?")[0:7]): \((.classReason // .error // "no reason noted") | gsub("[\r\n]+"; " ") | .[0:160])\(if .prNumber then " (fix PR #\(.prNumber))" else " (no fix PR)" end)"'
}

af_root_check() {
  local plat p class n row repo br did day text resp code fire eng trig fst
  eng="$(af_engine)"; trig="$(af_routine)"
  [ -z "${dry:-}" ] || { echo "$st" | af_root_due "${now:?}" | awk -F'\t' '{printf "autofix (dry run): would look for the cause of %s x %s in %s.\n", $4, $3, $2}'; return 0; }
  [ $(( now - $(cat "$(af_root_stamp)" 2>/dev/null || echo 0) )) -ge 86400 ] || return 0
  echo "$now" > "$(af_root_stamp)"
  while IFS=$'\t' read -r plat p class n; do
    [ -n "$p" ] || continue
    af_stopped "$plat" "$p" && continue
    [ "$eng" != local ] || [ -z "$(prs_brake 2>/dev/null || true)" ] || { rm -f "$(af_root_stamp)"; break; }   # busy Mac: next run
    row="$(jq -c --arg pl "$plat" --arg p "$p" '[.[] | select(.platform == $pl and .name == $p and .repo != null)][0] // empty' <<<"${all:?}")"
    [ -n "$row" ] || continue
    repo="$(jq -r .repo <<<"$row")"; br="$(jq -r '.ref // "main"' <<<"$row")"
    [ "$(githost_of "$repo")" = github ] || continue
    [ "$eng" = local ] || [ -n "$trig" ] || continue
    day="$(date +%Y%m%d)"; did="root-$(printf '%s' "$plat-$p-$class" | tr -c 'A-Za-z0-9-' '-')-$day"
    text="$(mktemp)"; echo "$st" | af_root_payload "$plat" "$p" "$class" "$now" "$repo" "$br" > "$text"
    fire="$(jq -nc --arg d "$did" --arg p "$p" --arg c "$class" --arg r "$repo" --arg b "$br" --arg s "$(jq -r '.latestSha // ""' <<<"$row")" \
      --arg fb "claude/rootcause-$(printf '%s' "$p" | tr -c 'A-Za-z0-9._-' '-')-$class-$day" --arg e "$eng" --argjson t "$now" \
      '{deployId:$d, project:$p, platform:"rootcause", kind:"rootcause", class:$c, repo:$r, branch:$b, sha:$s, fixBranch:$fb, engine:$e, at:$t, status:"pending"}')"
    st="$(jq -c --argjson f "$fire" '.fires += [$f]' <<<"$st")"; af_save <<<"$st"   # before the call: never twice
    if [ "$eng" = local ]; then st="$(af_local_fire "$st" "$did" "$text" "$p" "$now")"
    else
      resp="$(af_fire "$trig" "$text")"; code="${resp%%$'\t'*}"
      fst=failed; case "$code" in 2*) fst=fired ;; esac   # not inside $( ): bash 3.2 cannot parse a case there
      st="$(jq -c --arg d "$did" --arg s "$fst" \
        --arg u "$(jq -r '.claude_code_session_url // empty' <<<"${resp#*$'\t'}" 2>/dev/null)" '(.fires[] | select(.deployId == $d)) |= . + {status:$s, session:$u}' <<<"$st")"
    fi
    rm -f "$text"
    af_notify "Autofix: $p failed $n times with the same kind of error ($class) this week; a session looks for the cause."
  done < <(af_root_due "$now" <<<"$st")
}

# The end of both autofix prompts.
af_root_prompt() {
  cat <<'PROMPT'

A payload that starts with "kind: root cause" is not one failed build: the same kind of failure came back
several times. Fix the cause, not the symptom. Read the listed commits and fixes (git log, git show), find
what keeps breaking, and make one change that stops it (a check, a pinned version, a corrected setting in
code). If nothing in the repository can stop it, change nothing and say what the person has to do.
PROMPT
}
