#!/bin/bash
# <xbar.title>Deploy Center</xbar.title>
# <xbar.version>v1.0</xbar.version>
# <xbar.desc>What waits to deploy, what builds and what failed, from the deploys CLI. Read-only: it deploys nothing.</xbar.desc>
# <xbar.dependencies>bash,jq,deploys</xbar.dependencies>
# <xbar.abouturl>https://deploycenter.app/docs/integrations/</xbar.abouturl>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideDisablePlugin>false</swiftbar.hideDisablePlugin>
#
# deploys.5m.sh — a menu-bar plugin for SwiftBar and xbar, for people who use the CLI without the Mac app (and for
# those who want the count in the menu bar next to it). The "5m" in the name is how often SwiftBar and xbar run it.
#
# The title is the count: "✗1 ⚙1 ⏳3" (failed, building, waiting; only the ones that are not 0), "✓" when nothing waits.
# The menu lists failed, building and waiting projects; a click shows the project in Deploy Center
# (deploycenter://select?project=…), its submenu opens the build log in the app or the site (deploys open).
#
# It reads `deploys status --json --no-github` (no GitHub calls) and `deploys changed --json` (what waits, without
# ignored and snoozed projects), the same as the Alfred filter. It never starts a build, a deploy or a rollback.
#
# Env: DEPLOYS       the CLI (default: the app bundle, then deploys on PATH)
#      DEPLOYS_LANG  "de" for German texts (default: from LANG)
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

case "${DEPLOYS_LANG:-${LC_ALL:-${LANG:-}}}" in de*) de=true ;; *) de=false ;; esac
t() { if $de; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

bin="${DEPLOYS:-}"
if [ -z "$bin" ]; then
  for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
    [ -x "$c" ] && { bin="$c"; break; }
  done
  [ -n "$bin" ] || bin="$(command -v deploys 2>/dev/null)"
fi
# One line in the menu bar and the reason below it: SwiftBar and xbar show whatever comes out, so a problem says so.
problem() { printf 'Deploys ?\n---\n%s\n%s | color=gray\n---\n%s | refresh=true\n' "$1" "$2" "$(t "Refresh" "Aktualisieren")"; exit 0; }
command -v jq >/dev/null 2>&1 || problem "$(t "jq is missing" "jq fehlt")" "brew install jq"
if [ -z "$bin" ] || ! command -v "$bin" >/dev/null 2>&1; then
  problem "$(t "deploys not found" "deploys nicht gefunden")" "$(t "Install Deploy Center, or set DEPLOYS in the plugin's environment" "Installiere Deploy Center oder setze DEPLOYS in der Umgebung des Plugins")"
fi

# Either command exits 1 when some project could not be read; the list it printed still counts.
src=0; out="$("$bin" status --json --no-github </dev/null 2>/dev/null)" || src=$?
# An empty list with a failed exit is "nothing could be read" (an expired token), not "all live".
jq -e --argjson rc "$src" 'type == "array" and (length > 0 or $rc == 0)' >/dev/null 2>&1 <<<"$out" \
  || problem "$(t "Could not read the projects" "Projekte konnten nicht gelesen werden")" "$(t "Run deploys status in a terminal to see why" "Starte deploys status im Terminal, um den Grund zu sehen")"
wrc=0; waiting="$("$bin" changed --json </dev/null 2>/dev/null)" || wrc=$?
# A failed exit leaves projects of unknown state out of the list: it is no proof that everything is live.
known=true; [ "$wrc" = 0 ] || known=false
jq -e 'type == "array"' >/dev/null 2>&1 <<<"$waiting" || { waiting='[]'; known=false; }

# The binary for the "Open the site" items: SwiftBar and xbar run it with param1..n, never through a shell.
jq -r --argjson waiting "$waiting" --argjson known "$known" --argjson de "$de" --arg bin "$bin" --argjson now "$(date +%s)" '
  def t(en; dee): if $de then dee else en end;
  # Only plain names reach a menu line or a parameter: "|" would start the line'"'"'s options.
  def plain: select((.name // "") | test("^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)?$")) | select((.platform // "") | test("^[a-z0-9-]+$"));
  # The phase the CLI gives decides (CRASHED, UNHEALTHY, ABANDONED and rejected are failed too); else the raw state.
  def failed: if (.phase | type) == "string" then .phase == "failed" else (.state // .lastState // "") | test("fail|error|crash|unhealthy|degraded|abandon|reject"; "i") end;
  def ref: "\(.platform):\(.name)";
  def link(kind): "deploycenter://\(kind)?project=\(ref | @uri)";
  def age: if . == null then "" else (($now - .) / 3600 | floor) as $h
    | if $h >= 48 then " · \($h / 24 | floor) " + t("d"; "T") elif $h >= 1 then " · \($h) h" else "" end end;
  ($waiting | map(plain | {key: ref, value: .}) | from_entries) as $w
  | map(plain) as $all
  | ($all | map(select(failed))) as $failed
  | ($all | map(select(.building and (failed | not)))) as $building
  | ($all | map(select((.building | not) and (failed | not) and (ref as $r | $w | has($r))))) as $wait
  # The title: only the counts that are not 0.
  | ([ (if ($failed | length) > 0 then "✗\($failed | length)" else empty end),
       (if ($building | length) > 0 then "⚙\($building | length)" else empty end),
       (if ($wait | length) > 0 then "⏳\($wait | length)" else empty end) ] | join(" ")) as $title
  | (if $title == "" then (if $known then "✓" else "Deploys" end) else $title end)
    + (if ($failed | length) > 0 then " | color=red" else "" end),
    "---",
    # Each project: a click shows it in the app; the submenu has the build log and the site.
    def item(sub): "\(.name) — \(sub) · \(.platform) | href=\(link("select"))",
      "--" + t("Build log in Deploy Center"; "Build-Log in Deploy Center") + " | href=\(link("log"))",
      "--" + t("Open the site"; "Website öffnen") + " | bash=\"\($bin)\" param1=open param2=\(ref) terminal=false";
    (if ($failed | length) > 0 then t("Failed"; "Fehlgeschlagen") + " | color=red size=12",
      ($failed | sort_by(.name) | .[] | item(t("newest deploy failed"; "neuester Deploy fehlgeschlagen"))) else empty end),
    (if ($building | length) > 0 then t("Building"; "Baut") + " | size=12",
      ($building | sort_by(.name) | .[] | item(t("building"; "baut"))) else empty end),
    (if ($wait | length) > 0 then t("Waiting"; "Wartet") + " | size=12",
      # The longest wait first.
      ($wait | sort_by($w[ref].oldestPendingAt // $now, .name) | .[]
        | ($w[ref]) as $x
        | item((if ($x.pendingCommits // null) != null
                 then "\($x.pendingCommits) " + (if $x.pendingCommits == 1 then t("commit"; "Commit") else t("commits"; "Commits") end)
                 else t("changes"; "Änderungen") end) + ($x.oldestPendingAt | age)))
     else empty end),
    (if ($failed + $building + $wait | length) == 0
      then (if $known then t("Everything is live"; "Alles ist live") else t("Waiting state unknown (deploys changed failed)"; "Wartestand unbekannt (deploys changed schlug fehl)") end) + " | color=gray"
      else empty end),
    "---",
    t("Open Deploy Center"; "Deploy Center öffnen") + " | bash=/usr/bin/open param1=-a param2=\"Deploy Center\" terminal=false",
    t("Refresh"; "Aktualisieren") + " | refresh=true"
' <<<"$out"
