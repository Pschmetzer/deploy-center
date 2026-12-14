# Ideen, Runde 40

Aus dem Code gelesen (Stand nach Runde 39): `integrations/`. Alle Flags, die MCP, Raycast und VS Code an `deploys`
geben, gibt es; Action-Umfang und MCP-Sperren sind in Ordnung. Nichts davon startet einen Build, Deploy oder
Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

## claude-code

- [Bug|S] integrations/claude-code/scripts/before-deploy.sh, deploys-call.sh — `deploys deploy web --preview` wird als „Deploy in Produktion“ gefragt und meldet ein geschlossenes Deploy-Fenster, das die CLI für Vorschauen gar nicht prüft → `--preview` erkennen, „a preview deploy“, kein Fenster. Status: PR.
- [Bug|S] integrations/claude-code/scripts/after-push.sh — `git push -o ci.skip origin main` hält `ci.skip` für den Refspec, der Hinweis bleibt aus → den Wert von `-o`, `--push-option`, `--repo`, `--receive-pack`, `--exec` überspringen. Status: PR.
- [Doku|S] integrations/claude-code/README.md, README.de.md — die Suchreihenfolge nennt PATH vor der App; der Code nimmt die App zuerst → richtigstellen. Status: PR.

## Menüs und Leisten

- [Bug|S] integrations/rofi/deploys-rofi.sh — „Warum nicht live?“: jede weitere Zeile von `deploys why` wird eine Menüzeile ohne Ziel → in eine Zeile fassen (` · `). Status: PR.
- [Bug|S] integrations/fzf/deploys-fzf.sh — `--help` druckt `set -uo pipefail` mit → bis vor die erste `set`-Zeile. Status: PR.
- [UX|S] integrations/fzf/deploys-fzf.sh — „4 commit(s) waiting“ → Einzahl und Mehrzahl. Status: PR.
- [UX|S] integrations/prompt/deploys-prompt.sh — Waybar/genmon: „1 warten“, „3 baut“ → „1 wartet“, „3 bauen“. Status: PR.
- [UX|S] integrations/emacs/deploy-center.el — „%d commit(s) waiting“ wie in fzf. Status: PR (Runde 42).

## action und mcp

- [UX|S] integrations/action/action.yml — „1 commit(s) waiting“, „1 project(s) with commits“ → Einzahl und Mehrzahl. Status: PR.
- [Doku|S] integrations/action/examples/deploy-on-marker.yml, pr-plan-comment.yml — Kommentar sagt „@main ist nur hier, weil …“, die Zeile darunter pinnt längst einen Tag → Kommentar weg. Status: PR.
- [UX|S] integrations/mcp/server.mjs — „CLI nicht gefunden“ nennt `~/Applications` nicht und sagt nicht, dass `DEPLOYS` hier nicht gilt (nur `DEPLOYS_BIN`) → beides sagen. Status: PR.
