# iPhone-App

English: [README.md](README.md)

Die App für iPhone und iPad mit ihren Widgets. Für Nutzer: [docs/IPHONE.de.md](../docs/IPHONE.de.md). Woher die
Widgets ihre Daten haben: [docs/WIDGETS-IOS.de.md](../docs/WIDGETS-IOS.de.md). Veröffentlichen:
[docs/APP-STORE.md](../docs/APP-STORE.md) (englisch).

## Ordner

| Ordner | Was darin liegt |
|---|---|
| `App/` | Die App: SwiftUI-Ansichten, die Vercel- und Render-Clients (`Clients.swift`), der Store, die Verbindung zum Mac |
| `Common/` | Code, den App und Widget-Erweiterung beide bauen: die Live-Aktivität und der Intent zum Abbrechen eines Builds |
| `../widgets/` | Die Widgets, gemeinsam mit den Widgets der Mac-App |
| `../shared/` | Code, den auch die Mac-App nutzt: die Deploy-Regel, der Snapshot, die Telefon-Verbindung, die Wörter der Widgets |
| `Config/` | Info.plist und Entitlements der App und der Widget-Erweiterung |
| `Tests/` | Die Prüfungen ohne Simulator, mit erfundenem JSON in `Tests/fixtures` |
| `AppStore/` | Die Store-Texte auf Englisch und Deutsch und die Screenshots |

## Bauen und testen

```bash
bash ios/test.sh            # der Code ohne UIKit (Regel, Clients, Snapshot, Log-Maskierung), für macOS gebaut; braucht swiftc
bash ios/Tests/run.sh       # die Log-Maskierung gegen die der CLI, ohne Simulator
ios/build.sh                # für den Simulator bauen; braucht Xcode
ios/build.sh --run          # bauen, dann im Simulator im Demo-Modus starten
ios/smoke.sh <Pfad zur .app> # kleines und übliches iPhone, iPad und großes iPad: Textgrößen, Dunkelmodus, die Links der App, Screenshots
SMOKE_RECORD=1 ios/smoke.sh <app>   # die Screenshots als lokale Referenzen behalten (build/ios-smoke-ref)
SMOKE_COMPARE=1 ios/smoke.sh <app>  # damit vergleichen; Unterschiede liegen in build/ios-smoke/*.diff.png
python3 -I scripts/check-appstore.py # Store-Texte in Apples Grenzen, „Was ist neu“ für diese Version
python3 -I ios/Tests/check-security.py # Sicherheits- und Datenschutzregeln (unten), ohne Mac
python3 -I ios/Tests/check-security-mutants.py # zeigt, dass jede dieser Regeln an einer kaputten Kopie anschlägt
```

Nichts hier braucht ein Konto: Die Tests nutzen Fixtures, und im Simulator läuft die App im Demo-Modus mit erfundenen
Projekten. `ios/build.sh --archive` und `--upload` sind nur für Releases (siehe docs/APP-STORE.md); die Team-ID kommt
aus deiner Signatur-Identität, nie aus dem Repository.

## Regeln

- Jeder Text, den jemand sieht, ist Englisch und Deutsch: `L("English", "Deutsch")`. `scripts/check-strings.py`
  prüft die Paare.
- Ein Deploy, ein Rollback oder ein abgebrochener Build braucht einen bewussten Tipp und Face ID (oder Touch ID oder den Code); nichts startet von
  selbst.
- Schlüssel bleiben im Schlüsselbund (`Keychain.swift`); Logs laufen durch `LogMask.swift`, bevor sie angezeigt werden.
- `ios/Tests/check-security.py` hält zehn dieser Regeln fest (auch unter Linux): ändernde Anfragen nur in den Clients,
  Face ID vor jeder davon, Deep Links, die nur eine Frage öffnen, Intents für Deploy oder Abbrechen, die die App öffnen,
  Schlüssel `…ThisDeviceOnly`, keine Projektnamen auf dem Sperrbildschirm, `.privacySensitive()` in Widgets, kein
  `print`, maskiertes Teilen, keine Ausnahmen von App Transport Security. Eine neue Regel bekommt einen Mutanten in `check-security-mutants.py`.
- Die Fehlerthemen sind die der Mac-App (`app/ErrorHelp.swift`): dieselben Formulierungen, dieselben Anker in
  docs/TROUBLESHOOTING.md. `ios/test.sh` prüft das.
