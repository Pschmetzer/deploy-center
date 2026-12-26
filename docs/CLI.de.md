# Kommandozeile: `deploys`

Die App ist ein Fenster über einem bash-Skript, `deploys`. Du kannst es auch allein benutzen. Es steckt in der
App unter `Deploy Center.app/Contents/Resources/deploys` und als `./deploys` in diesem Repo.
`deploys --help` zeigt jeden Befehl, und an seinem Ende die Befehle jedes Anbieters, der eingeschaltet ist.
Es gibt auch eine Man-Page: `man deploys` nach einer Homebrew- oder `install.sh`-Installation, `man man/deploys.1` in einem Checkout (geschrieben von `scripts/build-man.py` aus dieser Hilfe und der Tabelle unten).
Ein vertippter Befehl bekommt eine Zeile mit den nächstliegenden (`Unknown command "chaged". Did you mean: changed?`).

Ein Projekt heißt überall gleich: mit seinem Namen, oder als `<plattform>:<name>`, wenn zwei
Plattformen eines dieses Namens haben (`render:api`). Namen, die einen API-Pfad ändern würden (`/ ? # & %`),
werden abgelehnt, bevor etwas gefragt wird; nur Ids von Amplify, Northflank, Railway und GitHub Pages dürfen einen `/` haben (`amplify:<appId>/<branch>`).
Wer lieber aus einer Liste wählt, statt zu tippen: Die [fzf-Auswahl](../integrations/fzf/README.de.md) gibt
`<plattform>:<name>` aus: `deploys logs "$(deploys-fzf.sh)"`.

## Was will ich? Welcher Befehl?

| Ich will | Befehl |
|---|---|
| sehen, was verbunden ist und was zu tun ist | `deploys doctor --text` |
| alle Projekte sehen | `deploys list` |
| sehen, was gemergt, aber nicht live ist | `deploys changed` (warum es wartet: `--why`) |
| einen Build bis zum Ende verfolgen | `deploys watch my-project` |
| lesen, warum ein Build scheiterte | `deploys logs my-project 200 --grep error` |
| die letzten Deploys sehen, oder nur die fehlgeschlagenen | `deploys history my-project 30 --failed` |
| zum Deploy davor zurückgehen | `deploys rollback my-project --dry-run` zeigt, welcher es ist; ohne `--dry-run` fragt es erst (ohne Terminal braucht es `--yes`) |
| einen laufenden Build stoppen | `deploys cancel my-project` |
| das Wochenende für Deploys sperren | `deploys freeze add sat,sun 0 --reason "weekend"` |
| sehen, was Builds kosten | `deploys costs` (Vercel) oder `deploys cost-per-pr` (`deploys fail-cost`: nur die fehlgeschlagenen) |
| meine Schlüssel prüfen und wie alt sie sind | `deploys creds` |
| sehen, welche Hintergrundjobs laufen | `deploys jobs` |
| einen Hinweis zu etwas bekommen, das ich nie benutzt habe | `deploys tips` |

Jeder Befehl mit seinen Optionen steht unten.

## Alltag

```bash
deploys doctor                          # was verbunden ist (JSON)
deploys certs [--days 14] [--json]      # TLS-Zertifikat der Adresse jedes Projekts (auch der Anbieter-Domain); Exit 1, wenn eines innerhalb von N Tagen abläuft. Ein nicht erreichbarer Host ist „unknown“, kein Fehler.
deploys domains [--warn 30] [--json]    # eigene Domains ohne die Adressen der Plattform selbst, mit den Tagen, die ihr TLS-Zertifikat noch hat; Exit 1 innerhalb von --warn (nur Zertifikat, keine Registrierungsabfrage)
deploys domains <project> [--json]     # die Domains eines Projekts: ob der Hoster sie bestätigt hat, ob DNS stimmt und welche Einträge fehlen (Vercel, Render: Bestätigung; Netlify: ob das Zertifikat den Namen abdeckt). Exit 1, wenn eine nicht stimmt. Liest nur
deploys domains-expiry [--warn 30] [--exit-zero] [--json]   # wann die Registrierung jeder eigenen Domain ausläuft, früheste zuerst: der registrierte Name (shop.example.com → example.com) wird einmal per RDAP nachgeschlagen (rdap.org, nur der Domainname geht hinaus; Antworten einen Tag in rdap-cache.json). Exit 1, wenn eine binnen --warn Tagen ausläuft oder abgelaufen ist (--exit-zero: trotzdem 0); ein Name ohne RDAP-Antwort ist „unknown“ (Exit 1 nur, wenn keiner gelesen werden konnte). Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Domain-Registrierungen“. Nur lesend
deploys dns-check [--exit-zero] [--json]   # ob der DNS-Eintrag jeder eigenen Domain auf den Host ihres Projekts zeigt: der CNAME (sonst die A-Einträge) vom eigenen Resolver des Macs (dig, sonst host) gegen die Domains und veröffentlichten Adressen jedes Hosts. „elsewhere“, wenn er einen anderen Host nennt (ein halber Umzug), „none“, wenn nichts antwortet, „unknown“ bei einem Proxy oder einer unbekannten Adresse. Probleme zuerst; ein Abruf, der scheitert (kein Netz, ein Timeout), ist „not checked“, nicht „none“; Exit 1 bei elsewhere, none oder einem gescheiterten Abruf (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen, „Seiten-Checks“. Nur lesend
deploys seo-check [<project>...] [--exit-zero] [--json]   # ob eine Produktionsseite versehentlich vor Suchmaschinen versteckt ist: Startseite (eigene Domain, sonst URL) und /robots.txt per curl; gemeldet werden noindex im X-Robots-Tag-Header oder im robots-Meta-Tag und eine robots.txt, die allen Crawlern alles verbietet (die Staging-Einstellung, die in Produktion gelandet ist). Außerdem notiert: keine robots.txt, keine Sitemap darin. Vorschauen werden nicht geprüft. Versteckte zuerst; Exit 1 bei einer versteckten Seite (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen, „Seiten-Checks“. Nur lesend
deploys health-paths [<project>...] [--path /x]... [--save] [--json]   # welche Health-Endpunkte jede Produktionsseite beantwortet: /health, /healthz, /api/health, /api/healthz, /status, /_health, /ping, /up und jeder --path, je ein GET; einer zählt, wenn er mit 2xx und einem kleinen Inhalt antwortet, der keine HTML-Seite ist (eine Single-Page-App beantwortet jeden Pfad). Fragt außerdem 3 Adressen der Sitemap ab (pages in --json). Schlägt den ersten als Adresse für verify und Uptime-Checks vor; --save merkt ihn je Projekt in health-paths.json, und `deploys verify` ohne --path fragt ihn. Sonst nur lesend
deploys autofix-stale [<project>...] [--json]   # offene Autofix-Pull-Requests, deren Projekt wieder grün ist: ein späteres Deploy ist fertig, jemand anderes hat es behoben. Je mit dem gh-Befehl, der ihn schließt; hier wird nichts geschlossen. Nur lesend
deploys follow [--since 15m] [--timeout 30m] [--json]   # was laut Journal in den letzten --since gestartet wurde (der neueste Start je Projekt), jedes verfolgt, bis es live oder gescheitert ist, alle zugleich; eine Zeile als Summe („8 live, 1 failed“). Exit 1, wenn eines scheiterte oder abgebrochen wurde. Nach einem Stapel: deploys deploy-changed --yes && deploys follow. Schaut nur zu
deploys provider-check [<provider>...] [--json]   # jeder eingeschaltete Anbieter gegen seinen Vertrag (docs/PROVIDERS.md) mit deinem Konto geprüft: eine JSON-Liste, jeder Schlüssel da, eine bekannte phase, eine latestId zu jeder phase, lastAt in Sekunden, repo als owner/name. Exit 1 bei einem Problem. Nur lesend
deploys limits [--json]   # die API-Rate-Limits von GitHub und jeder eingeschalteten Plattform in einer Tabelle (eine Plattform ohne Rate-Limit-Header meldet "not reported"); nur lesend
deploys headers-check [<project>...] [--exit-zero] [--json]   # die Sicherheits-Header jeder Produktionsseite (eigene Domain, sonst URL; curl, HEAD sonst GET, die letzte Antwort nach Weiterleitungen): Strict-Transport-Security mit max-age ab 180 Tagen, Content-Security-Policy, X-Content-Type-Options: nosniff, Einbettungsschutz (X-Frame-Options oder CSP frame-ancestors), Referrer-Policy, Permissions-Policy; Note A (alle sechs) bis F. Außerdem notiert: ein Server- oder X-Powered-By-Header mit Versionsnummer. Schlechteste zuerst; Exit 1, wenn eine Seite weder HSTS noch Einbettungsschutz hat (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen, „Seiten-Checks“. Nur lesend
deploys redirect-check [<project>...] [--exit-zero] [--json]   # ob http:// und der www/Apex-Zwilling jeder eigenen Domain zu einer https-Adresse führen: curl folgt http:// und https:// der Domain und ihres Zwillings (www.example.com zu example.com und umgekehrt); „no https redirect“, wenn http:// auf http bleibt, „split“, wenn der Zwilling woanders landet. Ein Zwilling ohne DNS ist in Ordnung. Probleme zuerst; Exit 1 bei einem (--exit-zero: trotzdem 0). Die Mac-App führt es zusammen mit dns-check, seo-check und headers-check unter Einstellungen → Plattformen, „Seiten-Checks“, aus. Nur lesend
deploys site-check [<project>...] [--exit-zero] [--json]   # dns-check, seo-check, headers-check, redirect-check, mixed-content, cookie-check, cache-check, compress-check, meta-check, tls-check, notfound-check, security-txt, image-check, sitemap-check und access-check nebeneinander, je eine Zeile mit dem, was einen Blick braucht (--json: das JSON jedes Checks, null für einen, der nicht lief, und die Probleme zusammengezählt). Exit 1, wenn einer ein Problem fand, sonst 3, wenn ein Check nicht lief (--exit-zero: trotzdem 0). Dasselbe wie die Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys page-weight [<project>...] [--no-save] [--json]   # wie viele Bytes die Startseite jeder Produktionsseite ausliefert: die Seite und die Skripte und Stylesheets derselben Seite, die sie nennt (höchstens 40), so wie gesendet (komprimiert, wo der Server komprimiert), je Art. Jeder Lauf bleibt in page-weight.json (die letzten 60 je Projekt, mit dem Live-Commit aus dem Journal), so sagt der nächste, wie viel seit dem letzten und seit dem ersten Lauf dazukam; --no-save lässt den Verlauf in Ruhe. Größte zuerst. Die Befehlspalette misst und nennt den größten Zuwachs. Nur lesend
deploys link-check [<project>...] [--max 60] [--external] [--markdown] [--exit-zero] [--json]   # kaputte Links auf den Produktionsseiten: die Links der Startseite und die Adressen in /sitemap.xml (nur dieselbe Seite, mit --external auch andere), bis zu --max je Seite, einzeln per curl gefragt (HEAD, sonst GET). Kaputt: jedes 4xx oder 5xx oder keine Antwort; 401, 403 und 429 gelten als hinter Login oder Limit. Die meisten kaputten zuerst; Exit 1 bei einem kaputten Link (--exit-zero: trotzdem 0). Die Befehlspalette kopiert die kaputten als Markdown. Nur lesend
deploys mixed-content [<project>...] [--path /x]... [--exit-zero] [--json]   # http://-Ressourcen auf den https-Produktionsseiten: die Startseite (oder jeder --path) wird nach Skripten, Stylesheets, Frames, Bildern und Medien durchsucht, die über einfaches http:// laden. Browser blockieren Skripte, Styles und Frames („blocked“) und warnen bei Bildern und Medien („warned“); normale Links bleiben außen vor. Die meisten zuerst; Exit 1 bei einem blockierten oder einer Seite, die nicht antwortet (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys cookie-check [<project>...] [--exit-zero] [--json]   # die Cookies, die die Produktions-Startseiten setzen (Weiterleitungen eingeschlossen): Secure, HttpOnly und SameSite von jedem. Schwach: kein Secure auf einer https-Seite oder ein Sitzungs-Cookie (session, sid, auth, token, jwt, login im Namen) ohne HttpOnly; fehlendes SameSite und HttpOnly bei anderen Cookies sind Hinweise. Nur Namen werden behalten, nie ein Wert. Die meisten schwachen zuerst; Exit 1 bei einem schwachen Cookie (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys legal-check [<project>...] [--exit-zero] [--json]   # Impressum und Datenschutzseite der Produktions-Seiten und die Tracker der Startseite (Exit 1: eine Seite fehlt)
deploys unused-subs [--days 30] [--json]   # bezahlte Dienste (deploys subs), deren gleichnamiges Projekt seit 30 Tagen nichts ausgeliefert hat, mit den Monatskosten
deploys quota-pace <name>=<used>/<limit>... [--warn <percent>] [--exit-zero] [--json]   # Prozent verbraucht und Hochrechnung bis Monatsende für genannte Kontingente (Bandbreite, Aufrufe, Bilder); Exit 1 bei warn oder over
deploys i18n-check <folder>... [--base <lang>] [--exit-zero] [--json]   # Übersetzungsschlüssel, die eine Sprache hat und eine andere nicht, aus den Sprachdateien eines Ordners (Exit 1: ein Schlüssel fehlt)
deploys cache-check [<project>...] [--exit-zero] [--json]   # Cache-Control jeder Produktions-Startseite und bis zu sechs ihrer Skripte und Stylesheets derselben Seite: erreicht ein Deploy die Browser sofort? Ein Problem: HTML länger als fünf Minuten ohne Revalidierung gehalten oder eine Datei ohne Inhalts-Hash im Namen einen Tag oder länger gehalten. Hinweise: HTML ohne Cache-Control, eine gehashte Datei kürzer als einen Tag gehalten. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys compress-check [<project>...] [--exit-zero] [--json]   # brotli oder gzip auf jeder Produktions-Startseite und bis zu sechs ihrer Skripte und Stylesheets derselben Seite (dieselben wie bei cache-check). Ein Problem: eine Textdatei über 1 KB unkomprimiert gesendet. Ein Hinweis: gzip, wo brotli kleiner wäre. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys meta-check [<project>...] [--path /x]... [--exit-zero] [--json]   # der <head> jeder Produktions-Startseite (oder jedes --path): Titel, Viewport, <html lang>, Beschreibung, der Canonical-Link und die Open-Graph-Tags, die Link-Vorschauen nutzen. Ein Problem: kein Titel, kein Viewport, ein Canonical-Link auf einen anderen Host (oft die Adresse der Plattform oder Staging) oder ein og:image, das nicht lädt. Hinweise: keine Beschreibung, kein lang, og:title oder og:image. Die meisten Probleme zuerst; Exit 1 bei einem Problem oder einer Seite, die nicht antwortet (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys tls-check [<project>...] [--exit-zero] [--json]   # welche TLS- und HTTP-Versionen jede Produktionsadresse spricht: HTTP/2 oder HTTP/1.1, HTTP/3 per Alt-Svc angeboten, TLS 1.3, und ob TLS 1.0 oder 1.1 noch angenommen wird (ein Problem; nur eine Antwort zählt). Hinweise: kein TLS 1.3, nur HTTP/1.1. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys notfound-check [<project>...] [--exit-zero] [--json]   # was ein ausgedachter Pfad auf jeder Produktionsadresse antwortet, Weiterleitungen gefolgt. Ein Problem: 200 (ein Soft-404: Suchmaschinen nehmen die Fehlerseite auf, Monitore sehen nichts; häufig bei Single-Page-Apps) oder ein Serverfehler. Hinweise: eine Weiterleitung vor der Antwort, eine 404-Seite ohne Link zurück. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys security-txt [<project>...] [--exit-zero] [--json]   # /.well-known/security.txt (RFC 9116) auf jeder Produktionsadresse: wie Forschende eine Lücke melden. Eine HTML-Antwort zählt als keine Datei. Probleme: kein Contact-Feld, kein Expires-Feld, Expires-Datum vorbei. Hinweise: keine Datei, Expires in weniger als 30 Tagen oder mehr als ein Jahr voraus. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys image-check [<project>...] [--exit-zero] [--json]   # die <img>-Tags jeder Produktions-Startseite (die ersten 20 mit src), jedes Bild einmal geladen. Probleme: kein alt-Attribut (alt="" für ein schmückendes ist in Ordnung), ein Bild, das nicht lädt, über 500 KB. Hinweise: keine width und height (die Seite springt beim Laden), ein JPEG oder PNG über 100 KB. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys sitemap-check [<project>...] [--exit-zero] [--json]   # jede Produktions-Sitemap, gefunden über robots.txt oder unter /sitemap.xml (ein Index: seine erste Sitemap): ihre Adressen gezählt und die ersten zehn abgefragt, ohne Weiterleitungen zu folgen. Probleme: eine in robots.txt genannte Sitemap, die nicht als XML lädt, Adressen auf einem anderen Host, Adressen mit 404 oder 5xx. Hinweise: keine Sitemap, Adressen, die weiterleiten, kein lastmod, das neueste lastmod älter als 180 Tage. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys access-check [<project>...] [--exit-zero] [--json]   # die Barrierefreiheits-Grundlagen jeder Produktions-Startseite, aus ihrem HTML wie ausgeliefert. Probleme: Links und Buttons ohne Text, den ein Screenreader sagen könnte (keine Worte, kein aria-label, title oder Bild mit alt darin), Formularfelder ohne Label (ein Platzhalter ist keins), ein Viewport, der Zoomen sperrt. Hinweise: kein <h1> oder mehrere, übersprungene Überschriftenebenen, iframes ohne title. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Auch eine Zeile der Karte „Seiten-Checks“ der Mac-App. Nur lesend
deploys runtimes [--warn 90] [--refresh] [--exit-zero] [--json]   # die Node- und Python-Version, die das GitHub-Repo jedes Projekts festlegt (.nvmrc, .node-version, engines in package.json, .tool-versions, .python-version, runtime.txt; per gh gelesen, einen Tag in runtimes-cache.json, --refresh fragt neu), und wann der Support dieser Version endet, beendete zuerst. Bei einem Vercel-Projekt wird auch die Node.js-Version aus dessen Einstellungen verglichen: `DIFFERS` markiert eine Festlegung mit anderer Hauptversion als die, mit der Vercel baut (`engines.node` überstimmt die Einstellung, `.nvmrc` und Ähnliches liest der Build nicht); der Exit-Status ändert sich dadurch nicht, und eine nicht lesbare Einstellung wird genannt. Exit 1, wenn einer beendet ist oder binnen --warn Tagen endet oder ein Repo sich nicht lesen ließ (--exit-zero: trotzdem 0). Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Laufzeiten“. Nur lesend
deploys vulns [--min low|medium|high|critical] [--exit-zero] [--json]   # die offenen Dependabot-Sicherheitswarnungen im GitHub-Repo jedes Projekts (per gh, jedes Repo einmal), schlimmste zuerst: Anzahl je Schweregrad, die Pakete und ihre Fix-Version, seit wann die älteste offen ist. Eine Warnung, deren CVE in CISAs Katalog der aktiv ausgenutzten Lücken steht, ist als „being exploited“ (wird ausgenutzt) markiert und steht oben, egal wie schwer (der öffentliche Katalog wird höchstens einmal am Tag nach kev-cache.json geladen, ohne Daten von dir). Das ist eine Reihenfolge, keine Aussage zur CRA-Konformität. Ein Repo, dessen Warnungen sich nicht lesen lassen (Dependabot aus, kein Zugriff), steht als nicht lesbar da. --min lässt niedrigere Schweregrade weg; Exit 1, wenn eine Warnung bleibt (--exit-zero: trotzdem 0). Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Sicherheitswarnungen“. Nur lesend: nichts wird verworfen
deploys bot-prs [--stale 30] [--json]   # die offenen Pull Requests von Dependabot, Renovate und anderen Bot-Konten im GitHub-Repo jedes Projekts, älteste zuerst, je mit dem Stand der Checks ihres letzten Commits (grün, rot, laufend, keine) und veraltet nach --stale Tagen. Die grünen sind schnelle Gewinne zum Mergen in GitHub; hier wird nichts gemergt. Auch eine Karte in den Einstellungen der Mac-App unter Plattformen. Nur lesend
deploys scan-alerts [--exit-zero] [--json]   # die offenen Secret-Scanning-Warnungen (Art, Gültigkeit, Alter; das Secret selbst verbirgt GitHub, es wird nie gelesen) und Code-Scanning-Warnungen (Regel, Schwere, Werkzeug, Datei) im GitHub-Repo jedes Projekts; ein Repo, in dem eine Art aus ist, sagt das. Geleakte Secrets zuerst. Exit 1 bei einer Secret-Warnung oder einer kritischen oder hohen Code-Warnung, oder wenn sich die Warnungen keines Repos lesen ließen (--exit-zero: trotzdem 0). Auch eine Karte in den Einstellungen der Mac-App unter Plattformen. Nur lesend
deploys repo-check [--markdown] [--exit-zero] [--json]   # vulns, scan-alerts, branch-protection, actions-audit, runtimes, repo-hygiene und bot-prs nebeneinander, je eine Zeile mit dem, was einen Blick braucht; Probleme sind die Funde, bei denen jeder Check mit Exit 1 endet (ein nicht lesbares Repo zählt nicht, steht aber markiert in seiner Zeile), Hygiene und Bot-Pull-Requests informieren nur (--markdown: eine Liste zum Einfügen; --json: das JSON jedes Checks, null für einen, der nicht lief). Exit 1, wenn einer ein Problem fand, sonst 3, wenn ein Check nicht lief (--exit-zero: trotzdem 0). In der Mac-App: „Repos prüfen“ in der Befehlspalette kopiert das Markdown. Nur lesend
deploys deps-drift [--package <name>] [--dev] [--refresh] [--markdown] [--json]   # die npm-Pakete, die zwei oder mehr Repos deiner Projekte in verschiedenen Hauptversionen nutzen (package.json per gh, einen Tag in deps-cache.json; --refresh fragt neu), größte Spreizung zuerst, mit den Repos hinter der neuesten. 0.x behält die Nebenversion (0.14); workspace:, file:, git und * bleiben draußen. --dev zählt devDependencies mit, --package zeigt ein Paket überall, wo es vorkommt. Die Befehlspalette kopiert es als Markdown. Nur lesend
deploys ci-minutes [--days 30] [--repo <owner/repo>]... [--price <usd per minute>] [--json]   # wie viele Minuten GitHub Actions für die Repos deiner Projekte (oder das angegebene --repo) in den letzten --days Tagen lief, je Repo und je Workflow, die meisten zuerst, mit Läufen, fehlgeschlagenen Läufen und dem Schnitt je Lauf (gh, höchstens 1000 Läufe je Repo). Jeder Lauf zählt von Start bis letzter Änderung, aufgerundet: eine Schätzung, nicht die Rechnung (öffentliche Repos und Freiminuten eines Plans kosten nichts). --price rechnet Minuten in US-Dollar um (Linux-Runner: 0.008). Die Mac-App prüft es im Kosten-Fenster. Nur lesend
deploys stale-branches [--days 90] [--repo <owner/repo>]... [--markdown] [--json]   # Branches in den Repos deiner Projekte (oder im angegebenen --repo), die schon im Standard-Branch stecken oder deren letzter Commit älter als --days Tage ist, je Repo, gemergte zuerst (gh; Standard-Branch, geschützte Branches und solche mit offenem Pull Request bleiben draußen; ein Vergleich bleibt in stale-branches-cache.json, solange der Branch auf denselben Commit zeigt). Die Befehlspalette kopiert es als Markdown. Nur lesend: nichts wird gelöscht
deploys actions-secrets [--days 365] [--all] [--repo <owner/repo>]... [--exit-zero] [--json]   # die GitHub-Actions-Repository-Secrets der Repos deiner Projekte (oder des angegebenen --repo), die seit --days Tagen oder länger unverändert sind, älteste zuerst (gh; nur Namen und Daten, GitHub gibt nie einen Wert heraus). --all zeigt jedes Secret mit Alter; ein Repo ohne Admin-Zugriff ist „nicht lesbar“. Eine Erinnerung zum Erneuern von Schlüsseln, wie env-age für die Hosts. Die Mac-App prüft es unter Einstellungen → Plattformen. Nur lesend
deploys branch-protection [--repo <owner/repo>]... [--exit-zero] [--json]   # ist der Standard-Branch im Repo jedes Projekts (oder im angegebenen --repo) geschützt? Klassischer Branch-Schutz und die Rulesets, die für ihn gelten (gh): geschützt oder nicht, Pull Request nötig, Status-Checks nötig, Force-Pushes und Löschen gesperrt. Ungeschützt ist ein Problem; ein geschützter Branch ohne nötigen Pull Request oder Check ist ein Hinweis, und was nur ein Admin lesen darf, heißt „unbekannt“ statt geraten. Ungeschützte zuerst; Exit 1 bei einem ungeschützten oder einem nicht lesbaren Repo (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen. Nur lesend: auf GitHub wird nichts geändert
deploys repo-hygiene [--repo <owner/name>]... [--json]   # im GitHub-Repo jedes Projekts (oder den --repo-Repos): ein README, eine LICENSE und eine SECURITY.md (öffentliche Repos), CODEOWNERS, eine Dependabot- oder Renovate-Konfiguration und eine .gitignore, gesucht im Wurzelverzeichnis, in .github/ und docs/. Archivierte Repos werden übersprungen; die Repos mit den meisten Lücken zuerst. Auch eine Karte in den Einstellungen der Mac-App unter Plattformen. Nur lesend
deploys org-hygiene [--org <name>]... [--json] [--min-score <n>]   # wie jede GitHub-Organisation der Projekte (oder die per --org) eingestellt ist: Zwei-Faktor-Anmeldung Pflicht (30 Punkte) und von jedem Mitglied genutzt (20), Basisrecht der Mitglieder read oder keins (20), höchstens 3 Inhaber (10), Mitglieder können keine öffentlichen Repositories anlegen (10), keine externen Mitarbeiter (10); eine Punktzahl der lesbaren Prüfungen (was nur Inhaber lesen dürfen, ist für andere „unbekannt“). Nur Zahlen, nie ein Name. Die iPhone-App bewertet genauso. Liest nur
deploys identity [whoami] [--file f] [--login l] [--teams list] [--json] | of <vercel user> | map   # wer du für deploy-center.json bist: GitHub-Login, Teams (gh api user/teams, eine Stunde gemerkt), die Rolle, die „roles“ vergibt (höchster Treffer; kein Treffer bei vorhandener roles-Zuordnung: viewer; Teams nicht lesbar: nur die Rolle des Logins selbst), „phoneUsers“ und „breakGlassTeams“ (die auch --force binden); of: der GitHub-Login hinter einem Vercel-Benutzernamen („identities“); map: ergänzt byGithub in Journalzeilen. Dieselben Regeln wie in der iPhone-App (ios/Tests/fixtures/identity). Nur lesend
deploys repo-access [--repo owner/name]... [--file f] [--json] [--exit-zero]   # Deploy-Keys (wie viele, älter als ein Jahr, mit Schreibrecht), die Hostnamen, an die Webhooks senden (solche, die nicht in „allowedWebhookHosts“ stehen, markiert), und die GitHub-Apps der Organisation; nur Zahlen und Hostnamen, nie ein Key-Titel, Pfad oder Geheimnis; nur für Admins sichtbare Listen sind „nicht bekannt“. Exit 1 bei einem nicht erlaubten Host oder einem Key, der schreibt. Nur lesend
deploys change-log [<project>] [--days 30] [--json]   # die Änderungen an Produktion eines Projekts (oder aller) aus dem Journal, neueste zuerst: Deploys, die live gingen oder scheiterten, Rollbacks und jedes --force, mit wer, warum und der Change-Klasse; Zählung je Art. Nur lesend. Dieselben Journal-Wörter wie der Change-Verlauf der iPhone-App (ios/App/ChangeLog.swift). DEPLOYS_CHANGE_LOG_NOW (Tests)
deploys freeze-breaches [--file deploy-center.json] [--days 90] [--json] [--exit-zero]   # Produktions-Deploys (live, rollback; keine Previews), die das Journal in einem Freeze von deploy-center.json zeigt (oberste Ebene: jedes Projekt der Datei; projects.<Name>: dieses; beide Enden zählen mit, in der tz des Freezes), ohne eine "forced"-Zeile desselben Projekts in den 6 Stunden davor: ein Deploy aus dem Dashboard des Anbieters, ein git push oder ein anderer Mac. Forced-Zeilen stehen getrennt als Notfall-Freigabe. Exit 1 bei einem Verstoß. Dieselben Regeln wie die iPhone-App (ios/Tests/fixtures/freeze-breaches). DEPLOYS_FREEZE_BREACHES_NOW (Tests)
deploys phone-setup-link [--provider vercel|render|github]... [--vercel-team <id>] [--github-org <org>]... [--team-repo <owner/name>]... [--label <text>] [--from-config] [--json] | check <link> [--json]   # ein deploycenter://setup-Link für die iPhone-App (Anbieter, Vercel-Team, GitHub-Organisationen, Repos mit deploy-center.json, ein Etikett), der nie einen Schlüssel enthält: ein Name oder Wert, der wie ein Schlüssel aussieht, ein unbekannter Name oder ein unpassender Wert lehnt den ganzen Link ab; check zeigt, was ein Link einträgt. --from-config: die hier eingeschalteten Anbieter und die Repos von deploys team. QR: qrencode -t ansiutf8 '<Link>'. Die Regeln der App stehen in ios/App/SetupLink.swift (dieselben Fälle); die App zeigt, was ein solcher Link einstellt, und fragt, bevor sie es übernimmt
deploys release-train [--file deploy-center.json] [--next 4] [--json]   # wann die nächsten Release-Züge aus deploy-center.json fahren ("releaseTrain": days, at, tz, projects; docs/TEAM.de.md); eine Abfahrt in einem Freeze auf oberster Ebene steht als ausgelassen da, mit Grund; zeigt nur, nichts startet von selbst. Dieselben Regeln wie die iPhone-App (ios/Tests/fixtures/release-train). DEPLOYS_RELEASE_TRAIN_NOW (Tests)
deploys actions-audit [--repo <owner/repo>]... [--exit-zero] [--json]   # riskante Muster in den GitHub-Actions-Workflows der Repos deiner Projekte (oder des angegebenen --repo; gh). Probleme: permissions: write-all, pull_request_target mit Checkout des Pull-Request-Codes (ein „Pwn-Request“) und Event-Text (Titel, Body, Branch-Name, Commit-Nachricht) direkt in einem run:-Skript. Warnungen: kein permissions:-Block, Actions von Dritten ohne Commit-SHA (actions/* und github/* bleiben draußen). Befunde bleiben in actions-audit-cache.json, solange eine Datei gleich bleibt. Die meisten Probleme zuerst; Exit 1 bei einem Problem (--exit-zero: trotzdem 0). Die Mac-App prüft es unter Einstellungen → Plattformen. Nur lesend
deploys ci-health [--days 14] [--repo <owner/repo>]... [--markdown] [--exit-zero] [--json]   # die GitHub-Actions-Workflows auf dem Standard-Branch der Repos deiner Projekte (oder des angegebenen --repo) in den letzten --days Tagen (gh, höchstens 300 Läufe): der Zustand jedes Workflows jetzt (sein letzter fertiger Lauf), wie lange er schon rot ist, der Anteil bestandener Läufe und wackelige Läufe (ein Fehlschlag, der später auf demselben Commit bestand). Rote zuerst; Exit 1, wenn einer gerade rot ist oder ein Repo sich nicht lesen ließ (--exit-zero: trotzdem 0). Die Befehlspalette kopiert es als Markdown. Nur lesend: nichts wird neu gestartet
deploys unreleased [--repo <owner/repo>]... [--min 1] [--markdown] [--json]   # wie viele Commits seit dem letzten Release (sonst dem neuesten Tag) auf dem Standard-Branch jedes Repos gelandet sind, seit wann, die neuesten davon und die Pull Requests darunter, die meisten zuerst (gh). Bei mehr als 250 Commits (GitHubs Grenze je Antwort) werden die neuesten 200 gelesen, die Pull Requests darunter sind dann ein Mindestwert („at least“). --min lässt Repos mit weniger Commits weg; ein Repo ohne Release und Tag ist „nie veröffentlicht“. Die Befehlspalette kopiert es als Markdown. Nur lesend: nichts wird getaggt
deploys forecast [--warn 80] [--json]   # die Build-Kosten dieses Monats bisher, hochgerechnet bis Monatsende (eine Schätzung: Vercel-Abrechnung, auf die Deploys des Journals verteilt; Renders Build-Minuten zählen nur mit `deploys price set render`), mit Warnung nahe am `budget`-Limit; Exit 1 bei Überschreitung
deploys clients [list] | set <client> [--markup <percent>] [--included <n>] [--contact <mail>] [--lang <xx>] | remove <client> | invoice|quota|time [--month YYYY-MM] | report|mail <client> [--month YYYY-MM] | notes <client>   # je Kunde (Kostenstelle): Vercel-Kosten mit deinem Aufschlag, Deploys gegen die vereinbarte Zahl (Exit 1: darüber), ein Monatsbericht, Zeiteinträge für Toggl oder Harvest, ein Mail-Entwurf, Release-Notes in seiner Sprache ([SAVINGS.de.md](SAVINGS.de.md#kunden-einer-agentur))
deploys cost-centers [--by cost|deploys] [--days 30|--month YYYY-MM] [--json|--csv] | set <project> <center> | remove <project> | list   # Vercels Build-Kosten je Kostenstelle (cost-centers.json: ein genauer Name oder ein Präfix mit *), mit dem Anteil jeder Kostenstelle in Prozent; --by deploys teilt stattdessen nach den Deploys im Journal (Render, ohne Preis). Eine Zelle, die mit = + - @ beginnt, wird in der CSV entschärft
deploys cost-per-pr [--days 30] [--project <p>] [--top 10] [--by-author] [--json]   # die Build-Minuten hinter jedem Pull Request, die teuersten zuerst: ein Start, der seine Pull Requests im Journal nennt (`deploys shipped`), verteilt seine Build-Sekunden (auch fehlgeschlagene) gleich auf sie, bepreist mit deinem Preis einer Build-Minute (`deploys price`, DEPLOYS_<P>_USD_PER_MIN), wo einer gesetzt ist; die Summe, der Wert je Pull Request und die Builds ohne. Die Mac-App zeigt die fünf teuersten im Kosten-Fenster. Nur lesend; `--by-author` fragt GitHub, wer jeden geschrieben hat, und zählt Agenten und Menschen getrennt
deploys cost-per-pr --pr <n> [--days 30] [--project <p>] [--json]   # ein Pull Request, Build für Build: wann, welches Projekt, wie lange, mit wie vielen Pull Requests geteilt, fehlgeschlagen oder nicht
deploys preview-cost [--project <p>] [--json]         # was die Previews gekostet haben, seit jedes Projekt zuletzt in Produktion ging: Previews, Build-Minuten und mit gesetztem Preis Dollar, aus dem Journal; fehlgeschlagene Previews sind von anderen Fehlschlägen nicht zu unterscheiden und fehlen; liest nur
deploys claude-report [--yesterday] [--json] [--push] [--offline]   # ein Tag Claude Code: Tokens und geschätzte Kosten je Modell, die von den Sitzungen verlinkten Pull Requests und wie viele gemergt sind (gh; nicht mit --offline), fehlgeschlagene Builds, wie lange Sitzungen auf dich gewartet haben, und die 3 größten Verschwender mit Hinweisen; --push schickt die Zeile über deploys notify. Auch in deploys morning (gestern) und deploys digest. Nur lesend ([CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md))
deploys claude-quality [--days 30] [--repo <owner/name>]... [--prs] [--json]   # die Pull Requests von Claude-Code-Sitzungen (claude/-Branches in den Repos von `deploys sessions`) nach Modell (die Co-Authored-By-Zeile) und Art der Aufgabe (aus dem Titel): gemergt, roter Build nach dem Merge, zurückgedreht, Autofix nötig, Nachbesserungen ([CLAUDE-CODE.de.md](CLAUDE-CODE.de.md)). Nur lesend
deploys claude-usage [--today|--days 7] [--project <p>] [--session <id>] [--top 10] [--json]   # die Tokens (Eingabe, Ausgabe, Cache schreiben und lesen) der Claude-Code-Sitzungen auf diesem Mac je Modell, Projekt, Tag und Sitzung aus ihren Verläufen, mit Schätzung zu API-Listenpreisen (eigene Preise: claude-prices.json). Die Mac-App zeigt auf Wunsch die Tagessumme in der Menüleiste. Nur lesend, kein Nachrichtentext ([CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md))
deploys model-check [--days 1] [--all] [--json] | rule [--json]   # die Claude-Code-Sitzungen, deren Modell nach deiner Regel nicht zur Aufgabe passt (Haiku für Kleinkram, Sonnet für normale Umsetzung, Opus für Architektur und schwere oder wiederholte Fehler): Opus zum Nachschlagen, Haiku, das viele Dateien ändert. Nach Wörtern der ersten Nachricht, geänderten Dateien, Antworten und fehlgeschlagenen Tool-Aufrufen; die Regel in model-rule.json. Nur ein Hinweis mit Vorschlag: Nichts wird umgestellt ([CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md))
deploys long-sessions [--days 2] [--all] [--json] | limits [--json]   # Claude-Code-Sitzungen, die zu lang wurden (Kontext, Tokens, Antworten, Nachrichten, Komprimierungen) oder mehrere Aufgaben haben (Branches, Pull Requests, lange Nachricht nach einer Pause), mit dem Hinweis „archivieren, neu starten“; Grenzen in long-sessions.json. Nur ein Hinweis ([CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md))
deploys fail-cost [--days 30] [--project <p>] [--top 10] [--json]   # die Build-Minuten und Kosten der fehlgeschlagenen Builds je Projekt, die meisten zuerst, und ihr Anteil an allen Build-Minuten (aus dem Journal; bepreist mit `deploys price` oder DEPLOYS_<P>_USD_PER_MIN, wo einer gesetzt ist; nur lesend)
deploys pr-size [--days 30] [--project <p>] [--top 5] [--json]   # die Pull Requests aus den Builds im Journal, nach Größe (Zeilen hinzugefügt und gelöscht, von GitHub; S unter 50, M unter 400, L unter 1000, XL darüber), mit dem Anteil fehlgeschlagener Builds je Größe; die mittlere Größe je Repo und die größten. Größen gemergter PRs bleiben in pr-size-cache.json. Auch eine Karte im Kosten-Fenster der Mac-App. Nur lesend
deploys more [<command>] [--json]   # die Zusatzbefehle aus lib/x-*.sh, je eine Zeile; mit einem Namen dessen Aufruf ([EXTRAS.de.md](EXTRAS.de.md))
deploys tips [--all] [--json]           # je Aufruf ein Hinweis auf etwas, das dieser Mac noch nie benutzt hat (aus den Einstellungsdateien und dem Journal); jeder kommt einmal, bevor einer wiederkommt
deploys env-diff <project> [--json]   # Variablen-NAMEN, die es in Produktion, aber nicht in der Vorschau gibt, und umgekehrt (Vercel; Werte werden nie in die Ausgabe gelesen). Exit 1, wenn sie sich unterscheiden; Hosts ohne Trennung in Vorschau und Produktion sagen das
deploys env-diff <project> --cached [--json]   # dasselbe aus den Namen der letzten 15 Minuten (env-diff-cache.json, nur Namen), immer Exit 0 (das liest die App)
deploys traffic <project>   # Seitenaufrufe seit dem Live-Deploy und in der gleich langen Zeit davor (Vercel Web Analytics, vercel metrics); nur lesend
deploys attack-mode <project> on [--hours <n>]|off [--yes] | status [--json]   # Vercels Attack Challenge Mode für einige Stunden (Standard 1; Besucher bekommen eine Challenge-Seite) oder aus; fragt vorher
deploys ci-rerun <project> [--yes]   # die fehlgeschlagenen Jobs des neuesten gescheiterten GitHub-Actions-Laufs auf dem Branch des Projekts neu starten (gh run rerun --failed); fragt vorher
deploys render-scale <service> <instances> [--yes]   # wie viele Instanzen ein Render-Dienst laufen lässt (je Instanz berechnet; ohne Wirkung, solange Autoscaling an ist); fragt vorher
deploys render-cost [--json]                          # was die laufenden Render-Instanzen im Monat und bisher in diesem Monat kosten: Instanztyp × Anzahl × Zeit, mit datierter Preistabelle (eine Schätzung, keine Rechnung; Cron-Jobs, Datenbanken, Disks, Traffic fehlen); eigene Preise: DEPLOYS_RENDER_PRICES=<datei>; liest nur
deploys render-job <service> "<command>" [--yes]   # einen einmaligen Job auf einem Render-Dienst starten (Render berechnet ihn); fragt vorher
deploys crons [<project>...] [--json]   # Vercel-Cron-Jobs (Pfad, Zeitplan, abgeschaltet oder nicht; abgeschaltet werden sie bei Vercel) und Render-Cron-Jobs mit ihrem letzten Lauf der letzten 30 Tage (Exit 1, wenn er fehlschlug); nur lesend
deploys render-expiry [--days <n>] [--json]   # deine kostenlosen Render-Postgres-Datenbanken mit der Restzeit bis zum Ablauf (14 Tage danach gelöscht); ohne Datum „unbekannt“; Exit 1 ab 7 Tagen vorher
deploys render-failures [<service>...] [--days <n>] [--json]   # was bei Render in den letzten 7 Tagen abgestürzt ist (Zeit und Grund), gesperrte Dienste und verbrauchte Build-Minuten; eine Ursache, die Render nicht nennt, ist „nicht bekannt“
deploys render-maintenance [--json]   # Wartungen, die Render für deine Dienste und Datenbanken plant oder gerade durchführt
deploys comments <project> [--branch <name>]   # die offenen Vercel-Vorschaukommentare eines Projekts (vercel comments), zum Lesen vor dem Ausliefern; nur lesend
deploys retention [<project>...] [--json]   # wie lange Vercel die Deployments jedes Projekts aufhebt, je Art (Retention-Einstellungen); nur lesend, geändert wird bei Vercel
deploys purge <project> [--type cdn|data] [--yes]   # CDN- und Data-Cache eines Vercel-Projekts ohne Deploy leeren (vercel cache purge); fragt vorher
deploys maintenance <service> [on|off] [--url <page>] [--yes]   # Renders Wartungsmodus eines Web-Dienstes: zeigt ihn oder schaltet ihn (fragt vorher; --url: eigene Seite)
deploys vercel-budget [<project>] [--set <dollars>] [--yes]   # Budget und Ausgaben aus Vercels Spend Management, Team oder Projekt (vercel billing budgets); --set ändert nur den Betrag und fragt vorher (--yes ohne Terminal)
deploys vercel-deployments [--json]   # Vercel-Deployments der letzten 24 Stunden (alle Seiten, ungefähr) neben dem dokumentierten Tageslimit des Tarifs; ohne bekannten Tarif nur die Zahl
deploys env pull <project> [--target production|preview] [--out <file>] [--force]   # die Umgebungsvariablen des Projekts in eine .env-Datei, die nur du lesen kannst (0600), Standard .env.<project>.<target>; gibt Namen aus, nie einen Wert; sensible Werte gibt der Host nicht zurück; warnt, wenn git die Datei committen würde. Vercel und Render
deploys env push <project> <file> --target production|preview [--yes]   # zeigt, was es anlegen und setzen würde; erst mit --yes setzt es das beim Host (nichts wird gelöscht, kein Build startet). Variablen, die eine andere Umgebung mitnutzt oder die nur für einen Git-Branch gelten, bleiben unberührt. Vercel
deploys prune <project> [--older-than 90d] [--keep 20] [--max 100] [--yes]   # alte Preview-Deployments löschen: älter als --older-than und nicht unter den neuesten --keep; listet nur, gelöscht (endgültig) wird erst mit --yes, die ältesten zuerst, höchstens --max je Lauf. Nie Production, nie ein noch bauendes, nie eines, auf das ein Alias eines Branches oder eine eigene Domain zeigt. Vercel, Netlify, Cloudflare Pages
deploys env-age [<project>...] [--days 180] [--all] [--json]   # Umgebungsvariablen-NAMEN, die seit --days (180) Tagen oder länger nicht geändert wurden, je Projekt, älteste zuerst, von den Hosts, die sagen, wann eine Variable zuletzt geändert wurde (Vercel); Variablen, die der Host selbst setzt, fehlen; --all listet jede Variable mit ihrem Alter. Produktionsvariablen, die nach dem Live-Deploy geändert wurden, werden auch genannt (sie brauchen einen Deploy, um die Seite zu erreichen). Eine Erinnerung, Schlüssel zu erneuern; Werte werden nie gelesen. Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Schlüssel zum Erneuern“. Nur lesend
deploys env-diff warn on|off|status     # aus, bis du es einschaltest: deploys preview und deploys plan (und die App am Projekt) nennen vor einem Deploy jedes Projekt, dessen Variablennamen in Produktion und Vorschau sich unterscheiden; nie ein Wert, nie ein Stopp (auch deploys jobs env-diff on)
deploys env-check <project> [--json]   # Namen, die der wartende Code liest (process.env.X, os.environ, os.Getenv, env::var, getenv …) und die Produktion nicht hat; nur Namen, Exit 1 als Tor, 3, wenn nicht jede Datei durchsucht werden konnte (Vercel, Render)
deploys env <project> list [--json]      # die Namen der Umgebungsvariablen eines Projekts und wo jede gilt; nie ein Wert (Vercel, Render, Netlify, Coolify, DigitalOcean)
deploys env <project> diff .env.example   # Namen aus dieser Datei, die in Produktion fehlen (Exit 1), und Namen, die nur der Host hat; ohne Datei: Produktion gegen Vorschau, wie env-diff
deploys env my-project set API_URL --target preview < value.txt   # der Wert kommt von stdin, nie von der Befehlszeile; fragt vorher (ohne Terminal --yes). --target production|preview|development, mehrfach; Standard production
deploys env my-project rm OLD_KEY         # fragt vorher; ohne --target wird der Name überall entfernt. set und rm starten keinen Deploy: die Änderung zählt ab dem nächsten. DigitalOcean: nur list und diff, eine Änderung über die API startet dort ein Deployment
deploys group list [--graph] | add <name> <p>... | remove <name> | run <name> [--preview] [--yes]   # deine eigenen geordneten Gruppen (groups.json im Konfigordner): `run` deployt ein Mitglied nach dem anderen, wartet, bis jedes live ist, und stoppt beim ersten Fehler. Ohne --yes fragt es im Terminal und zeigt sonst nur die Reihenfolge. Team-Gruppen: `deploys deploy group:<name>`
deploys prepare on [HH:MM] [--weekdays] [--when-green] [--no-freeze] [--yes] [--only <p>]... [--exclude <p>]... [--platform <p>] [--max <n>] | off | status | show | run   # ein Morgenjob mit Bedingungen: Er prüft seine Bedingungen (CI grün, kein gesperrtes Deploy-Fenster), speichert, was live ginge (`prepare show`), und startet NICHTS, außer --yes steht im Eintrag; dann führt er `deploy-changed --yes` aus. Er benutzt nie --force durch ein gesperrtes Fenster
deploys creds [--max-age 90] [--json]   # je Plattform: woher der Schlüssel kommt (Umgebung, Schlüsselbund, Login), ob der Host ihn annimmt (dort gefragt; `state`: ok, missing, rejected, unreachable, incomplete), wie alt ein Schlüsselbund-Schlüssel ist. Nur lesend; zeigt nie einen Schlüssel.
deploys keys [age] [--json]             # je eingeschalteter Plattform: woher ihr Schlüssel kommt (Umgebung, Schlüsselbund, Login der Plattform, fehlt) und wie alt ein Schlüssel im Schlüsselbund ist; ohne Netz, nie ein Wert (ob er angenommen wird: creds)
deploys keys review [--every 90] [--max-age 90] [--json] [--exit-zero]   # die Zugriffsprüfung: diese Liste, wann und von wem sie zuletzt bestätigt wurde, was sich seitdem geändert hat; Exit 1, wenn eine Prüfung fällig ist (nie bestätigt oder vor --every Tagen) oder ein Schlüssel älter als --max-age ist
deploys keys confirm --yes [--note "..."]   # festhalten, dass die Liste angesehen wurde und stimmt: wer, wann, welche Schlüssel wie alt, in access-review.json (0600, die letzten 50) und als Notiz im Journal. Die iPhone-App hat dieselbe Regel
deploys key-store [--json]              # wo Schlüssel liegen, und die Namen der in Dateien abgelegten (zum Entfernen die Datei löschen). Ohne macOS-Schlüsselbund legt DEPLOYS_KEY_STORE=file deploys <host> set-key einen Schlüssel in eine Datei, die nur du lesen kannst
deploys profile [list] [--json]         # ein zweiter Satz Konten, Schlüssel, Regeln und Verlauf: deploys profile create work, dann DEPLOYS_PROFILE=work deploys ...; der Beobachtermodus der Hauptkonfiguration gilt in jedem, geplante Jobs laufen nur für die Hauptkonfiguration
deploys doctor --text                   # eine Zeile je Prüfung (ok oder das Problem), mit der Lösung; auch die Einstellungsdateien, wie die Erweiterung `lint` sie prüft, und das Alter der neuesten Journal-Sicherung
deploys doctor --fix [--yes] [--json]   # was bei jedem Problem zu tun ist, als Befehle zum Selbsttippen; zeigt nur an (Sperrdateien, die ein abgestürzter Lauf im Einstellungsordner ließ und die älter als eine Stunde sind, werden mit dem `rm`-Befehl genannt, nie entfernt). --yes führt die zwei harmlosen Arten aus: `chmod go-w` im Einstellungsordner und `hooks install` in dem gemerkten Repo, in dem du stehst
deploys demo [list|changed|why] [--json]   # die alltäglichen Befehle mit ausgedachten Projekten: ein Blick ohne Konto; fragt niemanden und kann nichts starten
deploys init [<folder>] [--json]        # ein Repo vorbereiten: was von deploy-center.json und der AGENTS.md-Regel fehlt, und der Befehl, der es anlegt; schreibt selbst nichts
deploys init config [<folder>] | agents   # der Text der beiden Dateien auf stdout
deploys setup [--offline] [--json]      # eine Checkliste für den Anfang in sieben Schritten: Werkzeuge, eine Plattform, Auto-Deploy aus, der Wächter, ein Deploy von Hand und (dir überlassen) ein Deploy-Fenster und ein täglicher Deploy; jeder offene Schritt mit dem Befehl dafür. Nur lesend; Einstellungen → Hilfe zeigt dasselbe
deploys morning [--hours 24] [--json] [--no-notify] [--no-file] [--offline] [--speak]   # über Nacht: was deployt wurde, gescheitert ist, gemergt wurde (deploys prs), an Autofix ging und noch wartet, wer heute Bereitschaft hat, die offenen Ansprüche (claim), der neueste Codex-Bug-Scan (deploys codex) und offene Autofix-PRs, deren Projekt wieder grün ist (deploys autofix-stale); schreibt ~/.config/deploys/morning/<Datum>.txt (die neuesten 30 bleiben) und schickt eine Mitteilung (auch an DEPLOYS_NOTIFY_CMD). Startet nichts
deploys morning schedule on [08:00] | off | status [--json]   # dasselbe jeden Morgen (launchd; aus, bis du es einschaltest)
deploys evening [--hours N] [--json] [--no-notify] [--no-file] [--offline]   # der Tag seit lokaler Mitternacht: gemergte PRs je GitHub-Besitzer (deploys merges, lokaler Tag; offline: die von deploys prs gemergten), live gegangen, fehlgeschlagen, von Autofix behoben (sein Fix-PR gemergt), noch offen (deploys prs); schreibt ~/.config/deploys/evening/<date>.json und .txt (30 Tage bleiben) und sendet eine Benachrichtigung. Startet nichts
deploys evening last [--json]   # der neueste gespeicherte Abendbericht (das zeigt die App)
deploys evening schedule on [20:00] | off | status [--json]   # dasselbe jeden Abend zu dieser Zeit (launchd; aus, bis du es einschaltest; auch deploys jobs evening on)
deploys codex [--only <repo>] [--full] [--dry-run] [--json] [--no-notify]   # OpenAI Codex (codex exec, schreibgeschützte Sandbox) liest die Commits, die seit seinem letzten Scan (beim ersten Mal der ganze Baum) auf dem Standard-Branch jedes Repos von deploys repos gelandet sind, und listet Bugs: Schwere, Datei, Zeile, was schiefgeht. Läuft auf einem temporären Worktree, nie in deinem Checkout; schreibt ~/.config/deploys/codex/<Datum>-<Uhrzeit>.json und schickt eine Mitteilung. Behebt, merged und deployt nichts. Braucht die einmal angemeldete Codex-CLI; Exit 3 ohne sie
deploys codex open [--json]           # alle noch offenen Codex-Funde über alle Prüfungen (ein gemergter Fix-PR oder „kein Bug“ erledigt einen)
deploys codex mark <id>[,<id>] not-a-bug|accepted|open|later <YYYY-MM-DD> [--why <text>]   # dein Urteil zu Funden (IDs: deploys codex open); open nimmt es zurück
deploys codex note <id> [<text>]   # ein Hinweis, den Claude zum Fund bekommt; ohne Text wird er entfernt
deploys codex explain <id> [de|en] | ask <id> <question> | code <id> | blame <id> | issue <id>   # der Fund in einfachen Worten, eine Frage dazu, der Code, der Commit dahinter, ein Text für ein Issue (nichts wird gesendet)
deploys codex similar <id>   # Codex sucht den gleichen Fehler in allen Repos; Treffer kommen in die Liste
deploys codex rules <repo> | semgrep <repo> [--save]   # Regeln für CLAUDE.md oder Semgrep-Regeln aus den dort behobenen Fehlern
deploys codex pr <owner/repo> <number> | diff <PR URL> | revert <PR URL> --yes   # Codex liest einen offenen Pull Request; was ein Fix geändert hat; ein Pull Request, der einen gemergten Fix zurücknimmt
deploys codex stats [--json]   # gefunden und erledigt pro Tag, Trefferquote, Zeit bis zum Merge, Dateien mit den meisten Fehlern
deploys codex settings [--json] | set model|effort|skip|secondOpinion|review|standIn|proof|parallel <value> [--repo <name>]   # wie Prüfung und Fixes arbeiten; model, effort und skip auch je Repo
deploys codex night on [HH:MM] | off | status   # Prüfung, Zweitmeinung, Fixes und Gegenprüfung jede Nacht; deployt nichts
deploys leaks [<owner/repo>] [--all] [--json] | mark <owner/repo> <rule> <file> replaced|no-key|open   # die Secrets der Sicherheitsprüfung: noch im Code, gleicher Schlüssel in anderen Repos, ersetzt (nie ein Wert)
deploys codex last [--json] [--repo <name>] [--severity high|medium|low]   # der neueste Bug-Scan, jeder Fund nummeriert (n), auf ein Repo oder eine Schwere eingegrenzt (die Nummern bleiben); deploys morning zeigt ihn in einer Zeile
deploys codex fix <n> [--preview]     # Fund <n> des neuesten Scans an Autofix wie ein fehlgeschlagener Build, mit dessen Engine (local: Claude auf diesem Mac; cloud: die Routine; siehe AUTOFIX.de.md): Claude prüft ihn und öffnet einen Fix-PR auf claude/autofix-<repo>-<sha7>-codex<n>. Nur GitHub-Repos; Exit 5, wenn die Cloud-Engine keine Routine hat. --preview zeigt den maskierten Text und sendet nichts
deploys codex fix-all [--only <repo>] [--auto] | status [--json] | stop | auto on|off   # prüft die neuen Commits, dann arbeitet Claude auf diesem Mac alle offenen Funde im Hintergrund ab: ein Repo nach dem anderen, ein Fix-PR je Repo. Jeder Fund endet als behoben (erledigt, sobald der PR gemergt ist), kein Bug (erledigt, mit Begründung) oder übersprungen (bleibt offen). `auto on` macht das nach jeder geplanten Prüfung (aus, bis du es einschaltest; nur neue Funde, wie `--auto`). Merged und deployt selbst nichts; wartet, solange der Mac überlastet ist
deploys codex schedule on [06:00] | off | status [--json]   # der Bug-Scan jeden Tag zu dieser Zeit (launchd; aus, bis du es einschaltest; wartet, solange die Lastwache zurücktritt)
deploys dispatch [list|tick|status|set|schedule]   # die Ideenlisten und Backlogs deiner Repos (IDEEN*.md, IDEAS*.md, BACKLOG*.md, TODO*.md, ROADMAP*.md, oberste Ebene und docs/, gelesen vom Standard-Branch von origin) als eine Warteschlange; `tick --yes` (oder `schedule on`, alle 10 Minuten) startet gebündelte Claude-Sitzungen, je 1 bis 3 Einträge eines Repos, so viele wie Platz ist: auf diesem Mac nur, was ihn braucht (Xcode, ein Simulator, Swift, eine Mac-App, eine lokale Datenbank) und nur solange die Lastwache grün ist (`set localMax`, Standard 2); alles andere in der Cloud verteilt auf deine gespeicherten Claude-Konten nach dem Kontingent, das jedes noch frei hat, oder über eine Routine von `deploys tasks` (`set cloudMax`, Standard 25, höchstens 99). Was in einer Liste oben steht, geht zuerst hinaus. Ausgelassen werden Einträge, deren Marke `[dc-task:<id>]` auf main steht oder für die ein offener Pull Request existiert, und jede Zeile, die die Liste selbst erledigt oder verworfen nennt (`[x]`, `1. [x]`, ✅, ~~durchgestrichen~~, `[erledigt: …]`, `[verworfen]`, `– erledigt` am Ende, ein Abschnitt „Erledigt“ oder „Done“, eine Datei `…archiv….md`). Ein Eintrag geht ganz hinaus, mit den darunter eingerückten Zeilen und offenen Unterpunkten; die Repos wechseln sich ab. Eine lokale Sitzung, die mit Fehler oder ohne Commit endet, gilt als gescheitert: du bekommst das Log genannt, und ihre Einträge gehen nach einer Stunde erneut hinaus. `status` zeigt auch, was diesen Sitzungen verweigert wurde, mit der Zeile für `localTools` in dispatch.json. Ist kein Platz frei, endet ein Tick, ohne die Backlogs zu lesen. Ein Versand ohne klare Antwort wird `ttlHours` lang nicht wiederholt. Eine Cloud-Sitzung gibt ihren Platz frei, sobald ihre Einträge in einem Pull Request oder auf main sind; `--dry-run` zeigt, was starten würde. DEPLOYS_DISPATCH_FIRE, DEPLOYS_DISPATCH_CLAUDE und DEPLOYS_DISPATCH_NOFETCH (Tests)
deploys dispatch start --repo acme/shop --yes "Footer reparieren" "Sitemap ergänzen"   # eigene Aufgaben sofort als Cloud-Sitzungen (`-` liest eine pro Zeile von stdin; `--sessions 1`-`10`, sonst höchstens 3; `--model haiku|sonnet|opus`), jede auf dem gespeicherten Claude-Konto mit den wenigsten vergebenen Sitzungen für sein freies Kontingent. Was keinen Platz findet, wartet und startet mit dem nächsten Lauf, vor dem Backlog: `dispatch waiting`, `dispatch drop <id>`. `dispatch accounts` zeigt Verbrauch, neues Kontingent und Sitzungen je Konto. Mit `dispatch approve` (einmal, im Terminal) beantwortest du die Frage von Claude, ob es im Startordner arbeiten darf; dort liegen keine Projektdateien. In der App: Alle Sitzungen > Aufgaben verteilen. DEPLOYS_DISPATCH_CLI und DEPLOYS_DISPATCH_ACCOUNTS (Tests)
deploys dispatch show session_0123   # was eine Cloud-Sitzung zu tun hat und ihre Pull-Requests, von GitHub gelesen (ohne Anmeldung bei claude.ai)
deploys dispatch plan tasks.md [--repo acme/shop] [--out briefs]   # eine Liste von Aufgaben (Datei, - für stdin, oder --task "Text") als 1 bis 3 Bündel verwandter Aufgaben, je mit vorgeschlagenem Modell (haiku: Kleinkram, sonnet: Umsetzung, opus: Architektur oder ein schwerer Fehler) und fertigem Session-Brief: [dc-task:<id>]-Marker, auf origin/main aufsetzen, volle Typprüfung vor jedem Push, Branch pushen und Pull Request öffnen, die Checkliste jeder Art. Startet nichts; --bundles 1|2|3, --json
deploys tasks [list|blocks|templates|template add|presets|add|export|import|remove|enable|disable|run|tick|schedule|save|routine|set-token|forget-token|accounts|repos|prompt|status]   # deine eigenen Prompts, an eine Claude-Code-Routine für gewählte Repos geschickt, einmal, stündlich, täglich oder wöchentlich (~/.config/deploys/tasks.json), an die Routine des Claude-Kontos, das gerade angemeldet ist; nichts geht ohne --yes oder `deploys tasks schedule on` raus. `tasks templates` listet fertige Bausteine (Abhängigkeits-Updates, flackernde Tests, Doku, Changelog, Sicherheit …), `tasks template add <id>… | --all` kopiert sie als eigene Bausteine hinein; `tasks presets` und `tasks add <repo> --preset <id>` machen aus einem fertigen Satz eine Aufgabe (Wartung, Qualität, Release-Vorbereitung, Härtung); `tasks export <task>` und `tasks import <file>|-` teilen eine mit jemandem (kein Konto, keine Routine, kein Token; sie kommt ausgeschaltet an). DEPLOYS_TASKS_TOKEN, DEPLOYS_TASKS_PER_DAY und DEPLOYS_TASKS_PER_TASK (keine Obergrenze, solange nicht gesetzt), DEPLOYS_TASKS_LATE (360 Minuten), DEPLOYS_TASKS_ACCOUNT und DEPLOYS_TASKS_CLOCK (Tests) ([TASKS.de.md](TASKS.de.md))
deploys digest [--days 7 | --since <date>] [--json] [--no-savings]   # die letzte Woche aus dem Journal: Deploys, Fehler, Rollbacks, aktivster Tag, wer sie gestartet hat, die Freigaben des Teams (freigegeben, von wem, erzwungen, angefragt), Projekte und die Ersparnis aus `ledger` (eine Schätzung; --no-savings lässt sie weg, sie braucht das Netz)
deploys oncall set team-web [--from 2026-12-14]   # wer ab dem Tag Bereitschaft hat; `oncall rota a,b,c [--weeks 8]` je eine Woche ab diesem Montag; `oncall` / `oncall list` [--json]; der Digest nennt die Bereitschaft
deploys oncall swap 2026-12-24 sam       # ein Tag mit jemand anderem, die Rota bleibt (`swap 2026-12-24 --undo`); oncall, list, der Digest und failing nennen es an dem Tag
deploys oncall at 2026-12-24 [--json]    # wer an dem Tag Bereitschaft hat, vergangen oder kommend (ein Tausch zählt)
deploys oncall clear                     # die ganze Bereitschaft löschen; die alte bleibt in oncall.json.bak
deploys phone-feed [--refresh|--refresh-all] [--part <name>] [--json] | status [--json]   # was die iPhone-App nicht selbst lesen kann, als ein versioniertes JSON-Dokument, das die Mac-App weitergibt: Deploys heute und fehlgeschlagen, Deploys je Tag über 14 Tage, Build-Minuten und Kosten von 7 Tagen, das Deploy-Fenster (jetzt zu, warum, und wann es als Nächstes auf- oder zugeht), wer Bereitschaft hat, mit einem Ziel aus `deploys slo set` wie jedes Projekt dagegen steht (die schlechtesten 20, 30 Tage), der Beobachtermodus (an, und ob aus DEPLOYS_READONLY, `deploys readonly on` oder der Beobachterliste des Teams); mit --refresh auch Budget (und die Projekt- und Team-Linien, die knapp oder darüber sind), Ersparnis, Domain- und Zertifikatsablauf, die eigenen Domains, deren DNS nicht auf ihren Anbieter zeigt, die Zahl der Claude-Sessions und wie viele hinzugefügte Zeilen jedes wartenden Projekts wie ein Geheimnis aussehen (nur Zahl und Dateinamen) (zwischen zwei Abrufen gemerkt, null wenn unbekannt; `--part <name>` liest einen Teil neu, `status` sagt, wie alt jeder Teil ist und wie groß der Feed). Nur Zahlen und Daten: kein Schlüssel, kein Env-Wert, kein Commit-Text. DEPLOYS_PHONE_FEED_NOW und DEPLOYS_PHONE_FEED_SELF (Tests)
deploys remote verbs|exec [--dry-run]|fingerprint|pair <device> --name <n> --fingerprint <fp>|devices|unpair <device>|classes [set <class> on|off]|journal [--last N] [--json]   # was die iPhone-App diesen Mac tun lassen darf (docs/REMOTE.de.md): ein signierter Befehl auf stdin wird geprüft (Signatur, Zeit, seq, ID, Klasse, Verb, Argumente, bei live Pin plus Fenster und Geheimnisse) und wird zu einem festen `deploys`-argv; Klassen read, session, ops und panic standardmäßig an, die anderen (live, shell, screen, control, mac, power, files) aus; nie `speed set deploy on` oder `autoship on`, ein freier Befehl nur über die Klasse shell. DEPLOYS_REMOTE_NOW, DEPLOYS_REMOTE_SELF und DEPLOYS_REMOTE_SHELL_TIMEOUT (Tests)
deploys mac apps|open|front|quit <app>|volume|brightness <0-100>|dnd on|off|awake on|off|status|lock|sleep|restart|shutdown --yes   # feste Aktionen auf diesem Mac, um die das iPhone über deploys remote bittet (Klassen mac, power)
deploys digest --by-owner [--days 7] [--json] [--min-group 5]   # dasselbe je Besitzer aus owners.json: Deploys, Fehler und Projekte, „kein Besitzer“ zuletzt; mit --min-group (oder DEPLOYS_MIN_GROUP) zeigen Besitzer unter dieser Zahl nur die Summen, keine Ansicht je Person
deploys owners set shop team-web        # wer sich um ein Projekt kümmert (freier Text; ein Name, platform:name oder ein Präfix wie shop-*); `deploys owners` zeigt jedes gesehene Projekt mit Besitzer, `owners remove <p>`
deploys deputies set team-web sam --until 2027-01-03   # wer ein Besitzer vertritt, solange er weg ist (auch --from); `deploys deputies` zeigt sie, `deputies who <p>` nennt, wen man heute fragt, `deputies remove <owner>`, `deputies prune` entfernt die abgelaufenen
deploys mcp-policy set writes preview        # die Regeldatei des MCP-Servers für jeden Client (writes off|preview|on, projects a,b, max-deploys, max-per-hour); sie engt nur ein, was die Umgebung des Clients erlaubt; `mcp-policy` zeigt sie, `mcp-policy clear [<rule>]`
deploys preview <project> [--json]   # was ein Produktions-Deploy tun würde: Commits, Dateien, Risiko, Regel, Deploy-Fenster, Budget, deine Checkliste, Urteil (`unknown`, wenn die Commits oder Regeln nicht gelesen werden konnten). Startet nichts
deploys timeline [--days 3 | --since <date>] [--project <name>] [--limit 50] [--platform <p>] [--tz <zone>] [--json]   # was geschah, der neueste Tag zuerst: Deploys, Fehler, Rollbacks, erzwungene Starts, Regel-Treffer und (nur aus der CLI) Guard, Ausnahmen, Autofix-Übergaben und Einstellungsänderungen (aus Journal und events.jsonl; UTC, oder --tz für den Text; nur lesend)
deploys timeline --cost                 # mit geschätzten Kosten je Deploy: ein Build mit seiner Dauer im Journal zu deinem Minutenpreis (deploys price), sonst die Vercel-Ausgaben dieses Monats auf seine Deploys verteilt (der Anteil von `forecast`); eine Summe am Ende
deploys recovery [--days 30] [--project <name>] [--json]   # wie lange ein Fehler bis zum nächsten Deploy dieses Projekts dauerte; ein Ausfall ohne späteren Deploy ist „offen“
deploys health [--days 30] [--project <name>] [--no-ci] [--json]   # 0–100 je Projekt, das schlechteste zuerst (Formel unten); CI wird von GitHub/GitLab gelesen, --no-ci bleibt offline
deploys sessions [--hours 6] [--repo <owner/name>] [--json]   # Claude-Code-Cloud-Sitzungen auf GitHub: merged (ein Platz ist frei), closed, open, waiting (Pull Request seit `wait` Min offen), stuck (seit `idle` Min keine Änderung), pushed (Branch ohne Pull Request), orphaned (ein Branch, der nie einen Pull Request hatte und seit `orphan` Std. keinen Commit, auch älter als das Fenster); jede Zeile mit lastActivity und local (eine Sitzung auf diesem Mac hat den Branch ausgecheckt; die übrigen laufen nur in der Cloud, summary.cloudOnly); nur lesend
deploys sessions add|remove <owner/name> | repos | set prefix|wait|idle|hours|orphan <value>   # die beobachteten Repos und Einstellungen, in sessions.json im Konfigordner (Präfix claude/, wait 3, idle 20, hours 6, orphan 24)
deploys prs [--json] | run --yes [--dry-run] | schedule on|off | set <key> <value>   # deine offenen PRs in jedem Repo: Konflikte lösen, grüne mergen (docs/PRS.md)
deploys outages [--days 30] [--project <name>] [--limit 20] [--open] [--csv] [--json]   # jeder Ausfall (erster Fehler bis zum nächsten Deploy dieses Projekts) mit Beginn, Ende und Dauer, der längste zuerst; ein offener dauert bis jetzt; nur ein Deploy beendet einen Ausfall, ein Rollback nicht; --open: nur die, die noch laufen (aus dem Journal; nur lesend)
deploys heatmap [--weeks 12] [--project <name>] [--json]   # die letzten Wochen als Kalender, ein Block je Tag, Montag oben: dunkler = mehr Deploys, ! = ein Fehler an dem Tag (UTC, aus dem Journal; nur lesend)
deploys merges [--days 14] [--owner <o>]... [--refresh] [--json]   # Pull Requests, die an einem Tag (Ortszeit) gemergt wurden, je GitHub-Besitzer und je deploytem Repo, und wie viele davon in einem Deploy rausgingen (ein GitHub-GraphQL-Aufruf je Tag Verlauf: issueCount von `is:pr is:merged user:<owner> merged:<day>`; Besitzer aus vercel-repos.json, merges-repos.txt, den lokalen Checkouts, merges.json und --owner; jeder Tag in merges-cache.json zwischengespeichert)
deploys shipped [<project>] [--days 7] [--json]   # die Pull Requests, die jeder Deploy live gebracht hat: `deploy` und `deploy-changed` schreiben sie (Nummer und Titel, zwischen dem Live-Commit und dem gebauten Commit) in die Journalzeile des Starts; `changed --json` listet die wartenden als pendingList (nur lesend)
deploys is-live <commit>|'#<pr>' [--repo <owner/name>] [--project <p>]... [--exit-zero] [--json]   # ist dieser Commit (oder der Merge-Commit von Pull Request #42) schon live: je Projekt, dessen Repo ihn enthält, sagt GitHubs Vergleich mit dem Live-Commit live oder noch nicht; ein live gegangener nennt den ersten Deploy nach dem Commit aus dem Journal („live since“), ein wartender nennt `deploys deploy`. Ein Pull Request braucht ein Repo (--repo, --project oder Projekte mit einem gemeinsamen). Exit 1, solange einer wartet (--exit-zero: 0). In der Mac-App: Commit oder #42 in die Befehlspalette tippen, „Ist … schon live?“. Nur lesend
deploys pr-lead '#<n>'|<owner/name>#<n> [--repo <owner/name>] [--markdown] [--json]   # der Weg eines Pull Requests: wann er geöffnet und gemergt wurde (gh) und je Projekt seines Repos, wann der Deploy live ging, der ihn mitnahm (die Startzeilen im Journal, die ihn nennen, `deploys shipped`), mit den Wartezeiten dazwischen. Ein Projekt, dessen Journal ihn in keinem live gegangenen Deploy nennt, ist „not live yet (by the journal)“. In der Mac-App: #42 in die Befehlspalette tippen, „Den Weg von … kopieren“. Nur lesend
deploys trend [<project>] [--days 30] [--json]   # eine Sparkline je Projekt (▁▂▃▄▅▆▇█): Deploys pro Tag, ältester zuerst, ! unter jedem Tag mit einem Fehler (UTC, aus dem Journal; nur lesend)
deploys shortcuts [<word>...] [--lang en|de] [--markdown] [--json]   # die Tastenkürzel der Mac-App je Fenster, gelesen aus der Liste, die die App mit ⌘/ zeigt; Wörter grenzen sie ein (braucht die Kopie der App neben dem Skript; nur lesend)
deploys handover [--hours 24] [--json] | --issue <owner/repo> [--yes]   # für die nächste Person im Dienst: Projekte, deren neuester Start oder Fehler ein Fehler ist, die Notizen des Zeitraums, die Zahlen und das Deploy-Fenster (jetzt gesperrt? wann schließt oder öffnet es als Nächstes?); die jetzt zurückgehaltenen Projekte (gesperrt, pausiert, durch ihr Limit geschlossen); bei gesetztem Budget eine Zeile, wenn die Monatsprognose nahe daran oder darüber liegt (ein Lesen der Vercel-Abrechnung; --no-budget lässt sie weg, und dann fragt es keine Plattform); --issue legt sie als Issue in einem privaten Repo an, nur mit --yes
deploys worklog [<pr|branch> [show|add <check> [ok|failed] "text"|post [--yes]]] [--repo <owner/name>] [--model <id>] [--json]   # was Sitzungen an einem Pull Request geprüft haben, gespeichert in ~/.config/deploys/worklog: rebased (in einem Checkout wird gemessen, ob HEAD origin/main enthält, oder --base), typecheck, tests, lint, build, precheck, note, je mit Zeit und Modell; `show` sagt leise, wenn kein Eintrag „typecheck ok“ da ist, und nichts wartet darauf; `post --yes` setzt das Log als einen Kommentar auf den Pull Request (gh) (docs/WORKLOG.md)
deploys state [<project> [show|add decision|error|rule|log "text"|edit|path]] [--repo <owner/name>] [--compact] [--lines N] [--json]   # das Gedächtnis eines Projekts auf diesem Mac, eine Markdown-Datei in ~/.config/deploys/state (nie in einem Repository): Entscheidungen, bekannte Fehler und was sie behoben hat (--fix, --pr, --commit), Regeln und ein Log der letzten 20 Zeilen; ein Deploy aus dem Terminal und ein gemergter Autofix-PR fügen von selbst eine Zeile hinzu (DEPLOYS_STATE_AUTO=off stoppt das); --repo: die Projekte eines Repositorys; das Claude-Code-Plugin gibt es einer Sitzung beim Start mit (docs/STATE.md)
deploys recurring <project> [--line "error line"] [--offline] [--json]   # gab es diesen Build-Fehler schon, und was hat ihn behoben: vergleicht die Fehlerzeile des neuesten Fehlschlags (oder --line) mit den bekannten Fehlern des Projektgedächtnisses, gemergten Autofix-PRs und dem Journal (ein Fehlschlag und der Start, der danach live ging); die frühere Lösung mit PR und Commit, die nächstliegende zuerst; `why` zeigt sie als Zeile und Autofix fügt sie der Übergabe hinzu; nur lesend (docs/STATE.md)
deploys flaky [--days 30] [--within 30m] [--min 2] [--json]   # Projekte, deren Build fehlschlägt und ein Start kurz danach klappt (ein Wiederholen half, kein neuer Commit dazwischen): ein flackernder Test, eine langsame Registry (aus dem Journal; nur lesend)
deploys besttime [--days 90] [--min 5] [--next] [--json]   # Wochentag und Stunde (UTC), zu denen deine Deploys am besten und am schlechtesten liefen; --next: der nächste gute Zeitpunkt, den das Deploy-Fenster (window.json) offen lässt (aus dem Journal; nur lesend)
deploys slo [--days 30] [--goal 95] [--project <name>] [--exit-zero] [--json]   # der Anteil gelungener Deploys je Projekt gegen ein Ziel (slo.json, oder --goal); Exit 1, wenn eines darunter liegt, für Cron und CI (aus dem Journal)
deploys slo --by-month [--months 6] [--exit-zero] [--json]   # dasselbe je Kalendermonat (UTC), nebeneinander, * = unter dem Ziel; Exit 1, wenn ein Projekt im laufenden Monat darunter liegt
deploys slo set 99.5 | off   # das Ziel schreiben oder entfernen (im Beobachtermodus abgelehnt)
deploys overdue [--days 180] [--factor 3] [--min 4] [--project <name>] [--json]   # Projekte, die gleichmäßig deployen und es jetzt länger als das Dreifache ihres üblichen Abstands (Median) nicht getan haben; Exit 1, wenn eines so ist (aus dem Journal; nur lesend)
deploys buildtimes [--days 30] [--project <name>] [--json]   # die Build-Zeit je Projekt als Median (p50), p90 und die längste, das langsamste p90 zuerst (aus dem Journal; nur lesend)
deploys incident start "site is down" [--rollback shop] [--project shop] [--yes] | end [--yes]   # die ersten Minuten eines Vorfalls in einem Schritt: Deploys für jeden Tag schließen, optional ein Projekt auf den vorigen Deploy zurücksetzen, eine Journalzeile, eine Postmortem-Vorlage unter config/incidents/ mit dem Journal des Projekts der letzten 24 Stunden als Zeitleiste; ohne --yes nur der Plan; `end` nimmt die Sperre wieder weg (nicht den Rollback) und hängt Ende und Dauer an das Postmortem
deploys export-iac [<project>...] [--keep-previews] [--json]   # die Zeilen für vercel.json (git.deploymentEnabled false) oder render.yaml (autoDeployTrigger: off), die Auto-Deploy im Repo ausgeschaltet halten, für die Projekte, bei denen es jetzt aus ist, damit ein erneuter Import oder Blueprint-Sync es nicht still einschaltet; --keep-previews (Vercel) schaltet stattdessen nur den Produktions-Branch aus, Git bleibt verbunden und Vorschauen bauen weiter; druckt nur, schreibt nichts
deploys preflight [<dir>] [--yes] [--timeout 600]   # der eigene Build des Projekts (buildCommand aus vercel.json, sonst npm run build) auf diesem Rechner vor dem bezahlten Build, ein Übersetzungsfehler kostet dann Sekunden; ohne --yes sagt er nur, was er ausführen würde; startet keinen Deploy
deploys freeze-say "friday after 15:00" [--yes]   # eine Sperrzeit in Alltagssprache, Englisch oder Deutsch ("Freitag nach 15 Uhr nichts", "am 24.12.2026 nichts", "weekend", "Freitag bis Montag" mit den Tagen dazwischen), von einem kleinen festen Leser (kein Modell) in die `freeze add`-Zeile übersetzt; zeigt sie zuerst, schreibt nur mit --yes; ein nicht ganz lesbarer Satz wird abgelehnt
deploys why-expensive [--days 7] [--json]   # warum die letzten Tage so viel kosteten: die drei größten Ursachen in je einem Satz (das Projekt mit den meisten Minuten, Minuten verlorener Fehl-Builds, ein Tag mit vielen Builds), gegen die Tage davor; aus dem Journal. `why` erklärt einen Deploy. Liest nur
deploys provider-status [github] [vercel] [--all] [--components [--uses Builds,Git]] [--json]   # hat ein Anbieter gerade eine Störung? fragt die öffentlichen Statusseiten (Atlassian Statuspage, ohne Schlüssel) deiner Anbieter, von GitHub und von Claude, bevor du einen Build startest; Exit 1 bei einer Störung. Liest nur; Hosts ohne Feed (Heroku, Railway ...) stehen als „nicht geprüft“ da; eigene Seiten: `provider-status add <name> <url>`, `remove`, `pages`, `suggest`
deploys footprint [--days 30] [--project shop] [--json]   # eine grobe Energie- (kWh) und CO2-Schätzung der Builds im Journal: Build-Minuten mal DEPLOYS_KWH_PER_MIN (Standard 0.01) und DEPLOYS_G_CO2_PER_KWH (Standard 400), beides Annahmen, die du setzen kannst; fehlgeschlagene Builds zählen mit. Liest nur
deploys config-check [<dir>] [--json]   # liest vercel.json, render.yaml und netlify.toml auf Kostenfallen mit Datei und Zeile: ein Build, der den Cache löscht, kein ignoreCommand / ignore, autoDeploy: true, mehrere Regionen oder Instanzen; Exit 1 bei einem Fund. Einfache Textprüfung; ändert nichts
deploys repeat-failures [--times 3] [--days 7] [--json]   # die Projekte, deren neueste Builds N-mal hintereinander gleich fehlschlugen (gleicher Fehlertext, Ziffern ignoriert, kein Erfolg dazwischen): ein neuer Start kostet wahrscheinlich wieder einen Build; Exit 1, wenn es eins gibt. Liest nur
deploys sim status|ensure|test [--json] [--yes] [--ipad] [--repo <dir>]   # der feste iPhone-Simulator für die iOS-Prüfungen: passen Xcode und iOS-Runtime (status), gibt es das Gerät „Deploy Center iPhone“ (ensure; ein Runtime-Download von mehreren GB braucht --yes), ios/test.sh, ios/build.sh und ios/smoke.sh darauf, nur wenn der Mac grün ist (test); Screenshots im Cache-Ordner, nie in einem Repository
deploys after-hours [--days 30] [--hours 08-18] [--tz <zone>] [--project <p>] [--json]   # Deploys außerhalb der Arbeitszeit und am Wochenende (Ortszeit), je Projekt, und die Fehlerquote drinnen gegen draußen (aus dem Journal; nur lesend)
deploys by-platform [--days 30] [--json]   # je Plattform: Projekte, Deploys, Fehler, Fehlerquote und die mittlere Build-Zeit (aus dem Journal; nur lesend)
deploys bursts [--days 90] [--factor 3] [--min 5] [--json]   # Tage (UTC) mit dem Dreifachen der üblichen Deploy-Zahl oder mehr, mit ihren Fehlern und Projekten (aus dem Journal; nur lesend)
deploys pairs [--days 90] [--within 10m] [--min 3] [--json]   # Projekte, die oft innerhalb von Minuten nacheinander deployt werden, als Kandidaten für deploys group (aus dem Journal; nur lesend)
deploys failing [--unacked] [--all] [--json]    # die Projekte, deren neuester Start oder Fehler ein Fehler ist, mit der Zeit seitdem und dem Grund; ohne Netz, Exit 1, wenn eines scheitert (für Cron und den Shell-Prompt); ignorierte und beim Host gelöschte Projekte fehlen (`--all` zeigt sie)
deploys ack my-project "looking at the lockfile"   # einen Fehlschlag bestätigen (eine Journal-Zeile); failing und handover zeigen ihn, failing --unacked lässt ihn weg; ein neuer Fehlschlag braucht eine neue Bestätigung
deploys journal-check [--limit 50] [--json]   # das Journal Zeile für Zeile geprüft: kein JSON, leer, fehlende Felder, keine ISO-Zeit, in der Zukunft, unbekanntes Ergebnis, falsche Reihenfolge, doppelt geschrieben; Exit 1 bei einem Problem (ändert nichts)
deploys claim shop "looking at the build" [--for 4h]   # „ich kümmere mich“ um einen Fehlschlag: läuft allein ab (5m bis 24h), `claim --done shop` früher, `claim` listet sie; `outages` zeigt den Vermerk neben einem offenen Ausfall
deploys quiet-days [--days 30] [--project <name>] [--json]   # Tage (UTC) ohne Deploy und ohne Fehler, aus dem Journal; nur lesend
deploys slowbuilds [--days 30] [--recent 3] [--threshold 40] [--project <name>] [--json]   # Projekte, deren neueste Builds mehr als 40 % langsamer sind als ihre übliche Build-Zeit (Median der älteren); Exit 1, wenn eines so ist (aus dem Journal; nur lesend)
deploys report [--week | --month | --quarter] [--json | --csv | --md | --html] [--no-savings]   # die letzten 7 (30 oder 90) Tage in einem Bericht: Deploys, Fehler und Quote, Build-Minuten, die langsamsten Builds, die Projekte, der Zeitraum davor und die Ersparnis durch Auto-Deploy aus (eine Schätzung, braucht das Netz; --csv ist eine Zeile je Projekt, --md Markdown für ein Issue oder ein Wiki; liest nur)
deploys settings export [--out <file>] | import <file> [--yes] | list   # die Einstellungen dieses Macs (Regeln, Fenster, Budget, Gruppen, Preise, Vercel-Repos, Notizen ...) als eine JSON-Datei für einen anderen Mac; nie Schlüssel oder Webhook-URLs; import zeigt, was sich ändert, und schreibt nur mit --yes, wobei <name>.bak bleibt
deploys settings backup [--keep 14] [--dir <folder>]   # der Export als datierte Datei in config/backups (0600), nur wenn sich etwas geändert hat; die ältesten über --keep gehen. `settings backups [--json]` listet sie, `settings import <datei>` holt eine zurück, `settings backup schedule on [03:30] [--dir <folder>] [--keep 14]|off` einmal am Tag (mit --dir in einen synchronisierten Ordner, z. B. in iCloud Drive, damit ein verlorener Mac oder Config-Ordner nicht auch die Sicherungen mitnimmt)
deploys settings diff <file> [--json]   # Feld für Feld, was ein Import eines Exports oder einer Sicherung hier ändern würde: ~ geändert, + kommt, - geht (ein Import ersetzt eine ganze Datei); Dateien, die der Export nicht hat, bleiben
deploys weeks [--days 7] [--project <name> | --by-project] [--json]   # die letzten --days Tage gegen dieselbe Zahl davor: Deploys, Fehlerquote, typische Erholung, offene Fehler (aus dem Journal; nur lesend)
deploys export [--format csv|json|ndjson|sql|atom] [--what journal|costs|all] [--days 30 | --since <date> [--until <date>]] [--project <name>] [--platform <p>] [--result <r>] [--out <file>]   # Journal und Vercel-Kosten mit festem Schema (unten); ndjson: eine Journalzeile je Zeile; sql: ein Skript für sqlite3; atom: ein Feed der neuesten 100 Zeilen; --platform und --result behalten nur diese Journalzeilen; Geheimnisse in den Details maskiert, Dateien 0600
deploys export --format sarif --check <id> [--out <file>]   # die Funde eines `deploys check` als SARIF 2.1.0 für GitHub Code Scanning (unten)
deploys clean [--root <dir>] [--days 2] [--worktrees] [--docker] [--min-free <GB>] [--yes] [--json]   # Speicherplatz in alten Git-Worktrees freigeben: ignorierte Build-Ausgaben, mit --worktrees gemergte Worktrees ohne Änderungen, mit --docker Dockers alter Build-Cache und hängende Images (ohne --yes nur ein Bericht)
deploys startup [--json]                            # Launch-Agents und -Daemons: was von selbst startet
deploys startup off|on <label> [--yes] [--force]    # launchctl disable und zurück; Daemons: zeigt den sudo-Befehl
deploys updates [--json]                            # wartende Homebrew- und App-Store-Updates (nichts wird installiert)
deploys prs claude plan [--probe] [--json]   # jedes Konto: verbrauchte Woche, Reset, welches als Nächstes dran ist
deploys prs claude auto on|off|status               # zum Claude-Konto mit Platz wechseln, dessen Woche am frühesten zurückgesetzt wird
deploys prs drop-check <owner/repo> <branch> <check> --yes   # einen Pflicht-Check, der nie läuft, aus dem Branch-Schutz nehmen (nur von Hand)
deploys cloud-move [--yes] | on|off                   # Sitzungen, die nichts von diesem Mac brauchen, bitten, in der Cloud weiterzumachen; die Liste zeigt, was noch zu committen oder zu pushen ist
deploys best-account [--json]            # das Claude-Konto mit dem meisten freien 7-Tage-Limit: neue Sitzungen dort starten
deploys limit-plan [--json]              # je Claude-Konto: wohin das 7-Tage-Limit läuft, wann voll, Sonnet oder Opus; schaltet nichts um
deploys waiting-sessions [--json] [--archive|--nudge --yes]   # Sitzungen, die auf dich warten: mit gemergtem/geschlossenem PR archivieren, „weiter“ an die, die noch einen Schritt machen (wessen Zug endete, liest eine Nachricht erst, wenn du dort tippst); wer dich etwas fragt, bleibt dir überlassen
deploys done-check [--hours 72] [--json] [--nudge --yes]   # Sitzungen, die „fertig“ melden, aber Dateien uncommittet, ungepusht oder ohne Pull Request hinterließen (Exit 1)
deploys since-incident <"YYYY-MM-DD HH:MM"|HH:MM|3h> [--project <p>] [--hours 48] [--offline] [--json]   # welche Deploys und Commits live gingen, bevor ein Fehler gemeldet wurde
deploys questions [--json] [--answer <id> "text" --yes]   # jede offene Frage deiner Sitzungen, die längste Wartezeit zuerst. Eine Antwort wird für die Sitzung gespeichert, in die Zwischenablage gelegt und die Sitzung geöffnet: Eine ruhende Sitzung liest sie erst, wenn du dort etwas schickst
deploys new-errors <project> [--json]               # Laufzeitfehler, die vor dem Live-Release nie gesehen wurden (Exit 1); der erste Lauf zeichnet auf
deploys live-errors [list [--all]|show <id>|resolve|ignore|reopen <id>|check <p:name> <path> <status|ok>|run|schedule [on|off]|fix [on|off]] [--json]   # Fehler der laufenden Seiten als Liste (LIVE-ERRORS.de.md)
deploys todo [list [--all]|add "text" [--project <p>] [--url <u>] [--note "…"]|tick <id>|undo <id>|refresh|auto on|off|status|run --yes] [--json]   # was auf dich wartet, zum Abhaken (LIVE-ERRORS.de.md)
deploys site-walk setup|run [<project>…] [--pages N]|schedule [on [HH:MM]|off]|skip|unskip <project>   # jede Seite öffnen, alles anklicken, Kaputtes auflisten
deploys twin-check <web> <api> [--json]             # nutzt das wartende Frontend Routen oder Felder, die dem Live-Backend fehlen (Exit 1: erst das Backend)
deploys diff-check <project> [--json]                # Debug-Reste, neue externe Hosts, Test-Keys und Cron-Änderungen im wartenden Code (Exit 1)
deploys leak-check <domain> [--json]                # sind .env, .git oder Source Maps öffentlich, oder Test-Keys in den Live-Skripten (Exit 1)
deploys backup-check supabase|render <id> [--max-age <Stunden>] [--json]   # wie alt ist das neueste Datenbank-Backup (grün, gelb, rot; Exit 1, wenn nicht grün); bei Render ist Point-in-Time-Recovery grün
deploys migrate shop [--status|--dry-run|--yes] [--sha <commit>] [--allow-data-loss]   # die Datenbank-Migration des Projekts gegen die Produktion, Befehle aus migrate.json ([unten](#datenbank-migrationen)). DEPLOYS_MIGRATE_RETRY: Sekunden zwischen den Health-Versuchen (Standard 5)
deploys price-radar [--days 30] [--json]   # hat der Anbieter die Preise geändert? abgerechneter Preis je Build-Minute gegen den von dir gesetzten (Exit 1: weicht ab)
deploys mail-check <domain> [--selector <name>] [--json]   # SPF, DKIM und DMARC einer Mail-Domain (Exit 1: fehlt oder schwach)
deploys memo [<project>] ["text"|--clear] [--json]   # ein Klebezettel je Projekt („nicht deployen, bis der Kunde es sagt“); `deploy`, `plan` und `changed` zeigen ihn als Hinweis auf stderr, er sperrt nichts
deploys new-deps <project> [--json]                  # neue npm-Pakete im wartenden Code, mit Lizenz und Alter (Exit 1: sehr neu, riskante Lizenz oder Lockfile ohne package.json-Änderung geändert)
deploys affected <package>[@version] [--json]       # welche Live-Projekte ein npm-Paket enthalten: aufgelöste Versionen, direkt oder indirekt, aus dem npm- oder pnpm-Lockfile am Live-Commit (gh; Exit 1: gefunden, 3: nichts gefunden, aber ein Projekt nicht prüfbar)
deploys build-machines [--json]                     # die Build-Maschine je Vercel-Projekt und parallele Builds on demand, teure Einstellungen markiert mit ihrer Einstellungsseite (nur lesen; die App markiert sie in der Kostenansicht)
deploys build-machines --compare [--days 30]        # die gemessenen Builds je Projekt mit den anderen Maschinengrößen berechnet (Listenpreis) und wie viel schneller eine Größe sein müsste, um billiger zu sein (eine Anfrage je Projekt; --json)
deploys ignored-builds [--days 30] [--json]         # wie oft der Ignored Build Step eines Vercel-Projekts einen Build übersprungen hat und wie viele Build-Minuten das etwa sparte (nur lesen)
deploys runtime-jump [--days 14] [--factor 1.5]     # Production-Deploys, nach denen abgerechnete Aufrufe, Bandbreite oder Laufzeit-Dollar sprangen: ein Abrechnungstag davor gegen einen danach (--json; nur lesen, ein Hinweis, kein Beweis)
deploys render-usage [<service>...] [--days 30] [--json]   # je Render-Service: Plan, Deploy-Minuten im Zeitraum (Schätzung aus den Deploys; bepreist mit `deploys price set render`) und Bandbreite aus den Render-Metriken, „not known“, wo Render sie nicht liefert (nur lesen; Exit 2: nicht alles gelesen)
deploys ignore-step <project> [--command <cmd>|--remove] [--yes] [--json]   # der Ignored Build Step eines Vercel-Projekts: wie er ist und wie er wäre (ohne --command: überspringen, wenn sich im Ordner des Projekts nichts geändert hat); geschrieben nur mit --yes, startet keinen Build; ein `ignoreCommand` in vercel.json geht vor
deploys branch-cost [--days 30] [--project <p>] [--top 20] [--json]   # Vercel-Build-Minuten je Branch, Produktion und Vorschauen getrennt, bepreist mit `deploys price set vercel`: eine Schätzung aus der Deployment-Liste, die Abrechnung trennt das nicht (nur lesen; Exit 2: nicht alles gelesen)
deploys claude-perms [--accept] [--json]            # sind die Rechte von Claude Code lockerer geworden: Deny-Regel weg, Bash(*) oder mcp__* dauerhaft erlaubt, Bypass als Standardmodus (Settings-Dateien von Nutzer und Projekten, nur gelesen; Exit 1: gefunden; --accept nimmt den jetzigen Stand als gewollt)
deploys subs [add <name> <amount> month|year [--renews <date>]|remove <name>] [--json]   # die Dienste, die du bezahlst, je Monat und nach Verlängerungsdatum
deploys cache-cost [--days 7] [--minutes 60] [--json]   # Tokens, die beim erneuten Lesen langer Sitzungen ausgegeben wurden, nachdem der Prompt-Cache kalt war
deploys card [<project>] [set <field> <value>|todo "text"|drop <n>|remove] [--json]   # ein Profil je Projekt: Zweck, Domain, Umsatz, Kontakt, Stufe (critical|normal|playground), Zieldatum und was noch offen ist; kritische zuerst
deploys promise [add <project> <YYYY-MM-DD> "text"|kept <id>] [--json]   # was du je Projekt bis wann versprochen hast, das Nächste zuerst, mit den verbleibenden Tagen
deploys park [<project> <commit> ["reason"]|remove <project> <commit>|check [<project>]] [--json]   # einen wartenden Commit als „noch nicht“ markieren; check endet mit 1, wenn der nächste Deploy einen mitnähme; `deploy`, `deploy-changed`, `plan`, `changed --why` und die Frage des Claude-Code-Plugins nennen ihn dann (liest nur GitHub, blockiert nichts)
deploys effort [--days 7] [focus <project>|focus --clear] [--json]   # geschätzte Arbeitsblöcke und Stunden je Projekt (Sitzungs- und Deploy-Zeiten) und der Anteil deines Fokusprojekts
deploys emergency <project> [--json]   # eine druckbare Seite für eine Vertretung: was wo läuft, wie man zurückrollt, wen man anruft (nur lesend)
deploys whose <url> [--json]   # welches Projekt hinter einer Adresse steckt: Live-Commit, Repo, nächste Befehle; Exit 1, wenn keines
deploys copies <folder> <folder>... [--json]   # zwischen Projekten kopierte Dateien, die auseinandergelaufen sind, die neueste Version zuerst (nur lesend)
deploys retire [<project>] [check <step>|uncheck <step>] [--json]   # eine Checkliste, um ein Projekt abzuschalten: Domain, Datenbank, Crons, Schlüssel, Hosting, Repo (ändert nichts)
deploys stale-flags [<folder>] [--days 30] [--json]   # Feature-Flags in einem Repo, die so lange unverändert sind: Kandidaten zum Entfernen (nur lesend)
deploys brief <project> [--offline] [--json]   # nach Wochen zurück: Karte, Notizen, Versprechen, geparkte Commits, letzte Deploys, Commits und offene PRs eines Projekts
deploys on-this-day [MM-DD] [--json]   # was an diesem Datum in früheren Jahren live ging, aus dem Journal
deploys depmap <folder> <folder>... [--json]   # welches deiner Projekte welches aufruft, aus den Adressen in ihrem Code und ihren env-Dateien (gibt keine Werte aus)
deploys recall <word>... [--days 90] [--top 5] [--json]   # deine Claude-Code-Sitzungen danach durchsuchen, wie etwas gelöst wurde: eine Nachricht mit allen Wörtern, die neueste und die mit den meisten Treffern zuerst, maskiert
deploys decisions [<word>] [--project <p>] [--days 30] [--top 30] [--json]   # die Zeilen deiner Sitzungen, die eine Entscheidung und ihren Grund nennen, je Projekt
deploys command-failures [--days 14] [--sessions 2] [--new] [--json]   # Bash-Befehle, die in mehreren Sitzungen fehlschlugen, mit der letzten Fehlerzeile; --new zeigt jeden nur einmal
deploys transcript-secrets [--days 14] [--json]   # Schlüssel, die in eine Sitzung gedruckt wurden: Art, Anzahl und Sitzung, nie der Wert; Exit 1, wenn gefunden
deploys env-reach [--days 14] [--json]   # Live-Schlüssel (Stripe live, Hoster, GitHub, AWS, Datenbank auf fremdem Host) in den .env-Dateien der Ordner, in denen Sitzungen gearbeitet haben: Ordner, Datei und Art, nie der Wert; Exit 1, wenn gefunden
deploys session-actions [--days 7] [--kind push] [--session <id>] [--top 50] [--json]   # was Sitzungen gelöscht, gepusht, gemergt, deployt, veröffentlicht oder zurückgesetzt haben, und ob es lief, fehlschlug oder abgelehnt wurde
deploys session-proof [<session>] [--hours 24] [--json]   # je Sitzung: die Aufgabe, bearbeitete Dateien, Commits, Pull Requests, gelaufene Prüfungen und Behauptungen ohne Beleg (Exit 1)
deploys revive [<session>] [--days 7] [--json]   # Sitzungen, die mittendrin stehen blieben (Limit, unbeantwortet, abgebrochen); mit einer Sitzung: eine Übergabenotiz für eine neue
deploys session-budget [set <tokens|2m|off>] [--hours 24] [--json] [--nudge --yes]   # eine Token-Marke je Sitzung, nur ein Hinweis: wer darüber liegt; --nudge fragt die laufenden, ob es sich noch lohnt
deploys task-estimate "<task>" [--days 30] [--json]   # Minuten und Tokens einer Aufgabe schätzen, aus den 5 ähnlichsten früheren Sitzungen
deploys prompt-stats [--days 30] [--top 5] [--save] [--json]   # deine Aufgaben-Prompts: wie oft jede Art, sie zu schreiben, in einem Commit endete; --save behält sie
deploys sleep-session <id> --until 09:00 | --for 2h | --wake <id> [--json]   # eine wartende Sitzung beiseitelegen: Sie bleibt bis dahin aus `deploys questions` heraus
deploys answers [suggest] [add "<words>" "<answer>" | remove "<words>"] [--days 30] [--min 2] [--json]   # Fragen, die deine Sitzungen immer wieder stellen, und was du geantwortet hast; `suggest` schlägt für jede offene, zu der es eine kennt, eine Antwort vor
deploys line-cost [--days 14] [--top 10] [--json]   # Tokens je gemergter Zeile jeder Sitzung, und die teuersten ohne etwas Gemergtes (gh)
deploys claude-md [<folder>] [--days 14] [--json]   # was deine CLAUDE.md-Regeln an Tokens kosten, doppelt geschriebene Zeilen, mögliche Widersprüche, nie benutzte Abschnitte
deploys ports [--json]   # welcher Dev-Server welcher Sitzung auf welchem Port lauscht; Konflikte mit .claude/launch.json und ein freier Port
deploys rate-check [--min-percent 10] [--json]   # wie viele GitHub-Aufrufe je Kontingent übrig sind und welche Jobs warten können, wenn eins knapp wird (Exit 1: knapp, 2: GitHub antwortet nicht); pausiert nichts
deploys webhook-check <domain> [--path /p]... [--save] [--json]   # weist jeder Webhook-Pfad einen unsignierten POST ab (400, 401 oder 403)? Ein 2xx ist ein Alarm (Exit 1); die Pfade lassen sich je Domain speichern (webhook-check.json)
deploys route-check <domain> [--save] [--path /p]... [--json]   # Statuscodes der wichtigsten Routen vor (--save) und nach einem Deploy, nur das Geänderte (Exit 1); nur GET, gespeichert in route-check.json
deploys sibling-hold <backend> <web> [--json]   # ob das Web aus der Warteschlange bleibt, weil der neueste Build des Backends fehlschlug oder noch läuft (Exit 1: warten, 2: unbekannt); startet und stoppt nichts
deploys undo-window <project> [--seconds 60] [--json]   # ob sich der gerade gestartete Deploy noch zurücknehmen lässt, abbrechen während des Builds oder zurückrollen innerhalb des Zeitfensters; gibt den Befehl aus, führt nichts aus (Exit 1: Fenster zu, 2: unbekannt)
deploys launch-check <domain> [--json]   # die Ampel, bevor eine neue Seite live geht: Impressum, Datenschutz, Favicon, eine echte 404, Analytics, robots.txt, Sitemap (Exit 1: rot)
deploys dns-watch [<domain>...] [--save] [--json]   # DNS-Einträge (A, AAAA, CNAME, MX, TXT, NS) jeder eigenen Domain (bei einem Namen mit CNAME nur der CNAME) gegen die gespeicherte Kopie, vorher und nachher; --save übernimmt eine Änderung (Exit 1: geändert)
deploys release-name [<seed>] [--days 7] [--json]   # ein kurzer, fester Name (wie „Calm Heron“) für einen Deploy oder eine beliebige SHA, aus dem Journal; derselbe Ausgangswert gibt immer denselben Namen
deploys api-shape [<url>] [--save] [--json]   # antwortet jeder gespeicherte JSON-Endpunkt noch mit denselben Feldern und Typen? --save merkt sich die Form (Namen und Typen, keine Werte); ein fehlendes Feld oder ein geänderter Typ ist Exit 1
deploys rollback-drill [<project>...] [--json]   # ein Probelauf des Zurückrollens für jedes Projekt: Gibt es einen Deploy, auf den es zurückgehen kann? Rollt nichts zurück (Exit 1: ein Projekt hat keinen); einmal im Monat laufen lassen
deploys uptime-badge <project> [--days 7] [--json]   # der Anteil der letzten Tage ohne offenen fehlgeschlagenen Deploy, etwa 99.98 %, aus dem Journal (Deploys, keine Prüfung der Seite); ein Name ohne Deploy oder Fehlschlag darin heißt „no data“ (Exit 1); sendet nichts
deploys release-page <project> [--days 30] [--title "..."] [--out <file>] [--json]   # eine statische „Was ist neu“-HTML-Seite für ein Projekt aus den Pull Requests, die seine Deploys live gebracht haben (nur Titel, maskiert für HTML); hier in eine Datei geschrieben, nie hochgeladen
deploys build-in-public [<project>] [--days 7] [--json]   # ein Entwurf für einen Beitrag darüber, was diese Woche live ging, aus dem Journal; nur ausgegeben, nichts wird gepostet
deploys user-view [--range <from>..<to>] [--json]   # die wartenden Commits in höchstens drei Sätzen dazu, was Nutzer merken; chore, docs, ci, tests und Versionssprünge bleiben weg (ohne --range: Betreffzeilen über stdin)
deploys task-export "<line>" [--to text|reminders|things|linear] [--link <https url>] [--json]   # eine Problemzeile als Aufgabe: eine Markdown-Checkbox, ein osascript-Befehl, eine things:///-Adresse oder eine Linear-Adresse für ein neues Issue; nur ausgegeben, nichts wird angelegt
deploys beta-invite <project> --link <https url> [--to Ann,Ben] [--ask "..."] [--json]   # Entwürfe für Nachrichten, die Testern einen Vorschau-Link geben und um Rückmeldung bitten; nur ausgegeben, nichts wird verschickt
deploys idea-dice <file>... [--seed N] [--any] [--json]   # eine kleine offene Idee aus deinen Ideen-Dateien für einen ruhigen Tag, mit „fertig wenn“ (der Tag des Jahres würfelt, außer --seed ist gegeben)
deploys backlog-check <file> [--root <dir>] [--json]   # eine Ideenliste gegen die vorhandenen Befehle: was erledigt aussieht (eine Vermutung) und der Rest nach Priorität und Aufwand sortiert; die Datei wird nie geändert
deploys mute-error add|check|list|clear <project> "<error>" [--sha <commit>] [--json]   # einen bekannten Fehler eines Projekts bis zu seinem nächsten Commit stummschalten (check endet mit 0, wenn stumm, mit 1, wenn nicht)
deploys start-day [--json]               # erster Blick des Tages: Anmeldungen, fehlgeschlagene Builds, Fix-PRs, Konto mit Reserve (nur lesen)
deploys fix-job <platform> <project> [--json]   # ein fehlgeschlagener Build als ein Auftrag für Claude: Log-Link, Fehlertext, Projekt und Konto (startet nichts)
deploys opus-saver [--yes] [--json] | on|off|status   # standardmäßig an: Liegt die Wochennutzung über dem verstrichenen Anteil + 10 Punkten (oder 70 %), bittet es untätige Opus-Sitzungen, Sonnet zu nutzen, und danach zurück
deploys idle-archive [--yes] [--minutes 60] | on|off   # Claude-Sitzungen beenden, die nur warten, und zum Archivieren vormerken
deploys idle-archive duplicates [--yes] | on|off      # zwei Sitzungen in einem Ordner: die untätige beenden, der bleibenden Bescheid sagen
deploys login-items [--json] | off|on <label> [--yes]  # was mit dem Mac startet, mit einem Schalter für deine Agents
deploys sys-watch [--json] [--top N] [--root <folder>]   # Platte, RAM/Swap, Akku, Container, die größten node_modules; macht Vorschläge, löscht nichts
deploys journal-ask "Wann ist shop-api zuletzt gescheitert?" [--json]   # eine Frage auf Deutsch oder Englisch, nach Regeln aus dem Journal beantwortet, ohne Modell: Projekt oder Kunde, Zeit (heute, letzte Woche, letzte 10 Tage, ein Datum), live, gescheitert oder zurückgerollt
deploys way-back <project> [--offline] [--json]   # nach einem schlechten Deploy: zurück oder vorwärts fixen, mit Gründen (Migrationen, gescheiterter Build) und dem Befehl; tut selbst nichts
deploys suggest-checks [<dir>] [--max 8] [--save <platform:project>] [--json]   # Pfade und Texte für die Prüfung nach dem Deploy, aus den Routen im Code gelesen; --save merkt die Health-Route für `verify`
deploys off-check [--repo <owner/repo>]... [--exit-zero] [--json]   # bevor Auto-Deploy ausgeht: Ist der Check des Hosts auf dem Branch Pflicht, sodass sich kein Pull Request mehr mergen ließe (Exit 1)
deploys unsigned <project> [--json]   # die wartenden Commits, die GitHub nicht als verifiziert zeigt (Exit 1: einige, 3: nicht alle gelesen); eine Sperre für einen pre-deploy-Hook
deploys site-regress [<project>...] [--accept] [--max 60] [--json]   # was auf den Live-Seiten seit dem letzten Mal schlechter wurde: kaputte Links, verschwundene Sicherheits-Header (Exit 1); --accept nimmt den jetzigen Stand als Vergleich
deploys all-clear [--notify] [--json]   # hat in den letzten 7 Tagen etwas von selbst gebaut? sagt auch, wenn nicht (und an wie vielen Tagen es nachsah); --notify: eine Mitteilung pro Woche, sofort, wenn doch (Exit 1)
deploys bundles [--wait 30m] [--late 16] [--json]   # alles Wartende, nach Regeln sortiert in jetzt, erst Vorschau, sammelt noch (die neueste Änderung ist jünger als --wait) und lieber morgen früh, mit Grund; startet nichts
deploys preview-label [--label preview] [--yes [--max 5] [--comment]] [--json]   # deine offenen Pull Requests mit dem Label `preview`: baut je neuestem Commit einmal eine Vorschau, nur mit --yes; --comment schreibt die Adresse in den Pull Request; Code aus einem Fork wird nie gebaut
deploys openapi-check <url|file> [--save] [--against <url|file>] [--used-in <dir>] [--json]   # was das OpenAPI-Dokument (JSON) des Backends seit dem gespeicherten nicht mehr bietet: Endpunkte, Antwortfelder, neue Pflichteingaben (Exit 1), und welche Dateien eines Frontends es noch nutzen
deploys own-hook [<service> [--off]] [--json]   # der Deploy-Hook dieses Render-Dienstes ist deiner (Kurzbefehl, Cron): deploys triggers lässt seine Builds weg; Pushes, die bauen, bleiben sichtbar
deploys rhythm [--days 30] [--at 18] [--project <p>] [--json]   # was tägliches Deployen, alle 2 Tage, Mo und Do oder wöchentlich mit den Pushes der letzten Tage gekostet hätte, und wie lange eine Änderung gewartet hätte (Schätzung, wie `simulate`)
deploys currency set EUR | [--json] | <usd> | costs [days] | off   # Dollarbeträge in deiner Währung zum Tageskurs der EZB, der Tag des Kurses steht dabei; `costs` listet Build-Kosten je Projekt in beiden
deploys move-cost --minutes N --gb N --current-min R --current-gb R --target-min R --target-gb R [--current-flat R] [--target-flat R] [--json]   # derselbe Monat bei einem anderen Anbieter aus deinen eigenen Preisen, Differenz und Prozent (Exit 1: das Ziel kostet mehr); --current-flat/--target-flat addieren eine Monatspauschale auf der jeweiligen Seite; kein Netz
deploys build-steps <vercel project> [--id <deployment>] | --file <log>|- [--json]   # wie lange Klonen, Installieren, Bauen und Hochladen eines Builds dauerten, aus seinem Log, der längste Schritt markiert
deploys invoice-check <file.csv> [--month 2026-11] [--tolerance 5] [--exit-zero] [--json]   # Vercels Rechnung oder Verbrauch als CSV gegen die gemessenen Kosten, je Projekt; Exit 1, wenn sie abweichen
deploys notify-rule set <project> all|failures|none [--until <date>] | remove <project> | [list] [--json]   # welche Meldungen ein Projekt schickt (Chat, E-Mail und `notify check`): alle, nur was schiefging, oder keine bis zu dem Tag; `shop-*` für mehrere
deploys vacation start --until <date> [--owner <name> --deputy <name>] | [status] [--json] | end   # solange du weg bist: Beobachten-Modus an, keine Erinnerungen, und wer vertritt; das Ende schaltet den Beobachten-Modus nie selbst aus
deploys notify "<text>" | check [--hours N] [--dry-run] | status   # Mitteilung am Mac und Push-Webhook; check meldet roten Build, abgemeldetes Claude-Konto, wartende Sitzung
deploys stuck-checks [--json] [--min N] [--pid N] [--yes]   # zu lange laufende vitest/tsc/playwright-Läufe deiner Claude-Sitzungen; beendet nur mit --yes
deploys mcp                                          # der MCP-Server über stdio, für den Eintrag eines MCP-Clients: claude mcp add deploys -- deploys mcp
deploys mcp-shared on|off|status                     # ein MCP-Server für alle Claude-Code-Sitzungen statt je ein Node-Prozess
deploys git-tune [--yes]                             # schnelleres git status in Repos über 200 MB (macht auch die wöchentliche Pflege)
deploys cpuhog [--json]                              # Prozesse, die einen Kern 15 Min oder länger auslasten (auch in perf status)
deploys pg-idle [--yes] | on|off                      # lokale Postgres-Server stoppen, die 60 Min niemand benutzt hat (die Daten bleiben)
deploys memhog [--mb <MB>] [--json]                 # Prozesse über memAlertMB (6144); der perf-Agent meldet einmal am Tag
deploys clean schedule on|off|status [--min-free 60]   # täglich um 04:30 Build-Ausgaben und Dockers alter Build-Cache, wenn weniger als <GB> frei sind
deploys clean schedule worktrees on|off   # auch gemergte, unveränderte Worktrees: täglich und alle paar Stunden (perf-Agent)
deploys video list --dir <folder>... | show <file> | open <file> | check <file> [--exit-zero] [--json]   # die Schnitte (edit_decisions.json) des Video-Editors: alle unter den Ordnern auflisten, die Clips zeigen, einen in der App öffnen, prüfen, dass die Quellen da sind und out nach in liegt (exit 1 bei einem Problem); ändert keine Datei ([Video-Editor](VIDEO-EDITOR.de.md))
deploys disk [--refresh] [--json]   # wohin der Speicherplatz geht: Build-Ordner der Worktrees, Docker, Paket-Caches, Xcode, ~/Library/Caches, Papierkorb, Claude-Ordner (parallel mit Zeitlimit gemessen, 6 Stunden zwischengespeichert)
deploys disk free [--yes] [--dry-run] [--top <n>] [--json]   # --dry-run löscht nie (auch mit --yes), --top zeigt die n größten Schritte der Vorschau; ohne --yes ein Bericht; mit: clean --docker --worktrees, Paket-Caches, alte DerivedData und temporäre Dateien, nicht verfügbare Simulatoren und Xcodes Testgeräte, fertige Worktrees, Abhängigkeiten untätiger Projekte, alte Worktrees und Arbeitsordner, alte Claude-Transkripte (gepackt, 7 Tage behalten; docs/PERF.md)
deploys disk dupes [--min-mb 500] [--refresh] [--json]   # große Dateien im Home-Ordner, die mehrfach vorhanden sind (gleiche Größe, dann gleiches SHA-256), mit den GB in zusätzlichen Kopien; löscht nichts (APFS-Klone teilen Blöcke, der echte Gewinn kann kleiner sein)
deploys disk dupes --clone [--yes]   # jede zusätzliche Kopie wird ein APFS-Klon der ersten (Byte für Byte verglichen); jeder Pfad bleibt, ohne --yes nur der Plan
deploys disk putback [<name>] [--json]   # was Deploy Center in den Papierkorb verschoben hat und noch da ist; mit einem Namen oder Pfad geht es zurück
deploys disk idle [--days 14] [--refresh] [--json]   # Projektordner unter den Clean-Roots, die --days Tage unverändert sind, je rot „keep“ (Markerdatei, Git-Änderungen/Stash/ungepushte Commits, von einem aktiven Ordner genannt, einzigartige trainierte Gewichte), grün „safe“ (Zwischen-Checkpoints neben einer fertigen Datei, anderswo oder im Hugging-Face-Cache identische Gewichte (nie ein Hardlink auf eine Datei anderswo; APFS-Klone lassen sich nicht unterscheiden und können die freien GB zu hoch machen), Caches, venvs, node_modules, Build-Ausgaben, Daten eines Benchmarks mit schriftlichem Ergebnis) oder gelb „your call“ (Medien in out/, Messdaten, der Rest) bewertet, mit Gründen und einem Plan (was geht, was bleibt, GB); 6 Stunden zwischengespeichert, täglich vom perf-Agent aufgefrischt; während der Suche steht auf stderr, was gerade läuft; löscht nichts
deploys disk idle apply <folder> [--yes] [--include-yellow] [--json]   # den Ordner neu bewerten und genau seinen Plan in den Papierkorb verschieben (nie rm): rot wird abgelehnt, gelb nur mit --include-yellow, abgelehnt, wenn sich der Plan seit der Liste geändert hat; ohne --yes nur der Plan
deploys disk backups [--json] | trash <name>... [--yes]   # die Kopien, die vor einem Entfernen angelegt wurden (.env-Dateien, Datenbanken), mit Größe und Alter; `trash` verschiebt die genannten in den Papierkorb
deploys disk large trash <path>... [--yes]   # Dateien, die die Liste zeigt, kommen in den Papierkorb (nicht, solange sie offen sind); `disk putback` holt sie zurück
deploys disk apps trash <app>... [--yes]   # dasselbe für eine App der Liste (nicht, solange sie läuft); --with-data: auch ihre Einstellungen und Daten
deploys disk large [--min-mb 200] [--limit 100] [--older-than <days>] [--refresh] [--json]   # die größten Einzeldateien im Home-Ordner: Größe, Art (Video, Bild, Archiv, Disk-Image, Modell, App-Daten, anderes), zuletzt geöffnet und geändert, Ordner (Downloads, Movies, Documents, Desktop, anderer); ohne Papierkorb, .git, node_modules, App-Bundles, Medienbibliotheken, VM-Pakete, Apples Container und Docker-/OrbStack-Platten; löscht nichts (einen Tag zwischengespeichert, täglich vom perf-Agent mit niedrigster Priorität aufgefrischt)
deploys disk apps [--refresh] [--json]   # jede App in /Applications und ~/Applications: Größe, zuletzt benutzt (Spotlight), 90 Tage ungenutzt, doppelt installiert (gleiche Bundle-Id) und ihr Cache und alte Updater-Downloads außerhalb des Bundles; ändert nichts, bearbeitet nie ein App-Bundle (einen Tag zwischengespeichert)
deploys disk cache-keep [add|remove <Ordner>...]   # Ordner in ~/Library/Caches, die `disk clear caches` stehen lässt (in der App abgewählt); ohne add/remove werden sie gelistet. `disk clear caches --json` ohne --yes listet jeden Ordner mit Größe und keep
deploys disk clear sim-runtimes [--yes] [--json]   # Simulator-Runtimes, die nicht die neueste ihrer Plattform sind (ohne --yes eine Liste; nicht, solange Xcode läuft)
deploys disk clear hf-old [--yes] [--json]   # Hugging-Face-Hub-Cache: Snapshot-Revisionen und Blobs, auf die keine Ref in refs/ zeigt; die aktuelle Revision jedes Modells bleibt (ohne --yes eine Liste der Modelle und GB)
deploys disk clear installers|app-leftovers|mail-downloads|ios-leftovers|xcode-archives|logs [--yes] [--json]   # alte Installer, Daten entfernter Apps (beide in den Papierkorb), Kopien von Mail-Anhängen, alter Geräte-Support und iOS-Updates, Xcode-Archive älter als 90 Tage (in den Papierkorb), Logs älter als 14 Tage (ohne --yes ein Plan; docs/PERF.md)
deploys disk clear ios-backups [--json] | --yes --only <folder>   # iPhone- und iPad-Sicherungen mit Gerät und Datum; eine nach der anderen in den Papierkorb
deploys disk clear ai-models [--json]   # lokale KI-Modelle (Ollama, LM Studio, torch, Whisper, Hugging Face) mit dem Befehl jedes Werkzeugs, eines zu entfernen; nur angezeigt
deploys disk clear media-caches [--yes] [--json]   # Render Files und Proxy Media in Final-Cut-Pro-Bibliotheken, Previews und Smart Previews neben Lightroom-Katalogen, von denen, die 30 Tage unverändert sind (DEPLOYS_MEDIA_DAYS); nie, solange die App läuft; die App erzeugt sie neu
deploys disk clear dev-caches [--yes] [--json]   # Gradle-Caches, Cargo-Registry, Go-Modul- und Build-Cache (go clean -modcache, go clean -cache), Download-Cache der Swift-Pakete, Xcodes Dokumentations-Cache und SwiftUI-Vorschau-Simulatoren; ein Werkzeug wird übersprungen, solange es baut (ohne --yes ein Plan)
deploys disk clear android-avds [--json] | --yes --only <folder>   # virtuelle Android-Geräte mit ihren App-Daten; einzeln in den Papierkorb, nicht solange ein Emulator läuft
deploys disk clear derived-data [--json] | --yes [--only <folder>]   # Xcode DerivedData je Projekt aufgelistet; --yes löscht die Ordner gelöschter Projekte, --only einen Ordner; nicht solange Xcode oder ein Build läuft
deploys dev start <projekt> [<ordner>] | list | stop      # startet "run" aus deiner eigenen ~/.config/deploys/test-logins-config.json ({"<projekt>": {"run": "npm run dev", "path": "~/Code/x"}}) in einem Worktree mit freiem Port (PORT, {port}); stop beendet nur, was es gestartet hat
deploys worktree-deps <worktree> | --hook [--json]   # ein verknüpfter Worktree bekommt die node_modules des Haupt-Checkouts als APFS-Klon (cp -c -R), wenn seine Lockfiles byte-identisch sind (macOS; docs/CLAUDE-CODE.md hat den Hook)
deploys disk clear docker-volumes [--yes] [--json]   # docker volume prune -f: Volumes, die kein Container nutzt, mit ihren Daten (ohne --yes ein Plan; nie automatisch)
deploys disk clear tm-snapshots [--yes] [--json]   # lokale Time-Machine-Snapshots (com.apple.TimeMachine.*) einzeln mit tmutil deletelocalsnapshots <Datum>; Update-Snapshots bleiben; kann Administratorrechte brauchen (dann wird der Befehl gezeigt, nie mit sudo ausgeführt); nie automatisch
deploys disk clear repo-copies [--yes] [--json]   # zusätzliche Klone eines Repositorys unter den Clean-Roots (gleicher Ursprung wie ein anderer Checkout; die zuletzt berührte Kopie bleibt), 14 Tage unberührt, ohne Änderungen, Stash, Submodule oder Worktrees; Commits auf keinem Remote-Branch kommen zuerst in ein geprüftes Git-Bundle in <config>/disk/backup/ (Notizen und nur im Reflog stehende Commits auch), .env in den Backup-Ordner; `deploys disk restore <name>` klont es mit dem Bundle zurück (auch im Tageslauf mit auto-all)
deploys disk clear app-copies [--yes] [--json]   # Ordner unter den Clean-Roots, die nur .app-Bundles enthalten (alte App-Versionen als Sicherung), 14 Tage unberührt, keine läuft, nie /Applications oder ~/Applications; in den Papierkorb verschoben (auch im Tageslauf mit auto-all)
deploys disk schedule on|off|status [--min-free 100] [--yes]   # der perf-Agent führt `disk free --yes` aus, wenn weniger als <GB> frei sind (docs/PERF.md)
deploys disk history reset   # beginnt den Verlauf neu (eine falsche Prognose); die alten Punkte bleiben als history.jsonl.bak
deploys disk history [--json]   # der freie Platz, den der perf-Agent einmal pro Stunde aufzeichnet (90 Tage behalten), GB/Tag über die letzten 7 Tage und die Tage bis voll (null, solange der Platz wächst)
deploys repos status [--no-fetch] [--json]   # lokale Checkouts gegen origin/main: was ein Sync tun würde (ändert nichts; docs/REPOS.de.md)
deploys repos sync [--yes] [--json]   # saubere Checkouts vorspulen, von gemergten Branches zurück auf main; nie einen mit Änderungen
deploys repos unpushed [--json]   # lokale Branches, Stashes und losgelöste Checkouts, die auf keinem Remote liegen (ändert nichts)
deploys repos status --only needs-hand   # nur ein Zustand; --name <repo> für einen Checkout
deploys repos last [--json] | repos schedule on|off|status   # das letzte Ergebnis; alle 30 Minuten und beim Login
deploys agents [--json]                       # die Claude-Code-Subagents (.claude/agents) jedes Repos: Modell, Werkzeuge, gleich/geändert/eigen
deploys agents diff <repo> <name>             # die Datei des Repos gegen die Vorlage
deploys agents install <repo>|--all <name> [--yes]   # ein PR je Repo, der die Vorlage hinzufügt; update ersetzt sie, remove löscht sie (ein Repo)
deploys agents health [--json]                # je Repo: Agents, die von ihrer Vorlage abweichen, aufgezeichnete, die fehlen
deploys agents sync [--yes]                   # ein PR je Repo, der seine Agents auf die Vorlagen zurückbringt (App: Alle angleichen)
deploys agents runs [--days 7] [--json]       # Subagent-Läufe, die das Plugin aufgezeichnet hat: Repo, Agent, Modell, Tokens, Kosten zu API-Preisen (Schätzung) (DEPLOYS_AGENT_RUNS=off: das Plugin zeichnet nichts auf)
deploys agents learn <repo>|--all [--days 30] [--yes]   # ein PR je Repo mit .claude/rules/build-lessons.md: Fehlerarten und häufig geänderte Dateien aus seinen gemergten Autofix- und Build-Fix-PRs
deploys agents eval [<name>] [--live] [--json]   # Vorlagen: Front Matter, Modell, nur lesende Werkzeuge; --live führt die Fälle in lib/agent-evals über claude -p aus (kostet Tokens)
deploys agents suggest [<repo>] [--json]      # Vorlagen, die die Dateien eines Repos nahelegen: Schema -> migration-check, Locales -> copy-check, Routen -> route-check
deploys agents setup [<repo>] [--json]        # je Repo: CLAUDE.md, Regeln, Hooks, Skills, MCP-Server und Rechte; markiert Pauschalfreigaben und bypassPermissions. Nur Namen und Zahlen, liest nur; vom geholten Standard-Branch, also ohne nicht committete Dateien
deploys streak [--days 90] [--project <name>] [--json]   # Deploys in Folge ohne Fehlschlag je Projekt: jetzt und am längsten, und die runde Zahl (10, 25, 50, 100 …), die es gerade erreicht hat (aus dem Journal; nur lesend)
deploys dora [--days 30] [--project <p>] [--offline] [--markdown] [--json]   # die vier DORA-Kennzahlen mit ihrer Stufe (elite, high, medium, low): Deploy-Häufigkeit (live gegangene Deploys am Tag), Vorlaufzeit (Median vom Merge eines Pull Requests bis zum Deploy, der ihn live brachte: die Pull Requests aus dem Journal, ihre Merge-Zeit über gh, in dora-cache.json gemerkt; --offline fragt gh nicht und nimmt nur die gemerkten Zeiten), Fehlerquote (live gegangene Deploys, die vor dem nächsten zurückgerollt wurden), Wiederherstellungszeit (Median von einem fehlgeschlagenen Deploy bis zum nächsten, der live ging). Die Mac-App kopiert sie aus der Befehlspalette (⌘K). Nur lesend
deploys wrapped [--year 2026] [--compare] [--markdown] [--json]   # --compare: neben dem Jahr davor (ein laufendes Jahr: bis zum selben Tag); das Jahr in Deploys aus dem Journal: wie viele live gingen, im Terminal gestartet wurden (Ausgang nicht im Journal), fehlschlugen und zurückgerollt wurden, das häufigste Projekt, der stärkste Tag, Monat und Wochentag, der schnellste und langsamste Build, die Build-Zeit gesamt, die längste Serie ohne Fehler, der erste und der letzte Deploy (lokale Daten; ohne --year das laufende Jahr). Die Mac-App kopiert es aus dem Markdown-Menü des Journals. Nur lesend
deploys note <project> "text"           # eine Zeile im Journal (Ergebnis `note`, 200 Zeichen); sie erscheint in `timeline`. Ein Text, der wie ein Geheimnis aussieht, wird abgelehnt. Berührt keine Plattform.
deploys when [--days 90] [--by weekday|hour] [--json]   # an welchem Wochentag oder zu welcher Stunde Deploys öfter scheitern (Ortszeit, wie das Deploy-Fenster); ein Fenster braucht 5 Versuche, um zu zählen
deploys list --format tsv               # Plattform, Projekt, auto oder manuell, letzter Stand: Tabs, ohne Kopfzeile, für Skripte ohne jq
deploys list --fields name,platform,auto   # JSON nur mit diesen Feldern, in dieser Reihenfolge (heißt auch --json; ebenso bei `changed`); ein Feld, das kein Projekt hat, ist null, mit Warnung
deploys list --platform render --manual   # eingrenzen: eine Plattform; --auto (ein Push baut von selbst) oder --manual
deploys list --repo acme/shop             # nur die Projekte, die aus diesem Repository deployen
deploys list --state failed --sort age --limit 5   # letzter Deploy fehlgeschlagen (oder building, live), neueste zuerst (oder nach Name), höchstens 5
deploys idle [--days 90] [--json]       # Projekte ohne Deploy seit N Tagen: Kandidaten zum Pausieren (nur lesend)
deploys now [--json]   # in fünf Zeilen: was wartet, was fehlschlägt, Speed-Modus, Platte, nächster Befehl
deploys prompt [--hours 24] [--json] [--format plain|tmux|zsh|starship]     # eine kurze Zeile für den Shell-Prompt (PS1, Starship, tmux): gescheiterte Deploys der letzten 24 h, ein geschlossenes Fenster, Beobachtermodus oder Speed-Modus, der auch deployt; nichts, wenn alles gut ist. `--format tmux` oder `zsh` färbt die Teile (rot: gescheitert, gelb: Fenster geschlossen oder Beobachter), `--format starship` gibt den Ausschnitt für `~/.config/starship.toml` aus. Ohne Netz, darf vor jedem Prompt laufen
deploys cache [ls] [--json]             # was die CLI aufbewahrt, um schneller zu sein (Kopien dessen, was ein Host oder GitHub sagte, das aufbewahrte Completion-Skript): Größe und Alter je Cache; alles wird vom nächsten Aufruf, der es braucht, neu gemacht. Nur lesend
deploys cache clear <name>...|--all [--yes]   # diese Caches entfernen; ohne --yes sagt es nur, was weggehen würde. Ein Name außerhalb der Liste wird abgelehnt; keine Einstellung, kein Schlüssel und kein Journal ist darin
deploys notify-test [--json]            # eine Testnachricht über die Desktop-Mitteilung und `DEPLOYS_NOTIFY_CMD` (die Nachricht auf stdin und in `$DEPLOYS_MESSAGE`), mit Exit-Code und Zeit deines Befehls (höchstens 20 Sekunden); Exit 1, wenn er scheitert oder nicht antwortet. Startet nichts, ändert keine Datei
deploys changed --why                   # je Projekt, warum es wartet (Beobachter, gesperrtes Fenster, Regel, laufender oder fehlgeschlagener Build, Speed-Modus) und der Befehl, der es weiterbringt; `--json` ergänzt `why` {code, text, fix}
deploys prs-usage [--days 7] [--json]   # Claude-Läufe, Tokens und Kosten der Konfliktlösung von `prs`, je Repo
deploys speed deploy-now [--yes]   # ausliefern, was gemergt und nicht live ist, ohne auf eine Speed-Runde zu warten (ohne --yes nur die Liste)
deploys sessions --summary   # die heutigen Cloud-Sitzungen: gestartet, mit Pull Request, gemergt, live
deploys changed [--min-age 1d] [--since 6h] [--sort age|commits|name]   # was auf GitHub gemergt und nicht live ist: Commits, PRs, offene PRs, Alter und Risiko je Projekt („docs only“, wenn jede wartende Datei Doku ist; in --json: risk.docsOnly); --since behält, was in dieser Zeit einen Commit bekam, --min-age behält, was so lange gewartet hat, --sort age stellt die längste Wartezeit nach vorn
deploys plain [--lang en|de] [--json]   # wie es steht, in kurzen Sätzen ohne Fachwörter, und das eine, was als Nächstes zu tun ist (für alle, die nicht wissen, was ein Build ist)
deploys readiness [<project>...] [--min-score <n>] [--json]   # wie gut jedes Projekt abgesichert ist, 0 bis 100: Prüfpfad, Weg zurück, Deploy-Fenster, Budget, Freigabe (je 20 Punkte), mit dem nächsten Schritt; nur von diesem Mac gelesen. Exit 1 unter --min-score
deploys saved [--coffee <usd>] [--domain <usd>] [--watts <n>] [--grid <g per kWh>] | --by-repo   # die Ersparnis des Ledgers als Kaffee oder Domain-Jahre, eine grobe CO2-Zahl mit ihrer Methode, oder welche Repos (nie Personen) die meisten Builds gespart haben
deploys trial start [--days 7] [--yes] | [status] | end [--yes] | keep   # eine Woche ohne Auto-Deploy probieren: aus, wo es an ist, dann die Bilanz, und `end --yes` schaltet genau diese Projekte wieder an
deploys config-read [<dir>] [--save] [--json]   # was vercel.json, render.yaml, netlify.toml und die Workflows eines Repos schon über Deploys sagen: Branch, Ignored Build Step, Prüfpfad, Auto-Deploy; --save merkt Renders Prüfpfade für `deploys verify`
deploys capabilities [--json]                        # für Skripte und Agenten: die Version, jeder Befehl mit seinen Flags (aus den Hilfezeilen gelesen) und die Plattformen mit dem, was sie können
deploys star [<project>...] [--off] [--clear] [--json]   # Favoriten: markierte Projekte stehen in changed, plan und deploy-changed vorn (sonst in ihrer Reihenfolge, `"starred": true` in --json); `--starred` zeigt bei diesen dreien nur sie. Die Mac-App heftet markierte Projekte oben an und markiert, was du dort anheftest. Liegt in stars.json; startet nichts
deploys practice [<name>] [--dir <folder>] [--yes] [--json]   # ein kleines Übungsprojekt (privates Repository und Vercel-Projekt), um Deploy, Rollback und Autofix gefahrlos auszuprobieren; ohne --yes nur, was entstehen würde; startet keinen Build und keinen Deploy
deploys deploy-changed                  # das tägliche Deploy: zeigt die Liste; mit --yes startet es
deploys deploy-changed --when-green --yes  # nur Commits, deren CI bestanden hat oder die nach DEPLOYS_CI_GRACE keine Checks haben (wartet auf laufende Checks)
deploys deploy-changed --yes --max-concurrent 2   # der nächste Start wartet, solange 2 Builds dieses Laufs noch warten oder bauen
deploys deploy my-project   # ein Projekt nach Produktion, auf welcher Plattform auch immer
deploys deploy my-project --wait --verify   # sobald live, die Seite fragen (wie deploys verify --no-rollback): Exit 1, wenn sie durchfällt, zurückgerollt wird nichts
deploys redeploy my-project   # den Live-Commit noch einmal bauen, ohne neuen Push; --no-cache (Render, Coolify): ohne Build-Cache. Fragt vorher (ohne Terminal --yes); die Sperren von deploy gelten. Hoster, die nur den neuesten Commit bauen können, werden abgelehnt
deploys render deploy my-service --no-cache   # Build ohne den Cache des Anbieters (Render, Netlify, DigitalOcean, Coolify; andere Anbieter lehnen es ab)
deploys deploy my-group   # eine Gruppe aus deploy-center.json, in ihrer Reihenfolge (TEAM.de.md)
deploys deploy-changed --skip-failed      # lässt auch einen gescheiterten Build aus, dessen Commit unbekannt ist. Immer: ein Commit, dessen Build scheiterte, wird nicht von selbst noch einmal gebaut (deploy, deploy-changed, Autofix, Autoship; failed-shas.json), ein neuerer Commit (ein Fix) geht trotzdem; --force "warum" baut ihn trotzdem
deploys deploy-changed --only-green-risk  # nur was als grün gilt (keine Migration, kein Lockfile, keine Config-Änderung); was ausgelassen wird, wird genannt. Eine Auswahl für diesen Lauf, keine Regel
deploys deploy my-project --ref my-branch   # der neueste Commit dieses GitHub-Branches, auf Plattformen, die einen bestimmten Commit deployen (auch mit --preview)
deploys deploy-changed --between 03:00-05:00 --yes  # außerhalb dieser Ortszeiten startet --yes nichts und endet mit Exit 0
deploys plan [--when-green] [--status] [--skip-failed] [--only-green-risk] [--since 1d] [--only <p>] [--exclude <p>] [--platform <p>] [--max <n>]   # dieselbe Liste mit Schätzung je Build und Summe (startet nichts); --since: nur was sich in dieser Zeit geändert hat; --status: fragt die öffentlichen Statusseiten dieser Hosts und von GitHub und nennt eine Störung (incidents in --json), der Plan bleibt gleich
deploys status                          # was gerade baut und was zuletzt fehlschlug
deploys status --watch [--interval 10]  # alle 10 s an Ort und Stelle neu zeichnen (oder --interval, oder DEPLOYS_WATCH_EVERY); GitHub wird etwa alle 100 s gefragt; Strg-C beendet es
deploys watch my-project [--timeout 30m] [--interval 6s] [--quiet] [--json]   # dem neuesten Deploy folgen, bis es live oder fehlgeschlagen ist (Vercel: "gebaut, nicht live" ist Exit 1 und nennt promote)
deploys watch my-project --notify --then "open https://example.com"   # eine Mitteilung am Ende; der Befehl läuft, sobald es live ist (DEPLOYS_PROJECT gesetzt)
deploys watch a --and b --and c   # mehrere zugleich (sechs auf einmal); Strg-C stoppt alle
deploys ticket-status set my-project --linear --status Done   # Tickets dessen, was live ging ([EXTRAS.de.md](EXTRAS.de.md#ticket-status-linear-und-jira)); ab Werk aus
deploys ticket-status my-project [--yes]   # ohne --yes ein Probelauf: welche Tickets sich ändern würden
deploys otel [--days 1] [--project <p>] [--send [--again] [--yes]]   # fertige Deploys als OpenTelemetry-Spans ausgeben; --send --yes schickt sie an deinen eigenen Collector ([EXTRAS.de.md](EXTRAS.de.md#otel-deploys-als-opentelemetry-spans))
deploys sentry set my-project --org my-org --project web   # fertige Deploys an Sentry melden ([EXTRAS.de.md](EXTRAS.de.md#sentry-fertige-deploys)); ab Werk aus
deploys sentry report my-project [--yes]   # den Live-Stand melden; ohne --yes nur, was gesendet würde
deploys vitals my-project --save   # vor einem Deploy: die Lighthouse-Werte merken ([EXTRAS.de.md](EXTRAS.de.md#vitals-vor-und-nach-einem-deploy))
deploys vitals my-project [--json]   # danach: was schlechter wurde; Exit 1, wenn etwas schlechter ist
deploys logs my-project   # das Ende des neuesten Build-Logs, Schlüssel und Tokens immer maskiert
deploys logs my-project 200 --id <deploy>   # das Log dieses Deploys statt des neuesten, 200 Zeilen
deploys logs my-app --component web      # nur das Build-Log dieser Komponente (DigitalOcean)
deploys logs my-project 500 --grep error   # nur die Zeilen mit diesem Text (Groß/klein egal; nach dem Maskieren gesucht); Exit 1: keine
deploys logs my-project --errors         # nur der Teil um die erste Fehlerzeile (aus den letzten 300 Zeilen); ohne Fehlerzeile das Ende des Logs
deploys logs my-project --json          # dieselben Zeilen (maskiert, mit --grep, --errors, --id, --runtime wie oben) als ein Objekt: project, platform, deploy, runtime, lines
deploys open my-project [--dashboard] [--print]   # die Seite oder ihre Seite bei der Plattform; --print schreibt nur die Adresse
deploys open my-project --repo   # das Repository, aus dem es deployt (GitHub oder GitLab)
deploys ignore my-project   # aus changed / deploy-changed herauslassen
deploys ignore my-project "zieht um" --for 7d      # mit Grund und Ende (oder --until 2026-12-24: ab 00:00 dieses Tages wieder gezählt); --list zeigt beides
deploys snooze my-project 2d   # für 30m, 6h, 2d (höchstens 30 Tage) aus changed / deploy-changed herauslassen; kommt allein zurück (--undo, --list, --json)
deploys snooze my-project --until 2026-12-14T07:30   # dasselbe bis zu einer festen Ortszeit (nur ein Tag: 00:00)
deploys changed --watch [--every 5m]     # schaut immer wieder und meldet, wenn ein Projekt neue Commits bekommt, die nicht live sind; startet nichts
deploys diff my-project --files          # nur die Namen der geänderten Dateien (GitHub); --stat mit hinzugefügten und entfernten Zeilen, --only risky Konfiguration, CI und Migrationen
deploys gh-token [--warn 14] [--json]    # wann das verwendete GitHub-Token endet und welche seiner Rechte Deploy Center nicht braucht; Exit 1, wenn es bald endet
deploys timers [--json]                  # Linux: die geplanten Jobs, die als systemd-Timer laufen, und wann jeder als Nächstes läuft. `DEPLOYS_SYSTEMD=1 deploys schedule daily 09:00` installiert einen, statt eine Cron-Zeile zu zeigen
deploys list   # jedes Projekt bei jedem eingeschalteten Anbieter
```
`login-items` listet die Launch-Agents und -Daemons, die Agents in Apps und die Anmeldeobjekte der Apps, mit Speicher und CPU, solange sie laufen. `off` führt `launchctl disable` und `bootout` für deinen Benutzer aus und merkt sich den Eintrag in `login-items.json`; `on` macht es rückgängig. Systemdaemons und Anmeldeobjekte von Apps schaltet man in Systemeinstellungen → Allgemein → Anmeldeobjekte & Erweiterungen. Apples eigene Jobs bleiben außen vor, und `sudo` wird nie benutzt.

`sys-watch` liest, wie voll dieser Rechner ist: die Platte deines Home-Ordners, Speicher und Swap, den Akku, die laufenden Container (OrbStack oder Docker, `docker stats`) und die größten `node_modules`- und Build-Cache-Ordner (`.next`, `.turbo`, `.nuxt`, `.svelte-kit`, `.parcel-cache`, `.vite`, `.angular`, `.cache`, `DerivedData`) unter `~/Documents/Claude` oder jedem `--root`. Der Status ist `ok`, `warn` oder `crit`. Es gibt Vorschläge zum Aufräumen aus, etwa die `rm -rf`-Zeile für einen Ordner, der sich neu erzeugen lässt, und löscht, stoppt oder ändert selbst nie etwas. Die Grenzen stehen in `~/.config/deploys/sys-watch.json`: `diskWarnPct` (85), `diskCritPct` (95), `diskMinFreeGB` (20), `swapWarnMB` (3072), `batteryWarnPct` (20), `folderMinMB` (200), `top` (10), `roots`. Es läuft auf einem Mac und, mit weniger Quellen, unter Linux. `--json` hat dieselben Fakten für ein Skript; `--no-folders` und `--no-containers` überspringen die langsamen Teile.

`stuck-checks` listet `vitest`-, `jest`-, `tsc`-, `eslint`- und `playwright`-Läufe, die länger als das Limit (30 Minuten; `--min N` oder `~/.config/deploys/stuck-checks.json`) laufen und unter einer deiner Claude-Sitzungen gestartet wurden. Prozesse anderer Nutzer und alles, was nicht unter einer Claude-Sitzung hängt, werden nie aufgeführt oder angefasst. Ohne `--yes` listet es nur, Kommandozeilen zeigt es nie (sie können ein Token enthalten). Mit `--yes` beendet es die gelisteten Läufe (TERM, nach 5 Sekunden KILL); `--pid N` beendet einen. Ein Lauf, der mit Absicht bleibt (`--watch`, `-w` bei tsc und vitest, `--ui`, playwright `show-report` oder `test-server`), ist als `(watch)` markiert: `--yes` lässt ihn stehen, nur `--yes --pid N` beendet ihn.

`notify` schickt eine Meldung und sonst nichts: Es startet keinen Build, Deploy oder Rollback. `deploys notify "text"` geht an die macOS-Mitteilung (`osascript`; `DEPLOYS_NOTIFY=0` schaltet sie aus), an `DEPLOYS_NOTIFY_CMD` (der Text auf seiner Standardeingabe) und an einen Push-Webhook. Die Webhook-URL (nur https) ist `DEPLOYS_NOTIFY_URL` oder die erste Zeile von `~/.config/deploys/notify-webhook` (`chmod 600`); eine zweite Zeile `plain` sendet den bloßen Text, wie ntfy ihn will, sonst ist der Body JSON `{"text": …, "content": …}` für Slack, Discord und Mattermost. Die URL geht an `curl` über dessen Standardeingabe, steht also in keiner Kommandozeile und wird nie ausgegeben, geloggt oder ins Journal geschrieben: Ein Fehler nennt nur den HTTP-Code oder den Exit-Code von curl. `notify status` zeigt, welche Kanäle eingerichtet sind. `notify check` liest, was schon da ist, und meldet jeden Fund einmal: ein Projekt, dessen neuester Build im Journal rot ist (innerhalb von `--hours`, Standard 6), ein benanntes Claude-Konto, das abgemeldet ist (`deploys prs claude accounts`; nur wenn das Programm `claude` gefunden wird) und eine Claude-Desktop-Sitzung, die auf dich wartet. Was gemeldet wurde, steht in `notify-state.json`, damit der nächste Lauf still bleibt; `--dry-run` gibt nur aus. Nach Zeitplan laufen lassen: [examples/scheduled/](../examples/scheduled/README.md).


`idle-archive` lässt eine Sitzung in Ruhe, solange unter ihr eine Shell läuft. Nicht gezählt: die Git-Watcher-Shells von Claude Code und eine Shell, die so lange lief wie die Leerlaufminuten und unter einer Sekunde CPU brauchte. Die Leerlaufzeit ist die letzte echte Arbeit im Transkript: Eine Nachricht eines anderen Programms (ein Anstoß, eine Meldung), beantwortet ohne Änderung, Commit, Push, Pull Request oder neue Sitzung, setzt sie nicht zurück.

`idle-archive duplicates` sucht zwei oder mehr lebende Sitzungen mit demselben Ordner (eigene Worktrees zählen nicht). Die beschäftigte, fragende oder zuletzt benutzte bleibt. Eine andere geht nur, wenn sie `bundleIdleMin` Minuten (10) untätig ist, nicht beschäftigt, fragend oder angeheftet, keinen Hintergrundbefehl ausführt, keinen Pull Request hat, der Arbeit braucht, nicht zur selben Familie wie eine Sitzung dort gehört (Nebensitzungen) und der bleibenden Bescheid gesagt werden kann (`deploys control`). `duplicates on` setzt `bundleDuplicates` in `desktop-sessions.json`; der perf-Agent macht es dann alle 5 Minuten.

`freeze` schreibt nur die `deny`-Liste von `window.json` (`tz` und andere Schlüssel bleiben) und startet nichts; im Beobachter-Modus ist es erlaubt, weil es nur Zeiten sperrt. Eine `window.json`, die nicht lesbar ist, wird nie überschrieben.
`--json` gibt es bei jedem Befehl, der etwas auflistet: `list`, `idle`, `certs`, `creds`, `plan`, `history`, `providers`, `window`, `freeze`, `digest`, `timeline`, `recovery`, `outages`, `quiet-days`, `journal-check`, `failing`, `pairs`, `bursts`, `by-platform`, `after-hours`, `heatmap`, `trend`, `shortcuts`, `handover`, `flaky`, `besttime`, `slo`, `overdue`, `buildtimes`, `slowbuilds`, `when`, `health`, `weeks`, `export --format json`, `streak`, `doctor --fix`, `ignore --list`, `team list`, `scan list` und `autofix list`.

Was sich an- und ausschalten lässt, antwortet mit `--json` als `{"on": true|false}`: `schedule status` von `repos`, `repos clean`, `repos rescue`, `clean`, `disk`, `prs` und `night-queue`, `nightly schedule`, `guard schedule`, `status` von `pg-idle`, `cloud-move` und `idle-archive`, `prs claude auto status`, `env-diff warn status`, `disk auto-all`. Was es dazu noch zu sagen gibt, steht daneben: `minutes`, `minFreeGB`, der letzte Lauf (`last`). `autofix engine --json` ist `{"engine": "local"|"cloud"}`, `mcp-shared status --json` ist `{"registered", "shared", "answers", "processes", "mb"}`, `settings list --json` ist `{"files": […]}`.

## Datenbank-Migrationen

`deploys migrate <projekt>` führt die eigene Migration eines Projekts gegen die Produktion aus, ohne Zugangsdaten auf die Platte zu schreiben. Die Befehle kommen aus `~/.config/deploys/migrate.json`, nie aus dem Repository:

```json
{"projects": {"shop": {
  "folder": "apps/web",
  "setup": "npm ci",
  "status": "npx prisma migrate status",
  "dryRun": "npx prisma migrate status",
  "dryRunExit": 1,
  "run": "npx prisma migrate deploy",
  "health": "https://shop.example.com/health"
}}}
```

`status`, `dryRun` und `run` sind Pflicht. `folder` (Standard: oberste Ebene), `setup` (läuft ohne die Produktions-Variablen), `health` (Standard: die Seite des Projekts), `repo` (`owner/name`), `dryRunExit` (ein Exit-Code des Probelaufs, der kein Fehler ist) und `env` sind optional. `env` ist bei einem Vercel-Projekt `vercel`: Jeder Befehl läuft unter `vercel env run -e production`; mit `none` (sonst Standard) lädt dein Befehl seine Variablen selbst.

Der Befehl checkt den Live-Commit (oder `--sha`, das auf dem Branch des Projekts liegen muss) in einen temporären Ordner aus, führt Status und Probelauf aus und hört dort auf, solange `--yes` fehlt. Die Befehle bekommen nur die grundlegenden Shell-Variablen (`PATH`, `HOME` …), nicht die Token deiner Shell. Mit `--yes` schreibt er die UTC-Zeit als Wiederherstellungspunkt ins Journal, führt die Migration aus und fragt die Health-Adresse. Werte von Variablen, die nach Geheimnis aussehen, werden aus jeder Ausgabe entfernt.

Steht in der Ausgabe des Probelaufs oder in einer dort genannten `.sql`-Datei `DROP TABLE`, `DROP COLUMN`, `DROP SCHEMA`, `DELETE` oder `TRUNCATE`, läuft ohne `--allow-data-loss` nichts. Das liest Text: Lass `dryRun` das SQL oder die Namen der ausstehenden Migrationsdateien ausgeben, und halte ein Backup bereit (`deploys backup-check`).

`deploys deploy` und `deploy-changed` melden, wenn die Commits eines eingerichteten Projekts Migrationsdateien hinzufügen, und nennen den Befehl. Auch Status und Probelauf führen Code deines Repositorys mit den Produktions-Variablen aus.

## Platte: was für immer weg ist, was zurückkommen kann

`deploys disk free` und `disk clear <id>` löschen ohne `--yes` nichts.

| Was (`id`) | Was passiert | Wie man es zurückbekommt |
| --- | --- | --- |
| Paket- und Build-Caches: `npm`, `pnpm`, `yarn`, `brew`, `pip`, `bun`, `caches`, `xcode`, `node-cache`, `hf-old`, `media-caches`, `dev-caches` | gelöscht | neu heruntergeladen oder gebaut |
| Docker: `docker` (Images und Build-Cache), `clean` (Docker-Reste; mit gesetzten `clean`-Roots auch Build-Ordner alter Worktrees und gemergter, unveränderter Worktrees) | gelöscht | neu gezogen oder gebaut |
| Docker-Volumes (`docker-volumes`, nur für sich allein) | mit ihren Daten gelöscht | nicht möglich |
| Lokale Time-Machine-Snapshots (`tm-snapshots`, nur für sich allein) | einzeln gelöscht | Time Machine legt neue an |
| `simulators`, `sim-runtimes` | gelöscht | in Xcode neu angelegt oder geladen |
| `tmp`, `own-temp`, `scan-mirrors`, `scratch-dirs` | gelöscht | nicht möglich (Arbeitsordner: nur ungenutzte, nie mit ungepushter Git-Arbeit) |
| `node_modules` und Build-Ausgaben untätiger Projekte (`deps`, auch Rust-`target` und SwiftPM-`.build`) | gelöscht | `npm install`, nächster Build |
| Claude-Code-Transkripte (`transcripts`) | gepackt, dann gelöscht | 7 Tage: das Archiv in `disk/backup/transcripts` |
| Alte, untätige, gemergte oder fertige Worktrees | entfernt; Branches bleiben | Änderungen: `refs/deploy-center/backup/<name>`; ignorierte Dateien wie `.env`: `disk/backup/<name>` |
| `archive-projects`, `repo-copies` | Ordner gelöscht | `deploys disk restore <name>` (Remote, behaltene Dateien, Bundle lokaler Commits) |
| `installers`, `app-leftovers`, `xcode-archives`, `ios-backups`, `app-copies`, `disk idle apply` | in den Papierkorb verschoben | aus dem Papierkorb |
| `mail-downloads`, `ios-leftovers`, `logs` | gelöscht | Mail lädt Anhänge neu; der Rest nicht |
| `trash` | `~/.Trash` wird geleert (nur dieser, nie der Papierkorb anderer Volumes); was sich nicht entfernen lässt, bleibt | nicht möglich |
| `dedupe`, `compress`, `git-repack`, `git-share`, `wt-deps` | dieselben Dateien, weniger Platz | nichts geht verloren |

`disk/` ist der Ordner in `~/.config/deploys`. Die Größen kommen von `du`: Dateien, die APFS als Klone teilt, zählen je einmal,
so kann eine Kategorie nach `dedupe` so groß aussehen wie vorher, während `df` mehr freien Platz zeigt.

## Sicher deployen ([SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md))

```bash
deploys verify my-project [--path /health] [--no-rollback]   # die Seite fragen; bei 5xx zurückrollen
deploys verify my-project --rollback-after 10 --watch-timeout 30m   # 10 Sekunden vor dem Rollback herunterzählen (Strg-C stoppt es); höchstens 30 Minuten warten, bis der neueste Deploy fertig ist, bevor geprüft wird
deploys verify my-project --match "ok" --not-contains "Application error" --header "Cache-Control: no-store" --cert-days 14 --warmup 30s   # Inhalt (muss vorkommen, darf nicht vorkommen), Header, Zertifikat, ein frischer Dienst; jede Anfrage fragt an einem CDN-Cache vorbei (Cache-Control: no-cache)
deploys verify my-project --path /health --json-path .status --json-equals ok --bypass   # die Antwort ist JSON mit "ok" bei .status; --bypass sendet das Token des Deployment-Schutzes (DEPLOYS_BYPASS_TOKEN oder Schlüsselbund-Eintrag deploy-center-bypass-<Projekt>), damit eine geschützte Seite wirklich geprüft wird
deploys verify my-project --blank-check   # auch melden, wenn die Startseite 200 antwortet, aber seit der letzten guten Prüfung fast Text, HTML oder den Titel verloren hat; meldet nur, --accept-page übernimmt die Seite, wie sie jetzt ist
deploys verify my-project --console   # auch die Startseite in einem Browser ohne Fenster öffnen und melden, welche Konsolenfehler seit der letzten guten Prüfung neu sind (braucht deploys site-walk setup); meldet nur und ändert nichts auf der Seite
deploys verify my-project --script ./click-path.cjs   # sobald die Seite antwortet, ein eigenes Klickpfad-Skript starten (Login, Warenkorb, Formular; es bekommt DEPLOYS_URL und DEPLOYS_PROJECT): schlägt es fehl, ist die Prüfung fehlgeschlagen, mit demselben Countdown und Rollback (--no-rollback: nur melden)
deploys verify my-project --no-rollback --notify pagerduty   # ein fehlgeschlagener Check öffnet einen PagerDuty-Incident, der nächste gesunde schließt ihn; Routing-Key aus DEPLOYS_PAGERDUTY_KEY oder dem Schlüsselbund-Eintrag deploy-center-pagerduty (nie auf der Kommandozeile); EU-Konten setzen DEPLOYS_PAGERDUTY_URL=https://events.eu.pagerduty.com/v2/enqueue
deploys risk my-project   # grün/gelb/rot für das, was wartet: rot bei Migrationen und zerstörerischem SQL darin (DROP, TRUNCATE, DELETE FROM, eine NOT-NULL-Spalte ohne Default); gelb bei Abhängigkeiten, einem Lockfile ohne geändertes Manifest, Laufzeit, Env-Dateien, Konfiguration, einem neuen CI-Schritt, der selbst deployt (vercel --prod, eine Deploy-Hook-URL), einer API-Beschreibung, die Zeilen verliert, einem Commit, der den Live-Commit zurücknimmt, und einem großen Diff
deploys secrets my-project              # hinzugefügte Zeilen, die wie ein Schlüssel oder Token aussehen; Exit 1, wenn es welche gibt (ein Tor), 3, wenn GitHub für eine Datei keinen Patch schickte (nicht geprüft)
git diff A..B | deploys secrets --stdin # dasselbe an einem Diff, den du hineinleitest (für GitLab oder jedes Repo)
deploys ci owner/repo [<ref>] [--wait 30m]   # das CI-Urteil eines Commits (ein Projektname statt owner/repo liest dessen Repo)
deploys window                          # ist das Deploy-Fenster (window.json) jetzt offen?
deploys zones --zones Europe/Berlin,America/New_York,Asia/Tokyo   # die Sperrzeiten des Deploy-Fensters der nächsten 7 Tage (--days) je Zeitzone nebeneinander; die Zonen des Teams können in zones.json {"zones":[...]} stehen (--json)
deploys zones --at 18:00 [--date 2026-12-14]   # eine Uhrzeit dieses Rechners in jeder Zone, und ob das Deploy-Fenster dann offen ist (--json)
deploys window test "fri 16:00"         # wäre es dann offen (der nächste Freitag; auch "16:00", "tomorrow 16:00", "next fri 16:00" oder "2026-12-24 16:00") und welche Regel schließt es; Exit 1, wenn zu, --json
deploys window next [--json]              # wann das Fenster das nächste Mal schließt oder öffnet (window.json, innerhalb von 8 Tagen); Exit 0
deploys freeze                          # die gesperrten Zeiten aus window.json, nummeriert, und ob Deploys jetzt gesperrt sind (auch --json)
deploys freeze add fri 15:00            # freitags ab 15 Uhr sperren (<Tage>: fri, fri,sat, mon-fri, weekend, weekdays, daily; <bis> ist 24:00, wenn es fehlt; dieselben Zeiten zweimal werden nicht erneut hinzugefügt)
deploys freeze add sat,sun 0 --reason "weekend"   # ein Grund steht in der Absage
deploys lock api "migration running"   # ein Projekt für Starts sperren, bis es entsperrt wird (ein Start braucht dann --force "warum"; das Journal sagt es)
deploys lock api "migration" --for 2h   # dasselbe, und es öffnet sich nach zwei Stunden von selbst
deploys limit api 3/h   # höchstens 3 Produktions-Starts von api je Stunde (10/d je Tag); darüber braucht ein Start --force "warum" wie bei einer Sperre; `limit` listet sie mit den jetzt gezählten Starts, `limit api off` hebt sie auf; `limit '*' 20/d` begrenzt alle Projekte zusammen
deploys unlock api                      # wieder öffnen; `deploys lock` (oder `lock list --json`) zeigt, was gesperrt ist
deploys freeze import holidays.ics [--dry-run]   # gesperrte Tage aus einer Kalenderdatei (ganztägige Termine sperren ihre Tage; wiederkehrende Termine werden übersprungen)
deploys freeze add 2026-12-24 --reason "holiday"   # ein Datum (oder eine Liste), der ganze Tag, außer <von> [<bis>] ist angegeben
deploys holidays [<year>] [--country DE|AT|CH|US] [--region <Land>] [--upcoming] [--dates] [--observed] [--json]   # die gesetzlichen Feiertage eines Jahres, hier berechnet (ohne Netz): Deutschland (--region: ein Bundesland, BW … TH), Österreich, Schweiz (die Tage der meisten Kantone), USA (Bundesfeiertage am eigenen Datum; --observed ergänzt den Freitag oder Montag eines Wochenend-Datums). --upcoming: ab heute (bis ins nächste Jahr); --dates: ein Datum je Zeile. Die iPhone-App nutzt dieselben Regeln
deploys freeze add "$(deploys holidays 2027 --region BY --dates | paste -sd, -)" --reason "holiday"   # die Feiertage eines Jahres sperren
deploys schedule skip $(deploys holidays --region BY --upcoming --dates)   # oder den täglichen Deploy an ihnen auslassen
deploys freeze remove --match "fri 15:00"   # die Regel mit diesen Tagen oder diesem Datum und Beginn, damit keine Nummer veralten kann
deploys freeze remove 2 | clear         # Regel 2 entfernen (die Nummern zeigt `freeze`), oder alle
deploys deploy my-project --force "hotfix"   # im geschlossenen Fenster; der Grund kommt ins Journal
```

## Plattformen

Vercel und Render sind standardmäßig an; Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean App
Platform, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Deno Deploy, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh und Deploy-Hooks sind aus, bis `deploys providers enable <p>` sie einschaltet
([PROVIDERS.md](PROVIDERS.md), und je eine Seite in [providers/](providers/)).

```bash
deploys providers [--json]              # jede Plattform: an oder aus, eingerichtet oder nicht
deploys providers enable netlify        # an; nennt den nächsten Schritt, wenn sie noch nicht eingerichtet ist
deploys <p> list                        # seine Projekte (JSON, wo es keine Tabelle gibt)
deploys <p> autodeploy-off <name>|--all # Pushes bauen nicht mehr
deploys <p> autodeploy-on <name>        # wieder an (--all: nur, was Deploy Center ausgeschaltet hat)
deploys <p> deploy <name> [--preview]   # ein Deploy starten
deploys <p> rollback <name>
deploys <vercel|netlify|cloudflare|firebase|render> previews <project>   # neueste Vorschau je Pull Request (Cloudflare: je Branch; Firebase: je Preview-Channel, mit Ablaufzeit; Render: jede Vorschau-Instanz des Dienstes) mit URL (JSON, nur lesend)
deploys preview-links [--pr <n>|<owner/name>#<n>|--branch <b>] [--repo <owner/name>] [--all] [--project <p>]... [--markdown] [--json [--count-unreadable]]   # die Vorschau-Adresse jedes Projekts in einer Liste: die neueste fertige Vorschau je Projekt, oder mit --pr 42 dieser Pull Request über alle Projekte (--branch dasselbe für einen Branch; nicht fertige dann mit ihrem Zustand; eine Nummer gilt je Repo, bei mehreren Repos fragt es nach --repo oder owner/name#42); --all jede fertige Vorschau, nicht nur die neueste; --markdown eine Liste zum Einfügen in einen Pull Request. Die Mac-App kopiert dieselbe Liste aus der Befehlspalette (⌘K, „Vorschau-Links kopieren“). Nur lesend
deploys shot-diff <project|url> [<other url>|--preview] [--no-save] [--json]   # Bilder der Live-Seite und einer Vorschau (oder des letzten Bilds) und wie viel abweicht; oberste 1280x1600 Pixel, unsichtbarer, schon installierter Browser, nie dein Profil
deploys conflicts [--repo <owner/name>]... [--json]   # deine offenen Pull Requests, die dieselben Dateien ändern (verglichen werden die ersten 100 Dateien, gleiches Repo und gleicher Basis-Branch), mit einer vorgeschlagenen Merge-Reihenfolge: die kleinste zuerst (Zeilen hinzugefügt und gelöscht), dann die älteste. Nur Anzeige und Vorschlag: nichts wird zurückgehalten, gemergt oder rebased. Die Mac-App zeigt es in Einstellungen → Deploy, „Pull Requests, die sich in die Quere kommen“. Nur lesend
deploys overlap [--repo <owner/name>]... [--similar 0.5] [--hours 72] [--notify] [--json]   # Doppelarbeit (auch zwei, die eine Migration mit derselben Nummer in denselben Ordner legen): deine offenen Pull Requests, Sitzungs-Branches ohne einen (claude/ in den Repos von `deploys sessions`) und die Claude-Code-Sitzungen auf diesem Mac, die eine Datei teilen oder einen ähnlichen Titel haben (Jaccard der Wörter, --similar); --notify meldet jedes neue Paar einmal (Mac, DEPLOYS_NOTIFY_CMD, der Push-Webhook). Die Mac-App zeigt es unter Einstellungen → Claude, „Doppelarbeit“ ([PRS.de.md](PRS.de.md)). Nur lesend
deploys main-check [run|status|prompt <owner/name>] [--repo <owner/name>]... [--force] [--json]   # nach Merges: besteht der neueste origin/main jedes eingerichteten Repos noch die Typprüfung (`./build.sh --typecheck`, sofern die Konfiguration nichts anderes sagt)? Eingerichtet in main-check-config.json im Konfigurationsordner: {"repos": {"owner/name": {"dir": "/pfad/zum/klon", "cmd": "…"}}}. Läuft in einem temporären Worktree, einmal je main-Commit, und wartet, solange `deploys perf status` nicht grün ist (--force übergeht das). Rot: die seit dem letzten grünen main gemergten Pull Requests werden als Verdächtige genannt, eine Benachrichtigung geht raus, und `main-check prompt <owner/name>` liefert den Auftrag für eine Fix-Session. Der Worktree ist frisch, ohne installierte Pakete: `cmd` muss sie selbst installieren (`npm ci && npm run typecheck`). Ein Befehl, der nicht gefunden wird oder nicht startet (Exit 127, 126) oder länger als 20 Minuten läuft (`DEPLOYS_MAIN_CHECK_SECS`), gilt als „konnte nicht geprüft werden“ (Exit 1), nicht als rot. Nur eine Warnung, nie ein Gate: nichts wird zurückgehalten oder zurückgedreht. Ergebnis in main-check.json; auch eine Karte in Einstellungen → Deploy
deploys companion-sync [--json]   # für Repos, die doppelt gebaut werden: die Pull Requests eines Haupt-Repos, die weder einen Gegenstück-Pull-Request (nennt den Haupt-PR als owner/repo#12 oder per Adresse, oder liegt auf einem Branch gleichen Namens) noch einen Abschnitt mit einer bestimmten Überschrift (Vorgabe: Name des Gegenstück-Repos) in der Beschreibung haben. Offene und gemergte werden angesehen. Die Paare stehen in companion-sync.json im Konfigurationsordner: {"pairs": [{"main": "owner/haupt-repo", "companion": "owner/gegenstueck-repo", "section": "Companion"}]}. Nur lesend (gh); auch eine Karte in Einstellungen → Deploy
deploys siteshot <project> [--json]   # wo die Bilder liegen, die die Mac-App vor und nach dem Live-Gang von einer Seite gemacht hat, mit Zeiten, damit ein Agent sie ansehen kann (liest nur, nichts wird hochgeladen)
deploys stale-previews [--days 14] [--project <p>]... [--json]   # Vorschauen, die niemand mehr braucht: ihr Pull Request ist gemergt oder geschlossen (per gh gefragt, wenn das Repo auf GitHub liegt), oder ihr neuester Deploy ist älter als --days und sie haben keinen Pull Request. Eine alte, deren Pull Request sich nicht lesen lässt (gh nicht angemeldet, Rate-Limit, nicht GitHub), steht getrennt unter „State unknown“ (--json: why "unknown") und gilt nicht als löschbar. Löscht nichts: aufräumen beim Host. Die Mac-App prüft dasselbe unter Einstellungen → Plattformen, „Vorschauen zum Aufräumen“. Nur lesend
deploys review-queue [--all] [--no-drafts] [--project <p>]... [--markdown] [--json]   # die offenen Pull Requests der Repos deiner Projekte mit fertiger Vorschau, neueste zuerst, jeweils mit der Adresse jeder Vorschau (offene Pull Requests über gh, 5 Minuten zwischengespeichert; Vorschauen von den Hosts, die welche haben); --all auch die ohne fertige Vorschau, --no-drafts ohne Entwürfe, --markdown eine Liste zum Einfügen. Die Mac-App kopiert sie aus der Befehlspalette (⌘K, „Review-Liste kopieren“). Nur lesend
deploys <p> set-key                     # Schlüssel im Schlüsselbund speichern (liest stdin)
```

Die eigenen Befehle jeder Plattform, zum Beispiel:

```bash
deploys vercel map my-project me/my-repo main   # woraus ein Projekt deployt (--no-check: offline)
deploys vercel team [<id>]              # das Vercel-Team anzeigen oder setzen (bei Vercel geprüft)
deploys vercel team --list              # deine Teams als JSON, das gewählte markiert (das Team-Menü der App)
deploys render workspaces [--json]      # die Services nach dem Workspace (Inhaber), dem sie gehören; liest nur
deploys render blueprints [--json]      # die Render-Blueprints und ob Auto-Sync an ist; liest nur
deploys render blueprint-off <Name|exs-ID> [--dry-run]   # Auto-Sync für einen Blueprint aus, ein Push wendet render.yaml dann nicht mehr an; wieder an im Dashboard
deploys render env-groups [--json]      # Umgebungsgruppen und die Dienste, die sie nutzen; liest nur
deploys render status my-service <deploy id>
deploys render restart my-service [--yes]   # den laufenden Dienst neu starten, ohne Build; `resume` einen pausierten fortsetzen, `run-cron <cron job>` einen Lauf jetzt; ohne --yes sagt jeder nur, was er täte
deploys render suspend my-service [--yes]   # den Dienst vom Netz nehmen (Render berechnet ihn nicht mehr), bis `resume`
deploys cloudflare selftest <project> --yes   # ein echter Build: klappt das Deployen mit abgeschalteten Push-Builds?
deploys cloudflare account [<id>]
deploys coolify set-url https://coolify.example.com [--allow-http] [--cacert <file>]
deploys netlify autodeploy-off my-site [--rule-added]
deploys netlify lock|unlock my-site [--yes]   # den veröffentlichten Deploy sperren (spätere Builds gehen nicht live) oder entsperren; ohne --yes nur die Ansage
deploys hook add <name> <url> [--header 'Authorization: Bearer $TOKEN'] | remove <name> | list   # add und list nennen jede Variable, die die Header eines Hooks senden, und an welchen Host; $DEPLOYS_*-Einstellungen werden nie gesendet
# Ein https-Hook geht nur an die öffentliche Adresse, die sein Name bei der Prüfung hatte, auch über einen Proxy (er wird nach der Adresse gefragt, nicht nach dem Namen). Ein Proxy, der nur Namen annimmt: den Hook mit --allow-private hinzufügen, das schaltet die Adressprüfung ab.
```

## Team ([TEAM.de.md](TEAM.de.md))

```bash
deploys config [--json] [--refresh]     # die gültige Konfiguration und woher jeder Wert kommt
deploys config --report [--json]        # welche gemeinsamen Dateien wann gelesen wurden und wo dieser Mac vom Team abweicht
deploys config --diff [--json]          # nur, was dieser Mac anders einstellt als die geteilten Dateien: geteilter Wert, Wert hier, welche Datei
deploys team add|remove owner/repo | pin owner/repo [commit|--remove] | list | refresh | journal | ask <project>
deploys team ask <project> [--no-journal] [--json]   # welche Freigaben ein Deploy noch braucht, zum Schicken an die, die sie geben können; --no-journal schaut nur nach, ins Team-Journal kommt nichts
deploys team validate deploy-center.json    # unbekannte Schlüssel und falsche Typen, bevor du die Datei committest
deploys team validate owner/repo            # dieselbe Prüfung für die Datei, die GitHub auf dem Standard-Branch hat
deploys team explain [approvals] [--json]   # was ein Schlüssel der Datei bedeutet und annimmt (iphone.allowDeploy für einen verschachtelten); ohne Schlüssel: alle; offline
deploys team doctor   # jedes gemeinsame Repo: Anmeldung, Datei lesbar, was darin nicht stimmt
deploys team invite [me/my-repo]            # die Zeilen, die du einem Teammitglied schickst: install, team add, team doctor (installiert nichts)
deploys team ack <at|last> "rotated the key, PR 42"   # ein Nachbereitungs-Vermerk zu einem erzwungenen Deploy (Break-Glass) im Team-Journal; <at> aus team journal --json
deploys changes <project> [--days 90] [--json]   # der Change-Verlauf eines Projekts, neueste zuerst: Deploys, Rollbacks, Freigaben, --force, Abweisungen, Notizen, iPhone-Einträge, mit dem Hash der Regeln von jetzt (der `policy` jeder Journalzeile) und der Eskalationskette
deploys hygiene [--online] [--min-score <n>] [--json]   # eine Punktzahl für das, was Aufräumen braucht: Projekte (kein Deploy, kein Besitzer, keine Freigaberegel, fehlschlagend), fällige Schlüssel, mit --online ungeschützte Branches und veraltete Previews (Pull Request gemergt oder geschlossen, oder 30 Tage unberührt); keine Punktzahl, wenn kein Abschnitt angesehen werden konnte; Exit 1 unter --min-score. Liest nur
deploys freeze ics > freezes.ics            # die gesperrten Zeiten aus window.json und die gemeinsamen Freezes und quietDays aus deploy-center.json als Kalender (Wochenregeln wiederholen sich); liest nur
deploys team whoami   # dein GitHub-Login, Teams, die Rolle, die sie geben, Handy- und Break-Glass-Rechte
deploys journal verify [--expect <hash>] | head | export [--since D] [--project p] | report [--month YYYY-MM]   # siehe JOURNAL.de.md
deploys audit verify <file> [--json]   # die Hash-Kette eines Journals oder eines iPhone-Audit-Logs (das Handy schreibt das Journal-Format); Exit 1 bei einer Lücke
deploys audit import <file>   # ein Log (iPhone-Audit-Log, Journal oder Team-Journal eines anderen Macs oder die Datei von export --logs) in <config>/audit aufbewahren (0700/0600): nur wenn die Kette hält und kein Text wie ein Schlüssel aussieht; ein schon bekanntes Log kommt nicht doppelt, eine längere Kopie ersetzt die kürzere
deploys audit list [--days 30 | --since <date>] [--until <date>] [--by <login>] [--project <p>] [--action deploy,rollback] [--source mac|iphone|team] [--json|--csv|--ecs]   # wer was getan hat, aus Journal, Team-Journal (Freigaben, --force) und importierten Logs, älteste zuerst; --csv entschärft Formeln, --ecs ist eine JSON-Zeile je Eintrag mit Feldnamen des Elastic Common Schema für ein SIEM. `audit imports` listet die importierten Logs
deploys audit summary [--month YYYY-MM] [--json]   # der Monat: Einträge je Aktion und Quelle, Abweisungen, --force-Deploys, wie viele Personen
deploys audit gaps [--days 30 | --since <date>] [--until <date>] [--project <p>] [--json] [--exit-zero]   # Produktions-Deploys von Projekten, die Freigaben brauchen, ohne Freigabe 15 min davor bis 5 min danach im Team-Journal aus den Journalen und den letzten 100 Deploys der Hosts (ein --force steht getrennt, mit Begründung); Exit 1 bei einer Lücke, 3, wenn ein Host nicht für den ganzen Zeitraum gelesen werden konnte
deploys audit approvals [--days 90] [--names] [--json|--csv]   # Freigaben aus dem Team-Journal: je Projekt wie viele und die Wartezeit im Median und die längste (vom ersten „Waiting for approval“ eines Commits bis zur Freigabe), wie viele jede Person gab (nummeriert, außer mit --names); --csv listet jede Freigabe
deploys audit retention [--days 365] [--json] [--prune --yes]   # die importierten Logs nach dem Alter ihres neuesten Eintrags; --prune --yes löscht die, die älter als --days sind
deploys audit export --from <date> --to <date> [--project <p>]   # die Audit-Liste als CSV für Prüfer, nach drei #-Zeilen mit Zeitraum, Anzahl und wie man die Ketten prüft
deploys audit export --logs [--out <file>]   # Journal und Team-Journal dieses Macs in einer Datei, für `audit import` auf einem anderen Mac; importierte Freigaben und Deploys zählen bei gaps, approvals und compliance
deploys change verify [--json]          # die Hash-Kette des Team-Journals (jede Zeile trägt prevHash, wie das Deploy-Journal); Exit 1 bei einem gebrochenen Glied
deploys change breakglass [--hours 48] [--all] [--json]   # --force-Deploys ohne Folgenotiz; Exit 1, wenn einer älter als --hours ist (die Notfallregel in COMPLIANCE.md)
deploys change ack <id> "what was checked"   # die Folgenotiz eines --force-Deploys (die Id aus breakglass), im Team-Journal
deploys change sod [--days 90] [--json]  # Deploys eines eigenen Commits ohne Freigabe einer zweiten Person (Funktionstrennung; fragt GitHub nach den Autoren von allem seit dem Deploy davor)
deploys change tickets [--days 90] [--json]   # die freigegebenen und erzwungenen Deploys des Team-Journals nach Ticket gruppiert
deploys deploy <p> --ticket OPS-123     # das Änderungsticket eines Deploys nennen (oder DEPLOYS_TICKET): wird ins Team-Journal geschrieben; nötig, wenn deploy-center.json requireTicket sagt
deploys journal-tail [--project shop] [--result failed] [--lines 20] [--no-follow]   # das Journal live mitlesen wie tail -f: eine farbige Zeile je Eintrag (Zeit, Ergebnis, Plattform/Projekt, Detail), gefiltert; für einen zweiten Bildschirm. Liest nur
deploys journal prune --before JJJJ-MM-TT [--dry-run]   # ältere Zeilen wandern in journal-archive-JJJJ-MM.jsonl neben dem Journal (nichts wird gelöscht, die Kette bleibt); für ein Journal, das die App nicht kürzt, unter Linux
deploys journal backup [--keep 30] [--dir <folder>]   # eine Kopie des Journals (mit seinen Monatsarchiven und den Kommentaren der App) in config/backups (0600), vorher wie verify geprüft: eine gebrochene Kette wird trotzdem kopiert, „-broken“ genannt und gemeldet (Exit 1); keine Kopie, wenn sich nichts geändert hat; die ältesten über --keep gehen
deploys journal restore <file|name|latest> [--yes] [--allow-broken]   # eine Kopie zurück an ihren Platz, samt fehlender oder abgeschnittener Archive: ohne --yes nur, was sich ändern würde (Zeilen, wie viele wegfielen); die Kette muss halten; mit --yes wird das Journal vorher gesichert
deploys compliance [--days 90] [--json] [--exit-zero]   # wie die Deploy-Kontrollen stehen: Freigaben nötig und mit Ablauf, Freeze oder Fenster, Journal-Kette und Kopie, wer jede Zeile auslöste, --force-Deploys, Produktions-Deploys ohne Freigabe in der Nähe; je mit SOC-2-/ISO-27001-Kontrolle; Exit 1, wenn eine fehlschlägt. Eine Hilfe fürs Audit, keine Zertifizierung
deploys compliance check --profile small|agency|regulated [--file deploy-center.json] [--json] [--exit-zero]   # welche Punkte eines Profils (docs/POLICY.de.md) jedes Projekt einer Teamdatei nicht erfüllt, wie es die iPhone-App zeigt; offline, Exit 1 wenn einer fehlt
deploys compliance evidence --dir <new folder> [--days 90] [--sample 10] [--seed <n>] [--tar]   # ein Ordner für einen Prüfer: Journal-CSV, Ketten-Prüfung, Team-Journal (maskiert) und seine Kette, die geltenden Regeln, die Prüfung als JSON, eine reproduzierbare Stichprobe von Produktions-Deploys mit ihren Freigaben, --force-Deploys mit ihren Folgenotizen, Deploys nach Ticket, Verstöße gegen Sperrzeiten, die Prüfung der Schlüsselzugriffe, das Audit-Log mit importierten iPhone-Logs, README.txt mit dem SHA-256 jeder Datei; --tar: auch als ein .tar.gz
deploys project-hygiene [--days 90] [--failing-days 7] [--min-score <n>] [--json]   # die Projekte des letzten Jahres, die Aufräumen brauchen: seit --days kein Deploy (Aufräumkandidat), kein Besitzer in owners.json, in der Team-Konfiguration ohne Freigaberegel, der neueste Deploy schlug vor mehr als --failing-days fehl; eine Punktzahl (Anteil aufgeräumter Projekte). Aus Journal, owners.json und der zwischengespeicherten Team-Konfiguration, ohne Netz. --min-score: darunter Exit 1. Liest nur
deploys readonly [on|off]               # Beobachter-Modus: jeder ändernde Befehl wird abgelehnt (auch DEPLOYS_READONLY=1; readonly --json: {readonly, from})
```

## Mehr

```bash
deploys explain my-project   # warum ein Projekt (nicht) als geändert zählt
deploys diff my-project   # Commits und Dateien zwischen live und Branch, dazu der Vergleichslink auf GitHub
deploys compare shop-staging shop-prod   # zwei Projekte nebeneinander: Branch, Live-Commit, Status, Alter; Unterschiede markiert (nur lesend, --json)
deploys waiting [--out waiting.md] [--json]   # alles, was gemergt und nicht live ist, als ein Markdown-Bericht zum Einfügen: Commits, Risiko und Pull Requests je Projekt; --json: die Zeilen von `changed --json`, riskanteste zuerst
deploys cab [--markdown] [--json]       # was auf den Deploy wartet, sortiert wie ein Change Advisory Board es liest (ITIL): Notfall (ein Titel sagt hotfix, emergency, urgent, incident, SEV-1/2, P0), normal (Risiko unbekannt, Migrationen, Konfiguration, Umgebungsdateien, Laufzeit, Workflows, API-Beschreibungen, ein Revert, ein großer Diff oder mehr als 50 Dateien), Standard (der Rest: geringes Risiko oder nur Abhängigkeiten); je mit den Freigaben, die die Team-Konfiguration verlangt. --markdown: zum Einfügen (fremde Titel entschärft). Die iPhone-App nutzt dieselben Regeln. Liest nur
deploys control list|send|abort|clean    # Claude-Code-Sitzungen auf diesem Mac (Plugin-Option session_control): hängende finden, bei ihrem nächsten Schritt eine Nachricht schicken, einen hängenden Test beenden (--yes)
deploys hook-stats [--days 7] [--hook <name>] [--json] | --setup   # wie oft deine Claude-Code-Hooks (perf-gate, stale-guard, eigene) blockiert, gewartet oder gefragt haben, aus den Zeilen, die integrations/hooks/hook-log.sh in hook-events.jsonl schreibt: je Hook und Entscheidung, je Tag, die häufigsten Gründe; --setup zeigt die Einträge für die Einstellungen ([CLAUDE-CODE.de.md](CLAUDE-CODE.de.md)). Nur lesend
deploys approvals [--min 2] [--notify] [--json]   # die Claude-Code-Sitzungen auf diesem Mac, die gerade auf deine Freigabe oder Antwort warten (Herzschläge des Plugins und Marken von hook-log.sh); --notify meldet jedes Warten ab --min Minuten einmal über die Wege von `deploys notify` (Mac, DEPLOYS_NOTIFY_CMD, der Push-Webhook aufs Telefon). Gibt nichts frei
deploys control list --json   # je Sitzung auch waitingS: wie lange eine, die ihren Zug beendete, auf dich wartet (die Liste sagt „waits for you 12 min“)
deploys control list   # eine Sitzung, die auf deine Antwort auf eine Berechtigungsfrage wartet, ist mit ? markiert (asking in --json); Deploy Center beantwortet sie nie
deploys control watch [--every 5]   # die Sitzungsliste alle paar Sekunden neu bis Strg-C (--count N für Skripte, --json: ein Array je Runde; --stuck, --waiting und --folder wie bei list)
deploys control alert                  # eine Desktop-Mitteilung je hängender Sitzung, mit ihrem Ordner; dasselbe Hängen nur einmal (watch --notify führt es jede Runde aus; keine in den DEPLOYS_CONTROL_QUIET-Stunden, z. B. 22-7)
deploys control list   # auch CPU und Speicher je Sitzung (cpu, mb in --json): ihr Claude-Code-Prozess und was darunter läuft, wie in deploys local-sessions
deploys control clean --days 1   # Einträge von Sitzungen, die vor über einem Tag endeten; deploys nightly run tut das auch; jede hinterlässt eine Zeile für den Verlauf
deploys control alert --waiting-min 30   # auch einmal je beendetem Zug, der über 30 Min auf dich wartet („shop: done, waits for you for 31 min“); aus, solange nicht gesetzt
deploys control loops [--n 3] [--min 10] [--json]   # Sitzungen, die sich im Kreis drehen, mit oder ohne Plugin: derselbe Fehlertext (Zahlen abgesehen) oder derselbe Werkzeugaufruf 3-mal innerhalb von 10 Minuten (DEPLOYS_CONTROL_LOOP_N, DEPLOYS_CONTROL_LOOP_MIN); `list` markiert sie mit ↻ (`--loops`: nur diese, Exit 1), `alert` meldet jede einmal. Nur angezeigt ([CLAUDE-WATCH.md](CLAUDE-WATCH.md))
deploys control alert --asking-min 10   # auch einmal je Berechtigungsfrage, die über 10 Min offen ist (Standard): „shop: a permission question is open for 12 min (answer it in the session)“; Deploy Center beantwortet sie nie
deploys control history --days 7 [--summary] [--csv]   # nur, was in den letzten 7 Tagen endete; --csv: eine Tabelle für eine Tabellenkalkulation; --summary endet mit einer Summe
deploys control history [--last N] [--folder shop]   # die Sitzungen, die endeten und aufgeräumt wurden: Ordner, Start, Dauer, Werkzeugaufrufe und Eingaben (nur lesend)
deploys control history --summary --last 200   # je Ordner: Sitzungen, Zeit, Werkzeugaufrufe und fehlgeschlagene, die meiste Zeit zuerst
deploys control nudge [--yes]            # Sitzungen anstoßen, die von selbst hängen: „nicht wiederholen“ an eine, die denselben Aufruf 4-mal macht, ein Bash-Aufruf über seinem Limit wird beendet; 30 Min später immer noch kein Schritt: Journal (stalled) und eine Mitteilung. Nie eine, die auf deine Antwort wartet oder deren Zug endete: Die liest eine Nachricht erst, wenn du dort tippst. Ohne --yes nur Anzeige
deploys control watch --nudge   # dasselbe in jeder Runde; nudge --on-stop on: der Plugin-Hook lässt einen Zug, der gleich nach der Ankündigung seines nächsten Schritts endet, einmal weitermachen
deploys control show <session>         # alles zu einer Sitzung: Ordner, Zustand, Schritte, Bash-Aufrufe mit PID und Alter, ihr Limit, ungelesene Nachrichten, die letzte Übergabe (nur lesend)
deploys control log <session> [--last N]   # was Deploy Center dieser Sitzung übergeben hat, wann und bei welchem Schritt (nur lesend)
deploys control unsend <session>   # die Nachrichten zurückziehen, die diese Sitzung noch nicht gelesen hat (list zeigt, wie lange eine wartet: pendingS)
deploys control list --stuck [--folder shop]   # nur hängende Sitzungen (Exit 1, solange eine hängt, für Skripte) oder nur die eines Ordners
deploys control list --failed [--folder shop]   # nur laufende Sitzungen mit mindestens einem fehlgeschlagenen Werkzeugaufruf
deploys control list --waiting   # nur Sitzungen, die auf dich warten: ihr Zug endete oder eine Berechtigungsfrage ist offen (Exit 1, solange eine es tut)
deploys control limit xcodebuild 60     # ein Bash-Aufruf, dessen Befehl das Wort enthält, gilt nach 60 Min als hängend; ohne Argumente: die Regeln (eingebaut: xcodebuild 45, docker build 30 ...; passen mehrere Wörter, gilt das größte Limit); <word> --unset
deploys control count [--json]   # nur die Zahlen: „2 live · 1 stuck · 1 waiting“ für eine Statusleiste oder tmux; --json: live, working, waiting, asking, stuck, pending
deploys notes my-project   # dasselbe als Release-Notes (Markdown)
deploys notes my-project --format slack   # slack, markdown oder html, nach Art gruppiert (Features, Fixes, Sicherheit, Doku)
deploys notes my-project --since v1.4.0  # alles seit diesem Commit oder Tag statt seit dem Live-Stand (für ein Release)
deploys history my-project [n]   # die letzten n Deploys
deploys history my-project 30 --failed   # nur die fehlgeschlagenen unter den letzten 30
deploys logs my-project [lines] [--follow]  # das Ende des neuesten Build-Logs; --follow liest es erneut (DEPLOYS_FOLLOW_EVERY), bis der Build endet
deploys rollback my-project [<id>]   # Produktion auf den Deploy davor zurück, auf welcher Plattform auch immer (fragt erst [y/N]; ein Skript gibt --yes mit; zuerst --dry-run ausführen)
                                        # ein Rollback merkt sich den abgelösten Commit (rolled-back.json): deploy-changed, die Zeitpläne, Autoship und „Alles deployen“ lassen genau diesen Commit aus, bis ein neuer da ist; `deploys deploy my-project` startet ihn trotzdem
deploys rollback my-project --dry-run   # auf welchen Deploy es zurückginge (ID, Commit, Alter, ob er live war) und was jetzt live ist; nichts geht zurück, auch im Beobachter-Modus (--json)
deploys pin my-project --live ["before the refactor"]   # den Commit des neuesten Live-Deploys, der geklappt hat, als bekannt gut merken (oder `pin mein-projekt <sha>`); `rollback --dry-run` und die Rollback-Frage der App nennen ihn; `pin` listet alle, `pin mein-projekt --remove` vergisst einen (pins.json)
deploys pin restore my-project [--yes]   # zurück zum gemerkten Stand: ein Rollback auf dessen Deploy, wenn das Journal die Deploy-ID kennt und die Plattform darauf zurückrollen kann, sonst ein neuer Build dieses Commits (deploy --sha); ohne --yes sagt es nur, was es täte
deploys why my-project [--offline] [--json]   # warum es nicht live ist, eine Prüfung pro Zeile: Beobachter-Modus, ignore, snooze, lock und limit, das Deploy-Fenster, ein fehlgeschlagener neuester Deploy, ein geplantes deploy-at, ein claim und (ohne --offline) ob es überhaupt Neues gibt und eine Halte-Regel; jeder Grund mit dem Befehl, der ihn aufhebt. Ist der Live-Commit der Branch-Kopf (oder ändern die wartenden Commits nichts unter seinem Ordner), heißt es „is up to date: nothing new to deploy“ (aktuell), und das zählt nicht als Blockade. Nur lesend, Exit 0; die Details der App zeigen dasselbe
deploys eta [my-project ...] [--days 90] [--json]   # wie lange die wartenden Deploys dauern (ohne Namen: was `changed` listet), aus der mittleren Build-Zeit jedes Projekts im Journal: nacheinander und gleichzeitig; ein Projekt ohne gemessenen Build zählt mit dem Median der anderen. Die Deploy-Frage der App sagt dasselbe („etwa 4 Min.“)
deploys since [--peek] [--hours N] [--json]   # was seit dem letzten Blick passiert ist (beim ersten Mal: die letzten 24 Stunden): Deploys, die live gingen, Terminal-Starts ohne Ausgang, Fehlschläge, Rollbacks, erzwungene und abgebrochene Starts, Notizen und was jetzt scheitert; offline, aus dem Journal. Die Marke (since-mark) rückt auf jetzt, außer mit --peek; --hours schaut so weit zurück und lässt sie stehen. Nach 8 Stunden Pause sagt die App dasselbe einmal als Hinweis
deploys repo-match my-project | --all [--json]   # aus welchem deiner GitHub-Repos (und dem deiner Organisationen, über gh) ein Projekt ohne Git-Quelle am ehesten deployt, die besten drei nach Namen mit Punktzahl; --all nimmt jedes Projekt ohne Repo. Verknüpft nichts: es nennt `deploys vercel map`, und der Dialog „Mit Repo verknüpfen“ der App zeigt dasselbe als Knöpfe
deploys cancel my-project [<id>]        # einen laufenden Build stoppen, auf jeder Plattform
deploys metrics --out /var/lib/node_exporter/deploys.prom   # wartende Commits, Alter, Fehler als Prometheus-Text
deploys github host [<host>|--clear]    # der GitHub Enterprise Server, den jeder gh-Aufruf fragt; ohne Angabe: der gerade benutzte (GITHOSTS.md)
deploys bitbucket set-token              # ein Bitbucket-Token in den Schlüsselbund (liest von stdin; GITLAB.de.md; forget-token entfernt ihn)
deploys gitlab set-token                 # ein GitLab-Token in den Schlüsselbund (liest von stdin; GITLAB.de.md)
deploys costs [days]   # Vercel-Kosten pro Tag (nur Vercel); nennt je Dienst und Projekt, was deutlich über dem Üblichen liegt (3-fach des Medians der 14 Tage davor und $1 mehr; braucht 8 Tage), ebenso `deploys morning`
deploys simulate [--days 30]            # Schätzung: Auto-Deploy einen Monat vs. einmal am Tag (siehe SAVINGS.de.md)
deploys ledger                          # Schätzung: gesparte Builds und Geld seit Auto-Deploy aus ist
deploys ledger --project web   # nur ein Projekt (simulate und ledger; auch --platform vercel)
deploys ledger --card saved.svg         # die Summen als Karte zum Teilen (SVG, 1200×630, ohne Projektnamen)
deploys price set vercel 0.008          # dein Preis für eine Build-Minute, wo keine Abrechnung ihn nennt (prices.json)
deploys budget set 50 [--strict]        # deploy-changed --yes stoppt, bevor es 50 $ im Monat überschreitet (Vercel-Abrechnung, dazu Renders Build-Minuten, wenn `deploys price set render` gesetzt ist); ohne eins warnt `budget` in deploy-center.json nur
deploys team-budget set team_abc123 20 --name "Shop team"   # eine Monatsgrenze je Vercel-Team neben dem gemeinsamen Budget; `deploys team-budget` zeigt Ausgaben und Prognose je Team, warnt nahe (--warn 80) und darüber, Exit 1 darüber (nur eine Warnung: hält nichts an)
deploys project-budget set shop 10       # eine monatliche Warnlinie je Projekt, aus der Prognose von `deploys forecast`; `deploys project-budget [--warn 80] [--json]` zeigt jede, Exit 1 darüber (nur eine Warnung: hält nichts an); `set group:acme 15` ist eine Linie für alle Mitglieder dieser `deploys group` (ein Kunde)
deploys share [--project shop] [--demo]  # was rot ist und was wartet als ein maskierter Markdown-Block für Chat oder Ticket; --demo ersetzt die Projektnamen, --offline liest nur das Journal
deploys quiet-hours [--days 60]          # die Stunden der Woche ohne Deploy, als `deploys freeze add`-Zeilen zum Kopieren (nur gezeigt, nichts wird geschrieben)
deploys deploy-diff shop 2 1             # zwei Deploys eines Projekts aus dem Journal (1 = der neueste, oder ein Commit-Anfang): Abstand, Commits und Dateien, Migrationen und Lockfiles genannt; --markdown für ein Ticket oder einen Pull Request
deploys double-builds [--days 30]        # derselbe Commit eines Repos auf zwei Plattformen oder von zwei Projekten gebaut; Exit 1, wenn es einen gibt
deploys rebuilds [--days 30] [--min 2]     # die Commits, die ein Projekt mehrfach gebaut hat (jeder Wiederlauf kostet Build-Minuten), aus dem Journal; nur lesend
deploys issue-report [--out report.md]  # Version, System, Werkzeuge, Plattformen und doctor als ein Markdown-Block für einen Fehlerbericht; Schlüssel maskiert, Home als ~, keine Projektnamen; sendet nichts
deploys asof 7d [--project shop]         # was vor 7 Tagen (oder 36h, oder an einem Datum) live war und was seitdem live ging, je Projekt, aus dem Journal
deploys error-kind shop                  # die Art eines Build-Fehlers nach festen Regeln (Speicher, Lockfile, fehlendes Modul, Typen, Variablen …) mit der üblichen Lösung; offline, auch `--stdin`; Exit 1, wenn nichts passt
deploys spikes [--days 30] [--factor 3]  # Tage, an denen ein Projekt viel öfter gebaut hat als sonst; Exit 1, wenn es einen gibt
deploys host-compare [--price netlify=0.007]  # die Build-Minuten je Projekt und Monat (Journal), bepreist für jede Plattform mit bekanntem Preis; eine Schätzung nur der Minuten
deploys tag-live shop [--yes]            # ein Git-Tag auf GitHub für den Commit, den der neueste Deploy live brachte (deploy-shop-<UTC-Zeit>; --name wählt); ohne --yes sagt er nur, was er täte. Lehnt ab, wenn der Host diesen Commit nicht ausliefert
deploys who shop [--limit 5] [--json]    # wer die letzten Deploys eines Projekts gestartet hat, von wo und welcher Commit (Journal dieses Rechners, dazu die Person, die der Host beim neuesten nennt); "not recorded", wenn das Journal keinen Namen hat
deploys thanks shop [--yes]              # ein Herz an jedem freigegebenen Pull Request, den der neueste Deploy live brachte, für die Person, die freigab; schreibt nur mit --yes
deploys approval-wait [--hours 4] [--remind [--yes]] [--json]   # Deploys, die länger als das auf eine Freigabe warten, und auf wen; --remind --yes fragt im Team-Chat noch einmal (je Commit und Spanne einmal); Exit 1, wenn etwas wartet
deploys comment-live shop [--yes]        # „Live auf … seit …" an jedem Pull Request, den der neueste Deploy live brachte, einmal je Pull Request und Commit; ohne --yes nur die Liste. Gleiche Prüfung wie tag-live
deploys check-run shop [--name <name>] [--yes]       # ein GitHub-Check-Run auf dem Branch-Kopf: neutral „Not live, 3 commits waiting“, grün sobald live (auch frühere neutrale). Checks schreiben darf nur eine GitHub App: in Actions deren GITHUB_TOKEN mit `checks: write`, sonst ein Installations-Token in GH_TOKEN; ohne --yes sagt es nur, was es setzen würde
deploys commit-status shop [--yes]       # der Commit-Status "deploy-center/live" auf dem Commit, den der neueste Deploy live brachte, für Branch-Regeln und Werkzeuge, die Status lesen (--context benennt um); ohne --yes sagt er nur, was er täte
deploys comment-next shop [--yes]        # vor dem Deploy: „geht mit dem nächsten Deploy live" an jedem wartenden Pull Request, einmal; ohne --yes nur Liste
deploys savings-card [--svg]             # übersprungene Builds und gespartes Geld seit Auto-Deploy aus ist (deploys ledger) als Karte zum Teilen; nur Summen, keine Namen
deploys error-watch shop [--minutes 10]  # nach einem Deploy neue Fehlerzeilen im Laufzeit-Log zählen; Exit 1 über --max 5, Exit 3, wenn das Log nach dem ersten Mal nicht mehr lesbar war (rollt nichts zurück)
deploys new-projects [--peek]           # Projekte, die seit dem letzten Blick auf einer Plattform dazukamen, und ob ein Push sie deployt; Exit 1, wenn einer es tut
deploys rollback-prs shop [--to 3]       # die Pull Requests, die ein Rollback wieder aus der Produktion nähme, aus dem Journal; rollt nichts zurück
rollt nichts zurück
deploys rollback-prs shop --revert 12 --yes   # den Revert-Pull-Request zu #12 öffnen (dein eigener PR: bei autoMerge mergt ihn der nächste Durchlauf)
deploys checklist shop --after           # die Punkte für nach dem Deploy (anlegen als after:shop oder after:*)
deploys checklist kind "Add a column for the invoice number" --git   # die Art einer Aufgabe (migration, auth, ui, build-fix, api, docs oder small) aus Text und geänderten Dateien, und ihre Checkliste; `checklist kinds` listet sie
deploys error-kind --failing             # die Fehlerart für jedes Projekt, das gerade scheitert, eine Zeile je Projekt
deploys share --copy                     # derselbe Text, zusätzlich in der Zwischenablage (pbcopy, wl-copy oder xclip); `issue-report --copy` ebenso
deploys quiet-hours --apply [--yes]      # die vorgeschlagenen ruhigen Stunden als Sperrzeiten in window.json eintragen (nur mit --yes; eine Sperre macht Deploys seltener)
deploys triggers                        # Builds, die niemand von hier gestartet hat, deployende Workflows, Blueprints
deploys details <owner/repo> [<live sha>] [<branch>]  # ein Repo im Detail: Commits, die nicht live sind, ihre PRs und Dateien, CI, offene PRs, in den Commits genannte Issue-Schlüssel (ENG-123) (JSON)
deploys github-budget                   # die GitHub-API-Aufrufe, die in dieser Stunde noch frei sind (ein Satz im Terminal; JSON bei Umleitung oder mit --json)
deploys where                           # Konfigurationsordner, Version, Schlüsselquelle, Logins (--json: Version, Pfade, Anbieter, Logins als ein Objekt)
deploys where --support                 # ein Markdown-Block für ein Issue: Versionen, System, welche Logins gehen; ohne Namen und Schlüssel
deploys compact [status|set <tokens>|off|apply] [--json]   # ein Auto-Compact-Limit für jedes gespeicherte Claude-Konto (in die settings.json jedes Kontoordners geschrieben)
deploys autofix [--dry-run]             # siehe AUTOFIX.md
deploys autofix engine [local|cloud]    # wo der Fix läuft: auf diesem Mac (Standard) oder in der Cloud-Routine
deploys autofix --only vercel my-project   # genau diesen einen Fehler jetzt
deploys autofix --only vercel my-project --again   # noch einmal übergeben, wenn eine Sitzung ohne Fix-PR endete, frühestens 90 Minuten nach der letzten Übergabe
deploys autodeploy allow vercel my-project 4   # Auto-Deploy für 4 Stunden an (siehe GUARD.de.md)
deploys autodeploy allowed | revoke vercel my-project   # Auto-Deploy befristet wieder an (1–168 h)
deploys guard [--dry-run] | status | schedule on|off   # Auto-Deploy aus, wo er ohne Freigabe an ist
deploys guard report [--days N] [--json]   # wie oft der Wächter eingegriffen hat, aus dem Verlauf der 90 Tage (nur Zähler, keine Kosten)
deploys perf status [--json]   # wie voll der Mac ist: grün, gelb, rot, und die größten Verbraucher (PERF.de.md)
deploys perf history [--since 6h] [--json|--csv|--summary]   # Minuten grün, gelb und rot, Spitzen und was den Mac gefüllt hat (PERF.de.md)
deploys perf export [--day YYYY-MM-DD] [--out <file>|-] [--lang en|de]   # ein Tag als statische HTML-Seite, ohne Namen und Pfade
deploys perf usage [--today|--days 7] [--json]   # die Claude-Code-Sitzungen, Projekte und Apps mit der meisten Mac-Zeit (CPU, GB-Stunden, Testläufe)
deploys perf commands [--days 7] [--json]   # tsc, vitest, next build …: Median- und P95-Zeit, CPU, RAM-Spitze und das Gewicht im Gate gegen das gemessene
deploys perf causes [--since 24h] [--json]   # was die roten Minuten und Lastspitzen ausgelöst hat
deploys perf at 14:32 [--json]          # was damals lief: Check-Läufe, Ursachen, Stopps, Journal (auch "2027-01-31 14:32")
deploys perf builds [--days 7] [--json]   # Deploys und Builds aus dem Journal mit der Last des Macs bei ihrem Start
deploys perf gate-stats [--days 7] [--json]   # die Lastbremse: Befehle je Tag, wie viele wie lange gewartet haben, heute verlorene Zeit, die Schlange, ein Vorschlag für maxChecks
deploys perf balance [--days 7] [--json]   # was gestoppt, pausiert und beendet wurde und was es gebracht hat, MCP-Server, die niemand nutzt, ausgelastete Kerne, Nachtanteil
deploys perf calibrate [--days 14] [--json]   # waren Check-Läufe auf einem gelben oder roten Mac wirklich langsamer? Grenzen, die passen würden
deploys perf metrics                    # die Last des Macs im Textformat von Prometheus, ohne Namen
deploys perf advice [--json]            # ein voller Testlauf jetzt oder später, und warum
deploys perf warn [--json]              # was gleich schiefgeht (bald rot, Drosselung, ein Leck, eine volle Platte), mit der Ursache; on|off, quiet 22-7|off, red-message on|off
deploys perf bench [--pad on|off] [--json]   # 50 Sekunden Volllast und eine Punktzahl, nur solange der Mac grün ist; history: das Beste aus 90 Tagen, mit und ohne Kühlpad; monthly on|off
deploys perf battery [--json]           # Ladezyklen und Kapazität je Woche, und ob der Akku am Netzteil leer wird
deploys perf stacks [--days 7] [--json]   # Speicher jedes Docker-Stacks über die Zeit, die virtuelle Maschine, offene Simulatoren, Trefferquote des Build-Caches
deploys perf cloud [--days 30] [--json]   # in die Cloud verschobene Sitzungen, Build-Zeit hier und beim Hoster, Strom in kWh (Preis 0,30), welche Sitzungen man verschieben sollte
deploys perf selftest [--json]          # unsere Zahlen neben dem, was `top` sagt; Exit 1, wenn eine nicht stimmt
deploys perf gate -- npm run verify   # einen schweren Befehl nur starten, wenn Platz ist (perf wait: ohne Befehl)
deploys night-queue add -- xcodebuild -scheme MyApp test   # schwere lokale Läufe warten aufs Nachtfenster (01:00-06:00) und laufen nacheinander mit voller Last (`schedule on`, `run --yes`); Ergebnisse ins Journal, ein Fehler wird zur Fix-Aufgabe (list, remove, clear, window, autofix; PERF.de.md)
deploys perf brake pause 30m   # schwere Befehle für eine Weile sofort starten lassen (perf brake on: now)
deploys perf clean [--yes] [--dev]   # verwaiste Dev-Prozesse und Test-Browser; ohne --yes ein Probelauf
deploys perf reap [--all] [--yes] [--pid N]   # hängende und verwaiste Prozessbäume nach Klasse (PERF.de.md)
deploys perf consumers | docker | stop <stack> --yes | wake <stack>   # Docker-Stacks, Simulatoren, Caches
deploys perf shed [--yes]   # ungenutzte Dev-Server (Regel S), nur bei Speicherdruck gestoppt (PERF.de.md)
deploys perf mcp [--days 7] [--json]   # MCP-Server nach Name: Speicher, Sitzungen, Werkzeugaufrufe, wo sie aus sein könnten
deploys perf finished [--yes]   # Dev-Server archivierter oder fertiger Sitzungen und gemergter Branches (PERF.de.md)
deploys perf maint [--yes] [--json]   # wöchentliche Pflege, die der perf-Agent erledigt: eigene Logs, Docker/OrbStack-Images und -Cache, DerivedData, pnpm/npm/brew (PERF.de.md)
deploys perf install [--reap] [--clean] [--docker] [--shed] [--stop-finished] [--pause-checks] --yes | uninstall | hook   # der launchd-Agent; der Eintrag des Claude-Code-Hooks
deploys cloud-fit [--json]               # lokale Claude-Code-Sitzungen, die nichts von diesem Mac brauchen (kein Xcode, Simulator, lokale DB): könnten in die Cloud
deploys build-cache setup vercel --team <slug>   # ein Turborepo-Remote-Cache für Mac, Cloud-Sessions und Nachtläufe (Vercels kostenloser oder `setup self --url`); Token: `pbpaste | deploys build-cache set-token` (Schlüsselbund); on|off <owner/repo>, exec -- <befehl>, env, cloud, check, status (PERF.de.md)
deploys local-sessions [--json]          # Claude-Code-Sitzungen auf diesem Mac: zusammen gestartete Aufgaben in einem Repo, Zwillinge, Leerlauf (LOCAL-SESSIONS.de.md)
deploys local-sessions stop <pid> --yes   # eine Sitzung beenden (ihre Transcript-Datei bleibt); ohne --yes nur, was sie täte
deploys desktop-sessions [--json]   # die Code-Sitzungen der Desktop-App je Konto: fertig, aber noch nicht archiviert (LOCAL-SESSIONS.de.md)
deploys desktop-sessions today [--json]  # heute fertig gewordene Claude-Sitzungen (auch archivierte): Zeit, Titel, Projekt, Kurzfassung, PRs; Leiste „Heute erledigt“ im Hauptfenster
deploys desktop-sessions close [--idle-hours N] [--yes]   # beendet den Prozess fertiger Sitzungen, die N Stunden im Leerlauf sind (Standard 4); ohne --yes nur Liste; archiviert nichts (LOCAL-SESSIONS.de.md)
deploys desktop-sessions nudge on|off   # der Schalter, Sitzungen im Leerlauf am Laufen zu halten, in nudge.json (LOCAL-SESSIONS.de.md)
deploys desktop-sessions wake on|off|status   # alle 10 Minuten (launchd; standardmäßig aus): ein „weiter“ in den Posteingang gestoppter Sitzungen (Limit, API-Fehler, abgebrochen; nie eine, die du gestoppt hast), sobald das Limit zurückgesetzt ist oder wakeAfterMin (30) vorbei ist; es startet sie nicht (LOCAL-SESSIONS.md)
deploys desktop-sessions wake run [--yes] [--json]   # welche Sitzungen jetzt fällig sind und wann; --yes legt das „weiter“ ab (was der Job ausführt)
deploys desktop-sessions warn on|off|status   # eine Mitteilung je Claude-Konto, dessen Auto-Archivieren nach einem PR-Merge aus ist; erneut erst, wenn es zwischendurch an war (standardmäßig aus; LOCAL-SESSIONS.md)
deploys local-sessions set max-local 30 | bundle-to 3 | burst-min 10 | idle-min 60   # gelbe Zahl, was als gleichzeitig gestartet zählt, Leerlauf
deploys ai explain|notes|ship my-project   # Claude fragen (eigener Anthropic-Schlüssel): warum ein Build scheiterte, Release-Notes, ob es sicher ist
deploys scan start owner/repo   # Claude Code auf diesem Mac sucht Fehler und öffnet eine Fix-PR (mergt nie)
deploys scan status | list | log <id>   # installiert und angemeldet, die neuesten Scans, ein Bericht
deploys check start owner/repo [branch]   # OSV-Scanner, gitleaks und Semgrep auf einer frischen Kopie, auf diesem Mac; GitLab: gitlab.com/gruppe/name (SCAN.de.md)
deploys nightly history [--limit N]   # die letzten Läufe: wann, Repos, neue Funde, Fehler (auch --json)
deploys nightly schedule on [HH:MM]   # der Check über jedes Repo jede Nacht, nur neue Funde zählen; `nightly fix on`: Claude öffnet Fix-PRs (SCAN.de.md)
deploys nightly-tests on <owner/repo> | --all   # jede Nacht je Repo eine Cloud-Session: voller Test des Branches (Lint, Typecheck, Test, Build), echte Fehler fixen, ein PR; Zeiten verteilt über 00:00-06:00 (`window`), gesendet von `deploys tasks` mit dem gerade aktiven Claude-Account (list, sync, off, prompt, status --json; auch `deploys nightly tests`)
deploys check show <id>   # die Funde, Geheimnisse geschwärzt
deploys check-sarif <id> [--out f.sarif] # dasselbe als SARIF 2.1.0 für GitHub Code Scanning; die Stellen geleakter Schlüssel nur mit --with-secrets. Sendet nichts
deploys overview [--no-prs] [--json]  # je Repo die Funde aller Prüfungen und die Fix-Pull-Requests (nur lesend)
deploys overview refresh              # speichert einen neuen Blick: erst was auf diesem Mac liegt, dann die Pull Requests; nur einer gleichzeitig
deploys findings owner/repo [--all] [--json]   # jeder Fund eines Repos mit Fingerabdruck, seit wann und was daraus wurde (SCAN.md)
deploys findings set owner/repo <fp> ignored|falsePositive|accepted|open [--note <text>]   # deine Entscheidung zu einem Paket- oder Code-Fund; open nimmt sie zurück
deploys config [--json] [--refresh]     # die gültige Konfiguration und woher jeder Wert kommt
deploys config --report [--json]        # welche gemeinsamen Dateien wann gelesen wurden und wo dieser Mac vom Team abweicht
deploys ai ask my-project --question "will this run a migration?"   # deine eigene Frage; ihre Commits und das Log gehen mit
deploys ai slow my-project   # warum seine Builds lange dauern (ai risk = ai ship)
deploys autofix --preview --only vercel my-project --json   # was eine Übergabe senden würde; sendet nichts
deploys team init me/my-repo > deploy-center.json   # eine gemeinsame Konfiguration aus den Einstellungen dieses Macs (schreibt selbst nichts)
deploys team propose me/my-repo            # dieselbe Datei, geprüft; mit --yes ein Draft-Pull-Request, der sie hinzufügt (eine vorhandene deploy-center.json bleibt unberührt)
deploys schedule daily 09:00 [--when-green] [--by-rules]   # deploy-changed --yes einmal am Tag (launchd oder Cron-Zeile)
deploys schedule daily 03:00 --when-green --skip-failed --between 03:00-05:00   # nachts gesammelt: was am selben Commit gescheitert ist, wartet; ein Lauf, den launchd zu spät startet (Mac schlief), startet nichts
deploys schedule daily 09:00 --weekdays   # nur Montag bis Freitag
deploys schedule daily 03:00 --name night --only my-project   # ein weiterer täglicher Deploy mit eigener Zeit und eigenen Optionen; `schedule off --name night` beendet ihn, `schedule off` beendet alle
deploys schedule skip-next [--days 3]   # der nächste Lauf (oder die nächsten 3) des täglichen Deploys startet nichts, der Job bleibt an (ein Feiertag); `schedule status` nennt die Tage, `schedule skip-clear` nimmt es zurück
deploys schedule skip 2026-12-24 2026-12-31   # feste Tage (Feiertage) starten nichts, der Job bleibt an; `--undo` nimmt einen Tag zurück, `schedule skip-clear` alle
deploys agenda [--days 7] [--json]      # alles Geplante, das Nächste zuerst: täglicher Deploy (mit ausgelassenen Tagen), prepare, deploy-at, der nächtliche Check; ein Lauf, der bei geschlossenem Deploy-Fenster deployen würde, ist mit der Regel als CLOSED markiert
deploys agenda --zones [America/New_York,Asia/Tokyo]   # jede Zeit auch in diesen Zonen (ohne Namen: die aus zones.json); --json: zones
deploys deploy-at shop 18:00 --yes        # ein Deploy später (oder +2h, oder "2026-12-24 18:00", höchstens 7 Tage voraus): das --yes von jetzt gilt für den Commit von jetzt; ein verschobener Branch oder eine verpasste Zeit (--grace 30m) startet nichts, ein nicht lesbarer Host wird bis dahin erneut gefragt; list, cancel <p>, --any-commit
deploys autoship on | off | status          # selbst deployen, wenn jeder wartende Commit auf deine Muster passt (autoship.json; standardmäßig aus)
deploys autoship run --dry-run              # jetzt einmal prüfen: was würde starten, warum wartet der Rest (run --yes deployt)
deploys schedule every 30m [--skip-failed] [--wait-for-window 3h]   # stattdessen alle 15 Minuten bis 24 Stunden deploy-changed --yes, mit den Optionen von schedule daily (standardmäßig aus; ersetzt das tägliche, und das tägliche ersetzt es); `schedule every off`, `schedule every status [--json]`
deploys schedule off | status [--json]   # aus: der tägliche und der Intervall-Deploy; `status --json` hat `every` {minutes, args, scheduled}
deploys jobs [--json]                    # jeder Hintergrundjob (Auto-Deploy, prepare, autoship, prs, autofix, tasks, guard, nightly, morning, repos, rescue, clean, perf, disk, Einstellungs-Sicherung und mehr): an oder aus, und ob er deployen oder mergen kann
deploys jobs deploy-every on | off       # ein Job an oder aus: führt den eigenen Befehl des Jobs aus (hier `schedule every 1h` und `schedule every off`); alle außer opus-saver sind aus, bis man sie einschaltet
deploys prs set cloudResolve on          # Konflikte, die `prs run` hier nicht lösen kann, gehen an eine Claude-Routine (`prs cloud routine <trig_id>`, `prs cloud set-token`, `prs cloud prompt`, `prs cloud status [--json]`; DEPLOYS_PRS_ROUTINE_TOKEN; standardmäßig aus; [PRS.md](PRS.md))
deploys prs set cloudTypecheck off       # standardmäßig an: Ein gelöster Merge-Konflikt wird erst gemergt, wenn ein Vercel-Preview-Build des Branches grün ist; ein roter geht an die Routine oder wird hier behoben; kein Vercel-Projekt oder kein Ergebnis nach 2 Stunden: wie bisher gemergt ([PRS.md](PRS.md))
deploys ship-dates [--json]              # offene Pull Requests mit einem Tag zum Live-Gehen (Label `ship:2026-12-01`), fällige zuerst; nur eine Liste: was warten muss, bleibt ein Entwurf; Exit 1, wenn einer fällig ist
deploys prs set readyDrafts on           # `prs run` markiert deine Entwurfs-Pull-Requests als bereit, spätere Durchläufe prüfen und mergen sie wie die anderen; nicht `rescue/`-Branches und Branches, an denen gerade eine Claude-Code-Sitzung auf diesem Mac arbeitet (Standard: aus; [PRS.md](PRS.md))
deploys speed on | off | status [--json]   # der Speed-Modus für einen PR-Rückstau (standardmäßig aus): Runden ohne Pause, ein Worker je Repo (so viele gleichzeitig wie CPU-Kerne, eine Sperre je Repo), keine Obergrenzen; nach einer Runde, die gemergt hat: Autofix ohne Obergrenzen (`deploy-changed --yes --skip-failed` nur mit `speed set deploy on`, standardmäßig aus); wartet nur, solange Speicher oder Swap knapp sind ([PRS.md](PRS.md))
deploys speed log [-n N] [--follow] [--json] [--day YYYY-MM-DD]   # das Journal des Speed-Modus, älteste zuerst: die letzten 200 Einträge von heute (-n), --follow bleibt dran; 14 Tage aufbewahrt
deploys speed auto on --threshold 50   # schaltet sich von selbst bei 50 zu mergenden oder aufzufrischenden Pull Requests ein, unter der Hälfte wieder aus; `speed auto off`
deploys speed focus on --yes             # den Mac freiräumen: Der Speed-Job beendet Claude (beschäftigte Sitzungen bekommen 3 Min) und andere Claude-Code-Sitzungen und öffnet sie wieder, wenn der Rückstau abgearbeitet ist; `focus off`, `focus status`, `focus apps <A,B>` ([PRS.md](PRS.md))
deploys speed set deploy off   # nach einer Runde: kein Deploy (`set autofix off`: kein Autofix); `set threshold <n>`, `set workers <n>` (0 = einer je Kern)
deploys speed set loadguard on          # solange `deploys perf` ROT sagt oder der Speicher knapp wird: ein Viertel der Speed-Worker, Konflikte an die Claude-Routine (`prs set cloudResolve`) oder pausiert, lokale Prüfungen pausiert; wieder volle Kraft, wenn Platz ist (standardmäßig aus; [PRS.md](PRS.md))
deploys autofix schedule on 30m   # den Autofix-Job alle 30 Minuten (5m bis 24h; standardmäßig 10 Minuten; in autofix-schedule.json gespeichert)
deploys autofix limits [--json] | limits perProject 3 | limits perDay 0   # die Autofix-Obergrenzen je 24 h, in autofix-limits.json geschrieben (0 = keine Obergrenze)
deploys autofix stats [--days N] [--json]   # die Bilanz aus autofix.json: Übergaben je Projekt, wie viele in einem gemergten Fix endeten, mittlere Zeit bis zum Merge, wie viele Fixes deployt wurden und nach wie langer Zeit, und dasselbe je Fehlerart (env, auth, quota, outage, dependency, code)
deploys autofix merge <platform> <project> [--pr <n>] [--dry-run] [--yes]   # den Fix-PR mergen, wenn seine Checks grün sind und er klein ist (fragt vorher; AUTOFIX.de.md)
deploys autofix dismiss <platform> <project>         # keine automatischen Übergaben dieses Projekts mehr, bis sein Build grün ist
deploys autofix never add|remove <platform> <project> | list [--json]   # ein Projekt, das nie automatisch übergeben wird; bleibt auch bei grünem Build, `--only` geht weiter
deploys autofix main on | off | status [--json]   # Preview-Build von main nach Merges, ein roter geht an Autofix (an; kostet Build-Minuten, aus stoppt sie)
deploys hooks install [<repo>] [--hook pre-commit] [--yes]   # vor jedem Push: welche Builds er starten würde (integrations/hooks); --hook pre-commit stoppt einen Commit, der einen Schlüssel hinzufügt
deploys hooks uninstall | status [<repo>]   # vor jedem Push: welche Builds er starten würde (ein Git-Hook, nicht hooks.d)
deploys hooks install --global [--yes]  # für jedes ab jetzt geklonte oder angelegte Repo (gits init.templateDir); uninstall/status --global
deploys hooks test <name> [--project P --sha S --target T] [--yes]   # ein hooks.d-Skript mit Beispielumgebung; ohne --yes zeigt es nur, was liefe
deploys self-update --check              # gibt es ein neueres Release? (DEPLOYS_UPDATE_BASE: ein anderer Release-Ordner oder Mirror) gibt den Befehl zum Aktualisieren aus und was sich seit deinem geändert hat (der Extra `whatsnew --since`) (`--json`: `command`, `whatsnew`), installiert nichts
deploys self-update --install            # aktualisiert eine Kopie aus install.sh: lädt das Release-Tarball, prüft seine SHA-256 gegen checksums.txt und tauscht dann den Ordner per mv; bei Homebrew, Mac-App, Docker und Git-Checkouts ändert es nichts und nennt deren eigenen Befehl
eval "$(deploys completion zsh)"        # Tab-Vervollständigung (auch: bash; fish: deploys completion fish | source), in zsh und fish mit einer Zeile zu jedem Befehl (auf Englisch); `deploys completion install [zsh|bash|fish] [--yes]` fügt diese Zeile in ~/.zshrc oder ~/.bashrc ein (fish: schreibt seine Completions-Datei; ohne --yes: zeigt sie nur); `deploys completion uninstall [--yes]` nimmt sie wieder heraus
deploys deploy --help   # die Hilfezeilen eines Befehls
```
`DEPLOYS_CLAUDE_HOME` (Standard `~/.claude`): der Claude-Code-Ordner, in den `deploys compact` neben den gespeicherten Konten schreibt.

`deploys balances`: das Guthaben jedes Dienst-Kontos (Anthropic, OpenAI, Gemini, OpenRouter, DataForSEO), die Projekte, die es verbrauchen, und der Zustand. `scan` findet die Dienste über die Variablennamen deiner Vercel-Projekte; `set <id> --amount <n> --account <Name> --projects <a,b>` hält fest, was auf der Abrechnungsseite steht (`open <id>`); in der App liest „Verbinden“ den Betrag jede Stunde von der Abrechnungsseite, auf der du angemeldet bist (`set <id> --read <n>`). `key <id> <projekt>` nimmt einen neuen Key über stdin, fragt bei Anthropic, ob er gilt und Guthaben hat, und ändert die Variable, die das Projekt bei Vercel schon hat, in allen Umgebungen dieser Variable; deployt wird nicht. `watch` sucht in den Produktions-Logs nach Ablehnungen wegen leerem Guthaben und warnt, `schedule on` macht das jede Stunde. `DEPLOYS_BALANCES_FIXTURE` (Tests): ein Ordner mit Variablennamen und Logzeilen statt Vercel.

`deploys logins` ist die Anmelde-Zentrale: Sie zeigt, wo du angemeldet bist (GitHub, die Plattformen, deine Apps), damit du dich bei Bedarf neu anmelden kannst. Sie tippt nie ein Passwort und zeigt nie einen Schlüssel.

```bash
deploys logins list [--json]             # jede Plattform und App mit Stand: signed-in, expiring, expired oder missing
deploys logins check [<id>] [--json]     # fragt GitHub, Vercel oder Render, ob der Schlüssel gilt (ohne <id>: jede Plattform der Liste)
deploys logins open <id>                 # öffnet die Anmeldeseite in Chrome (macOS); anmelden tust du dort selbst
deploys logins mark <id>                 # du sagst „dort bin ich angemeldet“, für Apps, die man nicht fragen kann; die Uhr beginnt
deploys logins watch                     # für einen Zeitplan: Mitteilung und Exit 1, wenn eine Anmeldung bald abläuft oder abgelaufen ist
deploys logins schedule on [Stunden]|off|status   # lässt watch von selbst laufen (Standard alle 4 Stunden)
```

`deploys logins account` merkt sich, welches Konto zu welchem Dienst gehört, damit niemand zweimal fragt. Das Claude-Code-Plugin gibt die Liste jeder neuen Sitzung mit (aus: Plugin-Option `accounts_hint`). Nur Namen und Adressen, nie ein Passwort.

```bash
deploys logins account                                          # die Liste (--json für Skripte)
deploys logins account shop-a owner@example.com --url https://admin.example.com/a --note "Bestellungen"
deploys logins account shop-a -                                 # vergessen
```

`DEPLOYS_LOGIN_DAYS` (Standard 14): wie viele Tage eine Anmeldung in `deploys logins` als aktuell gilt.

`deploys logins request <id> [/pfad]` bittet dich in Deploy Center, eine Anmeldung ausfüllen zu lassen; `page <id> [/pfad]` liest eine Seite dieser App im eingebauten Browser, `click <id> <text> [<zeile>]` (`<zeile>`: ein anderer Text derselben Zeile, wenn mehrere Knöpfe gleich heißen) und `type <id> <feld> <text>` bedienen sie. Die App muss laufen und fragt dich vorher ([SECURITY-MODEL.de.md](SECURITY-MODEL.de.md#was-es-nicht-von-selbst-tut)). `--session NAME` ist der Name, den du siehst (Standard: der Ordner). `request` nimmt auch eine Adresse (`https://shop.example.com`): Eine noch nicht gelistete Seite wird ein Eintrag, und die App fragt dich einmal nach dem Zugang; was du verwirfst, wird nicht wieder vorgeschlagen. Auf Seiten, die für das automatische Anmelden ausgewählt sind, wird nichts gefragt. Die Spalte ACCESS in `deploys logins list` sagt, ob ein Zugang im Schlüsselbund liegt: yes, no oder unknown, solange die App zu ist. Die Adressen deiner Apps stehen in `~/.config/deploys/logins.json`.

`deploys logins handover <von> </pfad> <nach> </pfad> --show <Knopf> --field <Feld> --save <Knopf>` lässt die App einen Schlüssel von einer angemeldeten Seite auf eine andere übertragen, zum Beispiel ein Webhook-Secret aus einem Shop in dein eigenes Werkzeug. Ein Fenster zeigt beide Adressen, du bestätigst jede Übergabe mit Touch ID, dann deckt Deploy Center den Schlüssel auf, trägt ihn ins Passwortfeld der zweiten Seite ein und speichert. Die Session erfährt nur, ob es geklappt hat; der Schlüssel steht nie in ihrer Ausgabe, der Zwischenablage, einer Datei oder dem Protokoll.

### Test-Logins

`deploys logins test` legt für jedes deiner Projekte ein Testkonto an und hält dessen Passwort im Schlüsselbund, damit sich zum Testen niemand anmelden muss.

```bash
deploys logins test list [--json]          # Projekt, Benutzername, Adresse, Stand, Datum; nie ein Passwort (--json nennt unter "why" den Grund, wenn ein Projekt nicht bereit ist)
deploys logins test show <projekt> [--json]  # was das Projekt sagt: Befehl, Adresse, Benutzer und ein Hash genau dieses Textes; führt nichts aus
deploys logins test suggest [<projekt>|--all] [--json]  # was ein Repo sagen könnte, nur aus seinen lokalen Dateien; führt nichts aus, liest keine .env
deploys logins test init <projekt>|--all   # schreibt diesen Vorschlag nach <checkout>/.deploy-center/test-login.json (nie über eine Datei, kein Commit)
deploys logins test approve <projekt>      # den Befehl des Repos einmal lesen und genau diesen Text bestätigen (--yes ohne Terminal)
deploys logins test create <projekt>|--all # Benutzername + zufälliges Passwort; das Passwort kommt nur in den Schlüsselbund
deploys logins test remove <projekt>       # löscht den Schlüsselbund-Eintrag dieses Testkontos und seine Zeile, sonst nichts
```

`suggest` schaut nur in den Checkout (Dateinamen, `package.json`-Skripte und Abhängigkeitsnamen, den Port des dev-Skripts, `prisma/schema.prisma`, `supabase/config.toml`) und schlägt eine Beschreibung vor: ein Seed-Skript (`seed:test-user`, `db:seed`, `create-user` …), `prisma db seed` oder die Konsole von Django, Laravel oder Rails. Ein Repo ohne Login-Seite, Auth-Paket, Benutzermodell und Seed-Skript meldet „no sign-in found“ (eine reine Website). `init` zeigt den Vorschlag und schreibt ihn als `.deploy-center/test-login.json` (`init --all` tut das für jedes Projekt mit einem Befehlsvorschlag und nennt den Grund für die übrigen); es überschreibt nie eine Datei und committet nie. Der Befehl läuft weiterhin erst nach `approve`. Ein allgemeiner Seed (`db:seed`, `seed`, `prisma db seed`) wird nur vorgeschlagen, wenn der Code des Repos `DEPLOY_CENTER_TEST_USER` liest; sonst liefe er, ohne das Konto anzulegen. Der Checkout ist der Ordner mit dem Namen des Projekts, sonst der des Repos, aus dem es deployt, sonst einer mit gleichem Namen in anderer Schreibweise oder ein Repo dieses Namens.

Ein Projekt sagt in `<checkout>/.deploy-center/test-login.json` oder in `~/.config/deploys/test-logins-config.json`, wie sein Konto entsteht (deine Datei gilt zuerst):

```json
{"command": "npm run seed:test-user", "url": "http://localhost:3000"}
```

`command` läuft im Checkout (`bash -c`); das Passwort steht als erste Zeile auf stdin, `passwordEnv` legt es zusätzlich in diese Variable nur dieses einen Prozesses. `DEPLOY_CENTER_TEST_USER` und `DEPLOY_CENTER_TEST_URL` sind gesetzt. Optional: `user` (muss `test` enthalten), `path` (der Checkout, in der persönlichen Datei). Ein Befehl läuft erst nach `approve` genau dieses Textes, dieser Adresse und dieses Benutzernamens; eine Änderung fragt neu. Ohne Beschreibung sagt `create`, was fehlt, und legt nichts an. Schlägt der Befehl fehl, wird der Schlüsselbund-Eintrag wieder gelöscht. Ein Login, den es für diesen Host und Benutzer schon gibt, wird nie überschrieben oder übernommen. Stände: `ready`, `missing` (kann angelegt werden), `needs-approval`, `changed`, `no-description`, `no-login` (der Checkout hat gar keine Anmeldung, also ist dafür nichts offen), `address-refused`, `lost`. `list` endet mit einer Zeile „N ready, N open, N without sign-in“.

Die Adresse muss eine Testadresse sein: `localhost`, `127.0.0.1`, `[::1]`, `*.localhost`, `*.test` oder ein Name mit `staging`, `dev`, `test`, `qa`, `sandbox` oder `preview` als eigenem Teil (die Endung, etwa `.dev`, zählt nicht). Produktionsadressen und fremde Dienste lehnt der Code ab. In der App hat das Fenster Anmeldungen einen Abschnitt „Testkonten“: den Stand je Projekt und zwei Knöpfe, einen für das Konto eines Projekts (er zeigt zuerst den Befehl und fragt einmal; `approve --hash` stellt sicher, dass der Text, den du gesehen hast, auch der ist, der läuft) und einen für alle Konten, die bereit zum Anlegen sind; „Zum Anmelden verwenden“ kopiert ein bereites Konto auf einer https-Testadresse oder auf `http://localhost`, `127.0.0.1`, `*.localhost` oder `*.test` in die Zugänge des eingebauten Browsers, wo du es unter „Automatisch anmelden …“ anhaken kannst (aus, bis du es tust). Einzelheiten: [SECURITY-MODEL.de.md](SECURITY-MODEL.de.md#was-es-nicht-von-selbst-tut).


## Autoship: wer freigeben darf

Ein Muster in `autoship.json` wie `Approved-by: release-bot` ist nur Text in der Commit-Nachricht: **jeder mit Push-
Recht (oder der Autor eines Pull Requests) kann ihn schreiben**. Zwei optionale Felder machen die Freigabe strenger. Beide gelten
für jeden wartenden Commit; ein falscher Wert wird nie ignoriert: eine ungültige `authors`-Liste deployt nichts, und jedes `requireVerified` außer `false` gilt als an.

```json
{"projects": ["vercel/site"], "patterns": ["^docs:"], "authors": ["octo-dev"], "requireVerified": true}
```

- `authors`: GitHub-Logins. GitHub ordnet den Login über die E-Mail des Commits zu, die jeder setzen kann; allein
schützt das also nur vor Versehen.
- `requireVerified`: der Commit hat eine von GitHub geprüfte Signatur. Zusammen mit `authors` muss auch der Committer
in der Liste stehen (oder GitHubs `web-flow`, der Merge-Knopf). Ein Squash-Merge trägt den Login des PR-Autors: wer
in dessen Branch pushen kann, gehört dazu.

`deploys autoship status` zeigt, was geprüft wird.

## Hooks: Skripte rund um einen Start (`hooks.d`)

Ausführbare Dateien namens `pre-deploy*`, `post-deploy*`, `on-failure*`, `on-rollback*` oder `on-freeze*` in `~/.config/deploys/hooks.d` (der Konfigordner,
siehe `DEPLOYS_CONFIG`) laufen um jeden Start aus dem Terminal, `deploy-changed` und den
geplanten Job herum. Sie bekommen `DEPLOYS_HOOK` (`pre-deploy`, `post-deploy` oder `on-failure`), `DEPLOYS_PLATFORM`,
`DEPLOYS_PROJECT`, `DEPLOYS_SHA` und, nach dem Start, `DEPLOYS_STATE` und `DEPLOYS_DEPLOY_ID` (die Id des Deploys
beim Host). `on-failure` läuft, wenn ein Start von `deploy-changed` selbst fehlschlug, mit `DEPLOYS_STATE=failed`.
`on-rollback` läuft nach einem gelungenen Rollback (`DEPLOYS_STATE=rolledback`). `on-freeze` läuft, nachdem `deploys freeze` die Sperrzeiten geändert hat,
mit `DEPLOYS_STATE` als `add`, `remove`, `match`, `clear` oder `import` und ohne Projekt. Ihre Ausgabe geht nach stderr.

```bash
mkdir -p ~/.config/deploys/hooks.d
cat > ~/.config/deploys/hooks.d/pre-deploy-smoke <<'SH'
#!/bin/sh
# keine Deploys von Freitag 15:00 bis Sonntagnacht: ein Exit-Code ungleich null stoppt diesen Start
[ "$(date +%u%H)" -lt 515 ] || { echo "no deploys from Friday 15:00 to Sunday night" >&2; exit 1; }
SH
cat > ~/.config/deploys/hooks.d/post-deploy-ping <<'SH'
#!/bin/sh
curl -fsS -d "$DEPLOYS_PLATFORM/$DEPLOYS_PROJECT started at ${DEPLOYS_SHA:-?}: $DEPLOYS_STATE" https://ntfy.example.com/deploys >/dev/null
SH
chmod 700 ~/.config/deploys/hooks.d/*
```

- Ein `pre-deploy`-Hook mit Exit-Code ungleich null stoppt diesen Start (der Rest einer Gruppe läuft weiter); ein `post-deploy`-Hook kann nichts stoppen.
- Ein Hook, der länger als `DEPLOYS_HOOK_TIMEOUT` Sekunden läuft (Standard 300, `0` kein Limit), wird gestoppt und gilt als fehlgeschlagen.
- Eine Datei, die Gruppe oder andere beschreiben dürfen oder die einem anderen Konto gehört (root ausgenommen), läuft nie; die Zeile sagt, was zu `chmod`en ist.
- Symlinks sowie Sicherungs- oder Restdateien (`*~`, `.bak`, `.orig`, `.swp`, `.disabled`, `.dpkg-*`, `.rpmsave`, `.rpmnew`) laufen ebenfalls nicht, und kein Hook läuft, solange der Ordner `hooks.d` für die Gruppe oder alle beschreibbar ist. Eine Zugriffsliste (ACL) auf macOS, die andere schreiben lässt, zählt genauso.
- **Festschreiben (freiwillig):** Mit einer Datei `hooks.d/sha256sums` laufen nur die Dateien, die dort mit ihrem Hash stehen, und ein `pre-deploy`-Hook, der nicht passt, stoppt den Start. Nach jeder eigenen Änderung neu schreiben: `cd ~/.config/deploys/hooks.d && shasum -a 256 pre-* post-* on-* > sha256sums`
- Hooks gehören dir: Sie werden nur aus deinem Konfigordner gelesen, nie aus einem Repo oder einer geteilten `deploy-center.json`.
- Ein Hook bekommt Deploy Centers eigene Schlüssel nicht: die Tokens der Hosts (`RENDER_API_KEY`, `VERCEL_TOKEN` …), `GITLAB_TOKEN`, die KI- und Routine-Schlüssel und ihre `<NAME>_CMD`-Variablen werden aus seiner Umgebung genommen. `GH_TOKEN` und `GITHUB_TOKEN` bleiben, für Hooks, die `gh` aufrufen. Um einen bewusst weiterzugeben: `export DEPLOYS_HOOK_KEEP="RENDER_API_KEY VERCEL_TOKEN"`.

**Nur für einen Aufruf:** `deploys deploy mein-projekt --wait --on-success './melde.sh ok' --on-failure './melde.sh fehlgeschlagen'`. Erfolg heißt Exit 0 (mit `--wait`: live; ohne: der Start wurde angenommen); Fehlschlag ist jedes andere Ende des Befehls, auch ein abgelehnter Start, aber kein falscher Aufruf und kein Strg-C. Der Befehl läuft mit `bash`, sieht `DEPLOYS_PROJECT` und `DEPLOYS_EXIT`, schreibt nach stderr und ändert den Exit-Status nicht. `--dry-run` führt keinen aus. Die `hooks.d`-Skripte laufen zusätzlich.

**Was ein Skript sieht.** Deine Umgebung, ohne die eigenen Schlüssel von deploys (`DEPLOYS_*_TOKEN`, `DEPLOYS_*_KEY`,
`DEPLOYS_*_SECRET`). Schlüssel der Hoster (`VERCEL_TOKEN` und Ähnliche) werden weitergegeben, weil Skripte sie nutzen. Mit
`DEPLOYS_HOOK_ENV=minimal` bekommt ein Skript nur `PATH`, `HOME`, die Sprache, Proxy-Einstellungen, `DEPLOYS_*` und die
Variablen aus `DEPLOYS_HOOK_KEEP="SLACK_WEBHOOK_URL GH_TOKEN"`.

**Nicht dasselbe wie `deploys hooks install`.** Das legt einen Git-`pre-push`-Hook in ein Repo (er zeigt, welche Builds ein Push starten würde). `hooks.d` hat nichts mit Git zu tun: Es enthält Skripte, die um einen hier gestarteten Deploy herum laufen.

## JSON

`--json` gibt die maschinenlesbare Antwort von: `changed`, `deploy-changed`, `deploy` (ein Objekt; bei einer
Gruppe ein Array der Starts), `status`, `list`, `providers`, `config`, `team journal`, `risk`,
`ci`, `window`, `verify`, `simulate`, `ledger`, `autodeploy allowed`, `guard status`,
`scan status`, `autofix status`, `ai explain|notes|ship|ask|slow|risk`, `plan`, `rules check`,
`schedule status`, `history`, `notes`, `autofix --preview` und `deploys <p> list|deploy`.
`doctor`, `details`, `costs`, `triggers` und `github-budget` antworten immer mit JSON (die App liest
sie); in einem Terminal ohne `--json` geben `costs` und `github-budget` stattdessen eine kurze Zusammenfassung aus.
`logs`, `explain` und `diff` sind nur Text; `watch --json` gibt sein Ergebnis als eine JSON-Zeile auf stdout aus
(`project`, `id`, `phase`, `state`, `url`). Mit `--json` geht ein Fehler als Text nach stderr,
mit einem Exit-Code ungleich null, und zusätzlich als eine Zeile `{"error":{"code":"usage|auth|limit|network|conflict|not_found|error","message":"…"}}` nach stdout.
`deploy` und `deploy-changed` lassen diese Zeile weg: Ihr stdout enthält nur, was vor dem Fehler getan wurde
(eine Gruppe, die auf halbem Weg stoppte, gibt das Array der bisherigen Starts aus), sonst nichts.
Alles nach `--` wird unverändert weitergereicht (ein Wert `--json` bleibt ein Wert).

Ein Beispiel (erfundene Namen), `deploys changed --json`: ein Objekt je Projekt, das Commits hat,
die nicht live sind. Die Felder sind die aus [PROVIDERS.de.md](PROVIDERS.de.md) (`_json`-Felder); unbekannte Werte sind `null`.

```json
[{"name":"shop-web","platform":"vercel","id":"shop-web","repo":"acme/shop-web","ref":"main",
  "auto":false,"deployable":true,"lastState":"READY","lastSha":"3f9c2ab","lastAt":1767225600,
  "lastMsg":"Fix cart total","changed":true,"headSha":"a41d7e0","pendingCommits":3,
  "pendingPRs":2,"compareStatus":"ahead","phase":"ready","fetchError":null,
  "risk":{"level":"green","reasons":[],"files":2,"lines":31,"partial":false}}]
```

`jq -r '.[] | "\(.platform)/\(.name): \(.pendingCommits) waiting"'` macht daraus eine Zeile je Projekt.

Für die Antworten, die Skripte am häufigsten lesen, gibt es ein JSON Schema: um Typen zu erzeugen oder eine Antwort zu
prüfen. Ein Test vergleicht jedes mit dem, was der Befehl wirklich ausgibt (`tests/json-schema-tests.sh`). Neue Felder können dazukommen; übergehe die, die du nicht kennst.

| Befehl | Schema |
|---|---|
| `changed`, `list` | [projects.schema.json](schema/projects.schema.json) |
| `status` | [status.schema.json](schema/status.schema.json) |
| `deploy` (ein Projekt) | [deploy.schema.json](schema/deploy.schema.json) |
| `deploy-changed` | [deploy-changed.schema.json](schema/deploy-changed.schema.json) |
| `history` | [history.schema.json](schema/history.schema.json) |
| `ci` | [ci.schema.json](schema/ci.schema.json) |
| `window` | [window.schema.json](schema/window.schema.json) |

Sie liegen auch unter `https://deploycenter.app/schema/<name>.schema.json`.

`deploys <platform> json --one <project>` fragt den Git-Host nur zu diesem einen Projekt (das „Dieses Projekt neu laden“ der App); die Antwort enthält nur dieses Projekt (die App behält ihre anderen Zeilen).

Globale Optionen, vor oder nach dem Befehl: `--json` (die Antwort als JSON), `--quiet` (Fortschrittszeilen aus: nur das Ergebnis),
`--debug` (die Aufrufe an die Plattformen als Trace, Geheimnisse maskiert), `--retries <n>` und `--http-timeout <Sekunden>` (wie oft ein Plattform-Aufruf wiederholt wird und wie lange ein Versuch dauern darf), `--force "why"` (ein Deploy innerhalb eines gesperrten Fensters).
Jeder Befehl mit JSON-Antwort nimmt außerdem `--jq '<Filter>'` (die Antwort durch jq, Text ohne Anführungszeichen), `--fields name,phase`
(nur diese Felder jedes Eintrags; ein unbekanntes ist ein Fehler, der die anderen nennt) und `--output-file list.json` (die Antwort in
eine Datei, ganz oder gar nicht, Modus 600; scheitert der Befehl oder war ein Host nicht lesbar, bleibt die alte Datei). `--json` gilt dabei von selbst, der Exit-Code
bleibt der des Befehls: `deploys list --fields name,phase --jq '.[] | select(.phase == "failed") | .name'`. `list` und `changed` geben
für ein Feld, das kein Projekt hat, null und eine Warnung aus. Auf einem zu schmalen Terminal werden die breitesten Zellen einer Tabelle
mit „…“ gekürzt, der Name zuletzt; eine Pipe oder Datei bekommt jede Zelle ganz.
`digest`, `timeline` und `export` nehmen statt `--days` auch `--since 2026-12-01 --until 2026-12-07`: ganze UTC-Tage, beide eingeschlossen
(`--since 30d` zählt zurück; ohne `--until` bis heute). Ein Digest mit `--until` lässt weg, was nur für jetzt bekannt ist: Ersparnis,
Bereitschaft, Tokens. `doctor --text` nennt eine neuere Version, wenn das letzte `deploys self-update --check` eine gefunden hat.
`deploys exit-codes` gibt die Tabelle unten in Kurzform aus; `deploys exit-codes 3` erklärt einen Code und die Befehle, die ihn benutzen; `--json` gibt dasselbe als `{general, commands}` aus.
`deploys explain-error 429` (oder die ganze Meldung in Anführungszeichen) sagt, was ein Fehler eines Hosts bedeutet und was zu tun ist; ohne Angabe eine Liste, `--json` für Skripte.

`deploys config export [<file>]` schreibt die Einstellungen dieses Macs (Preise, Regeln, Budget, Fenster, Anbieter, Overrides, Vercel-
Repos) als eine JSON-Datei, ohne Schlüssel, Journal oder Hook-URLs; `deploys config import <file> [--yes]` prüft sie (jeder Teil
JSON, nichts, das nach Schlüssel oder Token aussieht), sagt, was sich ändern würde, und schreibt es nur mit `--yes` (die alte Datei bleibt
als `<name>.bak.<UTC-Zeit>`). `deploys digest`, `simulate` und `ledger` nehmen `--format markdown`. `deploys metrics` schreibt außerdem
`deploycenter_up` (0, wenn eine Plattform nicht antwortete) und `deploycenter_scrape_timestamp_seconds`.

`watch --json` gibt am Ende eine Zeile aus: `{project, id, phase, state, url}`; `phase` ist `ready`, `failed`, `canceled`,
`timeout` oder `unreachable`. `verify` kann auch den Text der Antwort prüfen (`--match`), einen Antwort-Header (`--header 'Name: part'`),
das TLS-Zertifikat (`--cert-days N`), auf einen frischen Dienst warten (`--warmup 30s`) und erneut fragen, solange die Verbindung
abgelehnt wird (`--retry-connrefused`); bei mehreren Prüfungen laufen sie gleichzeitig, und eine Prüfung ohne Antwort sagt warum
(DNS, abgelehnt, Zeitüberschreitung, TLS) in `checks[].why`.

## Health-Score und Export-Schema

`deploys health` gibt jedem Projekt 0-100 aus vier Teilen des Journals (und der CI):

| Teil | Punkte | Volle Punkte | Null Punkte |
| --- | ---: | --- | --- |
| Fehler | 40 | kein fehlgeschlagener Deploy in `--days` | 50 % oder mehr der Versuche fehlgeschlagen (dazwischen linear) |
| Erholung | 25 | kein Fehler, oder eine typische Erholung von 1 Stunde oder weniger | ein Fehler noch offen, oder 72 Stunden oder mehr |
| Frische | 20 | letzter Deploy vor 7 Tagen oder weniger (ganzes Journal) | 90 Tage oder mehr |
| CI | 15 | CI des Branch-Kopfs grün, oder keine Prüfungen | rot (ausstehend gibt 10) |

Ein Teil ohne Daten (kein Deploy im Fenster, nie ein Deploy, CI unbekannt oder `--no-ci`) fällt weg, und die anderen werden auf 100 hochgerechnet; ohne jeden Teil ist der Score `null`. 80 oder mehr ist `good`, 50 oder mehr `watch`, darunter `poor`. Projekte ohne Deploy oder Fehler in den letzten 365 Tagen werden nicht aufgelistet. Der Score ist ein Hinweis aus deiner eigenen Geschichte, kein Urteil.

Eine Anleitung: [Deploys und Vercel-Kosten in einer Tabelle](https://deploycenter.app/guides/deploys-and-costs-in-a-spreadsheet/).

`deploys export` schreibt diese Spalten, immer in dieser Reihenfolge (neue Spalten kommen nur am Ende dazu):

- `journal`: `at`, `platform`, `name`, `result`, `detail` (UTC; Schlüssel und Tokens in `detail` sind wie in einem Log maskiert; eine Zelle, die mit `=`, `+`, `-` oder `@` beginnt, bekommt im CSV ein `'` davor).
- `costs`: `day`, `total_usd`, `build_usd` (Vercel-Abrechnung, bis zu 90 Tage; ohne Vercel sind die Zeilen leer, und das JSON sagt warum).

JSON ist `{"kind":"deploys-export","schema":1,"journal":[...],"costs":{"rows":[...],"reason":null}}`, nur mit den Teilen, nach denen `--what` fragt (der Standard, `journal`, hat kein `costs`). Mit `--out` wird die Datei mit Modus 0600 geschrieben; `--what all --format csv` schreibt `journal.csv` und `costs.csv` in den angegebenen Ordner.

Für SQL, Datasette oder ein Diagramm-Werkzeug: `deploys export --format sql --what all --days 365 | sqlite3 deploys.db` legt die Tabellen `journal` und `costs` mit diesen Spalten an; ein neuer Lauf ersetzt sie.

## Exit-Codes

Beispiele für Skripte: [deploys in Skripten benutzen: Exit-Codes und JSON](https://deploycenter.app/guides/use-deploys-in-scripts-exit-codes-and-json/).

| Befehl | Codes |
|---|---|
| jeder Befehl | `0` erledigt (auch „nichts zu deployen“); `2` ein falscher Aufruf (`Usage: …`, ein fehlendes Argument); `1` ein Fehler, etwas ließ sich nicht starten, oder der Zustand eines Projekts war nicht lesbar (es wird genannt und ausgelassen, nie als aktuell gezählt) |
| `watch` | `0` live, `1` fehlgeschlagen oder abgebrochen (`--json` sagt welches: `phase`), `3` die Plattform ließ sich fünfmal hintereinander nicht fragen (oder ihre Antwort nicht lesen), oder sie lehnte den Schlüssel ab (401/403: kein Warten), `4` `--timeout` war zuerst vorbei (es kann trotzdem noch live gehen) |
| `deploy --wait`, `deploy <group>` | wie `watch` für das Mitglied, das stoppte: `1` es schlug fehl, `3` es ließ sich nicht verfolgen, auch wenn die Plattform den Start annahm, aber keine Deploy-Id nannte (eine Gruppe stoppt dort) |
| `verify` | `0` gesund, `1` fehlgeschlagen und zurückgerollt, `2` fehlgeschlagen und nicht zurückgerollt, `3` nichts wurde geprüft |
| `ci` | `0` grün (oder keine Prüfungen), `1` rot, `2` noch ausstehend oder GitHub nicht erreichbar; mit `--json` immer `0`, außer `--exit-code` ist gegeben |
| `self-update --check` | `0` aktuell, `10` ein neueres Release existiert, `1` die Release-Liste ließ sich nicht lesen (offline, Proxy); es prüft und gibt nur aus, installiert nichts |
| `self-update --install` | `0` aktualisiert oder schon aktuell, `1` nichts wurde geändert (der Grund wird ausgegeben) |
| `env-check` | `1` ein Name fehlt in Produktion; `3` keiner fehlt, aber nicht jede Datei ließ sich durchsuchen |
| `certs` | `1` ein Zertifikat läuft bald ab |
| `creds` | `1` ein Schlüssel ist da, aber nicht bestätigt: abgelehnt, Host nicht erreichbar oder Einrichtung unvollständig |
| `secrets` | `1` etwas gefunden, das wie ein Geheimnis aussieht, `3` nichts, aber GitHub schickte für manche Datei keinen Patch (zu groß, binär oder über 300 Dateien), sie wurde also nicht durchsucht |
| `journal verify` | `1` die Hash-Kette ist gebrochen |
| `doctor --text --strict` | `1`, wenn eine Zeile `FIX` sagt; ohne `--strict` (und mit dem JSON) immer `0` |
| `idle` | immer `0` |
| `window` | `0` offen, `1` gesperrt, `2` window.json ließ sich nicht lesen; mit `--json` `0`, außer es ließ sich nicht lesen |
| `autofix --only` | `2` der Build schlug nicht fehl, `3` ein Fix ist schon unterwegs, `4` eine Obergrenze ist erreicht, `5` keine Routine eingerichtet (nur Cloud-Engine), `6` ein anderer Autofix-Lauf hält die Sperre ([AUTOFIX.de.md](AUTOFIX.de.md)) |
| `deploy-changed --strict` | außerdem `2`, wenn ein Projekt übersprungen wurde (rote oder ausstehende CI) |
| `deploy-changed --yes` mit einem Budget | `1` über dem Budget (oder, bei strengem Budget, unbekannte Ausgaben) ohne `--force "why"` |
| ein Aufruf der GitHub- oder Vercel-CLI | `124`, wenn er innerhalb von `DEPLOYS_CLI_TIMEOUT` Sekunden keine Antwort gab (GitLab: `DEPLOYS_GITLAB_TIMEOUT`, insgesamt dreimal gefragt, dann 1) |
| `with_timeout` (ein Hook, ein Anbieter-Aufruf) | `124`, wenn die Zeit ablief |

## Eigene Zertifizierungsstelle, ein Proxy

Die CLI spricht mit den Anbietern über `curl`, also gelten dessen Einstellungen. Für eine Instanz mit Firmenzertifikat
(zum Beispiel ein Coolify-Server) `CURL_CA_BUNDLE=/pfad/zu/ca.pem` setzen; ein Proxy ist `HTTPS_PROXY`. Geplante Aufträge
erben diese Variablen nicht: `cacert = /pfad/zu/ca.pem` oder `proxy = "http://proxy.example:3128"` in `~/.curlrc` eintragen.
Die Zertifikatsprüfung bleibt an; es gibt keinen Schalter, sie abzustellen.

## Umgebungsvariablen

| Variable | Was |
| --- | --- |
| `DEPLOYS_CONFIG` | der Konfigordner (Standard `~/.config/deploys`) |
| `DEPLOYS_PROFILE` | ein zweites Konto je Plattform: das Profil (`deploys profile`); sein Konfigordner ist `<config>/profiles/<name>` und es hat eigene Schlüsselbund-Einträge ([Profile](#profile-ein-zweites-konto)) |
| `DEPLOYS_KEY_STORE` | `file`: Schlüssel in Dateien (0600) ablegen, wo es keinen macOS-Schlüsselbund gibt. Ein vorhandener Schlüsselbund wird immer benutzt |
| `DEPLOYS_DIR` | wo `providers/` (und, wenn keiner neben dem Skript liegt, `lib/`) liegen |
| `DEPLOYS_READONLY` | Beobachter-Modus: jeder Wert außer `0`, `false`, `no`, `off` schaltet ihn ein |
| `DEPLOYS_NO_GITHUB` | keinen Git-Host fragen (wie `status --no-github`) |
| `DEPLOYS_NO_SHIP` | `1`: ein Start schreibt keine Pull-Request-Liste ins Journal (`deploys shipped`) |
| `DEPLOYS_MERGES_TTL`, `DEPLOYS_MERGES_PAUSE`, `DEPLOYS_MERGES_NO_CHECKOUTS` | `deploys merges`: Sekunden, bevor die heutige Zahl neu gefragt wird (900), Sekunden zwischen zwei Aufrufen (2), `1`, um die lokalen Checkouts aus den Besitzern wegzulassen |
| `DEPLOYS_MCP_ALLOW_DEPLOY`, `DEPLOYS_MCP_ALLOW_PROJECTS` | Der MCP-Server (`integrations/mcp`), nicht die CLI: was ein Agent deployen darf (siehe seine README). `deploys mcp-policy` engt es für jeden Client ein |
| `DEPLOYS_MCP_SERVER` | Die `server.mjs`, die `deploys mcp` startet, statt der aus der App oder dem Klon |
| `DEPLOYS_DISK_FIND_SECS` | Sekunden, die die Disk-Befehle für die Prüfung eines Ordners haben (Standard 20): ein Ordner, der nicht rechtzeitig beurteilt werden kann, gilt als in Benutzung und wird nicht gelöscht |
| `DEPLOYS_DISK_DU_SECS`, `DEPLOYS_DISK_LSOF_SECS` | Sekunden, die die Disk-Befehle für eine Größe (60) und für die Liste der offenen Dateien (30) haben: eine nicht rechtzeitig gemessene Größe steht als unbekannt da (`?`; im JSON `"kb": 0` mit `"sizeUnknown": true`), und ohne die Liste der offenen Dateien wird nichts gelöscht, was sie braucht |
| `DEPLOYS_DOCKER_PRUNE_SECS` | Sekunden, die ein Docker-Prune von `clean`, `disk free` und `perf maint` dauern darf (Standard 600); eine hängende Engine wird danach abgebrochen |
| `DEPLOYS_BG_MAX_SECS` | Sekunden, die ein Lauf im Hintergrund dauern darf (Standard 21600, 6 Stunden; geplante Jobs und `codex fix-all` 43200): danach werden er und alles, was er gestartet hat, beendet |
| `DEPLOYS_GIT_NET_SECS` | Sekunden, die ein `git fetch`, `push` oder `ls-remote` in `prs`, `repos`, `scan`, `autofix` und ähnlichen dauern darf (Standard 900; `0` kein Limit) |
| `DEPLOYS_GIT_CLONE_SECS` | dasselbe für einen Clone (Standard 14400, 4 Stunden) |
| `DEPLOYS_CODEX_WAIT` | Sekunden, die `codex fix-all` auf einen laufenden Bug-Scan wartet (Standard 7200) |
| `DEPLOYS_QUEUE_WAIT` | Sekunden, die eine beendete Sitzung auf ihren Platz in der Archiv-Warteschlange wartet (Standard 30) |
| `DEPLOYS_GIT_FETCH_SECS` | Sekunden, die `deploys clean` auf ein `git fetch` wartet (Standard 120) |
| `DEPLOYS_PERF_CACHE_SECS` | Sekunden, die `perf status --json` seine letzte Antwort wiederverwendet (Standard 10, 0 in Testläufen; 0 schaltet den Zwischenspeicher ab) |
| `DEPLOYS_CHROME_DIR` | der Chrome-Ordner, aus dem `deploys logins` Namen und Ablaufzeiten der Cookies liest (Standard `~/Library/Application Support/Google/Chrome`). |
| `DEPLOYS_JOURNAL` | die Journal-Datei der Deploys (Standard: die der App, unter Linux im Konfigordner) |
| `DEPLOYS_JOURNAL_SYSLOG` | `1`: jede Journal-Zeile zusätzlich ins Systemprotokoll schreiben (`logger -t deploys`) |
| `DEPLOYS_NOTIFY` | `0`: keine macOS-Mitteilungen von Autofix und Guard |
| `DEPLOYS_TICKET` | das Änderungsticket eines Deploys (wie `--ticket OPS-123`): wird ins Team-Journal geschrieben, nötig, wenn `requireTicket` gesetzt ist |
| `DEPLOYS_MASK_IPS` | `1`: maskierte Texte (Logs an Claude, Nachweise, Audit-Listen) verbergen auch IPv4- und IPv6-Adressen als `[ip]`; E-Mail-Adressen sind immer verborgen |
| `DEPLOYS_MIN_GROUP` | `deploys digest --by-owner` mit weniger Besitzern als dieser Zahl zeigt nur die Summen (wie `--min-group`) |
| `DEPLOYS_TEAM_TTL` | Sekunden, die eine geteilte `deploy-center.json` zwischengespeichert bleibt (Standard 600) |
| `DEPLOYS_LOCKS` | die Datei von `deploys lock` (Standard `project-locks.json` im Konfigordner) |
| `DEPLOYS_DISK_MAP_ROOTS` | Ordner (durch `:` getrennt), die die Plattenkarte statt des Home-Ordners und des Systems durchsucht |
| `DEPLOYS_TRASH_DIR` | der Papierkorb-Ordner, in den `deploys disk` Dateien und Ordner verschiebt, auch `disk idle apply` und `disk clear app-copies` (Standard `~/.Trash`; Tests zeigen ihn auf einen erfundenen Ordner) |
| `DEPLOYS_APP_ROOTS` | Ordner (durch `:` getrennt), in denen `deploys disk clear app-leftovers` nach installierten Apps sucht (Standard `/Applications`, `~/Applications`, `/System/Applications` und sein Utilities) |
| `DEPLOYS_DISK_MAP_TIMEOUT` | Sekunden, die die Plattenkarte scannen darf (Standard 1800) |
| `DEPLOYS_DISK_DUPES_TIMEOUT` | Sekunden, die `deploys disk dupes` nach großen Dateien suchen darf (Standard 1800) |
| `DEPLOYS_IDLE_MIN_MB` | untätige Ordner unter dieser Größe bleiben aus `deploys disk idle` heraus (Standard 100); `idleDays` in disk.json setzt die Standardtage (14) |
| `DEPLOYS_DISK_LARGE_TIMEOUT` | Sekunden, die `deploys disk large` nach großen Dateien suchen darf (Standard 1800) |
| `DEPLOYS_DISK_UNUSED_DAYS` | Tage ohne Benutzung, bevor `deploys disk apps` eine App als ungenutzt nennt (Standard 90) |
| `DEPLOYS_DEPS_DAYS` | Tage, die ein Abhängigkeitsordner (node_modules, .next …) unberührt sein muss, bevor `deploys disk` ihn anbietet (Standard 14) |
| `DEPLOYS_WT_IDLE_DAYS` | Tage ohne Claude-Code-Transkript, bevor `deploys disk` einen Worktree anbietet (Standard 2) |
| `DEPLOYS_CLAUDE_SESSIONS_DIR` | wo die Claude-Desktop-App ihre Sitzungen ablegt; `deploys disk` behält die Worktrees offener (Standard `~/Library/Application Support/Claude/claude-code-sessions`) |
| `DEPLOYS_GIT_BLOAT_MIN_KB` | um wie viele KB die Packs eines Repos das Doppelte seiner Objekte übersteigen müssen, bevor `deploys disk` anbietet, es neu zu packen (Standard 1048576, 1 GB) |
| `DEPLOYS_ARCHIVE_DAYS` | Tage, die ein Projekt unberührt sein muss, bevor `deploys disk clear archive-projects` es anbietet (Standard 60) |
| `DEPLOYS_ARCHIVE_MAX_KEEP_MB` | MB ignorierter Dateien (`.env`, lokale Datenbanken), die `archive-projects` beiseitekopiert, bevor es ein Projekt entfernt; ein Projekt mit mehr bleibt (Standard 200) |
| `DEPLOYS_COPIES_DAYS` | Tage, die ein zusätzlicher Klon oder ein Ordner mit App-Kopien unberührt sein muss, bevor `repo-copies` oder `app-copies` ihn anbietet (Standard 14) |
| `DEPLOYS_COMPRESS_DAYS` | Tage, die ein Projekt unberührt sein muss, bevor `deploys disk clear compress` seine Dateien komprimiert (Standard 30) |
| `DEPLOYS_CONTROL_QUIET` | Stunden, in denen `deploys control alert` (und `watch --notify`) nichts meldet, z. B. `22-7` (22:00 bis 6:59) oder `12-13`; ein Hängen, das anhält, wird gemeldet, sobald sie vorbei sind. Die Mac-App hat eigene Stunden für Sitzungsmitteilungen (Einstellungen) und startet mit diesem Wert, wenn er gesetzt ist |
| `DEPLOYS_CONTROL_LOOP_N`, `DEPLOYS_CONTROL_LOOP_MIN` | wann `deploys control loops`, `list` und `alert` eine Sitzung als „dreht sich im Kreis“ zählen: derselbe Fehler oder Werkzeugaufruf so oft (3) innerhalb von so vielen Minuten (10); `DEPLOYS_CONTROL_LOOP_NOW` legt ihre Uhr für Tests fest |
| `DEPLOYS_CONTROL_WAITING_MIN` | Minuten, nach denen `deploys control alert` (und `watch --notify`) einmal meldet, dass eine Sitzung ihren Zug beendet hat und auf dich wartet; aus, wenn nicht gesetzt (`alert --waiting-min N` setzt es für einen Lauf) |
| `DEPLOYS_CONTROL_STUCK_MIN` | Minuten, nach denen `deploys control list` eine Sitzung hängend nennt (Standard 20; ein Befehl mit eigener Regel in `deploys control limit` bekommt diese) |
| `DEPLOYS_PRSCHECK_MERGE_RETRY` | `deploys prs check`: Sekunden, die ein Pull Request, den GitHub nicht mergen wollte (ein nötiges Review, eine Regel, eine Merge-Warteschlange), wartet, bevor er neu gebaut wird, außer es kommt ein neuer Push (Standard 21600) |
| `DEPLOYS_PRS_TRAIN_WAIT` | `deploys prs`-Merge-Zug: Sekunden zwischen den Versuchen eines Merges, den GitHub gleich nach dem Push der Basis in den Branch ablehnt (Standard 5) |
| `DEPLOYS_PRS_TRAIN_TRIES` | `deploys prs`-Merge-Zug: wie oft ein solcher Merge versucht wird (Standard 4) |
| `DEPLOYS_PRSCHECK_FIXES` | wie oft am Tag `deploys prs check` versucht, denselben roten Pull Request zu beheben (Standard 3) |
| `DEPLOYS_WATCH_EVERY` | Sekunden zwischen den Neuzeichnungen von `status --watch` (Standard 10) |
| `DEPLOYS_CHECK_TIMEOUT` | Sekunden, die ein `check` laufen darf (Standard 900) |
| `DEPLOYS_SEMGREP_CONFIG` | der semgrep-Regelsatz, den `check` benutzt (Standard `p/default`) |
| `DEPLOYS_SCAN_TIMEOUT` | Sekunden, die eine `scan`-Sitzung laufen darf (Standard 5400) |
| `DEPLOYS_SCAN_PER_DAY` | Scans je Konto in 24 Stunden (Standard 4) |
| `DEPLOYS_SCAN_LOCK_WAIT` | Sekunden, die eine Änderung des Scan-Zustands auf einen laufenden Prozess wartet, der seine Sperre hält (Standard 120); ein toter Halter verliert die Sperre sofort |
| `DEPLOYS_REPO_LOCK_WAIT` | Sekunden, die ein Scan oder Fix auf die Sperre eines Repo-Klons wartet, die ein laufender Prozess hält (Standard 3600) |
| `DEPLOYS_SCAN_MAX_FIXES` | Fixes, die ein Scan übergeben darf (Standard 5) |
| `DEPLOYS_SCAN_MODEL` | das Modell eines Scans (Standard Haiku); Läufe, die Code reparieren (Autofix, Konflikte, rote Prüfungen), nehmen standardmäßig Sonnet, oder diese Variable, wenn sie gesetzt ist. Je Art: `models.json` im Konfigordner, `{"scan":…,"autofix":…,"conflicts":…,"checkfix":…}` |
| `DEPLOYS_SCAN_DIR` | wo Scan-Ergebnisse liegen (Standard `scan/` im Konfigordner) |
| `DEPLOYS_NIGHTLY_MAX_SCANS` | Scans, die eine nächtliche Prüfung starten darf (Standard 2) |
| `DEPLOYS_BUILD_CACHE_TOKEN` | das Token von `deploys build-cache` statt des Schlüsselbunds (PERF.md) |
| `DEPLOYS_AMPLIFY_LOG_BYTES` | Bytes, die vom Ende jedes Amplify-Schrittlogs gelesen werden (Standard 262144) |
| `DEPLOYS_AMPLIFY_PARALLEL` | Amplify-Apps, die auf einmal gelesen werden (Standard `DEPLOYS_PARALLEL`, sonst 4) |
| `DEPLOYS_GHPAGES_SITES` | GitHub-Pages-Sites, durch Leerzeichen getrennt: `owner/repo[:workflow.yml[@branch]]` |
| `DEPLOYS_GHPAGES_POLLS` | wie oft `ghpages deploy` nach seinem Lauf sucht (Standard 6, 3 s Abstand) |
| `DEPLOYS_RAILWAY_POLLS` | wie oft `railway deploy` nach dem neuen Deployment sucht (Standard 5) |
| `RAILWAY_ENVIRONMENT` | die Railway-Umgebung, für die ein Dienst steht (Standard `production`, sonst die erste des Projekts) |
| `DEPLOYS_RENDER_NAME_TTL` | Sekunden, die die Render-Namensliste behalten wird (Standard 60) |
| `DEPLOYS_RENDER_ANY_SHA` | auf `1` gesetzt: `render deploy --sha` nimmt auch einen Commit, der nicht auf dem Branch des Dienstes liegt (Standard: abgelehnt) |
| `DEPLOYS_NETLIFY_RULE_TTL` | Sekunden zwischen zwei Lesevorgängen der Build-Regel einer Netlify-Site (Standard 600) |
| `DEPLOYS_HOOK_STORE` | `keychain` oder `file`: wo Deploy-Hook-URLs aufbewahrt werden (Standard: Schlüsselbund auf einem Mac) |
| `DEPLOYS_GITLAB_TIMEOUT` | Sekunden, die ein `glab`-Aufruf dauern darf, bevor neu gefragt wird (Standard 60) |
| `DEPLOYS_GITLAB_CURL` | `1` benutzt curl für GitLab, auch wenn `glab` installiert ist |
| `DEPLOYS_GITLAB_CACHE_SECS` | Sekunden, die GitLab-Vergleiche und Listen offener MRs gemerkt werden (Standard 300; `0` fragt jedes Mal) |
| `DEPLOYS_VERCEL_NO_KEYCHAIN` | jeder Wert: das Vercel-Token des Schlüsselbunds kommt nicht in die Umgebung der CLI |
| `DEPLOYS_VERCEL_ANY_SHA` | `1` lässt `vercel deploy --sha` einen Commit nehmen, der nicht auf dem Branch des Projekts liegt |
| `DEPLOYS_CHANGELOG_URL` | wo der Extra `whatsnew` den Changelog liest, wenn neben `deploys` keine CHANGELOG.md liegt (Standard: die des Tags dieser Version auf GitHub) |
| `DEPLOYS_BACKUP_DAYS` | nach wie vielen Tagen `doctor --text` die neueste Journal-Sicherung alt nennt (eine FIX-Zeile); Standard 14 |
| `DEPLOYS_UPDATE_BASE` | wo `self-update --check` nach Releases sucht (ein anderer Ordner oder Mirror) |
| `DEPLOYS_UPDATE_HINT` | `off`: `--version` und `doctor` fragen nie nach einem neueren Release (sonst höchstens einmal am Tag, nur am Terminal, Hinweis auf stderr) |
| `DEPLOYS_PERF_GATE` | `0` schaltet den Performance-Hook von Claude Code aus |
| `DEPLOYS_PERF_KILL_AFTER` | Sekunden zwischen TERM und KILL, wenn `perf clean` oder `perf reap` einen Prozess stoppen (Standard 10) |
| `DEPLOYS_PERF_DB_WAIT` | Sekunden Wartezeit nach dem Start der Datenbanken eines Docker-Stacks (Standard 3) |
| `DEPLOYS_PERF_FAST_SECS`, `DEPLOYS_PERF_FAST_EVERY` | solange der Mac gelb oder rot ist, sieht der Perf-Agent alle `EVERY` (5) Sekunden nach, bis `SECS` (50) Sekunden nach seinem Start; `SECS` 0 schaltet das ab |
| `DEPLOYS_PERF_NORECORD` | `1`: `perf status` zeichnet seine Stichprobe nicht auf |
| `DEPLOYS_PERF_LABEL` | das launchd-Label des Performance-Agents (Standard `app.deploycenter.perf`) |
| `DEPLOYS_PERF_TASKPOLICY` | das Programm `taskpolicy`, durch das `perf gate` einen schweren Befehl mit Hintergrundpriorität laufen lässt (Standard /usr/sbin/taskpolicy; Tests zeigen es auf eine Attrappe) |
| `DEPLOYS_PERF_NOTIFY_CMD` | ein Programm, das statt einer Mac-Mitteilung mit Titel und Text aufgerufen wird (keine Shell) |
| `DEPLOYS_ROUTINE_TOKEN` | das Token einer Claude-Routine statt des Schlüsselbunds (für CI; nie in eine Kommandozeile schreiben) |
| `DEPLOYS_CLAUDE_PROJECTS` | wo Claude Code seine Projektordner ablegt (Standard `~/.claude/projects`) |
| `DEPLOYS_CLAUDE_USAGE_NOW` | eine feste Uhr (Epoch-Sekunden) für `deploys claude-usage` und die anderen Claude-Sitzungsprüfungen; für Tests |
| `DEPLOYS_AUTOFIX_PER_DAY`, `DEPLOYS_AUTOFIX_PER_PROJECT` | Autofix-Obergrenzen je 24 h (Standard 6 und 2; `0` = keine Obergrenze); auch `~/.config/deploys/autofix-limits.json` mit `perDay` und `perProject`, die Variablen gewinnen |
| `DEPLOYS_ENVDIFF_TTL` | wie lange `env-diff --cached`, `preview` und `plan` die Variablennamen eines Projekts behalten, in Sekunden (Standard 900) |
| `DEPLOYS_CLAUDE_BIN` | die `claude`-CLI, die `deploys desktop-sessions` nach dem angemeldeten Konto fragt (Standard: auf dem PATH gefunden) |
| `DEPLOYS_PRS_REPO`, `DEPLOYS_PRS_REPORT`, `DEPLOYS_PRS_STATE_FILE`, `DEPLOYS_PRS_SPEED`, `DEPLOYS_PRS_OFFLOAD` | von `deploys speed` für seine Worker gesetzt: ein Repo (`owner/name`, mit eigener Sperre), die GitHub-Antwort, die die Runde las, die Zustandsdatei des Workers, `1` für keine Obergrenzen und mehrere Merges je Basis, und `1`, solange die Lastwache zurückgetreten ist (Konflikte an die Routine oder pausiert, lokale Prüfungen pausiert) |
| `DEPLOYS_LOADGUARD_SNAPSHOT` | nur für Tests (mit `DEPLOYS_TESTING=1`): das JSON von `deploys perf status`, das die Lastwache statt des Macs liest |
| `DEPLOYS_SPEED_FOCUS_APPS_DIR`, `DEPLOYS_SPEED_FOCUS_GRACE`, `DEPLOYS_SPEED_FOCUS_WAIT` | `deploys speed focus` (Tests): wo Apps gesucht werden (Standard `/Applications` und `~/Applications`), die Sekunden, die beschäftigte Sitzungen bekommen (Standard 180), und die Sekunden, die eine App zum Beenden bekommt (Standard 60) |
| `DEPLOYS_SPEED_CPUS`, `DEPLOYS_SPEED_LOAD`, `DEPLOYS_SPEED_MAX`, `DEPLOYS_SPEED_IDLE`, `DEPLOYS_SPEED_DIR` | `deploys speed`: die Zahl der Kerne und die Last, die angenommen werden (Tests), die längste Folge von Runden, die ein Jobstart läuft (Standard 3000 s), die Wartezeit nach einer Runde ohne Arbeit (Standard 30 s) und der Ordner der Worker (von der Runde gesetzt) |
| `DEPLOYS_SPEED_JOB_SECONDS`, `DEPLOYS_SPEED_ROUND_SECONDS`, `DEPLOYS_SPEED_POLL` | `deploys speed`: harte Limits für einen Job (Standard 600 s) und eine Runde (Standard 900 s), die vor `jobSeconds` und `roundSeconds` in `speed.json` gehen; und die Sekunden zwischen den Prüfungen beim Warten auf einen Job (Standard 1, in Tests niedriger) |
| `DEPLOYS_KEEP_CLAUDE_CONFIG` | `1`: das `CLAUDE_CONFIG_DIR` der Umgebung behalten statt des gespeicherten Claude-Kontos, das mit `deploys prs claude use` gewählt wurde ([PRS.md](PRS.md#several-claude-accounts)) |
| `DEPLOYS_PRS_SHARD` | von `deploys speed` mit `DEPLOYS_PRS_REPO` gesetzt: `k/n`, der Worker nimmt nur seinen Anteil der Pull Requests dieses Repos, so lösen mehrere Worker Konflikte in einem Repo nebeneinander |
| `DEPLOYS_PRS_CLONE_WAIT` | Sekunden, die `deploys prs` auf den ersten Klon eines Repos wartet, bevor es mit den anderen weitermacht und den Klon im Hintergrund lässt (Standard 120) |
| `DEPLOYS_PRS_FORCE` | `1`: `deploys prs run` läuft auch bei eingeschaltetem Speed-Modus (seine Runden erledigen sonst diese Arbeit, und ein einfacher Lauf stoppt mit einem Hinweis) |
| `DEPLOYS_PRS_EVERY`, `DEPLOYS_PRS_TIMEOUT` | `deploys prs`: Sekunden zwischen geplanten Läufen (Standard 300) und das Meiste, was ein Konfliktfix durch Claude dauern darf (Standard 1800); docs/PRS.md |
| `DEPLOYS_GITLAB_HOSTS` | selbst betriebene GitLab-Hosts (docs/GITLAB.md) |
| `GH_HOST` | die Variable von `gh`: ein GitHub Enterprise Server statt github.com; geht vor `deploys github host` |
| `DEPLOYS_HTTP_TRACE` | `1`: eine Zeile je Aufruf an eine Plattform auf stderr (Methode, Pfad ohne Query, Status, Zeit; kein Header, kein Body); `--debug` setzt es |
| `DEPLOYS_TABLE_FIT` | `1`: Tabellen werden auch dann auf `COLUMNS` gekürzt, wenn die Ausgabe kein Terminal ist (für Tests) |
| `DEPLOYS_QUIET`, `DEPLOYS_DEBUG` | was das globale `--quiet` und `--debug` setzen: nur das Ergebnis; der Trace der Aufrufe |
| `DEPLOYS_PARALLEL` | wie viele Plattform- oder Git-Host-Lesevorgänge in einer Liste gleichzeitig laufen (Standard 8, höchstens 32; 3, solange GitHubs Budget unter 1000 liegt) |
| `DEPLOYS_REPOS_PARALLEL` | wie viele Repos `deploys repos` gleichzeitig ansieht (Standard 6) |
| `DEPLOYS_REPOS_IDLE_MIN` | Minuten, die ein verknüpfter Worktree unbenutzt sein muss, bevor `deploys repos sync` ihn entfernt (Standard 1440) |
| `DEPLOYS_REPOS_NO_GH`, `DEPLOYS_REPOS_NO_LSOF` | `1`: `deploys repos` fragt kein `gh` nach gemergten Pull Requests / kein `lsof` nach Prozessen in einem Worktree |
| `DEPLOYS_COMPLETION_REFRESH` | Stunden, nach denen die Tab-Vervollständigung die Projektnamen im Hintergrund neu liest (Standard 24; `0` nie) |
| `DEPLOYS_HOOK_ENV` | `minimal`: ein `hooks.d`-Skript bekommt nur das Nötigste deiner Umgebung (siehe „Hooks“ unten) |
| `DEPLOYS_HOOK_KEEP` | Namen der Variablen, die ein `hooks.d`-Skript trotzdem bekommt, mit Leerzeichen oder Komma getrennt |
| `DEPLOYS_HTTP_TIMEOUT` | Sekunden, die ein Versuch eines Plattform-Aufrufs dauern darf (Standard 60); `--http-timeout` setzt es |
| `DEPLOYS_RETRIES` | wie oft ein Plattform-Aufruf nach Ratenlimit, 5xx oder keiner Antwort wiederholt wird (0 bis 5, Standard 2); ein Start, der angekommen sein kann, wird nie noch einmal geschickt; `--retries` setzt es |
| `HTTP_DEADLINE` | Sekunden, die ein Plattform-Aufruf insgesamt dauern darf, Versuche und Wartezeiten eingerechnet (Standard 120) |
| `DEPLOYS_CLOUDFLARE_PER_PAGE` | Seitengröße der Cloudflare-Projektliste (Standard 10) |
| `DEPLOYS_ANTHROPIC_API_KEY` | der Schlüssel für `deploys ai`, vor `ANTHROPIC_API_KEY` und dem Schlüsselbund |
| `DEPLOYS_ANTHROPIC_API` | die Basisadresse der Anthropic-API für `deploys ai` (Standard `https://api.anthropic.com/v1`); sie muss `https` sein, weil sie deinen Schlüssel bekommt |
| `DEPLOYS_VERCEL_USD_PER_MIN`, `DEPLOYS_RENDER_USD_PER_MIN` | Preise je Build-Minute für `simulate` und `ledger` |
| `DEPLOYS_AGENT_AUTHORS`, `DEPLOYS_AGENT_LABELS`, `DEPLOYS_AGENT_BRANCHES` | wer in `cost-per-pr --by-author` und im [Digest](../integrations/digest/README.de.md) als Agent zählt: Logins und Co-Autoren (`*` und `?` erlaubt), Labels, Branch-Anfänge; jede ersetzt ihre eingebaute Liste |
| `DEPLOYS_SAVINGS_TTL` | Sekunden, die `simulate` und `ledger` die gelesenen Pushes und Builds wiederverwenden (Standard 3600, `0` liest neu) |
| `DEPLOYS_TIMEOUT` | der ältere Name von `DEPLOYS_CLI_TIMEOUT`, benutzt, wo dieser nicht gesetzt ist |
| `DEPLOYS_LOG_MAX_BYTES` | Größe, ab der ein Job-Log in `.1` umbenannt wird (Standard 1 MB); Läufe von launchd rotieren selbst, andere mit `DEPLOYS_LOG_ROTATE=1` |
| `DEPLOYS_CLI_TIMEOUT` | Sekunden, die ein `gh api`- oder `vercel api`-Aufruf dauern darf (Standard 90; `0` kein Limit; dreimal so lang für `gh pr create`, `merge` und ähnliche; `glab api` folgt `DEPLOYS_GITLAB_TIMEOUT`). Die Vercel-CLI fragt zuerst `DEPLOYS_VERCEL_TIMEOUT` (Standard 60), dann diesen |
| `DEPLOYS_MAX_CONCURRENT` | höchstens so viele Builds eines `deploy-changed`-Laufs gleichzeitig, über alle Plattformen (`--max-concurrent` gilt zuerst; sonst die Zahl in `~/.config/deploys/max-concurrent`, die auch der geplante Job liest; `0` keine Grenze) |
| `DEPLOYS_MAX_CONCURRENT_WAIT` | Sekunden, die `deploy-changed` unter dieser Grenze auf einen freien Platz wartet, bevor es ein Projekt überspringt (Standard 1800) |
| `DEPLOYS_PROVIDER_TIMEOUT` | Sekunden, die ein Anbieter zum Auflisten seiner Projekte für `changed`, `plan` und die App brauchen darf (Standard 600; `0` kein Limit); danach wird er als nicht lesbar genannt, und die anderen zählen trotzdem |
| `DEPLOYS_CONFIRM_TIMEOUT` | Sekunden, die die Frage vor einer Live-Änderung im Terminal auf eine Antwort wartet (Standard: kein Limit); danach ist die Antwort „nein“, und nichts wird geändert |
| `DEPLOYS_JOURNAL_STRICT` | `1`: Lässt sich eine Zeile nicht in den Verlauf schreiben (volle Platte, schreibgeschützte Datei), bricht der Befehl mit einem Fehler ab statt mit einer Warnung, für Setups, die ein lückenloses Protokoll brauchen |
| `DEPLOYS_VERCEL_TIMEOUT` | Sekunden, die ein `vercel`-Aufruf dauern darf (Standard 60; fällt auf `DEPLOYS_CLI_TIMEOUT` zurück, wenn dieser gesetzt ist) |
| `DEPLOYS_VERCEL_REST` | `1` schickt Vercel-Aufrufe mit dem Token (Schlüsselbund oder `VERCEL_TOKEN`) direkt an `api.vercel.com` statt über die `vercel`-CLI: kein Node-Start je Aufruf. Braucht `curl` und ein Token; ohne sie wird die CLI benutzt. Ohne die `vercel`-CLI passiert das von selbst (kein Node nötig für Listen, Deploys, Rollback, Logs und Kosten); `0` schaltet es ab |
| `DEPLOYS_VERCEL_TEAM` | die Vercel-Team-Id, wenn das Token mehrere Teams sieht |
| `DEPLOYS_AMPLIFY_PROFILE` | das Profil der aws-CLI für Amplify |
| `DEPLOYS_AMPLIFY_REGIONS` | AWS-Regionen, in denen nach Amplify-Apps gesucht wird, etwa `eu-central-1,us-east-1` (sonst `deploys amplify regions`, sonst die eine Region aus `AWS_REGION` oder dem Profil) |
| `DEPLOYS_CLOUDFLARE_TOGGLE` | `1`: Cloudflare-Deploys schalten Push-Builds für den Start ein ([providers/cloudflare.md](providers/cloudflare.md)) |
| `DEPLOYS_COOLIFY_ALLOW_HTTP` | `1`: Das Coolify-Token darf an eine einfache `http://`-Instanz gehen, die nicht dieser Rechner ist |
| `DEPLOYS_COOLIFY_CACERT` | die CA-Datei einer Coolify-Instanz mit eigener Zertifizierungsstelle (sonst gilt, was `coolify set-url --cacert` vermerkt hat; [ENTERPRISE.de.md](ENTERPRISE.de.md#eigene-ca-und-proxy)) |
| `DEPLOYS_ALLOW_HTTP` | `1`: API-Aufrufe dürfen eine einfache `http://`-Adresse benutzen, die nicht dieser Rechner ist (sonst nur `https`; ein Tippfehler in einer API-Adresse darf keinen Schlüssel unverschlüsselt senden) |
| `DEPLOYS_NETLIFY_POLLS` | wie oft ein Netlify-Start nach seinem neuen Build sucht (Standard 15) |
| `<NAME>_CMD` | ein Befehl, der einen Schlüssel ausgibt, gefragt nach der Variablen `<NAME>` und vor dem Schlüsselbund (`RENDER_API_KEY_CMD='op read op://vault/render/key'`; 1Password, pass, Vault, ein Firmenwerkzeug). Erste Zeile seiner Ausgabe, 20 s Limit. Für CI und für Macs, auf denen der Schlüsselbund tabu ist. Aus dem MCP-Server, VS Code oder Raycast gestartet, bekommt `deploys` nur eine Positivliste ihrer Umgebung: nenne in `DEPLOYS_PASS_ENV`, was der Befehl braucht (`OP_SERVICE_ACCOUNT_TOKEN`, `VAULT_ADDR,VAULT_TOKEN`) |
| `DEPLOYS_NOTIFY_CMD` | dein eigener Befehl für Mitteilungen (ntfy, ein Webhook über `curl`, `notify-send` unter Linux): der Text steht auf seiner Standardeingabe und in `DEPLOYS_MESSAGE`, 20 s Limit. `deploy-changed` sendet am Ende eine, wenn es etwas gestartet hat und niemand das Terminal beobachtet (der geplante Job) |
| `DEPLOYS_CODEX` | die Codex-CLI, die `deploys codex` ausführt (Standard `codex` im PATH) |
| `DEPLOYS_CODEX_MODEL` | ein Modell für `codex exec --model` in `deploys codex` (Standard: worauf Codex eingestellt ist) |
| `DEPLOYS_CODEX_TIMEOUT` | Sekunden, die ein Codex-Lauf von `deploys codex` dauern darf (1800) |
| `DEPLOYS_CODEX_FILES` | ab so vielen Dateien liest die erste Prüfung ein Repo Ordner für Ordner (1500) |
| `DEPLOYS_CI_GRACE` | Sekunden, in denen ein junger Commit ohne jeden Check für `--when-green` als „CI noch nicht gestartet“ gilt (Standard 90; [SAFE-DEPLOY.md](SAFE-DEPLOY.md)) |
| `DEPLOYS_CI_IGNORE` | ein regulärer Ausdruck für Check-Namen, die für `--when-green` nicht zählen (ein optionaler Check, der immer rot ist) |
| `DEPLOYS_NO_JOURNAL` | `1`: ein Start aus dem Terminal schreibt keine Journal-Zeile (Tests, Container) |
| `DEPLOYS_CALLER` | `app`: von der Mac-App gesetzt, wenn sie `deploys` ausführt; die Journal-Zeile des Terminals entfällt, weil die App ihre eigene schreibt (in Skripten nicht setzen: du verlierst den Journal-Eintrag) |
| `DEPLOYS_LIB` | `1`: `source deploys` lädt nur die Funktionen und führt nichts aus (so arbeiten `providers/hook.sh` und die Tests) |
| `DEPLOYS_TARGET` | für `hooks.d`-Skripte gesetzt: `production` oder `preview` |
| `DEPLOYS_HOOK_TIMEOUT` | Sekunden, die ein `hooks.d`-Skript laufen darf (Standard 300; `0` kein Limit; siehe „Hooks“ unten) |
| `DEPLOYS_SYSTEMD` | `1`: unter Linux werden die geplanten Jobs zu systemd-Timern des Benutzers (nur beim ersten nötig) |
| `DEPLOYS_STATE_AUTO` | `off`: ein Deploy aus dem Terminal und ein gemergter Autofix-Pull-Request fügen dem Projektgedächtnis keine Zeile hinzu (`deploys state`, [STATE.md](STATE.md)) |
| `DEPLOYS_ACCOUNTS_HINT` | `off`: das Claude-Code-Plugin gibt einer Sitzung zu Beginn keine Kontenliste mit (wie die Plugin-Option `accounts_hint`) |
| `DEPLOYS_STATE_HINT` | `off`: das Claude-Code-Plugin gibt einer Sitzung zu Beginn kein Projektgedächtnis mit (wie die Plugin-Option `state_hint`) |
| `DEPLOYS_STATE_LINES` | wie viele Zeilen des Projektgedächtnisses das Plugin einer Sitzung zu Beginn mitgibt (Standard 40) |
| `DEPLOYS_KEY_MAX_AGE_DAYS` | `deploys doctor --text` warnt, wenn ein Schlüssel im Schlüsselbund vor mehr als so vielen Tagen gespeichert wurde (Standard 180; `0` schaltet es aus) |
| `DEPLOYS_LOG_ROTATE` | `1`: das Job-Log dieses Laufs rotieren (die Jobs von `schedule`, `guard schedule` und `autofix schedule` setzen es; `DEPLOYS_LOG_MAX_BYTES` ist die Größe) |
| `DEPLOYS_NET_PROBE` | Adresse, die `verify` vor einem Rollback fragt, wenn keine Prüfung eine Antwort bekam: keine Antwort dort heißt, dieser Mac ist offline und nichts wird zurückgerollt (Standard `http://captive.apple.com`) |
| `DEPLOYS_FOLLOW_EVERY` | Sekunden zwischen zwei Abfragen von `logs --follow` (Standard 5) |
| `DEPLOYS_STRIP_ESC` | `1`: Farben und Steuerzeichen auch auf einer Pipe oder in einer Datei aus Build-Logs schneiden (für Text, der in ein Ticket kommt) |
| `DEPLOYS_AUTOFIX_ENGINE` | wo Autofix läuft: `local` (Standard, die `claude`-CLI auf diesem Mac) oder `cloud` (die Routine); geht vor `~/.config/deploys/autofix-engine` ([AUTOFIX.md](AUTOFIX.md)) |
| `DEPLOYS_ROUTINE_API` | wohin die Übergaben von Autofix gehen (Standard die Routines-API von Anthropic; nur https, sie bekommt dein Token) |
| `DEPLOYS_ROUTINE_BETA` | der `anthropic-beta`-Header dieser Aufrufe (Standard `experimental-cc-routine-2026-04-01`); setze ihn, wenn Anthropic die Beta umbenennt und Autofix mit einem API-Fehler antwortet ([AUTOFIX.md](AUTOFIX.md)) |
| `DEPLOYS_SCAN_FOREGROUND` | `1`: `scan start` und `check start` laufen im Vordergrund statt als Hintergrundprozess, damit ein CI-Job nach dem Scan endet ([SCAN.md](SCAN.md)) |
| `PAGER` | im Terminal laufen `history`, `timeline`, `journal export`, `journal report` und `config` durch diesen Pager (Standard `less -FRX`: was auf den Bildschirm passt, bleibt stehen). `PAGER=cat` oder `PAGER=` schaltet ihn ab; eine Pipe und `--json` nie |
| `DEPLOYS_TEAM_REFRESH` | `1`: die gemeinsamen Dateien von GitHub neu lesen, egal wie alt der Cache ist (wie `team refresh`; das Alter ist `DEPLOYS_TEAM_TTL`) |
| `DEPLOYS_LAUNCH_DIR` | ein anderer Ordner für die launchd-Jobdateien (Standard `~/Library/LaunchAgents`; für Tests und Konten in einer Sandbox) |
| `NO_COLOR` | keine Farbe |
| `--color=always`, `--color=never`, `--color=auto`, `--no-color` | auf der Kommandozeile, überall; der letzte gilt und schlägt `NO_COLOR` und `CLICOLOR_FORCE` (`auto` löscht beide: ein Terminal bekommt Farbe, eine Pipe nicht) |
| `--plain` | auf der Kommandozeile, überall | Tabellen als Zeilen mit Tabs: keine Kopfzeile, keine Auffüllung, keine Farbe und keine Summenzeile unter `changed`, `status` und `idle`. Für Skripte (`deploys changed --plain \| cut -f2`); nicht `--no-header`, das bei `hook add` einen HTTP-Header meint |

**Budgetbremse.** `budget.json` (`deploys budget set 50`) hält die Dollar im Monat an Vercel-Build-Kosten.
Bevor `deploy-changed --yes` etwas startet, addiert es die Kosten dieses Monats bis gestern
(`deploys costs`) und die Schätzung des Plans für den Lauf; über dem Budget hält es an, außer mit
`--force "warum"`, und der Grund kommt ins Journal. Lassen sich die Kosten nicht lesen (kein Vercel,
Abrechnung gestört), warnt es und macht weiter; mit einem strikten Budget (`deploys budget set <usd> --strict`) hält es
stattdessen an. Render hat keine Abrechnungs-API, seine Kosten des laufenden Monats stehen also nicht in der Summe (die
Schätzung des Plans zählt Render-Builds mit bekanntem Preis). `deploys costs --json` nennt Tage, die es nicht lesen konnte (`missingDays`), und
summiert je Monat (`months`).

`DEPLOYS_NOW` (die Zeit, die die Fensterregeln lesen) zählt nur mit `DEPLOYS_TESTING=1`: es ist für Tests. Dasselbe gilt für `DEPLOYS_TEST_TODAY` (der UTC-Tag, ab dem `costs` und das Budget zählen). Mit `DEPLOYS_DISK_BG=1` startet ein Test die Speicher-Läufe im Hintergrund, die Tests sonst auslassen.

`deploys hooks install` legt einen kleinen `pre-push` in den Hooks-Ordner des Repos (den von git selbst oder
`core.hooksPath`). Ein vorhandener `pre-push` bleibt als `pre-push.local` erhalten und läuft zuerst; sein
„Nein“ stoppt den Push weiterhin. `deploys hooks uninstall` stellt ihn wieder her. Mit Husky gibt es stattdessen die Zeile aus,
die in `.husky/pre-push` gehört; mit lefthook, pre-commit oder simple-git-hooks die Zeilen für deren eigene Konfiguration. Der Check selbst liest nur GitHub-Remotes.

`deploys hooks install --global --yes` legt die Prüfung in gits Vorlagen-Ordner (`init.templateDir`; hast du keinen,
wird `<config>/git-template` gesetzt), sodass jedes Repo, das du ab dann klonst oder mit `git init` anlegst, sie hat.
Vorhandene Repos bleiben wie sie sind: `git init` darin ausführen (ein vorhandener Hook bleibt), oder
`deploys hooks install <repo>`. Ein globales `core.hooksPath` wird nicht benutzt, es schaltet die eigenen Hooks jedes
Repos ab; ist eines gesetzt, wird nichts installiert. `uninstall --global` nimmt sie wieder heraus.

`window.json` kann eine Zeitzone nennen: `{"tz":"Europe/Berlin","deny":[…]}`. `deploys window` warnt
vor Schlüsseln und Zeiten, die es nicht versteht. Eine Regel über Mitternacht (`"from":"22:00","to":"06:00"`)
gehört zu dem Tag, an dem sie beginnt.

## Regeln

`rules.json` im Konfigurationsordner (der Regel-Editor der App schreibt sie) sagt „wenn … dann …“ für das
tägliche Deploy:

```json
{"rules":[{"name":"docs ship by themselves","enabled":true,
           "when":{"projects":["vercel/*"],"paths":["docs/**","*.md"],"onlyPaths":true,"ciGreen":true},
           "then":"deploy"},
          {"name":"api waits a day","when":{"projects":["render/api"],"minAgeHours":24},"then":"hold"}]}
```

Jede genannte Bedingung muss gelten. `projects` sind `<platform>/<name>` (`*` passt auf jeden Teil).
`paths` sind Globs (`**` beliebige Ordner, `*` innerhalb eines Ordners; ohne `/` der Dateiname irgendwo);
`onlyPaths: true` heißt, jede geänderte Datei passt, sonst genügt eine. Die geänderten Dateien
werden von GitHub (unter 300 Dateien), GitLab oder Bitbucket gelesen. `labels`: ein Pull Request des Head-Commits hat eins (GitHub und GitLab;
Bitbucket hat keine). Lassen sich Dateien oder Labels nicht lesen, hält eine `hold`-Regel, die danach fragt, zurück und sagt es
(„changed files could not be read“); eine `deploy`- oder `notify`-Regel passt dann nicht. `minAgeHours`: der älteste
wartende Commit ist so alt; `minAgeDays` ist dasselbe in Tagen. `minCommits` und `minPRs`: mindestens
so viele Commits oder Pull Requests warten (erst sammeln, dann ausliefern). Bedingungen sind UND: `{"minAgeDays":3,"minPRs":200}`
heißt drei Tage und 200 PRs; für „50 Commits oder 3 Tage“ schreibe zwei Regeln. `ciGreen`: die CI des Heads ist grün oder hat keine Checks.

Die erste aktivierte Regel, die auf ein Projekt passt, entscheidet: `hold` lässt es aus `deploy-changed`
und `plan` heraus (genannt, als übersprungen gezählt); `deploy` ist das, was `deploy-changed --by-rules` startet (das
Deploy-Fenster und das Budget zählen weiter); `notify` zeigt sich nur in `rules check`. Eine `deploy`-Regel
ohne Bedingung wird ignoriert. `deploys rules check [--json]` zeigt jede Regel gegen jedes
wartende Projekt: `[{rule, index, project, platform, name, matched, action, unmet}]`.

Overrides pro Projekt stimmen ein Projekt ab, ohne eine zweite Regel: `"overrides": {"vercel/docs": {"minAgeHours": 1, "skip": ["api waits a day"]}}`.
Der Schlüssel ist `<platform>/<name>` (`*` passt auf jeden Teil; jeder Treffer gilt, in der Reihenfolge der Datei). Eine Zahl oder ein Schalter, den die Regel schon hat
(`minAgeHours`, `minAgeDays`, `minCommits`, `minPRs`, `ciGreen`, `onlyPaths`, `paths`, `labels`), wird für dieses Projekt ersetzt, nur mit demselben Typ;
ein Override fügt nie eine Bedingung hinzu. `skip` nennt Regelnamen, die für das Projekt nicht gelten.

## Neue JSON-Felder

- `deploys domains --json`: `complete` (false, wenn ein Host nicht aufgelistet werden konnte: seine Domains fehlen in der Liste). `deploys phone-feed --refresh` behält dann den älteren Domain-Teil, und seine Einsparungen sind null (nicht 0 $), solange keine Einsparung einen Preis hat. Der Teil `actions` (täglich, aus `deploys actions-audit --json --exit-zero`) trägt nur Zahlen und Repo-Namen: Workflows mit `permissions: write-all`, nicht an einen Commit gepinnte Actions, die schlimmsten 10 Repos; nicht lesbare Repos werden gezählt, nie geraten.
- die `details` eines Projekts (ein interner Aufruf `<owner/repo> <live sha> [<branch>]`): `secrets` (`[{file, line, kind}]`, Zeilen,
  die im Diff dazukamen und wie ein Schlüssel oder eine Passwort-Zuweisung aussehen; der Wert wird nie ausgegeben),
  `lockfiles` (`[{file, additions, deletions}]`), `unverified` (Commits ohne verifizierte
  Signatur) und je Commit `verified` / `verification`.
- `deploys autofix status --json`: `summary` `{handedOver, opened, merged, redeployed}`.
- `deploys costs --json`: `missingDays`, `months`. `services` (Kosten je Dienstart im Zeitraum) und `newServices` (berechnet, aber nicht in der älteren Hälfte der gelesenen Tage). Nur Anzeige; nichts wird begrenzt oder gesperrt.
- `deploys doctor`: `githubRateLimit` `{remaining, limit, resetAt}` (null ohne GitHub-Anmeldung).
- Das Journal: Zeilen, die die CLI schreibt, tragen `prevHash`, den SHA-256 der Zeile davor, wie sie in der Datei steht, ihr Zeilenumbruch eingeschlossen (ein CR vor dem Zeilenumbruch gehört zur Zeile, ein Umschreiben mit anderen Zeilenenden zeigt sich also als Änderung).
- Das Journal, nach `deploy --wait`: Ist das Ende gesehen (live, fehlgeschlagen oder abgebrochen), folgt auf die Zeile „Started …“ eine zweite mit `seconds` (Dauer des Deploys), `deployId`, `sha` und `followUp:true` (zählt nicht als weiterer Deploy). Ein `--timeout` schreibt keine.
- Das Journal, während ein anderer Lauf die Sperre hält: Der Eintrag wartet in `journal.jsonl.pending` und kommt mit dem nächsten Eintrag oder dem nächsten `deploys journal …` dazu, damit nie zwei Zeilen auf dieselbe zeigen.
- `deploys schedule status --json`: `{at, args, scheduled, pathMissing, skipped, every, named, last}` (`every` ist der Intervall-Job, `named` die benannten täglichen Jobs).
- `deploys autofix --preview --only <platform> <project> --json`: `{project, platform, repo, deployId,
  sha, routine, prompt, payload, masked_log, class, reason}`. Nur die Routine-Id, nie ihr Token;
  nichts wird gesendet oder aufgezeichnet. Ohne perl (keine Maskierung) bricht es ab.
- `deploys autofix status --json`: je Auslösung `class` (`env`, `auth`, `quota`, `outage`, `dependency`,
  `code`, `unknown`) und `reason` (die maskierte Log-Zeile, die das sagt); `null` bei älteren Auslösungen.
- `deploys triggers --json`: Build-Einträge tragen `minutes` und `usd` (Minuten × dein Preis je Minute
  aus `deploys price`; `null`, wenn eines unbekannt ist).
  Ein Eintrag `{kind: "unchecked", where, detail}` heißt, dass dieser Ort nicht gelesen werden konnte, er ist also nicht
ist bekannt als ruhig. Er wird nur genannt, wenn derselbe Ort auch beim Lauf davor fehlschlug; scheitern drei
von vier Lesevorgängen oder mehr, wartet der Check 20 s (`DEPLOYS_TRIGGERS_RETRY_S`), liest erneut und gibt bei weiterem Scheitern einen Eintrag
`{kind: "retry", where: "all", detail}` statt der „unchecked“-Einträge.
- `deploys team add` nimmt auch `https://github.com/owner/repo(.git)` und `git@github.com:owner/repo.git`.
- `deploys verify <p> --json`, wenn nichts geprüft wurde (Exit 3, nachdem nach dem neuesten Deploy gesucht wurde): `{project, checked:false, reason}` mit `reason` `watch-timeout`, `unreachable`, `not-live`, `no-address`, `network` (dieser Mac ist offline) oder `script` (`--script` konnte nicht laufen). Mit `--blank-check`, `--console` oder `--script` enthält die Antwort auch `page`, `console` oder `script`.
- `deploys verify <p> --json`: `checks` `[{url, codes, healthy}]`, einer je gefragtem Check. `url` und
  `codes` bleiben die des ersten fehlgeschlagenen Checks (sonst des ersten).

- `deploys <p> autodeploy-on … --dry-run` wird nur an einen Provider weitergegeben, dessen Meta
  `"onDryRun": true` sagt; eine ältere Provider-Datei würde das Flag ignorieren und Auto-Deploy wirklich einschalten,
  darum bricht `deploys` stattdessen mit einem Fehler ab.
- `deploys logs <p> --runtime`: das Log des laufenden Dienstes, für Provider mit `"runtimeLogs": true`
  (maskiert wie Build-Logs); andere sagen das.
- `lib/http.sh`: `HTTP_HEADERS=<file>` behält die Antwort-Header; ein Body `@<file>` wird daraus gelesen.

## Checks, Gruppen und Beobachter in deploy-center.json

- `projects.<name>.checks`: `["/health", {"path": "/api/ping", "expect": "2xx"}]`. Ohne `--path`
  fragt `deploys verify` jeden davon (dreimal, wie bisher); ein fehlschlagender lässt den Check scheitern. Nur
  HTTP-Pfade: eine gemeinsame Datei nennt nie einen Befehl, der auf deinem Mac läuft.
- `groups.<name>` kann `{"order": ["api", "web"], "checks": true, "stopOnFail": true}` sein. Mit
  `checks` führt `deploys deploy <group>` je Mitglied einmal `deploys verify <member> --no-rollback` aus, sobald es
  live ist (auch beim letzten); mit `stopOnFail` stoppt ein fehlgeschlagener Check den Rest der Gruppe. Eine
  Gruppe als einfache Liste funktioniert wie bisher.
- `observers` kann `{"login": "a-login", "until": "2026-12-31"}` enthalten: ein Beobachter bis zum Ende
  dieses Tages (UTC); eine volle ISO-Zeit zählt auf die Sekunde. Ein Datum, das sich nicht lesen lässt, behält den Beobachter.

## Auf einem Server oder in CI

- `RENDER_API_KEY` ersetzt den Schlüsselbund; jeder andere Provider hat seine eigene Variable
  (README-CLI.md listet sie auf).
- `VERCEL_TOKEN` liest die Vercel-CLI statt `vercel login`. Installiere die CLI im
  Runner (`npm i -g vercel`): ohne sie ist Vercel nicht „bereit“ und bleibt außen vor.
- `GH_TOKEN` für `gh`. Ohne es ist kein Branch-Head bekannt, und nichts gilt als geändert.
- `DEPLOYS_CONFIG`: ein Ordner mit deiner `vercel-repos.json`. Bewahre ihn zwischen Läufen auf (ein Cache-Schritt):
  ohne ihn ist kein Vercel-Projekt deploybar.

Siehe [examples/](../examples/) für ein tägliches Deploy aus GitHub Actions.

## Profile: ein zweites Konto

Zwei Vercel-Teams oder zwei Render-Konten: `DEPLOYS_PROFILE=<name>` (Buchstaben, Ziffern, `-`, `_`) gibt der CLI einen
zweiten Satz Konten.

```bash
DEPLOYS_PROFILE=work deploys render set-key < key.txt
DEPLOYS_PROFILE=work deploys changed
```

- Konfiguration, Caches, Sperren und Einstellungen liegen in `<config>/profiles/<name>/` (Plattformen an oder aus,
  `vercel-team`, Fenster ...).
- Die Schlüssel der Plattformen sind eigene Schlüsselbund-Einträge, `deploy-center-<plattform>@<name>`. Es gibt keinen
  Rückfall auf den Standard-Schlüssel: Was fehlt, fehlt.
- Ein Schlüssel in der Umgebung (`RENDER_API_KEY`, `VERCEL_TOKEN` ...) geht weiterhin vor, also entferne die deines anderen Kontos.
- Logins anderer Werkzeuge werden nicht getrennt: Ohne Token nimmt Vercel das Login der `vercel`-CLI (das Team je Profil
  setzt `deploys vercel team <id>`). Anthropic-Schlüssel, Routine-Tokens und `gh` bleiben gemeinsam.
- Hintergrund-Jobs gibt es einmal je Mac: Wer einen mit gesetztem Profil einschaltet, lässt ihn mit diesem Profil laufen.
- Die Mac- und die iPhone-App nutzen das Standardprofil.

## Einstellungen

Einstellungen liegen in `~/.config/deploys/` (oder `$DEPLOYS_CONFIG`):

- `vercel-repos.json`: aus welchem Repo und Branch jedes Vercel-Projekt deployt. Wird geschrieben, wenn
  Auto-Deploy ausgeschaltet wird. Behalte sie: sie ist die einzige Aufzeichnung, woher ein getrenntes Projekt kam.
- `vercel-team`: die Team-Id, automatisch erkannt (leer bei einem persönlichen Konto).
- `vercel-slug`: der Name des Teams (oder deines Nutzers) in Dashboard-Adressen, einmal gelesen und mit der Team-Id behalten, zu der er gehört.
- `providers.json`: welche Provider an sind, sobald mit `deploys providers` geändert.
- `window.json`: wann Deploys geschlossen sind ([SAFE-DEPLOY.md](SAFE-DEPLOY.md)).
- `overrides.json`, `readonly`: die Team-Einstellungen dieses Macs ([TEAM.md](TEAM.md)).
