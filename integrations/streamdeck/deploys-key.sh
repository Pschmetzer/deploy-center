#!/bin/bash
# deploys-key.sh — the text for an Elgato Stream Deck key (or any button that shows a command's output).
#
#   integrations/streamdeck/deploys-key.sh failed     "✗2", or "✓" when nothing failed
#   integrations/streamdeck/deploys-key.sh building   "⚙1", or "–"
#   integrations/streamdeck/deploys-key.sh waiting    "⏳3", or "✓"
#   integrations/streamdeck/deploys-key.sh all        the whole segment (✗1 ⚙1 ⏳3), or "✓"
#   integrations/streamdeck/deploys-key.sh open       opens Deploy Center (deploycenter://), prints nothing
#
# The counts come from the cache of integrations/prompt/deploys-prompt.sh, which refreshes in the background:
# a key never waits for the network. It reads and opens; it deploys nothing. A deploy always needs a click in the
# app or a command with --yes, never a key.
#
# Env: DEPLOYS_PROMPT_DIR, DEPLOYS_PROMPT_TTL, DEPLOYS as for deploys-prompt.sh.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
what="${1:-all}"
case "$what" in
  open)
    if command -v open >/dev/null 2>&1; then open "deploycenter://" >/dev/null 2>&1 || true
    elif command -v xdg-open >/dev/null 2>&1; then xdg-open "deploycenter://" >/dev/null 2>&1 || true; fi
    exit 0 ;;
  failed|building|waiting|all) ;;
  -h|--help) sed -n '2,/^set /p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "deploys-key: failed, building, waiting, all or open" >&2; exit 2 ;;
esac
# A prompt script that fails says nothing: "?" (unknown), not "✓" (all fine).
if seg="$("$here/../prompt/deploys-prompt.sh" 2>/dev/null)"; then known=1; else seg=""; known=""; fi
if [ -z "$known" ]; then printf '?\n'; exit 0; fi
if [ "$what" = all ]; then printf '%s\n' "${seg:-✓}"; exit 0; fi
case "$what" in failed) sym="✗" ;; building) sym="⚙" ;; waiting) sym="⏳" ;; esac
# The segment holds "✗1 ⚙1 ⏳3"; a count that is 0 is left out.
part=""
for w in $seg; do case "$w" in "$sym"*) part="$w" ;; esac; done
if [ -n "$part" ]; then printf '%s\n' "$part"
elif [ "$what" = building ]; then printf '–\n'
else printf '✓\n'; fi
