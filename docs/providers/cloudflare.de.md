# Cloudflare Pages

Optionaler Anbieter. `deploys` listet Cloudflare-Pages-Projekte, sobald es ein Token hat; bis dahin
lässt es Cloudflare in Ruhe.

## Was es dir spart: Kontingent, nicht Geld

Cloudflare berechnet keine Builds einzeln. Pages-Tarife haben eine **Obergrenze für Builds**: 500 im
Monat auf Free, mehr auf bezahlten Tarifen, und nur ein Build (Free) oder wenige gleichzeitig. Jeder
Git-Push in ein verbundenes Repository verbraucht einen Build, ebenso jeder Push auf einen
Vorschau-Branch. Mit abgeschalteten Push-Deploys und einem Deploy von Hand pro Tag brauchst du etwa
30 Builds im Monat statt einem pro Push, und Builds stauen sich nicht mehr hintereinander. Öfter zu
pushen kostet kein Geld, verbraucht aber das Kontingent.

## Einrichten

1. Leg unter **dash.cloudflare.com > My Profile > API Tokens > Create Token** ein API-Token an. Nimm
   die Vorlage "Edit Cloudflare Pages" oder ein eigenes Token mit **Account > Cloudflare Pages > Edit**
   für das Konto, das deine Projekte enthält.
2. Speichere es im Schlüsselbund (es wird vorher geprüft und nur gespeichert, wenn Cloudflare es als
   aktiv meldet):

   ```bash
   pbpaste | deploys cloudflare set-key
   ```

   Auf einem Server oder in CI setzt du stattdessen `CLOUDFLARE_API_TOKEN` in der Umgebung.
3. Das Konto wird von selbst gefunden, wenn das Token genau eins sieht. Bei mehreren wählst du eins:

   ```bash
   deploys cloudflare account <account-id>
   ```

   `CLOUDFLARE_ACCOUNT_ID` in der Umgebung gewinnt vor dem gemerkten
   (`~/.config/deploys/cloudflare.json`).
4. Prüfen:

   ```bash
   deploys cloudflare doctor
   ```

## Push-Deploys abschalten

```bash
deploys cloudflare off <project>
```

Das schaltet beide Git-Schalter des Projekts aus: **Produktions-Deployments** und
**Vorschau-Deployments** (auf "none"). Es liest zuerst die ganze `source.config` und schickt sie mit
nur diesen beiden geänderten Werten zurück, weil Cloudflare nicht dokumentiert, ob eine teilweise
Änderung die übrigen Einstellungen behält. Wie die beiden Schalter vorher standen, steht danach in
`~/.config/deploys/cloudflare.json`, nur beim ersten Mal.

Projekte, die per Direkt-Upload (wrangler) entstanden sind, haben keine Git-Verbindung; Pushes bauen
sie nie, und `deploys` sagt das, statt etwas zu ändern.

## Der Selbsttest (einmal pro Projekt)

Cloudflare dokumentiert nicht, ob "create deployment" baut, während Produktions-Deployments aus sind.
Es kann bauen, oder es legt ein Deployment an, das **übersprungen** wird
(`skip_reason: production_deployments_disabled`). Solange das für dein Konto nicht feststeht, gelten
Produktions-Projekte mit abgeschalteten Push-Deploys als nicht deploybar, `doctor` meldet
`"deployWhileOff": "unverified"`, und `deploy` lehnt ab.

Ein echter Build klärt es:

```bash
deploys cloudflare off <project>
deploys cloudflare selftest <project> --yes
```

Ohne `--yes` erklärt es nur, was es tun würde. Mit `--yes` startet es ein Produktions-Deployment des
Produktions-Branches und beobachtet es bis zu drei Minuten.

- **Bestanden:** Das Deployment hat die Stufe `build` mit einem Commit-Hash erreicht. Das wird für
  dieses Projekt 30 Tage lang gemerkt (`DEPLOYS_CLOUDFLARE_SELFTEST_TTL`, in Sekunden), und seine
  Deploys funktionieren so lange. Der Test eines Projekts gilt nicht für ein anderes: Jedes hat seinen
  eigenen Git-Anbieter, Tarif oder sein eigenes Konto. `doctor` sagt `verified` und listet das
  Ergebnis jedes Projekts unter `selftests`.
- **Übersprungen:** Cloudflare hat das Bauen verweigert, solange Push-Deploys aus sind. `doctor` sagt
  `failed`, und ein Deploy braucht den Umschalt-Ausweg unten.
- **Ohne Ergebnis:** Der Build ist fehlgeschlagen oder vor der Build-Stufe stehen geblieben (ein
  kaputtes Projekt, eine langsame Warteschlange). Nichts wird gemerkt; repariere das Projekt und
  starte den Test noch einmal.

Der Test verbraucht einen Build deines Kontingents.

## Deployen

```bash
deploys cloudflare deploy <project>                         # neuester Commit des Produktions-Branches
deploys cloudflare deploy <project> --preview --branch dev  # eine Vorschau eines anderen Branches
```

Cloudflare baut den neuesten Commit eines Branches; einen bestimmten Commit kann es nicht bauen,
deshalb gibt es `--sha` hier nicht.

### Der Umschalt-Ausweg (optional)

Überspringt Cloudflare den Build, wird nichts gebaut, und `deploys` sagt das. Um trotzdem zu bauen:

```bash
deploys cloudflare deploy <project> --toggle
```

oder setz `DEPLOYS_CLOUDFLARE_TOGGLE=1`, um es für jedes Deploy zu erlauben. Dann:

1. schaltet `deploys` den einen Schalter ein, der den Build blockiert hat (Produktions-Deployments,
   oder Vorschauen bei einer Vorschau),
2. startet das Deployment,
3. stellt den Schalter genau auf den vorherigen Wert zurück, auch wenn Schritt 2 fehlgeschlagen ist.

**Das Zeitfenster:** Zwischen Schritt 1 und 3, meist zwei oder drei Sekunden, deployt das Projekt
wieder bei Push. Ein Push auf diesen Branch in genau diesen Sekunden startet auch einen eigenen Build
und verbraucht einen weiteren Build deines Kontingents. Sonst ändert sich nichts. Schlägt Schritt 3
fehl (das Netz bricht ab), sagt `deploys` das; `deploys cloudflare off <project>` schließt es wieder.

## Weitere Befehle

| Befehl | Was er tut |
| --- | --- |
| `deploys cloudflare list` | Projekte, ob ein Push sie noch baut, und das neueste Deployment |
| `deploys cloudflare status <project> [<id>]` | ein Deployment (ohne id das neueste) |
| `deploys cloudflare logs <project> [lines] [<id>]` | das Ende des Build-Logs |
| `deploys cloudflare rollback <project> [<id>]` | Produktion zurück auf das neueste gute Deployment vor dem aktuellen, oder auf `<id>`; `deploys rollback <project> --dry-run` nennt es vorher und ändert nichts |
| `deploys cloudflare url <project> [--dashboard]` | die Site (eine eigene Domain vor `*.pages.dev`) oder ihre Seite im Dashboard |

Phasen: `queued` (die Warteschlangen-Stufe), `building` (initialize, clone, build oder deploy laufen
noch), `ready` (Deploy-Stufe erfolgreich), `failed`, `canceled` (auch ein übersprungenes Deployment).
Cloudflare hat keinen dokumentierten Weg, ein Deployment abzubrechen, deshalb gibt es hier kein
Abbrechen; stopp es im Dashboard.

## Rückgängig machen

Push-Deploys wieder einschalten, mit den Werten von vor `off`:

```bash
deploys cloudflare on <project>
```

(Beide an, Vorschauen "all", wenn nichts gemerkt war.) Dasselbe geht im Dashboard:
**Workers & Pages > Projekt > Settings > Builds & deployments > Configure Production deployments /
Preview deployments**.

Token und Gemerktes entfernen:

```bash
security delete-generic-password -s deploy-center-cloudflare
```

```bash
rm ~/.config/deploys/cloudflare.json
```

Das API-Token selbst löschst du unter **My Profile > API Tokens**.
