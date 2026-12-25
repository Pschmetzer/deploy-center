# Läuft es?

Fünf Befehle, die zeigen, ob Deploy Center eingerichtet ist. Sie lesen nur: Keiner startet einen Build, Deploy oder Rollback.
Die Beispielausgabe stammt von einem frischen Linux-Rechner, auf dem noch nichts verbunden ist, so siehst du auch, wie
„noch nicht“ aussieht.

## 1. Werkzeuge und Logins

```bash
deploys doctor --text
```

```
ok   jq
FIX  gh (GitHub CLI)   -> apt-get install -y gh   (older Debian/Ubuntu: https://github.com/cli/cli/blob/trunk/docs/install_linux.md)
FIX  gh is logged in   -> gh auth login
ok   perl
ok   curl
ok   the settings folder is writable
```

In Ordnung: Keine Zeile beginnt mit `FIX`. Jede `FIX`-Zeile endet mit dem Befehl, der sie behebt. `off` ist etwas
Optionales. Unter macOS sehen die Zeilen etwas anders aus. Damit ein Skript bei `FIX` scheitert: `deploys doctor --text --strict`.

## 2. Welche Plattformen an sind

```bash
deploys providers
```

```
ID            PLATFORM                   STATE  ACCESS
amplify       AWS Amplify Hosting        off    -
...
render        Render                     on     not set up
vercel        Vercel                     on     not set up
```

In Ordnung: Jede Plattform, die du nutzt, steht auf `on` und nicht mehr auf `not set up`. Einschalten: `deploys providers enable netlify`.

## 3. Die Schlüssel

```bash
deploys creds
```

```
PLATFORM  KEY FROM  STATE             KEY AGE  NOTE
Render    missing   not set up        -
Vercel    login     setup incomplete  -
```

In Ordnung: `STATE` ist `ok` für jede Plattform, die du nutzt, und der Befehl endet mit 0. `missing` oder `rejected` heißt:
Schlüssel neu setzen (zum Beispiel `deploys render set-key`); `unreachable` heißt, der Host ließ sich nicht fragen.
Ein Schlüssel wird nie ausgegeben.

## 4. Deine Projekte

```bash
deploys changed
```

In Ordnung: eine Tabelle deiner Projekte mit dem, was gemergt und nicht live ist, oder der Hinweis, dass nichts wartet. Ein
Fehler hier heißt meist: GitHub ist nicht angemeldet (Schritt 1) oder ein Schlüssel fehlt (Schritt 3).

## 5. Die laufenden Seiten

```bash
deploys certs
```

In Ordnung: eine Zeile je Projekt mit den Resttagen des Zertifikats und Exit-Code 0. Ein nicht erreichbarer Host steht als
`unknown` da, das ist kein Fehler.

## Wenn ein Schritt scheitert

Siehe [Troubleshooting](TROUBLESHOOTING.de.md). Für ein Issue auf GitHub gibt `deploys where --support` einen Block ohne Schlüssel aus.
