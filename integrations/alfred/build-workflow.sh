#!/bin/bash
# integrations/alfred/build-workflow.sh — puts the Alfred filters into one DeployCenter.alfredworkflow (a zip with
# info.plist and the scripts): double-click it instead of building the workflow by hand.
#   integrations/alfred/build-workflow.sh [<out folder>]     default: build/alfred
# Needs zip. Nothing is installed or started.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="${1:-$here/../../build/alfred}"
command -v zip >/dev/null 2>&1 || { echo "build-workflow.sh: zip is missing" >&2; exit 1; }
version="$(tr -d '[:space:]' < "$here/../../VERSION")"
stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT

xml() { local s="${1//&/&amp;}"; s="${s//</&lt;}"; printf '%s' "${s//>/&gt;}"; }
str() { printf '<key>%s</key><string>%s</string>' "$1" "$(xml "$2")"; }
int() { printf '<key>%s</key><integer>%s</integer>' "$1" "$2"; }
yes_no() { printf '<key>%s</key><%s/>' "$1" "$2"; }
objects=""; connections=""
object() {  # object <uid> <type> <config XML>
  objects="$objects<dict>$(str uid "$1")$(str type "$2")$(int version 1)<key>config</key><dict>$3</dict></dict>
"
}
script_call() { echo "./$1 \"\$1\""; }
filter() {  # filter <uid> <keyword> <script> <title>
  object "$1" alfred.workflow.input.scriptfilter "$(str keyword "$2")$(str title "$4")$(str script "$(script_call "$3")")$(int type 0)$(int scriptargtype 1)$(int argumenttype 1)$(yes_no withspace true)$(yes_no alfredfiltersresults false)$(int queuemode 2)$(int queuedelaymode 0)$(int escaping 102)$(str runningsubtext "…")"
}
run() {  # run <uid> <script>
  object "$1" alfred.workflow.action.script "$(str script "$(script_call "$2")")$(int type 0)$(int scriptargtype 1)$(int escaping 102)$(int concurrently 0)"
}
link() {  # link <uid> <destination:modifier>...   modifiers: 0 none, 1048576 ⌘, 524288 ⌥, 262144 ⌃
  local from="$1" to list=""; shift
  for to in "$@"; do
    list="$list<dict>$(str destinationuid "${to%:*}")$(int modifiers "${to#*:}")$(str modifiersubtext "")$(yes_no vitoclose false)</dict>"
  done
  connections="$connections<key>$from</key><array>$list</array>
"
}

# The arguments are finished deploycenter:// and https:// URLs: not encoded again.
object OPENURL alfred.workflow.action.openurl "$(str url "{query}")$(str browser "")$(str spaces "")$(yes_no utf8 true)$(yes_no skipqueryencode true)$(yes_no skipvarencode true)"
object COPY alfred.workflow.output.clipboard "$(str clipboardtext "{query}")$(yes_no autopaste false)$(yes_no transient false)"
filter FILTER dc deploys-filter.sh "Deploy Center"
filter PLAN dcp deploys-plan.sh "What the next deploy costs"
filter ROLLBACK dcr deploys-rollback.sh "What a rollback would do"
filter COSTS dcc deploys-costs.sh "Costs this month"
filter TIMELINE dct deploys-timeline.sh "Timeline"
filter JOURNAL dcj deploys-journal.sh "Search the journal"
filter GUARD dcg deploys-guard.sh "Guard"
filter SITES dcs deploys-sites.sh "Site checks"
run SITE deploys-open.sh
run ERROR deploys-error.sh
run NOTES deploys-notes.sh
link FILTER OPENURL:0 SITE:1048576 ERROR:524288 NOTES:262144
link ERROR COPY:0
link NOTES COPY:0
for f in PLAN ROLLBACK COSTS TIMELINE JOURNAL SITES; do link "$f" OPENURL:0; done

{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
  echo '<plist version="1.0"><dict>'
  str bundleid app.deploycenter.alfred; str name "Deploy Center"; str version "$version"; str createdby "Deploy Center"
  str webaddress "https://deploycenter.app"
  str description "What builds, failed and waits. Read-only: nothing is deployed."
  str readme "dc, dcp, dcr, dcc, dct, dcj, dcg, dcs. See integrations/alfred/README.md. Set DEPLOYS in the workflow variables if deploys is elsewhere."
  printf '\n<key>objects</key><array>\n%s</array>\n' "$objects"
  printf '<key>connections</key><dict>\n%s</dict>\n' "$connections"
  echo '<key>uidata</key><dict/>'
  echo '</dict></plist>'
} > "$stage/info.plist"

cp "$here/find-cli.sh" "$here"/deploys-*.sh "$stage/"
chmod +x "$stage"/deploys-*.sh
mkdir -p "$out"
file="$(cd "$out" && pwd)/DeployCenter.alfredworkflow"
rm -f "$file"
(cd "$stage" && zip -q -X "$file" info.plist ./*.sh)
echo "$file"
