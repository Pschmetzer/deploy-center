# Architektur in zehn Minuten

[English](ARCHITECTURE.md)

Wie die Teile zusammenpassen, auf einer Seite. Für die Einzelheiten hat jeder Teil seine eigene Seite; diese hier sagt nur, wo du nachsiehst.

```text
 Mac-App (app/, SwiftUI) ──┐ rufen auf              ┌── providers/<host>.sh ── APIs der Hosts
 integrations/ (MCP, VS    ├──────►  deploys (bash) ┤
   Code, Raycast, fzf ...) ┘          + lib/        ├── GitHub (gh) ─────────── GitHub
                                          │          └── macOS-Schlüsselbund (Schlüssel)
                                          ▼
                       Konfigurationsordner: Einstellungen, Journal, Caches

 Mac-Widgets (widgets/): zeigen den zuletzt gespeicherten Stand der App

 iPhone-App (ios/) ── eigene Schlüssel, spricht direkt mit Vercel, Render und GitHub; kein `deploys`, kein Server von uns
```

## Die CLI ist der Kern

Die App ist ein Fenster über ein Bash-Skript, `deploys` (mit Hilfsdateien in `lib/`). App und Integrationen rufen es auf und lesen sein JSON; keiner hat eine zweite Kopie der Logik. Was die App zeigt, kannst du also auch auf der Kommandozeile fragen: [CLI.de.md](CLI.de.md).

## Hosts sind Provider

Jeder Host (Vercel, Render, Netlify ...) ist eine Datei, `providers/<host>.sh`, die dieselben wenigen Fragen beantwortet: Projekte auflisten, sagen, was live ist, einen Deploy starten, zurückrollen. Der Vertrag und was die API eines Hosts kann und nicht kann: [PROVIDERS.de.md](PROVIDERS.de.md).

## Schlüssel, Einstellungen und Journal bleiben auf dem Mac

Schlüssel liegen im macOS-Schlüsselbund (Einträge `deploy-center-…`) oder kommen aus Umgebungsvariablen; sie stehen nie in einer Befehlszeile oder einem Log. Einstellungen und das Deploy-Journal sind Dateien im Konfigurationsordner. Nichts geht an einen Server von uns: [SECURITY-MODEL.de.md](SECURITY-MODEL.de.md), [JOURNAL.de.md](JOURNAL.de.md).

## Nichts startet von selbst

Ein Build, ein Deploy oder ein Rollback startet nur nach einem Klick in der App oder mit einem Befehl mit `--yes` (ein Rollback startet, wenn du ihn ohne `--dry-run` aufrufst). Hintergrundjobs schauen nur nach oder handeln dort, wo du den Job eingeschaltet hast: `deploys jobs` listet sie ([UNINSTALL.de.md](UNINSTALL.de.md) zeigt, wie du jeden stoppst).

## Die iPhone-App ist getrennt

Sie bekommt ihre Schlüssel vom Mac (iCloud-Schlüsselbund oder QR-Code) und spricht dann selbst mit den Hosts. Sie zeigt nur Vercel und Render. Widgets lesen den zuletzt gespeicherten Stand und halten keine Schlüssel: [IPHONE.de.md](IPHONE.de.md), [WIDGETS-IOS.de.md](WIDGETS-IOS.de.md).

```text
 iPhone-App                     Anbieter                       Mac-App und deploys-CLI
 ──────────                     ────────                       ───────────────────────
 Schlüssel im Schlüsselbund ─HTTPS─▶ Vercel-, Render-API ◀─HTTPS─ Schlüssel im Schlüsselbund
 Audit-Log (Hash-Kette)          GitHub-API          ◀──HTTPS── Journal (Hash-Kette)
 liest deploy-center.json ◀──────  (Teamdatei in     ──────▶ liest deploy-center.json
   selbst                           jedem Repo)
        ▲                                                       │
        │ MDM: AppConfig (Regeln, die nur verschärfen)           │ Snapshot für Widgets (App Group,
        │                                                       │ nur derselbe Mac; Teamblock < 1 h)
   Ihre Geräteverwaltung                                        ▼
                                                           Mac-Widgets
 Audit-Log-Datei ── AirDrop oder Dateien ──▶ deploys audit import (am Mac, von Hand)
```

Kein Server von Deploy Center sitzt dazwischen: Jeder Pfeil zu einem Anbieter ist eine eigene Anfrage der App mit dem
eigenen Schlüssel der Person. iPhone und Mac teilen nur Schlüssel, über den iCloud-Schlüsselbund oder einen QR-Code,
nie Teamdaten. Mehr: [ENTERPRISE.de.md](ENTERPRISE.de.md), [IPHONE-DATA.de.md](IPHONE-DATA.de.md).

## Agenten

Der [MCP-Server](../integrations/mcp/README.de.md) verpackt die CLI für Coding-Agenten. Er ist nur lesend, bis du das Deployen einschaltest, und ein Deploy braucht dein Ja: [CLAUDE-CODE.de.md](CLAUDE-CODE.de.md).
