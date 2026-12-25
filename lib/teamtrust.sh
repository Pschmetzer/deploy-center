# shellcheck shell=bash
# lib/teamtrust.sh — a shared deploy-center.json cannot quietly loosen itself. Whoever may push to the repo may edit
# the file, so without this one commit turns off the two-person rule for everyone. This Mac keeps the strictest
# `approvals` (also by day and from groups), `observers`, `ignored` and `window` it has seen: a file that asks for less
# keeps counting as before until someone here runs `deploys team accept <owner/repo> --yes`. A file that asks for more
# counts at once. The first read of a repo is taken as it is. Sourced by lib/team.sh; see docs/TEAM.md.

# jq: input [sources], $kept {repo: {path, config}}. Gives {sources, keep:{repo: …}}: each config tightened to what was
# seen before, .held naming what the file asked to loosen.
TEAM_TRUST_JQ='
def num: if type == "number" then . else null end;
def eff($c; $n; $k): ($c.projects // {} | .[$n] // {} | .[$k]) as $p | if $p == null then $c[$k] else $p end;
def names($a; $b): (($a.projects // {}) + ($b.projects // {})) | keys;
def aslist: if type == "array" then . elif . == null then [] else [.] end;
def mins: (. // "") | if . == "" then null else split(":") | (.[0] | tonumber) * 60 + (.[1] | tonumber) end;
def alldays: ["mon","tue","wed","thu","fri","sat","sun"];
# Whether window $h opens no more than window $w (both one object). Anything not plainly so counts as looser.
def inside($w; $h): $h == $w or ((($w | type) == "object") and (($h | type) == "object")
  and $h.tz == $w.tz and $h.dates == $w.dates and ((($h.days // alldays) - ($w.days // alldays)) == [])
  and (try ((($w.from | mins) // 0) as $wf | (($w.to | mins) // 1440) as $wt | (($h.from | mins) // 0) as $hf | (($h.to | mins) // 1440) as $ht
    | $wf < $wt and $hf < $ht and $hf >= $wf and $ht <= $wt) catch false));
def narrower($w; $h): $h == $w or (($h | aslist) as $hs | ($hs | length) > 0 and all($hs[]; . as $x | any($w | aslist | .[]; inside(.; $x))));
def login: if type == "string" then ascii_downcase else (.login // "" | ascii_downcase) end;
def until: if type == "object" then (.until // null) else null end;
def setk($n; $k; $v; $old): if .config.projects[$n] == null and ($old.projects[$n] // null) != null
  then .config.projects[$n] = ($old.projects[$n] + {($k):$v}) else .config.projects[$n][$k] = $v end;
def tighten($old; $new):
  {config:$new, held:[]}
  # The top values first, then what each project gets (its own entry, else the top one).
  | reduce ("approvals","approvalsFromGroups") as $k (.;
      (($old[$k] | num) // 0) as $w
      | if (.config[$k] == null or (.config[$k] | num) != null) and $w > ((.config[$k] | num) // 0)
        then .held += ["\($k) \($w) -> \((.config[$k]) // 0)"] | .config[$k] = $w else . end)
  | reduce names($old; $new)[] as $n (.;
      reduce ("approvals","approvalsFromGroups") as $k (.;
        ((eff($old; $n; $k) | num) // 0) as $w | eff(.config; $n; $k) as $h
        | if ($h == null or ($h | num) != null) and $w > (($h | num) // 0)
          then .held += ["\($n): \($k) \($w) -> \($h // 0)"] | setk($n; $k; $w; $old) else . end))
  | reduce (null, names($old; $new)[]) as $n (.;
      (if $n == null then ($old.approvalsByDay // {}) else (eff($old; $n; "approvalsByDay") // {}) end) as $w
      | (if $n == null then (.config.approvalsByDay // {}) else (eff(.config; $n; "approvalsByDay") // {}) end) as $h
      | [alldays[] as $d | select((($w[$d] | num) // 0) > (($h[$d] | num) // 0)) | {key:$d, value:$w[$d]}] as $up
      | if ($up | length) == 0 then .
        else .held += ["\(if $n then "\($n): " else "" end)approvalsByDay \([$up[].key] | join(", "))"]
          | ($h + ($up | from_entries)) as $v
          | if $n == null then .config.approvalsByDay = $v else setk($n; "approvalsByDay"; $v; $old) end end)
  | if any(.held[]; test("approvalsFromGroups")) and $old.approverGroups != null and .config.approverGroups == null
    then .config.approverGroups = $old.approverGroups else . end
  | (($old.ignored // []) - (.config.ignored // [])) as $gone
  | if ($gone | length) > 0 then .held += ["ignored: \($gone | join(", ")) no longer left out"] | .config.ignored = ((.config.ignored // []) + $gone) else . end
  | reduce ($old.projects // {} | keys[]) as $n (.;
      if $old.projects[$n].ignored == true and .config.projects[$n].ignored != true
      then .held += ["\($n): ignored no longer set"] | setk($n; "ignored"; true; $old) else . end)
  | (now | strftime("%Y-%m-%d")) as $today
  | reduce ($old.observers // [])[] as $o (.;
      ($o | until) as $u
      | if ($u != null and ($u | tostring) < $today) then .
        elif any((.config.observers // [])[]; login == ($o | login) and (until == null or ($u != null and (until | tostring) >= ($u | tostring)))) then .
        else .held += ["observers: \($o | login) removed or shortened"] | .config.observers = ((.config.observers // []) + [$o]) end)
  | reduce (null, names($old; $new)[]) as $n (.;
      (if $n == null then $old.window else eff($old; $n; "window") end) as $w
      | (if $n == null then .config.window else eff(.config; $n; "window") end) as $h
      | if $w == null or narrower($w; $h) then .
        else .held += ["\(if $n then "\($n): " else "" end)window changed"]
          | if $n == null then .config.window = $w else setk($n; "window"; $w; $old) end end);
map(if .repo == null or ($kept[.repo] // null) == null then .
    elif .config or .none or .error then
      tighten($kept[.repo].config; (.config // {})) as $t
      | if ($t.held | length) == 0 then . else . + {config:$t.config, held:$t.held, path:(.path // $kept[.repo].path)} end
    else . end) as $out
| {sources:$out, keep:([$out[] | select(.config and .repo) | {key:.repo, value:{path, config}}] | from_entries)}'

team_trust_file() { echo "$CONFIG_DIR/team-trust/$(cache_name "$1").json"; }

# stdin: the sources of team_sources; stdout: the same, never looser than before. What is seen now is kept.
team_trust() {
  local src repos r f kept res
  src="$(cat)"
  # An entry without a file and without anything kept stays as it is.
  repos="$(jq -r '.[] | select(.repo and (.note | not)) | .repo' <<< "$src")"
  kept="$(while IFS= read -r r; do
      [ -n "$r" ] || continue; f="$(team_trust_file "$r")"
      [ ! -s "$f" ] || jq -c --arg r "$r" 'select(.config | type == "object") | {($r):.}' "$f" 2>/dev/null || true
    done <<< "$repos" | jq -s -c 'add // {}')"
  res="$(jq -c --argjson kept "$kept" "$TEAM_TRUST_JQ" <<< "$src")" || die "Could not compare the shared files with what was seen before ($CONFIG_DIR/team-trust); their rules are unknown."
  while IFS=$'\t' read -r r f; do
    [ -n "$r" ] && [ "$(jq -cS --arg r "$r" '.keep[$r]' <<< "$res")" != "$(jq -cS --arg r "$r" '.[$r] // null' <<< "$kept")" ] || continue
    team_trust_write "$r" "$(jq -c --arg r "$r" '.keep[$r]' <<< "$res")"
  done < <(jq -r '.keep | keys[] | "\(.)\t"' <<< "$res")
  jq -c '.sources' <<< "$res"
}

team_trust_write() {  # team_trust_write <owner/repo> <{path, config}>
  local f; f="$(team_trust_file "$1")"
  (umask 077; mkdir -p "${f%/*}" && printf '%s\n' "$2" > "$f.$$" && mv -f "$f.$$" "$f") 2>/dev/null \
    || echo "Warning: could not write $f: a looser $1 file would not be noticed" >&2
}

# team_held_note <sources json> [<repo>]: a line per repo whose file asks for less than before, on stdout.
team_held_note() {
  jq -r --arg r "${2:-}" '.[] | select(.held and ($r == "" or .repo == $r))
    | "\(.repo): the shared file got looser; the old rules still count here (\(.held | join("; "))). To take it over: deploys team accept \(.repo) --yes"' <<< "$1"
}

# deploys team accept <owner/repo> [--yes]: this Mac takes the file as it is now, looser or not.
team_accept() {
  local r="$1" yes="${2:-}" raw held
  # An observer cannot accept their own way out of the list.
  if declare -F team_observer_from >/dev/null && [[ "$(team_observer_from)" == "observers in $r:"* ]]; then
    die "Observer mode (observers in $r): \"deploys team accept $r\" is refused."
  fi
  raw="$(TEAM_NO_TRUST=1 DEPLOYS_TEAM_REFRESH=1 team_sources "$r" | jq -c --arg r "$r" '[.[] | select(.repo == $r)][0] // {}')"
  jq -e '(.config or .none) and (.error | not)' <<< "$raw" >/dev/null || die "$r: the shared file could not be read, so there is nothing to accept"
  held="$(jq -s -c '.' <<< "$raw" | team_trust | jq -r '.[0].held // [] | .[]')"
  [ -n "$held" ] || { echo "$r: nothing to accept, the file is not looser than what counts here"; return 0; }
  printf '%s: the file asks for less than what counts here:\n' "$r"
  printf '%s\n' "$held" | sed 's/^/  /'
  if [ "$yes" != --yes ]; then echo "Nothing changed. To accept: deploys team accept $r --yes"; return 0; fi
  team_trust_write "$r" "$(jq -c '{path, config:(.config // {})}' <<< "$raw")"
  team_eff_forget
  ! declare -F rule_trace >/dev/null || rule_trace "team accept" "$r: $(printf '%s' "$held" | tr '\n' ';')" "$r as on GitHub"
  echo "$r: accepted"
}
