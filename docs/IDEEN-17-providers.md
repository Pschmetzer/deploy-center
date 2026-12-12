# Deploy Center – Ideen, Runde 17: Anbieter (Stand 0.16.0)

Prüfung aller `providers/*.sh` auf Seiten, Wiederholungen, Zeitlimits, Fehlertexte, Schlüssel und Vertrag.
Nichts davon startet einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

## Gefunden und behoben
1. Firebase: `firebase_sites` las nur die erste Seite (100 Sites); `nextPageToken` wird jetzt gefolgt (höchstens 20 Seiten). Status: PR.
2. Heroku: `heroku_apps` las nur die ersten 200 Apps; bei Status 206 wird `Next-Range` als `Range` zurückgeschickt (höchstens 20 Seiten); der Doctor liest die Rate-Limit-Zeile weiter. Status: PR.

## Geprüft, in Ordnung
3. Zeitlimits und Wiederholung: alle Anbieter außer Hook und Railway laufen über `lib/http.sh` (10 s Verbindung, 60 s gesamt, 429 mit Retry-After, nie ein POST nach Zeitüberschreitung wiederholt). Ausnahmen mit eigenem curl-Code: Railway; Heroku (`heroku_call` wiederholt bei 429 auch einen POST nach festen 3 und 6 s und liest seit dieser Runde Retry-After, über einer Minute wird nicht gewartet – ein 429 heißt dort „nicht angenommen“).
4. Schlüssel: überall auf stdin an curl, Steuerzeichen werden ohne Aufruf abgelehnt.
5. Seiten: Koyeb, Deno, Northflank, Cloudflare, Netlify, DigitalOcean, Vercel, Render folgen ihren Seiten- oder Cursor-Feldern mit Obergrenze.

## Offen
6. Fly.io: `GET /apps?org_slug=` – Seitenlänge der Machines-API prüfen, wenn Fly sie dokumentiert; heute eine Antwort.
7. Railway: Projektliste folgt `pageInfo` (50 je Seite, höchstens 20 Seiten); Dienste je Projekt noch ohne Schleife. Status: PR.
8. Zusatzfähigkeit `preview` (`_cli_previews`) für Render, Koyeb, Northflank, Firebase (Kanäle). Firebase: PR (`firebase_cli_previews`, Vorschaukanäle mit Ablauf).
9. Zusatzfähigkeit `--no-cache` für Heroku (Build mit leerem Cache), Fly (`--no-cache` am Builder) und Railway.
10. `_history` für Cloudflare, DigitalOcean, Coolify, Amplify (Deploy-Listen gegen Fixtures prüfen, siehe IDEEN-7). Cloudflare: PR (`cloudflare_history`, Seiten zu 25, höchstens 4). DigitalOcean: PR (`digitalocean_history`, eine Seite bis 100). Coolify: PR (`coolify_history`, mit PR-Vorschauen). Amplify: PR (`amplify_history`, Jobs des Produktionszweigs).
11. Neue Anbieter: Azure Static Web Apps, Google Cloud Run (nur Redeploy der letzten Revision), Cloudflare Workers, Scalingo, Clever Cloud, Platform.sh. Jeder als eigene Datei mit Fixtures.
12. Doctor: `expiresAt` für Anbieter, deren Token ein Ablaufdatum nennt (Koyeb, Northflank), sobald die API es liefert.
