# Video-Editor

Deploy Center hat einen kleinen Editor für Videoschnitte, die mit OpenMontage entstanden sind. Er liest eine
`edit_decisions.json` (die Clips mit Quelle, Ein, Aus und Tempo; Sprecher; Musik; Untertitel), spielt den Schnitt ab
und schreibt deine Änderungen in dieselbe Datei zurück.

![Der Video-Editor: Vorschau, Knöpfe, die Timeline mit Clips, Untertiteln, Sprecher und Musik, und die Liste der Clips (englische Oberfläche)](images/video-editor-dark.webp)

## Öffnen

- **Video-Editor …** im Menü der Menüleiste oder in den Menüs der App (⌃⌘V), oder **Fenster → Video-Editor** im Hauptfenster.
- Die Startseite: **Neuer Schnitt aus Videos …**, **Aus Vorlage** (Reel 9:16, Produktvideo 16:9,
  Erklärvideo 16:9), **Öffnen …**, die letzten Schnitte und Ordner, in denen nach Schnitten gesucht wird.
- Ein Link: `deploycenter://video?path=/Users/me/film/edit_decisions.json` (Pfad URL-kodiert).
- Das Terminal: `deploys video open film/edit_decisions.json`. `deploys video list --dir <folder>`,
  `show <file>` und `check <file>` lesen Schnitte, ohne die App zu öffnen ([CLI](CLI.md)).

Das Öffnen ändert nichts. Geschrieben wird die Datei erst beim Sichern.

Die Quelle eines Clips ist ein Pfad (absolut, neben dem Schnitt oder bis zu zwei Ordner darüber) oder eine Asset-ID
aus `asset_manifest*.json` neben dem Schnitt oder einen Ordner darüber. Eine nicht gefundene Datei wird schwarz
gezeigt; **Dateien → Fehlende Dateien suchen …** verknüpft sie neu.

**Aus Daten → Ein gemergter Pull-Request** (Startseite) macht ein Video daraus: eine Titelkarte, die Punkte seiner
Beschreibung und je ein Bild vorher und nachher, wenn du sie wählst. Die Liste kommt von der GitHub CLI.

## Timeline

Ein Lineal mit Abspielkopf zum Ziehen, die Clips als Bildstreifen, darunter Sprecher und Musik. Einen Clip ziehen
verschiebt ihn, an den Rändern ziehen kürzt ihn, Zusammenziehen oder der Zoom-Regler vergrößert. Ein Rechtsklick auf
einen Clip bietet Duplizieren, Kopieren, Austauschen, Quelle ansehen, Ton, Bild, Beiseitelegen, Über das Video legen
(und zurück auf die Hauptspur) und Löschen. Marker und beiseitegelegte Clips haben eigene Menüs. Ein neuer Videoclip
ist so lang wie seine Datei, ein Bild 3 Sekunden.

Werden viele Dateien hinzugefügt, zeigt ein Balken den Stand; **Abbrechen** fügt dann nichts hinzu.

## Tasten

| Taste | Was sie tut |
| --- | --- |
| Leertaste | Abspielen oder anhalten |
| ← / → | Ein Bild zurück oder vor |
| Pos1 / Ende | An den Anfang oder ans Ende |
| J / K / L | Rückwärts, Halt, vorwärts abspielen |
| I / O | Anfang und Ende des Bereichs |
| M | Marker am Abspielkopf |
| ⌘B | Am Abspielkopf teilen |
| ⌘[ / ⌘] | Den Schnitt hier beginnen oder enden lassen |
| ⌘C / ⌘X / ⌘V | Gewählten Clip kopieren, ausschneiden oder einsetzen |
| ⌘D | Gewählten Clip duplizieren |
| ⌫ | Gewählten Clip löschen |
| ⌘Z / ⇧⌘Z | Widerrufen und wiederholen |
| ⌘S | Sichern |

## Ton

- Je Clip: Lautstärke, stumm, Ein- und Ausblenden.
- Musik: wählen oder entfernen, Lautstärke, Schnitte auf den Takt legen.
- Sprecher: ab dem Abspielkopf aufnehmen oder einen Text von einer Systemstimme lesen lassen.
- Ducking: Die Musik wird leiser, solange Sprecher oder Clip-Ton zu hören sind.
- Eine Lautheit für die Sprache aller Clips.

**Hintergrundgeräusche entfernen** (in den Ton-Einstellungen eines Clips, für alle unter Sprache → Aufräumen) behält
die Stimme und nimmt weg, was dahinter liegt, auch Musik, in Vorschau und Export. Die Videodatei bleibt unverändert.

## Bild

- Format: wie der erste Clip, hochkant 9:16, quer 16:9 oder quadratisch 1:1.
- Je Clip: füllen oder einpassen, Zoom und Position (auch durch Ziehen in der Vorschau), langsamer Zoom, dem Gesicht
  folgen, Helligkeit, Kontrast, Sättigung und Wärme.
- Eine Farbe oder ein Bild hinter den Menschen in einem Clip.
- Übergänge: Überblenden, über Schwarz blenden, Schieben.
- Clips über dem Video, mit eigener Zeit und eigenem Platz.
- An Szenenwechseln teilen.
- Sichere Bereiche von Reels, TikTok und Shorts, nur in der Vorschau.
- **Vergleichen** zeigt das neueste gerenderte Video neben dem Schnitt.

**Farben wie …** in den Bildeinstellungen eines Clips gibt ihm Helligkeit, Kontrast, Wärme und Sättigung eines
anderen Clips, gemessen an ein paar Bildern von beiden; ein Rückgängig-Schritt, die Regler zeigen das Eingestellte.

## Untertitel

**Untertitel** entstehen aus dem, was im Schnitt gesprochen wird, mit Apples Spracherkennung. Kann dieser Mac die
Sprache nicht selbst erkennen, fragt der Editor, bevor er den Ton an Apple schickt. Text und Zeiten lassen sich
ändern, wählbar sind Stil (umrandet, im Kasten, Wort für Wort), Position (unten, über den App-Einblendungen,
Mitte) und Größe, sie können im Bild erscheinen oder nicht und als `.srt` gesichert werden. In einem hochkanten
9:16-Video stehen sie ohne eigene Wahl über den App-Einblendungen. **Zeile am Abspielkopf**
legt eine Zeile von zwei Sekunden an, für Worte, die die Erkennung überhört hat.

Die Untertitel haben auch eine Zeile auf der Timeline: ein Klick auf eine Zeile springt dorthin und zu ihr im Panel,
ziehen verschiebt sie, ziehen an den Enden ändert Anfang und Ende.

Mit den Wörtern als Transkript lässt sich markierter Text aus dem Video schneiden. **Aufräumen** findet Stille, mit
Untertiteln auch Füllwörter und Wiederholungen; du hakst an, was weg soll.

## Export

Der Editor exportiert selbst, ohne OpenMontage:

- MP4 in H.264 (läuft überall), HEVC (kleiner) oder 720p (zum Verschicken), mit 24, 25, 30, 50 oder 60 Bildern je
  Sekunde
- nur den Ton (M4A), ein Bild (PNG) oder ein GIF von höchstens 15 Sekunden
- mehrere Formate auf einmal, nur den Bereich (I und O) und die Untertitel als `.srt` daneben
- später: heute Abend oder morgen um 22:00 Uhr oder zu einer gewählten Zeit. Deploy Center muss dann offen und der
  Mac wach sein. Das Planen sichert den Schnitt vorher.
- vom iPhone aus, nach iCloud Drive: [Videos vom Mac](REMOTE.de.md#videos-vom-mac)

**Dateien → FCPXML exportieren …** schreibt den Schnitt für Final Cut Pro und DaVinci Resolve.

## Versionen

- Das erste Sichern behält die Datei, wie sie war, als `edit_decisions.json.bak`. Sie wird später nicht
  überschrieben.
- Jedes Sichern behält den Stand davor im versteckten Ordner `.edit_decisions.json.versions` neben dem Schnitt,
  höchstens 50. **Dateien → Frühere Stände …** zeigt einen; ⌘Z nimmt das zurück, Sichern behält ihn.
- Nicht gesicherte Änderungen werden wieder angeboten, wenn der Editor vor dem Sichern beendet wurde.
- Hat inzwischen etwas anderes die Datei geändert, fragt Sichern, bevor es sie ersetzt.

## Was gesichert wird

Sichern schreibt dieselbe Datei. Felder, die der Editor nicht kennt, bleiben.

| In der Datei | Was |
| --- | --- |
| `cuts` | Die Clips: Quelle, Ein, Aus, Tempo, Ebene, Übergänge, `transform` |
| `audio` oder `music`, `audio.narration` | Musik und Sprecher |
| `metadata.subtitles` | Die Untertitelzeilen, ihr Stil und ob sie im Bild sind |
| `metadata.resolution`, `metadata.fps` | Format und Bildrate |
| `metadata.look` | Je Clip-ID, wofür das Schema von OpenMontage kein Feld hat: Lautstärke, Blenden, Farbe, Hintergrund, Gesicht folgen, Ende eines langsamen Zooms, Geräusche entfernen |
| `metadata.voice_level_db` | Auf diesen Pegel wird der Clip-Ton gebracht |
| `metadata.markers` | Marker |
| `metadata.clips_set_aside` | Beiseitegelegte Clips; sie stehen nicht in `cuts`, also spielt sie kein Renderer |

## Was OpenMontage nicht rendert

Für einen Render deiner Änderungen durch OpenMontage sicherst du und bittest Claude, den Schnitt neu zu rendern. Der
Export des Editors spielt alles; OpenMontage weicht ab:

- Sein ffmpeg-Renderer (`render_runtime: "ffmpeg"`) lässt Sprecher und Musik weg. Der Editor weist darauf hin.
- Eine Farbe oder ein Bild hinter den Menschen zeichnet es nicht.
- Was in `metadata.look` steht, hat in seinem Schema kein Feld.
- Entfernte Hintergrundgeräusche gibt es nur in Vorschau und Export dieses Editors: OpenMontage und Final Cut bekommen den Originalton.
