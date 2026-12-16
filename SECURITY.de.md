[English](SECURITY.md) · **Deutsch**

# Sicherheit (Kurzfassung)

Das ist eine kurze deutsche Fassung von [SECURITY.md](SECURITY.md). Maßgeblich ist der englische Text. Was die App liest, speichert und sendet, steht in einfacher Sprache in [docs/SECURITY-MODEL.de.md](docs/SECURITY-MODEL.de.md).

## Ein Problem melden

Öffne ein [privates Security Advisory](https://github.com/Pschmetzer/deploy-center/security/advisories/new) (Reiter „Security“), kein öffentliches Issue. Bitte gib die Version an (App: Einstellungen → Hilfe → „Diagnose kopieren“; CLI unter Linux, WSL oder in CI: `deploys --version` und `deploys where`) und die Schritte, mit denen man das Problem sieht. Lass echte Projektnamen, Domains und Schlüssel weg.

Deploy Center wird von einer Person in der Freizeit gepflegt. Ziel ist eine erste Antwort innerhalb von 7 Tagen und ein Fix in einer neuen Version, sobald er bereit ist. Es gibt kein Bug-Bounty.

Bitte gib Zeit für den Fix, bevor du darüber schreibst: erst der Fix in einer Version, dann einige Tage zum Aktualisieren, dann dürfen die Einzelheiten öffentlich werden. Ist nach 90 Tagen nichts passiert, darfst du veröffentlichen, was du gefunden hast. Im Advisory wirst du genannt, wenn du das möchtest.

## Unterstützte Versionen

Nur die neueste Version bekommt Fixes. Aktualisieren mit **Nach Updates suchen …** im App-Menü oder `brew upgrade --cask --greedy deploy-center`. Die CLI `deploys`, das Docker-Image und die Integrationen in `integrations/` werden im selben Repo behoben: Nimm die neueste Version.
