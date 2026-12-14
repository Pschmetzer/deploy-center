# Good first issues (Deutsch)

Die deutsche Fassung von [GOOD-FIRST-ISSUES.md](GOOD-FIRST-ISSUES.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Kleine, in sich abgeschlossene Aufgaben für einen ersten Pull Request. Die Eigentümerin oder der Eigentümer kann jede
zu einem Issue mit dem Label `good first issue` machen. Lies bitte zuerst [CONTRIBUTING.md](../CONTRIBUTING.md) (englisch): keine
echten Projektnamen in Beispielen, Texte auf Englisch und Deutsch, nichts baut ohne `--yes`. Jede Aufgabe sagt, was zu tun ist,
wo, und wann sie fertig ist. Für alles, was Nutzer bemerken, kommt eine Zeile unter `## Unreleased` in `CHANGELOG.md`.

| # | Etwa | Dateien | Prüfen |
|---|---|---|---|
| 1 | 1 h | `docs/images/`, `docs/SAFE-START.md` | `python3 -I scripts/check-links.py` |
| 2 | 1 h | `integrations/raycast/metadata/`, `integrations/vscode/media/` | die Bilder ansehen: kein echter Name |
| 3 | 30 min | `docs/TROUBLESHOOTING.md` (und `.de.md`) | `python3 -I scripts/check-docs.py` |
| 4 | 1 h | `docs/FAQ.de.md`, `docs/FIRST-START.de.md` | `python3 -I scripts/check-strings.py` |
| 5 | 1 h | `README-CLI.md` | `bash tests/all.sh --only install` |
| 6 | 30 min | `examples/config/` | `sh examples/config/validate.sh` |
| 7 | 1 h | `examples/config/hooks.d/` | `sh examples/config/validate.sh` |
| 8 | 1 h | `tests/providers/`, `tests/fixtures/<host>/` | `bash tests/all.sh --only script` |
| 9 | ein Tag | `lib/githost.sh`, `tests/providers/`, `docs/` | `bash tests/all.sh` |
| 10 | ein halber Tag | `site/guides/<slug>/` | `python3 -I scripts/check-site.py` |

Vor dem Pull Request, für jede: `scripts/precheck.sh`.

## Screenshots

1. **Mehr Screenshots.** Mach einen Screenshot der Menüleiste und der Einstellungen im **Demo-Modus** (Einstellungen → Allgemein),
   leg sie in `docs/images/` ab und nutze sie mit einer Bildunterschrift in [SAFE-START.de.md](SAFE-START.de.md).
   *Fertig, wenn:* die Seite beide Bilder zeigt und keins einen echten Namen enthält.

2. **Screenshots für die Raycast- und VS-Code-Einträge.** Beide Store-Einträge haben noch keine; mach sie im Demo-Modus.
   Raycast: PNGs mit 2000×1250 in `integrations/raycast/metadata/` als `deploy-center-1.png`, … (siehe dessen `PUBLISHING.md`).
   VS Code: PNGs in `integrations/vscode/media/`, in dessen README mit relativem Bildlink gezeigt (die Marketplace-Seite ist die README).
   *Fertig, wenn:* die Dateien an diesen Stellen liegen und kein echter Name darauf steht.

## Doku

3. **Ein Fehlerbehebungs-Eintrag aus einem echten Fehler.** Such eine Fehlermeldung in [`deploys`](../deploys), die noch nicht in
   [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md) steht, und schreib, was sie bedeutet und was zu tun ist (suche den genauen Text mit `grep`).
   *Fertig, wenn:* die Meldung wörtlich zitiert ist und Ursache und nächster Schritt ein kurzer Absatz sind.

4. **Gegenlesen durch Muttersprachler.** Lies [FAQ.de.md](FAQ.de.md) und [FIRST-START.de.md](FIRST-START.de.md) laut und bessere steife
   oder maschinell klingende Sätze aus. Befehle, Dateinamen und Zahlen bleiben. *Fertig, wenn:* der Diff nur Fließtext berührt.

5. **Die CLI-Installation von Grund auf probieren.** Folge [README-CLI.md](../README-CLI.md) in einem frischen Ubuntu-Container (oder WSL)
   Wort für Wort. Wo ein Schritt fehlt oder falsch ist, korrigiere die Seite; was ein Fehler im Skript ist, melde als Issue, statt es zu umgehen.

## Beispiele und Tests

6. **Ein Beispiel für eine gemeinsame Konfiguration mit Fenster.** Leg `examples/config/deploy-center-window.json` an: eine
    [deploy-center.json](TEAM.md#1-shared-config-deploy-centerjson) mit einem gemeinsamen `window` (eine Liste: ein offenes genügt) und
    `approvals` für ein Projekt, mit erfundenen Namen. Nimm sie in die Schema-Prüfung von `validate.sh` auf.

7. **Ein Hook, der ein lokales Protokoll schreibt.** Leg `examples/config/hooks.d/post-deploy-log` an: eine Zeile je Start (UTC-Zeit,
    Plattform, Projekt, sha, Zustand), angehängt an eine Datei, deren Pfad aus einer Variable kommt, ohne Netzwerk. Gib `validate.sh` eine Prüfung,
    die ihn mit den Variablen startet, die `deploys` setzt, und die Zeile zurückliest.

8. **Ein Provider-Test für eine fehlgeschlagene Anmeldung.** Such dir einen Host in `tests/providers/` aus, leg unter `tests/fixtures/<host>/`
    eine Fixture für eine 401-Antwort an und teste, dass der Provider das sagt, statt eine leere Liste auszugeben. Der Vertrag steht in
    [PROVIDERS.de.md](PROVIDERS.de.md).

## Größer, aber in sich abgeschlossen

9. **Ein Git-Host.** [GITHOSTS.de.md](GITHOSTS.de.md) sagt, was ein neuer Host liefert. Nimm Bitbucket oder Gitea: die drei Funktionen
    `*_head_of`, `*_pending_of` und `*_open_prs_of`, einen Test im Stil von `tests/providers/gitlab.sh` und eine Doku-Seite wie [GITLAB.de.md](GITLAB.de.md).

10. **Eine Anleitung für die Website.** Schreib `site/guides/<slug>/index.html` darüber, vor und nach einem Deploy ein eigenes Skript mit
    `hooks.d` laufen zu lassen (Quellen: [CLI.md](CLI.md#hooks-scripts-around-a-start-hooksd), [examples/config/hooks.d/](../examples/config/hooks.d/); nicht die Anleitung `deploy-hooks`, die von Build-Trigger-URLs handelt). Wo eine neue Anleitung überall eingetragen wird (Sitemap, `llms.txt`,
    Fußzeilen, verwandte Links), steht in [CONTRIBUTING.md](../CONTRIBUTING.md#website). *Fertig, wenn:* `python3 -I scripts/check-site.py` und
    `scripts/check-links.py site` bestehen.
