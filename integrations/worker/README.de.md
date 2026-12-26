# Empfänger: was wartet, ohne Mac

[English](README.md)

Ein kleiner Empfänger für GitHubs Push-Webhook. Er merkt sich jeden Commit auf dem Standard-Branch als wartend und nimmt ihn von der Liste, wenn `deploys` einen Deploy damit gestartet hat. Ohne Mac, ohne GitHub App und ohne Schlüssel eines Hosts: Er kann keinen Deploy starten, anhalten oder ändern.

| Adresse | Wer sie aufruft | Braucht |
|---|---|---|
| `POST /github` | GitHub, bei jedem Push | das Geheimnis des Webhooks (`GITHUB_WEBHOOK_SECRET`) |
| `POST /live` | der Hook `post-deploy-live.sh`, nach einem Production-Start | `LIVE_TOKEN` |
| `GET /waiting` | du: JSON, `?format=text` oder `?format=badge` für einen Endpunkt von shields.io | `READ_TOKEN` |

Eine Adresse, deren Geheimnis nicht gesetzt ist, antwortet mit einem Fehler; offen ist sie nie. Nimm drei verschiedene Zufallswerte, zum Beispiel aus `openssl rand -hex 32`.

## Als Cloudflare Worker

1. Diesen Ordner kopieren und `wrangler.toml.example` in `wrangler.toml` umbenennen.
2. `npx wrangler kv namespace create WAITING` gibt eine ID aus: in `wrangler.toml` eintragen.
3. `npx wrangler secret put GITHUB_WEBHOOK_SECRET`, dasselbe für `LIVE_TOKEN` und `READ_TOKEN`.
4. `npx wrangler deploy` gibt die Adresse aus.

## Auf dem eigenen Server

Node 20 oder neuer, keine Pakete. Mit den drei Werten in der Umgebung:

```bash
node local.mjs --port 8787 --file waiting.json
```

Er lauscht nur auf `127.0.0.1`. GitHub braucht eine HTTPS-Adresse: Stell deinen Reverse Proxy oder einen Tunnel davor.

## Verbinden

- GitHub: Einstellungen des Repos (oder der Organisation), Webhooks, Add webhook. Payload URL `https://<Adresse>/github`, Content type `application/json`, das Geheimnis von oben, nur das Push-Ereignis.
- `deploys`: `post-deploy-live.sh` nach `~/.config/deploys/hooks.d/post-deploy-live` kopieren, `chmod 700`, `WAITING_URL` und `WAITING_TOKEN` setzen und das Repo jedes Projekts in `~/.config/deploys/waiting-repos.json` nennen: `{"example-web": "example-org/example-web"}`.

## Was er nicht weiß

- Er beginnt leer: Commits von vor dem Webhook stehen nicht auf der Liste.
- Ein Deploy, der ohne `deploys` gestartet wurde (im Dashboard des Hosts, durch einen Push), bleibt auf der Liste, bis ihn jemand an `/live` meldet.
- Der Hook läuft beim Start eines Deploys. Scheitert der Build, sind die Commits trotzdem von der Liste; `deploys changed` weiß es besser.
- Er speichert den Namen des Repos und je Commit die ID, die erste Zeile, den Namen des Autors und die Zeit, höchstens 200 Commits je Repo.
- Ein Force-Push (Amend, Rebase) behält, was vorher wartete, und markiert die Liste als „history rewritten“ (Verlauf umgeschrieben): Commits, die es nicht mehr gibt, können bleiben, bis der neue Stand live ist.
- Groß- und Kleinschreibung im Namen eines Repos ist egal (`Acme/Web` ist `acme/web`).
- Als Worker können sich zwei Pushes in dasselbe Repo in derselben Sekunde überschreiben: Cloudflare KV kennt keine Sperren. `local.mjs` nimmt einen nach dem anderen.

Die Tests (`integrations/tests/worker.test.mjs`) führen den Code in Node mit einem Ersatz für KV aus. Auf einem Cloudflare-Konto wurde er noch nicht ausprobiert.
