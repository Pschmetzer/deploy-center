#!/bin/bash
# The provider contract (docs/PROVIDERS.md), checked for every providers/<p>.sh from its fixtures
# in tests/fixtures/<p>/: the functions exist, _meta is valid, _json has every field and a phase
# from the enum, status/latest/deploy_json answer in shape, a missing capability is refused.
# Then switching providers on and off. No network: PATH holds only stand-ins and /usr/bin:/bin.
# Run: tests/providers/contract.sh (tests/script-tests.sh runs it too).
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
root="$PWD"
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cp tests/lib/fake-curl.sh "$tmp/bin/curl"; cp tests/lib/fake-vercel.sh "$tmp/bin/vercel"; cp tests/lib/fake-aws.sh "$tmp/bin/aws"
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"   # no keychain entry
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
# A provider that calls its own CLI (Amplify: aws) brings a stand-in in tests/fixtures/<p>/bin.
for f in tests/fixtures/*/bin/*; do [ -f "$f" ] && cp "$f" "$tmp/bin/"; done
chmod +x "$tmp/bin"/*
export FIXTURES="$root/tests/fixtures" CALLS="$tmp/calls.log"
# No git-host enrichment (heads, MRs): a gh in the runner's /usr/bin (Linux CI) would make the rows
# call gitlab.com through curl, and a non-HTTP provider (Amplify: aws) would then look like an HTTP one.
export DEPLOYS_NO_GITHUB=1
STUBPATH="$tmp/bin:/usr/bin:/bin"

FUNCS="meta ready json has off deploy_json status latest cancel rollback logs url set_key doctor"
FIELDS='["name","id","auto","deployable","paused","repo","ref","domain","url","dashboardUrl","lastAt","lastState","lastSha","lastMsg","fetchError","phase"]'
PHASES='["queued","building","ready","failed","canceled"]'
# How each capability is tried when a provider says it does not have it.
cap_call() {  # cap_call <p> <cap>
  case "$2" in
    deploy) echo "${1}_deploy_json $CONTRACT_ID" ;;
    preview) echo "${1}_deploy_json $CONTRACT_ID --preview" ;;
    sha) echo "${1}_deploy_json $CONTRACT_ID --sha abc1234" ;;
    off) echo "${1}_off $CONTRACT_ID" ;;
    cancel) echo "${1}_cancel $CONTRACT_ID $CONTRACT_DEPLOY" ;;
    rollback) echo "${1}_rollback $CONTRACT_ID" ;;
    logs) echo "${1}_logs $CONTRACT_ID 5" ;;
  esac
}

# One provider's world: a fresh config (with the fixture's config files) and its env file.
cli() {  # cli <p> deploys-args... (stdout only)
  local p="$1"; shift
  # shellcheck source=/dev/null
  ( [ ! -f "tests/fixtures/$p/env" ] || . "tests/fixtures/$p/env"; env -u DEPLOYS_LIB PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config-$p" HOME="$tmp" NO_COLOR=1 /bin/bash ./deploys "$@" 2>"$tmp/err" </dev/null )
}
lib() {  # lib <p> <shell code>: the code with deploys sourced (DEPLOYS_LIB=1)
  local p="$1"; shift
  # shellcheck source=/dev/null
  ( [ ! -f "tests/fixtures/$p/env" ] || . "tests/fixtures/$p/env"; PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config-$p" HOME="$tmp" NO_COLOR=1 DEPLOYS_LIB=1 \
      /bin/bash -c '. ./deploys; set +e; '"$1" 2>"$tmp/err" </dev/null )
}

# One provider at a time would take minutes: each runs in its own subshell with its own scratch folder
# (calls log, err, fo, watch ...), and the output is printed in order once all are done.
pcw="$tmp/par"; mkdir -p "$pcw"; ppids=()
for f in providers/*.sh; do
  (
  p="$(basename "$f" .sh)"
  tmp="$tmp/w-$p"; mkdir -p "$tmp"; ln -s "$pcw/../bin" "$tmp/bin"
  STUBPATH="$tmp/bin:/usr/bin:/bin"; CALLS="$tmp/calls.log"; export CALLS
  rm -rf "$tmp/config-$p"; mkdir -p "$tmp/config-$p"
  CONTRACT_ID="" CONTRACT_NAME="" CONTRACT_DEPLOY="" CONTRACT_DONE=""

  missing="$(lib "$p" 'for v in '"$FUNCS"'; do declare -F "'"$p"'_$v" >/dev/null || echo "$v"; done' | tr '\n' ' ')"
  expect "$p: every contract function exists" "$missing" ""

  meta="$(lib "$p" "${p}_meta")"
  expect "$p: _meta is valid" "$(echo "$meta" | jq -c --arg p "$p" '
      [(.id == $p), (.label | type == "string" and length > 0), (.noun | type == "string"),
       (.keyEnv | type == "array" and all(type == "string")), (.keychain == null or (.keychain | type == "string")),
       ((.defaultOn // false) | type == "boolean"),
       (.caps | type == "object" and ([.off, .sha, .cancel, .rollback, .logs, .preview] | all(type == "boolean")))] | all' 2>&1)" "true"
  expect "$p: _meta says what deploy means (unless it cannot deploy)" "$(echo "$meta" | jq -c '.caps.deploy == false or (.deployMeans | IN("build", "rebuild", "restart", "release"))')" "true"
  expect "$p: _meta has no fields of its own" "$(echo "$meta" | jq -c 'keys - ["auth","billing","caps","componentLogs","default","defaultOn","deployMeans","id","keyEnv","keychain","label","name","needs","note","noun","onDryRun","profileEnv","runtimeLogs","urlEnv"]')" "[]"
  expect "$p: _meta is one line (deploys greps it)" "$(printf '%s\n' "$meta" | grep -c .)" "1"
  [ "$p" = vercel ] || [ "$p" = render ] || expect "$p: off by default" "$(echo "$meta" | jq -c '.defaultOn // false')" "false"

  # The checks below need contract fixtures (tests/fixtures/<p>/env, expect.json, one file per
  # call; for the aws CLI, AWS_<service>_<command>… files read by tests/lib/fake-aws.sh). A provider
  # without them fails here: a skipped contract is how five providers once broke watch unnoticed.
  if [ ! -f "tests/fixtures/$p/env" ]; then fail "$p: contract fixtures" "tests/fixtures/$p/env is missing"; exit 0; fi
  [ -d "tests/fixtures/$p/config" ] && cp -R "tests/fixtures/$p/config"/. "$tmp/config-$p/"
  # shellcheck source=/dev/null
  . "tests/fixtures/$p/env"

  : > "$CALLS"
  out="$(cli "$p" "$p" json)"; rc=$?
  expect "$p: json from the fixtures" "$rc:$(echo "$out" | jq -r 'type' 2>&1)" "0:array"
  expect "$p: json has every field" "$(echo "$out" | jq -c --argjson f "$FIELDS" '[.[] | . as $e | $f[] | . as $k | select($e | has($k) | not)] | unique' 2>&1)" "[]"
  expect "$p: phase is in the enum" "$(echo "$out" | jq -c --argjson ph "$PHASES" '[.[] | select(.phase != null and (.phase as $x | $ph | index($x) | not)) | .name]' 2>&1)" "[]"
  # The same list through `deploys provider-check` (lib/x-provider-check.sh): what a user runs against an account
  # passes here first, with the fixtures (IDEEN-44-big #13).
  expect "$p: provider-check finds no problem" "$(echo "$out" | (. lib/x-provider-check.sh; pc_check "$p") | jq -c '.problems' 2>&1)" "[]"
  expect "$p: each phase is the expected one" "$(echo "$out" | jq -cS 'map({(.name): .phase}) | add' 2>&1)" "$(jq -cS . "tests/fixtures/$p/expect.json")"
  # The newest attempt's id comes with every row that has a phase (the app and autofix read it); a hook has no ids.
  [ "$p" = hook ] || expect "$p: a row with a phase has latestId" "$(echo "$out" | jq -c '[.[] | select(.phase != null and .latestId == null) | .name]')" "[]"
  # Read one at a time or several at once (DEPLOYS_PARALLEL): the same list, no row lost or doubled.
  expect "$p: json is the same read one at a time" "$(cli "$p" "$p" json | jq -cS 'map(del(.lastCheckedAt)) | sort_by(.id)' 2>&1 | cksum)" \
    "$(DEPLOYS_PARALLEL=1 cli "$p" "$p" json | jq -cS 'map(del(.lastCheckedAt)) | sort_by(.id)' 2>&1 | cksum)"
  expect "$p: building follows the phase" "$(echo "$out" | jq -c '[.[] | select(.building != (.phase == "queued" or .phase == "building")) | .name]')" "[]"
  expect "$p: names are remembered with platform and id" \
    "$(jq -c --arg p "$p" '[.[] | select(.platform == $p)] | length' "$tmp/config-$p/names.json" 2>&1)" "$(echo "$out" | jq length)"

  # Failure modes (CURLSTUB: every call answers 503, or never answers). Only for a provider that
  # talks HTTP through curl. A read ends (an error with a reason, or a list marked partial); a
  # write is never repeated: at most one POST, and no deploy is reported as started.
  if grep -q '^curl ' "$CALLS"; then
    for stub in 401 403 429 ratelimit120 503 down empty html truncated; do
      : > "$CALLS"
      export CURLSTUB="$stub"
      lib "$p" "${p}_json" > "$tmp/fo"; frc=$?
      verdict="no reason on stderr"
      if [ "$frc" != 0 ]; then [ -s "$tmp/err" ] && verdict=ok
      elif jq -e 'type == "array"' "$tmp/fo" >/dev/null 2>&1; then verdict=ok; fi
      expect "$p: json under $stub ends with an error or a list" "$verdict" "ok"
      : > "$CALLS"
      # An empty answer or a proxy's page never reads as a deploy: no TSV line on stdout (watch reads
      # the first line only), and an error.
      for v in status latest; do
        if [ "$v" = status ]; then lib "$p" "${p}_status $CONTRACT_ID $CONTRACT_DEPLOY" > "$tmp/fo2"; else lib "$p" "${p}_latest $CONTRACT_ID" > "$tmp/fo2"; fi
        frc=$?
        if [ "$stub" = empty ] || [ "$stub" = html ] || [ "$stub" = truncated ]; then
          expect "$p: $v under $stub is an error with no line" "$frc:$(grep -c . "$tmp/fo2")" "1:0"
        fi
      done
      # A key the host refuses (401, 403) is not asked again for the same read; a 429 at most three times.
      : > "$CALLS"; lib "$p" "${p}_latest $CONTRACT_ID" >/dev/null
      reads="$(grep -c '^curl GET ' "$CALLS")"; want=1; [ "$stub" = 401 ] || [ "$stub" = 403 ] || want=3
      case "$stub" in 401|403|429|ratelimit120) expect "$p: a $stub read is asked at most $want time(s)" "$([ "$reads" -le "$want" ] && echo ok || echo "$reads reads")" ok;; esac
      : > "$CALLS"
      lib "$p" "${p}_deploy_json $CONTRACT_ID" > "$tmp/fo"; frc=$?
      unset CURLSTUB
      expect "$p: deploy under $stub is not reported as started" "$frc" "1"
      posts="$(grep -c '^curl POST ' "$CALLS")"
      # Railway reads with POST too (GraphQL queries), and a read may be asked again; no write follows a failed one.
      [ "$p" != railway ] || { [ "$posts" -gt 3 ] || posts=1; }
      expect "$p: deploy under $stub is never repeated" "$([ "$posts" -le 1 ] && echo ok || echo "$posts POSTs")" "ok"
    done
  fi
  expect "$p: _has gives the id" "$(lib "$p" "${p}_has $CONTRACT_NAME")" "$CONTRACT_ID"
  # A deploy id goes into an API path (a POST for cancel): one that could climb out of it ("../x",
  # "a/b?c") is refused before any call. `deploys cancel <name> <id>` checks only the name.
  # Amplify passes the id to the aws CLI as one argument, never into a path; a hook has no API.
  if [ "$p" != amplify ] && [ "$p" != hook ]; then
    for v in cancel status cli_status; do
      declare_v="$(lib "$p" "declare -F ${p}_$v >/dev/null && echo yes")"
      [ "$declare_v" = yes ] || continue
      [ "$p:$v" != vercel:cli_status ] || continue   # `deploys vercel status <deployment id>`: no project first
      for bad in '../x' 'a/b?c'; do
        : > "$CALLS"; lib "$p" "${p}_$v $CONTRACT_ID '$bad'" >/dev/null; frc=$?
        expect "$p: _$v refuses the deploy id \"$bad\" without a call" "$([ "$frc" != 0 ] && echo fails || echo "rc 0"):$(grep -c . "$CALLS")" "fails:0"
      done
    done
  fi
  for v in status latest; do
    if [ "$v" = status ]; then s="$(lib "$p" "${p}_status $CONTRACT_ID $CONTRACT_DEPLOY")"; else s="$(lib "$p" "${p}_latest $CONTRACT_ID")"; fi
    IFS=$'\t' read -r sid sph sraw <<<"$s"
    expect "$p: _$v is deployId<TAB>phase<TAB>state" "$([ -n "$sid" ] && [ -n "$sraw" ] && echo "$PHASES" | jq -e --arg x "$sph" 'index($x) != null' >/dev/null && echo ok || echo "[$s]")" "ok"
  done
  # PRV-138: `deploys watch` ends on this provider's status line (a final phase, or "none"):
  # it once looped for ever on one that printed JSON. A time limit, so a regression fails here
  # instead of hanging the run (sleep is a stand-in, so 20 s is many rounds).
  # The fixtures' deploy is still building: in a copy it has finished (Render live, Vercel READY;
  # another provider's env names its own sed script in CONTRACT_DONE).
  rm -rf "$tmp/fxw"; cp -R "$FIXTURES" "$tmp/fxw"
  while IFS= read -r wf; do
    sed -i.bak "${CONTRACT_DONE:-s/build_in_progress/live/g; s/\"BUILDING\"/\"READY\"/g}" "$wf" && rm -f "$wf.bak"
  done < <(find "$tmp/fxw/$p" -type f -name "*$CONTRACT_DEPLOY*")
  # shellcheck source=/dev/null
  ( [ ! -f "tests/fixtures/$p/env" ] || . "tests/fixtures/$p/env"
    env -u DEPLOYS_LIB FIXTURES="$tmp/fxw" PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config-$p" HOME="$tmp" NO_COLOR=1 \
      perl -e 'alarm 20; exec @ARGV' /bin/bash ./deploys watch "$CONTRACT_NAME" "$CONTRACT_DEPLOY" >"$tmp/watch" 2>&1 </dev/null ); rc=$?
  how="rc $rc: $(tail -n 1 "$tmp/watch")"
  if [ "$rc" = 0 ] || [ "$rc" = 1 ]; then how=ended; elif [ "$rc" = 142 ]; then how="still running after 20 s: $(tail -n 2 "$tmp/watch" | tr '\n' ' ')"; fi
  expect "$p: deploys watch ends (live 0, failed 1)" "$how" "ended"
  rm -rf "$tmp/config-$p/locks"
  # A provider whose host cannot start anything (caps.deploy false) is only checked for the refusal (the caps loop below).
  if [ "$(echo "$meta" | jq -r '.caps.deploy')" != false ]; then
  d="$(lib "$p" "${p}_deploy_json $CONTRACT_ID")"
  expect "$p: _deploy_json prints id, url, state, phase" \
    "$(echo "$d" | jq -c --argjson ph "$PHASES" '[has("id"), has("url"), has("state"), (.phase as $x | $ph | index($x) != null)] | all' 2>&1)" "true"
  # A start that fails without a clear "no" (HTTP 502, a timed-out connection) may have gone through: its lock stays.
  # (Vercel has its own suite, Hook starts nothing it can look up, Railway reads through POST too and Scalingo exchanges
  # its token with one: their reads fail first. tests/providers/scalingo.sh checks the lock after a failed start itself.)
  # Platform.sh logs in with a POST (the token exchange), so here the login fails before anything is started.
  case "$p" in vercel|hook|railway|scalingo|platformsh) ;; *)
    : > "$CALLS"; rm -rf "$tmp/config-$p/locks"
    CURLFAIL_WRITES=502 AWSFAIL_WRITES=1 lib "$p" "${p}_deploy_json $CONTRACT_ID" >/dev/null 2>&1
    expect "$p: a start that failed without a clear answer keeps its lock" "$(find "$tmp/config-$p/locks" -mindepth 1 -maxdepth 1 ! -name '.*' 2>/dev/null | grep -c .)" "1"
    rm -rf "$tmp/config-$p/locks" ;;
  esac
  # A second start within a minute of a good one is refused, and writes nothing (reads before the lock are fine).
  case "$p" in hook) ;; *)
    rm -rf "$tmp/config-$p/locks"
    lib "$p" "${p}_deploy_json $CONTRACT_ID" >/dev/null 2>&1
    : > "$CALLS"
    lib "$p" "${p}_deploy_json $CONTRACT_ID" >/dev/null 2>&1; rc2=$?
    expect "$p: a second start right after a good one is refused, nothing written" "$([ "$rc2" != 0 ] && echo refused || echo started):$(grep -cE '^curl (POST|PUT|PATCH|DELETE) |start-job' "$CALLS")" "refused:0"
    rm -rf "$tmp/config-$p/locks" ;;
  esac
  fi
  expect "$p: _url prints an address" "$(lib "$p" "${p}_url $CONTRACT_ID" | grep -c '^https://')" "1"
  doc="$(lib "$p" "${p}_doctor")"
  expect "$p: _doctor prints a JSON object" "$(echo "$doc" | jq -r type 2>&1)" "object"
  # FEA-078: expiresAt (Unix s) and rateLimit {remaining, resetAt} where the platform tells; null
  # (or left out) otherwise. Vercel, Render and Hook leave them out: their fields join the top of
  # `deploys doctor` as well, where one provider's rateLimit would read as everyone's.
  expect "$p: _doctor expiresAt/rateLimit are null or in shape" "$(echo "$doc" | jq -c '
      [((.expiresAt // null) | . == null or type == "number"),
       ((.rateLimit // null) | . == null or ((.remaining | type == "number") and (.resetAt == null or (.resetAt | type == "number"))))] | all' 2>&1)" "true"
  case "$p" in vercel|render|hook) expect "$p: flat _doctor without expiresAt/rateLimit" "$(echo "$doc" | jq -c '[has("expiresAt"), has("rateLimit")]')" "[false,false]" ;;
    *) expect "$p: _doctor has expiresAt and rateLimit" "$(echo "$doc" | jq -c '[has("expiresAt"), has("rateLimit")]')" "[true,true]" ;; esac

  # A deploy named for rollback is used or refused, never swapped for one the provider picks: an id no host
  # knows either stops it with nothing written, or shows in what is sent (address or body).
  : > "$CALLS"; : > "$tmp/bodies"; rm -rf "$tmp/config-$p/locks"
  BODIES="$tmp/bodies" lib "$p" "${p}_rollback $CONTRACT_ID 987654321" >/dev/null; rc=$?
  w="$(grep -cE '^curl (POST|PUT|PATCH|DELETE) |--method (POST|PATCH|DELETE)|start-job' "$CALLS")"
  verdict=ok
  if grep -q 987654321 "$CALLS" "$tmp/bodies"; then :
  elif [ "$rc" = 0 ] || { [ "$w" != 0 ] && [ "$p" != railway ]; }; then verdict="rc $rc, $w write(s) without the id"; fi
  expect "$p: a given rollback id is used or refused" "$verdict" "ok"
  rm -rf "$tmp/config-$p/locks"

  # rollback --dry-run with a named deploy reads it first: an unknown one is never confirmed, and nothing is written.
  if [ "$(echo "$meta" | jq -r .caps.rollback)" = true ]; then
    : > "$CALLS"
    got="$(lib "$p" "${p}_rollback_lookup $CONTRACT_ID 987654321")"
    w="$(grep -cE '^curl (POST|PUT|PATCH|DELETE) |--method (POST|PATCH|DELETE)|start-job' "$CALLS")"
    [ "$p" != railway ] || w=0   # its reads are GraphQL POSTs
    expect "$p: a dry run does not confirm an unknown deploy" "$(lib "$p" "declare -F ${p}_rollback_lookup")|$got|$w" "${p}_rollback_lookup||0"
    rm -rf "$tmp/config-$p/locks"
  fi

  label="$(echo "$meta" | jq -r .label)"
  for cap in $(echo "$meta" | jq -r '.caps | to_entries[] | select(.value == false) | .key'); do
    : > "$CALLS"; rm -rf "$tmp/config-$p/locks"
    lib "$p" "$(cap_call "$p" "$cap")" >/dev/null; rc=$?
    expect "$p: without $cap, \"$label cannot …\" and nothing sent" \
      "$rc:$(grep -c "$label cannot" "$tmp/err"):$(grep -cE ' (POST|PATCH|DELETE) ' "$CALLS")" "1:1:0"
  done
  echo DONE
  ) > "$pcw/$(basename "$f" .sh).out" 2>&1 &
  ppids+=($!)
done
wait "${ppids[@]}"
for f in providers/*.sh; do
  grep -v '^DONE$' "$pcw/$(basename "$f" .sh).out"
  grep -qx DONE "$pcw/$(basename "$f" .sh).out" || { echo "FAIL $(basename "$f" .sh): the checks stopped early"; fails=$((fails + 1)); }
  fails=$((fails + $(grep -c "^FAIL " "$pcw/$(basename "$f" .sh).out")))
done

# --- switching providers on and off ---
# A copy of the two default providers plus "extra", a provider that is off by default and writes
# down every call, in a folder of its own (DEPLOYS_DIR): the real providers/ folder is not touched.
# Only vercel and render are copied, so these checks stay the same as more providers land.
dd="$tmp/dd"; mkdir -p "$dd/providers"; cp providers/vercel.sh providers/render.sh "$dd/providers/"; cp -R lib "$dd/"
cat > "$dd/providers/extra.sh" <<'SH'
# shellcheck shell=bash
extra_meta() { printf '%s\n' '{"id":"extra","label":"Extra","noun":"site","defaultOn":false,"keyEnv":["EXTRA_TOKEN"],"keychain":"deploy-center-extra","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}'; }
extra_ready() { echo "extra ready" >> "$CALLS"; key_of extra >/dev/null; }
extra_json() { echo "extra json" >> "$CALLS"; echo '[{"name":"site1","id":"x-1","auto":false,"deployable":false,"paused":false,"repo":null,"ref":null,"domain":null,"url":null,"dashboardUrl":null,"lastAt":null,"lastState":"done","lastSha":null,"lastMsg":null,"fetchError":null,"phase":"ready"}]'; }
extra_has() { echo "extra has $1" >> "$CALLS"; [ "$1" = site1 ] && echo x-1; }
for v in off deploy_json status latest cancel rollback logs url set_key doctor; do eval "extra_$v() { echo \"extra $v\" >> \"\$CALLS\"; die \"Extra cannot $v\"; }"; done
SH
pc="$tmp/config-providers"; rm -rf "$pc"; mkdir -p "$pc"
cp tests/fixtures/vercel/config/* "$pc/"
both() {  # deploys with both real providers' stand-ins and the extra provider
  ( . tests/fixtures/vercel/env; . tests/fixtures/render/env; export EXTRA_TOKEN=tok
    env -u DEPLOYS_LIB PATH="$STUBPATH" DEPLOYS_DIR="$dd" DEPLOYS_CONFIG="$pc" HOME="$tmp" NO_COLOR=1 /bin/bash "$root/deploys" "$@" 2>"$tmp/err" </dev/null )
}

: > "$CALLS"
pj="$(both providers --json)"
expect "providers --json: Vercel and Render on, others off" "$(echo "$pj" | jq -c 'map({(.id): .enabled}) | add')" '{"extra":false,"render":true,"vercel":true}'
expect "providers --json: an off provider is not asked whether it is set up" "$(echo "$pj" | jq -c '[.[] | select(.id == "extra") | .ready]'):$(grep -c '^extra' "$CALLS")" '[null]:0'
expect "providers --json: meta fields are there" "$(echo "$pj" | jq -c '[.[] | has("label") and has("caps") and has("keyEnv")] | all')" "true"
expect "no providers.json until something is switched" "$([ -e "$pc/providers.json" ] && echo there || echo none)" "none"

: > "$CALLS"
l="$(both list --json)"; rc=$?
expect "list --json: every project of the providers that are on" "$rc:$(echo "$l" | jq -c 'map(.platform) | unique')" '0:["render","vercel"]'
expect "list --json: an off provider is never called" "$(grep -c '^extra' "$CALLS")" "0"
both changed --json >/dev/null; both status --no-github >/dev/null; both deploy-changed >/dev/null
expect "changed, status, deploy-changed: an off provider is never called" "$(grep -c '^extra' "$CALLS")" "0"
both explain site1 >/dev/null; rc=$?
expect "lookup: an off provider is not asked" "$rc:$(grep -c '^extra' "$CALLS")" "1:0"
both extra json >/dev/null; rc=$?
expect "an off provider refuses its commands" "$rc:$(grep -c 'Extra is off. Turn it on: deploys providers enable extra' "$tmp/err")" "1:1"

expect "providers enable" "$(both providers enable extra)" "Extra is on."
expect "providers.json keeps the choice" "$(jq -c . "$pc/providers.json")" '{"enabled":["extra","render","vercel"]}'
: > "$CALLS"
l="$(both list --json)"
expect "list --json: an enabled provider is read" "$(echo "$l" | jq -c '[.[] | select(.platform == "extra") | .name]'):$(grep -c '^extra json' "$CALLS")" '["site1"]:1'
expect "lookup through the names read: extra:site1 and site1" "$(both explain extra:site1 >/dev/null; echo $?):$(both explain site1 >/dev/null; echo $?)" "0:0"

expect "providers disable" "$(both providers disable render)" "Render is off: no command reads it any more."
expect "providers.json without it" "$(jq -c . "$pc/providers.json")" '{"enabled":["extra","vercel"]}'
: > "$CALLS"
both list --json >/dev/null; both changed --json >/dev/null; both status --no-github >/dev/null
expect "Render off: no Render call, no key asked for" "$(grep -c '^curl' "$CALLS")" "0"
both explain web >/dev/null
expect "Render off: a remembered Render name is not looked up there" "$(grep -c '^curl' "$CALLS")" "0"
expect "Render off: render:web is refused" "$(both explain render:web >/dev/null; grep -c 'Render is off' "$tmp/err")" "1"
expect "unknown provider is refused" "$(both providers enable nope >/dev/null; grep -c 'Known: extra render vercel' "$tmp/err")" "1"
both providers enable render >/dev/null; both providers disable extra >/dev/null
expect "back to the defaults" "$(both providers --json | jq -c 'map(select(.enabled) | .id)')" '["render","vercel"]'
rm -f "$pc/providers.json"; printf 'not json' > "$pc/providers.json"
expect "a broken providers.json means the defaults" "$(both providers --json | jq -c 'map(select(.enabled) | .id)')" '["render","vercel"]'

# doctor asks the providers side by side: each of these two answers ok only once it has seen the other one start.
for w in wone:wtwo wtwo:wone; do
  me="${w%:*}"; other="${w#*:}"
  cat > "$dd/providers/$me.sh" <<SH
# shellcheck shell=bash
${me}_meta() { printf '%s\n' '{"id":"$me","label":"$me","noun":"site","defaultOn":false,"keyEnv":[],"caps":{}}'; }
${me}_doctor() { : > "$tmp/saw-$me"; for _ in \$(seq 1 50); do [ -e "$tmp/saw-$other" ] && break; /bin/sleep 0.1; done; printf '{"ok":%s}\n' "\$([ -e "$tmp/saw-$other" ] && echo true || echo false)"; }
SH
done
printf '{"enabled":["wone","wtwo"]}\n' > "$pc/providers.json"
expect "doctor: the providers are asked at once" "$(both doctor | jq -c '[.providers.wone.ok, .providers.wtwo.ok]')" '[true,true]'
rm -f "$dd/providers/wone.sh" "$dd/providers/wtwo.sh" "$tmp/saw-wone" "$tmp/saw-wtwo"; printf 'not json' > "$pc/providers.json"

# --- names: p:name, the same name on two platforms ---
rm -f "$pc/providers.json"
jq -n '[{name:"same",platform:"vercel",id:"same"},{name:"same",platform:"render",id:"srv-a"}]' > "$pc/names.json"
both explain same >/dev/null; rc=$?
expect "a name on two platforms asks which" "$rc:$(grep -c 'Say which: render:same' "$tmp/err")" "1:1"
expect "the provider prefix picks one" "$(both explain render:web >/dev/null; echo $?)" "0"

# --- PRV-131: the helpers deploys has (die, mtime, start_lock) are not copied per provider ---
# Each provider uses the shared names; a file that runs on its own (the provider tests) brings
# a stand-in behind `declare -F`, so deploys' own definition always wins.
copies="$(grep -nE '^[a-z]+_(die|mtime|lock|b64d)\(\)' providers/*.sh | tr '\n' ' ')"
expect "PRV-131: no provider keeps its own die/mtime/lock copy" "$copies" ""
expect "PRV-131: no stat -f before stat -c (GNU stat -f is the file system)" "$(grep -c 'stat -f %m "[^"]*" 2>/dev/null || stat -c' providers/*.sh | grep -vc ':0$')" "0"
# Netlify, Coolify and DigitalOcean take the start lock only under deploys; Cloudflare and Amplify always.
for p in netlify:2 coolify:2 digitalocean:2 cloudflare:3 amplify:3; do
  expect "PRV-131: ${p%:*} alone has die and mtime$([ "${p#*:}" = 3 ] && echo " and start_lock")" \
    "$(env -i PATH="$STUBPATH" HOME="$tmp" /bin/bash -c ". providers/${p%:*}.sh >/dev/null 2>&1; declare -F die mtime start_lock | wc -l | tr -d ' '")" "${p#*:}"
done
out="$(lib cloudflare 'type die')"
case "$out" in *RED*) ok "PRV-131: under deploys, deploys' own die is used" ;; *) fail "PRV-131: under deploys, deploys' own die is used" "$out" ;; esac

# --- FEA-078: rate limits read from the headers the platform sends (fixture header files) ---
R=tests/fixtures/ratelimit
expect "FEA-078: Netlify X-RateLimit-*" "$(lib netlify "netlify_ratelimit $R/netlify.headers")" '{"remaining":56,"resetAt":1372700873}'
expect "FEA-078: DigitalOcean ratelimit-*" "$(lib digitalocean "digitalocean_ratelimit $R/digitalocean.headers")" '{"remaining":4816,"resetAt":1444931833}'
expect "FEA-078: Coolify, no reset header" "$(lib coolify "coolify_ratelimit $R/coolify.headers")" '{"remaining":199,"resetAt":null}'
cfr="$(lib cloudflare "cf_ratelimit $R/cloudflare.headers")"; now="$(date +%s)"
expect "FEA-078: Cloudflare Ratelimit r=50;t=30" "$(echo "$cfr" | jq -c --argjson n "$now" '[.remaining, (.resetAt - $n | . >= 28 and . <= 31)]')" '[50,true]'
for p in netlify:netlify digitalocean:digitalocean coolify:coolify cloudflare:cf; do
  expect "FEA-078: ${p%%:*} without the headers: null" "$(lib "${p%%:*}" "${p#*:}_ratelimit $R/none.headers")" null
done

# --- the script finds its providers through a symlink, and says so when they are missing ---
# Every providers/*.sh, in the order deploys reads them; only vercel and render are on by default.
ids_all() { for f in providers/*.sh; do basename "$f" .sh; done | jq -Rnc '[inputs]'; }
expect "a symlinked deploys: only vercel and render on by default" \
  "$(env -u DEPLOYS_DIR PATH="$STUBPATH" DEPLOYS_CONFIG="$pc" /bin/bash "$root/deploys" providers --json | jq -c 'map(select(.enabled) | .id)')" '["render","vercel"]'
mkdir -p "$tmp/link"; ln -s "$root/deploys" "$tmp/link/deploys"
expect "a symlinked deploys finds providers/" "$(env -u DEPLOYS_DIR PATH="$STUBPATH" DEPLOYS_CONFIG="$pc" /bin/bash "$tmp/link/deploys" providers --json | jq -c 'map(.id)')" "$(ids_all)"
mkdir -p "$tmp/alone"; cp deploys "$tmp/alone/"
expect "without providers/: a clear error" "$(env -u DEPLOYS_DIR PATH="$STUBPATH" DEPLOYS_CONFIG="$pc" NO_COLOR=1 /bin/bash "$tmp/alone/deploys" doctor 2>&1 | grep -c 'No providers in')" "1"

echo
[ "$fails" = 0 ] && echo "All provider contract tests passed." || { echo "$fails failed."; exit 1; }
