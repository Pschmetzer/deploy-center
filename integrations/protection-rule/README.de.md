# Deployment-Protection-Rule

[English](README.md)

Eine eigene GitHub-[Deployment protection rule](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/create-custom-protection-rules),
die Deploy Center fragt. Erreicht ein Workflow eine Umgebung mit dieser Regel, ruft GitHub diesen kleinen Server auf. Er
liest `deploys preview <project> --json` (Deploy-Fenster, Risiko, Budget, deine Regeln) und die Checks des Commits und
antwortet dann.

| Was er findet | Antwort |
|---|---|
| Fenster zu, Budget überschritten, eine `hold`-Regel oder ein fehlgeschlagener Check am Commit | abgelehnt |
| Urteil `ok` oder `nothing-waits`, der Commit des Laufs ist der neueste des Projekt-Branchs, und alle Checks bestanden | freigegeben |
| Checks laufen noch, rotes Risiko, keine Checks oder etwas war nicht lesbar | bleibt wartend, mit einem Kommentar zum Grund |

**Ohne `--yes` kommentiert er nur**, was er tun würde. Eine Freigabe lässt einen Deploy los, deshalb gibt es sie nie
ungefragt.

Das Risiko ist das, was auf dem Produktions-Branch des Projekts gegenüber dem Live-Stand wartet. Deshalb wird nur ein
Lauf für den neuesten Commit dieses Branchs freigegeben: jeder andere Commit (ein neu gestarteter alter Workflow, ein
anderer Branch oder ein Tag) bleibt mit einem Kommentar wartend, für einen Menschen. Die Checks sind die des Commits des Laufs; der fragende Lauf selbst zählt nicht mit.

## Einrichten

Du brauchst eine Maschine, die an bleibt, mit `deploys` samt Anmeldungen und Node 22 oder neuer, und eine HTTPS-Adresse,
die GitHub erreicht (ein Reverse-Proxy oder Tunnel vor diesem Server, der auf `127.0.0.1` lauscht). Eigene
Protection-Rules gibt es für öffentliche Repositories, für private mit GitHub Enterprise.

1. Lege eine [GitHub App](https://github.com/settings/apps/new) an: Webhook-URL `https://<deine Adresse>/webhook`, ein
   Webhook-Secret; Repository-Rechte **Deployments** lesen und schreiben, **Checks** lesen, **Commit statuses** lesen,
   **Actions** lesen; das Ereignis **Deployment protection rule** abonnieren. Erzeuge einen privaten Schlüssel und
   installiere die App im Repository.
2. Im Repository: Settings, Environments, deine Umgebung, **Deployment protection rules**, die App einschalten.
3. Sag in `rules.json`, welche Umgebung welches Projekt ist:

   ```json
   { "me/shop": { "production": "shop-web" } }
   ```

4. Starte ihn. Schlüssel und Secret kommen aus Dateien (oder `GITHUB_APP_PRIVATE_KEY` und `GITHUB_WEBHOOK_SECRET`), nie
   von der Kommandozeile:

   ```bash
   export GITHUB_APP_ID=123456
   export GITHUB_APP_PRIVATE_KEY_FILE=~/keys/app.pem
   export GITHUB_WEBHOOK_SECRET_FILE=~/keys/webhook.txt
   node integrations/protection-rule/server.mjs --config rules.json         # nur Kommentare
   node integrations/protection-rule/server.mjs --config rules.json --yes   # gibt frei und lehnt ab
   ```

| Option oder Variable | Bedeutung |
|---|---|
| `--allow-red-risk` | auch ein rotes Risiko freigeben |
| `--allow-no-ci` | einen Commit ohne Checks freigeben |
| `--port`, `--host` | Standard `8787` auf `127.0.0.1` |
| `DEPLOYS_BIN` | welches `deploys` läuft (Standard: aus dem `PATH`) |
| `DEPLOYS_GATE_RECHECK_SECONDS`, `DEPLOYS_GATE_WAIT_MINUTES` | wie oft und wie lange er bei laufenden Checks nachsieht (60 und 30) |

Hört er auf zu schauen (die Wartezeit ist um, oder ein Fehler), sagt er das in einem Kommentar und nennt **Redeliver**.
Noch offene Anfragen stehen in `rules.json.pending.json` neben der Konfiguration (oder `DEPLOYS_GATE_STATE`; ohne
Geheimnisse) und werden beim nächsten Start wieder aufgenommen. Ist GitHub gar nicht erreichbar (falscher Schlüssel,
kein Netz), gibt es keinen Kommentar, und die Anfrage bleibt bis zu einem späteren Start in der Datei.

Beantwortet wird nur eine Anfrage mit richtiger Signatur (sonst 401); ein Repository oder eine Umgebung, die nicht in
`rules.json` steht, bekommt 404. Nochmal fragen geht mit **Redeliver** bei der Zustellung in den App-Einstellungen.

Hier getestet gegen eine nachgestellte GitHub-API (`integrations/tests/protection-rule.test.mjs`). Nicht getestet: mit
einer echten App.
