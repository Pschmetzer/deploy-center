# Bitbucket als Quelle

Deploy Center zählt, was gemergt, aber nicht live ist: die Commits zwischen dem Live-Commit und dem Branch, die Pull Requests darunter und die noch offenen Pull Requests. Für ein Projekt, dessen Repo auf Bitbucket Cloud (bitbucket.org) liegt, liest es dafür Bitbucket, so wie GitHub und GitLab.

## Einrichten

Lege einen Access Token für das Repository oder den Workspace an, mit Lesezugriff auf Repositories und Pull Requests, und speichere ihn im macOS-Schlüsselbund. Er wird zuerst ausprobiert und nur gespeichert, wenn Bitbucket ihn annimmt:

```bash
pbpaste | deploys bitbucket set-token     # deploys bitbucket forget-token entfernt ihn
```

`BITBUCKET_TOKEN` geht auch und gilt vor dem Schlüsselbund (für CI oder Linux). Mit einem Atlassian-API-Token deines eigenen Kontos setze zusätzlich `BITBUCKET_EMAIL`. Ohne Token werden Bitbucket-Repositories nicht gelesen: die Listen zeigen „Bitbucket needs a token“.

Der Token geht nur an `api.bitbucket.org` (und für die Kopie, die `deploys check` klont, an `bitbucket.org`), über stdin, er erscheint also nie in der Prozessliste. Die App startet das Skript selbst und sieht die Variablen deines Shell-Profils nicht: nutze in der App den Schlüsselbund.

## Was geht

Was wartet (Commits, Pull Requests, Autoren, Risiko), offene Pull Requests, `details`, `ci` (die Build-Status des Commits) und `risk`. Im JSON ist `.repo` `bitbucket.org/workspace/name`. Die Git-Verknüpfung von Vercel und die Repo-Adresse anderer Hosts werden beide verstanden.

## Was nicht geht

Bitbucket Server und Data Center. `secrets`, `env-check` und `twin-check` lesen nur GitHub; leite stattdessen einen Diff an `deploys secrets --stdin`. Build-Reparaturen und Pull-Request-Befehle (`autofix`, `prs`) gibt es nur für GitHub. Nicht an einem echten Konto geprüft: nach Atlassians API-Beschreibung geschrieben und mit Fixtures getestet.
