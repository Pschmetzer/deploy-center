# Deploy Center im Unternehmen

Was Deploy Center einem Team oder einem Unternehmen bietet, was nicht, und wo jeder Teil beschrieben ist. Englisch:
[ENTERPRISE.md](ENTERPRISE.md).

Deploy Center hat keinen Server und keine eigenen Konten. Die Mac-App, das `deploys`-CLI und die iPhone-App sprechen
jeweils selbst mit den Anbietern (Vercel, Render, GitHub …), mit Schlüsseln, die auf dem Gerät bleiben. Teamregeln
stehen in einer Datei in Ihren Repos, `deploy-center.json`, die jeder Mac und jedes iPhone selbst liest.

## Was es gibt

| Seite | Worum es geht |
| --- | --- |
| [TEAM.de.md](TEAM.de.md) | Die gemeinsame Teamdatei: Freigaben, Fenster, Freezes, Beobachter, Rollen, die Grenzen des iPhones, `deploys team` |
| [POLICY.de.md](POLICY.de.md) | Eine Entscheidung auf iPhone und Mac: die Reihenfolge der Prüfungen, die Grund-Codes, Ausnahmen mit Ende |
| [CHANGE-MANAGEMENT.de.md](CHANGE-MANAGEMENT.de.md) | Änderungsklassen, Änderungsprotokoll, Freigaben und Vier-Augen-Prinzip im Alltag |
| [MDM.de.md](MDM.de.md) | Verwaltete iPhones: die AppConfig-Schlüssel, der Einrichtungslink, die Verteilung, wenn ein Gerät geht |
| [KEYS.de.md](KEYS.de.md) | Welche Rechte die Schlüssel brauchen, ein Schlüssel je Gerät, Ablaufdaten, Wechsel, Single Sign-on |
| [COMPLIANCE.de.md](COMPLIANCE.de.md) | SOC 2, ISO 27001, NIS2 und DORA; Logs für ein SIEM; das Audit-Log des iPhones am Mac |
| [PRIVACY-ENTERPRISE.de.md](PRIVACY-ENTERPRISE.de.md) | Personenbezogene Daten, Fragen zur Auftragsverarbeitung, was ein Betriebsrat fragt |
| [IPHONE-DATA.de.md](IPHONE-DATA.de.md) | Der Datenfluss der iPhone-App: jeder API-Aufruf, was auf dem Gerät bleibt, Teamdaten vom Mac |
| [SECURITY-MODEL.de.md](SECURITY-MODEL.de.md) | Was die App liest, speichert und sendet, und wohin |
| [SECURITY-QUESTIONNAIRE.de.md](SECURITY-QUESTIONNAIRE.de.md) | Antworten für den Sicherheitsfragebogen eines Einkaufs |
| [ARCHITECTURE.de.md](ARCHITECTURE.de.md) | Wie die Teile zusammenpassen, mit einem Bild von iPhone, Anbietern und Mac |

Das Bedrohungsmodell steht in [SECURITY.md](../SECURITY.md#threat-model) (Englisch), dort steht auch, wie man eine
Lücke meldet. Die Website hat eine kurze Seite für Teams: [/de/teams/](https://deploycenter.app/de/teams/).

## Rollen

Rollen kommen aus Ihren GitHub-Teams (`roles` in der Teamdatei); es gibt drei: viewer, deployer und admin. Die ganze
Tabelle, wer was darf, steht in [TEAM.de.md](TEAM.de.md); eine Prüfung hält sie gleich mit der iPhone-App. Kurz: ein
Viewer schaut, ein Deployer deployt, rollt zurück und bricht ab, ein Admin darf zusätzlich Break Glass (deployen im
Freeze oder ohne Freigaben) und die Teamdatei ändern. Beobachter sind Viewer, egal welche Rolle sie haben.

## Einführung in 30 Minuten

1. **Teamdatei (10 Minuten).** `deploys team init --template small owner/repo` gibt eine Startdatei aus (`--template
   regulated` für strengere Regeln). Kürzen, als `deploy-center.json` auf den Standard-Branch committen und mit
   `deploys team validate deploy-center.json` prüfen.
2. **Die Datei schützen (5 Minuten).** Branch-Schutz auf dem Standard-Branch und eine `CODEOWNERS`-Zeile für
   `deploy-center.json`, damit eine Regeländerung die Prüfung eines Admins braucht ([TEAM.de.md](TEAM.de.md)).
3. **Prüfen (5 Minuten).** `deploys team doctor` zeigt Ihren Login, woher jede Datei gelesen wird, den Schutz und die
   Code-Owner. `deploys policy explain <Projekt>` sagt, was ein Deploy gerade bräuchte und warum.
4. **iPhones (10 Minuten).** App und Konfiguration mit Ihrem MDM verteilen ([MDM.de.md](MDM.de.md)); wer kein MDM hat,
   bekommt den Einrichtungslink. Jede Person legt eigene Schlüssel mit den Rechten aus [KEYS.de.md](KEYS.de.md) an.

## Vor der Produktion

- [ ] `deploy-center.json` auf dem Standard-Branch jedes Produktions-Repos, gültig (`deploys team validate`)
- [ ] Branch-Schutz und `CODEOWNERS` für die Datei (`deploys team doctor` zeigt beides)
- [ ] `approvals` für Produktion gesetzt, `roles` auf Ihre GitHub-Teams abgebildet
- [ ] Ein Deploy-Fenster und die bekannten Freezes (Feiertage, Release-Tage)
- [ ] Auto-Deploy der Produktions-Branches beim Anbieter aus, damit Deploys durch die Regeln gehen
- [ ] iPhones: MDM-Konfiguration verteilt, App-Sperre an (`requireAppLock`), Deploys vom Handy nur für `phoneUsers`
- [ ] Schlüssel: einer je Person und Gerät, geringste Rechte, ein Ablaufdatum ([KEYS.de.md](KEYS.de.md))
- [ ] Audit: das Journal mindestens 12 Monate aufbewahrt; Audit-Logs der iPhones importiert (`deploys audit import`)
  oder ans SIEM geschickt ([COMPLIANCE.de.md](COMPLIANCE.de.md))
- [ ] Ein Break-Glass-Team benannt, und wer seine Nutzung danach ansieht

## Eigene CA und Proxy

Die CLI spricht die Plattformen mit `curl` an, also wirken curls Variablen:

| Was | Setzen |
| --- | --- |
| Ein TLS-prüfender Proxy oder eine interne CA | `CURL_CA_BUNDLE=/pfad/ca.pem` (oder `SSL_CERT_FILE`). Die Datei ersetzt curls eigene Liste, sie braucht also auch die öffentlichen Wurzeln |
| Git-Klone von `scan` und `check` | `GIT_SSL_CAINFO=/pfad/ca.pem` |
| Ein Proxy | `HTTPS_PROXY=http://proxy.example.com:8080`, und `NO_PROXY` für Hosts, die direkt erreicht werden |
| Eine Coolify-Instanz mit eigener CA | `deploys coolify set-url https://coolify.example.com --cacert /pfad/ca.pem` |

Ein geplanter Job (launchd) sieht die Variablen deiner Shell nicht; `--cacert` steht in den Einstellungen und gilt auch dort. `gh` und die `vercel`-CLI sind eigene Programme mit eigenen Einstellungen (Node: `NODE_EXTRA_CA_CERTS`).

## Bekannte Grenzen

- **Kein Server, keine zentrale Verwaltungsoberfläche.** Regeln sind eine Datei in Ihren Repos; es gibt nichts zum
  Anmelden und keine Stelle, die Einstellungen verteilt, außer Ihrem MDM für die iPhones.
- **Kein zentrales Audit-Log.** Jeder Mac führt sein Journal, jedes iPhone sein Audit-Log. Sammeln Sie sie selbst:
  `deploys audit import` am Mac, oder JSON-Zeilen in Ihr SIEM.
- **Kein SAML oder SCIM in der App.** Die Anmeldung ist die der Anbieter (GitHub, Vercel, Render). Single Sign-on und
  Verzeichnis-Abgleich laufen über sie: GitHub-Teams, die aus Ihrem Verzeichnis kommen, geben die Rollen.
- **Regeln sind nur so stark wie die Rechte bei den Anbietern.** Wer einen Vercel-Login hat, kann an Deploy Center
  vorbei deployen; schalten Sie Auto-Deploy aus und begrenzen Sie, wer Zugang zu den Anbietern hat.
- **Die iPhone-App liest die Teamdatei selbst.** Die Kopie des Macs ist nur eine Ergänzung und zählt nur, wenn sie
  jünger als eine Stunde ist ([IPHONE-DATA.de.md](IPHONE-DATA.de.md)).

## Was als Nächstes kommt

Die offenen Ideen für Teams und Unternehmen, mit dem, was gebaut ist, und dem, was weggelassen wurde und warum, stehen in
[ROADMAP.md](ROADMAP.md). Release-Notes für Admins: Zeilen, die mit `Admin:` oder
`Security:` beginnen, im [Changelog](../CHANGELOG.md); die Changelog-Seite der Website kann nur diese zeigen.
