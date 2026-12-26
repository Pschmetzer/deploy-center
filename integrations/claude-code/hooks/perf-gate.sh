#!/bin/bash
# perf-gate.sh — Claude Code PreToolUse hook (matcher "Bash"): holds heavy commands (tsc, vitest, eslint, next build,
# playwright, node --test, svelte-check, npm run verify|test|build|typecheck|lint, mypy, pyright, xcodebuild, swift build, docker build, ./build.sh) until the Mac
# has room, through `deploys perf wait` (lib/perf.sh). Light commands pass at once, without starting anything.
# Exit 0 = run it. Exit 2 = not started: the Mac stayed overloaded (red) for the whole wait; the reason goes to Claude.
# Any error of the guard itself is exit 0: it never blocks work on its own fault. DEPLOYS_PERF_GATE=0 turns it off.
# Install: copy to ~/.claude/hooks/perf-gate.sh and add the entry `deploys perf hook` prints (timeout 660).
input="$(cat 2>/dev/null)" || exit 0
[ "${DEPLOYS_PERF_GATE:-1}" = 0 ] && exit 0
cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)" || exit 0
[ -n "$cmd" ] || exit 0
nl=$'\n'
one="${cmd//$nl/;}"
# Only a command that is itself `deploys perf gate|wait` is left alone ("git commit -m 'perf wait'; npm test" is not).
printf '%s' "$one" | grep -Eq '^[[:space:]]*(env[[:space:]]+([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*)?([^[:space:];&|]*/)?deploys[[:space:]]+perf[[:space:]]+(gate|wait)([[:space:]]|$)' \
  && ! printf '%s' "$one" | grep -Eq '[;&|]' && exit 0

# Heavy only as a command of its own: at the start, or after && || ; | ( or a newline, past VAR=value, wrappers
# (env, time, nohup, sudo, caffeinate, xargs, corepack, npx -y, bash -c), shell words (then, do, !, {) and cd … &&.
# `grep tsc file` or `echo vitest` is not heavy.
wrap='((if|then|elif|else|while|until|do|!|[{])[[:space:]]+)*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*((env|time|nohup|sudo|caffeinate|nice|xargs|exec|command|setsid|stdbuf|timeout|corepack)([[:space:]]+(-[A-Za-z-]+|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|[0-9]+[smh]?))*[[:space:]]+)*'
heavy='(^|[;&|(]|bash[[:space:]]+-[a-z]*c[[:space:]]+["'"'"']?|sh[[:space:]]+-[a-z]*c[[:space:]]+["'"'"']?)[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*'"$wrap"
# A package manager's options before the script name (pnpm -r, yarn workspace web), so a monorepo's runs are recognised
# too. Options with a value (--filter web, --prefix web) are dropped with it further down.
pm='(npm|pnpm|yarn|bun)[[:space:]]+((workspace[[:space:]]+[^[:space:];&|]+|workspaces[[:space:]]+(foreach|run)|-[^[:space:];&|]+)[[:space:]]+)*'
pm="$pm"'(run[[:space:]]+(-[^[:space:];&|]+[[:space:]]+)*)?'
end='([[:space:]:;&|)}"'"'"']|$)'   # what may follow a script name
heavy="$heavy"'((uv|poetry|pipenv|pdm|hatch|rye)[[:space:]]+run[[:space:]]+|bundle[[:space:]]+exec[[:space:]]+|xcrun[[:space:]]+)?'
heavy="$heavy"'((npx([[:space:]]+(-y|--yes|--no-install))?|pnpm[[:space:]]+exec|pnpm[[:space:]]+dlx|bunx|yarn)[[:space:]]+|(\./)?node_modules/\.bin/)?'
pre="$heavy"
# Node's own test runner (node --test, tsx --test): --test among the options, before the first file.
nodetest='(node|tsx)([[:space:]]+((--(import|require|loader|env-file)|-r)[[:space:]]+[^-[:space:];&|][^[:space:];&|]*|-[^[:space:];&|]+))*[[:space:]]+--test([[:space:];&|)}]|$)'
heavy="$heavy"'(tsc|tsgo|vue-tsc|vitest|jest|eslint|playwright|vite[[:space:]]+build|turbo[[:space:]]+(run[[:space:]]+)?(build|test|lint|typecheck|type-check)|(astro|nuxt|ng|react-router)[[:space:]]+build|svelte-check|astro[[:space:]]+check|ng[[:space:]]+test|webpack([[:space:]]+(build|-c|--(mode|config|env))|[[:space:]]*($|[;&|)}]))|'"$nodetest"'|nx[[:space:]]+run-many|next[[:space:]]+build|xcodebuild|swift[[:space:]]+build|swift[[:space:]]+test|docker-compose[[:space:]]+build|docker[[:space:]]+(build'"$end"'|(buildx|builder)([[:space:]]+-[^[:space:];&|]+([[:space:]]+[^-[:space:];&|][^[:space:];&|]*)?)*[[:space:]]+(build|bake|b)'"$end"'|compose[[:space:]]+build|compose[[:space:]]+up[[:space:]]+.*--build)|\./build\.sh'
heavy="$heavy"'|cargo[[:space:]]+(build|test|check|clippy|nextest)|deno[[:space:]]+test|dotnet[[:space:]]+(build|test|publish)|mix[[:space:]]+test|rspec|python[0-9.]*[[:space:]]+-m[[:space:]]+(pytest|unittest|mypy|pyright|basedpyright)|flutter[[:space:]]+(build|test)|go[[:space:]]+(build|test|vet)|pytest|(mypy|(based)?pyright)'"$end"'|make([[:space:]]|$)|\./mvnw|\./gradlew|gradle[[:space:]]+(build|test)|mvn[[:space:]]+(package|test|install|verify)|npm[[:space:]]+(ci|i|install)([[:space:];&|)}]|$)|pnpm[[:space:]]+i([[:space:];&|)}]|$)|(pnpm|yarn|bun)[[:space:]]+install([[:space:];&|)}]|$)'
heavy="$heavy|$pm"'(verify|test|build|typecheck|type-check|lint|e2e)'"$end"'|npm[[:space:]]+t([[:space:];&|)}]|$)'
# Shell suites: scripts/precheck.sh, scripts/ci-local.sh, tests/all.sh, tests/<name>-tests.sh (four at once filled 14 cores).
heavy="$heavy"'|((ba|z)?sh[[:space:]]+)?([^[:space:];&|(]*/)?(scripts/(precheck|ci-local)|tests/(all|[A-Za-z0-9_-]+-tests))\.sh([[:space:]]|$)'
# More of your own: DEPLOYS_PERF_HEAVY_EXTRA (an ERE, e.g. "terraform[[:space:]]+apply|bazel") and one ERE per line in ~/.config/deploys/heavy.txt.
extra="${DEPLOYS_PERF_HEAVY_EXTRA:-}"
hf="${DEPLOYS_CONFIG:-$HOME/.config/deploys}/heavy.txt"
if [ -r "$hf" ]; then extra="$extra|$(grep -Ev '^[[:space:]]*(#|$)' "$hf" 2>/dev/null | paste -sd'|' -)"; fi
extra="${extra#|}"; extra="${extra%|}"
heavy="$heavy)"
xheavy=""; [ -z "$extra" ] || xheavy="$pre($extra)"
# Text in quotes is no command ('git commit -m "x; make it"'), except where a shell runs it (sh -c "…"). Quotes that
# hold $( ) or backticks stay: what is in them runs.
match="$one"
printf '%s' "$one" | grep -Eq '(^|[^A-Za-z0-9_])(ba|z|da)?sh[[:space:]]+-[a-z]*c([[:space:]]|$)|(^|[[:space:];&|(])eval[[:space:]]' \
  || match="$(printf '%s' "$one" | sed -E "s/\"([^\"\\\$\`]|\\\\.)*\"|'[^']*'/Q/g")"
# `pnpm --filter test dev` is `pnpm dev`: an option's value is no script name. -w takes one in npm only (in pnpm it means the
# workspace root). Your own patterns see the command as written.
# One loop for both, until nothing changes: dropping one pair can bring another next to the package manager.
pair="[[:space:]]+[^-[:space:];&|][^[:space:];&|]*/\\1/"
before='((^|[^A-Za-z0-9_-])'
after='([[:space:]]+(run|-[^[:space:];&|]+))*)[[:space:]]+'
drop_values() {
  printf '%s' "$1" | sed -E -e ':a' \
    -e "s/${before}(npm|pnpm|yarn|bun)${after}(--filter|--prefix|--workspace|--dir|--cwd|-C|-F)$pair" \
    -e "s/${before}npm${after}-w$pair" -e 'ta'
}
norm="$(drop_values "$match")"
is_heavy() {  # is_heavy <command without option values> <command as written>
  printf '%s' "$1" | grep -Eq "$heavy" || { [ -n "$xheavy" ] && printf '%s' "$2" | grep -Eq "$xheavy"; }
}
is_heavy "$norm" "$match" || exit 0

# lib/perf.sh: DEPLOYS_PERF_LIB, else next to the deploys on PATH (symlinks followed), else the app's copy.
lib="${DEPLOYS_PERF_LIB:-}"
if [ -z "$lib" ]; then
  d="$(command -v deploys 2>/dev/null)"
  while [ -n "$d" ] && [ -L "$d" ]; do t="$(readlink "$d")"; case "$t" in /*) d="$t" ;; *) d="$(dirname "$d")/$t" ;; esac; done
  [ -n "$d" ] && [ -f "$(dirname "$d")/lib/perf.sh" ] && lib="$(dirname "$d")/lib/perf.sh"
  for c in "$HOME/Applications/Deploy Center.app" "/Applications/Deploy Center.app"; do
    [ -n "$lib" ] || { [ -f "$c/Contents/Resources/lib/perf.sh" ] && lib="$c/Contents/Resources/lib/perf.sh"; }
  done
fi
[ -n "$lib" ] && [ -f "$lib" ] || exit 0

# A targeted run is light: vitest, jest or playwright on named test files (x.test.ts, x.spec.tsx) or one test name
# (-t, --testNamePattern, --grep), eslint on named source files, node --test on named test files, and nothing else heavy in the same command. It waits
# only while the Mac is red (perf wait --light): a single file costs about one core for seconds.
light=""
tgt='(^|[;&|(])[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*'"$wrap"'((npx([[:space:]]+(-y|--yes|--no-install))?|pnpm[[:space:]]+exec|bunx|yarn)[[:space:]]+|(\./)?node_modules/\.bin/)?'
one_file="$tgt"'(vitest([[:space:]]+run)?|jest|playwright[[:space:]]+test)[[:space:]]+([^;&|]*[[:space:]])?([^[:space:];&|]+\.(test|spec)\.[cm]?[jt]sx?|-t[[:space:]]|--testNamePattern|--grep)'
lint_files="$tgt"'eslint[[:space:]]+(-[^[:space:]]+[[:space:]]+)*[^[:space:];&|-][^[:space:];&|]*\.[cm]?[jt]sx?([[:space:]]+[^[:space:];&|]+\.[cm]?[jt]sx?)*[[:space:]]*($|[;&|])'
# node --test on named files. No glob: "node --test test/*.test.js" is the whole suite.
node_file="$tgt$nodetest"'([^;&|]*[[:space:]])?[^[:space:];&|*]+\.(test|spec)\.[cm]?[jt]sx?([[:space:]]|$)'
targeted() { printf '%s' "$1" | grep -Eq "$one_file" || printf '%s' "$1" | grep -Eq "$lint_files" || printf '%s' "$1" | grep -Eq "$node_file"; }
if targeted "$norm"; then
  # only when the command has no other heavy part: drop the targeted runs, one command at a time, and look again
  rest=""; rest_raw=""
  while IFS= read -r seg; do
    n="$(drop_values "$seg")"
    targeted "$n" || { rest="$rest;$n"; rest_raw="$rest_raw;$seg"; }
  done <<<"$(printf '%s' "$match" | tr '&|;' '\n\n\n')"
  is_heavy "$rest" "$rest_raw" || light="--light"
fi

# A full test run or a build starts a worker pool (about cores - 1 workers): perf wait --pool lets it start only when
# it fits under the cap on top of what runs, so two of them do not start side by side and overload the Mac.
if [ -z "$light" ] && printf '%s' "$norm" | grep -Eq "$tgt"'(vitest|jest|playwright[[:space:]]+test|next[[:space:]]+build|turbo([[:space:]]|$)|vite[[:space:]]+build|'"$nodetest"')|'"$pm"'(verify|test|build|e2e)'"$end"'|npm[[:space:]]+t([[:space:];&|)}]|$)'; then
  light="--pool"
fi

# A line for `deploys hook-stats` when hook-log.sh (integrations/hooks) is next to this hook or in this checkout.
hl=""
for c in "$(dirname "$0")/hook-log.sh" "$(dirname "$0")/../../hooks/hook-log.sh"; do [ -n "$hl" ] || { [ -f "$c" ] && hl="$c"; }; done
log() { [ -z "$hl" ] || ( . "$hl" && dc_hook_log perf-gate "$1" "$2" "$input" ) >/dev/null 2>&1 || true; }

# The wait stops at --max-wait (10 min), below the hook's own timeout (660 s); a hook that times out lets the command run.
t0="$(date +%s)"
out="$(/bin/bash "$lib" wait --max-wait "${DEPLOYS_PERF_MAX_WAIT:-10m}" $light 2>&1 1>/dev/null)"; rc=$?
if [ "$rc" = 75 ]; then
  printf '%s\n' "$out" | tail -n 1 >&2
  log blocked "the Mac stayed overloaded for the whole wait"
  exit 2
fi
w=$(( $(date +%s) - t0 ))
[ "$w" -lt 5 ] || log waited "held ${w} s until the Mac had room"
exit 0
