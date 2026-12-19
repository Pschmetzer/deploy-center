# Geplante Läufe (alle AUS)

[English](README.md)

Vorlagen für einen nächtlichen Prüflauf, einen wöchentlichen Aufräum-Vorschlag und einen Tagesbericht auf deinem eigenen
Mac. **Nichts davon ist an, bis du es einschaltest**, und nichts löscht, beendet oder deployt etwas: Die Skripte schauen
nur, schreiben eine Textdatei unter `~/.config/deploys/reports/` und senden eine Mitteilung
([`deploys notify`](../../docs/CLI.de.md)).

| Was | Skript | launchd-Datei (Disabled) | Claude-Aufgabe (Prompt) |
|---|---|---|---|
| Nächtlicher Prüflauf, 03:10: `sys-watch`, `stuck-checks` (nur Liste), `notify check` | [nightly-check.sh](nightly-check.sh) | [app.deploycenter.example.nightly-check.plist](app.deploycenter.example.nightly-check.plist) | [claude-tasks/dc-nightly-check.md](claude-tasks/dc-nightly-check.md) |
| Aufräum-Vorschlag, sonntags 18:20: die Vorschläge von `sys-watch` als Datei und eine Mitteilung | [cleanup-proposal.sh](cleanup-proposal.sh) | [app.deploycenter.example.cleanup-proposal.plist](app.deploycenter.example.cleanup-proposal.plist) | [claude-tasks/dc-cleanup-proposal.md](claude-tasks/dc-cleanup-proposal.md) |
| Wartende Sitzungen, jede Minute: `approvals --notify`, ein Push, wenn eine Claude-Code-Sitzung 2 Min. oder länger auf deine Freigabe oder Antwort wartet, einmal je Warten | [approvals-watch.sh](approvals-watch.sh) | [app.deploycenter.example.approvals-watch.plist](app.deploycenter.example.approvals-watch.plist) | – |
| Tagesbericht, 18:40: `evening` und `sys-watch` in einer Datei | [daily-report.sh](daily-report.sh) | [app.deploycenter.example.daily-report.plist](app.deploycenter.example.daily-report.plist) | [claude-tasks/dc-daily-report.md](claude-tasks/dc-daily-report.md) |
| Doppelarbeit, alle 30 Min.: `overlap --notify`, jedes neue Paar aus Pull Requests, Sitzungs-Branches und lokalen Sitzungen mit denselben Dateien oder ähnlichem Titel einmal | [overlap-watch.sh](overlap-watch.sh) | [app.deploycenter.example.overlap-watch.plist](app.deploycenter.example.overlap-watch.plist) | – |

## Mit launchd einschalten

1. Kopiere `examples/scheduled/` in einen Ordner von dir (die Skripte brauchen `lib.sh` daneben) und trage dessen Pfad in `ProgramArguments` der plist ein.
2. Ändere in der plist `<key>Disabled</key><true/>` auf `<false/>`. Eine andere Zeit stellst du unter `StartCalendarInterval` ein.
3. Installieren und starten:

```bash
cp app.deploycenter.example.nightly-check.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/app.deploycenter.example.nightly-check.plist
```

Probiere das Skript einmal von Hand (`bash nightly-check.sh`) und lies die Datei, die es nennt, bevor du dich darauf verlässt.
Wieder aus: `launchctl bootout gui/$(id -u)/app.deploycenter.example.nightly-check` und die Datei aus `~/Library/LaunchAgents/` löschen.

## Oder als geplante Aufgabe in Claude

Die drei `.md`-Dateien sind Prompts für eine geplante Aufgabe der Claude-App: nur lesend, mit der Regel, nicht
auszuführen, was ein Vorschlag sagt. Lege die Aufgabe in der App an (Name, Prompt, Zeit) und füge den Prompt ein; oder, wo
deine Version geplante Aufgaben als `SKILL.md` in einem Ordner unter `~/.claude/scheduled-tasks/<name>/` ablegt, kopiere die
Datei dorthin als `SKILL.md`. Dass die Vorlagen in diesem Repo liegen, meldet sie nirgends an: Keine läuft, bevor du die
Aufgabe anlegst. Die Planung der App kann sich je nach Version unterscheiden; prüfe das, bevor du dich darauf verlässt.

## Mitteilungen aufs Handy

Die Skripte rufen `deploys notify` auf. Ohne Webhook ist es nur die Mitteilung am Mac; für Push siehe `deploys notify status`.
Die Webhook-URL kommt in `~/.config/deploys/notify-webhook` (`chmod 600`) und steht nie auf einer Kommandozeile oder in einem Log.
