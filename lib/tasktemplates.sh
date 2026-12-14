# shellcheck shell=bash
# lib/tasktemplates.sh — ready-made prompt blocks for `deploys tasks` (the Daily Tasks of the app), to add with one
# command or one click instead of writing each prompt yourself:
#
#   deploys tasks templates [--lang en|de] [--json]   the templates: id, name, the start of the prompt
#   deploys tasks template add <id>... [--all] [--lang en|de]   copy them into tasks.json as blocks of your own (edit them as you like)
#
# A template that is in tasks.json already (same name and text) is left out; an id that another block has gets "-2".
# Adding writes tasks.json only; nothing is sent (a task that uses the block goes out by its schedule or `tasks run --yes`).
# German texts when the system speaks German (tasks_de), or as --lang says (the app passes its own language). Sourced by lib/x-tasks.sh; uses tasks_de, tasks_conf,
# tasks_write, tasks_locked, require_write, table, die, json.

TASKTPL_LANG=""
tasktpl_de() { case "$TASKTPL_LANG" in de) return 0 ;; en) return 1 ;; esac; tasks_de; }
tasktpl_all() {
  if tasktpl_de; then
    jq -n '[
      {id:"deps", name:"Abhängigkeiten aktualisieren", text:"Bring die Abhängigkeiten auf den neuesten Stand, eine Gruppe pro Pull Request (erst Patch und Minor, Major einzeln). Lies die Änderungshinweise jeder Major-Version, pass den Code an, lass die Tests laufen. Lockfiles mitschicken; nichts aktualisieren, was der Build nicht verträgt."},
      {id:"flaky", name:"Wackelige Tests reparieren", text:"Such Tests, die mal grün und mal rot sind (Zeit, Reihenfolge, Netz, Zufall, geteilter Zustand, Rennen). Mach jeden zuverlässig, indem du die Ursache behebst; nie einen Test abschalten oder mit Wiederholungen überdecken."},
      {id:"docs-drift", name:"Doku dem Code angleichen", text:"Vergleiche README, Doku und Hilfetexte mit dem Code: Befehle, Optionen, Einstellungen, Beispiele, Screenshots-Beschreibungen. Was nicht mehr stimmt, passt du an den Code an; Fehlendes ergänzt du knapp."},
      {id:"changelog", name:"Changelog nachtragen", text:"Lies die Commits und gemergten Pull Requests seit dem letzten Eintrag im Changelog. Trag jede Änderung nach, die Nutzer bemerken, in deren Worten (was ist neu, was ist behoben), eine Zeile pro Änderung."},
      {id:"security", name:"Sicherheit prüfen", text:"Prüf das Repo auf Sicherheitslücken: Geheimnisse im Code oder in Logs, Eingaben ohne Prüfung, Pfade, Shell- und SQL-Injection, unsichere Standardwerte, veraltete Pakete mit bekannten Lücken. Beheb jeden echten Fund mit einem Test; Theorie ohne Angriffsweg nur notieren."},
      {id:"perf", name:"Schneller machen", text:"Such die langsamsten Stellen: unnötige Schleifen, doppelte Abfragen, große Downloads, blockierende Aufrufe, fehlendes Caching, langsame Tests. Miss vorher und nachher und schreib die Zahlen in den Pull Request."},
      {id:"a11y", name:"Barrierefreiheit", text:"Prüf die Oberfläche auf Barrierefreiheit: Bedienung nur mit Tastatur, Screenreader-Beschriftungen, Kontrast, Fokus, große Schrift, Bewegung reduzieren. Beheb jeden Fund und beschreib im Pull Request, wie man ihn prüft."},
      {id:"dead-code", name:"Toten Code entfernen", text:"Such Code, Dateien, Einstellungen und Abhängigkeiten, die nichts mehr benutzt. Belege jeden Fund (keine Aufrufer, kein Import, kein Eintrag in Konfiguration oder Doku) und entfern ihn; im Zweifel stehen lassen."},
      {id:"i18n", name:"Übersetzungen vervollständigen", text:"Such sichtbare Texte, die nur in einer Sprache vorliegen oder deren Übersetzungen nicht mehr zum Original passen. Ergänze und korrigiere sie in derselben Tonlage; Platzhalter und Mehrzahlformen müssen in jeder Sprache stimmen."},
      {id:"ci", name:"CI grün halten", text:"Schau dir die letzten CI-Läufe an. Behebe, was rot ist oder Warnungen wirft, an der Ursache (nicht durch Abschalten von Prüfungen), und mach langsame Schritte schneller, wo es ohne Abstriche geht."}]'
  else
    jq -n '[
      {id:"deps", name:"Update dependencies", text:"Bring the dependencies up to date, one group per pull request (patch and minor first, each major on its own). Read the release notes of each major version, adapt the code, run the tests. Include the lockfiles; leave out what the build does not take."},
      {id:"flaky", name:"Fix flaky tests", text:"Find tests that pass and fail at random (time, order, network, randomness, shared state, races). Make each one reliable by fixing the cause; never switch a test off or hide it behind retries."},
      {id:"docs-drift", name:"Docs follow the code", text:"Compare the README, the docs and the help texts with the code: commands, options, settings, examples, screenshot captions. Change what is out of date to match the code; add what is missing, briefly."},
      {id:"changelog", name:"Catch up the changelog", text:"Read the commits and merged pull requests since the last changelog entry. Add every change a user would notice, in their words (what is new, what is fixed), one line per change."},
      {id:"security", name:"Security review", text:"Check the repo for security holes: secrets in code or logs, unchecked input, paths, shell and SQL injection, unsafe defaults, outdated packages with known holes. Fix each real finding with a test; only note theory without a way to attack."},
      {id:"perf", name:"Make it faster", text:"Find the slowest parts: needless loops, repeated queries, big downloads, blocking calls, missing caches, slow tests. Measure before and after and put the numbers in the pull request."},
      {id:"a11y", name:"Accessibility", text:"Check the interface for accessibility: keyboard only, screen reader labels, contrast, focus, large text, reduced motion. Fix each finding and say in the pull request how to check it."},
      {id:"dead-code", name:"Remove dead code", text:"Find code, files, settings and dependencies that nothing uses any more. Prove each one (no callers, no import, no entry in config or docs) and remove it; when in doubt, leave it."},
      {id:"i18n", name:"Complete the translations", text:"Find visible texts that exist in one language only, or whose translation no longer matches the original. Add and correct them in the same tone; placeholders and plurals must be right in every language."},
      {id:"ci", name:"Keep CI green", text:"Look at the latest CI runs. Fix what is red or warns at its cause (never by switching a check off), and make slow steps faster where that costs nothing."}]'
  fi
}

tasktpl_lang() {  # tasktpl_lang <value>: sets TASKTPL_LANG or dies
  case "${1:-}" in en|de) TASKTPL_LANG="$1" ;; *) die_usage "--lang takes en or de" ;; esac
}

tasktpl_list() {
  local all
  while [ "$#" -gt 0 ]; do case "$1" in --lang) tasktpl_lang "${2:-}"; shift ;; *) die_usage "Usage: deploys tasks templates [--lang en|de] [--json]" ;; esac; shift; done
  all="$(tasktpl_all)"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$all"; return 0; fi
  printf '%s\n' "$all" | jq -r '.[] | "\(.id)\t\(.name)\t\(.text | .[0:60])…"' | table
  echo "Add one as a block of your own: deploys tasks template add <id> (or --all)"
}

# tasktpl_add_json <ids JSON> <tasks.json>: the tasks.json with those templates as blocks, and what happened, as
# {conf, added:[ids], skipped:[ids]}. Pure (no file).
tasktpl_add_json() {
  jq -c --argjson want "$1" --argjson t "$(tasktpl_all)" '
    . as $c | reduce ($want[]) as $w ({conf:$c, added:[], skipped:[]};
      ($t[] | select(.id == $w)) as $tpl
      | if ([.conf.blocks[] | select(.name == $tpl.name and .text == $tpl.text)] | length) > 0 then .skipped += [$w]
        else ([.conf.blocks[].id]) as $ids
          | (if ($ids | index($tpl.id)) == null then $tpl.id
             else [range(2; 100) | "\($tpl.id)-\(.)" | select(. as $x | $ids | index($x) | not)][0] end) as $id
          | .conf.blocks += [$tpl + {id:$id}] | .added += [$id] end)' <<<"$2"
}

tasktpl_add() {
  local ids=() all=0 want known bad r
  while [ "$#" -gt 0 ]; do
    case "$1" in --all) all=1 ;; --lang) tasktpl_lang "${2:-}"; shift ;; -*) die_usage "Usage: deploys tasks template add <id>... | --all [--lang en|de]" ;; *) ids+=("$1") ;; esac
    shift
  done
  known="$(tasktpl_all | jq -c 'map(.id)')"
  if [ "$all" = 1 ]; then want="$known"
  else
    [ "${#ids[@]}" -gt 0 ] || die_usage "Usage: deploys tasks template add <id>... | --all (the list: deploys tasks templates)"
    want="$(printf '%s\n' "${ids[@]}" | jq -Rsc 'split("\n") | map(select(length > 0)) | unique')"
  fi
  bad="$(jq -r --argjson k "$known" 'map(select(. as $x | $k | index($x) | not)) | join(", ")' <<<"$want")"
  [ -z "$bad" ] || die "No template $bad. The list: deploys tasks templates"
  require_write "tasks template add"
  tasks_locked
  r="$(tasktpl_add_json "$want" "$(tasks_conf)")" || die "Could not read tasks.json"
  if [ "$(jq '.added | length' <<<"$r")" -gt 0 ]; then jq '.conf' <<<"$r" | tasks_write; fi
  if [ "${json:-0}" = 1 ]; then jq -c '{added, skipped}' <<<"$r"; return 0; fi
  jq -r '(if (.added | length) > 0 then "Added as blocks: \(.added | join(", ")). Use them in a task: deploys tasks add <owner/repo> --blocks \(.added | join(","))" else empty end),
    (if (.skipped | length) > 0 then "Already there: \(.skipped | join(", "))" else empty end)' <<<"$r"
}

# Ready-made presets: a set of templates with a schedule and a model, for `deploys tasks add <repo> --preset <id>` and the
# app's Daily Tasks window (which runs presets daily, so it takes the title without the days). days: 1 (Monday) to 7.
tasktpl_presets_all() {
  local de=0; ! tasktpl_de || de=1
  jq -nc --argjson de "$de" '[
    {id:"maintenance", title:(if $de == 1 then "Wartung" else "Maintenance" end), name:(if $de == 1 then "Wartung (montags)" else "Maintenance (Mondays)" end), blocks:["deps","dead-code","docs-drift"], model:"sonnet", every:"weekly", at:"03:00", days:[1]},
    {id:"quality", title:(if $de == 1 then "Qualität" else "Quality" end), name:(if $de == 1 then "Qualität (täglich)" else "Quality (daily)" end), blocks:["flaky","ci"], model:"sonnet", every:"daily", at:"02:00", days:[1,2,3,4,5,6,7]},
    {id:"release-prep", title:(if $de == 1 then "Release vorbereiten" else "Release prep" end), name:(if $de == 1 then "Release vorbereiten (freitags)" else "Release prep (Fridays)" end), blocks:["changelog","docs-drift","i18n"], model:"haiku", every:"weekly", at:"01:00", days:[5]},
    {id:"hardening", title:(if $de == 1 then "Härten" else "Hardening" end), name:(if $de == 1 then "Härten (mittwochs)" else "Hardening (Wednesdays)" end), blocks:["security","perf","a11y"], model:"opus", every:"weekly", at:"02:30", days:[3]}]'
}

# tasktpl_preset_get <id>: one preset, or nothing.
tasktpl_preset_get() { tasktpl_presets_all | jq -c --arg id "$1" '.[] | select(.id == $id)'; }

tasktpl_presets_list() {
  local p
  while [ "$#" -gt 0 ]; do case "$1" in --lang) tasktpl_lang "${2:-}"; shift ;; *) die_usage "Usage: deploys tasks presets [--lang en|de] [--json]" ;; esac; shift; done
  # With the templates' texts, so the app needs one call.
  p="$(tasktpl_presets_all | jq -c --argjson t "$(tasktpl_all)" 'map(. as $p | . + {templates:[$p.blocks[] as $b | $t[] | select(.id == $b)]})')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$p"; return 0; fi
  jq -r '.[] | "\(.id)\t\(.name)\t\(.blocks | join(","))\t\(.model)\t\(.every) \(.at)"' <<<"$p" | table
  echo "Add one to a repo: deploys tasks add <owner/repo> --preset <id> (its templates become blocks of your own)"
}

# tasktpl_ids_in <tasks.json> <template ids JSON>: the ids of the blocks that hold those templates (same name and text),
# comma-separated, in the order given.
tasktpl_ids_in() {
  jq -r --argjson want "$2" --argjson t "$(tasktpl_all)" '. as $c | [$want[] as $w | ($t[] | select(.id == $w)) as $tpl
    | ([$c.blocks[] | select(.name == $tpl.name and .text == $tpl.text)][0].id // empty)] | join(",")' <<<"$1"
}
