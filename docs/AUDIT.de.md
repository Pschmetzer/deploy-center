# Das Audit-Log der iPhone-App

[English](AUDIT.md)

Die iPhone-App schreibt auf, was auf dem Handy getan wurde: eine JSON-Zeile je Aktion, im Format des Journals auf dem Mac
(`deploys journal`), sodass dieselben Werkzeuge sie lesen. Diese Seite sagt, was aufgezeichnet wird, wo, wie lange und
wie du es prüfst.

## Was eine Zeile enthält

`at` (UTC, auf die Sekunde), `event` (aus der Tabelle unten), `result` (das Wort des Journals: `other`, `rollback`,
`cancelled`, `skipped`, `forced` oder `note`), `platform`, `name` (das Projekt), `by` (der Login beim Anbieter, wenn
bekannt, sonst `device`), `detail`, Änderungsklasse und Ticket eines Deploys, `device` (ein Hash dieser Installation, nie ihr Name), `prevHash` und
`seq`, eine Zählung, die mit jeder Zeile um eins steigt, neben der Zeit, die die Uhr des Handys verstellen kann, und
`v`, das Format der Zeile (1), und `tz`, der Abstand des Handys zu UTC beim Schreiben (`+01:00`). `v` ändert sich nur, wenn ein Feld seine Bedeutung ändert; ein Leser behält Felder, die er
nicht kennt. Jedes Detail läuft zuerst durch die Maskierung der App; ein Detail, das sie nicht maskieren kann, wird nicht
gespeichert. Ein Schlüssel oder Token kommt nie hinein.

Der Commit eines Deploys oder Rollbacks kommt als SHA hinein (`sha`). Sein Titel kommt nur hinein (`commitTitle`), wenn
die Einstellung „Commit-Titel protokollieren“ an ist; sie ist anfangs aus, weil ein Commit-Titel einen Kunden oder einen
Plan nennen kann. Solange sie aus ist, wird der Titel in einem Detail, das ihn zitiert, durch `[commit title not logged]`
ersetzt.
Ein Deploy kann außerdem `teamFile` tragen, den Commit der Teamdatei, deren Regeln für ihn galten, und `team.loaded`
nennt diese Datei, wenn sie gelesen wird.

## Wo und wie lange

Eine Datei je Monat (`audit-2026-12.jsonl`, UTC; ab 5 MB ein zweiter Teil `audit-2026-12.2.jsonl`) im eigenen Ordner
der App auf dem Handy, nicht im Ordner, den sie mit den Widgets teilt. Sie ist in keinem Backup und nicht in der
Einstellungsdatei. Die Kette läuft über die Dateien weiter: Die erste Zeile eines Monats trägt den Hash der letzten Zeile
des Monats davor, die Dateien nacheinander gelesen prüfen sich also wie eine. Ein Monat geht ganz, sobald er länger als
die Aufbewahrungsfrist vorbei ist: 90 oder 365 Tage, wenn die Person eine wählt (ohne Frist geht nichts); eine
verwaltete Konfiguration kann sie setzen oder verlängern (`auditRetentionDays`) und das Löschen des Logs verbieten (`auditLogLocked`), siehe [MDM.de.md](MDM.de.md). Die neueste
Datei geht nie. Eine ältere einzelne Datei `audit.jsonl` bleibt der erste Teil und behält ihre letzten 5.000 Zeilen.

## Prüfen

Jede Zeile trägt den SHA-256 der Zeile davor (`prevHash`), sodass eine geänderte oder entfernte Zeile die Kette an dieser
Stelle bricht. Diese Version der App hat noch keinen Bildschirm, der das Log zeigt oder exportiert. Eine Datei, die auf
einen Mac kommt, prüfst du mit:

```bash
cat audit.jsonl audit-2026-11.jsonl audit-2026-12.jsonl audit-2026-12.2.jsonl > phone-audit.jsonl   # älteste zuerst: audit.jsonl, dann nach Monat, jeder Monat vor seinem Teil .2
deploys audit verify phone-audit.jsonl
```

Die Prüfung der App nennt außerdem eine Zeile, deren Zeit vor der Zeile davor liegt: Die Uhr des Handys wurde
zurückgestellt, diese Zeiten sind also nicht sicher, auch wenn die Kette hält. Sie nennt auch eine Zeile, deren `seq` nicht
die der Zeile davor plus eins ist: Eine Zeile davor fehlt, oder zwei Zeilen wurden vertauscht.

Findet die App ihre eigene Kette gebrochen, schreibt sie eine Zeile `chain.restarted`, die die gebrochenen Zeilen in
`brokenAt` nennt (und über ihre `seq` in `brokenSeq`, die auch nach dem Kürzen des Logs stimmt) und von der letzten Zeile aus weiter verkettet, sodass das Log weitergeht und der Bruch sichtbar bleibt.
Ihre Prüfung sagt dann, dass der Bruch vermerkt wurde, zählt ihn aber weiter als Bruch: Verlassen kann man sich nur auf
die Zeilen vor dem Bruch und die nach dem Vermerk.

Für einen Export baut die App ein kleines JSON-Manifest, das neben die Zeilen kommt (`AuditLog.manifest`; der
Bildschirm zum Exportieren fehlt noch). Sein `kind` ist `deploy-center-audit-export`; es enthält den Geräte-Hash, die App-Version, die erste und letzte Zeit, die Zahl der Zeilen, Hash und `seq` der ersten und letzten Zeile und ob die Kette
hielt. Die Zeilen selbst bleiben genau so, wie sie geschrieben wurden, damit ihre Kette weiter prüfbar ist.

Ein Export eines einzelnen Projekts enthält dessen Zeilen genau so, wie sie geschrieben wurden, mit einem Manifest der Art
`deploy-center-audit-export-project`, das ihre Zeilennummern im ganzen Log und den SHA-256 jeder Zeile nennt. Ihre Kette
hält für sich allein nicht, weil die Zeilen dazwischen fehlen: Prüfe einmal das ganze Log und finde dann jede Zeile des
Teils über ihren Hash darin.

Die App prüft ihr Log beim Start; das Ergebnis steht als eine Zeile unter „Limits und Schlüssel“ (`AuditLog.startCheck`).

Um mehrere Macs zusammenzuführen, führt jeder `deploys audit export --logs --out <datei>` aus: eine Datei mit seinem
Journal und seinem Team-Journal, die Zeilen wie geschrieben. `deploys audit import` prüft beide Ketten, bevor es eine
davon behält; die importierten Freigaben und Deploys zählen bei `audit gaps`, `audit approvals` und
`deploys compliance`.

`deploys audit import <datei>` legt ein geprüftes Log auf dem Mac ab, und `deploys audit list` zeigt es zusammen mit dem
Journal und dem Team-Journal (`--csv` für eine Tabelle; eine Zelle, die mit `=`, `+`, `-` oder `@` beginnt, wird
markiert, damit keine Formel läuft).

## Deploys außerhalb der Regel

`deploys audit gaps` listet die Produktions-Deploys von Projekten, die Freigaben brauchen (`"approvals"` in
deploy-center.json), ohne eine Freigabe in ihrer Nähe im Team-Journal: von 15 Minuten vor dem Deploy bis 5 Minuten danach,
dieselbe Regel wie bei `deploys compliance`. Die Deploys kommen aus den Journalen (dieses Macs und importierten) und vom
Host jedes solchen Projekts, wie `deploys history <projekt> 100` ihn liest; so zählt auch einer, der im Dashboard des Hosts
oder auf einem anderen Mac gestartet wurde. Ein Deploy mit `--force` steht getrennt da, mit seiner Begründung. Der Befehl
endet mit Exit 1, wenn es eine Lücke gibt, und mit Exit 3, wenn es keine gibt, aber ein Host nicht gelesen werden konnte
oder seine letzten 100 Deploys nicht bis zum Anfang des Zeitraums reichen: Er sagt welche, und dort sind nur die Journale
geprüft (`--exit-zero` nur für einen Bericht). `deploys compliance` fragt keinen Host und prüft nur die Journale. Die App
hat dieselbe Freigabe-Regel (`ApprovalGaps`); ihr Bildschirm fehlt noch.

```bash
deploys audit gaps --days 90
```

## Zahlen zu Freigaben

`deploys audit approvals` liest das Team-Journal: je Projekt, wie viele Deploys freigegeben wurden und wie lange ein
Commit wartete, vom ersten „Waiting for approval“ im Journal bis zur Freigabe (eine Freigabe, auf die niemand wartete, hat
keine Wartezeit), und wie viele Freigaben jede Person gab. Personen werden nummeriert, außer mit `--names`, damit die
Zahlen geteilt werden können, ohne zur Rangliste von Kollegen zu werden. `--csv` listet jede Freigabe für eine Prüfung.
Die App hat dieselbe Regel (`ApprovalStats`) für Insights.

## Ereignisse

Die Namen bleiben gleich: Filter, Exporte und Berichte verwenden sie. `scripts/check-audit-events.py` prüft, dass diese
Tabelle, die englische, die App (`ios/App/AuditLog.swift`) und `deploys audit` (`lib/x-audit.sh`) dieselben Ereignisse
nennen und dass „Schon geschrieben“ sagt, welche diese Version der App aufzeichnet (`AuditTrail.record`). Die übrigen
kennen das Log, seine Prüfungen und `deploys audit`, und die App baut ihre Zeilen, aber ihre Bildschirme schreiben sie
noch nicht.

| Ereignis | Aktion in `deploys audit` | Schon geschrieben | Wann |
| --- | --- | --- | --- |
| `deploy.started` | `deploy` | ja | Ein Deploy in Production oder Preview wurde vom Handy gestartet, nach dem Tippen und Face ID. |
| `rollback.started` | `rollback` | ja | Ein Rollback wurde vom Handy gestartet. |
| `deploy.cancelled` | `cancel` | ja | Ein laufender Build wurde vom Handy abgebrochen. |
| `deploy.verified` | `verify` | noch nicht | Die Prüfung nach dem Live-Gang wurde bestätigt (`requireVerify`). |
| `policy.refused` | `refused` | ja | Ein Deploy oder Rollback wurde abgelehnt: Freigabe fehlt, Freeze, geschlossenes Fenster, Rolle. Mit Grund. |
| `deploy.breakglass` | `force` | noch nicht | Ein Production-Deploy durch einen Freeze oder ein geschlossenes Fenster, mit schriftlichem Grund (Break Glass). |
| `deploy.followup` | `followup` | noch nicht | Die Nachbereitung eines Break-Glass-Deploys (wie `deploys change ack`). |
| `key.added` | `key` | ja | Ein Schlüssel wurde hinzugefügt: Anbieter und Fingerabdruck, nie der Schlüssel. |
| `key.removed` | `key` | ja | Ein Schlüssel wurde entfernt. |
| `key.checked` | `key` | noch nicht | Ein Schlüssel wurde beim Anbieter geprüft (geht, Rechte, Ablauf). |
| `key.replaced` | `key` | ja | Eine Rotation: der alte Fingerabdruck durch den neuen ersetzt. |
| `key.rewritten` | `key` | noch nicht | Der strenge Schutz wurde umgeschaltet: Alle Schlüssel wurden neu geschrieben. |
| `key.suspected` | `key` | noch nicht | „Dieser Schlüssel ist vielleicht bekannt“: Er wurde gelöscht und die Seite zum Widerrufen geöffnet. |
| `access.reviewed` | `review` | noch nicht | Die Liste der Schlüssel wurde angesehen und bestätigt (Zugriffsprüfung). |
| `identity.changed` | `key` | noch nicht | Ein Anbieter nennt einen anderen Login als beim letzten Mal. |
| `access.lost` | `key` | noch nicht | Ein Anbieter lehnte einen Schlüssel ab, der vorher ging; sein Cache wurde geleert. |
| `settings.imported` | `settings` | noch nicht | Eine Einstellungsdatei wurde importiert. |
| `settings.exported` | `settings` | noch nicht | Die Einstellungen wurden exportiert (ohne Schlüssel). |
| `managed.changed` | `settings` | noch nicht | Die verwaltete Konfiguration (MDM) hat sich geändert. |
| `lock.changed` | `settings` | noch nicht | Die App-Sperre oder der strenge Schutz wurde ein- oder ausgeschaltet. |
| `unlock.failed` | `unlock` | noch nicht | Face ID oder der Code schlug vor einer Aktion fehl (eine Anzahl, nie biometrische Daten). |
| `role.changed` | `settings` | ja | Die Rolle auf diesem Handy hat sich geändert. |
| `incident.started` | `incident` | ja | Ein Incident wurde vom Handy begonnen. |
| `incident.ended` | `incident` | ja | Ein Incident wurde beendet. |
| `audit.exported` | `export` | ja | Dieses Audit-Log wurde exportiert (JSON Lines oder CSV). |
| `data.deleted` | `delete` | noch nicht | Daten, die die App nach ihren Fristen oder auf Wunsch gelöscht hat: was und wie viele. |
| `deploy.unclear` | `deploy` | ja | Die Verbindung brach ab, während ein Deploy angefragt wurde: Er kann gestartet sein oder nicht. Mit Versuchs-ID. |
| `deploy.clarified` | `deploy` | noch nicht | Was aus einem unklaren Start wurde, mit derselben Versuchs-ID. |
| `account.relabeled` | `settings` | noch nicht | Das Etikett eines Kontos wurde geändert: altes und neues Etikett. |
| `chain.restarted` | `chain` | noch nicht | Die App hat die Kette ihres Logs gebrochen gefunden: Diese Zeile nennt die gebrochenen Zeilen, und das Log geht von dort weiter. |
| `app.updated` | `update` | noch nicht | Die App wurde aktualisiert: die Version davor und jetzt. |
| `team.loaded` | `settings` | noch nicht | Die Teamdatei wurde gelesen: ihr Repository und der Commit der Datei, damit klar ist, welche Regeln galten. |
| `observer.changed` | `settings` | noch nicht | Der Beobachter-Modus wurde ein- oder ausgeschaltet, und von wo. |
| `autodeploy.on` | `settings` | ja | Auto-Deploy eines Projekts wurde außerhalb der App wieder eingeschaltet. |
| `approval.seen` | `approval` | ja | Die Freigaben, mit denen ein Produktions-Deploy geprüft wurde: wer, wie (Review oder Label), wann, und der Commit. |
| `mac.paired` | `settings` | noch nicht | Dieses iPhone wurde mit einem Mac gekoppelt (iCloud oder QR-Code); der Hash des Macs, nie sein Name. |
| `diagnostics.exported` | `export` | noch nicht | Die Diagnose wurde geteilt: wie viele Zeilen, nie ihr Text. |
| `note` | `note` | noch nicht | Jede andere Notiz. |
