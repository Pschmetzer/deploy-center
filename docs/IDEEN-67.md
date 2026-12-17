# Ideen, Runde 67

Eine Suche in den übrigen Kern-Dateien von `lib/` (A bis M), die nicht `x-*` sind und keiner anderen Session gehören.
Geprüft und in Ordnung: keine bash-3.2-Fallen; die `head`/`grep -q`-Pipes lesen Dateien oder kleine Eingaben, oder ihr
Status zählt nicht (`errexit` gilt in `$( )` nicht). Die Provider haben keine solchen Pipes. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] lib/clean.sh — `clean --yes --docker` (der tägliche Job) endete still, wenn ein Docker-Prune scheiterte („a prune operation is already running“): Ordner schon gelöscht, aber keine Journal-Zeile, kein Bericht, Docker's Exit → der Prune darf scheitern, eine Zeile sagt es. Status: PR.
- [Bug|L] lib/health.sh — der CI-Teil der Punktzahl zählte nie: die Liste nennt die Plattform per id („vercel“), das Journal per Label („Vercel“); die Tests nahmen „Vercel“ in beiden → `health_ci_json` schreibt das Label. Status: PR.
- [Bug|M] lib/forecast.sh — eine kaputte `budget.json` endete mit Exit 5 ohne ein Wort → klarer Fehler mit Datei, wie `budget_json`. Status: PR.
- [Bug|M] lib/insights.sh — `recovery` schnitt das erste große T jeder Zeile ab („racker (Vercel)“), das T der Zeit blieb → nur das T der Zeit wird ersetzt. Status: PR.
- [Bug|M] lib/export.sh — war das jüngste Detail leer, verlor `$( )` die letzte Zeile, die Zahl stimmte nicht und alle Details wurden „[not exported]“ → eine Endmarke. Status: PR.
- [Bug|M] lib/insights.sh — `timeline --platform cloudflare` (fly, amplify, ghpages, digitalocean, firebase, deno) fand nichts, weil das Label nicht die id ist → eine id wird zum Label. Status: PR.
- [Bug|M] lib/claudeprofiles.sh — ein abgemeldetes Konto, dessen CLI JSON druckt und mit 1 endet, gab zwei Zeilen und brach `prs claude accounts` mit einem jq-Fehler → der Exit der CLI zählt nicht, nur ihre Antwort. Status: PR.
- [Bug|S] lib/insights.sh — `journal backup` und `restore`: scheiterte `journal verify`, galt die Kette als heil (`null | length` ist 0) → „?“. Status: PR.
- [Tweak|S] lib/digest.sh — „Latest failures“ zeigte UTC ohne Hinweis, der Kopf Ortszeit → Ortszeit. Status: PR.
- [Tweak|S] lib/forecast.sh — „1 deploys“ → Plural. Status: PR.
- [Bug|S] lib/autofixlocal.sh — ein Projektname mit Leerzeichen (Render erlaubt ihn) wird Teil des Branch-Namens, git lehnt ab. Status: offen.
- [Bug|S] deploys `cert_days_left` — ein Zertifikat, das vor weniger als einem Tag ablief, zeigt „0 days, RENEW SOON“ statt EXPIRED (Division rundet zur Null). Status: offen.
