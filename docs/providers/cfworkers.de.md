# Cloudflare Workers in Deploy Center

Deploy Center zeigt deine Worker mit dem Zustand ihres neuesten Deployments oder Workers Builds, startet von Hand einen Build des Produktions-Branches und rollt auf die vorher ausgelieferte Version zurück. Es lädt nie Code hoch. Cloudflare **Pages** ist ein eigener Anbieter ([cloudflare.de.md](cloudflare.de.md)).

## Was du brauchst

Ein Cloudflare-API-Token, das Workers Scripts lesen und bearbeiten darf (Lesen für die Listen, Bearbeiten fürs Zurückrollen), dazu Workers CI (Lesen für Builds und Trigger, Bearbeiten, um einen Build zu starten oder abzubrechen). Das Konto kommt aus `CLOUDFLARE_ACCOUNT_ID`, sonst aus `deploys cfworkers account <id>`, sonst ist es das einzige Konto, das das Token sieht.

## Einschalten

```bash
deploys providers enable cfworkers
```

```bash
pbpaste | deploys cfworkers set-key
```

`set-key` probiert das Token zuerst an der API aus und speichert es nur dann im Schlüsselbund (`deploy-center-cfworkers`), wenn Cloudflare es annimmt. `CFWORKERS_TOKEN`, sonst `CLOUDFLARE_API_TOKEN`, in der Umgebung gewinnt vor dem Schlüsselbund. Das Token geht über stdin an curl, nie als Argument.

## Seitenadresse

Eine eigene Domain des Workers, sonst seine `workers.dev`-Adresse, wo sie eingeschaltet ist. Zonen-Routen werden nicht gelesen.

## Push-Deploys abschalten

Von hier aus nicht möglich. Die Workers-Builds-Einstellungen änderst du im Dashboard; `deploys cfworkers autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

```bash
deploys cfworkers deploy <worker> --yes
```

Das startet einen Workers Build mit dem Trigger, der genau einen Branch nennt (der Produktions-Trigger; der Vorschau-Trigger nimmt `*`). Ein Worker ohne solchen Trigger oder mit mehreren wird nicht gestartet. `--sha <commit>` baut diesen Commit mit den Befehlen des Produktions-Triggers: Deploy Center prüft nicht, ob der Commit auf dem Branch liegt. `--preview` und `--no-cache` werden abgelehnt, bevor etwas gesendet wird. `deploys cancel` bricht einen wartenden oder laufenden Build ab. `deploys rollback` legt ein neues Deployment der vorher ausgelieferten Version mit dem ganzen Verkehr an; es wird nicht erzwungen, was Cloudflare ablehnt (zum Beispiel nach einem geänderten Secret), bleibt also abgelehnt. Zweimal zurückrollen bringt die verlassene Version wieder.

## Weitere Befehle

`deploys cfworkers list`, `deploys cfworkers latest <worker>`, `deploys cfworkers status <worker> <id>` (eine Deployment- oder Build-ID), `deploys logs <worker>` (das Build-Log), `deploys cfworkers doctor`, `deploys cfworkers url <worker>`.

## Grenzen und Ratenlimits

Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach der OpenAPI-Beschreibung von Cloudflare geschrieben und mit Fixtures getestet; ein Feldname braucht beim ersten Einsatz also vielleicht eine kleine Korrektur. Der Live-Commit ist nur bekannt, wenn ein erfolgreicher Build lief, als das Live-Deployment entstand; ein Deployment mit wrangler hat keinen. Die Liste liest viermal je Worker, vier Worker gleichzeitig. Der Doctor meldet `expiresAt` (Nutzer-Token mit Enddatum) und `rateLimit`.

## Rückgängig machen

Ein Zurückrollen machst du durch erneutes Zurückrollen oder ein Deployment im Dashboard rückgängig. Widerrufe das Token im Dashboard oder entferne den Schlüsselbund-Eintrag `deploy-center-cfworkers`, und führ `deploys providers disable cfworkers` aus.
