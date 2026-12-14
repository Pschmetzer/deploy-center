# Deploy Center – Ideen 44 (früh): was nach den frühen Listen fehlt

Nach dem Abarbeiten der frühen Listen (`IDEEN.md` bis `IDEEN-16.md`, von unten nach oben, ohne reine Swift-Punkte) neu
gefunden. Die meisten Punkte machen die neuen Befehle dieser Runden (`share`, `quiet-hours`, `project-budget`, `error-kind`,
`rollback-prs`, `new-projects`, `comment-live` …) runder. Nichts davon startet einen Build oder Deploy. Status: ✅ umgesetzt, ⬜ offen.

1. ✅ **`deploys lint` kennt die neuen Dateien**: `project-budgets.json`, `seen-projects.json` und `comment-live.json` werden geprüft, nicht nur gelesen.
2. ✅ **Einstellungen sichern mit den neuen Dateien**: `deploys settings export|backup` nimmt `project-budgets.json` mit (die Linie je Projekt ist eine Einstellung).
3. ✅ **Tab-Vervollständigung** für die zweiten Wörter von `project-budget` (`set off status`) und `completion` (`install`).
4. ✅ **`deploys error-kind --failing`**: die Art des Fehlers für jedes Projekt, das gerade scheitert (`deploys failing`), in einer Liste.
5. ✅ **`deploys share --copy`** und **`deploys issue-report --copy`**: der Text gleich in die Zwischenablage (`pbcopy`, sonst `wl-copy` oder `xclip`); ohne Werkzeug eine klare Meldung.
6. ✅ **`deploys quiet-hours --apply --yes`**: die vorgeschlagenen Zeiten wirklich als Sperrzeiten eintragen (nur mit `--yes`, sonst nur zeigen). Eine Sperre macht Deploys seltener, nie häufiger.
7. ✅ **Übergabe nennt Projekt-Budgets**: `deploys handover` sagt, welches Projekt über seiner Linie (`project-budget`) liegt.
8. ✅ **MCP-Werkzeuge** (lesend): `deploys_share` (maskierter Status), `deploys_rollback_prs` (was ein Rollback zurücknimmt) und `deploys_error_kind` (Art eines Build-Fehlers).
9. ⬜ **`deploys deploy-diff --markdown`** für einen Kommentar im Ticket.
10. ⬜ **Mac-App**: `share`, `rollback-prs` und `checklist --after` im Bestätigungsblatt und im Zeilenmenü (Swift, lokale Session).
