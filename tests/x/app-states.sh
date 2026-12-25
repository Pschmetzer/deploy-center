#!/bin/bash
# Every state providers/vercel.sh and providers/render.sh know must be known to the Mac app as well: one that ends a deploy
# has a case in Store.ended (else the row runs for 12 hours), one that does not is in DeployState.known. Reads the sources.
# Run: bash tests/x/app-states.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
ended="$(awk '/private func ended\(/{p=1} p{print} p && /^    }$/{exit}' app/Store.swift)"
known="$(awk '/static let known:/{p=1} p{print} p && /\]/{exit}' app/DeployState.swift)"
expect "the two Swift places are found" "$(grep -c 'case (' <<<"$ended" | awk '{ print ($1 > 5) }'),$(grep -c '"queued"' <<<"$known")" "1,1"
missing_of() {  # <platform> <jq with the phase function> <its name>: "state(phase)" of what the app does not know
  local s ph low; grep -Eo '== "[A-Za-z_]+"' <<<"$2" | tr -d '="' | tr -d ' ' | sort -u | while IFS= read -r s; do
    ph="$(jq -nr --arg s "$s" "$2"' $s | '"$3"' // empty')"; [ -n "$ph" ] || continue
    low="$(printf '%s' "$s" | tr 'A-Z' 'a-z')"
    if [ "$ph" = queued ] || [ "$ph" = building ]; then grep -qF "\"$low\"" <<<"$known" || echo "$low($ph)"
    else grep -qF "(.$1, \"$low\")" <<<"$ended" || echo "$low($ph)"; fi
  done
}
v="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; printf "%s" "$VERCEL_PHASE"')"
r="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; printf "%s" "$RENDER_PHASE"')"
expect "the state tables of the providers are found" "$([ -n "$v" ] && [ -n "$r" ] && echo yes)" yes
expect "Vercel: the app knows every state" "$(missing_of vercel "$v" vphase | paste -sd' ' -)" ""
expect "Render: the app knows every state" "$(missing_of render "$r" rphase | paste -sd' ' -)" ""
expect "a state nobody taught the app is found" "$(missing_of render 'def rphase: if . == "exploded" then "failed" elif . == "napping" then "building" else null end;' rphase | paste -sd' ' -)" "exploded(failed) napping(building)"
echo
[ "$fails" = 0 ] && echo "All state contract tests passed." || { echo "$fails failed."; exit 1; }
