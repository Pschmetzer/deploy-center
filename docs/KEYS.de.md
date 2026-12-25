# Schlüssel und Tokens

Die deutsche Fassung von [KEYS.md](KEYS.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Wie Deploy Center die API-Schlüssel von Vercel, Render und GitHub auf einem Mac und einem iPhone hält, welche Rechte sie
brauchen, wie man sie wechselt und widerruft, und was eine Firma einrichtet.

Kurz: **ein Schlüssel je Gerät**, **nur Lesen, wo der Host es erlaubt**, **ein Ablaufdatum**, und **den alten Schlüssel
widerrufen, sobald der neue geht**.

Auf dem iPhone stehen die Bildschirme unter *Einstellungen → Limits und Schlüssel → Schlüsselpflege*: die Schlüssel mit
Herkunft und Fingerabdruck, *Inventar kopieren*, *Enddaten teilen*, die Zugriffsprüfung, ein Name für einen neuen
Schlüssel, der geführte Wechsel, *Schlüssel könnte bekannt sein* und die Checkliste zum Abgeben eines Geräts. Die
Anmeldung mit einem Code, die Warnungen je Ablaufstufe, der SSO-Link und die MDM-Schlüssel unten (außer
`allowLinkedKeys` und `allowKeyEdit`) stehen in der Logik der App und ihren Tests (`KeyPolicy.swift`,
`DeviceFlow.swift`, `GitHubSSO.swift`, `ManagedConfig.swift`) und kommen in einer späteren Version auf die Bildschirme.

## Wo Schlüssel liegen

- **Mac**: im Anmelde-Schlüsselbund (`deploys <host> set-key` liest ihn aus der Zwischenablage oder der Standardeingabe,
  nie von der Kommandozeile) oder in einer Umgebungsvariable. `deploys keys` zeigt, woher jeder Schlüssel kommt und wie
  alt er ist, nie den Wert.
- **Linux, ein Server**: in einer Umgebungsvariable oder von einem eigenen Befehl ausgegeben (`RENDER_API_KEY_CMD='op read …'`),
  das ist der bessere Weg. Mit `DEPLOYS_KEY_STORE=file` legt `set-key` sie in `~/.config/deploys/keys/` ab, als Klartext in
  Dateien, die nur du lesen kannst; `deploys key-store` nennt die Namen.
- **iPhone**: in der eigenen Schlüsselbund-Gruppe der App, „nur dieses Gerät“, also verlässt ein Schlüssel das Telefon
  nie, auch nicht in einem Backup. Mit *Strenger Schutz* ist er nur lesbar, solange das iPhone entsperrt ist. Widgets
  lesen keinen Schlüssel: die App Group enthält nur den Stand der Liste.
- Nie: in der Einstellungsdatei, der Diagnose, dem Audit-Log, einer Mitteilung oder einer importierten Datei. Die iPhone-App hat keinen Dokumenttyp, keine Datei kann also einen Schlüssel
  einschleusen, und sie nimmt keine Schlüssel per AirDrop. Die Zwischenablage: `pbpaste | deploys <host> set-key` am Mac
  leert sie nicht, das iPhone erst, nachdem ein Schlüssel gespeichert wurde. Danach etwas anderes kopieren oder sie
  selbst leeren. Schlüssel sind persönlich: gib deinen nicht an Kolleginnen
  oder Kollegen weiter; jede Person erstellt ihren eigenen.
- Der Schlüssel aus der Mac-Kopplung (iCloud-Schlüsselbund oder QR-Code des Macs) ist *geliehen*: derselbe Schlüssel auf
  zwei Geräten. Die iPhone-App sagt das und empfiehlt einen eigenen, damit ein verlorenes iPhone widerrufen werden kann,
  ohne den Mac zu stoppen. Eine Firma kann geliehene Schlüssel verbieten (`allowLinkedKeys = false`).

## Rechte zum Ankreuzen

Die iPhone-App liest und startet Deploys bei Vercel und Render; bei GitHub liest sie nur. Gib ihr genau das:

| Host | Recht |
| --- | --- |
| github | Contents: read |
| github | Pull requests: read |
| github | Checks: read |
| github | Commit statuses: read |
| github | Metadata: read |
| github | Actions: read |
| github | Deployments: read |
| vercel | Scope: the team (not Full Account) |
| vercel | Expiration: 90 days |
| render | One key per device (Render keys have no scopes) |

Die Namen sind die der englischen Oberflächen der Hosts. `scripts/check-token-scopes.py` prüft, dass diese Tabelle und
die Kopie in der App (`ios/App/KeyPolicy.swift`) übereinstimmen.

- **GitHub**: am besten ein *fein granulares* Token (`github_pat_…`): es läuft ab, gilt nur für die gewählten
  Repositories und lässt sich auf Lesen begrenzen. Ein *klassisches* Token (`ghp_…`) mit dem Scope `repo` kann jedes
  erreichbare Repository ändern; die App sagt das. Eine Firma kann nur fein granulare Tokens erlauben
  (`githubFineGrainedOnly = true`).
- **Vercel**: ein Token gilt für das ganze Team. Vercel kennt kein Token nur für Previews und ein anderes für
  Produktion: wer ein Team-Token hat, kann jedes Projekt des Teams deployen. Produktion in ein eigenes Team legen, wenn
  das wichtig ist.
- **Render**: ein API-Schlüssel hat die Rechte der Person, die ihn erstellt hat, in jedem Workspace. Einen je Gerät
  erstellen, damit jeder einzeln widerrufen werden kann.

### Wo die Token-Seiten sind

- GitHub: dein Bild → Settings → Developer settings → Personal access tokens → Fine-grained tokens.
- Vercel: dein Bild → Account Settings → Tokens.
- Render: dein Bild → Account Settings → API Keys.

Benenne ein neues Token so, dass du später weißt, welches Gerät es nutzt. Die iPhone-App schlägt einen Namen vor, etwa
`deploy-center-iphone-2026-12`: die Art des Geräts und der Monat, nie der Name des Geräts oder deiner.

## Ablauf und Warnungen

- GitHub nennt das Ende eines fein granularen Tokens in jeder Antwort, Vercel in `expiresAt`. Unter *Limits und Schlüssel*
  zeigt die App, wann ein GitHub-Token endet, und kann 7 Tage vorher erinnern; Warnungen 14, 7 und 1 Tag vorher, je
  Stufe einmal, sind vorbereitet.
- Render-Schlüssel laufen nicht ab. Die App zählt die Tage seit dem Speichern und empfiehlt nach 90 Tagen einen neuen
  (`keyMaxAgeDays` wird gelesen, die Bildschirme nutzen aber noch 90).
- *Enddaten teilen* erzeugt eine Kalenderdatei (`.ics`) mit einem ganztägigen Termin je ablaufendem Schlüssel und einer
  Erinnerung eine Woche vorher, für einen Team-Kalender. Sie nennt Host und Art, nie den Schlüssel.

## Wechsel (Rotation)

Die App führt Schritt für Schritt hindurch und merkt sich, wo du bist:

1. Den neuen Schlüssel beim Host erstellen (die App öffnet die Token-Seite).
2. In den Einstellungen einfügen und *Schlüssel testen* tippen. Die Anleitung geht erst weiter, wenn ein neuer Schlüssel
   gespeichert ist und du bestätigst, dass der Test bestanden ist; du sperrst dich also nie aus.
3. Den alten Schlüssel beim Host widerrufen.

Die Anleitung merkt sich nur Fingerabdrücke, nie einen Schlüssel, und zeigt den alten durch den neuen ersetzt. Ein Fingerabdruck sind die ersten
12 Zeichen des SHA-256 des Schlüssels: genug, um Schlüssel zu unterscheiden, nicht genug, um einen zu finden.

## Wenn ein Schlüssel bekannt sein könnte

Tippe auf *Schlüssel könnte bekannt sein*: die App löscht den Schlüssel auf dem Gerät und öffnet die Token-Seite
des Hosts zum Widerrufen. Danach einen neuen erstellen.

GitHub durchsucht öffentliche Repositories nach Tokens. Findet es deines, widerruft es das Token und schickt dir eine
E-Mail: ein neues Token erstellen und nachsehen, wo das alte stand (ein Commit, ein Log, ein Bildschirmfoto). Vercel und
Render machen es bei manchen Partner-Scans genauso; ihre E-Mail ebenso behandeln.

## Bei GitHub mit einem Code anmelden

Statt ein Token zu kopieren, kann sich die iPhone-App mit einem kurzen Code bei GitHub anmelden (*Device Flow*): sie
zeigt einen Code, du gibst ihn auf github.com ein, und das Token kommt direkt in den Schlüsselbund. Nur dabei spricht die
App selbst mit github.com, und nur mit `/login/device/code` und `/login/oauth/access_token` (`ios/Tests/check-hosts.py`).

Dafür braucht es die Client-ID einer GitHub-App oder OAuth-App. Eine Client-ID ist öffentlich, kein Geheimnis. Eine
Firma nimmt ihre eigene (`githubOAuthClientId`): am besten eine GitHub-App mit Leserechten wie in der Tabelle oben, die
die Organisation einmal freigibt. Ohne Client-ID wird die Anmeldung mit Code nicht angeboten.

Warum keine GitHub-App-Installation mit kurzlebigen Tokens? Diese Tokens entstehen mit dem privaten Schlüssel der App,
und der bräuchte einen Server. Deploy Center hat keinen. Und Abmelden widerruft ein Token nicht über die API, weil das
das Geheimnis der App braucht: auf GitHub unter Settings → Applications widerrufen.

## Single Sign-on (SAML)

- **GitHub**: ein Token muss für jede Organisation mit SAML-Single-Sign-on einmal *freigegeben* werden, nachdem es
  erstellt wurde. Bis dahin antwortet GitHub mit 403 und der Seite dafür (Header `X-GitHub-SSO`); die App zeigt den
  Link, und nur, wenn es eine Seite auf github.com ist. Eine Liste, in der Organisationen fehlen, sagt, wie viele.
- **Vercel**: ein Team mit erzwungenem SAML braucht ein Token, das nach der SSO-Anmeldung erstellt wurde. Ein älteres
  wird mit `saml_required` abgelehnt; die App sagt das.
- Eine SSO-Sitzung im Browser ist kein API-Token: die Anmeldung per SSO lässt die App nicht herein, und die Abmeldung
  vom SSO stoppt kein Token. Ein Token stoppt nur der Widerruf, oder dass die Person die Organisation beim Host verlässt.

## Zugriffsprüfung

Alle 90 Tage bittet die App, die Liste der Schlüssel anzusehen (Host, Art, Alter, Ende, Herkunft, Fingerabdruck)
und zu bestätigen; die Bestätigung setzt eine Erinnerung für die nächste Prüfung. Am Mac folgt `deploys keys review` derselben
Regel, und `deploys keys confirm --yes` hält sie fest. *Inventar kopieren* gibt die Liste als Text für die IT. Das ist der
Nachweis, den Prüfer unter SOC 2 CC6.2 und CC6.3 sowie ISO 27001 A.5.18 verlangen.

## Für Prüfer: SOC 2 CC6.1

Logischer Zugriff auf die Hosts läuft nur über persönliche API-Schlüssel. Deploy Center hat kein Kontosystem und keinen
eigenen Server und fügt deshalb keine neue Identität hinzu: Benutzer, Rollen und SSO der Hosts entscheiden, wer was darf.

| Kontrolle | Wie |
| --- | --- |
| Schlüssel geschützt gespeichert | Schlüsselbund, nur dieses Gerät; strenger Schutz wählbar; nie in Dateien, Logs oder Backups |
| Minimale Rechte | GitHub-Tokens nur lesend; „nur fein granular“ erzwingbar; die App nennt klassische Tokens mit Schreibrechten |
| Ablauf und Wechsel | Abläufe gelesen und gewarnt; Höchstalter per MDM; geführter Wechsel, vor dem Ersetzen getestet |
| Widerruf | Ein Schlüssel je Gerät; geliehene Schlüssel verbietbar; *Schlüssel könnte bekannt sein* |
| Prüfung | Zugriffsprüfung alle 90 Tage, auf dem Gerät bestätigt, Inventar für die IT |
| Nachweis | Audit-Log im Format des Mac-Journals, per SHA-256 verkettet (`deploys audit`) |

## Wenn jemand geht

1. Aus dem Vercel-Team, dem Render-Workspace und der GitHub-Organisation entfernen. Ihre Tokens gelten dort sofort
   nicht mehr, egal auf welchem Gerät.
2. Das Firmen-iPhone abgeben lassen: *Schlüsselpflege → Dieses Gerät abgeben* ist die Checkliste zum Abhaken, und
   *Alle Schlüssel von diesem Gerät entfernen* in den Einstellungen löscht die Schlüssel.
3. Tokens widerrufen, die für gemeinsame Rechner (eine CI, ein Mac mini) erstellt wurden und die die Person angelegt hat.

## Für die IT (MDM-Schlüssel)

Die Bildschirme setzen `allowLinkedKeys` und `allowKeyEdit` durch. Die anderen Schlüssel werden gelesen und geprüft,
aber noch nicht von jedem Bildschirm durchgesetzt (siehe oben auf dieser Seite): nutze auch die Einstellungen der Hosts
(Ablauf, Team-Rollen, SSO).

| Schlüssel | Wirkung |
| --- | --- |
| `keyMaxAgeDays` | Nach so vielen Tagen einen neuen Schlüssel empfehlen |
| `strictKeyProtection` | Schlüssel nur lesbar, solange das iPhone entsperrt ist |
| `githubFineGrainedOnly` | Klassische GitHub-Tokens ablehnen |
| `allowLinkedKeys` | `false`: keine aus der Mac-Kopplung geliehenen Schlüssel |
| `githubOAuthClientId` | Client-ID eurer GitHub-App für die Anmeldung mit Code |
| `allowKeyEdit` | `false`: ein eingetragener Schlüssel lässt sich nicht ersetzen; Löschen und das Eintragen eines fehlenden bleiben möglich |

Die App meldet zurück (Managed App Feedback), welche Hosts einen Schlüssel haben, das Alter des ältesten und das
nächste Ende in Tagen, nie einen Schlüssel, ein Login oder einen Namen. Ein Schlüssel selbst wird nie per MDM gesetzt:
jede MDM-Administration könnte ihn lesen.
