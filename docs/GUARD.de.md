# Der Auto-Deploy-Wächter und Auto-Deploy für eine Weile erlauben

Die deutsche Fassung von [GUARD.md](GUARD.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

> Gekürzte Fassung: Nicht jeder Abschnitt von [GUARD.md](GUARD.md) ist übersetzt. Vollständig und maßgeblich ist die englische Seite.

Deploy Center schaltet Auto-Deploy aus, damit nichts ohne Klick baut. Es kann von selbst wiederkommen: jemand verbindet Git im Vercel-Dashboard neu, ein Render-Blueprint-Sync setzt `autoDeployTrigger` zurück, ein Teammitglied schaltet es um. Der Wächter bemerkt das und schaltet es wieder aus.

Willst du, dass Pushes bauen (ein hektischer Nachmittag, ein Vorfall), gib eine **Freigabe**: Auto-Deploy für 1 bis 168 Stunden an. Der Wächter lässt es an, bis die Freigabe endet, und schaltet es dann aus.

> Solange Auto-Deploy erlaubt ist, baut jeder Push und kostet Geld. Auch jeder gemergte Autofix-PR: Bei eingeschaltetem Auto-Deploy deployt schon der Merge selbst.

## Befehle

```bash
deploys vercel autodeploy-on my-project       # Git wieder verbinden aus dem gemerkten Repo (oder --all)
deploys render autodeploy-on my-service       # Auto-Deploy wieder „On Commit“ (oder --all)

deploys autodeploy allow vercel my-project 4  # 4 Stunden an, dann schaltet der Wächter es aus
deploys autodeploy allow render --all 1       # jeder Render-Dienst, 1 Stunde
deploys autodeploy allow all --all 24         # alles, 24 Stunden
deploys autodeploy allow vercel my-project once      # für genau einen Build: endet, sobald ein Build startete (spätestens nach 24 h)
deploys autodeploy allow vercel cheap-site forever   # dauerhafte Ausnahme: bleibt an, bis du sie zurücknimmst
deploys autodeploy allowed [--json]           # laufende Freigaben
deploys autodeploy revoke vercel my-project   # jetzt zurücknehmen (und ausschalten, was nichts anderes erlaubt)

deploys guard --dry-run                       # was er ausschalten würde; ändert nichts
deploys guard                                 # ein Lauf
deploys guard schedule on|off                 # alle 30 Minuten über launchd
deploys guard schedule on --every 10          # oder alle 10, 15 oder 60 Minuten
deploys guard status [--json]                 # an/aus, letzter Lauf, was er tat, Freigaben
deploys guard report [--days N] [--json]       # wie oft der Wächter eingegriffen hat (Standard 7 Tage), je Projekt und Grund
```

In der App hat **Einstellungen → Deploy → Auto-Deploy-Wächter** dasselbe: den Schalter, den letzten Lauf, laufende Freigaben mit Restzeit und **Jetzt widerrufen** sowie **Auto-Deploy erlauben …** für ein Projekt oder alle, für 1, 2, 4, 8 oder 24 Stunden.

## So funktioniert es

- `autodeploy-on`, Vercel: `POST /v9/projects/<p>/link` mit `{"type":"github","repo":"<org>/<repo>"}` aus `~/.config/deploys/vercel-repos.json`. Ein Projekt, dessen Repo dort nicht bekannt ist, bricht mit einem Fehler ab; setze es mit `deploys vercel map <p> <owner/repo> [branch]`. Prüfe nach dem Einschalten, dass **Settings → Git → Production Branch** zum `ref` in dieser Datei passt.
- `autodeploy-on`, Render: `PATCH /services/<id>` mit `{"autoDeployTrigger":"commit"}`.
- `autodeploy allow` schreibt zuerst die Freigabe und schaltet dann Auto-Deploy ein. Ein Lauf des Wächters dazwischen sieht sie schon. Schlägt das Einschalten für ein einzelnes Projekt fehl, wird die Freigabe wieder zurückgenommen. Mit `--all` bleiben Vercel-Projekte, deren Repo unbekannt ist, manuell (in der Ausgabe gezählt).
- Der Wächter liest jedes Projekt jedes Hosts, den er ansieht (unten). Wo Auto-Deploy an ist und keine laufende Freigabe es deckt, schaltet er es aus: bei Vercel wird vorher das Repo gemerkt (wie bei `autodeploy-off`), bei Render geht der Trigger auf `off`, bei den anderen Hosts läuft ihr eigener Schalter, und der Stand wird nachgelesen. Dann sendet er eine Mitteilung (macOS; unter Linux `DEPLOYS_NOTIFY_CMD` setzen, siehe [CLI.de.md](CLI.de.md)).
  Die Mitteilung sagt, warum: `turned auto-deploy off for vercel web (its allowance ended), render api (auto-deploy was on and no allowance covers it)`.
  Ein Fehler nennt auch den ersten Fehlertext (kurz, Wörter, die wie Token aussehen, maskiert), und gemeldet wird er nur, wenn sich die Menge der fehlschlagenden Projekte ändert.
- Vor jedem Umschalten nimmt der Wächter eine Sperre, die er mit `allow` und `revoke` teilt, und liest die Freigaben noch einmal. Eine Freigabe von eben gewinnt.
- Abgelaufene Freigaben werden zu Beginn jedes Laufs entfernt (nicht im Probelauf).
- Eine Plattform, die sich nicht lesen lässt, ist ein Fehler (Exit 1, Mitteilung), nie „nichts ist an“. Die andere Plattform wird trotzdem geprüft. Ein Projekt, das sich nicht umschalten lässt, stoppt den Rest nicht.
- Der erste Lauf nach `guard schedule on` ist ein Probelauf: eine Mitteilung sagt, was er ausschalten würde, ab dem nächsten Lauf tut er es. Der Job läuft alle 30 Minuten (oder im Abstand, den du mit `--every` wählst), solange dieser Mac wach ist; Log: `~/Library/Logs/DeployCenter-guard.log`.
- `revoke` ist nie ein Probelauf: Es entfernt die Freigabe und schaltet aus, was es allein angelassen hat. Wer `vercel my-project` zurücknimmt, während eine `all --all`-Freigabe läuft, lässt das Projekt an.

Plattformen, die der Wächter ansieht: Vercel, wenn die `vercel`-CLI da ist (oder Projekte gemerkt sind), Render, wenn ein Schlüssel gesetzt ist, und jeder andere Host, den du zugeschaltet hast (`deploys providers`), der eingerichtet ist und Auto-Deploy ausschalten kann: Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean, Coolify und Scalingo. Hosts ohne einen solchen Schalter (Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Cloudflare Workers, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Deno Deploy, Deploy-Hooks) sieht er nicht an. Netlify braucht zuerst eine Zeile in `netlify.toml`; bis sie da ist, zählt das Ausschalten als fehlgeschlagen. Die Zeile wird nur gesucht, bis sie einmal gefunden ist: Nimmt sie später jemand heraus, gilt die Site weiter als aus, und der Wächter sieht es nicht. Schau nach Änderungen an `netlify.toml` selbst nach. `deploys list --json` zeigt je Projekt das Feld `auto`.

## Dateien

`~/.config/deploys/autodeploy-allow.json`: die Freigaben, Schlüssel → Ablauf (Unix-Sekunden).

```json
{ "vercel:my-project": 1794300000, "render:*": 1794290000, "*": 1794280000 }
```

`<platform>:<name>` ist ein Projekt (Render: der Dienstname, nicht die `srv-`-ID), `<platform>:*` jedes Projekt einer Plattform, `*` alles.

`~/.config/deploys/guard.json`: der letzte Lauf (`lastRun`, `lastDry`, `lastActions`) und `firstRunPending`.

## JSON für die App

`deploys autodeploy allowed --json` und `deploys guard status --json` haben die Form, die [GUARD.md](GUARD.md#json-for-the-app) zeigt. `action` ist `off` (ausgeschaltet), `wouldOff` (Probelauf), `failed` (ließ sich nicht umschalten; `error` sagt warum) oder `error` (die Plattform ließ sich nicht lesen; `project` ist null). `reason` (bei `off` und `wouldOff`, sonst null): `its allowance ended` (die Freigabe ist abgelaufen) oder `auto-deploy was on and no allowance covers it` (Auto-Deploy war an, und keine Freigabe deckt es). `platform` ist eine Host-ID (`vercel`, `render`, `netlify` …) oder `all`, `project` ein Name oder `*`; `allowed --json` ist nach `expiresAt` sortiert. `lastRun` ist vor dem ersten Lauf null. `everyMinutes`: in welchem Abstand der Job läuft. `notOffable`: Hosts, die bei einem Push bauen und hier keinen Schalter haben. `pathMissing`: Werkzeuge, die der Job nicht mehr findet.

## Exit-Codes

`guard`: 0 erledigt, 1 eine Plattform ließ sich nicht lesen oder ein Umschalten schlug fehl (der Rest ist erledigt).
`autodeploy allow`: 0 erledigt, 1 falsche Eingabe oder etwas ließ sich nicht einschalten.
`autodeploy revoke`: 0 erledigt, 1 etwas ließ sich nicht ausschalten.
