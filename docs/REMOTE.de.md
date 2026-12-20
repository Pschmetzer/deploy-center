# Den Mac vom iPhone steuern

Die iPhone-App kann diesen Mac bitten, zu tun, was `deploys` kann: Claude-Sessions ansehen und ihnen schreiben, Pull
Requests mergen und, wenn du es einschaltest, deployen und zurückrollen. Das iPhone bekommt nie eine Shell. Es signiert
einen Befehl aus einer festen Liste; der Mac prüft ihn noch einmal und führt einen festen `deploys`-Befehl aus. Diese Seite ist
die Spezifikation; `deploys remote` ist die Mac-Seite (`lib/x-remote.sh`).

## Übertragung

Der iCloud-Schlüsselbund, in Gegenrichtung zum [Phone-Feed](IPHONE.de.md): dieselbe Zugriffsgruppe wie Schlüssel und Feed,
also kein neues Entitlement und kein neuer Host. Das iPhone schreibt je Befehl ein Item `cmd.<uuid>`; die Mac-App sieht alle 5
Sekunden nach, gibt das Item an `deploys remote exec` auf stdin und schreibt die Antwort als `ack.<uuid>` (gekürzt, maskiert).
Alte `cmd`- und `ack`-Items werden nach einem Tag entfernt. Läge die mittlere Verzögerung je über 30 Sekunden, wäre CloudKit der
nächste Schritt; sonst ändert sich nichts.

## Kopplung

1. Das iPhone erzeugt einen P-256-Schlüssel in der Secure Enclave (er verlässt sie nie) und zeigt den öffentlichen Schlüssel.
2. Die Mac-App zeigt den Fingerabdruck dieses Schlüssels (`deploys remote fingerprint`): SHA-256 der DER-Form, in Vierergruppen
   Hex. Du vergleichst mit dem iPhone und bestätigst am Mac.
3. `deploys remote pair <gerät> --name <name> --fingerprint <fp>` legt den öffentlichen Schlüssel nur auf diesem Mac unter
   `<config>/remote/devices/` ab, nicht synchronisiert. Ohne den bestätigten Fingerabdruck wird nichts gekoppelt.
4. `deploys remote unpair <gerät>` entfernt ihn. Das iPhone ist danach unbekannt.

## Ein Befehl

Ein JSON-Objekt, nie ein Geheimnis darin:

```
{"args":{},"dev":"phone-a","exp":1797606240,"iat":1797606000,"id":"7b2f...","pin":null,"seq":12,"v":1,"verb":"status"}
```

Kanonische Form: Schlüssel sortiert, keine Leerzeichen, UTF-8, `/` nicht maskiert. Das iPhone signiert den SHA-256 genau dieser
Bytes (ECDSA P-256, DER). Zum Mac geht der Umschlag `{"c":"<der kanonische Text>","s":"<Base64-Signatur>"}`; der Mac prüft die
Bytes von `c` unverändert, es gibt also nichts zu normalisieren.

Der Mac prüft in dieser Reihenfolge: Signatur, Gerät, `v` ist 1, `exp` in der Zukunft und höchstens 5 Minuten nach `iat`, `iat`
höchstens eine Minute voraus, `seq` über dem letzten dieses Geräts, eine `id`, die er nicht im Journal hat, die Klasse an, das
Verb, seine Argumente (feste Form: kein freies Argument, keins beginnt mit `-`) und bei `live` die Pin. Ein Befehl, der Signatur
und Zeit besteht, verbraucht sein `seq`, was danach auch geschieht.

## Klassen

Jede ist am Mac ein- oder ausschaltbar (`deploys remote classes set <klasse> on|off`, und in den Einstellungen der Mac-App).

| Klasse | Standard | Was |
| --- | --- | --- |
| `read` | an | `status`, `list`, `changed`, `prs`, `speed.status`, `freeze.status`, `phone-feed`, `jobs`; Fehlersuche: `doctor`, `perf.status`, `failing`, `sim.status`, `local-sessions`, `remote.journal`, `why`, `explain`, `error-kind`, `logs` (50, 100 oder 200 Zeilen) und `diagnose`, das Paket der harmlosen Abfragen in einer maskierten Antwort (24000 Zeichen) |
| `session` | an | `session.list`, `session.show`, `session.send` (Text über stdin), `session.stop`. Ab hier verlangt das iPhone Face ID. |
| `start` | **aus** | `session.new <Repo> <Ort> <Modell> <Text>`: ein diktierter Auftrag wird eine neue Claude-Session, am Mac (nur bei grünem Lastwächter und weniger als `localMax` laufenden) oder in der Cloud (eine Routine mit Platz). Das ist `deploys dispatch start <Repo> --place local\|cloud --model haiku\|sonnet\|opus --stdin --yes`, der Text geht über stdin; die Session öffnet Branch und Pull Request und mergt oder deployt nie. Das Repo ist ein Ordnername aus `deploys repos`. Face ID am iPhone. |
| `ops` | an | `prs.run`, `speed.on`, `speed.off`, `sim.test`, `feed.refresh` (Phone-Feed jetzt schreiben), `control.abort` (hängenden Test einer Session beenden), `autofix.dismiss`, `jobs.set` (nur prs, prs-cloud, autofix, autofix-persist, guard, loadguard, tasks, nightly, morning, evening) |
| `dev` | **aus** | `git.pull`, `git.switch <Branch>`, `git.stash` (je mit Pin: der Commit, den `git.status` zeigte; der Mac lehnt ab, wenn HEAD weiterging), `docker.start`, `docker.stop` (OrbStack), `dev.start <Repo> <Port>` (startet `npm run dev` des Repos mit `PORT` und `HOST=0.0.0.0`, antwortet mit LAN- und Tailscale-Adresse), `dev.stop`. Face ID. |
| `build` | **aus** | `build.testflight` (`ios/build.sh --archive`, dann `--upload`) und `build.install-mac` (`./build.sh --install`), im Hintergrund aus dem Deploy-Center-Checkout gestartet, Log im Remote-Ordner; nur mit Pin (Commit des Checkouts). Face ID. |
| `live` | **aus** | `deploy <projekt> <sha>`, `rollback <projekt> <id>` |
| `shell` | **aus** | `shell.run <Befehl>`: ein beliebiger Befehl, als du, im Home-Ordner, höchstens 60 Sekunden, ohne Eingabe, Ausgabe schon beim Lesen bei 8000 Zeichen gekürzt (so füllt `yes` nichts) und maskiert; beim Zeitlimit endet die ganze Prozessgruppe, Kindprozesse eingeschlossen; jeder Befehl steht mit Text im Journal. Nur bewusst am Mac einzuschalten (`deploys remote classes set shell on --yes`, Warnung in der App). Das iPhone verlangt für jeden Face ID. Ein Befehl, der autoship oder `speed set deploy` nennt, wird abgelehnt, nachdem die Zeile so aufgelöst ist, wie die Shell sie liest (`auto''ship`, `"auto"ship`, `auto\ship` und `AUTOSHIP` sind alle autoship). Ebenso eine Zeile, die Wörter erst beim Laufen baut (`eval`, `source`, `xargs`, ein Decoder wie `base64 -d`, eine Shell, die aus einer Pipe oder mit `-c` liest, Escapes wie `$'\x61'`, Klammerlisten, `${…}`-Operationen, eine an Buchstaben geklebte Ersetzung), und ein `deploys`-Befehl mit `$`, Backtick oder Platzhalter. Weiter eine Best-Effort-Regel, keine Mauer: ein freier Befehl hat deine Rechte, und zwei Befehle nacheinander (erst ein Skript schreiben, dann ausführen) kommen an jeder Prüfung einer einzelnen Zeile vorbei. |

Ein `live`-Befehl trägt `pin: {project, sha}` (beim Rollback ist die sha die Deploy-ID), das seinen Argumenten entsprechen muss.
Der Mac fragt noch einmal selbst, ohne dem iPhone zu trauen: ist das Deploy-Fenster offen (`deploys freeze status`), und sehen die
wartenden Zeilen nach einem Geheimnis aus (`deploys secrets`). Eine Abweichung lehnt den Befehl ab.

Nie über den Kanal, was auch gesendet wird: `speed set deploy on`, `autoship on`, `readonly off`, ein freier `deploys`-Befehl.
Es sind keine Verben. `deploys remote verbs` listet jedes Verb mit Klasse und Argumenten.

## Was läuft

Ein fester argv für `deploys`, keine Shell (`status` ist `deploys status --json --no-github`). Der Text einer Nachricht geht über
stdin. Jeder Befehl hinterlässt eine Zeile in `<config>/remote/journal.jsonl` (Zeit, ID, Gerät, Verb, Stand, Grund; kein Text).
Der Beobachtermodus (`deploys readonly on`) gilt weiter: der Kindbefehl lehnt ab.

`deploys remote exec --json` antwortet `{id, state, reason, exit, argv, output}`, `state` ist `done`, `failed`, `rejected` oder
`dry-run` (`--dry-run` prüft und führt nichts aus und verbraucht kein `seq`). Die Ausgabe ist maskiert und bei 4000 Zeichen gekürzt.

Das iPhone zeigt jeden Befehl als gesendet, angenommen, erledigt oder abgelehnt (mit Grund) und wann der Mac zuletzt gesehen wurde.

## Was hier nicht getestet ist

Die Übergabe über iCloud zwischen echtem Mac und echtem iPhone lässt sich ohne beide nicht testen. Die Tests decken die Mac-Seite
mit Fake-Schlüsseln und einem Ersatz für `deploys` ab.

## Stand und Übergabe (für die nächste Session)

Fertig: Pakete 1 bis 6 und 8 (CLI, Swift-Format mit Testvektoren, Mac-App-Postfach mit Kopplung und Schaltern, iPhone-Schlüssel, Kopplung,
Ausgang, Fehlersuche, `ops`, `live` mit Pin, Befehlsliste, Klasse `shell` mit Terminal) und Paket 7 (Mac-Bildschirm am iPhone).

Paket 7: Die Klassen `screen` und `control` sind am Mac aus. `screen.open` (signiert, Face ID) schreibt nur eine Anfrage, die 60 Sekunden gilt;
die Mac-App öffnet dann einen TLS-1.3-Listener mit einem Zertifikat nur für diese Sitzung und schreibt Adresse, Port, Fingerabdruck und ein
Einmal-Token in den Kanal. Das iPhone vertraut genau diesem Fingerabdruck und signiert Token, Challenge und Fingerabdruck mit seinem Schlüssel.
Nur Adressen des eigenen Netzes oder von Tailscale (100.64.0.0/10) werden angeboten und angenommen. Vor der Anmeldung belegt eine Verbindung
keinen Platz: jede bekommt eine eigene Challenge und 15 Sekunden, darf nur die Anmeldung senden, und alles andere schließt nur diese Verbindung,
nie die Sitzung. Meldet sich in 75 Sekunden kein iPhone an, endet die Sitzung. Danach JPEG-Bilder (5 pro Sekunde, höchstens
1280 breit). Maus und Tasten nur mit `control` und Bedienungshilfen. Menüleiste „iPhone sieht zu“ mit Trennen, höchstens 30 Minuten, Journalzeile
je Start und Ende. Nie echt ausprobiert: braucht Bildschirmaufnahme für Deploy Center, ein echtes iPhone im gleichen Netz oder Tailscale und die
installierte Mac-App. Offen außerdem: iPhone-Oberfläche nie im Simulator gesehen, echte iCloud-Übergabe nie getestet. Bleibt: kein Verb für
`speed set deploy on` oder `autoship on`; `live`, `shell`, `screen` und `control` standardmäßig aus; der öffentliche Schlüssel verlässt den Mac nie;
kein Geheimnis in Befehl oder Antwort. Details stehen auf der englischen Seite.
