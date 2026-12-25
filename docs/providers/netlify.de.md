# Netlify

Netlify ist standardmäßig aus. So schaltest du es ein:

```bash
deploys providers enable netlify
```

## Warum es sich lohnt

Seit September 2025 rechnet Netlify in Credits ab, und jedes Produktions-Deploy kostet 15 davon.
Baut jeder Push auf den Produktions-Branch, kann ein voller Tag mehr kosten als ein ganzer Monat
mit einem Deploy pro Tag von Hand.

## So funktioniert es

Netlify hat keinen API-Schalter für "bei Push nicht bauen", mit dem man trotzdem deployen kann.
`build_settings.stop_builds` ("Stop builds" in der Oberfläche) sperrt auch Builds über die API und
über Build-Hooks, deshalb nutzt Deploy Center ihn nicht.

Stattdessen:

1. **Ein Build-Hook.** `autodeploy-off` legt auf der Site einen Build-Hook namens `deploy-center` an
   oder nimmt einen vorhandenen. Seine URL liegt in `~/.config/deploys/netlify-hooks.json`
   (Modus 0600). Wer die URL hat, kann einen Build starten, deshalb wird sie nie ausgegeben. Ist die
   Datei einmal nicht lesbar, wird sie als `netlify-hooks.json.bak` aufgehoben und neu angefangen.
   Ändert sich der Produktions-Branch der Site, legt das nächste `autodeploy-off` den Hook auf ihn um
   (dieselbe URL); bis dahin ist die Site nicht deploybar.
2. **Eine Ignore-Regel in deinem Repo.** Vor jedem Build führt Netlify den `ignore`-Befehl aus und
   überspringt den Build, wenn er mit 0 endet. `INCOMING_HOOK_TITLE` setzt Netlify nur bei Builds,
   die ein Build-Hook gestartet hat
   ([Doku](https://docs.netlify.com/configure-builds/environment-variables/#build-hook-metadata)),
   also überspringt diese Regel alles andere:

   ```toml
   [build]
     ignore = "[ -z \"$INCOMING_HOOK_TITLE\" ]"
   ```

3. **Deployen** schickt eine Anfrage an den Hook. Danach liest Deploy Center die Deploy-Liste der
   Site, bis ein Deploy erscheint, das vor dem Aufruf nicht da war. Diesem Deploy folgt es.

## Einrichten

1. Lege unter app.netlify.com > User settings > Applications > Personal access tokens ein
   persönliches Zugriffstoken an und speichere es. Es wird bei Netlify geprüft, bevor es gespeichert
   wird:

   ```bash
   pbpaste | deploys netlify set-key
   ```

   Für CI oder einen Server kannst du stattdessen `NETLIFY_AUTH_TOKEN` in der Umgebung setzen. Die
   Umgebung gewinnt vor dem Schlüsselbund (Dienst `deploy-center-netlify`).

2. Schalte Auto-Deploy für eine Site aus. Das legt den Hook an und zeigt den Schritt für netlify.toml:

   ```bash
   deploys netlify autodeploy-off <site>
   ```

3. Trag die `ignore`-Zeile in `netlify.toml` ein und merge sie in den Produktions-Branch. Hat die
   Site ein Basisverzeichnis, gehört die Datei dorthin. Hat die Datei schon einen Abschnitt `[build]`,
   füge dort nur die `ignore`-Zeile hinzu. Deploy Center sucht nach einer der Regeln, die es kennt
   (siehe unten), im Abschnitt `[build]` der `netlify.toml` auf dem Produktions-Branch (im bekannten
   Basisverzeichnis, dann im Wurzelverzeichnis). Nicht geprüft wird, ob ein Abschnitt
   `[context.production]` mit eigenem `ignore` gewinnt oder ob das Basisverzeichnis in der
   Netlify-Oberfläche geändert wurde: Prüf nach so einer Änderung von Hand, dass ein Push nichts baut.

4. Führ `autodeploy-off` noch einmal aus. Es liest die Datei über `gh` und markiert die Site als
   deploybar, sobald es die Regel findet. Bis dahin lehnt `deploys netlify deploy <site>` ab: Ohne die
   Regel würde jeder Push weiter bauen.

   GitLab-Repos werden über `glab` oder `GITLAB_TOKEN` gelesen. Liegt dein Repo woanders oder lässt
   es sich nicht lesen, prüf die Datei selbst und trag es von Hand ein:

   ```bash
   deploys netlify autodeploy-off <site> --rule-added
   ```

Deploy Center schaut auch von selbst wieder nach: `deploys netlify list` prüft jede Site erneut, die
einen Hook, aber noch keine bestätigte Regel hat, außer `DEPLOYS_NO_GITHUB` ist gesetzt.

## Was geht und was nicht

| | |
|---|---|
| Deployen | ja, immer der neueste Commit des Produktions-Branches |
| Einen bestimmten Commit deployen (`--sha`) | nein: Ein Build-Hook kann keinen Commit wählen |
| Vorschau-Deploys von hier | nein |
| Ein Deploy abbrechen | ja |
| Zurückrollen | ja: stellt das fertige Produktions-Deploy vor dem aktuellen wieder her. Das baut nicht und kostet deshalb keine Build-Credits. `deploys rollback <site> --dry-run` nennt dieses Deploy vorher und ändert nichts. |
| Build-Log | nein: Die REST-API von Netlify liefert es nicht. `deploys logs` zeigt den Zustand, die Fehlermeldung und einen Link zum Log im Dashboard. |

Builds, die die Regel übersprungen hat, erscheinen bei Netlify als abgebrochen ("no content
change"). Deploy Center lässt sie weg, wenn es das letzte Deploy zeigt.

## Was du dafür in Kauf nimmst

- **Deploy-Vorschauen und Branch-Deploys hören auch auf.** Ein Pull-Request-Build hat ebenfalls kein
  `INCOMING_HOOK_TITLE`. In Netlifys **Credit-Tarifen** spart das beim Bauen keine Credits: Deploy-Vorschauen
  und Branch-Deploys kosten 0, nur ein Produktions-Deploy kostet 15 (Aufrufe einer Vorschau zählen als
  Web-Requests). Nimm dort stattdessen diese Regel: Sie überspringt Produktions-Builds durch Pushes und behält
  deine Vorschauen. In **älteren Tarifen nach Build-Minuten** kostet jeder Vorschau-Build Minuten, und die
  Regel oben spart sie.

  ```toml
  [build]
    ignore = "[ \"$CONTEXT\" = production ] && [ -z \"$INCOMING_HOOK_TITLE\" ]"
  ```

  Deploy Center akzeptiert in `[build]` diese zwei Regeln, die erste auch mit `test -z` geschrieben, jeweils
  in doppelten oder einfachen TOML-Anführungszeichen. Andere `ignore`-Zeilen akzeptiert es nicht.
- **Die Regel ersetzt Netlifys Standard-Ignore.** Normalerweise überspringt Netlify einen Build, wenn
  sich im Basisverzeichnis nichts geändert hat. Ein Deploy von hier baut immer.
- **Andere Build-Hooks bauen weiter.** Ein CMS oder ein geplanter Hook setzt `INCOMING_HOOK_TITLE`
  auch. Das ist Absicht: Diese Builds wurden bewusst gestartet.
- **Jeder übersprungene Build startet trotzdem:** Netlify klont das Repo und führt den Ignore-Befehl
  aus. Er endet vor dem Build und veröffentlicht nichts, ist also kein Produktions-Deploy. Schau
  einmal auf deiner Nutzungsseite nach, wie dein Tarif ihn zählt.

## Rückgängig machen

1. Entferne die `ignore`-Zeile aus `netlify.toml` oder setz sie auf deine frühere zurück und merge.
   Ab dann baut jeder Push wieder.
2. Wenn du willst, lösch den Build-Hook `deploy-center` unter Project configuration > Developer settings >
   Continuous deployment > Build hooks und entferne die Site aus `~/.config/deploys/netlify-hooks.json`.
3. Das Token entfernen: `security delete-generic-password -s deploy-center-netlify`.
4. `deploys providers disable netlify` blendet Netlify wieder aus.
