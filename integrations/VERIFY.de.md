# Ein Release prüfen, bevor du es öffnest

Jedes Release auf GitHub enthält die App als ein Zip, `DeployCenter-<version>-universal.zip` (und die CLI als Tarball
mit `checksums.txt`, siehe unten). `release.sh` signiert das Zip
mit einer Developer ID, lässt es von Apple notarisieren, heftet das Ticket an und schreibt den SHA-256
des Zips in die Release-Notes. Drei Prüfungen, jede ein einziger Befehl, zeigen dir, dass das Zip genau
diese Datei ist.

`<version>` steht hier für die Version, die du heruntergeladen hast, zum Beispiel `0.9.1`.

## 1. Die Prüfsumme stimmt mit den Release-Notes überein

```bash
shasum -a 256 ~/Downloads/DeployCenter-<version>-universal.zip
```

Vergleich das mit der Zeile `SHA-256 of the zip:` in den Release-Notes. Die Zeile kannst du auch ohne
Browser ausgeben:

```bash
gh release view v<version> --repo Pschmetzer/deploy-center --json body -q .body | grep SHA-256
```

Der Homebrew-Cask trägt denselben Wert in `sha256`, und `brew` prüft ihn für dich.

## 2. Die Signatur ist intakt und gehört dem Projekt

Pack die Datei zuerst aus (Finder oder `ditto -x -k <zip> .`) und führ dann aus:

```bash
codesign --verify --deep --strict --verbose=2 "Deploy Center.app"
codesign -dv "Deploy Center.app" 2>&1 | grep -E 'Identifier|TeamIdentifier|flags'
```

Was du sehen solltest:

- `valid on disk` und `satisfies its Designated Requirement` vom ersten Befehl.
- `Identifier=app.deploycenter.mac`
- `TeamIdentifier=<TEAMID>`, eine zehnstellige Apple-Team-ID. Es muss dieselbe ID sein, die `spctl` in
  Klammern in seiner Zeile `origin=` zeigt (Schritt 3). Der Updater der App ist auf dasselbe Team
  festgelegt: Er installiert ein Update nur, wenn es von diesem Team signiert ist.
- `flags=0x10000(runtime)`, also ist die Hardened Runtime an, wie es die Notarisierung verlangt.

`TeamIdentifier=not set` oder `Signature=adhoc` heißt: ein lokaler Build, kein Release.

## 3. Gatekeeper nimmt es als notarisiert an

```bash
spctl --assess -vv "Deploy Center.app"
xcrun stapler validate "Deploy Center.app"
```

Was du sehen solltest:

- `accepted`
- `source=Notarized Developer ID`
- `origin=` gefolgt von der Developer ID mit derselben Team-ID wie oben
- `The validate action worked!`, also ist das Ticket angeheftet, und die Prüfung klappt auch offline.

`rejected` oder `source=Unnotarized Developer ID` heißt: nicht öffnen. Melde das in einem Issue,
zusammen mit der Version und dem SHA-256 des Zips.

## Die `deploys`-CLI für sich

Die CLI ist nicht signiert. Jedes Release hat sie als Tarball, `deploys-cli-<version>.tar.gz`, mit
`deploys`, `VERSION` und `providers/` darin (das Skript allein läuft ohne `providers/` nicht), und eine
`checksums.txt` mit dem SHA-256 jeder Datei des Releases:

```bash
v=<version>
base="https://github.com/Pschmetzer/deploy-center/releases/download/v$v"
curl -fsSLO "$base/deploys-cli-$v.tar.gz"
curl -fsSLO "$base/checksums.txt"
shasum -a 256 -c checksums.txt --ignore-missing
```

`deploys-cli-<version>.tar.gz: OK` heißt, es ist die Datei des Releases. Das Installationsskript
(`curl -fsSL https://deploycenter.app/install.sh | sh`) macht dieselbe Prüfung, bevor es irgendetwas
schreibt. Die Dateien sind reiner Text, lies sie also, bevor du sie ausführst; um sie mit dem Quelltext
zu vergleichen: `git diff --no-index <entpackter Ordner>/deploys <Checkout beim Tag v<version>>/deploys`.

## Die VS-Code-Erweiterung, das Docker-Image und die GitHub-Action

- **Die `.vsix`.** Bau sie aus dem Tag und installiere diese Datei, oder vergleiche sie mit der
  heruntergeladenen: Eine `.vsix` ist ein Zip, `unzip -l deploy-center-<version>.vsix` listet den
  Inhalt, `unzip -p deploy-center-<version>.vsix extension/package.json | jq -r .version` nennt die Version.
  Bauen: `git checkout v<version> && cd integrations/vscode && npm ci && npx vsce package --no-dependencies`.
  Es gibt keine Laufzeit-Abhängigkeiten: Alles läuft aus `extension/dist/extension.js`.
- **Das Docker-Image.** Es gibt kein veröffentlichtes Image: Bau es aus einem Checkout des Tags
  (`docker build -f integrations/docker/Dockerfile …`, oder `Dockerfile.cron` für den Scheduler), dann
  weißt du, was drin ist. `docker image inspect deploys --format '{{.Id}}'` nennt die ID zum Festhalten.
- **Die GitHub-Action.** Pinne sie auf den vollen Commit-SHA eines Release-Tags, nicht auf den Tag:
  `uses: Pschmetzer/deploy-center/integrations/action@<SHA mit 40 Zeichen>`. Prüfe, dass der SHA der
  des Tags ist: `git ls-remote https://github.com/Pschmetzer/deploy-center refs/tags/v<version>` (bei
  einem annotierten Tag ist die Zeile mit `^{}` der Commit). Dependabot (`github-actions`) schlägt
  dann neue SHAs vor, mit dem Tag als Kommentar.
