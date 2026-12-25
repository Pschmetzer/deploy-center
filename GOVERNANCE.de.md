[English](GOVERNANCE.md) · [Deutsch](GOVERNANCE.de.md)

# Wer entscheidet, und was passiert, wenn der Maintainer ausfällt

## Wer entscheidet

Deploy Center hat einen Maintainer, [@Pschmetzer](https://github.com/Pschmetzer), der in seiner Freizeit daran
arbeitet. Der Maintainer entscheidet, was gebaut wird, merget Pull Requests und veröffentlicht Releases. Eine
Änderung vorschlagen kann jeder mit einem Issue oder Pull Request ([CONTRIBUTING.de.md](CONTRIBUTING.de.md)).

## Was am Maintainer hängt

Das ist der „Bus-Faktor“ des Projekts: er ist eins.

- Das Mergen in dieses Repository.
- Signieren und Notarisieren der Mac-App und das Signieren ihrer Updates ([docs/RELEASING.md](docs/RELEASING.md), Englisch).
- Das Veröffentlichen der Website `deploycenter.app`, die auch den Update-Feed ausliefert, und des Homebrew-Taps.
- Die Antwort auf Sicherheitsmeldungen ([SECURITY.de.md](SECURITY.de.md)).

Ein Nachfolger oder eine zweite Person mit diesen Zugängen ist hier nicht benannt.

## Wenn es um das Projekt still wird

- Einen Server von uns gibt es nicht. App und CLI sprechen mit deinen Hosts über deine eigenen Logins;
  Auto-Deploy abschalten und deployen hängen also nicht davon ab, dass jemand das Projekt pflegt. Ändert ein
  Host seine API, bliebe das aber unrepariert.
- Updates blieben aus. Verschwindet die Website, findet die Update-Prüfung der App nichts.
- Der Code steht unter der [MIT-Lizenz](LICENSE): jeder darf ihn forken und weiterführen. `./build.sh` baut die
  App; ein Fork, der Updates ausliefert, braucht eine eigene Developer ID, einen eigenen Update-Feed und einen
  eigenen Update-Schlüssel (`build.sh`, `app/Updater.swift`). Installierte Kopien vertrauen keinem anderen
  Schlüssel, man installiert den Fork also von Hand.
- Deine Einstellungen und Schlüssel bleiben bei dir: zum Beispiel der Konfigurationsordner, die Einstellungen
  der App und der Schlüsselbund auf deinem Rechner sowie `deploy-center.json` in deinen Repos.
