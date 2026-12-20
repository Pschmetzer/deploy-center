# Backstage-Karte

Die deutsche Fassung von [README.md](README.md).

Eine Karte für den Backstage-Katalog: was wartet, wann das Projekt zuletzt live war und eine Risikostufe. Sie liest die
`status.json`, die [die Statusseite](../statuspage/README.de.md) schreibt. Sie liest nur; sie deployt nie.

Eine Entität nennt ihr Projekt:

```yaml
metadata:
  name: web
  annotations:
    deploycenter.app/project: web
    deploycenter.app/status-url: https://status.example.com/status.json   # optional
```

| Datei | Was es ist |
|---|---|
| `status.mjs` | Reine Funktionen: `projectOf(entity)` und `summarize(status, name)`. Kein Backstage-Import. |
| `status.test.mjs` | Tests: `node integrations/backstage/status.test.mjs` |
| `DeployCenterCard.example.jsx` | Die Karte für deine Backstage-App. Kopieren; sie wird hier nicht gebaut oder getestet. |

## Risiko

`status.json` hat kein Risiko-Feld, die Karte rechnet es aus dem, was da ist:

- **high**: der Live-Deploy ist fehlgeschlagen, oder die Prüfung der Website meldet „down“.
- **medium**: letzter Deploy fehlgeschlagen, der davor ist live; ein Build läuft; die Website ist langsam; Wartung; 5 oder mehr Änderungen warten; oder es warten Änderungen, und der Live-Deploy ist älter als 30 Tage.
- **low**: nichts davon. **unknown**: nie deployt, oder der Zustand ist unbekannt.

Ein unbekanntes `schema` oder ein Projekt, das nicht in der Datei steht, steht auf der Karte, es wird nicht geraten.
