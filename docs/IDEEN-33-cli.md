# Deploy Center – Ideen, Runde 33 (CLI, MCP, Integrationen)

Zwölf Ideen für `deploys`, den MCP-Server und die Integrationen. „Beleg“ nennt die Suche, die zeigt, dass es das noch nicht gibt
(Stand `origin/main` nach 0.17.1). Nichts davon startet einen Build, Deploy oder Rollback.
Status: **PR** = umgesetzt, **offen** = noch nicht.

## Kommandozeile

1. `deploys window next [--json]`: wann schließt (oder öffnet) das Deploy-Fenster das nächste Mal. Beleg: `deploys window --help` kennt nur jetzt und `test`; die Rechnung steckt nur in `lib/x-handover.sh`. Status: PR (`feat/cli33-window-next`).
2. `deploys history <p> --failed`: nur die fehlgeschlagenen Deploys. Beleg: `deploys history --help` kennt nur `[n]` und `--json`. Status: PR (`feat/cli33-history-failed`).
3. `deploys logs <p> --grep <text>`: nur die Zeilen des Logs, die passen. Beleg: `--grep` gibt es nur bei `timeline` (`grep -rn -- --grep deploys lib/`). Status: PR (`feat/cli33-logs-grep`).
4. `deploys open <p> --repo`: die Seite des Repositories statt der Website. Beleg: `deploys open --help` kennt nur `--dashboard` und `--print`. Status: PR (`feat/cli33-open-repo`).
5. `deploys list --repo <owner/repo>`: welche Projekte aus diesem Repo deployen. Beleg: `deploys list --help` filtert nur nach Plattform und auto/manuell. Status: PR (`feat/cli33-list-repo`).
6. `deploys outages --open`: nur die Ausfälle, die noch dauern. Beleg: `deploys outages` kennt `--days --project --limit --csv --json`. Status: PR (`feat/cli33-outages-open`).

## MCP-Server

7. Werkzeug `deploys_waiting`: alles Gemergte, das noch nicht live ist, als ein Bericht. Beleg: `deploys waiting` hat kein Werkzeug (`grep deploys_waiting integrations/mcp/server.mjs`: nichts). Status: PR (`feat/cli33-mcp-waiting`).
8. Werkzeug `deploys_env_check`: welche Variablen der wartende Code liest, die der Produktion fehlen. Beleg: nur `deploys_env_diff`, kein `env_check` in `server.mjs`. Status: PR (`feat/cli33-mcp-env-check`).
9. Werkzeug `deploys_failing`: was gerade scheitert, ohne Netz. Beleg: kein `deploys_failing` in `server.mjs`. Status: PR (`feat/cli33-mcp-failing`).
10. Werkzeug `deploys_outages`: die Ausfälle mit Anfang, Ende und Dauer. Beleg: nur `deploys_recovery` (Zeiten je Projekt), kein `outages` in `server.mjs`. Status: PR (`feat/cli33-mcp-outages-tool`).
11. Werkzeug `deploys_window`: jetzt offen oder zu, und der nächste Wechsel. Beleg: nur `deploys_window_test` (ein gefragter Zeitpunkt). Status: PR (`feat/cli33-mcp-window-tool`).

12. Werkzeug `deploys_flaky`: Projekte, deren Builds scheitern und kurz darauf wieder gehen. Beleg: kein `deploys_flaky` in `server.mjs` (Raycast hat schon „Waiting Deploys“ und „Deploy Status“, daher hier kein Raycast-Befehl). Status: PR (`feat/cli33-mcp-flaky2`).

## Zweite Runde: Feinschliff, Fehler, Lücken

13. `deploys calendar --help` (ebenso `changelog`, `checklist`, `lint`, `whatsnew`) sagt „No help for“. Beleg: Schleife über `deploys more --json`, je `--help`. Status: PR (`fix/cli33-help-extras`).
14. Tab-Vervollständigung bietet für `history` die Schalter `--days --limit` an, die es nicht gibt, und kennt `--failed`, `--grep`, `--repo`, `--open` nicht. Beleg: `lib/completion.sh`, `flags_table`. Status: PR (`fix/cli33-completion`).
15. `deploys window nxt` (Tippfehler) zeigt still den Stand von jetzt, Exit 0. Beleg: `./deploys window nxt`. Status: PR (`fix/cli33-window-typo`).
16. Tab-Vervollständigung kennt nach `window` die Wörter `next` und `test` nicht. Beleg: `subs_table` in `lib/completion.sh`. Status: PR (`fix/cli33-completion`).
17. MCP `deploys_history`: Parameter `failed`. Beleg: Schema kennt nur `project` und `count`. Status: PR (`feat/cli33-mcp-history-param`).
18. MCP `deploys_logs`: Parameter `grep`. Beleg: Schema ohne `grep`. Status: PR (`feat/cli33-mcp-logs-param`).
19. MCP `deploys_list`: Filter `repo`. Beleg: `FILTER_PROPS` kennt `platform`, `query`, `limit`. Status: PR (`feat/cli33-mcp-list-param`).
20. `docs/CLI.de.md` nennt die Auswertungen des Journals nicht (`besttime`, `buildtimes`, `slo`, `trend` …). Status: PR (`docs/cli33-de-1`).
21. `docs/CLI.de.md` nennt die Befehle rund um diesen Mac nicht (`disk`, `clean`, `repos`, `perf`, `control`, `speed` …). Status: PR (`docs/cli33-de-2`).
22. `docs/CLI.de.md` nennt die Befehle rund um Claude, Plan und Einrichtung nicht (`ai`, `scan`, `check`, `nightly`, `tasks`, `jobs` …). Status: PR (`docs/cli33-de-3`).
