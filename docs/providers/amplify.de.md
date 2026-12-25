# AWS Amplify Hosting

Opt-in-Anbieter. `deploys` lässt Amplify in Ruhe, bis du ein AWS-Profil dafür wählst (siehe Einrichten).
AWS-Zugangsdaten, die für andere Tools schon auf dem Mac liegen, schalten ihn nicht ein.

Einschalten mit `deploys providers enable amplify`.

## Was es dir spart: Build-Minuten

Amplify Hosting rechnet **Build-Minuten** ab: 0,01 $ je Minute auf der Standard-Build-Instanz (größere
Instanzen kosten mehr). Mit einem an Git angebundenen Branch baut jeder Push, und ebenso jeder Push auf
einen anderen Branch mit eingeschaltetem Auto-Build. Ein 4-Minuten-Build, 20-mal am Tag gepusht, sind
rund 80 Minuten oder 0,80 $ am Tag für einen Branch. Einmal am Tag von Hand gebaut, sind es 4 Minuten.
Hosting und Datentransfer werden getrennt abgerechnet und ändern sich nicht.

## Warum die aws CLI und keine selbst signierten Anfragen

Jeder Aufruf der Amplify-API muss mit AWS Signature Version 4 signiert sein. `deploys` könnte das in
bash mit `openssl` tun, müsste dann aber auch jede Art lesen, wie AWS-Zugangsdaten eingerichtet sein
können: Access Keys, benannte Profile, Sitzungen über IAM Identity Center (SSO), übernommene Rollen
mit MFA, `credential_process` und das Erneuern kurzlebiger Tokens. Die `aws` CLI kann das alles schon,
wiederholt gedrosselte Aufrufe und ist das, wogegen AWS testet. Eine zweite, kleinere Kopie in bash wäre
schwächer und bräuchte irgendwo gespeicherte Access Keys, genau das wollen wir nicht. Deshalb ruft der
Anbieter `aws amplify ...` auf und sieht nie ein Geheimnis.

## Einrichten

1. Installiere die CLI und melde dich an. Jeder Weg, den die CLI kennt, geht:

   ```bash
   brew install awscli
   ```

   ```bash
   aws configure sso --profile deployer
   ```

   (oder `aws configure --profile deployer` für Access Keys).
2. Sag `deploys`, welches Profil es nehmen soll. Es wird zuerst geprüft und nur dann im
   Schlüsselbund-Eintrag `deploy-center-amplify` gespeichert, wenn `aws sts get-caller-identity` damit
   funktioniert. Der Schlüsselbund hält den **Namen** des Profils, nie einen Schlüssel:

   ```bash
   echo deployer | deploys amplify set-key
   ```

   Nimm `default` für die Standardkette der CLI (Schlüssel in der Umgebung, das Standardprofil, eine
   Instanzrolle). Auf einem Server oder in CI setzt du stattdessen `DEPLOYS_AMPLIFY_PROFILE`
   (`default` geht dort auch).
3. Region: `AWS_REGION`, wenn gesetzt, sonst die Region des Profils (oder `AWS_DEFAULT_REGION`).
   Gelistet werden nur Apps in dieser einen Region
   (mehrere: `deploys amplify regions`, siehe unten).
4. Prüfen:

   ```bash
   deploys amplify doctor
   ```

Welches Profil genommen wird: `DEPLOYS_AMPLIFY_PROFILE`, dann `AWS_PROFILE`, dann der Schlüsselbund,
dann die Standardkette der CLI.

### Berechtigungen

Die Identität braucht `amplify:ListApps`, `GetApp`, `ListBranches`, `ListJobs`, `GetJob`,
`ListDomainAssociations`, `UpdateBranch`, `StartJob` und `StopJob`. `UpdateApp` wird nur von
`off --all` gebraucht.

## Projekte

Ein Projekt je App und ihrem **Produktions-Branch**: `name` ist der Name der App, `id` ist
`<appId>/<branch>`. Der Produktions-Branch ist der `productionBranch` der App, sonst der Branch mit der
Stufe `PRODUCTION`, sonst der einzige Branch. Eine App mit mehreren Branches, von denen keiner als
Produktion markiert ist, erscheint mit einem `fetchError` und lässt sich über die ID nutzen
(`d1abc/main`). Befehle nehmen die ID, die App-ID oder den Namen der App.

Das Listen kostet einen `list-apps`-Aufruf und drei je App (`list-branches`, `list-jobs`,
`list-domain-associations`). Eine App, die nicht lädt, zeigt ihren Fehler in `fetchError` und hält
die übrigen nicht auf.

| Feld | Woher |
| --- | --- |
| `auto` | `enableAutoBuild` des Branches |
| `deployable` | die App ist mit einem Repository verbunden und der Branch ist bekannt |
| `domain`, `url` | die eigene Domain des Branches, sonst `<branch>.<defaultDomain>` |
| `lastAt`, `lastState`, `phase` | der neueste Job |
| `lastSha`, `lastMsg` | der neueste erfolgreiche Job (das, was live ist) |
| `dashboardUrl` | die Deployments-Seite des Branches in der Amplify-Konsole |

Job-Status zu `phase`:

| Amplify | phase |
| --- | --- |
| `CREATED`, `PENDING`, `PROVISIONING` | `queued` |
| `RUNNING` | `building` |
| `SUCCEED` | `ready` |
| `FAILED` | `failed` |
| `CANCELLING`, `CANCELLED` | `canceled` |

## Auto-Build abschalten

```bash
deploys amplify off <project>
```

Führt `aws amplify update-branch --no-enable-auto-build` für den Produktions-Branch aus und liest die
Antwort zurück. Andere Branches, die bei Push weiter bauen, nennt eine Warnung. Um auch diese
abzuschalten, und die Einstellung der App, die später angelegte Branches automatisch baut
(`update-app --no-enable-branch-auto-build`):

```bash
deploys amplify off <project> --all
```

`deploys amplify on <project>` schaltet Auto-Build für den Produktions-Branch wieder ein. Was
`off --all` abgeschaltet hat, steht in `~/.config/deploys/amplify-off.json`; `on` schaltet diese
Branches und die Einstellung für neue Branches ebenfalls wieder ein und vergisst sie dann.

Pull-Request-Vorschauen (`enablePullRequestPreview`) werden nicht geändert. Sie bauen nur, wenn ein
PR geöffnet oder aktualisiert wird, und du kannst sie in der Konsole abschalten.

## Deployen

```bash
deploys amplify deploy <project>
```

Führt `aws amplify start-job --job-type RELEASE` auf dem Produktions-Branch aus: Amplify baut den
neuesten Commit dieses Branches. Anders als bei manchen anderen Plattformen geht das genauso mit
abgeschaltetem Auto-Build; nichts muss umgeschaltet werden.

- `--sha <commit>` gibt diesen Commit als `--commit-id` mit. Noch nicht an einem echten Konto geprüft:
  AWS beschreibt einen RELEASE-Job so, dass er die neueste Änderung des Branches baut. Schau beim
  ersten Mal also in der Konsole nach dem Commit des Jobs.
- `--preview --branch <b>` baut einen anderen Branch, der in Amplify verbunden ist.
- Ein zweiter Start desselben Branches innerhalb einer Minute wird abgelehnt.

Apps ohne Git-Anbindung (manuelle Deploys per Upload) haben nichts zu bauen; `deploy` sagt das.

## Status, Abbrechen, Logs

- `deploys amplify status <project> [<job id>]`: ein Job, ohne ID der neueste.
- `deploys amplify cancel <project> [<job id>]`: `stop-job` für den genannten Job oder den neuesten,
  der noch wartet oder baut.
- `deploys amplify logs <project> [lines] [<job id>]`: liest das Log jedes Schritts über seine
  `logUrl` (ein kurzlebiger signierter S3-Link aus `get-job`), setzt den Schritt (`BUILD`, `DEPLOY`,
  ...) vor jede Zeile und gibt die letzten Zeilen aus. Gelesen wird nur das Ende jedes Schritt-Logs
  (256 KB, `DEPLOYS_AMPLIFY_LOG_BYTES`). Der Link selbst wird nie ausgegeben; ist er abgelaufen,
  führ `logs` noch einmal aus und bekommst einen neuen.

## Zurückrollen

```bash
deploys amplify rollback <project> [<job id>|<sha>]
```

Amplify Hosting hat für Branches, die aus Git gebaut werden, kein sofortiges Zurückrollen. `rollback`
startet einen neuen `RELEASE`-Job mit dem Commit eines früheren Builds (`start-job --commit-id`). Ohne
Ziel nimmt es den neuesten erfolgreichen Build, dessen Commit sich vom live laufenden unterscheidet;
ein neuer Build desselben Commits wird also übersprungen. Es ist ein voller Build und **kostet
Build-Minuten** wie jeder andere. `deploys rollback <project> --dry-run` nennt diesen Build vorher
(Job-ID, Commit, Alter, den live laufenden) und startet nichts.

## Grenzen

- Standardmäßig eine Region (`AWS_REGION` oder die des Profils). Für mehrere:
  `deploys amplify regions eu-central-1,us-east-1` (`none` stellt zurück) oder `DEPLOYS_AMPLIFY_REGIONS`.
  Jede Region wird gelistet, und jeder Befehl geht an die Region seiner App.
- `paused` ist immer false; Amplify kennt keinen pausierten Zustand für einen Branch.
- Backends von Amplify Gen 2 bauen im selben Job; die Minuten sind dieselben.
