# Deploy Center – Ideen, Runde 17 (Infrastruktur: Build, Test, CI)

Ideen für Build, Tests und CI, die in keiner anderen `IDEEN-*.md` stehen. Nichts davon startet einen Build, Deploy oder Rollback.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde.

## Regeln, die nicht still verloren gehen sollen
1. `scripts/check-workflows.py` – Richtlinie für `.github/workflows/*.yml`: Aktionen auf eine 40-stellige Commit-SHA festgelegt, jeder Job mit `timeout-minutes`, jedes `actions/checkout` mit `persist-credentials: false`, ein `permissions`-Block je Datei. Beleg: die Regeln gelten heute, aber nichts prüft sie; `actionlint` kennt sie nicht. Status: PR.
2. Prüfung, dass jede Datei in `scripts/*.sh` `set -u` oder `set -e` setzt oder begründet darauf verzichtet. Status: PR (`scripts/check-script-flags.py`).
3. Prüfung, dass jeder Schritt in `ci.yml`, der `tests/*.sh` ruft, in `tests/suites.txt` steht und umgekehrt. Status: PR (`tests/welle10-tests.sh`: jede `*-tests.sh` steht in `ci.yml` und `suites.txt`; beide nennen nur vorhandene Dateien). Nicht geprüft: ein Eintrag in `suites.txt`, der nicht `*-tests.sh` heißt.

## Schneller und stabiler
4. Pfadfilter: reine Änderungen an `docs/`, `site/` überspringen den macOS-Job, ohne dass ein Pflicht-Check fehlt (ein Sammel-Job, der immer läuft). Status: offen.
5. Zeiten je Schritt im Job-Summary (Top 5 der langsamsten Suites) für die Wochenläufe. Status: PR (`scripts/ci-step-times.py`, Job `step-times` im Wochenlauf).
4. Pfadfilter: reine Änderungen an `docs/`, `site/` überspringen den macOS-Job, ohne dass ein Pflicht-Check fehlt (ein Sammel-Job, der immer läuft). Status: PR (`scripts/ci-mac-needed.sh`, Jobs `changes` und `ci-ok` in `ci.yml`).
5. Zeiten je Schritt im Job-Summary (Top 5 der langsamsten Suites) für die Wochenläufe. Status: offen.
6. `scripts/flaky-check.sh` mit Verlauf der letzten Wochen im Summary. Status: PR (`--history`/`--weeks`, die Datei liegt im Actions-Cache des Wochenlaufs).
