# Statusseite

Die deutsche Fassung von [README.md](README.md).

Eine statische Seite „Was wurde wann ausgeliefert“ für Kunden und Teams. Das Skript schreibt vier Dateien und deployt nichts:

| Datei | Was darin steht |
|---|---|
| `index.html` | Eine Datei, ohne fremde Dateien. Hell und dunkel, auf dem Handy lesbar. |
| `feed.xml` | Ein Atom-Feed: ein Eintrag je Deploy in der Zeitleiste, je Ausfall und je Wartungsfenster. |
| `feed.json` | Dieselben Einträge als [JSON Feed](https://jsonfeed.org/version/1.1) 1.1, mit denselben IDs. |
| `status.json` | Dieselben Daten, für andere Werkzeuge. Seite und Feed werden daraus gemacht. Es hat `schema: 1`; ein Werkzeug, das es liest, erkennt, wenn sich das Format ändert. |

Eine [Muster-Seite](https://deploycenter.app/demo/statuspage/) mit erfundenen Projekten zeigt, was herauskommt
(`scripts/statuspage-sample.sh` schreibt sie nach einer Änderung an der Seite neu).

```bash
cp integrations/statuspage/statuspage.example.json statuspage.json   # dann anpassen
integrations/statuspage/statuspage.sh                  # liest ./statuspage.json, schreibt ./public/
integrations/statuspage/statuspage.sh --config statuspage.json --out public --no-check --no-notes
```

## Was die Seite zeigt

Für jedes Projekt aus der Konfiguration:

- **Zustand und Zeit** des Live-Deploys: Live, Deploying, Failed, oder „Live · last deploy failed“ (Render: Der neueste Versuch ist
  fehlgeschlagen, und der davor ist noch live). Mit `"lang": "de"` stehen diese Texte auf Deutsch.
- **Die Nachricht des Live-Commits**, oder nur „Updated“ (siehe `hideMessages`).
- **Als Nächstes**: was gemergt, aber noch nicht live ist, aus `deploys notes <project>`. Wird nur für Projekte mit Änderungen
  gelesen. Autoren werden weggelassen, solange `showAuthors` nicht an ist.
- **Prüfung der Website** (optional): Mit einer `url` wird die Adresse einmal abgerufen, während die Seite entsteht. 2xx und 3xx
  zählen als erreichbar, 401/403 auch (eine Anmeldeseite antwortet). Höchstens 5 Weiterleitungen, nur http(s); eine Weiterleitung in ein privates Netz wird nicht befolgt, auch nicht über einen Namen, der dorthin zeigt (ein Name, der sich nicht auflösen lässt, auch nicht; eine Seite, die selbst im Netz liegt, darf auf Namen dort weiterleiten, eine als Zahlen geschriebene private Adresse wird immer abgelehnt). Es ist das Ergebnis
  in diesem Moment, keine Verfügbarkeit über die Zeit.

- **Die letzten 30 Tage** als Balken: ein Block je Tag (UTC), grün mit einem Deploy, der live ging, rot mit einem
  fehlgeschlagenen, grau ohne, und eine Zeile wie „2 of 30 days with a failed deploy“. Fahr über einen Block für die Zahlen.
  `historyDays` setzt die Länge (0 lässt den Balken weg). `status.json` hat ihn als `projects[].history`.

Darunter **Letzte Deploys**: die letzten 30, die live gingen oder fehlschlugen, das Neueste zuerst, aus dem Journal der App.
Übersprungene und abgebrochene Deploys bleiben weg. Der Fehlertext aus dem Journal wird nie veröffentlicht.

## Komponenten und Wartungsfenster

Ein Projekt kann **Komponenten** auflisten: Teile, die einzeln geprüft werden, jedes mit eigener Adresse.

```json
{ "name": "app-web", "label": "Website", "components": [
    { "name": "Pages", "url": "https://www.example.com/" },
    { "name": "Login", "url": "https://login.example.com/health" } ] }
```

Die Karte zeigt jede Komponente mit „Site up · HTTP 200“ oder „Site not reachable“. Die `url` des Projekts selbst funktioniert
daneben weiter. Die Komponenten teilen sich das Zeitbudget (`STATUSPAGE_CHECK_BUDGET`) der Prüfungen.

**Was „erreichbar“ heißt**, lässt sich für die `url` eines Projekts mit `expect` eingrenzen: `status` (genau dieser
HTTP-Code, z. B. 418 für einen Health-Check, der so antwortet), `contains` (ein Text, den die Seite enthalten muss;
eine Fehlerseite mit 200 zählt dann als nicht erreichbar: „Seite antwortet, aber nicht mit der erwarteten Seite“) und
`maxMs` (langsamer ist weiter erreichbar, die Karte sagt aber „Seite langsam“).

```json
{ "name": "api", "url": "https://api.example.com/health", "expect": { "contains": "\"ok\":true", "maxMs": 1500 } }
```

**Verfügbarkeit:** Jeder Lauf hängt seine Prüfungen an `checks.jsonl` neben der Seite und behält `uptimeDays` davon
(Vorgabe 90). Jede Karte sagt „99,8 % erreichbar in 30 Tagen“, den 90-Tage-Wert, wenn er abweicht, und wann die Seite
zuletzt nicht erreichbar war; `status.json` hat es als `projects[].uptime` (`d30`, `d90`, `checks`, `lastDown`).
Behalte `checks.jsonl` zwischen den Läufen (das Docker-Cron-Image schreibt jedes Mal in denselben Ordner); ein neuer
Ordner fängt die Zählung neu an.

**Schemas:** `statuspage.schema.json` (die Konfiguration; `"$schema": "https://deploycenter.app/schema/statuspage.schema.json"`
gibt Editoren Vervollständigung und Fehler, die VS-Code-Erweiterung richtet es für `statuspage.json` ein) und
`status.schema.json` (was `status.json` enthält, unter `https://deploycenter.app/schema/statuspage-status.schema.json`).

**Wartungsfenster** sind geplant, also ist eine fehlgeschlagene Prüfung darin kein Ausfall:

```json
"maintenance": [
  { "id": "db-upgrade", "title": "Database upgrade", "start": "2027-01-10T22:00:00Z", "end": "2027-01-11T00:00:00Z",
    "note": "Read-only for a short while.", "projects": ["API"] }
]
```

`start` und `end` sind UTC-Zeiten wie `2027-01-10T22:00:00Z`; das Ende muss nach dem Anfang liegen. `projects` nennt die Namen oder
Beschriftungen, die es betrifft (leer: alle). `id` darf Buchstaben, Ziffern und `. _ -` enthalten; ohne wird sie aus Titel und
Starttag gebildet, also gib eine an, wenn du den Titel vielleicht änderst. Ein Fenster ist **geplant**, bis es beginnt, **aktiv**, bis
es endet, dann **abgeschlossen** und bleibt eine Woche auf der Seite. Solange eines aktiv ist, sagen die betroffenen Projekte
„Maintenance“, und eine Website, die nicht antwortet, sagt „Not reachable during planned maintenance“; sie ist kein Feed-Eintrag
als Ausfall. Die Seite entsteht, wenn der Job läuft, also lass ihn zu Beginn und am Ende eines Fensters (oder stündlich) laufen,
damit sich der Zustand pünktlich ändert. `status.json` hat `maintenance` (die Fenster) und je Projekt `maintenance` (wahr, solange
ein Fenster es betrifft) und `components`; `schema` bleibt 1, da das Ergänzungen sind.

**Einen geplanten Deploy ankündigen.** `maintenance.sh` bearbeitet diese Fenster, du musst das JSON nicht von Hand schreiben:

```bash
integrations/statuspage/maintenance.sh planned --config statuspage.json --for 15m
integrations/statuspage/maintenance.sh add --title "Datenbank-Update" --start 2027-01-10T22:00:00Z --for 2h --project API
integrations/statuspage/maintenance.sh end window-20270110-2200
```

`planned` legt ein Fenster für jeden Deploy an, den du mit `deploys deploy-at` geplant hast, nur für Projekte auf dieser
Seite. Führ es vor jedem `statuspage.sh` aus: Ein neuer Plan erscheint, ein abgesagter verschwindet, und das Fenster endet
von selbst. Deine eigenen Fenster fasst es nie an, es deployt nichts und veröffentlicht nichts, bis die Seite neu gebaut
wird. `end` beendet ein laufendes Fenster oder entfernt eins, das noch nicht begonnen hat; `list` zeigt alle.

## Die Feeds und ihre IDs

`feed.xml` und `feed.json` entstehen aus einer Liste, also sieht ein Leser jeden Eintrag einmal, egal in welchem Format:

| Eintrag | ID |
|---|---|
| Ein Deploy | `urn:deploy-center:<platform>:<name>:<time>` |
| Eine Website, die ausgefallen ist | `urn:deploy-center:check:<platform>:<name>`, und `…:<component>` für eine Komponente. Ohne Datum: Ein Ausfall, der andauert, ist ein Eintrag, nicht ein neuer bei jedem täglichen Lauf. |
| Ein Wartungsfenster | `urn:deploy-center:maintenance:<id>`. Es behält seine ID, wenn es von geplant zu aktiv zu abgeschlossen wechselt; seine Zeit `updated` ändert sich. |

Der Name in einer ID ist die `label` des Projekts, wenn du eine setzt: Eine geänderte Beschriftung ändert ihre IDs einmal. Die Feeds
verlinken auf `baseUrl` (die `feed_url` des JSON-Feeds ist `<baseUrl>feed.json`) und tragen keinen Commit-Text.

## Die Konfiguration: `statuspage.json`

```json
{
  "title": "Acme deploys",
  "description": "What shipped when.",
  "baseUrl": "https://status.example.com/",
  "projects": [
    "app-web",
    "render/worker",
    { "name": "api", "platform": "render", "label": "API", "url": "https://api.example.com/health" }
  ],
  "hideMessages": true,
  "showAuthors": false,
  "timeline": 30
}
```

| Schlüssel | Standard | |
|---|---|---|
| `projects` | keiner | **Die Erlaubnisliste.** Nur diese werden gezeigt, in dieser Reihenfolge. Ein Name, `platform/name` oder ein Objekt mit `name`, `platform`, `label` (wird statt des Namens gezeigt) und `url` (die Prüfung der Website). Ohne sie hört das Skript auf und schreibt nichts. |
| `maintenance` | keiner | Geplante Fenster (siehe oben): `title`, `start`, `end` und optional `id`, `note`, `projects`. |
| `title` | `Deploys` | Titel von Seite und Feed. |
| `description` | leer | Eine Zeile unter dem Titel. |
| `baseUrl` | leer | Wo die Seite liegen wird. Für die Links und IDs des Feeds. Muss eine `http(s)://`-Adresse sein. |
| `strict` | `false` | `true` ist die Einstellung für eine Seite, die jeder sehen darf: Es schließt `hideMessages` ein, verlegt das Skript der Seite in `status.js` (kein Inline-Skript, also hält eine Richtlinie `script-src 'self'`; die Seite trägt eine als Meta-Tag) und ergänzt `noindex`. Standardmäßig aus, damit bestehende Seiten sich nicht ändern. |
| `texts` | keiner | Eigene Worte für jeden Text der Seite: `{"recent": "History", "noDeploys": "Nothing yet."}` ersetzt den Text der gewählten `lang` unter diesem Schlüssel. Nur einfache Zeichenketten. |
| `hideMessages` | `false` | `true` zeigt „Updated“ statt jeder Commit-Nachricht, auf der Seite, im Feed und in `status.json`. Die Beispielkonfiguration setzt es auf `true`: Commit-Nachrichten und die Titel wartender Commits („Als Nächstes“) sind oft nicht für die Öffentlichkeit gedacht. Setz es nur für eine Seite, die du jedem zeigen würdest, auf `false`. |
| `shipped` | `false` | Je Projekt „Zuletzt ausgeliefert“: die Titel der neuesten Pull Requests, die live gingen (aus dem Journal). Aus mit `hideMessages` oder `strict`. |
| `showAuthors` | `false` | Die Autorennamen behalten, die `deploys notes` hinzufügt. |
| `timeline` | `30` | Wie viele Deploys die Zeitleiste behält. |
| `timelinePerProject` | `10` | Höchstens so viele davon je Projekt, damit ein geschäftiges Projekt die anderen nicht aus der Liste drängt. |
| `historyDays` | `30` | Tage im Balken jedes Projekts (0 bis 90; 0: kein Balken). Aus demselben Journal, oder ohne eines aus dem Verlauf der Plattformen. |
| `certs` | `false` | `true`: Jede Karte mit `url` zeigt, wie viele Tage das TLS-Zertifikat dieser Adresse noch gilt (`deploys certs`; nur der Host der `url`, nie andere Adressen der Plattform). Mit `--no-check` nicht gelesen. |
| `uptimeDays` | `90` | Tage an Seitenprüfungen, die `checks.jsonl` für die Verfügbarkeit je Karte behält (0 bis 365; 0: keine). |
| `lang` | `en` | `en` oder `de`: die Texte der Seite, die Titel des Feeds und „Updated“ in `status.json`. Eine Liste, `["en", "de"]`, erzeugt beide aus denselben Prüfungen: die erste wie oben, jede weitere mit eigener Seite, eigenen Feeds und eigener `status.json` in einem Ordner mit ihrem Namen (`de/index.html`); die Seiten verlinken sich gegenseitig. Deine eigenen Worte (`title`, `description`, `texts`, Notizen, Wartungstitel) sind auf beiden gleich. Nimmst du eine Sprache wieder heraus, bleibt ihr alter Ordner liegen: lösch ihn. |
| `staleHours` | `48` | Ist die Seite älter als das (der Job, der sie macht, hat vielleicht aufgehört), sagt eine rote Zeile auf der Seite, wie alt sie ist. Braucht Skripte im Browser. |
| `journal` | das der App | Pfad zu einer `journal.jsonl`. `DEPLOYS_JOURNAL` geht vor. Ohne Journal (in CI, auf einem anderen Rechner) kommt die Zeitleiste aus dem Verlauf jeder Plattform, wenn die CLI `deploys history --json` hat. |

Was das Skript nie verlässt: Projekte, die nicht in der Liste stehen, Repos, Commit-SHAs, Fehlertexte, die Adressen der Prüfungen.
Ein Projekt aus der Liste, das sich nicht lesen lässt, erscheint als „Unknown“.

## Das Journal

Die Mac-App schreibt jeden Deploy, der endete, nach `~/Library/Application Support/app.deploycenter.mac/journal.jsonl` (ein
JSON-Objekt je Zeile; siehe `app/Journal.swift`). Die CLI `deploys` allein schreibt keins. Ohne Journal sagt die Zeitleiste „No
deploys recorded yet.“, und der Rest der Seite funktioniert trotzdem.

## Veröffentlichen

Die Ausgabe sind einfache Dateien, also passt jeder statische Host. Erzeuge sie auf dem Mac (wo das Journal liegt) oder in CI.

**GitHub Pages.** Kopiere [examples/statuspage-daily.yml](examples/statuspage-daily.yml) nach `.github/workflows/` in einem Repo mit
deiner `statuspage.json` und setze Settings > Pages > Source auf „GitHub Actions“. Es erneuert die Seite jeden Tag und auf Abruf. Es
braucht dieselben Secrets wie die [Action](../action/README.de.md): `VERCEL_TOKEN`, `RENDER_API_KEY`, und die Variablen `DEPLOYS_VERCEL_TEAM`
und `DEPLOYS_REPOS_JSON` (der Inhalt von `~/.config/deploys/vercel-repos.json`). Für „Als Nächstes“ aus privaten Repos ergänze ein
`DEPLOYS_GH_TOKEN`, das sie lesen darf. Mit einem Secret `DEPLOYS_NOTIFY_URL` (ein Webhook für Slack, Discord, ntfy oder Telegram,
wie bei [notify](../notify/README.de.md)) sagt ein Lauf, dessen Seite sich nicht bauen ließ, das noch am selben Tag in deinem Chat; die alte
Seite bleibt so lange stehen. CI hat kein Journal: Um dort die Zeitleiste zu bekommen, committe eine Kopie als
`status/journal.jsonl`. Vom Mac aus kannst du die Ausgabe auch in einen Branch `gh-pages` pushen:

```bash
integrations/statuspage/statuspage.sh --out /tmp/status
cd /tmp/status && git init -q && git add . && git commit -qm status && git push -f git@github.com:you/status.git HEAD:gh-pages
```

**Netlify Drop.** Führe das Skript aus und zieh dann den Ordner `public/` auf <https://app.netlify.com/drop>. Zum Aktualisieren zieh
den Ordner wieder auf die Seite Deploys der Site.

**Jeder statische Host.** Lade die Dateien hoch: S3, Cloudflare Pages, ein Webserver (`rsync -a public/ host:/var/www/status/`). Auf
dem Server läuft nichts.

Um sie täglich vom Mac aus zu erneuern, führe das Skript per launchd oder cron aus und lade danach hoch.

## `status.json` in anderen Tools lesen

`status.json` liegt als einfache Datei auf demselben Host wie die Seite, ein Dashboard oder ein Monitor liest sie
ohne Konto. Jedes Projekt in `projects` hat einen `state`: `live`, `building`, `failed`, `live-failed` (der neueste
Versuch schlug fehl, der davor ist noch live), `never` oder `unknown`, und `waiting` (`true`, wenn Commits gemergt,
aber nicht live sind). Die Beispiele nutzen `https://status.example.com/`; setz die Adresse deiner Seite ein.

**Home Assistant**: ein [RESTful-Sensor](https://www.home-assistant.io/integrations/rest/) in `configuration.yaml`.
Er liest die Datei alle 5 Minuten und gibt zwei Zahlen und die Namen dessen, was fehlschlug:

```yaml
rest:
  - resource: https://status.example.com/status.json
    scan_interval: 300
    sensor:
      - name: "Deploys failed"
        value_template: "{{ value_json.projects | selectattr('state', 'in', ['failed', 'live-failed']) | list | count }}"
      - name: "Deploys waiting"
        value_template: "{{ value_json.projects | selectattr('waiting') | list | count }}"
      - name: "Deploys failed names"
        value_template: "{{ value_json.projects | selectattr('state', 'in', ['failed', 'live-failed']) | map(attribute='name') | join(', ') }}"
```

**Uptime Kuma**: ein Monitor vom Typ „HTTP(s) - Json Query“ auf `https://status.example.com/status.json`, mit diesem
Ausdruck und dem erwarteten Wert `0`. Er geht auf „down“, wenn der neueste Deploy eines Projekts fehlschlug:

```text
$count(projects[state in ["failed", "live-failed"]])
```

Beide lesen nur die Datei. Die Seite ist so frisch wie ihr letzter Lauf (`staleHours`, `generatedAt`); ein Monitor,
der jede Minute prüft, sieht trotzdem den Stand des letzten Laufs.

## An eine gehostete Statusseite senden

`push.sh` geht den umgekehrten Weg: Es setzt den Komponentenstatus bei [Atlassian Statuspage](https://www.atlassian.com/software/statuspage)
oder [Instatus](https://instatus.com) aus den neuesten Builds. Ein Projekt mit fehlgeschlagenem neuestem Build setzt seine
Komponente auf Teilausfall (`failed` in der Konfiguration kann `major_outage` oder `degraded_performance` nennen), ein
laufendes setzt sie auf „operational“ zurück; Projekte im Build oder ohne klaren Stand und alle, die nicht in der
Konfiguration stehen, bleiben unberührt.

```json
{ "provider": "statuspage", "page": "abc123", "components": { "app-web": "cmp1", "api": "cmp2" } }
```

```bash
integrations/statuspage/push.sh --config push.json          # zeigt, was gesetzt würde, sendet nichts
STATUSPAGE_PUSH_KEY=… integrations/statuspage/push.sh --config push.json --yes
```

Ein Schlüssel in `components` ist ein Projektname oder `plattform/name` (`render/app`) für einen Namen, den es auf zwei Plattformen gibt; ein bloßer Name auf zwei Plattformen setzt den schlechteren der beiden Stände und warnt. Der Schlüssel kommt aus `STATUSPAGE_PUSH_KEY` und geht über stdin an curl. `STATUSPAGE_PUSH_API` ersetzt die API-Adresse für einen Testserver (nur https). Bei 429 oder 5xx wird bis zu dreimal wiederholt. Mit `"failAfter": 2` in der Config setzt es einen Ausfall erst, wenn zwei Läufe hintereinander den neuesten Build als fehlgeschlagen sahen (gegen Flattern; die Zähler stehen in `statuspage-push-state.json` im Config-Ordner, `STATUSPAGE_PUSH_STATE` verlegt sie). Die letzte Zeile nennt, wie viele Komponenten gesetzt, nicht gesetzt und zurückgehalten wurden. Das Skript setzt einen Status und deployt nie.
Better Stack wird noch nicht unterstützt (andere API).

## Tests

`integrations/tests/run.sh` führt das Skript gegen ein Stellvertreter-`deploys`, ein Stellvertreter-`curl` und ein Journal aus
Testdaten aus, ohne Netz. `integrations/tests/ops.sh` ergänzt die Komponenten, die Fenster (geplant, aktiv, abgeschlossen, ungültige
Konfigurationen), die IDs beider Feeds und die deutschen Texte, mit fester Uhr (`STATUSPAGE_NOW`). Es prüft die Erlaubnisliste
(nichts anderes sickert durch), `hideMessages` (nirgends Commit-Text), Grenze und Reihenfolge der Zeitleiste, das Escaping und dass
kein Detail aus dem Journal, kein SHA und kein Repo veröffentlicht wird. Noch nicht getestet: ein Lauf gegen echte Konten und der
Beispiel-Workflow auf GitHub.
Alle Zusätze auf einen Blick: [was getestet ist](../README.de.md#was-getestet-wird-und-was-nicht).

## Einstellungen

`STATUSPAGE_RETRY_WAIT` (Sekunden, Standard 2) ist die Pause vor dem zweiten Versuch einer Prüfung. Die Prüfungen schicken den User
Agent `deploy-center-statuspage`, damit der Betreiber einer Website sie erkennen und zulassen kann. Das Journal wird aus
`DEPLOYS_JOURNAL` gelesen, sonst auf einem Mac aus dem Ordner der App und anderswo aus `$DEPLOYS_CONFIG/journal.jsonl` (wie die CLI
es schreibt).
