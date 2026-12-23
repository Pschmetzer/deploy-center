#!/bin/bash
# What every start of deploys costs: no program per sourced file, no slow cut through the long team check, one read for `more`.
# Counted, not timed: a busy Mac must not fail this.
. "$(dirname "$0")/lib.sh"
real="$PATH"; mkdir -p "$tmp/count"
for p in dirname sed grep head tr; do
  printf '#!/bin/bash\necho %s >> "%s"\nPATH="%s" exec %s "$@"\n' "$p" "$tmp/calls" "$real" "$p" > "$tmp/count/$p"; chmod +x "$tmp/count/$p"
done
calls() { grep -c "^$1\$" "$tmp/calls" 2>/dev/null || true; }   # calls <program>
counted() { rm -f "$tmp/calls"; : > "$tmp/calls"; PATH="$tmp/count:$PATH" bash ./deploys "$@" >"$tmp/out" 2>&1; }

counted --version
n="$(calls dirname)"; [ "$n" -le 5 ] && ok "a start: dirname at most 5 times ($n)" || fail "a start: dirname" "$n times"
# ${v#*"$mark"} on 13,000 characters takes 100 to 180 ms, at every start (lib/x-identity.sh, lib/x-policy.sh).
expect "the team check is cut by length" "$(grep -nE '\$\{TEAM_VALIDATE#' lib/*.sh deploys | grep -v '^[^:]*:[0-9]*: *#')" ""
# The joined check still has all its parts, once each and in order.
v="$(DEPLOYS_LIB=1 bash -c '. ./deploys; printf "%s" "$TEAM_VALIDATE"')"
for part in 'def common($at):' '(select(has("version") and .version != 1)' '"identities: must be an object"' '(select(has("requireSignedCommits"))'; do
  expect "team check: $part" "$(grep -cF -- "$part" <<<"$v")" "1"
done
expect "team check: the place of the people keys is filled" "$(grep -c '# people: identities' <<<"$v")" "0"
expect "team check: finds a wrong role" "$(jq -r "$v" <<<'{"version":1,"roles":{"octo":"boss"}}')" "roles.octo: viewer, deployer or admin"
expect "team check: finds nothing in a good file" "$(jq -r "$v" <<<'{"version":1,"roles":{"octo":"admin"}}')" ""

counted --version; base="$(calls sed)"; counted more
n=$(( $(calls sed) - base )); [ "$n" -le 3 ] && ok "more: one sed for all files ($n)" || fail "more: sed" "$n times"
expect "more: every x-command is listed" "$(cli more --json | jq length)" "$(cat lib/x-*.sh | grep -cE '^# x-command: *[a-z][a-z0-9-]* *\| *[^|]*[^| ] *\| *.*[^ ] *$')"

for sh in bash fish; do
  counted completion "$sh"
  n="$(cat "$tmp/calls" | wc -l | tr -d ' ')"; [ "$n" -le 60 ] && ok "completion $sh: at most 60 small programs ($n)" || fail "completion $sh" "$n small programs"
done
has "completion fish: the values of a flag" "$(cat "$tmp/out")" "-l sort -r -a 'age commits name'"
has "completion fish: a provider's own commands" "$(cat "$tmp/out")" "__fish_seen_subcommand_from vercel' -a 'list deploy rollback"
exit "$fails"
