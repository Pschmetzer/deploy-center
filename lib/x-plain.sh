# shellcheck shell=bash
# lib/x-plain.sh — `deploys plain`: how things stand in short sentences without technical words, and the one thing to do next.
#
#   deploys plain [--lang en|de] [--json]
#
# The same facts as `deploys now`: what waits and what failed. German when the language of the shell is German (LANG), unless
# --lang says otherwise. What could not be read is said, never taken for "all fine". Exit 1 then. Starts nothing.
# Sourced by deploys; uses SELF, die, die_usage, json.
# x-command: plain | how things stand in short plain sentences, with the one thing to do next (English or German) | deploys plain [--lang en|de] [--json]

# plain_from <en|de>: stdin is `deploys now --json`; {lines, next: {text, command}}.
plain_from() {
  jq -c --arg l "$1" 'def t($en; $de): if $l == "de" then $de else $en end;
    def names: (.[0:3] | join(", ")) + (if length > 3 then t(" and more"; " und weitere") else "" end);
    .waiting as $w | .failing as $f | ((.complete | not) or ($f.known | not)) as $unsure
    | {lines: [
        (if $f.known and $f.projects > 0 then (if $f.projects == 1 then t("1 page could not be updated: \($f.names | names)."; "1 Seite konnte nicht aktualisiert werden: \($f.names | names).")
           else t("\($f.projects) pages could not be updated: \($f.names | names)."; "\($f.projects) Seiten konnten nicht aktualisiert werden: \($f.names | names).") end),
           t("Visitors still see the old version."; "Besucher sehen dort noch den alten Stand.") else empty end),
        (if $w.projects > 0 then (if $w.projects == 1 then t("1 page has new changes that are not online yet: \($w.names | names)."; "1 Seite hat neue Änderungen, die noch nicht online sind: \($w.names | names).")
           else t("\($w.projects) pages have new changes that are not online yet: \($w.names | names)."; "\($w.projects) Seiten haben neue Änderungen, die noch nicht online sind: \($w.names | names).") end)
         elif $unsure then empty else t("Everything new is online."; "Alles Neue ist online.") end),
        (if $unsure then t("Not everything could be checked."; "Nicht alles konnte geprüft werden.") else empty end)],
       next: (if $f.known and $f.projects > 0 then {text: t("Next: look at what went wrong."; "Als Nächstes: nachsehen, was schiefging."), command: (if $f.names[0] | contains("#") then "deploys failing" else "deploys why \($f.names[0])" end)}   # "#": a pull request that did not merge
         elif $unsure then {text: t("Next: check the connections."; "Als Nächstes: die Verbindungen prüfen."), command: "deploys doctor --text"}
         elif $w.projects > 0 then {text: t("Next: look at the list, then put it online."; "Als Nächstes: die Liste ansehen, dann online stellen."), command: "deploys deploy-changed"}
         else null end)}'
}

x_plain_main() {
  local lang="" n out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --lang) case "${2:-}" in en|de) lang="$2" ;; *) die_usage "--lang takes en or de" ;; esac; shift ;;
      *) die_usage "Usage: deploys plain [--lang en|de] [--json]" ;;
    esac
    shift
  done
  [ -n "$lang" ] || case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in de|de_*|de.*|de@*) lang=de ;; *) lang=en ;; esac
  n="$("$SELF" now --json </dev/null 2>/dev/null)" || true
  jq -e '(.waiting | type) == "object" and (.failing | type) == "object"' <<<"${n:-x}" >/dev/null 2>&1 || die "The state could not be read (deploys now)."
  out="$(plain_from "$lang" <<<"$n")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else jq -r '.lines[], (if .next then "\(.next.text) (\(.next.command))" else empty end)' <<<"$out"; fi
  jq -e '.complete and .failing.known' <<<"$n" >/dev/null || return 1
}
