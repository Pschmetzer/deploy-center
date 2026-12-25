# Suche und gespeicherte Suchen

Die deutsche Fassung von [SEARCH.md](SEARCH.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Kürzer und mit Beispielen: [Viele Projekte auf einmal durchsuchen: is:failed, is:migration, pr:42 und mehr](https://deploycenter.app/de/anleitungen/viele-projekte-mit-operatoren-durchsuchen/).

Das Suchfeld über der Liste filtert beim Tippen: Namen, Repos, Notizen, Branch und Commit-Text. Während der Suche zeigt das Feld, wie viele Zeilen passen („3/41“).

## Operatoren

Operatoren stehen neben gewöhnlichen Wörtern. Alles, was kein Operator ist, wird als Text gesucht.

| Operator | Zeigt |
| --- | --- |
| `is:failed` | Projekte, deren letzter Build fehlschlug |
| `is:waiting` | Projekte mit wartenden Commits |
| `is:running` | Projekte, die gerade bauen oder deployen |
| `is:stale` | Projekte, deren ältester wartender Commit älter ist als die Tage der Erinnerung in den Einstellungen (ohne Erinnerung 7) |
| `age:>3d` | dasselbe mit eigener Anzahl Tage |
| `is:migration` | wartende Projekte, deren Änderungen Datenbank-Migrationen berühren |
| `is:pinned` | angeheftete Projekte |
| `is:auto` | Projekte, die der Anbieter bei jedem Push deployt (Auto-Deploy an) |
| `has:note` | Projekte mit einer Notiz von dir |
| `color:red` | Projekte, die du mit dieser Farbe markiert hast |
| `branch:dev` | Projekte, deren Produktions-Branch den Text enthält |
| `pr:42` (oder `pr:#42`) | Projekte, in denen Pull Request 42 wartet oder die einer ihrer Deploys live gebracht hat |
| `host:render` (oder `platform:render`) | nur ein Anbieter; der Name ist der CLI-Name der Plattform, etwa `vercel` oder `render` |
| `repo:my-repo` | Projekte eines Repos |

Beispiele (ausgedachte Namen):

```text
is:failed host:render        fehlgeschlagene Render-Dienste
is:waiting repo:my-shop      was in einem Repo wartet
is:failed checkout           fehlgeschlagene Projekte, die „checkout“ erwähnen
```

Ein Operator mit unbekanntem Anbieternamen wird als normaler Text gesucht. Ein Wort in doppelten Anführungszeichen ist nie ein Operator: `"is:failed"` sucht genau diesen Text, und `"my app"` ist eine Wortgruppe. Ein Wort, das wie ein vertippter Operator aussieht (`is:faild`), bekommt unter dem Feld die Taste „Meintest du is:failed?“. Im Demo-Modus lassen sich Repo- und Branch-Namen nicht suchen.

## Gespeicherte Suchen

Der Lesezeichen-Knopf neben dem Feld merkt sich die aktuelle Suche, etwa `is:failed host:render`. Ein Klick auf eine gespeicherte Suche führt sie erneut aus; du kannst sie auch entfernen. Eine gespeicherte Suche ist nur Text auf diesem Mac; sie zu starten deployt nie etwas.

## Repo-Gruppen

Projekte desselben Repos stehen unter einem Repo-Kopf. Ein Klick auf den Kopf klappt ihn zu (der Zustand wird gemerkt). Ein Kopf zählt seine fehlgeschlagenen Projekte und bietet **N fehlgeschlagene anhaken** neben **N wartende anhaken**, wenn nur einige fehlschlugen. **Mehr → Alle Repo-Gruppen zuklappen** und **aufklappen** wirken auf alle Köpfe.

## In der Befehlspalette

Die Befehlspalette hat **Nur Fehlgeschlagene (an/aus)** und eine Zeile je gespeicherte Suche. Eine Zeile füllt das Suchfeld; es läuft nichts. Wahl-Befehl-F tut dasselbe wie **Nur fehlgeschlagene**. Rechtsklick auf einen Repo-Kopf bietet **Nur dieses Repo zeigen**, das die Suche mit `repo:name` füllt.

## Logs durchsuchen

Die Befehlspalette hat **In den Logs fehlgeschlagener Projekte suchen**: eine Suche über die Logs jedes fehlgeschlagenen Projekts. Ohne Suchtext gruppiert sie die Fehler nach derselben Fehlerzeile, zehn Projekte mit demselben Fehler erscheinen also als eine Gruppe. Es liest nur.

## Gemergte Fixes

Wird ein [Autofix](AUTOFIX.de.md)-Pull-Request gemergt, fällt seine Zeile auf, bis der Fix live ist. **Mehr → Die N gemergten Fixes anhaken** hakt alle an. Es hakt nur an; zum Deployen braucht es weiter deinen Klick.

## Liste kopieren

**Mehr → Liste der wartenden Projekte kopieren** legt eine Markdown-Liste dessen, was auf den Live-Gang wartet, in die Zwischenablage. Im Demo-Modus sind die Namen maskiert.
