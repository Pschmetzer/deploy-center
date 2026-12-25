# Coolify

Coolify ist standardmäßig aus. So schaltest du es ein:

```bash
deploys providers enable coolify
```

## Warum es sich lohnt: kein Build-Sturm auf deinem VPS

Bei Vercel oder Netlify stehen zu viele Builds auf der Rechnung. Bei Coolify landen sie auf deinem eigenen
Server. Coolify baut standardmäßig auf derselben Maschine, auf der deine Apps laufen, solange du keinen
eigenen Build-Server einrichtest. Ein `docker build` einer Node- oder Next.js-App belegt minutenlang ein
bis zwei CPU-Kerne und ein paar GB RAM.

Mit eingeschaltetem Auto Deploy stellt jeder Push auf den Branch einen Build in die Warteschlange. Fünf
schnelle Pushes sind fünf Builds hintereinander. Dein kleiner VPS hängt eine halbe Stunde bei 100 % CPU,
die Antwortzeiten aller Apps darauf steigen, und der OOM-Killer trifft vielleicht eine Datenbank. Von den
fünf Builds wäre ohnehin nur der letzte live geblieben.

Mit abgeschaltetem Auto Deploy baust du, wann du willst: einmal, zu einer ruhigen Zeit, vom neuesten
Commit.

## Wie es funktioniert

Coolify hat dafür einen echten Schalter je Application, es kommt also nichts in dein Repo:

1. **`autodeploy-off`** setzt `is_auto_deploy_enabled` der Application auf false
   (`PATCH /api/v1/applications/{uuid}`). Coolify ignoriert dann Push-Webhooks für diese App, von der
   GitHub App und von manuellen Webhooks aus GitHub, GitLab, Bitbucket und Gitea. Deploy Center liest
   die Einstellung zurück; ein Coolify, das das Feld ignoriert, wird also als Fehler gemeldet und nicht
   als erledigt. Der Wert, den es vorher vorfand, steht in `~/.config/deploys/coolify-off.json`, damit
   `autodeploy-on` ihn zurücksetzen kann.
   PR-Vorschau-Deployments sind eine eigene Einstellung. Sind sie an, bekommst du einen Hinweis, und
   `autodeploy-off <app> --previews` schaltet sie mit ab.
2. **Deployen** ruft `POST /api/v1/deploy?uuid=<app>` auf und verfolgt das Deployment, das zurückkommt.
3. **Einen Commit deployen** (`--sha`): `/deploy` hat kein Feld für einen Commit. Ein Deployment nimmt die
   Einstellung `git_commit_sha` der App in dem Moment, in dem es in die Warteschlange kommt. Deploy
   Center setzt diese Einstellung also auf deinen sha, stellt das Deploy an und setzt sie sofort auf den
   alten Wert zurück (meist `HEAD`). Schlägt das Zurücksetzen fehl, nennt eine Warnung den Wert, den du
   unter Configuration > Source wiederherstellen musst. Der Pin wird vor dem Setzen notiert, ein
   abgebrochener Deploy (Stromausfall, `kill -9`) geht also nicht verloren: `deploys doctor` nennt die
   Apps, die gepinnt blieben, und `deploys coolify unpin [<App>]` setzt ihren Commit zurück.
4. **Zurückrollen** (Coolify v4.3+) nimmt das neueste fertige Produktions-Deployment vor dem live
   laufenden, das einen anderen Commit hat, und ruft `POST /api/v1/applications/{uuid}/rollback` auf.
   Liegt das Image dieses Commits noch auf dem Server, überspringt Coolify den Build und tauscht nur die
   Container. Die Ausgabe sagt, wenn das so ist.

## Einrichten

1. **API-Zugriff.** Öffne in Coolify Settings > Advanced und schalte den API-Zugriff ein. Bis dahin
   antwortet jeder Aufruf mit 403 "API is disabled".
2. **Ein Token.** Leg eins unter Keys & Tokens > API tokens an. Es braucht diese Rechte:

   | Recht            | Wofür                                 |
   |------------------|---------------------------------------|
   | `read`           | Apps und Deployments listen           |
   | `write`          | der Auto-Deploy-Schalter, `--sha`     |
   | `deploy`         | Deployen, Abbrechen, Zurückrollen     |
   | `read:sensitive` | Build-Logs (optional)                 |

   Ein Token, das auf einzelne Projekte beschränkt ist, kann `/applications` gar nicht nutzen. Coolify
   antwortet darauf mit 403; gib dem Token also Rechte für das ganze Team.
3. **Sag Deploy Center, wo Coolify ist, und speicher das Token.** Beides wird vor dem Speichern an deiner
   Instanz geprüft:

   ```bash
   deploys coolify set-url https://coolify.example.com
   ```

   ```bash
   pbpaste | deploys coolify set-key
   ```

   `set-url` schreibt `{"url": "…"}` nach `~/.config/deploys/coolify.json`. Für CI oder einen Server
   kannst du stattdessen `COOLIFY_URL` und `COOLIFY_TOKEN` in der Umgebung setzen. Die Umgebung gewinnt
   vor der Datei und dem Schlüsselbund (Dienst `deploy-center-coolify`). Ein `/` oder `/api/v1` am Ende
   der URL schadet nicht.
4. **Schalte Auto-Deploy ab**, für jede App:

   ```bash
   deploys coolify autodeploy-off <app>
   ```

   `<app>` ist der Name der App oder ihre uuid. Coolify erlaubt denselben Namen in mehreren Projekten. Ist
   ein Name nicht eindeutig, wirst du stattdessen nach der uuid gefragt.

## Befehle

In der Anbieter-Datei heißen sie `coolify_off`, `coolify_deploy_json` und so weiter.

| Befehl | Was er tut |
|---|---|
| `deploys coolify list` | Jede Application mit Repo, Branch, Domain, letztem Deployment und seiner Phase |
| `deploys coolify autodeploy-off <app> [--previews]` | Auto Deploy aus (und PR-Vorschauen) |
| `deploys coolify autodeploy-on <app>` | Setzt zurück, was `autodeploy-off` vorfand |
| `deploys coolify deploy <app> [--sha <commit>]` | Ein Deploy anstellen, wahlweise eines Commits |
| `deploys coolify unpin [<App>]` | Setzt den Commit einer App zurück, die ein abgebrochener `--sha`-Deploy gepinnt ließ |
| `deploys coolify status <deployment>` | Ein Deployment |
| `deploys coolify cancel <deployment>` | Ein wartendes oder laufendes Deployment abbrechen |
| `deploys coolify rollback <app>` | Zurück auf den Commit vor dem live laufenden; `deploys rollback <app> --dry-run` nennt dieses Deployment vorher und startet nichts |
| `deploys coolify logs <app> [lines] [--id <deployment>]` | Build-Log (braucht `read:sensitive`) |
| `deploys coolify logs <app> [lines] --runtime` | Das Log des laufenden Containers |
| `deploys coolify url <app> [--dashboard]` | Die erste Domain der App oder ihre Seite in Coolify |
| `deploys coolify doctor` | Instanz, Herkunft des Tokens, ob es funktioniert, Coolify-Version |

## Was die Felder bedeuten

- **phase**: `queued` ← queued, `building` ← in_progress, `ready` ← finished,
  `failed` ← failed, `canceled` ← cancelled-by-user. PR-Vorschau-Deployments zählen nicht als letztes
  Deployment der App.
- **lastSha / lastMsg** kommen vom neuesten *fertigen* Produktions-Deployment, also dem, was live ist.
  **lastAt / lastState / phase** kommen vom neuesten Deployment mit beliebigem Status.
- **repo** ist `owner/repo` für GitHub-Repositories, ob über die GitHub App oder per URL angebunden.
  Für GitLab, Bitbucket, Gitea und Apps aus einem Docker-Image ist es leer. Diese Apps deployen trotzdem,
  aber Deploy Center kann sie nicht mit dem Kopf des Branches vergleichen; im Sinn von "hat neue
  Änderungen" sind sie also nicht `deployable`.
- **auto** ist false für Apps aus einem Docker-Image, weil ein Push sie nicht starten kann.
- **paused** ist immer false: Coolify kennt keinen Zustand "suspended" für Applications.
- **dashboardUrl** ist die Seite der App in Coolify, gelesen aus ihrem neuesten Deployment. Für eine App,
  die nie deployt wurde, ist sie leer.

## Grenzen

- **Eine Instanz.** Deploy Center spricht mit einem Coolify zur Zeit. Für ein zweites nimm eine eigene
  Shell mit eigenem `COOLIFY_URL` und `COOLIFY_TOKEN`.
- **Keine Vorschau-Deploys von hier.** Vorschauen in Coolify gehören zu einem Pull Request. Sie sind kein
  Ziel für "deploy diesen Branch woanders hin".
- **Services und Datenbanken** (One-Click-Services, Compose-Stacks, die als Service deployt sind) werden
  nicht gelistet. Nur Applications haben die Auto-Deploy-Einstellung und die Deployment-Historie, die
  hier genutzt werden.
- **Selbst signierte Zertifikate.** curl prüft TLS. Für eine Instanz mit eigener
  Zertifizierungsstelle: `deploys coolify set-url https://coolify.example.com --cacert ~/ca.pem`
  (für diese Adresse in coolify.json vermerkt, gilt auch für geplante Läufe), oder
  `DEPLOYS_COOLIFY_CACERT`, `CURL_CA_BUNDLE` oder `SSL_CERT_FILE` ([Eigene CA und Proxy](../ENTERPRISE.de.md#eigene-ca-und-proxy)). Einfaches `http://` wird nur für diese Maschine genutzt (localhost, 127.0.0.1,
  [::1]) oder wenn du es bewusst erlaubst, weil das Token dann unverschlüsselt durchs Netz geht:
  `deploys coolify set-url http://10.0.0.5:8000 --allow-http` (für diese Adresse in coolify.json
  vermerkt) oder `DEPLOYS_COOLIFY_ALLOW_HTTP=1`. Eine `http://`-Instanz, die vor dieser Änderung
  gespeichert wurde, braucht das einmal. `doctor` meldet `"https": false`.
- Geprüft gegen Coolifys OpenAPI-Spec und den Quelltext der API in v4.7.3. Zurückrollen braucht v4.3
  oder neuer. Abbrechen und die Deployment-Liste brauchen v4.0.
