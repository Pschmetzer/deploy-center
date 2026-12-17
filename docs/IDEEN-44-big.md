# Ideen, Runde 44 (groß): eigene Vorschläge nach IDEEN-6 und IDEEN-11

Beim Abarbeiten von IDEEN-6 und IDEEN-11 (Runden 1 bis 8, PRs #1720 bis #1763) aufgefallen. Status: **PR** = umgesetzt,
**offen** = bleibt für eine spätere Runde (oft Mac-App: die baut eine eigene Sitzung).

## Risiko und was wartet

1. [Feature] `deploys details` las die Patches nur für den Secret-Check und warf sie dann weg: das Risiko der App kannte
   weder destruktives SQL noch einen Workflow, der selbst deployt → `details --json` hat jetzt `risk`, aus denselben
   Patches gerechnet (rot bei DROP/TRUNCATE in Migrationen). Status: PR.
2. [App] Die neuen Risiko-Arten (`destructive`, `selfdeploy`, `lockonly`, `api`, `revert`) zeigt die App mit dem
   englischen Text des CLI → eigene Zeilen in `Risk.text` und ein Wort in `riskWord` (`destructive` vor `migrations`).
   Status: offen (Mac-App).
3. [Feature] Der Risiko-Grund `selfdeploy` und `deploys triggers` kennen zwei Listen von Deploy-Befehlen
   (`WORKFLOW_DEPLOY_RE` und die Regex in `lib/risk.sh`) → eine Liste für beide (`WORKFLOW_DEPLOY_RE` in `lib/risk.sh`,
   groß/klein egal). Status: PR.
4. [Feature] Destruktives SQL: vor dem Deploy ein Backup vorschlagen (Render-Postgres, Neon, Supabase) mit dem Befehl,
   nichts von selbst. Status: offen.

## Nach dem Start

5. [Feature] Nach `deploy-changed --yes` wusste niemand, wann alles live ist → `deploys follow` (PR #1763) und jetzt das
   MCP-Werkzeug `deploys_follow`, damit ein Agent nach einem Stapel einmal wartet statt zehnmal zu fragen. Status: PR.
6. [Feature] `deploys health-paths` findet die Prüfadresse; ein Agent kann sie jetzt über `deploys_health_paths` lesen.
   Status: PR.
7. [Feature] `health-paths --save`: die gefundene Adresse je Projekt merken, sodass `verify` ohne `--path` sie nimmt.
   Status: PR.
8. [Feature] `deploys morning` nennt offene Autofix-PRs, deren Projekt wieder grün ist (`autofix-stale`). Status: PR.

## Arbeiten im Repo

9. [Infra] `scripts/lint.sh` startete so viele shellcheck wie Kerne; in einem kleinen Container (Cloud-Sitzung,
   CI-Runner) wurden sie wegen Speicher beendet, und das sah aus wie ein Lint-Fehler → höchstens vier zugleich
   (`SHELLCHECK_JOBS` setzt es weiter). Status: PR.
10. [Infra] Jeder Merge von `main` gab einen Konflikt in `CHANGELOG.md` (alle schreiben unter `## Unreleased` an den
    Anfang) → Fragmente je PR (#1714 von einer anderen Sitzung) oder ein `merge=union`-Treiber in `.gitattributes`
    für CHANGELOG.md. Status: erledigt durch #1714 (`changes/<branch>.md`).
11. [Infra] `tests/cli-misc-tests.sh` führt alle Befehle in einer Zeile: parallele PRs kollidieren dort fast immer →
    eine Datei mit einem Befehl pro Zeile (`tests/commands/reads.txt`, `writes.txt`, sortiert). Status: PR.
12. [Docs] `integrations/mcp/README.md` hatte `deploys_wait` in der Werkzeugliste zweimal (aus zwei Sitzungen) → eine Zeile. Status: PR.

## Prüfen

13. [Test] `deploys provider-check` mit den Fixtures jedes Providers in `tests/providers/` laufen lassen, damit ein neuer
    Provider den Vertrag schon im Test erfüllt, nicht erst mit einem echten Konto (`tests/providers/contract.sh`). Status: PR.
