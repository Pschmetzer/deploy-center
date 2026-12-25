# Sevalla in Deploy Center

Sevalla Application Hosting (früher das Application Hosting von Kinsta). Deploy Center listet deine Anwendungen mit Repository, Adresse und neuestem Deployment, deployt von Hand (auch einen bestimmten Commit), bricht ab, rollt zurück und zeigt Build-Logs.

Geschrieben nach Sevallas eigener `@sevalla/cli` und mit nachgestellten Antworten getestet. **Noch nicht an einem echten Konto erprobt**, ein Statusname oder Feld braucht beim ersten Mal vielleicht eine kleine Korrektur.

## Was du brauchst

Einen API-Key von Sevalla.

## Einschalten

```bash
deploys providers enable sevalla
```

```bash
pbpaste | deploys sevalla set-key
```

Der Schlüssel wird erst probiert und dann im Schlüsselbund abgelegt (`deploy-center-sevalla`). `SEVALLA_API_KEY` oder `SEVALLA_API_TOKEN` in der Umgebung haben Vorrang. Er geht über stdin an curl, nie als Argument.

## Push-Deploys abschalten

Nicht von hier: Sevallas API hat kein Feld für **Automatic deployment**. Schalte es in den Einstellungen der Anwendung aus. Die Liste zeigt Auto-Deploy als unbekannt.

## Deployen, abbrechen, zurückrollen

`deploys deploy meine-app` startet ein Deployment des Standard-Branches, `--sha <commit>` (alle 40 Zeichen) das eines Commits, `--no-cache` ohne Build-Cache. `deploys cancel` bricht ein laufendes ab, `deploys logs meine-app` zeigt das Build-Log. Bei `deploys rollback meine-app` nimmt Sevalla das letzte erfolgreiche Deployment eines anderen Commits; ein bestimmtes lässt sich nicht nennen.

## Rückgängig machen

`deploys providers disable sevalla`, den Schlüssel in Sevalla löschen und `security delete-generic-password -a "$USER" -s deploy-center-sevalla`.
