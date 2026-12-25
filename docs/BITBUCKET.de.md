# Bitbucket als Quelle

Für ein Projekt, dessen Repo bei Bitbucket Cloud (bitbucket.org) liegt, liest Deploy Center aus
Bitbucket, was gemergt, aber nicht live ist: den neuesten Commit des Branchs, die Commits und Pull
Requests seit dem Live-Commit, die geänderten Dateien, die offenen Pull Requests und die
Build-Status. Die Felder sind dieselben wie bei GitHub und GitLab.

**Noch nicht an einem echten Bitbucket-Konto erprobt.** Gebaut nach der veröffentlichten
API-Beschreibung von Atlassian und mit nachgestellten Antworten getestet. Sieht etwas falsch aus,
melde es in einem Issue.

## Welche Projekte

Eine Plattform muss das Repo nennen: Netlify, AWS Amplify, DigitalOcean und Argo CD tun das
(`bitbucket.org/<workspace>/<repo>`). Ein Vercel-Projekt, das mit Bitbucket verbunden ist,
erscheint wie bisher ohne Repo: Wie Deploy Center es wieder deployen würde, ist nicht bekannt.
Bitbucket Data Center (eigener Server) wird nicht unterstützt.

## Der Schlüssel

Ein öffentliches Repo braucht keinen. Für ein privates speicherst du ein Access-Token mit
Leserecht auf Repositories und Pull Requests (und Pipelines, für die Build-Status):

```bash
pbpaste | deploys bitbucket set-token     # deploys bitbucket forget-token entfernt es
```

Ein Repository- oder Workspace-Access-Token wird so gespeichert, wie es ist. Ein persönliches
API-Token braucht die E-Mail deines Atlassian-Kontos davor, als `email:token`. `BITBUCKET_TOKEN`
(mit `BITBUCKET_EMAIL` für ein persönliches Token) geht auch und gewinnt gegen den
Schlüsselbund. Der Schlüssel geht über stdin an curl und nur an `api.bitbucket.org`.

## Was geht, und was nicht

| Geht | Nicht für Bitbucket |
| --- | --- |
| wartende Commits und Pull Requests, vor oder hinter | `deploys check` und `deploys scan` (GitHub und GitLab) |
| `details`, `diff`-Links, `risk`, `ci` und `--when-green` | Geheimnis-Suche im Vergleich (leite ein Diff in `deploys secrets --stdin`) |
| offene Pull Requests (alle, Entwürfe, Bots; bis 500) | Autofix und Pull-Request-Automatik (GitHub) |

Der Build-Status kommt aus den Commit-Status, die Bitbucket Pipelines und die meisten CI-Dienste
schreiben.
