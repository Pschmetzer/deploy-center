# shellcheck shell=bash
# lib/shafail.sh — one memory of the commits whose build failed, per project, so the same broken commit is not built
# again by itself. `deploy`, `deploy-changed`, autofix's redeploy of a merged fix and autoship ask it; --force "why"
# builds such a commit anyway. A new commit is never held back: only the exact commit that failed.
#
# $CONFIG_DIR/failed-shas.json: {"<platform>/<name>": {"<full or short sha>": <unix time it was seen failed>}}.
# Learned from the rows the platforms give (the newest build failed at latestSha, AUTOFIX_FAILED). A commit that went
# live after all (a --force that worked) is forgotten; so is one seen failed more than 30 days ago.
# Sourced by deploys; uses CONFIG_DIR, AUTOFIX_FAILED, af_rule, atomic_write, meta_str and SELF from there.

shafail_file() { echo "${SHAFAIL_FILE:-$CONFIG_DIR/failed-shas.json}"; }

# rolled-back.json, the same shape: the commits a rollback took off production. deploy-changed (so the schedules too),
# plan, autoship and the app's "Deploy all" leave exactly those out; `deploys deploy <p>` on its own still starts one.
# Written and read with shafail_note/shafail_load/shafail_hit and SHAFAIL_FILE; nothing expires: a new commit is not held.
rolledback_file() { echo "$CONFIG_DIR/rolled-back.json"; }
# rolledback_remember <platform> <name or id> <label>: note the commit that is live, before a rollback takes it off.
# Never stops the rollback: a project that cannot be read in 30 s is only said.
rolledback_remember() {
  local was
  was="$(DEPLOYS_ONLY="$2" DEPLOYS_ONLY_ID="$2" DEPLOYS_NO_GITHUB=1 with_timeout 30 "$SELF" "$1" json </dev/null 2>/dev/null \
    | jq -r --arg n "$2" '[.[] | select(.name == $n or .id == $n)][0] | select(.lastSha != null) | "\(.name)\t\(.lastSha)"' 2>/dev/null)" \
    || { echo "Warning: the live commit of $3 could not be read, so deploy-changed may build it again." >&2; return 0; }
  [ -z "$was" ] || SHAFAIL_FILE="$(rolledback_file)" shafail_note "$1" "${was%%$'\t'*}" "${was#*$'\t'}"
}

shafail_load() {  # the memory; {} when there is none or it cannot be read (it only ever holds starts back)
  jq -c 'if type == "object" then . else {} end' "$(shafail_file)" 2>/dev/null || echo '{}'
}

# shafail_learn <rows JSON>: each row whose newest build failed at a known commit is remembered; a remembered commit
# that is live now (lastSha) or whose newest build did not fail is forgotten.
shafail_learn() {
  ! declare -F af_rule >/dev/null || af_rule
  local cur new
  printf '%s' "${1:-[]}" | jq -e 'type == "array"' >/dev/null 2>&1 || return 0
  cur="$(shafail_load)"
  new="$(printf '%s' "$1" | jq -c --argjson m "$cur" --argjson now "$(date +%s)" '
    def ok($s): ($s | type) == "string" and ($s | test("^[0-9a-fA-F]{7,40}$"));
    def same($a; $b): ($a | ascii_downcase) as $x | ($b | ascii_downcase) as $y | ($x | startswith($y)) or ($y | startswith($x));
    reduce (.[] | select(type == "object" and .platform and .name)) as $r ($m;
      "\($r.platform)/\($r.name)" as $k
      | (($r | '"$AUTOFIX_FAILED"') or $r.buildFailed == true) as $bad
      | if $bad and ok($r.latestSha) then .[$k] = ((.[$k] // {}) + {($r.latestSha): (if $r.buildFailed == true then $now else (.[$k] // {})[$r.latestSha] // $now end)})
        else . end
      # Live now, or built again without failing: not a broken commit (any more).
      | if .[$k] then .[$k] |= with_entries(select(. as $e
            | ((ok($r.lastSha) and $r.buildFailed != true and same($e.key; $r.lastSha))
               or (($bad | not) and ok($r.latestSha) and same($e.key; $r.latestSha))) | not)) else . end)
    | map_values(with_entries(select((.value | type) == "number" and .value > ($now - 2592000))))
    | with_entries(select(.value != {}))' 2>/dev/null)" || return 0
  [ "$new" = "$cur" ] || printf '%s\n' "$new" | atomic_write "$(shafail_file)" 2>/dev/null || true
}

# shafail_hit <platform> <name> <sha>: true (and the remembered commit on stdout) when that commit failed to build before.
shafail_hit() {
  [[ "${3:-}" =~ ^[0-9a-fA-F]{7,40}$ ]] || return 1
  shafail_load | jq -er --arg k "$1/$2" --arg s "$3" '($s | ascii_downcase) as $h
    | (.[$k] // {}) | keys | map(select(ascii_downcase as $x | ($x | startswith($h)) or ($h | startswith($x)))) | .[0] // empty' 2>/dev/null
}

# shafail_note <platform> <name> <sha>: remember one commit as failed by hand (autofix: a build that needs a person, such as a
# failed database migration, is not built again by itself either).
shafail_note() {
  [[ "${3:-}" =~ ^[0-9a-fA-F]{7,40}$ ]] || return 0
  local new; new="$(shafail_load | jq -c --arg k "$1/$2" --arg s "$3" --argjson now "$(date +%s)" '.[$k] = ((.[$k] // {}) + {($s): ((.[$k] // {})[$s] // $now)})' 2>/dev/null)" || return 0
  printf '%s\n' "$new" | atomic_write "$(shafail_file)" 2>/dev/null || true
}

# shafail_known <platform> <name>: true when a failed commit of that project is remembered at all (a cheap test before
# the head of its branch is read).
shafail_known() { shafail_load | jq -e --arg k "$1/$2" '(.[$k] // {}) != {}' >/dev/null 2>&1; }

# shafail_gate <platform> <name> <sha or ""> [<preview 1>]: refuses (exit 1, the reason on stderr) a production start of a
# commit that failed before, unless --force "why" was given. Without a sha the head of the branch is what would be built:
# it is read only when a failed commit of the project is remembered.
shafail_gate() {
  local plat="$1" name="$2" sha="${3:-}" hit row
  [ -z "${4:-}" ] || return 0
  [ "${forced:-0}" != 1 ] || return 0
  if [ -z "$sha" ]; then
    shafail_known "$plat" "$name" || return 0
    row="$(DEPLOYS_ONLY="$name" "$SELF" "$plat" json </dev/null 2>/dev/null)" || return 0
    shafail_learn "$row"
    sha="$(printf '%s' "$row" | jq -r --arg n "$name" '[.[]? | select(.name == $n)][0].headSha // empty' 2>/dev/null)"
  fi
  hit="$(shafail_hit "$plat" "$name" "$sha")" || return 0
  echo "Not started: $name failed to build at ${hit:0:7} before, and the same commit is not built again by itself. Push a fix, or deploy it anyway with --force \"why\"." >&2
  return 1
}

# shafail_skip_jq: the jq test for a row of deploy-changed whose branch head is a commit that failed before ($fs: the memory).
shafail_skip_jq() {
  cat <<'JQ'
(((.headSha // "") | ascii_downcase) as $h | ($h | test("^[0-9a-f]{7,40}$"))
  and ((($fs[(.platform // "") + "/" + (.name // "")] // {}) | keys) | any(ascii_downcase as $x | ($x | startswith($h)) or ($h | startswith($x)))))
JQ
}
