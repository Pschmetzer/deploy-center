# shellcheck shell=bash
# `deploys team invite` and `deploys team doctor`, sourced by lib/team.sh (moved out of it for its size; docs/TEAM.md).

# team_doctor: every remembered repo, asked anew: who you are, whether the file can be read and what is wrong in it.
# team_invite [owner/repo]: what to send a teammate, as text to paste (IDEEN-12 E #54). Without a repo, the shared repos
# this Mac reads. It installs nothing, reads no key, and names no person: the teammate runs the lines themselves.
team_invite() {
  local repos r
  if [ -n "${1:-}" ]; then repos="$(team_repo_arg "$1")" || exit 1; else repos="$(team_repo_list)"; fi
  [ -n "$repos" ] || die "No shared repo yet. Usage: deploys team invite <owner/repo> (or deploys team add <owner/repo> first)"
  echo "Deploy Center reads our shared deploy settings from GitHub. To join (nothing deploys until you click or type --yes):"
  echo
  echo "  curl -fsSL https://deploycenter.app/install.sh | sh     # the CLI (the Mac app: https://deploycenter.app)"
  while IFS= read -r r; do [ -z "$r" ] || echo "  deploys team add $r"; done <<<"$repos"
  echo "  deploys team doctor                                     # checks your GitHub login and the shared file"
}

# With --json one object: {login, repos:[{repo, path, problems, defaultBranch, protected, codeowners …}]}. Each repo with a file is
# also asked for its default branch (the file is read from there), its protection and CODEOWNERS (lib/x-policy.sh).
team_doctor() {
  local me src r out bad=0 extra
  me="$(team_me)"
  if [ "${json:-0}" = 1 ]; then team_doctor_json "$me"; return; fi
  if [ -n "$me" ]; then echo "GitHub: signed in as $me"; else echo "GitHub: gh cannot tell who you are (gh auth login)"; bad=1; fi
  src="$(DEPLOYS_TEAM_REFRESH=1 team_sources)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    if [ "$(jq -r 'has("config")' <<< "$r")" = true ]; then
      out="$(jq -c .config <<< "$r" | jq -r "$TEAM_VALIDATE" 2>/dev/null)" || out="the file could not be checked"
      if [ -z "$out" ]; then jq -r '"\(.repo): \(.path) ok"' <<< "$r"
      else bad=1; printf '%s\n' "$out" | sed "s|^|$(jq -r '"\(.repo): \(.path): "' <<< "$r")|"; fi
      if declare -F policy_doctor_repo >/dev/null; then
        extra="$(policy_doctor_repo "$(jq -r .repo <<< "$r")" "$(jq -r .path <<< "$r")" "$(jq -c .config <<< "$r")")"
        jq -r '"\(.repo): read from the default branch \(.defaultBranch)\(if .protected then " (protected)" else "" end)\(if .codeowners then ", CODEOWNERS: " + (.codeowners | join(" ")) else "" end), \(.observers) observer(s)", (.repo as $r | .problems[] | "\($r): note: \(.)")' <<< "$extra"
      fi
    # A name that is not read (a GitLab path) is no problem of the setup.
    elif [ "$(jq -r '(.error // "") | . != "" and (startswith("not a GitHub owner/name") | not)' <<< "$r")" = true ]; then bad=1; jq -r '"\(.repo): \(.error)"' <<< "$r"
    else jq -r '"\(.repo): \(.note // .error // "no deploy-center.json")"' <<< "$r"; fi
  done < <(jq -c '.[]' <<< "$src")
  return "$bad"
}
team_doctor_json() {
  local src r rows='[]' o
  src="$(DEPLOYS_TEAM_REFRESH=1 team_sources)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    if [ "$(jq -r 'has("config")' <<< "$r")" = true ]; then
      o="$(jq -c .config <<< "$r" | jq -r "$TEAM_VALIDATE" 2>/dev/null | jq -R -s -c 'split("\n") | map(select(. != ""))')" || o='["the file could not be checked"]'
      if declare -F policy_doctor_repo >/dev/null; then
        o="$(policy_doctor_repo "$(jq -r .repo <<< "$r")" "$(jq -r .path <<< "$r")" "$(jq -c .config <<< "$r")" | jq -c --argjson e "$o" '. + {errors:$e, ok:($e == [])}')"
      else o="$(jq -c --argjson e "$o" '{repo, path, errors:$e, ok:($e == [])}' <<< "$r")"; fi
    else o="$(jq -c '{repo, path:null, errors:(if .error and ((.error | startswith("not a GitHub owner/name")) | not) then [.error] else [] end), note:(.note // .error // "no deploy-center.json"), ok:true} | .ok = (.errors == [])' <<< "$r")"; fi
    rows="$(jq -c --argjson o "$o" '. + [$o]' <<< "$rows")"
  done < <(jq -c '.[]' <<< "$src")
  jq -nc --arg me "$1" --argjson r "$rows" '{login:(if $me == "" then null else $me end), repos:$r, ok:($me != "" and all($r[]; .ok))}'
  [ "$(jq -r --arg me "$1" --argjson r "$rows" -n '$me != "" and all($r[]; .ok)')" = true ]
}
