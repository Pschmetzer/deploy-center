# Runde 15, Block D: Status (Website, Docs, CI)

Nummern aus `docs/IDEEN-15.md`, Abschnitt D. Branch je Thema.

## Umgesetzt

- **D.A 1 bis 8:** Hostlisten (Startseite, FAQ, JSON-LD, llms.txt, Guides-Übersicht, READMEs, Marketplace, Raycast, Skills, Issue-Vorlage), Nicht-verbunden-Hinweise, SECURITY.md, SECURITY-MODEL und UNINSTALL für die acht neuen Hosts.
- **D.A 9, 12:** Drift-Test in `scripts/check-docs.py` (jeder Provider in Startseite, llms.txt, SECURITY.md, READMEs, Marketplace, Skills und im UNINSTALL-Schlüsselbund); `Disallow: /install/` in robots.txt.
- **D.I 110, 117, 120:** `external-links` läuft auch per `workflow_dispatch`; Smoke-Test prüft `/de/`, `/de/anleitungen/` und `/blog/feed.xml`; IndexNow-Fehler setzt eine Warnung.
- **D.J 121 bis 124, 126 bis 128:** Browser-Test der Website (`tests/site-tests.sh`, Playwright: Rechner, Theme, Copy, Suche, Tabs); FAQ/HowTo-Zahl je Sprachpaar und Englisch-Warnung in `check-site.py`; Umfangswarnung für `docs/*.de.md`; `appcast.py --zip` prüft das Mindest-macOS der App; `check-links.py --external` mit zweitem Versuch und Allowlist mit Ablaufdatum.
- **D.L 144:** Discussion-Vorlage „Show your number“ (Kategorie legt der Owner an).
- **D.H 100 bis 104, 108; D.I 112, 114 bis 116, 118, 119:** `docs/RELEASING.md`; Notarisierungs-Log, Entitlement-Prüfung und Gatekeeper-Test der hochgeladenen Zip in `release.sh`; Ad-hoc-Signatur ohne `--deep`; Site als CI-Artefakt; ruff mit Bugbear und Pin in `scripts/requirements.txt` (Dependabot); doppelte IDs, Seitengewicht und Alter des Rechners in `check-site.py`.
- **D.E 78, D.F 83, 89, 90, D.G 95, 96, 99:** deutscher Zwilling je Guide/Vergleich/Post verlangt; Theme-Schalter findet zurück zum System; axe-core und Reflow bei 320 px im Browser-Test (deutsche Startseite lief über, behoben); Tabellen mit eigenem Namen (56 Seiten) und Prüfung in `check-a11y.py`; `content-visibility` und View Transitions; keine PNG neben ihrer WebP.
- **Schon erledigt:** 74 bis 77, 82, 84, 86 bis 88, 91, 92, 98, 125, 139, 147, 148, 149, 151.

## Bewusst nicht umgesetzt

- **D.K 130 bis 142 (außer 139), D.L 150, D.J 129:** `marketing/` liegt nicht im öffentlichen Repo.
- **D.H 105 bis 107, D.I 111, 113:** DMG, dSYM, Release-Workflow, Schnellspur für Pages und zweite macOS-Version: Mac nötig oder Actions aus (Gründe in IDEEN-15).
- **D.E 79 bis 81, D.F 85, D.G 93, 94, 97:** keine deutschen Release-Notes, Marketing nicht im Repo, gemeinsames Skript wäre ein Request mehr, Index gzip-klein genug, Speculation Rules brauchen einen Header, Minifier lohnt nach gzip nicht (Gründe in IDEEN-15).
- **D.L 145, 146:** braucht echte Monatsdaten bzw. einen Bot, den der Owner einrichtet.
- **D.I 109 (paths-Filter in ci.yml):** Ist ein Check als Pflicht eingetragen, kann ein PR mit übersprungenem Workflow nicht gemergt werden; ohne Zugriff auf die Branch-Einstellungen zu riskant.
