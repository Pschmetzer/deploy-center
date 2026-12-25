[English](SECURITY.md) · **Deutsch**

# Sicherheit

Das ist die deutsche Fassung von [SECURITY.md](SECURITY.md). Maßgeblich ist der englische Text. Was die App liest, speichert und sendet, und wohin, steht in einfacher Sprache in [docs/SECURITY-MODEL.de.md](docs/SECURITY-MODEL.de.md).

## Ein Problem melden

Öffne ein [privates Security Advisory](https://github.com/Pschmetzer/deploy-center/security/advisories/new) (Reiter „Security“), kein öffentliches Issue. Bitte gib die Version an (App: Einstellungen → Hilfe → „Diagnose kopieren“; CLI unter Linux, WSL oder in CI: `deploys --version` und `deploys where`) und die Schritte, mit denen man das Problem sieht. Lass echte Projektnamen, Domains und Schlüssel weg.

Deploy Center wird von einer Person in der Freizeit gepflegt. Ziel ist eine erste Antwort innerhalb von 7 Tagen und ein Fix in einer neuen Version, sobald er bereit ist. Es gibt kein Bug-Bounty.

Bitte gib Zeit für den Fix, bevor du darüber schreibst: erst der Fix in einer Version, dann einige Tage zum Aktualisieren, dann dürfen die Einzelheiten öffentlich werden. Ist nach 90 Tagen nichts passiert, darfst du veröffentlichen, was du gefunden hast. Im Advisory wirst du genannt, wenn du das möchtest.

## Unterstützte Versionen

Nur die neueste Version bekommt Fixes. Aktualisieren mit **Nach Updates suchen …** im App-Menü oder `brew upgrade --cask --greedy deploy-center`. Die CLI `deploys`, das Docker-Image und die Integrationen in `integrations/` (MCP-Server, Erweiterungen für VS Code und Raycast, GitHub Action) werden im selben Repo behoben: Nimm die neueste Version. Die iPhone-App bekommt Fixes in ihrem neuesten Build.

| Version | Fixes |
|---|---|
| neueste Version (siehe [Releases](https://github.com/Pschmetzer/deploy-center/releases/latest)) | ja |
| alles Ältere | nein, erst aktualisieren |

## Wenn ein Signaturschlüssel verloren geht oder widerrufen wird

Updates tragen zwei Signaturen: die Developer ID, die Apple ausstellt, und einen EdDSA-Schlüssel des Updaters der App. Was du dann siehst:

- **Das Developer-ID-Zertifikat wird ersetzt** (abgelaufen, oder sein Schlüssel ist verloren): Das nächste Release ist mit einem neuen Zertifikat desselben Apple-Teams signiert. Die App aktualisiert wie gewohnt, und die Prüfungen in [integrations/VERIFY.md](integrations/VERIFY.md) zeigen dieselbe Team-ID.
- **Ein Zertifikat wird widerrufen**, weil sein Schlüssel in fremden Händen sein könnte: macOS öffnet damit signierte Apps nicht mehr. Ein neues Release und ein Hinweis im Security-Tab dieses Repos sagen, welche Versionen betroffen sind und wie du die App von Hand ersetzt (von der Release-Seite laden, prüfen, über die alte legen). Deine Einstellungen bleiben.
- **Der Schlüssel des Updaters geht verloren oder wechselt**: Es kommen keine Updates mehr, und die App muss einmal von Hand ersetzt werden; die Release-Notes sagen das. (Solange es den alten Schlüssel noch gibt, könnte ein Update den neuen mitbringen, aber das Release-Skript veröffentlicht so ein Release noch nicht.)

Lehnt die App ein Update ab, umgehe das nicht: Vergleiche den Download mit VERIFY.md und melde es wie oben. Die Schritte für Maintainer stehen in [docs/RELEASING.md](docs/RELEASING.md).

## Bedrohungsmodell

Deploy Center läuft als du, auf deinem Mac (oder in deinem CI-Job), mit deinen Anmeldungen bei Vercel, Render und GitHub. Es hat keinen eigenen Server. Was es schützt:

1. **Deine Schlüssel**: den Render-API-Key, das Token der Claude-Routine, den Anthropic-API-Key, die Tokens der zuschaltbaren Hosts (Netlify, Cloudflare, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Argo CD, Cloudflare Workers, Deno Deploy; für Amplify ein AWS-Profilname), Deploy-Hook-URLs, die CLI-Anmeldungen bei Vercel, GitHub und GitLab und die Schlüssel, die an die iPhone-App gehen.
2. **Deine Build-Minuten und Live-Seiten**: Nichts darf einen Build, ein Rollback oder einen Abbruch starten, wenn du nicht darum gebeten hast.
3. **Deinen Mac**: Text, der von woanders kommt, darf nie als Code laufen.

Text von woanders ist alles, was das Werkzeug nicht direkt von dir bekommen hat: Projekt- und Dienstnamen, Repo-Namen, Commit-Nachrichten, Build-Logs und Namen von Workflow-Dateien aus den APIs der Hosts, von GitHub und GitLab; eine `deploy-center.json` in einem Repo (Team-Modus: wer pushen darf, schreibt sie); ein `deploycenter://`-Link, den jede Webseite öffnen kann; Argumente, die ein KI-Agent über den MCP-Server übergibt; Claudes Antworten in der App; und das Build-Log, das eine Claude-Routine liest. Er wird als Daten behandelt:

- `deploys` gibt ihn an `jq` als `--arg`, nie in einen Filter; baut JSON mit `jq`, nie mit `printf`; gibt ihn an `bash -c` als Argument, nie als Teil des Skripts.
- Ein Projektname oder eine Deploy-ID, die in einen API-Pfad oder Query-String geht, darf kein `/ ? # & % \` und keine Steuerzeichen enthalten, darf nicht `.` oder `..` sein und nicht mit `-` beginnen. Eine Vercel-Team-ID besteht nur aus Buchstaben, Ziffern, `_` und `-`. Alles andere wird vor jeder Anfrage abgelehnt.
- Der MCP-Server startet `deploys` mit einem Argument-Array (keine Shell), nimmt nur Namen an, die zu `[A-Za-z0-9._:-]+` passen, und bietet Deploy und Rollback nur mit `DEPLOYS_MCP_ALLOW_DEPLOY=1` an, ein Projekt je Aufruf. Auch dann fragt er dich vor jedem selbst (MCP-Elicitation) und lehnt einen Client ab, der nicht fragen kann, außer er wurde mit `DEPLOYS_MCP_CONFIRM=client` gestartet (dann ist die eigene Freigabe des Clients das einzige Ja; siehe [integrations/mcp](integrations/mcp/README.de.md)).

Nicht im Umfang: jemand, der schon Code als dein Mac-Benutzer ausführt (er kann deine Schlüsselbund-Einträge genauso lesen wie die App), und Vercel, Render, GitHub und deren CLIs selbst (melde das dem Anbieter).

### Was Code oder Branches ändern kann

Alles davon ist aus, bis du es einschaltest:

- **PR-Pflege** (`deploys prs`, `autoResolve` und `autoMerge`): mergt den Basis-Branch in Pull-Request-Branches mit Konflikten (mit Claude Code, wenn Git es allein nicht schafft) und mergt grüne. Claude Code läuft mit der eigenen Anmeldung der CLI und `--restricted`: Die Claude-Einstellungen und MCP-Server des Repos werden ignoriert, und nicht benötigte Umgebungsvariablen dieses Macs werden entfernt. Es ändert Dateien nur in diesem PR-Branch und pusht nur, wenn kein Konflikt mehr da ist und Claude meldet, dass die Prüfungen bestanden sind.
- **Bug-Scan und nächtliche Prüfung** (`deploys scan`, `deploys nightly`): Eine Claude-Code-Sitzung auf diesem Mac öffnet Fix-Pull-Requests. Sie mergt sie nie.
- **Repo-Rettung** (`deploys repos rescue`): schiebt liegengebliebene Arbeit auf einen neuen Branch `rescue/…` und öffnet einen Entwurfs-Pull-Request. Der Ordner selbst bleibt unverändert.
- **Autofix**: Eine Claude-Routine in Anthropics Cloud, unter deinem Claude-Konto, öffnet Fix-Pull-Requests. Sie mergt nie.

## Was wohin gesendet wird

| Was | Wohin | Wie |
|---|---|---|
| Projektlisten, Deploys, Build-Logs, Starts und Rollbacks | Vercel | die `vercel`-CLI mit eigener Anmeldung |
| Dienstlisten, Deploys, Build-Logs, Starts und Rollbacks | `api.render.com` | `curl` über HTTPS; der Schlüssel über stdin (`curl -K -`) |
| Commits, Vergleiche, Pull Requests, Check-Läufe, Workflow-Dateien | `api.github.com` | die `gh`-CLI mit eigener Anmeldung |
| Commits, Vergleiche, Merge Requests (nur für Repos auf GitLab) | `GITLAB_HOST` (`gitlab.com`, wenn nicht gesetzt) | die `glab`-CLI mit ihrer Anmeldung, oder `curl` mit `GITLAB_TOKEN` über stdin; nie an einen anderen Host, den eine Repo-URL nennt |
| Schlüssel für die iPhone-App: das Vercel-Token fürs iPhone, der Render-Key, das `gh`-Token | iCloud-Schlüsselbund (von Apple Ende-zu-Ende-verschlüsselt) oder ein QR-Code auf dem Bildschirm | nur wenn du Einstellungen → iPhone einschaltest oder den QR-Code zeigst; siehe [iPhone-Verbindung](#iphone-verbindung) |
| Der MCP-Eintrag `deploy-center`: Pfade zu `node`, zum Server und zu `deploys`, und `DEPLOYS_MCP_ALLOW_DEPLOY=1` nur, wenn du Deploys erlaubst; kein Schlüssel | `~/Library/Application Support/Claude/claude_desktop_config.json`, die Konfiguration von Claude Code | nur bei „Verbinden“ in Einstellungen → Claude; nur dieser Eintrag wird hinzugefügt oder entfernt |
| Der Update-Feed (einmal am Tag, abschaltbar; kein Systemprofil), dann das Zip | `deploycenter.app/appcast.xml`, `github.com` | HTTPS, siehe [Updates](#updates) |
| Projekt-Icons und die Seitenprüfung nach einem Deploy (`deploys verify`, einfache GETs) | die eigene Domain jedes Projekts (oder die `--url`, die du übergibst) | HTTPS an `https://<domain>/` (und `--path`); Icon-Links auf der Seite werden verfolgt |
| Ist ein Host down? (ein einfacher GET, nichts von dir) | `www.vercel-status.com`, `status.render.com`, `www.githubstatus.com`; bei eingeschalteten Hosts `www.netlifystatus.com`, `www.cloudflarestatus.com`, `status.digitalocean.com`; `status.gitlab.com` für Repos dort; `deploys provider-status` fragt diese und `status.heroku.com` | HTTPS, aus der App und diesem Befehl |
| Ein Deploy-Hook mit `statusUrl` (gesetzt mit `deploys hook add --status-url`): ein GET, der die gemeldete Phase liest (ready, building, failed), wenn der Status angezeigt wird | diese URL | `curl` über HTTPS (oder `http://` an `localhost`), nur mit dem Header `Accept: application/json` |
| Zuschaltbare Hosts, sobald eingeschaltet (`deploys providers enable <name>`): Seitenlisten, Deploys, Build-Logs, Starts, Rollbacks | `api.netlify.com`, `api.cloudflare.com`, AWS Amplify (über die `aws`-CLI und dein AWS-Profil), `api.digitalocean.com`, deine eigene Coolify-Instanz (`COOLIFY_URL`), `api.machines.dev` (Fly.io), `backboard.railway.com` (Railway), `api.heroku.com`, `firebasehosting.googleapis.com` (Firebase Hosting), `api.github.com` (GitHub Pages: Workflow-Läufe), `app.koyeb.com`, `api.northflank.com`, `auth.scalingo.com`, `api.<region>.scalingo.com`, `management.azure.com`, `run.googleapis.com`, `api-bridge.clever-cloud.com`, `api.upsun.com`, `auth.upsun.com`, `console.deno.com` | HTTPS; jeder Schlüssel aus dem Schlüsselbund (`deploy-center-<name>`; für Amplify nur ein Profilname) oder der Umgebung, über stdin |
| Ein Deploy-Hook: der POST, der einen Build startet, mit Methode, Headern und Body, die du gesetzt hast; ein Header kann eine Umgebungsvariable senden, die du darin genannt hast (`deploys hook list` zeigt welche, unter SENDS; nie eine `DEPLOYS_*`-Einstellung) | die Hook-URL, die du angelegt hast (`deploys hook add`) | `curl` über HTTPS (oder `http://` an `localhost`); die URL aus dem Schlüsselbund, über stdin |
| PR-Pflege (`deploys prs`, standardmäßig aus): wenn Git die Basis nicht in einen Pull-Request-Branch mit Konflikten mergen kann, der Code dieses Branches | Anthropic, über die `claude`-CLI mit deiner Anmeldung (`--restricted`, siehe oben) | nur nach `deploys prs set autoResolve on` (oder dem Schalter in der App); gepusht wird nur auf diesen PR-Branch und nur, wenn kein Konflikt bleibt und die Prüfungen bestehen |
| Claude in der App / `deploys ai` (freiwillig, eigener Schlüssel): der maskierte Log-Ausschnitt um den ersten Fehler, oder die Titel wartender Commits und PRs, oder Diff-Statistik und riskante Dateinamen ([Details](docs/CLAUDE-IN-APP.de.md)) | `api.anthropic.com` | `curl` über HTTPS; der Schlüssel über stdin; nur nach Einschalten und Speichern eines Schlüssels, nur wenn du fragst, mit monatlicher Token-Grenze |
| Autofix: Projekt, Repo, Branch, Commit, Deploy-ID und die letzten 60 KB des Build-Logs, maskiert | `api.anthropic.com` (deine Routine) | `curl` über HTTPS; das Token über stdin; nur nachdem du Routine und Token eingerichtet hast |
| Die Sicherheitsprüfung (`deploys check`, „Security check“ der App): die Paketnamen und Versionen aus den Lockfiles; der Semgrep-Regelsatz (`p/default`, heruntergeladen, Metriken aus) | `api.osv.dev` (OSV-Scanner), `semgrep.dev` (Regeln) | die eigenen HTTPS-Anfragen der Werkzeuge von diesem Mac; kein Code des Repos und keine Geheimnisse werden gesendet; gitleaks arbeitet offline |
| Der Bug-Scan (`deploys scan`): das Repo, in einer auf diesem Mac gestarteten Claude-Code-Sitzung | Anthropic, über die `claude`-CLI und deine Anmeldung | nur wenn du einen Scan startest |
| `deploys codex`: der Code deiner Repos, den Codex liest (beim ersten Scan das ganze Repo, später die neuen Commits, oder ein Fix oder Pull Request, den es prüft) und die schon bekannten Funde | OpenAI | die `codex`-CLI mit eigener Anmeldung, in einer Nur-Lese-Sandbox; nur wenn du es startest, oder täglich nach `deploys codex schedule on` (standardmäßig aus) |
| Die Claude-Teile von `deploys codex` (zweite Meinung, Vertretung am Codex-Nutzungslimit, Erklären und Fragen, einen Fund beheben): dieser Code und die Funde | Anthropic | die `claude`-CLI mit deiner Anmeldung, oder deine Autofix-Routine für einen Fix in der Cloud; nur wenn du sie startest oder einschaltest |
| Ablaufdaten der Domains (`deploys domains-expiry`, „Prüfen“ in der App, einmal am Tag fürs iPhone, wenn die Verbindung an ist): die registrierten Domainnamen | `rdap.org`, das an die Registry weiterleitet | `curl` über HTTPS |
| `deploys new-deps`: die Namen der Pakete, die der wartende Code neu einbindet | `registry.npmjs.org` | `curl` über HTTPS; nur wenn du es ausführst |
| `deploys backup-check`: die Projekt-Kennung bei Supabase oder die Datenbank-ID bei Render | `api.supabase.com` oder `api.render.com` | ein GET mit `curl` über HTTPS, `SUPABASE_ACCESS_TOKEN` oder `RENDER_API_KEY` über stdin; nur wenn du es ausführst |
| `deploys render-expiry`, `render-failures`, `render-maintenance` (das erste und letzte auch aus `deploys morning`): die IDs deiner Dienste | `api.render.com` | GET mit `curl` über HTTPS, der Render-Schlüssel über stdin; nur wenn du es ausführst |
| Fertige Cloud-Sitzungen archivieren (standardmäßig an, sobald du dich dort angemeldet hast): die Klicks in deiner Sitzungsliste | `claude.ai` | der eingebaute Claude-Browser der App mit deiner Anmeldung, einmal pro Stunde, und `deploys claude` |
| Eine tägliche Zusammenfassung mit Projektnamen und Anzahlen | der Webhook, den du in `DEPLOYS_NOTIFY_URL` setzt | `integrations/notify/notify.sh`, nur wenn du es ausführst |
| Der Agenten-Digest: Projektnamen, Commit-Titel und -Autoren, PR-Titel, Risikohinweise | der Webhook, den du setzt, und ein Issue in einem deiner GitHub-Repos | `integrations/digest/`, nur wenn du es ausführst (meist aus deinem eigenen GitHub-Workflow) |

Der MCP-Server, das Claude-Code-Plugin sowie die Erweiterungen für Raycast und VS Code laufen auf deinem Mac und rufen `deploys` auf; sie senden von sich aus nichts. Die Autofix-Routine läuft in Anthropics Cloud unter deinem Claude-Konto und liest dort dein Repo; was sie behält, regeln Anthropics Bedingungen, nicht unsere.

Sonst verlässt nichts den Mac: keine Telemetrie, keine Absturzberichte.

### Die Software beziehen

| Was | Woher |
|---|---|
| Die App (Zip), von Hand oder über ein Update | Releases auf `github.com` (der Feed: `deploycenter.app/appcast.xml`, GitHub Pages) |
| Die App mit Homebrew (`brew install --cask`) | der Tap `Pschmetzer/homebrew-tap` auf GitHub, das Zip aus den Releases auf `github.com`. Homebrew selbst sendet möglicherweise eigene Statistiken; `brew analytics off` schaltet das ab. |
| Die CLI mit `install.sh` | das Skript von `deploycenter.app` (GitHub Pages), `checksums.txt` und das Tarball aus den Releases auf `github.com` |
| Die CLI mit Homebrew (`brew install pschmetzer/tap/deploys`) | die Formula aus dem Tap, das Tarball aus den Releases auf `github.com` |

GitHub sieht bei jedem Download IP-Adresse und Zeit, wie bei jedem Download von GitHub.

## Schlüssel und Geheimnisse

- Der Render-Key liegt im macOS-Schlüsselbund (Dienst `deploy-center-render`), das Routine-Token unter `deploy-center-routine`, der Anthropic-Key unter `deploy-center-anthropic`, die Schlüssel der zuschaltbaren Hosts unter `deploy-center-<name>`, jede Deploy-Hook-URL unter `deploy-center-hook-<name>`, ein fürs iPhone erzeugtes Vercel-Token unter `deploy-center-phone-vercel` und das Vercel-Token aus `deploys vercel set-key` unter `deploy-center-vercel`. Alle werden beim Setzen von stdin gelesen, über `security -i` auf stdin gespeichert und an `curl` auf stdin übergeben. Sie sind nie ein Argument auf der Kommandozeile (in `ps` sichtbar) und werden nie ausgegeben: nicht von `where`, `doctor`, `autofix status`, `--json`-Ausgaben oder Fehlermeldungen. Nimm am besten einen Schlüssel nur für diese App.
- *Die iPhone-App verbinden* kopiert das Vercel-Token, den Render-Key und das GitHub-Token in einen Eintrag deines iCloud-Schlüsselbunds (`app.deploycenter.link`), von Apple Ende-zu-Ende-verschlüsselt. Den Schalter auszumachen löscht diesen Eintrag auf allen deinen Geräten.
- `RENDER_API_KEY` und `DEPLOYS_ROUTINE_TOKEN` in der Umgebung haben Vorrang (für CI). Sie werden vor der Verwendung nicht gegen den Host getestet, wie `set-key` einen Schlüssel vor dem Speichern testet; sie werden nur abgelehnt, wenn sie ein Anführungszeichen, einen Backslash oder einen Zeilenumbruch enthalten. Setze sie nur aus einem Secret-Speicher.
- `<NAME>_CMD` (zum Beispiel `RENDER_API_KEY_CMD='op read op://vault/render/key'`) ist ein Befehl, der den Schlüssel ausgibt. Er ist deiner, aus deiner Umgebung: `deploys` führt ihn auf diesem Mac mit `bash -c` aus, wartet höchstens 20 Sekunden und nimmt die erste Zeile. Der Schlüssel wird abgelehnt, wenn er ein Anführungszeichen oder einen Backslash enthält. Gefragt wird nach der Variablen und vor dem Schlüsselbund.
- Claude-Konten für die PR-Pflege und die anderen Claude-Aufrufe liegen in Ordnern unter `claude-profiles/` im Konfigurationsordner, jeder einmal angemeldet (`deploys prs claude add`), mit Modus `700`. `deploys prs claude remove <name>` meldet den Ordner ab und löscht ihn.
- Während `render json` viele Dienste gleichzeitig liest, liegt der Schlüssel in einer `0600`-Datei in einem `0700`-Ordner von `mktemp -d` und wird gleich danach entfernt.
- `do-specs/<app-id>.json` im Konfigurationsordner (Modus `0600`, DigitalOcean App Platform) bewahrt die App-Spezifikation vor dem letzten `off` auf, das eine Einstellung geändert hat, damit `on` sie wiederherstellen kann. Die Spezifikation kann Umgebungswerte im Klartext enthalten; das API-Token enthält sie nicht.
- `~/.config/deploys` wird bei jedem Lauf auf `0700` gesetzt. Es enthält die gemerkten Repos, die Team-ID, die Ignorierliste, Sperren und den Autofix-Stand, aber keinen API-Key. Deploy-Hook-URLs (die von Netlify in `netlify-hooks.json` und `hook-urls/`, wenn es keinen Schlüsselbund gibt) sind ebenfalls Geheimnisse: Wer eine hat, kann einen Build starten. Es sind `0600`-Dateien, die nie ausgegeben werden.

### Maskierung der Autofix-Logs

Bevor ein Build-Log an die Routine geht, maskiert `deploys`, was es erkennt: `Authorization: Bearer …`-Header; `NAME=value`, `NAME: value` und `"name": "value"`, wenn der Name auf `token`, `secret`, `password`, `api_key`, `access_key`, `_key`, `auth`, `credentials` oder `dsn` endet; Argumente `--token`/`--password`; Passwörter in URLs; private Schlüsselblöcke; und Tokens mit bekanntem Präfix (Anthropic/OpenAI `sk-`, Stripe `sk_`/`rk_`/`pk_`/`whsec_`, GitHub `ghp_`…/`github_pat_`, GitLab `glpat-`, Slack `xox?-`, AWS `AKIA`/`ASIA`, Google `AIza`, npm `npm_`, Render `rnd_`, Vercel `vcp_`/`vck_`, weitere (die volle Liste steht in `af_mask` in `deploys`) und JWTs). Ein Vercel-Token ohne Präfix wird nur neben einem sprechenden Namen maskiert (`VERCEL_TOKEN=`, `--token`). Die Maskierung ist eine Hilfe, keine Garantie. Wenn ein Build Geheimnisse in anderer Form ausgeben kann, schalte Autofix nicht ein.

Der Prompt der Routine sagt ihr, dass die Daten nicht vertrauenswürdig sind und sie nie mergen soll; ein Mensch mergt den Fix-PR. Ein gemergter Fix wird einmal deployt, mit seinem Merge-Commit, nur solange der Build, den er behebt, noch fehlgeschlagen ist; sonst wird er nur gemeldet.

## iPhone-Verbindung

Die iPhone-App hat keine eigene Anmeldung. Sie bekommt Schlüssel auf einem von zwei Wegen vom Mac:

- **iCloud-Schlüsselbund** (Einstellungen → iPhone → *Die iPhone-App verbinden*): Ein synchronisierter Schlüsselbund-Eintrag (Dienst `app.deploycenter.link`) enthält das fürs iPhone erzeugte Vercel-Token, den Render-Key und das GitHub-Token der `gh`-CLI. Er erreicht jedes mit deiner Apple-ID angemeldete Gerät. Den Schalter auszumachen löscht ihn auch dort (`PhoneLink.remove`); die App zu löschen nicht.
- **QR-Code** (*Einen QR-Code für das iPhone zeigen …*): dieselben Schlüssel als Base64-JSON hinter `deploycenter-link:1:`. Ohne Passwort sind sie nicht verschlüsselt: Wer den Code sieht oder fotografiert, hat die Schlüssel. Du kannst den Code mit einem Passwort sperren (mindestens 8 Zeichen, AES-GCM, PBKDF2); das iPhone fragt danach, und auf dem Bildschirm steht es nie. Das Fenster schließt nach 60 Sekunden, und die iPhone-App lehnt einen Code ab, der älter als 90 Sekunden ist, aber die Schlüssel darin laufen nicht ab.

Nimm ein Vercel-Token nur fürs Telefon und einen Render-Key, den du widerrufen kannst. Wurde ein Code vielleicht gesehen oder ein Gerät verloren, widerrufe die Schlüssel bei Vercel, Render und GitHub; die Verbindung zu entfernen macht einen kopierten Schlüssel nicht unbrauchbar.

### Auf dem iPhone selbst

- Schlüssel werden `…ThisDeviceOnly` gespeichert (nach dem ersten Entsperren, oder nur im entsperrten Zustand mit *Strenger Schutz*): Sie sind in keinem Backup und verlassen das Telefon nie; in der eigenen Schlüsselbund-Gruppe der App, nicht in der Team-Gruppe, die die Mac-Verbindung nutzt.
- Jede Anfrage, die etwas ändert (Deploy, Rollback, Abbruch, eine Render-Dienstaktion, der Auto-Deploy-Schalter), kommt erst nach Face ID, Touch ID oder dem Gerätecode; *Nur Face ID oder Touch ID* lässt den Code weg. Ein Widget, Siri, eine Mitteilung oder ein `deploycenter://deploy`-Link öffnet nur die Frage.
- Mit *App sperren* (oder maskierten Namen) nennen Mitteilungen, Siri, Spotlight und die Live-Aktivität kein Projekt; die Morgen- und Abendzusammenfassungen enthalten nur Zahlen; Widgets markieren Namen als `.privacySensitive()`.
- Build-Logs, Pull-Request-Titel und Commit-Texte laufen durch `LogMask`, bevor sie gezeigt werden; ein kopiertes Log bleibt auf dem Gerät (keine Universal Clipboard) und verfällt nach zehn Minuten. Schlüssel gehen nur an die drei API-Hosts.
- `ios/Tests/check-security.py` hält diese Regeln bei jeder Änderung (es läuft in `tests/ios-rule-tests.sh`, auch unter Linux), und `ios/Tests/check-security-mutants.py` beweist, dass jede Regel an einer kaputten Kopie scheitert.

## Was einen Build startet und was von selbst läuft

- Jeder Start, Rollback und Abbruch ist ein Klick in der App oder ein Befehl (`deploy-changed` nur mit `--yes`). Ein zweiter Start desselben Projekts innerhalb einer Minute wird abgelehnt.
- Einige Automationen deployen oder mergen ohne Klick, aber jede ist aus, bis du sie einschaltest: geplante Deploys (`deploys schedule`, `deploys deploy-at`), Autoship (`deploys autoship`), Vorbereiten (`deploys prepare`, das nur dann einen Deploy startet, wenn es mit `--yes` eingerichtet wurde), der Speed-Modus (`deploys speed on`; nach jeder Runde lässt er Autofix an fehlgeschlagenen Builds arbeiten, außer `deploys speed set autofix off`, und deployt, was sich geändert hat, nur mit `deploys speed set deploy on`), Autofix (es deployt seinen gemergten Fix, solange der Build noch rot ist) und die PR-Pflege mit `autoMerge` (`deploys prs`). Die Tabelle unten listet jeden launchd-Job, den Deploy Center schreiben kann, was er tut und wie man ihn abschaltet.
- `deploycenter://select?project=<name>` (oder `platform:name`) zeigt nur dieses Projekt im Hauptfenster, und `deploycenter://settings/<tab>` öffnet nur einen Einstellungs-Tab. Keiner hakt etwas an, startet oder rollt etwas zurück, was auch immer der Link sagt.
- Die launchd-Jobs (`app.deploycenter.<name>` oder `com.deploycenter.<name>` in `~/Library/LaunchAgents`) werden nur geschrieben, wenn du den jeweiligen Job einschaltest; `deploys jobs` listet sie alle mit ihren Schaltern. Der Wächter schaltet nur Auto-Deploy aus; Autofix öffnet Fix-PRs und mergt nie; einen gemergten Fix deployt es einmal, wenn der Build noch rot ist.

| Job (`app.deploycenter.`) | Was er tut | Abschalten |
|---|---|---|
| `every` | `deploy-changed --yes` alle 15 min bis 24 h | `deploys schedule every off` |
| `daily` | `deploy-changed --yes` einmal am Tag | `deploys schedule off` |
| `prepare` | bereitet jeden Morgen einen Deploy vor; startet nur, wenn mit `--yes` eingerichtet | `deploys prepare off` |
| `autoship` | deployt die Projekte und Commit-Muster aus `autoship.json` | `deploys autoship off` |
| `speed` | parallele PR-Runden, dann Autofix (Deploy nur nach set deploy on) | `deploys speed off` |
| `prs` | löst Konflikte und mergt deine Pull Requests alle 5 Minuten | `deploys prs schedule off` |
| `autofix` | gibt fehlgeschlagene Builds an Claude (Fix-PRs); deployt einen gemergten Fix einmal, wenn der Build noch rot ist | `deploys autofix schedule off` |
| `tasks` | schickt deine geplanten Prompts an eine Claude-Routine | `deploys tasks schedule off` |
| `guard` | prüft alle 30 min, ob Auto-Deploy bei den Hosts aus bleibt | `deploys guard schedule off` |
| `nightly` | Sicherheitsprüfung und Bug-Scan jedes Repos, jede Nacht | `deploys nightly schedule off` |
| `morning` | der Morgenbericht | `deploys morning schedule off` |
| `evening` | der Abendbericht um 20:00 | `deploys evening schedule off` |
| `perf` | der Perf-Agent: Mac-Stand jede Minute, Mitteilungen | `deploys perf uninstall` |
| `wake` | alle 10 min: ein „weiter“ an gestoppte Claude-Sitzungen nach dem Zurücksetzen ihres Limits | `deploys desktop-sessions wake off` |
| `settings-backup` | sichert die Einstellungen einmal am Tag | `deploys settings backup schedule off` |
| `deploy-at` | ein Produktions-Deploy zu einer Zeit, der du mit `--yes` zugestimmt hast | `deploys deploy-at cancel <project>` |
| `repos` (`com.`) | hält die Checkouts alle 30 Minuten auf `origin/main` | `deploys repos schedule off` |
| `repos-clean` (`com.`) | entfernt einmal pro Woche gemergte Worktrees und Branches | `deploys repos clean schedule off` |
| `rescue` (`com.`) | rettet stündlich liegengebliebene Arbeit in Entwurfs-Pull-Requests | `deploys repos rescue schedule off` |
| `clean` (`com.`) | löscht um 04:30 Build-Ordner in alten Worktrees, wenn die Platte knapp ist | `deploys clean schedule off` |

Alle auf einmal entfernen: wie in [UNINSTALL.de.md](docs/UNINSTALL.de.md) beschrieben.

Die Mac-App selbst **archiviert außerdem einmal pro Stunde fertige Cloud-Sitzungen** bei claude.ai, für jedes im
Claude-Browser angemeldete Konto. Standardmäßig an, löscht nie; Regeln, Schalter und Rückgängig:
[LOCAL-SESSIONS.de.md](docs/LOCAL-SESSIONS.de.md#der-claude-browser-cloud-sitzungen-archivieren).

- Die GitHub Action deployt nur mit `deploy: true`. Ihre Eingaben erreichen die Skripte über `env:`, nie als `${{ … }}` in einem `run:`-Skript (ein Test prüft das). Sie hat keinen `pull_request_target`-Auslöser. Die Beispiele setzen `permissions: contents: read` (oder keine) und übergeben Schlüssel als Secrets. Pinne die Action auf einen Release-Tag oder eine Commit-SHA, nicht `@main`. Die eigenen Workflows dieses Repos folgen denselben Regeln, geprüft von `scripts/check-workflows.py` in CI: Actions auf eine Commit-SHA gepinnt, kein `pull_request_target`, kein `${{ … }}` in einem `run:`-Skript.
- Der MCP-Server ist nur lesend, außer du startest ihn mit `DEPLOYS_MCP_ALLOW_DEPLOY=1`. Build-Logs, die er zurückgibt, werden vorher maskiert (derselbe Maskierer wie bei Autofix; eine Hilfe, keine Garantie), und sie sind Text von woanders: Ein Agent mit Deploy-Rechten könnte durch eine Log-Zeile zu einem Deploy überredet werden. Lass Deploy-Rechte aus, außer du beobachtest den Agenten.
- Mit eingeschalteter Sitzungssteuerung (Claude-Code-Plugin) gibt `deploys_control_send` einer anderen Claude-Code-Sitzung eine Nachricht, die sie als deine liest. Der Server zeigt dir den genauen Text und sendet nichts ohne dein Ja im Client, wie bei einem Deploy; Namen, IDs und Texte, die die MCP-Werkzeuge annehmen, beginnen nie mit `-` (sie können also nicht als Optionen gelesen werden).

## Herkunft des CLI-Downloads

`install.sh` prüft das Tarball gegen `checksums.txt` (SHA-256), bevor es etwas schreibt. Beide kommen aus demselben GitHub-Release, das erkennt also einen kaputten oder ausgetauschten Download, aber nicht ein als Ganzes ersetztes Release (zum Beispiel durch ein gestohlenes GitHub-Login). Für die CLI gibt es noch keinen Signaturschlüssel und keine Build-Attestierung, `install.sh` hat also nichts Weiteres zum Prüfen. Geplant, nicht gebaut: Releases mit einer GitHub-Artefakt-Attestierung (`gh attestation verify <tarball> --repo Pschmetzer/deploy-center`) oder eine minisign-Signatur, deren öffentlicher Schlüssel in `install.sh` eingebaut ist; das Skript hat an der Stelle, an die diese Prüfung gehört, ein `TODO(provenance)`. Bis dahin, wenn dir das wichtig ist: lade von einem getaggten Release, vergleiche die SHA-256 mit den Release-Notizen, lies `install.sh`, bevor du es ausführst (es ist kurz), oder baue aus einem Commit, den du geprüft hast.

Die Mac-App ist anders: Sie ist mit einer Developer ID signiert, notarisiert, und jedes Update wird gegen einen EdDSA-Schlüssel geprüft (siehe [Updates](#updates)).

## Webhooks

`notify.sh` sendet an die eine URL, die du angibst. Die URL (sie kann ein Token enthalten, wie bei Telegram) geht über stdin an `curl`, Weiterleitungen werden nicht verfolgt, und nur `https://` und `http://` werden angenommen. Eine `http://`-URL mit Benutzername oder Passwort wird abgelehnt: `http://localhost:x@other/` ginge an `other`. `http://` ist für einen Server im eigenen Netz gedacht; die Nachricht und ein Token in der URL reisen dann unverschlüsselt. Da nur du die URL wählst, bringt eine Anfrage an eine interne Adresse (SSRF) nichts, was du nicht selbst tun könntest.

## Updates

Releases werden mit `release.sh` gebaut: mit einem Developer-ID-Zertifikat signiert, von Apple notarisiert und gestapelt. Die Release-Notizen nennen die SHA-256 des Zips.

Die App aktualisiert sich mit [Sparkle 2](https://sparkle-project.org) (festgelegte Version, ihre SHA-256 prüft `scripts/sparkle.sh`). Der Feed ist https://deploycenter.app/appcast.xml (GitHub Pages, aus `site/appcast.xml`); das Zip kommt über HTTPS aus dem GitHub-Release. `release.sh --publish` signiert das Zip mit einem EdDSA-Schlüssel, der nur im Schlüsselbund des Release-Macs liegt; die App hat den öffentlichen Schlüssel (`SUPublicEDKey`) und lehnt einen Download ab, dessen Signatur nicht passt, geprüft, bevor das Archiv entpackt wird (`SUVerifyUpdateBeforeExtraction`). Sparkle prüft außerdem die Code-Signatur der neuen App gegen die laufende. Nichts wird installiert, während Deploys laufen. Auch eine selbst gebaute (ad hoc signierte) App wird gegen den EdDSA-Schlüssel geprüft.

### Erweiterungen und wer veröffentlichen kann

- Der MCP-Server hat eine direkte Abhängigkeit, in `integrations/mcp/package.json` festgelegt und mit
  Lockfile; `build.sh` installiert sie mit `npm ci --omit=dev --ignore-scripts`.
- Die Erweiterungen für VS Code und Raycast haben eigene Lockfiles.
- Ein Release entsteht auf einem Mac durch den Maintainer: Das Developer-ID-Zertifikat und der private
  Sparkle-Schlüssel bleiben im Schlüsselbund dieses Macs.

## Was du selbst prüfen kannst

- **Den Download.** `integrations/VERIFY.de.md` zeigt die Prüfungen mit SHA-256, `codesign` und `spctl` für App und CLI.
- **Dass nichts von selbst deployt.** `deploys guard status` und `deploys list --auto` zeigen, wo Auto-Deploy an ist; `deploys journal` listet jeden Start, Rollback und erzwungenen Start mit Herkunft (App, CLI, MCP, Action).
- **Wo deine Schlüssel sind.** `deploys creds` nennt die Quelle jedes Schlüssels (Umgebung, Schlüsselbund, eigene Anmeldung der Plattform), ob er angenommen wird und wie alt er ist; `deploys secrets <project>` sucht Schlüssel in den Zeilen, die gleich live gehen.
- **Was ein Agent darf.** `deploys config` zeigt die wirksamen Einstellungen, `DEPLOYS_MCP_ALLOW_*` eingeschlossen.
- **Was ein Fehlerbericht zeigt.** `deploys where --support` gibt nur Versionen, das System und die funktionierenden Anmeldungen aus.

## Bekannte Grenzen

- Projekt-Icons: Die App folgt Icon-Links auf der Seite des Projekts selbst, die auf einen anderen Host oder eine andere Adresse zeigen können. Die Anfrage ist ein einfacher GET; die Antwort wird nur gezeigt, wenn sie ein Bild ist.
- Die Website liegt auf GitHub Pages, das keine eigenen Antwort-Header von uns setzt. Ihre Content-Security-Policy ist ein `<meta>`-Tag, in dem `frame-ancestors` nicht wirkt, und es gibt kein `X-Frame-Options`: Andere Seiten können sie einrahmen (der Kostenrechner bietet das bewusst an). Die Seite hat keine Anmeldung und kein Formular, das Daten sendet.
- `notify.sh` und die GitHub Action schreiben Projektnamen in Nachrichten, die Job-Zusammenfassung und `$GITHUB_OUTPUT`. Die Namen kommen aus deinen eigenen Konten bei Vercel und Render.

## Für neuen Code (Provider, Plugins, MCP-Werkzeuge)

- Ein Schlüssel gehört in den Schlüsselbund und erreicht das Werkzeug über stdin, nie in argv, in eine Datei außerhalb eines `0700`-Ordners, in eine Log-Zeile oder in die `--json`-Ausgabe.
- Text aus einer API oder von einem Menschen geht an `jq --arg`, an `bash -c` als Argument und in URLs erst nach `safe_arg` (in `deploys`) oder `NAME_RE` (im MCP-Server).
- Nichts Neues darf ohne ausdrücklichen Klick, `--yes` oder eine Zustimmung wie `DEPLOYS_MCP_ALLOW_DEPLOY=1` einen Build, ein Rollback oder einen Abbruch starten.
- Ergänze einen Test mit Ersatzprogrammen (`gh`, `vercel`, `curl`, `security`) in `tests/script-tests.sh`; kein Test darf ins Netz.

## Umfang

Im Umfang: die App, die CLI `deploys`, `integrations/`, der Update-Weg, `build.sh` / `release.sh` und die Website in `site/`.

Nicht im Umfang: Vercel, Render, GitHub und deren CLIs selbst (melde das dem Anbieter) und Probleme, die einen Angreifer brauchen, der schon dein Mac-Konto kontrolliert.
