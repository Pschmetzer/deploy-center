# Team-Modus

Die deutsche Fassung von [TEAM.md](TEAM.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Dieselben Deploy-Regeln auf dem Mac jedes Teammitglieds, ohne Server. Deploy Center hat weiterhin kein Backend:
Die gemeinsamen Einstellungen sind eine Datei in deinem Repo, Freigaben sind GitHub-Reviews oder -Labels, und jeder Mac
liest beides mit seinem eigenen `gh`-Login.

Kürzer und mit Beispielen: [Gleiche Deploy-Regeln fürs ganze Team](https://deploycenter.app/de/anleitungen/gleiche-deploy-regeln-fuers-ganze-team/).

Drei Teile:

1. **Gemeinsame Konfiguration**: `deploy-center.json` im Stammverzeichnis eines Repos.
2. **Beobachter-Modus**: ein Mac (oder ein CI-Job), der nur ansehen, aber nie deployen darf.
3. **Zwei-Personen-Regel**: optional, pro Projekt. Ein Produktions-Deploy braucht die Freigabe einer anderen Person.

> Der Team-Modus hält ein Team konsistent. Er erzwingt nichts. Wer ein Vercel- oder Render-Login hat,
> kann weiterhin aus dem Dashboard deployen. Zum Erzwingen von Regeln nimmst du die Rollen der Plattformen und
> den Branch-Schutz von GitHub. Deploy Center macht den vereinbarten Weg zum einfachen Weg und hält
> jede Ausnahme fest.

## 1. Gemeinsame Konfiguration: `deploy-center.json`

Leg sie ins Stammverzeichnis des Repos, auf den Standard-Branch. `.deploy-center.json` geht auch.
Das Schema ist [`deploy-center.schema.json`](deploy-center.schema.json), auch erreichbar unter `https://deploycenter.app/schema/deploy-center.schema.json` (eine stabile Adresse mit dem richtigen Content-Type). Verweise mit `$schema` darauf, dann
prüft dein Editor die Datei beim Tippen.

```json
{
  "$schema": "https://deploycenter.app/schema/deploy-center.schema.json",
  "version": 1,
  "approvals": 1,
  "health": "/api/health",
  "window": { "days": ["mon", "tue", "wed", "thu"], "from": "09:00", "to": "16:00", "tz": "Europe/Berlin" },
  "projects": {
    "shop-web": { "platform": "vercel", "branch": "main", "health": "/healthz" },
    "shop-api": { "platform": "render", "approvals": 2 },
    "shop-docs": { "platform": "vercel", "approvals": 0 }
  },
  "ignored": ["shop-playground"],
  "groups": { "shop": ["shop-api", "shop-web"] },
  "observers": ["a-github-login"]
}
```

| Schlüssel | Was er bewirkt |
|---|---|
| `$schema`, `version` | Wo der Editor das Schema findet; `version` ist immer 1 |
| `approvals`, `health`, `window`, `freeze` auf oberster Ebene | Standardwerte für jedes Projekt, das aus diesem Repo deployt |
| `projects.<name>` | Ein Vercel-Projekt oder ein Render-Dienst: `platform`, `repo` (Standard: dieses Repo), `branch`, `health`, `window`, `freeze`, `approvals`, `ignored` |
| `ignored` | Wird bei `deploys changed` und `deploy-changed` ausgelassen |
| `groups.<name>` | Projekte, die zusammen deployt werden, in Reihenfolge. `deploys deploy shop` startet `shop-web`, sobald `shop-api` live ist |
| `observers` | GitHub-Logins, die ansehen, aber nicht deployen dürfen |
| `iphone` | Was die iPhone-App darf: `allowDeploy`, `hours`, `allowRollback`, `biometricsOnly`, `maxBulk`, `breakGlassPerDay` (unten); Deploys am Mac lesen es nicht |
| `releaseTrain` | Feste Tage und eine Uhrzeit, zu denen das Team gemeinsam ausliefert; `deploys release-train` zeigt die nächsten (unten) |
| `requireRollbackPlan` | `true` oder eine Zahl von Tagen: ein Produktions-Deploy braucht einen erfolgreichen davor, zu dem er zurückrollen kann (unten) |
| `changeNoteTemplate` | Das Format des Teams für eine Change-Notiz in der iPhone-App; noch zeigt sie keine Ansicht ([Change-Management](CHANGE-MANAGEMENT.de.md)) |
| `projects.<name>.freezeExempt` | `true`: der Freeze auf oberster Ebene dieser Datei gilt für dieses Projekt nicht (unten) |
| `approvalsValidHours`, `approvalsFromGroups`, `approverGroups`, `blockOnChangesRequested`, `dismissStale` | Wie lange eine Freigabe gilt und was eine Bitte um Änderungen bewirkt (Teil 3) |
| `projects.<name>.checks` | Pfade, die nach einem Deploy abgefragt werden (`deploys verify`) |
| `changeClasses` | Eigene Größengrenzen für einen Standard-Change: `{"maxFiles": 80, "maxLines": 2000}`, oben oder je Projekt. Ein größerer Change ist ein normaler. Ohne Angabe gilt `maxFiles` 30 und `maxLines` 500; Lockfiles und erzeugte Dateien zählen nicht als Zeilen. Gelesen von `deploys cab` und den Freigaben am iPhone; nichts wird gestoppt, und `overrides.json` zählt hier nicht |
| `cooldownMinutes` | Ein Produktions-Deploy wartet, bis der neueste Commit so viele Minuten alt ist; `--force` mit Grund geht daran vorbei (`deploys change`) |
| `requireTicket`, `previewPolicy`, `rollbackPolicy`, `bulkPolicy`, `exceptions` | Was Previews, Rollbacks und viele Projekte auf einmal brauchen, ein Ticket in der Änderung und Ausnahmen mit Ende ([POLICY.de.md](POLICY.de.md)) |

`health` und `window` werden hier gespeichert und angezeigt. Die Prüfungen für sicheres Deployen nutzen sie (Health-Check
nach einem Deploy, Deploy-Fenster). Diese Datei legt nur fest, was sie sind.

### Ein gemeinsamer Freeze

`freeze` sperrt Deploys für eine Zeitspanne auf jedem Mac, der die Datei liest, egal was das Fenster sagt:

```json
"freeze": [
  { "from": "2026-12-20", "to": "2027-01-06", "reason": "Feiertage", "tz": "Europe/Berlin" },
  { "from": "2026-11-27 15:00", "to": "2026-11-27 23:00", "reason": "Launch" }
]
```

Feiertage brauchen keine Daten: `{ "holidays": "DE-BY" }` sperrt jeden gesetzlichen Feiertag dort den ganzen Tag, vom
Vorjahr bis zum nächsten Jahr (`deploys holidays` listet sie). Der Wert ist `DE` (bundesweit), `DE-<Land>`, `AT`, `CH`
oder `US`; Es gilt die Liste von
`deploys holidays`: örtliche Feiertage (8. August in Augsburg) und in den USA die Ersatztage (Montag, 5. Juli 2027)
fehlen; sie gehören als Freeze mit Datum dazu. `reason` ersetzt den Namen des Feiertags und `tz` setzt die Zeitzone des Tages. Ein Wert, der sich nicht lesen
lässt, sperrt auf dem Mac alle Deploys und ist auf dem iPhone ein Fehler der Datei (ebenso bei einem Deploy Center, das
diesen Schlüssel noch nicht kennt).

`from` und `to` zählen beide mit: ein Datum heißt der ganze Tag, ein Datum mit `HH:MM` diese Minute, in `tz` (Standard
UTC). Auf oberster Ebene gilt er für jedes Projekt des Repos, unter `projects.<name>` für eines. Freezes addieren sich:
einer in `overrides.json` auf deinem Mac sperrt mehr, und nichts hebt einen aus der gemeinsamen Datei auf. Während eines
Freezes lehnen `deploys deploy`, `deploy-changed`, geplante Deploys und die App mit Grund und Ende ab; `--force "warum"`
geht durch und landet im Journal, wie bei einem geschlossenen Fenster. `deploys freeze-breaches` (im Repo, oder mit
`--file`) zeigt Produktions-Deploys und Rollbacks, die das Journal während eines Freezes dieser Datei zeigt. Einer mit
einem `--force` in den 6 Stunden davor gilt als Notfall-Zugang und steht gesondert; die übrigen kamen aus dem Dashboard
des Anbieters, per git push oder von einem Mac, der die Datei nicht gelesen hat.

`"freezeExempt": true` unter `projects.<name>` hebt den Freeze auf oberster Ebene derselben Datei für dieses Projekt auf,
etwa für eine Doku-Seite, die auch im Freeze live gehen darf. Ein Freeze im eigenen Eintrag, in einer anderen Datei oder in
`overrides.json` gilt weiter; auf deinem Mac wird `freezeExempt` nicht beachtet, er kann also keinen Freeze aufheben.

### Ein Weg zurück vor jedem Produktions-Deploy

`"requireRollbackPlan": true` (auf oberster Ebene oder unter `projects.<name>`) lehnt einen Produktions-Deploy ab, wenn
weder das Journal noch der Anbieter (was gerade live ist) einen erfolgreichen Produktions-Deploy dieses Projekts zeigt, zu dem man zurückrollen kann; eine Zahl (`30`)
verlangt zusätzlich, dass er höchstens so viele Tage alt ist. Der erste Deploy eines Projekts geht mit `--force "erster
Deploy"` durch und landet im Journal. Ein Projekt kann mit `false` den Standard seiner Datei senken; `overrides.json` auf
deinem Mac kann ihn nur einschalten oder weniger Tage verlangen. Den ganzen Ablauf beschreibt
[Change-Management](CHANGE-MANAGEMENT.de.md).

### Ein Release-Zug

`releaseTrain` legt feste Tage und eine Uhrzeit fest, zu denen das Team gemeinsam ausliefert:

```json
"releaseTrain": { "days": ["wed"], "at": "14:00", "tz": "Europe/Berlin", "projects": ["shop-web", "shop-api"] }
```

`deploys release-train` (im Repo, oder mit `--file`) zeigt die nächsten Abfahrten; eine in einem `freeze` auf oberster
Ebene derselben Datei steht als ausgelassen da, mit Grund. Ohne `projects` fährt jedes nicht ignorierte Projekt der Datei
mit. Es zeigt nur: nichts deployt von selbst, ein Zug fährt, wenn jemand `deploys deploy` ausführt. Der Code der iPhone-App
hat dieselben Regeln (`ios/App/ReleaseTrain.swift`, gegen dieselben Fälle getestet), aber noch zeigt kein Bildschirm der
App den Zug.

### Was die iPhone-App darf

`iphone` (auf oberster Ebene, oder unter `projects.<name>` für ein Projekt) begrenzt Produktions-Deploys aus der iPhone-App:

```json
"iphone": { "allowDeploy": true, "hours": { "days": ["mon", "tue", "wed", "thu", "fri"], "from": "09:00", "to": "17:00", "tz": "Europe/Berlin" } }
```

`allowDeploy: false` lehnt sie ab; `hours` (ein Fenster oder eine Liste davon) erlaubt sie nur darin. Ein Rollback vom
iPhone bleibt erlaubt, weil damit ein schlechter Deploy rückgängig gemacht wird, außer `allowRollback` ist `false`.
`biometricsOnly: true` verlangt Face ID oder Touch ID statt des Gerätecodes. `maxBulk` begrenzt einen Sammel-Deploy vom
iPhone (1 bis 100 Projekte), und `breakGlassPerDay` (0 bis 10, nicht gesetzt: nie) erlaubt dem iPhone so oft am Tag einen
Deploy durch einen Freeze oder ein geschlossenes Fenster, jedes Mal mit einem geschriebenen Grund, der als
`deploy.breakglass` in sein Audit-Log geht (`deploys audit list --action force` zeigt sie neben den `--force`-Deploys des
Macs). Break Glass übergeht nie einen Beobachter, eine fehlerhafte Datei, `allowDeploy: false` oder fehlende Freigaben. Die
iPhone-App hat für Break Glass noch keine Oberfläche: Die Regel wird gelesen, aber einen Knopf für einen Notfall-Deploy
gibt es heute nicht. Die
Schlüssel eines Projekts ersetzen die der obersten Ebene einzeln. Ein Team mit Bereitschafts-iPhone könnte schreiben
(erfundene Namen):

```json
{
  "approvals": 1,
  "observers": ["intern-one"],
  "iphone": { "allowDeploy": false, "allowRollback": true, "biometricsOnly": true },
  "projects": {
    "shop-web": { "iphone": { "allowDeploy": true, "maxBulk": 3, "breakGlassPerDay": 1,
                              "hours": { "days": ["mon", "tue", "wed", "thu", "fri"], "from": "08:00", "to": "18:00", "tz": "Europe/Berlin" } } }
  }
}
```

Die iPhone-App entscheidet nach diesen Regeln (`ios/App/TeamRules.swift`, dieselben Testfälle wie die CLI): Sie liest die
Datei vor jedem Produktions-Deploy, Sammel-Deploy und Rollback von GitHub (`ios/App/DeployGate.swift`); ihre Rolle und die Grenzen des MDM gelten auch.
Deploys am Mac lesen den Schlüssel nicht; `deploys team validate` und das Schema prüfen ihn, und `deploys team ask` zeigt
ihn. In `overrides.json` kann dieser Mac nur verschärfen: Deploys oder Rollbacks vom Handy abschalten und Biometrie
verlangen, nie umgekehrt, und Zeiten, `maxBulk` oder `breakGlassPerDay` nicht ändern.

### Links: Runbook, Monitoring, Vorfall-Werkzeug, Kontakt

Fünf freiwillige Adressen (`runbookUrl`, `monitoringUrl`, `dashboardUrl`, `incidentUrl`, `contactUrl`), oben (für jedes Projekt des Repos) oder unter `projects.<name>` (die des Projekts gewinnen):

```json
"runbookUrl": "https://wiki.example.com/runbooks/shop",
"monitoringUrl": "https://app.datadoghq.com/dashboard/abc",
"dashboardUrl": "https://grafana.example.com/d/shop",
"incidentUrl": "https://example.pagerduty.com/services/P123",
"contactUrl": "https://crm.example.com/customers/nord"
```

Jede ist `https://`, ohne Benutzer oder Passwort, höchstens 500 Zeichen (`deploys team validate` und das Schema prüfen
das). Die iPhone-App zeigt sie in den Details eines Projekts, das Runbook zuerst, wenn das Projekt fehlschlug;
`deploys open <projekt> runbook` (oder `monitoring`, `dashboard`, `incident`, `contact`) öffnet dieselbe Adresse am Mac.
Links öffnen nur eine Seite: Es wird nichts angemeldet und nichts gesendet. Das MDM einer Firma kann nur bestimmte Hosts
erlauben (`allowedLinkHosts`); ein Link zu einem anderen Host wird nicht gezeigt.

### Schweregrade

`severities` gibt SEV1 bis SEV4 die Worte des Teams; die iPhone-App zeigt sie, wenn ein Vorfall einen Schweregrad bekommt:

```json
"severities": { "sev1": "Für alle Kunden ausgefallen", "sev2": "Kasse oder Anmeldung kaputt", "sev3": "Langsam, oder es gibt einen Umweg", "sev4": "Kosmetisch" }
```

### Welche Repos gelesen werden

`deploys` liest die Datei im Repo jedes Projekts:

- jedes Repo in `~/.config/deploys/vercel-repos.json` (gemerkt, als Auto-Deploy ausgeschaltet wurde),
- das Repo eines Render-Dienstes, wenn er deployt wird,
- jedes Repo, das du hinzufügst: `deploys team add owner/repo`. Ein neues Teammitglied fängt hier an. Die Datei ordnet
  die Projekte des Teams ihren Repos zu, damit es deployen kann, ohne vorher etwas zu trennen,
- jedes Repo, das in `overrides.json` unter `projects.<name>.repo` steht.

Jede Datei wird mit `gh api repos/<repo>/contents/deploy-center.json` gelesen und zehn Minuten lang
in `~/.config/deploys/team-cache/` gehalten. Ist GitHub nicht erreichbar, wird die gespeicherte Kopie benutzt und
als veraltet markiert. Eine kaputte Datei (kein JSON-Objekt) ersetzt nie eine gute Kopie: Die Kopie zählt weiter, und
`config`, `team doctor` und die App nennen den Fehler. Gibt es keine gute Kopie (kaputt, Rate-Limit, kein Zugriff), wird
ein Produktions-Deploy abgelehnt, wenn die Datei im Repo des Projekts liegt oder in einem an diesem Mac genannten Repo
(`team add`, `overrides.json`); `--force "reason"` geht darüber hinweg und steht im Team-Journal. Ein nie angemeldetes
`gh` zählt nicht. Jetzt neu lesen kannst du mit `deploys team refresh` oder `deploys config --refresh` (oder `DEPLOYS_TEAM_REFRESH=1` bei jedem Befehl); das Alter des Caches ist `DEPLOYS_TEAM_TTL` Sekunden (Standard 600). Die erneute Abfrage einer unveränderten Datei kostet kein GitHub-Kontingent (ETag). Der Ordner gehört nur dir (Modus 700), weil sein Inhalt Freigaben und Beobachter festlegt. `deploys team refresh` nennt auch ein gemerktes Repo, das kein GitHub-`owner/name` ist (ein GitLab-Pfad), mit Grund.

Die Deploy-Gates (`breakGlassTeams`, `requireSignedCommits`, `requireTicket`, `cooldownMinutes`) lesen nur diese geteilten Dateien, nie eine `deploy-center.json` aus dem Ordner, in dem du `deploys` startest: Sonst könnte ein Checkout des zu deployenden Codes seine eigenen Regeln abschalten. `deploys team whoami` und die übrigen Identity-Befehle nehmen weiter eine Datei im aktuellen Ordner. Bei mehreren geteilten Dateien kann eine nicht abschalten, was eine andere verlangt: Jede Datei kann signierte Commits oder ein Ticket fordern, der längste Cooldown zählt, und `--force` nimmt `breakGlassTeams` aus der Datei des deployten Repos, sonst musst du jede Datei mit dieser Liste erfüllen.

`deploys team explain <Schlüssel>` sagt, was ein Schlüssel bedeutet und was er annimmt (`iphone.allowDeploy` für einen verschachtelten; ohne Schlüssel alle), aus den Beschreibungen im Schema (englisch). `deploys team validate deploy-center.json` prüft eine Datei vor dem Commit (unbekannte Schlüssel, falsche Typen; ohne Netz). `deploys team doctor` liest jedes gemeinsame Repo neu und sagt, wer du bist, welche Dateien nicht lesbar sind und was darin falsch ist. Beide enden mit 1, wenn etwas nicht stimmt. Kennt der Computer zwei Projekte mit einem Namen (Vercel und Render oder zwei Render-Workspaces), weist `validate` außerdem darauf hin, dass der Eintrag der Datei für beide gilt.

**Die Datei festhalten.** `deploys team pin owner/repo` liest die `deploy-center.json` dieses Repos aus einem Commit (dem
gerade neuesten auf dem Default-Branch oder dem Hash, den du angibst) statt vom Kopf des Branches. Ein späterer Push ändert
dann an diesem Mac keine Regel, bis du `team pin` erneut aufrufst; `team pin owner/repo --remove` geht zurück zum Branch.
Auch strengere Regeln aus neueren Commits zählen so lange nicht. `team list` und `team refresh` zeigen den Pin. Er ist eine
Einstellung dieses Macs (`team-pins` im Config-Ordner); die iPhone-App liest den Default-Branch. Ein festgehaltener Commit,
der nicht lesbar ist (umgeschriebene Historie), ist ein Fehler und nie „keine Datei“.

`deploys team invite` druckt die drei Zeilen für eine neue Person im Team (die CLI installieren, `deploys team add` für jedes gemeinsame Repo, `deploys team doctor`). Es installiert nichts und nennt niemanden.

### Reihenfolge beim Zusammenführen

Das Unterste zuerst. Eine spätere Ebene gewinnt:

1. was die Plattform sagt (Repo und Branch eines Render-Dienstes)
2. die Standardwerte der obersten Ebene der Repo-Datei
3. der Eintrag der Repo-Datei für das Projekt (`projects.<name>`, `ignored`)
4. dieser Mac: `vercel-repos.json` (Repo, Branch), `ignored.json`, `window.json`, dann
   `overrides.json` (gleiche Form wie die Repo-Datei, nur für diesen Mac)

Die Ausnahmen: Diese Werte lassen sich auf diesem Mac nur **verschärfen**, nie lockern.

- `approvals`, `approvalsByDay`, `approvalsFromGroups`: Eine lokale Zahl zählt nur, wenn sie höher ist. Um an einer
  fehlenden Freigabe vorbeizukommen, nimm `--force "reason"`, was ins Journal geschrieben wird.
- `approvalsValidHours`: nur kürzer. `requireRollbackPlan`: nur an, oder weniger Tage.
- `dismissStale`, `membersOnly`, `approvalComment`, `blockOnChangesRequested` und die `true`/`false`-Regeln unter
  „Weitere Regeln“: nur an.
- `iphone`: nur Deploys oder Rollbacks vom Telefon ausschalten, Biometrie verlangen oder `approvals` setzen.
- `sensitivePaths`: nur mehr Pfade. `maxDeploysPerDay`: nur weniger. `bakeMinutes`, `minMinutesBetweenDeploys`,
  `noDeployAfterFailureMinutes`: nur länger. `revertsNeedApproval`: nur strenger (`true`, dann `"incident"`, dann `false`).
  Eine Umgebung, die das Team nennt (`requireStaging`, `lockWhileBuilding`), bleibt.
- `observers`, `freeze`, `quietDays`: Sie addieren sich. Ein Mac kann etwas hinzufügen, aber nichts entfernen.
- Sperrzeiten in `window.json` (`deny`, das schreibt `deploys freeze`) gelten zusätzlich zum gemeinsamen `window`; sie
  ersetzen es nie.

`freezeExempt`, `hotfixApprovals`, `production` und `approverGroups` in den Dateien dieses Macs werden ignoriert.

`deploys ignore <p> --undo` bei einem Projekt, das die Team-Datei ignoriert, schreibt `"ignored": false` in
`overrides.json`, sodass dieser Mac es wieder mitzählt.

### Das Ergebnis ansehen

```bash
deploys config
```

```bash
deploys config --json
```

Jeder Wert wird als `{"value": …, "from": …}` angezeigt. `from` ist `owner/repo:deploy-center.json`,
`vercel-repos.json`, `ignored.json`, `window.json`, `overrides.json`, `platform` oder `default`.
Das JSON listet außerdem die gefundenen Dateien (`sources`, mit `stale` und `error`), die Gruppen, die
Beobachter, wer du auf GitHub bist (`me`) und ob dieser Mac ein Beobachter ist (`readonly`).

```bash
deploys config --report
```

Der Prüfbericht nennt die gelesenen gemeinsamen Dateien samt Zeitpunkt und jede Einstellung, bei der dieser
Mac vom Team abweicht, mit der Datei, aus der sie kommt (`overrides.json`, `window.json`, `ignored.json`,
`vercel-repos.json`). Ein lockererer Wert für eine Regel, die dieser Mac nur verschärfen kann, zählt nicht
und steht nicht darin. Die App zeigt dasselbe unter Einstellungen → Team.

### Die Datei schützen: CODEOWNERS

In einem Monorepo sucht die iPhone-App zuerst im Ordner des Projekts (Root Directory bei Vercel, `rootDir` bei Render).
Eine Datei dort gilt auf dem iPhone **anstelle** der Datei in der Wurzel, nicht zusätzlich. CLI und Mac-App lesen nur
die Datei in der Wurzel. Ein zentrales `teamFileRepo` (MDM) wird nur in seiner Wurzel gelesen.

**Eine Datei für jedes Projekt (CLI).** Setze `DEPLOYS_TEAM_FILE_REPO=owner/name` oder schreibe nur `owner/name` (den Wert allein) in die Datei
`team-file-repo` im Konfigordner (die Mac-App und geplante Jobs erben die Variablen deiner Shell nicht; die Variable geht
vor der Datei). Dann zählt nur die Datei an der Wurzel dieses Repos, für jedes Projekt, und keine Datei eines
Projekt-Repos wird gelesen: wie das verwaltete `teamFileRepo` des iPhones. Ihre Einträge unter `projects` gelten nach
Namen. Ist das Repo nicht lesbar und keine frühere
gute Kopie da, hat es keine Datei oder ist der Wert kein `owner/name`, wird ein Produktions-Deploy abgelehnt
(`--force "Grund"` geht daran vorbei, im Journal vermerkt).

Wer `deploy-center.json` ändern kann, ändert die Regeln. Den Default-Branch schützen (die Datei wird nur von dort gelesen,
nie aus einem anderen Zweig) und die Datei den Team-Admins geben:

```text
# .github/CODEOWNERS
/deploy-center.json   @your-org/deploy-admins
# Monorepo: die iPhone-App liest auch eine Datei im Ordner eines Projekts
deploy-center.json    @your-org/deploy-admins
.deploy-center.json   @your-org/deploy-admins
```

Mit „Require review from Code Owners“ im Branch-Schutz ändert sich keine Regel ohne Admin. `deploys team doctor` weist
auch auf riskante Einstellungen hin: ein Projekt, das ohne Freigabe nach Production geht, während andere eine brauchen,
und eine Datei mit Freezes, von denen keiner das kommende Jahresende (24. Dezember bis 1. Januar) abdeckt. Er sagt,
wenn der Default-Branch nicht geschützt ist oder keine CODEOWNERS-Zeile die Datei abdeckt (`--json` für Skripte). Ein Pull Request, der die Datei ändert, lässt sich in CI mit `deploys team validate` prüfen
([integrations/action/examples/team-lint.yml](../integrations/action/examples/team-lint.yml)); `deploys policy diff`
zeigt, was die Änderung für welches Projekt bedeutet.

Jeder Mac sagt außerdem einmal, wenn eine neuere Fassung der Datei weniger verlangt als die zuvor gelesene (weniger
Freigaben, ein Beobachter oder das Deploy-Fenster weg oder geändert, ein Projekt neu ignoriert, die Datei entfernt);
`deploys team doctor` behält die letzten zehn davon. Es ist nur ein Hinweis, damit niemand überrascht wird: es gelten die
Regeln der neuen Datei.

### iPhone und Mac: wer liest was

| Regel | Mac (`deploys`, App) | iPhone-App |
| --- | --- | --- |
| `approvals`, `approvalsValidHours`, `blockOnChangesRequested`, `approvalsFromGroups`, `dismissStale`, `membersOnly` | ja | ja |
| `freeze`, `window`, `quietDays` | ja | ja |
| `version`, `blockOnCriticalAlerts`, `requireGreenMain`, `requireNoOpenIncident`, `lockWhileBuilding`, `requireStaging` (samt `bakeMinutes`), `maxDeploysPerDay`, `minMinutesBetweenDeploys`, `noDeployAfterFailureMinutes`, `sensitivePaths`, `requireLabel`, `requirePreviewWhenRed`, `requireRollbackPlan`, `requireSignedCommits`, `cooldownMinutes`, `approvalComment` | ja | nicht geprüft: steht eine davon in der Datei (oder eine neuere `version`), verweigert das iPhone einen Produktions-Deploy, vom Mac deployen. Eine ältere iPhone-App kennt keine Regel, die neuer ist als sie selbst: erst aktualisieren, dann die Regel eintragen, oder bis dahin `iphone.allowDeploy: false` setzen |
| `observers` | ja | ja (braucht einen GitHub-Token für den Login) |
| `iphone.allowDeploy`, `iphone.hours` | nein | ja |
| `requireTicket`, `cooldownMinutes` | ja, bei einem Produktions-Deploy (`--ticket OPS-123`; `deploys change`) | `requireTicket`: ja; `cooldownMinutes`: nicht geprüft (oben) |
| `previewPolicy`, `rollbackPolicy`, `bulkPolicy` | nur `deploys policy explain`, noch nicht der Befehl selbst | ja ([POLICY.de.md](POLICY.de.md)) |
| `exceptions` | Ausnahmen für das Fenster ja, beim Deploy und in `deploys policy explain` | ja |
| `--force "Grund"` an fehlender Freigabe oder Fenster vorbei | ja, im Team-Journal | nein: das iPhone übergeht nie |
| `health`, `checks`, `groups` | ja | angezeigt, wo die App sie zeigt |
| `releaseTrain` | ja | noch nicht |
| `hotfixApprovals`, `requireCodeOwner`, `production` | `hotfixApprovals`, `requireCodeOwner`: ja | noch nicht; mit `requireCodeOwner` verweigert das iPhone einen Produktions-Deploy |
| MDM-Einstellungen der Firma | nein | ja, und sie verschärfen nur |

### Vom iPhone freigeben

Der GitHub-Schlüssel der iPhone-App liest nur, und die App schreibt nie ein Review. Freigeben ist ein Review auf GitHub:
in GitHubs eigener App oder Seite. Den Text zum Anfragen gibt `deploys team ask` (nie mit einem Schlüssel darin); die
App hat dafür noch keinen Knopf. Die Freigaben prüft `deploys deploy`, und die iPhone-App vor Face ID ebenso: die Reviews
und Labels des Commits, der live gehen würde, und nur dieser Commit wird deployt (siehe [COMPLIANCE.de.md](COMPLIANCE.de.md)). Einen laufenden Build abzubrechen braucht nie eine Freigabe: So
wird ein falsches Deploy gestoppt. Ein Rollback braucht eine nur, wenn `rollbackPolicy` sie verlangt.

## 2. Beobachter-Modus

Eines davon macht einen Mac (oder einen CI-Job) zum Beobachter:

- die Umgebungsvariable `DEPLOYS_READONLY=1`,
- die Datei `~/.config/deploys/readonly` (`deploys readonly on` / `off`; der Schalter der App unter
  **Einstellungen → Team** macht dasselbe),
- dein GitHub-Login oder ein Team, in dem du bist (`@org/team`), steht in `observers` in einer gemeinsamen Datei.

Die Mitglieder eines Teams werden von GitHub gelesen (`gh` braucht `read:org`) und eine Stunde behalten. Ist ein Team
in `observers` nicht lesbar, weiß niemand, wer darin ist: Dieser Mac ist dann Beobachter.

Ein Beobachter darf jeden Befehl nutzen, der nur liest. Befehle, die etwas bei Vercel,
Render oder GitHub ändern, stoppen, bevor sie irgendetwas aufrufen:

`deploy`, `deploy-changed --yes`, die Verben jedes Providers, die etwas starten, stoppen oder umschalten
(`deploy`, `deploy-json`, `rollback`, `cancel`, `map`, `autodeploy-off`, `autodeploy-on`, z. B.
`vercel deploy` oder `netlify rollback`), `hook deploy` sowie `autofix` und `guard` (beide auch mit
`--only`; jeder ist mit `--dry-run` erlaubt).

```
Error: Observer mode (DEPLOYS_READONLY is set): "deploys vercel deploy" changes something and is refused. Observers can look, not deploy. To deploy from here: unset DEPLOYS_READONLY.
```

Die eigenen Einstellungen dieses Macs bleiben erlaubt: `ignore`, `team add`, `readonly`, Schlüssel und Logins.
Der Beobachter-Modus schützt die Plattformen, nicht deine Sicht auf sie. In der App sind die Deploy-Buttons
ausgeblendet, und die Fußzeile zeigt **Beobachter**.

## 3. Zwei-Personen-Regel

Setze `"approvals": 1` (oder mehr) für ein Projekt oder ein ganzes Repo. Ein Produktions-Deploy dieses Projekts
braucht dann so viele Freigaben für genau den Commit, der deployt wird, von anderen Personen als
der, die deployt. Der geprüfte Commit ist im Deploy festgenagelt, sodass ein Push, der während der Prüfung eintrifft,
nicht ohne Freigabe live geht.

Jedes davon zählt einmal pro Person:

- **Ein zustimmendes PR-Review** an einem Pull Request, zu dem der Commit gehört. Nur das neueste Review
  dieser Person zählt. Eine Zustimmung, die später auf „Changes requested“ geändert wurde, zählt nicht.
- **Das Label `deploy-approved-by:<login>`** an diesem Pull Request oder an einem offenen Issue, dessen Titel
  oder Text den Commit nennt (mindestens seine ersten 12 Zeichen). Es zählt nur, wenn `<login>` das Label selbst
  gesetzt hat; das wird aus den Ereignissen des Issues gelesen. Jeder kann ein Label mit dem Namen einer anderen Person
  anlegen, also beweist das allein nichts. Nimm das für Commits, die ohne PR kamen.

Deine eigenen Reviews und Labels zählen nie. Previews brauchen keine Freigabe.

```bash
deploys deploy shop-web
```

```
Approvals for shop-web at 3f2a9c1 (acme/shop:deploy-center.json):
  Found none. Your own reviews and labels do not count.
  Any of these counts:
    - an approving review on PR #42 (https://github.com/acme/shop/pull/42)
    - the label deploy-approved-by:<their login> on that PR, or an open issue in acme/shop that names 3f2a9c1d84b7, added by that person
  Or, deliberately: deploys deploy shop-web --force "reason" (written to the team journal)
Error: shop-web needs 1 approval(s) from someone other than you (a-login) before 3f2a9c1 goes live.
```

Dieselbe Prüfung läuft überall, wo Produktions-Deploys starten: `deploys deploy`, `deploy-changed --yes`,
`vercel deploy`, `render deploy` und die Buttons der App. Die App zeigt das Ende der Meldung;
die ganze Meldung steht in ihrem Protokoll (Einstellungen → Hilfe → Fehlerprotokoll öffnen).

Sie gilt bei jedem Host, auch bei Netlify, Cloudflare Pages, einem Deploy-Hook und den anderen. Manchen lässt sich
nicht sagen, welchen Commit sie bauen: Dort wird der Kopf des Branches geprüft, und ein Push zwischen Prüfung und
Build wird mitgebaut.

In `deploy-changed --yes` ist ein Projekt, dem Freigaben fehlen, kein fehlgeschlagener Start: Es wird als
übersprungen aufgeführt, die anderen starten, und der Lauf endet mit 0 (mit `--strict` mit 2).

### Von der Freigabe zum Deploy, Schritt für Schritt

Was `deploys deploy <projekt>` vor einem Produktions-Deploy prüft, in dieser Reihenfolge (`team_gate` in
`lib/team.sh`). Der erste Schritt, der nein sagt, hält es an; bis dahin wurde nichts gestartet.

```text
1. Beobachter?                  schauen, nicht deployen                          Halt
2. breakGlassTeams, signierte Commits, requireTicket, cooldownMinutes            Halt (--force, wo es das sagt)
3. Freeze oder Deploy-Fenster   jetzt zu                                         Halt, oder --force "Grund"
4. requireRollbackPlan          kein früheres Produktions-Deploy als Rückweg     Halt, oder --force "Grund"
5. Strengere Regeln (POLICY.md) können es aufhalten oder ändern, was es braucht
6. Wie viele Freigaben          approvals, approvalsByDay                        0: Deploy, sonst nichts zu prüfen
7. GitHub lesen                 Reviews und deploy-approved-by-Labels            nicht lesbar: Halt (nie „keine Freigaben“)
8. Zählen                       nicht deine, kein Bot, mit Schreibrecht; approvalsValidHours,
                                dismissStale, membersOnly, approvalComment
9. Änderungen angefordert?      blockOnChangesRequested                          Halt, oder --force "Grund"
10. Genug?                      ja: der freigegebene Commit geht live, im Journal
                                nein: abgelehnt, „Waiting for approval: n of m“ im Journal, oder --force "Grund"
```

Der freigegebene Commit ist der Commit, der live geht: das Deploy ist auf ihn festgelegt. Ein Preview-Deploy folgt
`previewPolicy`, ein Rollback `rollbackPolicy`. Beide wendet wie `bulkPolicy` die iPhone-App an; am Mac kennt sie bisher
nur `deploys policy explain`.

### Freigaben, die ablaufen

`"approvalsValidHours": 24` (oben oder pro Projekt) lässt eine Freigabe 24 Stunden nach ihrer Abgabe zählen: die Zeit
des Reviews oder wann die Person das Label gesetzt hat. Eine ältere wird in der Ablehnung genannt („Expired (approvals
count for 24 h): dev-two (review on PR #12, 30 h ago). Ask again.“) und zählt nicht. `overrides.json` auf deinem Mac
kann die Stunden verkürzen, nie verlängern. Das Team-Journal hält fest, wann jede Freigabe gegeben wurde, wie lange
sie zählten und welche abgelaufen waren. Eine Freigabe, deren Zeit GitHub nicht nennt, zählt dann auch nicht.

### Freigaben aus verschiedenen Gruppen

`"approverGroups"` (oben in der Datei) nennt Gruppen von Personen mit ihren GitHub-Logins, und
`"approvalsFromGroups": 2` (oben oder pro Projekt) verlangt Freigaben aus so vielen verschiedenen Gruppen. Jede Gruppe
braucht eine Freigabe, also braucht es auch mindestens so viele Freigaben:

```json
{
  "version": 1,
  "approvals": 1,
  "approverGroups": { "dev": ["dev-one", "dev-two"], "ops": ["ops-one"] },
  "projects": { "shop-api": { "approvalsFromGroups": 2 } }
}
```

Vier Freigaben aus `dev` werden trotzdem abgelehnt: „Groups (approvalsFromGroups): approvals from 2 different groups
of approverGroups count; found 1 (dev). Still open: ops.“ Eine Freigabe von jemandem ohne Gruppe zählt für
`approvals`, nicht für eine Gruppe. Eine Person gehört nur zu einer Gruppe: ein Login in zwei Gruppen (der beide allein
abdecken würde) ist ein Fehler in der Datei. Logins passen unabhängig von Groß- und Kleinschreibung. Eine Gruppe darf
auch ein GitHub-Team nennen (`@org/team`): Seine Mitglieder werden von GitHub gelesen und eine Stunde behalten. Wen
Teams in zwei Gruppen bringen, der deckt nur eine davon ab. Ist ein Team nicht lesbar, bleibt das Deploy zu (`--force`
zählt das Team dann als leer). Bei einem GitLab-Repo zählt ein GitHub-Team niemanden: Nenne die GitLab-Benutzernamen. `overrides.json` auf deinem Mac kann `approvalsFromGroups` erhöhen, nie senken,
und keine eigenen Gruppen mitbringen. Eine Datei, die mehr Gruppen verlangt, als sie nennt, ist nie erfüllbar: das
Deploy bleibt zu, bis die Datei behoben ist, und `--force` kommt an einer kaputten Datei nicht vorbei. Sonst geht
`--force "Grund"` über eine fehlende Gruppe hinweg; das Team-Journal nennt die Gruppen,
die freigegeben haben. `deploys team ask --json` hat `groups` (`need`, `have`, `missing`), und die iPhone-App lehnt
dasselbe Deploy ab (`approval.groups`, [POLICY.de.md](POLICY.de.md)).

### Angeforderte Änderungen halten ein Deploy auf

`"blockOnChangesRequested": true` (oben oder pro Projekt) verweigert ein Produktions-Deploy, solange jemand mit
Schreibrecht in einem Pull Request des Commits Änderungen angefordert hat, egal wie viele Freigaben es gibt: „Für
shop-web wurden Änderungen angefordert von dev-two (changes requested on PR #13)“. Es zählt das neueste Review dieser
Person: eine spätere Freigabe oder ein Verwerfen hebt es auf, ein Kommentar nicht. Deine eigene Anforderung hält dich
nicht auf. `overrides.json` auf deinem Mac kann es einschalten, nie aus. `--force "Grund"` geht darüber hinweg; das
Team-Journal nennt, wer Änderungen angefordert hat. Die iPhone-App verweigert genauso.

### Freigaben nur für den neuesten Commit

`"dismissStale": true` (oben oder pro Projekt) zählt eine Freigabe nur für den neuesten Commit ihres Pull Requests.
Ein Review zählt nur, wenn GitHub den Commit nennt, den es gesehen hat, und das die Spitze ist (ohne den Schalter zählt
ein Review ohne Commit weiter). Ein Label `deploy-approved-by:` an einem Pull Request zählt nur, wenn es nach dem
Commit an der Spitze gesetzt wurde: Wer nach einer Freigabe pusht, braucht eine neue. Ein Label an einem Issue, das den
Commit nennt, bleibt, denn es nennt genau diesen Commit. `overrides.json` auf deinem Mac kann es einschalten, nie aus.
Die iPhone-App zählt genauso.

### Freigaben von Menschen, und nur aus deiner Organisation

Ein Bot gibt nie frei: Ein Review oder ein Label `deploy-approved-by:` von einem Konto, dessen Login auf `[bot]` endet, zählt
nicht, egal was es pushen darf. `"membersOnly": true` (oben oder pro Projekt) zählt nur Mitglieder der Organisation des
Repos: ein Review, wenn GitHub seinen Autor `OWNER` oder `MEMBER` nennt, ein Label, wenn seine Person Mitglied ist (Deploy
Center fragt `orgs/<owner>/members/<login>`; eine Antwort, die es nicht lesen kann, zählt als nein). Ein externer
Mitarbeiter mit Schreibrecht gibt dann nicht mehr frei. In einem Repo einer Person statt einer Organisation zählt damit kein
Label. `overrides.json` auf deinem Mac kann es einschalten, nie aus. Die iPhone-App zählt genauso (`ios/App/TeamRules.swift`).

### Mehr Freigaben an manchen Tagen und vom Handy

`"approvalsByDay": {"fri": 2, "sat": 3, "tz": "Europe/Berlin"}` (oben oder je Projekt) verlangt an diesen Wochentagen mehr
Freigaben: Ein Deploy braucht dann den höheren Wert aus diesem und `approvals`. Der Tag gilt in `tz` (Standard UTC); eine
Zeitzone, die Deploy Center nicht kennt, hält den Deploy zu, bis die Datei stimmt. Ein Tag mit 0 oder ohne Zahl lässt
`approvals` stehen und senkt es nie. `overrides.json` auf deinem Mac kann einen Tag erhöhen, nie senken oder die Zeitzone
ändern. `"iphone": {"approvals": 2}` verlangt dasselbe von einem Deploy aus der iPhone-App: Er braucht dann mindestens so
viele. Der Mac liest es nicht. `deploys team ask` zeigt die Zahl von heute; die iPhone-App rechnet genauso
(`ios/App/TeamRules.swift`).

### Freigaben mit Begründung

`"approvalComment": true` (oben oder pro Projekt) zählt eine Freigabe nur mit einer geschriebenen Begründung, für das
Audit. Ein Review braucht einen Text (ein leeres „Approve“ zählt nicht). Ein Label `deploy-approved-by:` braucht einen
Kommentar derselben Person an diesem Issue oder Pull Request. Freigaben ohne Begründung werden in der Ablehnung und in
`deploys team ask` genannt („Without a reason“), `unexplained` im JSON listet sie; sie zählen nicht. `overrides.json`
auf deinem Mac kann es einschalten, nie aus. Die iPhone-App liest es noch nicht.

### Eine Freigabe aus dem Chat anfragen

`deploys team ask shop-web` sagt, was ein Produktions-Deploy von `shop-web` noch braucht: den Commit an der Spitze
seines Branches, wie viele Freigaben er hat und braucht (abgelaufene mit Namen) und den Pull Request zum Freigeben.
Es startet nichts; die Anfrage steht im Team-Journal (`asked`). `--json` gibt dasselbe als JSON. Mit `blockOnChangesRequested`
nennt es auch, wer Änderungen angefordert hat (`changesRequested` im JSON), und der Commit ist erst `ready`, wenn das
geklärt ist; `integrations/notify/notify.sh --ask` schreibt diese Zeile mit in die Chat-Nachricht. `phone` im JSON sagt, ob die
iPhone-App es in Produktion deployen darf (`allowDeploy`, `hours` und woher sie kommen, aus `iphone`), und der Text nennt
es, wenn das Handy eingeschränkt ist.

`integrations/notify/notify.sh --ask shop-web` schickt das in den Team-Chat (Slack, Teams, Discord, Telegram, ntfy
oder E-Mail), mit dem Pull Request als Knopf. Wer ihn öffnet, gibt dort mit einem Review frei, wie GitHub ihn kennt;
das nächste `deploys deploy shop-web` zählt es (innerhalb von `approvalsValidHours`, falls gesetzt). Ohne Pull
Request öffnet der Knopf den Commit, und die Nachricht nennt den Weg über das Label. Sind die Freigaben da, wird
nichts geschickt.

`deploys approval-wait` listet, was gefragt wurde und nach einigen Stunden noch wartet (`--hours 4`), und postet es mit
`--remind --yes` noch einmal in den Chat. Ist es live, hinterlässt `deploys thanks shop-web --yes` ein Herz an den freigegebenen
Pull Requests.

Ein abgelehnter Deploy fragt von selbst: er steht im Journal (als skipped, mit den Freigaben, die er hat und braucht,
und dem Pull Request), und `integrations/notify/watch.sh` schickt ihn als Ereignis `approval` in den Chat, einmal am
Tag je Commit.

### `--force`

```bash
deploys deploy shop-web --force "hotfix for the checkout outage"
```

Der Grund ist Pflicht. Er landet zusammen mit dem Commit, wer deployt hat und welche Freigaben es gab, in
`~/.config/deploys/team-journal.jsonl`. Freigegebene Deploys werden ebenfalls ins Journal geschrieben. Das Journal
siehst du mit `deploys team journal` (`--json` für die rohen Zeilen). Das Journal liegt auf diesem
Mac. Um das Team zu informieren, füge die Zeile in den PR oder deinen Kanal ein.

### Wer erzwingen darf: `breakGlassTeams`

```json
{ "breakGlassTeams": ["@acme/oncall"] }
```

Mit dieser Liste wirkt `--force` (und der Notfall-Zugang des iPhones) nur für einen Admin (siehe Rollen unten) oder
ein Mitglied eines dieser GitHub-Teams. Alle anderen bekommen eine Ablehnung, und nichts startet. Ohne die Liste bleibt
es wie bisher.

## Personen, Rollen und das Verzeichnis

Deploy Center hat keine eigenen Konten. Wer jemand ist, kommt von den Hosts: der GitHub-Login von `gh` (am Mac) oder
des GitHub-Tokens (am iPhone). In welchen Teams jemand ist, kommt von GitHub, und die Verzeichnis-Synchronisierung einer
Firma (SCIM, aus Entra ID, Okta oder Google) hält diese Teams aktuell. Deploy Center liest sie nur; um jemandem Rechte
zu nehmen, die Person im Verzeichnis aus dem Team entfernen.

```json
{
  "identities": { "dev-one": { "vercel": "devone", "renderDomain": "example.com", "displayName": "Dev One" } },
  "roles": { "@acme/release": "deployer", "@acme/all": "viewer", "dev-two": "admin" },
  "phoneUsers": ["dev-one", "dev-two"],
  "requireSignedCommits": true,
  "allowedWebhookHosts": ["hooks.example.com"]
}
```

- `identities`: wer wer ist über die Hosts hinweg, nach GitHub-Login: der Vercel-Benutzername (ein Deploy, den Vercel
  als von `devone` gestartet zeigt, ist also von dev-one), die E-Mail-Domain bei Render und ein Anzeigename.
  `deploys identity of devone` antwortet `dev-one`; `deploys identity map` ergänzt Journal-Zeilen um `byGithub`.
- `roles`: eine Rolle je GitHub-Team (`@org/team`) oder Login: `viewer`, `deployer` oder `admin`. Die höchste passende
  gilt. Mit einer `roles`-Liste ist, wer zu nichts passt, Beobachter; ohne sie ist jede Person Deployer, wie bisher.
  Sind die Teams nicht lesbar (ein Token ohne `read:org`), gilt nur die Rolle des Logins selbst: im Zweifel zu. Die
  Geräteverwaltung der iPhone-App (`role`) kann die Rolle senken, nie anheben.
- `phoneUsers`: nur diese Logins deployen aus der iPhone-App; alle anderen können schauen (auch kein Zurückrollen,
  Abbrechen oder Neustarten). Die App lehnt ab, wenn sie die Teamdatei nicht lesen kann, oder den Login nicht lesen
  kann, obwohl die Datei `roles` oder `phoneUsers` hat. Nur das Abbrechen eines Builds geht weiter, wenn die Datei
  nicht lesbar ist und die App seit ihrem Start keine mit solchen Regeln gelesen hat.
- `requireSignedCommits` (oberste Ebene): ein Produktions-Deploy wird verweigert, wenn GitHub den Commit, der deployt
  werden soll, nicht als verifiziert zeigt.
- `allowedWebhookHosts`: die Hosts, an die die Webhooks der Repos senden dürfen; `deploys repo-access` nennt die anderen.

`deploys team whoami` (oder `deploys identity`) zeigt deinen Login, deine Teams, die Rolle daraus und ob du vom
iPhone deployen oder eine Regel übergehen darfst. Teams werden eine Stunde behalten.

### Wer was darf

| Aktion | Beobachter | Deployer | Admin |
| --- | --- | --- | --- |
| Projekte, Builds und Logs sehen | ja | ja | ja |
| Eine Preview deployen | nein | ja | ja |
| In Produktion deployen | nein | ja | ja |
| Zurückrollen | nein | ja | ja |
| Einen Build abbrechen | nein | ja | ja |
| Im Freeze oder ohne Freigaben deployen (Notfall-Zugang) | nein | nein | ja |
| Die Teamdatei ändern | nein | nein | ja |

Ein Mitglied eines `breakGlassTeams`-Teams darf den
Notfall-Zugang ebenfalls nutzen. Beobachter sind unabhängig von ihrer Rolle Beobachter.
`scripts/check-roles.py` prüft, dass diese Tabelle (Zeile für Zeile) und die der iPhone-App (`ios/App/Roles.swift`) übereinstimmen.

Diese Rollen wenden die iPhone-App und der Mac (`deploys`) an. Am Mac ist ein Betrachter im Beobachter-Modus: Alles,
was etwas ändert, wird abgelehnt, auch mit `--force`, und steht im Journal. Gibt es mehrere Team-Dateien mit `roles`,
ist Beobachter, wer in jeder davon Betrachter ist; wer in der Datei eines Projekts Betrachter ist, kann dieses Projekt
nicht deployen, abbrechen oder zurückrollen. Ohne `breakGlassTeams` darf auch `--force` nutzen, wer deployen darf.

### Warum jeder Punkt von `deploys org-hygiene`

| Punkt | Warum |
| --- | --- |
| Zwei-Faktor-Anmeldung Pflicht | Ein gestohlenes Passwort allein öffnet dann nichts; ohne Pflicht reicht ein Mitglied ohne 2FA. |
| Jedes Mitglied nutzt 2FA | Zählt die Mitglieder, die die Pflicht noch nicht erfasst (ein Owner sieht sie). |
| Basisrechte lesen oder keine | Sonst kann jedes Mitglied in jedes Repository pushen, auch in die, die deployen. |
| Höchstens drei Owner | Owner können die Organisation löschen, ihre Einstellungen ändern und Schutz entfernen. |
| Keine öffentlichen Repos durch Mitglieder | Ein versehentlich öffentliches Repository veröffentlicht Code und manchmal Geheimnisse. |
| Keine externen Mitarbeiter | Personen außerhalb der Organisation erfasst weder ihr Verzeichnis noch SSO noch das Offboarding. |

## Weitere Regeln

Jede davon ist aus, bis `deploy-center.json` sie nennt, oben oder je Projekt (`docs/deploy-center.schema.json` hat
alle). Jede hält nur einen Produktions-Deploy auf, und `deploys deploy` prüft jede, bevor etwas startet
(`lib/teampolicy.sh`). `--force "warum"` geht an jeder vorbei und schreibt Regel und Grund ins Team-Journal; eine
Ablehnung steht als `skipped` im Journal. Was eine Regel nicht lesen kann (GitHub nicht erreichbar, kein Zugriff auf die
Alerts), gilt als nicht erfüllt: sie sperrt. Die `overrides.json` dieses Macs kann die `true`/`false`-Regeln nur
einschalten, nie aus (`production` wird dort ignoriert).

| Schlüssel | Hält einen Produktions-Deploy auf, wenn |
|---|---|
| `blockOnCriticalAlerts: true` | das Repo einen offenen kritischen Dependabot-Alert hat (`deploys vulns` listet sie) |
| `requireGreenMain: true` | die Checks des neuesten Commits des Produktionszweigs fehlgeschlagen sind oder noch laufen |
| `requireNoOpenIncident: true` | ein Issue mit dem Label `incident` im Repo offen ist (ein Label `sev1`/`SEV-1`/`P1` sagt, wie schlimm) |
| `lockWhileBuilding: true` | ein GitHub-Deployment von `Production` (oder der Umgebung, die statt `true` steht) noch wartet oder baut |
| `requireStaging: true` | derselbe Commit noch kein erfolgreiches GitHub-Deployment auf `Staging` (oder dem genannten Namen) hat |
| `bakeMinutes: 30` | mit `requireStaging`: der Commit kürzer als das auf Staging ist |
| `maxDeploysPerDay: 4` | es heute (UTC) schon so viele Deploys des Projekts gab, gezählt im Journal dieses Macs |
| `minMinutesBetweenDeploys: 15` | der letzte Deploy vor weniger als dieser Zeit startete |
| `noDeployAfterFailureMinutes: 15` | ein Deploy vor weniger als dieser Zeit fehlschlug (ein Rollback wird nie aufgehalten) |
| `requireLabel: "client-approved"` | ein Pull Request zwischen dem Live-Commit und diesem das Label nicht trägt (das Ja von Kunde oder Fachseite zur Vorschau); ein Commit ohne Pull Request hat keins; der Live-Commit lässt sich nicht lesen (lesbar ist er bei Vercel und Render) |
| `requirePreviewWhenRed: true` | das Risiko des Wartenden rot ist (`deploys risk`: Migrationen) und derselbe Commit noch keine fertige Vorschau hat |
| `quietDays: ["2026-12-24"]` | heute einer dieser Tage ist: die Kurzform eines Freeze für den ganzen Tag |

Vercel und Render schreiben für ein verbundenes Repo GitHub-Deployments (Production, Preview und eigene Umgebungen wie
Staging); die liest `requireStaging` und `lockWhileBuilding`, deshalb gelten sie für beide.

Diese Schlüssel ändern stattdessen die Freigaben:

- `sensitivePaths: ["migrations/**", "/infra/", ".github/workflows/"]`: eine Änderung an einem dieser Pfade (wie in
  CODEOWNERS: `/x` ab der Repo-Wurzel, `ordner/` alles darunter, `**` über Ordner hinweg) braucht eine Freigabe mehr.
  Die Pfade sind die der Pull Requests, zu denen der Commit gehört, sonst die des Commits selbst.
- `revertsNeedApproval: false`: ein Revert-Commit (`Revert "…"`, `This reverts commit …`) braucht keine Freigabe, der
  schnelle Weg zurück. `"incident"`: nur solange ein Vorfall mit Label `sev1` offen ist. Ein Rollback auf der Plattform
  braucht nie eine. Die Nachricht allein zählt nicht: Der Commit muss genau den Commit davor zurücknehmen (dieselben
  Dateien wie vor diesem), und beim Anbieter muss einer der beiden live sein. Sonst gelten die Freigaben.
- `hotfixApprovals: 1`: Ein Commit, dessen Pull Request das Label `hotfix` oder `emergency` trägt, braucht stattdessen
  so viele Freigaben (nur je weniger; `approvalsByDay` gilt weiter). Im Journal als Art `hotfix`. Wer Labels setzen
  darf, kann es nutzen; also nur Leuten geben, denen ihr einen Notfall anvertraut.
- `requireCodeOwner: true`: Nur Freigaben eines Besitzers eines geänderten Pfads zählen (`CODEOWNERS`, die letzte
  passende Zeile gewinnt, mit Namen oder als aktives Mitglied eines `@org/team`). Ohne `CODEOWNERS`-Datei, oder wenn die
  geänderten Dateien nicht lesbar sind, zählt keine Freigabe. Die Ablehnung nennt, wer ohne Besitz freigegeben hat.
- `production: true` (je Projekt): Dieser Service ist Produktion. Render kennt kein solches Merkmal; die iPhone-App
  fragt nur für Produktion nach Freigaben.
- `version`: das Format der Datei. Eine Datei mit höherer Version, als dieses `deploys` kennt, wird abgelehnt, auch mit
  `--force`, bis du aktualisierst (sie kann Regeln enthalten, die dieses Skript nicht prüfen kann). Die iPhone-App tut
  dasselbe.

Zwei sind nur für Menschen: `escalation: ["team-web", "platform"]` (wen man anruft, der Reihe nach) und `sbomUrl` (wo
die Software-Stückliste liegt). `deploys changes <projekt>` zeigt die Eskalationskette mit dem Verlauf.

`budget: {"monthlyUsd": 50}` (nur oben) ist der Monatsbetrag des Teams für Vercel-Build-Kosten: `deploys budget` und der Plan
vergleichen damit, und `deploy-changed` warnt darüber. Er hält nichts an. Ein Mac mit eigenem Budget (`deploys budget set`)
nimmt dieses, und das stoppt `deploy-changed --yes`. Bei mehreren Dateien zählt der niedrigste.

Vor dem Commit: `deploys team validate deploy-center.json`. Ein unbekannter Schlüssel ist dort ein Fehler; App und
`deploys` ignorieren ihn, damit eine neuere Datei eine ältere Kopie nicht aussperrt, während `version` der Schalter für
eine Regel ist, die nicht ignoriert werden darf.

## Version der Regeln

`"version": 1` oben in `deploy-center.json` sagt, welche Regeln die Datei nutzt. Ein Mac oder iPhone, das eine
niedrigere Version kennt, verweigert Deploys der Projekte der Datei (auch mit `--force`) und bittet um ein Update: Die
Datei kann eine Regel enthalten, die es nicht prüfen kann. Erhöhe sie nur, wenn du eine Regel nutzt, die sie braucht;
die Versionshinweise sagen, mit welcher Version eine Regel kam.

| Version | Was sich änderte | Was zu tun ist |
| --- | --- | --- |
| 1 | Die erste Version (alle Regeln dieser Seite). | Nichts; eine Datei ohne `version` ist Version 1. |

## Freigaben: fünf typische Fälle

1. **Eine normale Änderung.** `"approvals": 1`: Jemand im Team gibt den Pull Request frei (oder setzt das Label), dann
   darf jede Person deployen.
2. **Eine Migration.** `"sensitivePaths": ["migrations/"]`: Ein Commit, der sie berührt, braucht eine Freigabe mehr.
3. **Ein Revert während eines Ausfalls.** `"revertsNeedApproval": "incident"`: Solange ein SEV1 offen ist, braucht ein
   Revert-Commit von git keine Freigabe. Mit `false` nie.
4. **Ein Rollback.** Ein Plattform-Rollback stellt den vorigen Build wieder her; er braucht `rollbackPolicy.approvals`
   (ab Werk keine) und während eines SEV1 auf dem iPhone keine.
5. **Ein Freeze.** Nichts geht raus; nur `--force` mit Grund (Break-Glass), das im Team-Journal steht.

Ein *Rollback* ändert keinen Code: Der Host liefert wieder einen früheren Build aus. Ein *Revert* ist ein neuer Commit;
er wird gebaut und durchläuft jede Regel wie jeder andere, außer der Freigabe, wenn die Datei das erlaubt.

## Ein Tag mit Deploy Center

- **Morgens:** `deploys morning` fasst die Nacht zusammen: deployt, gescheitert, gemergt und was auf den Livegang wartet.
- **Beim Deployen:** Freigaben, Freeze und Fenster werden geprüft, bevor etwas startet (siehe „Von der Freigabe zum
  Deploy“).
- **Freeze:** `deploys freeze ics` bringt Freezes und ruhige Tage in alle Kalender.
- **Übergabe:** `deploys handover` nennt Fehler, Notizen, Zahlen und das nächste Deploy-Fenster; die Übergabe-Notiz am
  iPhone (in den Auswertungen) nennt, was gescheitert ist, wartet oder baut, und die offenen Vorfälle.
- **Abends:** `deploys evening` nennt die Zahlen des Tages; `deploys team ack` hängt im Team-Journal dieses Macs eine
  Notiz an einen erzwungenen Deploy.

## Gruppen

```bash
deploys deploy shop
```

Das startet die Mitglieder von `groups.shop` der Reihe nach. Jedes wartet, bis das vorherige live ist
(`deploys watch`). Ein Fehler stoppt den Rest. Jedes Mitglied durchläuft die Beobachter- und Freigabe-Prüfungen
für sich.

## Wer was deployt hat

Jede Zeile, die `deploys` ins Journal schreibt, nennt in `by`, wer sie ausgelöst hat: `DEPLOYS_BY`, wenn gesetzt
(ein CI-Job trägt dort den GitHub-Actor ein), sonst dein GitHub-Login, wie `gh` ihn zuletzt nannte (aus dem Cache,
ohne Netz), sonst das Konto auf diesem Mac. `deploys timeline` zeigt es („– by dev-one“), und
`integrations/notify/watch.sh` schreibt es als „Started by“ / „Gestartet von“ in die Nachricht.

Lässt sich niemand sauber benennen, steht dort `unknown`: jede Zeile sagt, wer, auch wenn es nicht bekannt ist.
Gelten für ein Projekt Teamregeln, trägt jede Zeile in `policy` die ersten 16 Zeichen des SHA-256 dieser Regeln: so
lässt sich später zeigen, welche Regeln bei einem Deploy galten (`deploys policy export` gibt sie aus).
`DEPLOYS_CHANGE_CLASS` (`emergency`, `normal` oder `standard`, wie `deploys cab`) landet in `class`, `DEPLOYS_TICKET`
(Buchstaben, Ziffern und `# . _ / -`, z. B. `CHG-1234`) in `ticket`.

Woher ein Start kam, steht in `source`: `DEPLOYS_SOURCE`, wenn gesetzt, ein kurzes Wort in Kleinbuchstaben. Der
MCP-Server setzt `mcp`, die VS-Code-Erweiterung `vscode`, Raycast `raycast`, die GitHub-Action `action` und die `gh`-Erweiterung `gh`; ein
eigenes Skript kann ein eigenes setzen (`DEPLOYS_SOURCE=nightly deploys deploy-changed --yes`). Ohne es kein `source`.

`deploys history <projekt>` hat eine Spalte BY, wo die Plattform sagt, wer einen Deploy gestartet hat: Vercel (der
Nutzer, bei einem Push der Commit-Autor laut GitHub) und Netlify (der Committer).

## Vorfälle

Am Mac sperrt `deploys incident start "<was kaputt ist>" [--rollback <projekt>] [--project <projekt>] --yes` die
Deploys, kann ein Projekt zurückrollen und schreibt eine Postmortem-Vorlage, dazu eine Journalzeile, wenn ein Projekt
genannt ist; `deploys incident end --yes` gibt die Deploys wieder frei.

Auf dem iPhone bietet ein fehlgeschlagenes Projekt in seinen Details **Vorfall starten**. Der Vorfall führt eine
Zeitachse auf dem Telefon: wann der Fehler bemerkt wurde, der Start (mit dem letzten guten Deploy), Rollbacks und Deploys
aus der App, Notizen, der Schweregrad (SEV1–SEV4, in den Worten des Teams aus `severities`), ein Anbieter-Ausfall und wann
es wieder live ist. Daraus teilt die App einen Eskalations-Text („shop ist seit 25 Min. gestört (SEV1), Rollback läuft.“),
einen Statusseiten-Entwurf für Kunden (Untersuchung, Ursache gefunden, Beobachtung, behoben), die Zusammenfassung und eine
Postmortem-Vorlage ohne Schuldzuweisung mit denselben Überschriften wie am Mac. Bei SEV1 schlägt sie vor, Deploys zu
sperren; das Telefon sperrt selbst nichts. Beim Beenden fragt sie nach Auswirkung und vermuteter Ursache. Start und Ende
stehen im Audit-Log der App; Insights zeigt MTTA (von der Fehler-Mitteilung bis zum Start) und MTTR (vom Fehler bis zum
Ende) der letzten 30 Tage; die Übergabe-Notiz nennt offene Vorfälle; ein Vorfall, der einen Tag offen ist, erinnert einmal
am Tag; das Widget „Ausfälle“ markiert ein Projekt mit offenem Vorfall. **Zurückrollen …** an einer Fehler-Mitteilung
öffnet die Rollback-Frage in der App, die weiterhin nach Face ID fragt.

Wer Bereitschaft hat (`deploys oncall`), kommt mit dem Feed des Macs aufs Telefon, samt dem Tag, an dem die nächste Person
übernimmt. **Ich habe Bereitschaft** in den Einstellungen des iPhones lässt Prod-Fehler durch ein stummes Projekt, „heute
stumm“, die Ruhezeiten und einen Fokus (als zeitkritische Mitteilung), bis der Plan übergibt. Auch die Gesundheitswerte
des Macs (`deploys health --no-ci`) kommen mit dem Feed.

## Agenturen und Kunden

Eine Agentur hält mehrere Kunden mit dem auseinander, was schon da ist, und das iPhone gruppiert nach Kunde:

- **Konten.** Ein Vercel-Team oder Render-Workspace je Kunde, jedes mit eigenem Schlüssel und Etikett („Kunde Nord“).
  Um einen
  früheren Kunden nicht mehr abzufragen, entferne seine Konten. Regeln für einen beendeten Kunden stehen schon im Code
  der App (`ios/App/TenantAccounts.swift`), aber noch markiert kein Bildschirm einen Kunden als beendet.
- **Zu welchem Kunden ein Projekt gehört.** Die Kostenstelle aus `deploys cost-centers set <projekt> <kunde>` am Mac ist
  der Kunde; sie kommt mit dem Feed aufs iPhone. Auf dem iPhone setzt **Kunde …** im Menü eines Projekts ein Etikett,
  das Vorrang hat, für ein Konto mit mehreren Kunden. Das Etikett bleibt auf diesem iPhone.
- **Die Liste.** Ab zwei Kunden zählt eine Zeile über der Liste Projekte, Fehler und wartende Änderungen je Kunde,
  „Kunden mit Fehlern“ zuerst. Ein Tipp zeigt nur diesen Kunden (`kunde:nord`, englisch `client:north`; `-kunde:nord`
  lässt ihn weg). Das ist auch der Bildschirm für einen Kundentermin: nichts von einem anderen Kunden ist zu sehen. Ein
  Kunde kann Face ID verlangen, bevor seine Projekte erscheinen (seine Zeile gedrückt halten). Die Zeile warnt, wenn
  derselbe Projektname bei zwei Kunden vorkommt. Solange Namen verborgen sind, ist auch die Zeile verborgen.
- **Kosten und Berichte.** `deploys cost-centers` teilt Vercels Build-Kosten nach Kunden (bei Render die Deploys);
  [`deploys clients`](SAVINGS.de.md#kunden-einer-agentur) ergänzt Aufschlag, vereinbarte Deploys und einen Monatsbericht. Der
  Code der App kann einen Bericht nur über die Deploys eines Kunden bauen (`ios/App/Tenants.swift`), aber noch bietet
  ihn kein Bildschirm an.
- **Freeze und Freigaben je Kunde.** Das Repo jedes Kunden hat seine eigene `deploy-center.json`: `freeze`, `window` und
  `approvals` gelten nur für seine Projekte, und Freigaben sind Reviews von Leuten mit Zugriff auf das Repo des Kunden.
  Der Kontakt des Kunden steht in `contactUrl`.

## Die Kontrollen für ein Audit prüfen

`deploys compliance` sagt, wie die Deploy-Kontrollen in den letzten 90 Tagen (`--days`) stehen, eine Zeile je Kontrolle,
mit den SOC-2- und ISO-27001:2022-Kontrollen, bei denen sie hilft. Eine Hilfe fürs Audit, keine Zertifizierung.

| Kontrolle | ok, wenn |
|---|---|
| Produktions-Deploys brauchen eine Freigabe | jedes Projekt hat `"approvals": 1` oder mehr |
| Freigaben laufen ab | jedes Projekt mit Freigaben hat `approvalsValidHours` |
| Ein Freeze oder ein Deploy-Fenster ist gesetzt | mindestens ein Projekt hat eins (sonst nur ein Hinweis) |
| Die Hash-Kette des Journals hält | `deploys journal verify` findet keine gebrochene Stelle und kein abgeschnittenes Ende |
| Eine aktuelle Kopie des Journals | die neueste `deploys journal backup` ist höchstens 14 Tage alt |
| Jede Journal-Zeile nennt, wer sie auslöste | jede Zeile des Zeitraums hat `by` (die Zeilen der App haben keins) |
| Deploys trotz fehlender Freigabe | kein `--force` im Zeitraum (jedes steht mit Grund in der Liste) |
| Produktions-Deploys mit Freigabe-Nachweis | jeder Produktions-Deploy eines Projekts mit Freigabepflicht hat eine Freigabe oder ein `--force` im Team-Journal in seiner Nähe (15 Minuten davor bis 5 danach) |

Die letzte findet Deploys in den Journalen (dieses Macs und importierten) an der Regel vorbei: von einem Mac ohne
Team-Konfiguration oder aus einer iPhone-App, die älter ist als die, die Freigaben prüft. Sie fragt keinen Anbieter:
einen Deploy aus dessen Dashboard findet `deploys audit gaps`, nicht diese Prüfung. Exit `1`, wenn eine Kontrolle fehlschlägt, damit ein CI-Job
darauf halten kann; `--exit-zero` meldet nur. GitHub wird nicht gefragt: die Team-Konfiguration kommt aus dem Cache.

`deploys compliance evidence --dir <neuer Ordner>` schreibt, was Prüfer fragen, in einen neuen Ordner (0700, Dateien
0600): das Journal des Zeitraums als CSV, die Kettenprüfung, das Team-Journal (Gründe maskiert), die geltenden Regeln mit
Datei und Commit, die Prüfung als JSON und eine Stichprobe von Produktions-Deploys mit ihren Freigaben. `--seed` zieht
dieselbe Stichprobe noch einmal; `README.txt` nennt jede Datei mit SHA-256.

## Dateien

| Datei | Wo | Was |
|---|---|---|
| `deploy-center.json` | Repo-Stamm | gemeinsame Konfiguration |
| `overrides.json` | `~/.config/deploys/` | Überschreibungen dieses Macs, gleiche Form |
| `team-repos` | `~/.config/deploys/` | mit `deploys team add` hinzugefügte Repos |
| `readonly` | `~/.config/deploys/` | vorhanden: Beobachter-Modus |
| `team-cache/` | `~/.config/deploys/` | die gemeinsamen Dateien, zehn Minuten; dein GitHub-Login, eine Stunde |
| `team-journal.jsonl` | `~/.config/deploys/` | freigegebene und erzwungene Deploys, Bitten um Freigabe und Nachträge |

`lib/team.sh` liegt neben dem `deploys`-Skript und ist in der App enthalten. Eine Kopie des
Skripts ohne sie deployt weiterhin, aber ohne die gemeinsame Konfiguration und die Zwei-Personen-Regel. Der Beobachter-Modus
über `DEPLOYS_READONLY` oder die Datei `readonly` gilt weiterhin.
