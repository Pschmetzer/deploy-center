# Hosts und was sie können

Was jeder Host unterstützt, aus den `caps`, die jede Anbieter-Datei meldet (`deploys providers --json`).

Diese Seite ist nur eine Übersicht. Die vollständige Vorlage, mit den Schritten für einen neuen Anbieter, ist nur auf Englisch: [README.md](README.md).
Vercel und Render sind standardmäßig an; die anderen sind opt-in (`deploys providers enable <host>`).

| Host | Auto-Deploy abschalten | Einen bestimmten Commit deployen (`--sha`) | Abbrechen | Zurückrollen | Build-Logs | Vorschau-Deploys |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| [Vercel](vercel.de.md) | ja | ja | ja | ja | ja | ja |
| [Render](render.de.md) | ja | ja | ja | ja | ja | nein |
| [Netlify](netlify.de.md) | ja | nein | ja | ja | nein | ja |
| [Cloudflare Pages](cloudflare.de.md) | ja | nein | nein | ja | ja | ja |
| [Cloudflare Workers](workers.de.md) | ja | ja | ja | nein | ja | nein |
| [Argo CD](argocd.de.md) | ja | ja | ja | ja | nein | nein |
| [AWS Amplify](amplify.de.md) | ja | ja | ja | ja | ja | ja |
| [DigitalOcean App Platform](digitalocean.de.md) | ja | nein | ja | ja | ja | nein |
| [Coolify](coolify.de.md) | ja | ja | ja | ja | ja | nein |
| [Fly.io](fly.de.md) | nein | nein | nein | nein | nein | nein |
| [Railway](railway.de.md) | ja | ja | ja | ja | ja | nein |
| [Heroku](heroku.de.md) | nein | nein | nein | ja | ja | nein |
| [Firebase Hosting](firebase.de.md) | nein | nein | nein | ja | nein | nein |
| [GitHub Pages](ghpages.de.md) | nein | nein | ja | ja | ja | nein |
| [Koyeb](koyeb.de.md) | nein | nein | ja | nein | ja | nein |
| [Northflank](northflank.de.md) | nein | ja | ja | nein | ja | nein |
| [Azure Static Web Apps](azureswa.de.md) | nein | nein | nein | nein | nein | nein |
| [Clever Cloud](clevercloud.de.md) | nein | ja | ja | nein | nein | nein |
| [Cloud Run](cloudrun.de.md) | nein | nein | nein | ja | nein | nein |
| [Platform.sh](platformsh.de.md) | nein | nein | ja | nein | ja | nein |
| [Scalingo](scalingo.de.md) | ja | nein | nein | nein | ja | nein |
| [Deno Deploy](deno.de.md) | nein | nein | ja | nein | ja | nein |
| [Deploy-Hook](hook.de.md) | nein | nein | nein | nein | nein | nein |

`deploys history <name> [n]` listet die letzten Deploys (Zeit, Zustand, Commit, Auslöser, Build-Dauer; auch mit `--json`) bei jedem Host außer Fly.io (seine API führt keine Liste der Releases), Azure Static Web Apps (nur der aktuelle Zustand einer Umgebung) und Deploy-Hooks (keine API dahinter).

Fly.io, Heroku und Firebase Hosting haben hinter ihrer API keinen Build-Dienst: "Deployen" startet die Maschinen oder Dynos neu (Fly.io, Heroku) oder macht eine vorhandene Version live (Firebase Hosting) und baut oder lädt nie Code hoch. Koyeb und Railway deployen das neueste Deployment oder den Service neu, und GitHub Pages löst den Workflow der Site aus. Cloud Run macht aus der neuesten Revision eine neue. Azure Static Web Apps wird nur gelesen: Dort lässt sich nichts starten. Ihre Seiten sagen genau, was jeder tut.

Ein "nein" ist das, was die API des Hosts heute erlaubt, oder das, was Deploy Center nicht an einem echten
Konto geprüft hat; die Seite jedes Hosts sagt, was davon. Ein Deploy-Hook startet nur einen Build: Eine 2xx-Antwort zählt als fertig.

Die Seiten der Hosts folgen ungefähr derselben Reihenfolge: was es dir spart, Einrichten (mit den Rechten, die das Token braucht),
Push-Deploys abschalten, Deployen, weitere Befehle, Rückgängig machen (Amplify nennt es Zurückrollen, Coolify listet seine Befehle in einem Abschnitt). Einen Host hinzufügen: siehe [PROVIDERS.de.md](../PROVIDERS.de.md).

## Seitenvorlage

Kopiere diese Gliederung für eine neue Host-Seite (die Überschriften in dieser Reihenfolge, Befehle `deploys <host> …` als Code):

```markdown
# <Host> in Deploy Center

Ein oder zwei Sätze: was es dir spart und was Deploy Center für diesen Host nicht tut.

## Was du brauchst
Das Token oder die Anmeldung und die genauen Rechte oder Scopes, die es braucht (nenne "read" und "write" getrennt).

## Einschalten
`deploys providers enable <host>`, dann `pbpaste | deploys <host> set-key`.

## Push-Deploys abschalten
Was `autodeploy-off` beim Host ändert und was es unberührt lässt.

## Von Hand deployen
`deploys <host> deploy <project>`; was `--sha`, `--preview`, Abbrechen und Zurückrollen hier tun (oder "nicht verfügbar" und warum).

## Weitere Befehle
Logs, doctor, selftest, alles, was nur dieser Host hat.

## Grenzen und Rate-Limits
Was die API des Hosts heute erlaubt und was nicht an einem echten Konto geprüft wurde.

## Rückgängig machen
Wie die alte Einstellung zurückkommt (der Befehl, falls es einen gibt, sonst die Schritte im Dashboard des Hosts) und wo Deploy Center die alte Einstellung aufbewahrt.
```
