# Hosts und was sie können

Was jeder Host unterstützt, aus den `caps`, die jede Anbieter-Datei meldet (`deploys providers --json`).

Diese Seite ist nur eine Übersicht. Die vollständige Vorlage, mit den Schritten für einen neuen Anbieter, ist nur auf Englisch: [README.md](README.md).
Vercel und Render sind standardmäßig an; die anderen sind opt-in (`deploys providers enable <host>`).

| Host | Auto-Deploy abschalten | Einen bestimmten Commit deployen (`--sha`) | Abbrechen | Zurückrollen | Build-Logs | Vorschau-Deploys |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| [Vercel](vercel.de.md) | ja | ja | ja | ja | ja | ja |
| [Render](render.de.md) | ja | ja | ja | ja | ja | nein |
| [Netlify](netlify.de.md) | ja | nein | ja | ja | nein | nein |
| [Cloudflare Pages](cloudflare.de.md) | ja | nein | nein | ja | ja | ja |
| [AWS Amplify](amplify.de.md) | ja | ja | ja | ja | ja | ja |
| [DigitalOcean App Platform](digitalocean.de.md) | ja | nein | ja | ja | ja | nein |
| [Coolify](coolify.de.md) | ja | ja | ja | ja | ja | nein |
| [Fly.io](fly.de.md) | nein | nein | nein | nein | nein | nein |
| [Railway](railway.de.md) | nein | nein | ja | ja | ja | nein |
| [Heroku](heroku.de.md) | nein | nein | nein | ja | ja | nein |
| [Firebase Hosting](firebase.de.md) | nein | nein | nein | ja | nein | nein |
| [GitHub Pages](ghpages.de.md) | nein | nein | ja | nein | nein | nein |
| [Koyeb](koyeb.de.md) | nein | nein | nein | nein | nein | nein |
| [Northflank](northflank.de.md) | nein | ja | nein | nein | nein | nein |
| [Deno Deploy](deno.de.md) | nein | nein | nein | nein | nein | nein |
| [Deploy-Hook](hook.de.md) | nein | nein | nein | nein | nein | nein |

`deploys history <name> [n]` listet die letzten Deploys (Zeit, Zustand, Commit, Auslöser, Build-Dauer; auch mit `--json`) bei jedem Host außer Fly.io (seine API führt keine Liste der Releases) und Deploy-Hooks (keine API dahinter).

Fly.io, Heroku und Firebase Hosting haben hinter ihrer API keinen Build-Dienst: "Deployen" startet die Maschinen oder Dynos neu (Fly.io, Heroku) oder macht eine vorhandene Version live (Firebase Hosting) und baut oder lädt nie Code hoch. Deno Deploy, Koyeb und Railway deployen das neueste Deployment oder den Service neu, und GitHub Pages löst den Workflow der Site aus. Ihre Seiten sagen genau, was jeder tut.

Ein "nein" ist das, was die API des Hosts heute erlaubt, oder das, was Deploy Center nicht an einem echten
Konto geprüft hat; die Seite jedes Hosts sagt, was davon. Ein Deploy-Hook startet nur einen Build: Eine 2xx-Antwort zählt als fertig.

Die Seiten der Hosts folgen ungefähr derselben Reihenfolge: was es dir spart, Einrichten (mit den Rechten, die das Token braucht),
Push-Deploys abschalten, Deployen, weitere Befehle, Rückgängig machen (Amplify nennt es Zurückrollen, Coolify listet seine Befehle in einem Abschnitt). Einen Host hinzufügen: siehe [PROVIDERS.de.md](../PROVIDERS.de.md).

Die Vorlage für eine neue Host-Seite steht in der [englischen Fassung dieser Seite](README.md#page-template). Die englische Seite ist das Original; eine deutsche Seite übersetzt sie danach mit denselben Abschnitten.
