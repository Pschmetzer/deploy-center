# Tägliche Zusammenfassung

Die deutsche Fassung von [README.md](README.md).

Das Skript schickt eine Nachricht an einen Webhook. Es deployt nichts.
Eine Anleitung mit Beispielen: [Jeden Deploy an Slack, Discord, Teams oder ntfy senden](https://deploycenter.app/de/anleitungen/jeden-deploy-an-slack-discord-teams-oder-ntfy-senden/).

```
Deploy Center, 2026-11-10 (UTC)
Live today (1): site
Waiting (2): app-web (4 commits), api
Failed (1): api
```

„Failed“ erscheint nur, wenn ein neuester Build fehlgeschlagen ist. Projekte, die mit `deploys ignore` ausgelassen sind, zählen nicht
als wartend. Lässt sich `deploys` gar nicht lesen, wird nichts geschickt, und das Skript endet mit 1, damit eine kaputte
Einrichtung nie wie „nichts wartet“ aussieht. Mit `DEPLOYS_LANG=de` kommen die Nachrichten auf Deutsch.

```bash
export DEPLOYS_NOTIFY_URL='https://hooks.slack.com/services/…'   # geheim halten
integrations/notify/notify.sh
integrations/notify/notify.sh --dry-run                          # ausgeben statt schicken
integrations/notify/notify.sh --test                             # eine Testnachricht je Ziel: ok oder failed
integrations/notify/notify.sh list.json --dry-run                # Optionen dürfen vor oder nach der Liste stehen
integrations/notify/notify.sh --link https://status.example.com  # ein Knopf (oder eine Link-Zeile) zu deiner Statusseite
```

**Ein Deploy als reichhaltige Nachricht.** `--event <event.json|->` schickt statt der täglichen Zusammenfassung einen fertigen
Deploy: Slack-Blöcke (Überschrift, Fakten, eine Kontextzeile, ein Knopf), ein Discord-Embed (nach Status gefärbt, pingt nie) oder
eine Adaptive Card für Microsoft Teams (Fakten und ein Knopf `Action.OpenUrl`); jedes andere Format bekommt dieselben Fakten als
Text. Das Ereignis ist JSON, `project` und `status` sind Pflicht:

```json
{"project": "web", "status": "failed", "platform": "vercel", "duration": 125, "commit": "abc1234", "by": "dev-one", "url": "https://status.example.com/web"}
```

`by` (optional) ist, wer den Deploy gestartet hat, ein Login oder ein Name; es erscheint in jedem Format als „Started by“.
Ein `live`-Ereignis kann `prs` tragen (`[{"n": 12, "title": "New cart"}]`): Jedes Format listet sie unter „Jetzt live“,
höchstens 10, dann „+N weitere“; mit `"prsPartial": true` steht dabei, dass die Liste unvollständig ist. `watch.sh`
nimmt sie aus dem Journal.

`status` ist `live`, `failed`, `building`, `rolledback` oder `forced`; `duration` ist in Sekunden („2 min 05 s“); `url` (nur https) oder
`--link` wird zum Knopf. Eine Nachricht zu `live` oder `failed` trägt einen Hinweis zum Rollback: die Befehle, die man zuerst
ansieht (`deploys history web`, dann `deploys rollback web --yes`), und die Zeile „This message rolls nothing back.“ Das Schicken
rollt nichts zurück und deployt nichts. Ein fehlgeschlagenes Ereignis setzt die Priorität bei ntfy auf hoch. Ein ungültiges
Ereignis (ein Name, der kein Projektname ist, ein unbekannter Status, ein Link, der nicht https ist) wird mit einer Meldung
abgelehnt. `DEPLOYS_LANG=de` für Deutsch. `--dry-run` gibt den Inhalt aus, statt ihn zu schicken. `--test` schickt jedem Ziel
eine kurze Testnachricht (ohne Aufruf von `deploys`) und sagt für jedes `ok` oder `failed`, benannt nur nach Format und Host, nie
mit der Adresse.

## Jeden Deploy, sobald er endet: `watch.sh`

`notify.sh --event` schickt einen Deploy, den du beschreibst. `watch.sh` findet sie selbst: Lass es alle paar Minuten laufen, und
es schickt jeden Deploy, der seit seinem letzten Lauf endete, aus dem Journal, das die Mac-App und `deploys` schreiben (`live`,
`failed`, `rollback`; `DEPLOYS_JOURNAL` nennt eine andere Datei). Der erste Lauf merkt sich nur, wo das Journal endet, also
schickt das Einschalten nie die Vergangenheit; eine Zeile, die älter als ein Tag ist, wird nie geschickt. Es deployt nichts.

```bash
integrations/notify/watch.sh             # schickt, was neu ist (launchd oder cron, alle 5 Minuten)
integrations/notify/watch.sh --dry-run   # was es schicken würde; merkt sich nichts
integrations/notify/watch.sh --journal <file> --routes <file> --state <file>   # anderes Journal, andere Routen- oder Zustandsdatei
```

`--journal` liest ein anderes Journal (wie `DEPLOYS_JOURNAL`), `--routes` eine andere Routendatei (wie `DEPLOYS_NOTIFY_ROUTES`),
und `--state` merkt sich in einer anderen Datei, wo es aufgehört hat, für zwei Beobachter nebeneinander.

Drei oder mehr Deploys in einem Lauf (eine Serie) kommen als eine Liste statt als drei Nachrichten (`DEPLOYS_NOTIFY_BURST`, 2 oder
mehr). PagerDuty bekommt nie eine Liste: Jeder Deploy geht einzeln raus und öffnet oder schließt so seinen Vorfall.
Ohne Routendatei geht jede Nachricht an die Ziele oben (`DEPLOYS_NOTIFY_URL`, `_URLS`, `_URL_FILE`).

**Routen und Ruhezeiten.** `~/.config/deploys/notify-routes.json` (oder `DEPLOYS_NOTIFY_ROUTES`) sagt, welche Projekte und
Ereignisse wohin gehen. Sie nennt Umgebungs*variablen*, die die Adressen enthalten, nie eine Adresse, also enthält die Datei kein
Geheimnis:

```json
{"routes": [
   {"to": "OPS_CHAT_URL", "projects": ["api", "web-*"], "events": ["failed", "rolledback"]},
   {"to": "TEAM_MAIL_URL", "format": "email"},
   {"to": "DEPLOYS_NOTIFY_URL"}],
 "quiet": {"from": "22:00", "to": "07:00", "except": ["failed"]}}
```

Jede passende Route bekommt die Nachricht. `projects` sind Namen, `*` passt auf jeden Text (weggelassen: alle); `events` sind
`live`, `failed`, `rolledback` (weggelassen: alle); `format` wählt für diese Route eines der Formate unten. In den Ruhezeiten (die
Uhr von `DEPLOYS_NOTIFY_TZ`, sonst `DEPLOYS_TZ`, sonst UTC) wartet eine Nachricht, deren Ereignis nicht in `except` steht, und kommt
nach deren Ende, gebündelt wie eine Serie. Eine Route kann eigene `"quiet"` haben, oder `"quiet": null` für keine. Eine ungültige
Datei wird mit Grund abgelehnt, bevor etwas geschickt wird. Eine Nachricht, die keines der Ziele ihrer Route erreicht hat (ein
Hook ist ausgefallen, die Variable einer Route ist nicht gesetzt), wird behalten und bei jedem Lauf wieder versucht, bis zu einem
Tag; eine, die einige Ziele erreicht hat, wird an diese nicht noch einmal geschickt. Nachrichten, die für eine geänderte oder
entfernte Route warten, werden verworfen, und der Lauf sagt, wie viele, statt sie an eine andere Route zu schicken.

**Zweimal fehlgeschlagen, und viel langsamer.** Zwei weitere Ereignisse, die eine Route wählen kann, neben `live`, `failed` und
`rolledback`:

- `failed-twice`: Ein Projekt ist nach einem Fehlschlag wieder fehlgeschlagen. Die Nachricht hat den Fakt „In a row: 3 failures“.
- `slower`: Ein Build dauerte mehr als `DEPLOYS_NOTIFY_SLOWER` Prozent (Standard 40; `0` ist aus) länger als üblich, derselbe Test
  wie `deploys slowbuilds` (der Median der älteren gemessenen Builds der letzten 30 Tage, mindestens 4 davon). Die Nachricht hat
  den Fakt „Usually: 1 min 40 s (+100 %, slower)“.

Eine Route mit `"events": ["failed-twice", "slower"]` schickt nur diese, zum Beispiel an die Person in Bereitschaft; in `except`
kommen sie durch die Ruhezeiten.

**Eine Erinnerung an das, was wartet.** `DEPLOYS_NOTIFY_REMIND_HOURS=24` schickt eine Nachricht (Ereignis `waiting`) für jedes
Projekt, dessen Commits länger als 24 Stunden warten, mit den Stunden und der Zahl der Commits. Es fragt `deploys changed`
höchstens einmal in der Stunde und erinnert an ein Projekt einmal: wieder erst, nachdem es live ging und dann erneut wartet.
Standardmäßig aus. Lässt sich `deploys changed` nicht lesen, sagt es das und erinnert dieses Mal an nichts.

**Eskalation.** `DEPLOYS_NOTIFY_ESCALATE_AFTER=30` meldet einen Fehlschlag noch einmal, wenn das neueste Ergebnis des
Projekts 30 Minuten später immer noch dieser Fehlschlag ist, mit „Nicht behoben seit 31 min“ und dem Hinweis `escalated`:
eine Route mit `"events": ["escalated"]` schickt nur diese, etwa an die Person in Bereitschaft. Einmal je Fehlschlag;
standardmäßig aus.

**Erzwungene Deploys.** Ein Deploy, der mit `--force "warum"` (in der App: der Dialog für den Grund) an einem
geschlossenen Fenster oder einem Budget vorbeigegangen ist, wird geschickt mit dem, der ihn gestartet hat, und dem Fakt
„Erzwungen: …“, also Regel und Grund, wie sie im Journal stehen, Schlüssel maskiert. Standardmäßig an. Ein erzwungener
Deploy, den die App bis live oder fehlgeschlagen verfolgt hat, ist diese Nachricht (`live` oder `failed`) mit dem Hinweis
`forced`; von einem im Terminal gestarteten ist nur der Start bekannt (Status `forced`). Eine Route mit
`"events": ["forced"]` schickt nur diese.

**Zuständige.** Ein Projekt mit einem Eintrag in `owners.json` (`deploys owners set shop team-web`) trägt in jeder Nachricht die Angabe „Zuständig“, damit die richtige Person sieht, dass es ihres ist.

**Ein Deploy, der auf Freigabe wartet.** Lehnt `deploys` einen Produktions-Deploy wegen fehlender Freigaben ab (die
Vier-Augen-Regel aus [Team-Modus](../../docs/TEAM.de.md)), sagt das Journal es, und `watch.sh` schickt es als Ereignis `approval`:
„shop-web waits for approval“, mit „Approvals: 0 of 2“, dem Commit, wer es versucht hat, und dem freizugebenden Pull Request als
Knopf. Jeder Commit wird einmal am Tag erfragt, egal wie oft es versucht wird. Eine Route mit `"events": ["approval"]` schickt diese
an die Personen, die freigeben. Dadurch wird nichts deployt; nach der Freigabe startet ein Mensch den Deploy.

**Nur wenn sich etwas geändert hat.** `--only-changes` schickt die Zusammenfassung nur, wenn sie sich von der zuletzt
geschickten unterscheidet (ohne die Datumszeile; ein Hash je Ziel in `notify-last.json` im Konfigurationsordner, ein toter
Webhook wird also erneut versucht, die anderen bleiben ruhig), für einen Cron alle
30 Minuten. Ein fehlgeschlagener neuester Build steht `DEPLOYS_NOTIFY_FAILED_DAYS` Tage (Standard 7) unter „Failed“, nicht für immer.

**Der Wochen-Digest.** `--digest` schickt stattdessen `deploys digest`: Deploys und Fehlschläge der letzten Tage, die Projekte, die
letzten Fehlschläge, wer Bereitschaft hat, und die Ersparnis, an dieselben Ziele und Formate.

```bash
integrations/notify/notify.sh --digest                       # die letzten 7 Tage, jeden Montag per cron oder launchd
integrations/notify/notify.sh --digest --days 1 --no-savings # ein täglicher, ohne GitHub und die Hosts zu fragen
integrations/notify/notify.sh --digest --quiet-when-empty    # nichts nach einer Woche ohne Zeile im Journal
```

Kann `deploys digest` nicht antworten, wird nichts geschickt, und der Exit-Code ist 1.

**Um eine Freigabe bitten.** `--ask <project>` schickt, was ein Produktions-Deploy noch braucht (`deploys team ask`, siehe
[Team-Modus](../../docs/TEAM.de.md)): den Commit, wie viele Freigaben er hat und braucht, wer fragt, und den freizugebenden Pull
Request als Knopf. Sind die Freigaben da, wird nichts geschickt; dadurch wird nie etwas deployt.

```bash
integrations/notify/notify.sh --ask shop-web
```

**Mehr als ein Ziel.** `DEPLOYS_NOTIFY_URLS` nimmt mehrere Adressen, durch Kommas getrennt (Slack und ntfy zugleich); scheitert
eine, hält das die anderen nicht auf, und der Exit-Code ist 1, wenn eine scheiterte.
**Die Adresse aus einer plist oder crontab heraushalten.** `DEPLOYS_NOTIFY_URL_FILE` nennt eine Datei (`chmod 600`), deren erste
Zeile die Adresse ist; eine Datei, die Gruppe oder andere lesen können, wird abgelehnt. Ist keine Adress-Variable gesetzt, gilt
die Datei von `deploys notify` (`notify-webhook` im Konfigurationsordner, `plain` in der zweiten Zeile für ntfy). **Ein Signatur-Geheimnis ohne Ausfall
wechseln:** Setze neben `DEPLOYS_NOTIFY_SECRET` auch `DEPLOYS_NOTIFY_SECRET_PREV` (das alte) und `DEPLOYS_NOTIFY_KEY_ID`: Die
Nachricht trägt dann `X-Deploy-Center-Signature` (neu), `X-Deploy-Center-Signature-Previous` (alt) und `X-Deploy-Center-Key-Id`,
und der Empfänger nimmt beide an, bis das alte Geheimnis wegfällt.
Eine signierte Nachricht trägt auch `X-Deploy-Center-Delivery` (eine ID je Nachricht, gleich bei Wiederholungen) und
`X-Deploy-Center-Event` (`summary` oder `deploy`), damit ein Empfänger eine schon erhaltene Nachricht verwerfen kann.

Das Format wird aus dem Host geraten. Um es selbst zu wählen, setze `DEPLOYS_NOTIFY_FORMAT`.

| Format | Host | Geschickt als |
|---|---|---|
| `discord` | discord.com | `{"content": …}`, mit abgeschalteten Erwähnungen (`allowed_mentions`) |
| `telegram` | api.telegram.org | `{"text": …}`. Der Chat gehört in die Adresse: `…/bot<token>/sendMessage?chat_id=<id>` |
| `ntfy` | ntfy.sh, ntfy.* | reiner Text |
| `teams` | *.webhook.office.com, *.logic.azure.com, Power Automate | Eine Adaptive Card. Leg die Adresse in Teams mit dem Workflow „Post to a channel when a webhook request is received“ an. |
| `googlechat` | chat.googleapis.com | `{"text": …}`, der Link als `<url\|label>` |
| `matrix` | (setze `DEPLOYS_NOTIFY_FORMAT=matrix`) | `{"text": …, "username": …}` für einen allgemeinen Webhook von [matrix-hookshot](https://github.com/matrix-org/matrix-hookshot) |
| `custom` | nie geraten: setze `DEPLOYS_NOTIFY_FORMAT=custom` | Dein eigener Inhalt für Opsgenie oder eine Lambda: `DEPLOYS_NOTIFY_TEMPLATE` ist ein jq-Programm, dessen Eingabe `{text, url, label}` ist und dessen Ausgabe der JSON-Inhalt, z. B. `{summary: .text}`. |
| `pushover` | api.pushover.net | JSON mit deinen Schlüsseln aus `DEPLOYS_PUSHOVER_TOKEN` (die App) und `DEPLOYS_PUSHOVER_USER`. Adresse: `https://api.pushover.net/1/messages.json` |
| `email` | eine Adresse mit `smtps://` oder `smtp://` | Eine E-Mail als reiner Text, siehe unten. |
| `gotify` | eine Adresse, die auf `/message?token=…` endet | `{"title", "message", "extras"}`; ein Tippen öffnet den Link. Selbst betriebenes [Gotify](https://gotify.net): `https://gotify.example.com/message?token=<app token>`, oder die Adresse ohne Token und das Token in `DEPLOYS_NOTIFY_TOKEN` (geschickt als `X-Gotify-Key`, über stdin). `DEPLOYS_NOTIFY_PRIORITY` nimmt die Namen von ntfy (`high` ist 8) oder `0`–`10`. |
| `webex` | webexapis.com | `{"text": …}` für einen eingehenden Webhook von Webex (`https://webexapis.com/v1/webhooks/incoming/<id>`). Reiner Text, also kann ein Name keine Erwähnung und keinen Link einfügen. |
| `feishu` | open.feishu.cn, open.larksuite.com | Eine Textnachricht für einen eigenen Bot bei Feishu oder Lark (`…/open-apis/bot/v2/hook/<id>`). Sie antworten auch mit HTTP 200, wenn sie ablehnen (ein fehlendes Schlüsselwort, eine verlangte Signatur): Ein `code` ungleich 0 zählt als fehlgeschlagen und wird gezeigt. Signaturprüfung („sign“) wird nicht unterstützt: nimm ein Schlüsselwort oder eine IP-Liste. |
| `dingtalk` | oapi.dingtalk.com | Eine Textnachricht für einen eigenen Roboter bei DingTalk (`…/robot/send?access_token=<token>`), niemand wird @-erwähnt. Ein `errcode` ungleich 0 zählt als fehlgeschlagen. Signieren („加签“) wird nicht unterstützt: nimm ein Schlüsselwort oder eine IP-Liste. |
| `wecom` | qyapi.weixin.qq.com | Eine Textnachricht für einen Gruppen-Roboter bei WeCom (`…/cgi-bin/webhook/send?key=<key>`), auf 2000 Byte gekürzt. Ein `errcode` ungleich 0 zählt als fehlgeschlagen. |
| `mattermost` | nie geraten: setze `DEPLOYS_NOTIFY_FORMAT=mattermost` | Ein Nachrichtenanhang mit dem Link als Titel. `@`-Erwähnungen benachrichtigen niemanden. Ohne diese Einstellung bekommt ein Mattermost-Hook das Slack-Format, das er auch liest. |
| `zulip` | eine URL mit `/api/v1/external/slack_incoming` | Reiner Text für den Slack-kompatiblen Hook von Zulip (`…?api_key=<key>&stream=<name>`), niemand wird @-erwähnt. |
| `line` | api.line.me | LINE Messaging API: `…/v2/bot/message/broadcast` (alle Follower) oder `…/push` mit `DEPLOYS_LINE_TO`. Das Channel-Access-Token steht in `DEPLOYS_NOTIFY_TOKEN`. |
| `signal` | eine Adresse, die auf `/v2/send` endet | Eine Nachricht über deinen eigenen Server mit [signal-cli-rest-api](https://github.com/bbernhard/signal-cli-rest-api) (`https://signal.example.com/v2/send`). `DEPLOYS_SIGNAL_NUMBER` ist das Konto (`+491701234567`), `DEPLOYS_SIGNAL_RECIPIENTS` die Nummern oder `group.<id>`, an die geschickt wird, durch Kommas getrennt. Die Nummern kommen erst beim Schicken dazu, also gibt `--dry-run` sie nicht aus. Im eigenen Netz über `http://` den Host in `DEPLOYS_NOTIFY_ALLOW_HTTP_HOSTS` eintragen. |
| `bark` | api.day.app | Ein Push an die iOS-App [Bark](https://github.com/Finb/Bark): `https://api.day.app/<device key>` (der Schlüssel ist geheim: Er geht über stdin an curl). Ein Tippen öffnet den Link. `DEPLOYS_NOTIFY_PRIORITY` `high`/`urgent` ist ein zeitkritischer Push, `min`/`low` ein passiver. Eigener bark-server: setze `DEPLOYS_NOTIFY_FORMAT=bark`. |
| `wecom` | qyapi.weixin.qq.com | Eine Textnachricht für einen WeCom-Gruppenroboter (`…/cgi-bin/webhook/send?key=<key>`). Ein `errcode` ungleich 0 zählt als fehlgeschlagen. WeCom nimmt 2048 Bytes: ein längerer Text wird gekürzt. |
| `line` | api.line.me | Eine Push-Nachricht über die LINE Messaging API: `https://api.line.me/v2/bot/message/push`, das Channel Access Token in `DEPLOYS_NOTIFY_TOKEN` (über stdin) und die Id des Empfängers in `DEPLOYS_LINE_TO` (Person, Gruppe oder Raum: `U`, `C` oder `R` und 32 Zeichen). LINE zählt Pushes auf den Tarif des Kontos an. |
| `mattermost` | nie geraten: setze `DEPLOYS_NOTIFY_FORMAT=mattermost` | Ein Attachment für einen eingehenden Webhook von Mattermost, der Titel verlinkt die Seite. `@all`, `@channel` und `@here` in einem Text rufen niemanden. |
| `zulip` | ein Pfad `/api/v1/external/slack_incoming` | Ein Text für den Slack-kompatiblen Webhook von Zulip (`https://chat.example.com/api/v1/external/slack_incoming?api_key=<key>&stream=deploys`). `@**all**` in einem Text ruft niemanden. |
| `pagerduty` | events.pagerduty.com | [PagerDuty Events API v2](https://developer.pagerduty.com/docs/events-api-v2/overview/): `https://events.pagerduty.com/v2/enqueue` (oder `events.eu.pagerduty.com`) mit dem Integrationsschlüssel in `DEPLOYS_PAGERDUTY_KEY` (kommt beim Schicken dazu, `--dry-run` gibt ihn nie aus). Mit `--event` und `watch.sh` öffnet ein fehlgeschlagener Deploy einen Vorfall je Projekt (Schwere error), und der nächste Deploy, der live geht oder zurückgerollt wird, löst ihn auf; Builds, Wartendes und Texte sind getrennte Info-Ereignisse: Leg in PagerDuty eine Ereignisregel an, die Schwere info unterdrückt, wenn sie niemanden alarmieren sollen. |
| `slack` | alles andere | `{"text": …}`, mit Block-Kit-Blöcken, wenn es einen Link gibt. Slack und die meisten kompatiblen Hooks. |
| `plain` | nie geraten: setze `DEPLOYS_NOTIFY_FORMAT=plain` | `{"text": …}` und sonst nichts, keine Blöcke: für einen selbst betriebenen Hook bei Mattermost, Rocket.Chat oder im Stil von Zulip, der die Blöcke von Slack nicht mag. |
| `json` | nie geraten: setze `DEPLOYS_NOTIFY_FORMAT=json` | Eine feste Form für Zapier (Webhooks by Zapier, Catch Hook), Make (Custom webhook), n8n (Webhook-Node), IFTTT oder einen eigenen Empfänger: `{"schema": 1, "event": "deploy", "at": …, "text": …, "url": …, "project": …, "status": "failed", …}`, oder `"event": "summary"` nur mit dem Text. Die Schlüssel sind immer englisch und stehen in [event.schema.json](event.schema.json). Für n8n importierst du [examples/n8n-deploy-events.json](examples/n8n-deploy-events.json): Das trennt gescheiterte Deploys vom Rest. |

ntfy nimmt auch `DEPLOYS_NOTIFY_PRIORITY` (`1`–`5`, oder `min`, `low`, `default`, `high`, `urgent`), `DEPLOYS_NOTIFY_TAGS`
(`rocket,warning`) und `DEPLOYS_NOTIFY_TOKEN`, ein Zugriffstoken für ein geschütztes Topic; das Token geht wie die Adresse über
stdin an curl.

**E-Mail.** Gib eine SMTP-Adresse mit der Anmeldung darin an, und die Adressen:

```bash
export DEPLOYS_NOTIFY_URL='smtps://user:password@smtp.example.com:465'   # ein Geheimnis, wie eine Webhook-Adresse
export DEPLOYS_NOTIFY_MAIL_FROM='deploys@example.com'
export DEPLOYS_NOTIFY_MAIL_TO='dev-one@example.com, dev-two@example.com'
```

`smtps://` ist TLS von Anfang an; `smtp://` (Port 587) muss mit STARTTLS auf TLS wechseln, sonst wird nichts geschickt, außer an
ein Relay auf diesem Rechner (`smtp://localhost`). Die Adresse, der Absender und die Empfänger gehen über stdin an curl, nie über
seine Befehlszeile. Der Betreff ist die erste Zeile der Nachricht. Adressen sind schlicht (`name@example.com`, keine Anzeigenamen),
höchstens 20 Empfänger. Kodiere ein `@` oder `:` im Passwort mit Prozentzeichen.

Die Adresse geht über stdin an curl, also erscheint sie nie in der Prozessliste. Sie muss `https://` sein (`http://` nur für
localhost). curl gibt nach 20 Sekunden auf und versucht ein 408, 429 oder 5xx und eine gescheiterte Verbindung noch dreimal (nie nach einem Timeout, wenn die
Nachricht schon gesendet war, damit nichts doppelt ankommt); ein Text über der Grenze von Discord oder
Telegram wird mit einem Hinweis gekürzt. „Heute“ ist der UTC-Tag, oder der Tag in `DEPLOYS_NOTIFY_TZ` (zum Beispiel
`Europe/Berlin`), sonst in `DEPLOYS_TZ`, das auch der Digest nutzt. Ein Zonenname, der keiner ist, wird abgelehnt.

Um sie jeden Tag zu schicken, plane das Skript mit launchd oder cron, oder in CI mit dem Docker-Image.

Noch nicht getestet: ein echtes Schicken an jeden Dienst. Die Inhalte werden mit `--dry-run` und einem Stellvertreter-curl geprüft.
Alle Zusätze auf einen Blick: [was getestet ist](../README.de.md#was-getestet-wird-und-was-nicht).

## Weitere Einstellungen

| Variable | Bedeutung |
| --- | --- |
| `DEPLOYS_NOTIFY_FAILED_DAYS` | wie viele Tage ein fehlgeschlagener neuester Build unter „Failed“ steht (Standard 7) |
| `DEPLOYS_NOTIFY_LINK` | der Link des Knopfs und der Zeile „Open“ (wie `--link`): nur `https://`, keine Anführungszeichen oder Leerzeichen |
| `DEPLOYS_NOTIFY_LOCK_MINUTES` | `watch.sh`: Eine Sperre, die älter ist als das (Standard 60), wird übernommen, auch wenn ihre PID lebt (nach einem Absturz oder Neustart kann die PID einem anderen Prozess gehören) |
| `DEPLOYS_NOTIFY_ALLOW_HTTP_HOSTS` | Hostnamen, durch Kommas getrennt, die über `http://` erreicht werden dürfen (ein ntfy- oder Matrix-Server im eigenen Netz); `localhost` darf immer |

Ein abgelehntes Schicken gibt die erste Zeile der Antwort aus (`invalid_blocks` von Slack, ein JSON-Fehler von Discord), gekürzt und
ohne alles, was wie ein Token aussieht. Ein Zonenname in `DEPLOYS_NOTIFY_TZ`, den dieser Rechner nicht kennt, wird abgelehnt, statt
die Uhr als UTC zu lesen. ntfy-Nachrichten tragen auch einen Header `Click`: Ein Tippen öffnet den Link.
