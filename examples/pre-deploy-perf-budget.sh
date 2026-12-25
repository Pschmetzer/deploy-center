#!/bin/bash
# A template: stop a production start when the preview's Lighthouse scores are under your budget. It is a pre-deploy
# hook, so a missed budget stops that start (exit 1). Copy it to ~/.config/deploys/hooks.d/pre-deploy-perf-budget
# (chmod 700). Needs the lighthouse CLI (npm i -g lighthouse), Chrome and jq.
#   PERF_URL          the address to measure, such as your staging or preview branch's (required)
#   PERF_PROJECTS     space separated projects this applies to (default: every project; one PERF_URL is one site,
#                     so name the project it belongs to)
#   PERF_MIN_SCORE    lowest performance score, 0..100 (default 80)
#   PERF_MIN_A11Y     lowest accessibility score, 0..100 (default 90)
# It measures what PERF_URL serves at that moment; it cannot tell whether that is the commit about to be deployed.
# One run of a lab figure moves by a few points: leave room. When nothing can be measured, the start is refused.
set -u
[ "${DEPLOYS_TARGET:-production}" = production ] || exit 0
if [ -n "${PERF_PROJECTS:-}" ]; then case " $PERF_PROJECTS " in *" ${DEPLOYS_PROJECT:-} "*) ;; *) exit 0 ;; esac; fi
refuse() { echo "perf-budget: $*: start refused" >&2; exit 1; }
url="${PERF_URL:-}"; min="${PERF_MIN_SCORE:-80}"; a11y="${PERF_MIN_A11Y:-90}"
case "$url" in https://?*|http://?*) ;; *) refuse "PERF_URL is not set to an http(s) address" ;; esac
case "$min$a11y" in *[!0-9]*) refuse "PERF_MIN_SCORE and PERF_MIN_A11Y take whole numbers" ;; esac
command -v lighthouse >/dev/null 2>&1 || refuse "lighthouse is not installed (npm i -g lighthouse)"
command -v jq >/dev/null 2>&1 || refuse "jq is not installed"
report="$(lighthouse "$url" --quiet --output=json --output-path=stdout --only-categories=performance,accessibility \
  --no-enable-error-reporting --chrome-flags=--headless=new </dev/null 2>/dev/null)" || refuse "lighthouse could not measure $url"
scores="$(printf '%s' "$report" | jq -r 'select((.runtimeError.code // null) == null) | .categories
  | [.performance.score, .accessibility.score] | select(all(. != null)) | map(. * 100 | round) | join(" ")' 2>/dev/null)"
[ -n "$scores" ] || refuse "lighthouse gave no scores for $url"
perf="${scores% *}"; acc="${scores#* }"
[ "$perf" -ge "$min" ] || refuse "performance $perf is under $min"
[ "$acc" -ge "$a11y" ] || refuse "accessibility $acc is under $a11y"
echo "perf-budget: performance $perf (min $min), accessibility $acc (min $a11y)" >&2
