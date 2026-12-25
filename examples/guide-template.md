<!--
The starting point for a guide on deploycenter.app. Copy this file, fill it in, then:

    python3 scripts/new-guide.py my-guide.md --check     what is still missing
    python3 scripts/new-guide.py my-guide.md             writes the English and the German page, the cards and the lists
    python3 scripts/build-docs.py && python3 -I scripts/check-site.py && python3 -I scripts/check-links.py

Your copy is not committed: the pages it writes are. If you do not write German, say so in the pull request.

What a guide needs:
- The first paragraph (answer) answers the question in the title by itself. It is what search results and assistants quote.
- Every command and setting is one you ran or read in the host's own documentation. No invented prices or numbers.
- Say which commands only read and which start a build or a deploy.
- Made-up names only: example-web, acme/shop, prj_123. No real project, team or key.
- A section on how to undo it, and one on what it costs you (trade-offs).
- Three to five questions people really ask. Question and answer are one paragraph each.

topic is the heading on https://deploycenter.app/guides/ the card goes under: stop, cost, ship, history, sites, repos,
agents or app. related names the folders of other guides. section: blog writes a blog post, section: compare a comparison; both need no topic.
-->
section: guides
topic: stop
slug: turn-off-auto-deploy-on-example-host
slug-de: auto-deploy-bei-example-host-abschalten
related: disable-vercel-auto-deploy, render-auto-deploy-off, deploy-hooks

=== en
title: How to turn off auto-deploy on Example Host
h1: How to turn off auto-deploy on Example Host
card: Turn off auto-deploy on Example Host | The switch in the dashboard, the line in the config file and the API call.
description: Turn off auto-deploy on Example Host: in the dashboard, in the config file or with one API call. Then deploy by hand, and how to turn it back on.
answer: Open the project, go to **Settings → Git** and switch **Auto-deploy** off. In the config file the same setting is `autoDeploy: false`. Pushes stop starting builds; you deploy with one click.
reference: [Auto-deploy off and on](/docs/auto-deploy/)

One or two sentences on what stays the same: the repo stays connected, previews have their own switch.

## 1. In the dashboard

1. Open the project.
2. Go to **Settings → Git**.
3. Switch **Auto-deploy** off.

## 2. In the config file

```yaml
autoDeploy: false
```

> **Trade-offs.** A merged fix is not live until someone deploys it.

## Turn it back on {#undo}

Switch **Auto-deploy** on again, or remove the line.

## Questions {#faq}

### Does this disconnect the repository?

No. The project keeps its repository and branch; only pushes stop starting builds.

### Does the change start a build?

No. Changing the setting builds nothing.

=== de
title: Auto-Deploy bei Example Host abschalten
h1: Auto-Deploy bei Example Host abschalten
card: Auto-Deploy bei Example Host abschalten | Der Schalter im Dashboard, die Zeile in der Konfigurationsdatei und der API-Aufruf.
description: Auto-Deploy bei Example Host abschalten: im Dashboard, in der Konfigurationsdatei oder mit einem API-Aufruf. Danach von Hand deployen, und wieder einschalten.
answer: Öffne das Projekt, geh zu **Settings → Git** und schalte **Auto-deploy** aus. In der Konfigurationsdatei ist das `autoDeploy: false`. Pushes starten keine Builds mehr; du deployst mit einem Klick.
reference: [Auto-Deploy aus und wieder an](/de/docs/auto-deploy/)

Ein oder zwei Sätze dazu, was gleich bleibt: Das Repo bleibt verbunden, Vorschauen haben ihren eigenen Schalter.

## 1. Im Dashboard

1. Öffne das Projekt.
2. Geh zu **Settings → Git**.
3. Schalte **Auto-deploy** aus.

## 2. In der Konfigurationsdatei

```yaml
autoDeploy: false
```

> **Der Preis dafür.** Ein gemergter Fix ist erst live, wenn ihn jemand deployt.

## Wieder einschalten {#undo}

Schalte **Auto-deploy** wieder ein, oder entferne die Zeile.

## Fragen {#faq}

### Trennt das die Verbindung zum Repo?

Nein. Das Projekt behält Repo und Branch; nur Pushes starten keine Builds mehr.

### Startet die Änderung einen Build?

Nein. Die Einstellung zu ändern baut nichts.
