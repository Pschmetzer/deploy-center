# Live-Fehler: was auf den laufenden Seiten kaputt ist

`deploys live-errors` sammelt, was auf deinen Live-Seiten schiefgeht, und führt es als Liste, so wie ein Fehler-Tracker. Dafür braucht es keinen weiteren Dienst, keine Datenbank und kein Konto: vier Quellen, eine Liste auf diesem Mac (`live-errors.json` im Konfigurationsordner).

| Quelle | Was sie sieht | Einschalten |
|---|---|---|
| Server | Fehler im Laufzeit-Log jedes Vercel- und Render-Projekts | `deploys live-errors schedule on` (alle 15 Minuten) |
| Browser | was im Browser eines Besuchers abstürzt | drei Dateien in der Seite, siehe [examples/browser-errors](../examples/browser-errors) |
| Prüfung | eine Prüfung nach dem Deploy (in der App oder `deploys verify`) bekam eine schlechte HTTP-Antwort | von selbst; erledigt, sobald dieselbe Adresse wieder besteht. Gar keine Antwort zählt nicht: das kann dein Netz sein |
| Durchlauf | Seiten, die nicht laden, Knöpfe, die nicht klickbar sind, abgeschnittene Fenster, Seiten breiter als das Handy, kaputte Bilder, `undefined` im Text | `deploys site-walk setup`, dann `deploys site-walk schedule on` (täglich) |

In der App: Info Center, Reiter „Live-Fehler“.

```bash
deploys live-errors                          # open issues, newest first
deploys live-errors show 12                  # where, how often per day, the stack, its fix
deploys live-errors resolve 12               # comes back as a regression when a later release shows it again
deploys live-errors ignore 12
deploys live-errors fix on                   # every hour open issues go to a Claude bug scan
deploys site-walk run shop --pages 10        # one site now
deploys site-walk skip shop
```

- **Zusammengefasst.** Fehler, die sich nur in Zahlen, IDs oder Werten in Anführungszeichen unterscheiden, sind ein Eintrag, mit Anzahl pro Tag und dem Release, in dem er zuerst auftrat.
- **Neue und wiedergekehrte Fehler** werden einmal gemeldet. Ein Fehler, der 14 Tage nicht auftritt, gilt von selbst als erledigt, einer aus dem Durchlauf, sobald seine Seite ohne ihn durchlaufen wurde.
- **Fixes** sind aus, bis du sie einschaltest. Claude bekommt bis zu fünf Fehler eines Repos und öffnet einen Pull Request ([Bug-Scan](SCAN.de.md)); er mergt und deployt nie. Einen Fehler bekommt er einmal, und erneut (höchstens dreimal) nur, wenn ein Release nach dem Fix ihn noch zeigt. Liegt die Ursache nicht im Code (eine fehlende Einstellung, ein Dienst, den es nicht mehr gibt), ändert er nichts und sagt das.

## Daten

Eine Logzeile kann Kundendaten enthalten. Bevor etwas gespeichert wird, werden Schlüssel geschwärzt und Werte in Anführungszeichen, E-Mail-Adressen, IP-Adressen, Links, IDs und lange Zahlen entfernt. Ein Name ohne Anführungszeichen bleibt stehen, halte also personenbezogene Daten aus deinen Logs heraus. Nichts verlässt diesen Mac außer den Fehlern, die Claude beheben soll.

An eine Route für Browser-Fehler kann jeder Text schicken, auch Text, der für Claude gedacht ist. Deshalb bekommt Claude eine Browser-Meldung nur, wenn sie eine der JavaScript-Engine selbst ist („x is not a function“), und Stack-Zeilen nur, wenn sie wie welche aussehen.

## Der Durchlauf

Er öffnet eine Seite in deinem Chrome ohne Fenster, auf Desktop- (1440 × 900) und Handygröße (390 × 844), und drückt, was sich drücken lässt.

- **Er verändert nichts.** Anfragen außer GET, HEAD und OPTIONS verlassen den Browser nie, Analyse-Aufrufe auch nicht. Knöpfe zum Kaufen, Senden, Löschen, Herunterladen oder Abmelden drückt er nicht, Formulare schickt er nicht ab.
- **Er meldet sich nirgends an.** Seiten hinter einer Anmeldung sieht er nicht.
- **Bis zu 40 Seiten am Tag pro Website** (`--pages`), die am längsten nicht gesehenen zuerst, drei je Art. Eine große Website ist so über mehrere Tage komplett durchlaufen.
- **Funde, die so gewollt sein können** (ein Knopf, der scheinbar nichts tut, eine Karte über einem Knopf), stehen in der Liste, gehen aber nicht an Claude.

Er braucht Node.js und Chrome; `setup` installiert `playwright-core` von npm in den Konfigurationsordner.

## Deine Liste

Manches löst keine Code-Änderung: ein fehlender Schlüssel, eine Datenbank-Migration, eine Freigabe, eine abgelaufene Anmeldung. Das steht auf einer Liste zum Abhaken, hinter dem Knopf **Deine Liste** im Hauptfenster (`deploys todo`).

- **Von selbst**: Live-Fehler, bei denen Claude im Code nichts zu ändern fand oder aufgegeben hat, mit dem, was du laut Claude tun musst; Pull Requests, die auf eine Freigabe warten; abgelaufene Anmeldungen. Sie verschwinden von selbst, sobald sie erledigt sind. Die App sieht alle 15 Minuten nach, solange ihr Hauptfenster offen ist.
- **Eigene**: im Fenster eintippen oder `deploys todo add "Text" --project <p> --url <https…> --note "wie"`. Eine Claude-Sitzung kann genauso Punkte eintragen. Mit mehrfachem `--step "…"` steht der Weg dabei, mit `--copy "Label=Wert"` Werte zum Kopieren (eine Domain, der Name einer Variable): das Fenster zeigt je einen Knopf. Ein Geheimnis wird abgelehnt. `--blocks <Aufgabe|Projekt>` (mehrfach) sagt, was auf den Punkt wartet; die Liste zeigt zuerst, was am meisten aufhält.
- **Abgehakt**: Ein Live-Fehler gilt damit als gelöst und kommt wieder, wenn er erneut auftritt. Eine Freigabe oder Anmeldung bleibt weg, bis sie erledigt war und neu ansteht. Eigene abgehakte Punkte bleiben 30 Tage erhalten.

**Auto-Claude** (der Schalter oben im Fenster oder `deploys todo auto on`): Claude versucht die offenen Punkte selbst, ein Projekt nach dem anderen, in einer Sitzung ohne Fenster auf diesem Mac. Was gelöst und geprüft ist, wird abgehakt; beim Rest steht am Punkt, was fehlt. Einen Punkt, der dich braucht, versucht Claude erst wieder, wenn du den Schalter aus- und einschaltest. Abgelaufene Anmeldungen bleiben bei dir, und Claude hat die Anweisung, nie Passwörter anzufassen, Geld auszugeben, Nachrichten zu senden, Daten zu löschen oder Pull Requests freizugeben. Gemergt, live gestellt oder migriert wird nur, wo deine eigene `CLAUDE.md` es erlaubt. Es läuft im Auto-Modus von Claude Code, verbraucht deinen Claude-Plan und wartet, solange der Mac überlastet ist. Nach dem Ausschalten macht eine laufende Sitzung noch fertig. Log: `~/Library/Logs/DeployCenter-todo-auto.log`.

Die Liste liegt in `~/.config/deploys/todo.json`, nur auf diesem Mac. Texte werden maskiert; schreib keinen Schlüssel hinein.

## Was es nicht ist

Keine Sitzungsaufzeichnung, kein Tracing, keine Source Maps: Ein Browser-Stack nennt die gebaute Datei, nicht deine Quellzeile. Vercel hält Laufzeit-Logs nur begrenzt vor; Fehler aus einer Zeit, in der dieser Mac länger als eine Stunde schlief, können fehlen. Wer das braucht, nimmt Sentry; `deploys sentry` meldet ihm deine Releases.
