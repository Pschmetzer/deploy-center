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
| `ops` | an | `prs.run`, `speed.on`, `speed.off`, `sim.test`, `feed.refresh` (Phone-Feed jetzt schreiben), `control.abort` (hängenden Test einer Session beenden), `autofix.dismiss`, `jobs.set` (nur prs, prs-cloud, autofix, autofix-persist, guard, loadguard, tasks, nightly, morning, evening) |
| `live` | **aus** | `deploy <projekt> <sha>`, `rollback <projekt> <id>` |
| `shell` | **aus** | `shell.run <Befehl>`: ein beliebiger Befehl, als du, im Home-Ordner, höchstens 60 Sekunden, ohne Eingabe, Ausgabe maskiert und bei 8000 Zeichen gekürzt; jeder Befehl steht mit Text im Journal. Nur bewusst am Mac einzuschalten (`deploys remote classes set shell on --yes`, Warnung in der App). Das iPhone verlangt für jeden Face ID. Ein Befehl, der autoship oder `speed set deploy` nennt, wird abgelehnt: eine Best-Effort-Regel, keine Mauer, weil ein freier Befehl deine Rechte hat. |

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

Fertig: Paket 1 (`lib/x-remote.sh`, `tests/x/remote.sh`, diese Seite) und Paket 2 (`shared/RemoteCommand.swift`, Fixtures
`ios/Tests/fixtures/remote-v1.json` und `remote-verbs-v1.json`, Prüfungen in `ios/Tests/main.swift`).

Offen, in dieser Reihenfolge, je ein Pull Request: 3. Mac-App (Postfach alle 5 s, `deploys remote exec --json`, `ack.<uuid>`,
Kopplungsdialog mit Fingerabdruck, Schalter je Klasse, Geräteliste mit Entfernen, danach `./build.sh --install`), 4. iPhone
(Secure-Enclave-Schlüssel, Kopplung, Ausgang, Status; zuerst `read` und `session`), 5. `ops`, dann `live` mit Pin und Face ID,
6. Steuer-Oberfläche. Details stehen auf der englischen Seite. Bleibt: kein Verb für `speed set deploy on`, `autoship on` oder
freie Befehle; `live` standardmäßig aus; der öffentliche Schlüssel verlässt den Mac nie; kein Geheimnis in Befehl oder Antwort.
