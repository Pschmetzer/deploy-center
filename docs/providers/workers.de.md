# Cloudflare Workers in Deploy Center

Cloudflare baut einen Worker bei jedem Push aus seinem Repository (Workers Builds). Deploy Center zeigt deine Workers mit dem Stand ihres neuesten Builds, schaltet diese Push-Builds ab und startet einen Build von Hand. Code lädt es nie hoch: Ein Worker ohne verbundenes Repository (mit `wrangler` deployt) steht in der Liste und bleibt unangetastet.

## Was du brauchst

Ein Cloudflare-API-Token mit **Workers Builds Configuration: Edit** und **Workers Scripts: Read**. Token und Account sind die von [Cloudflare Pages](cloudflare.de.md): ein Token mit beiden Rechten reicht für beides.

## Einschalten

```bash
deploys providers enable workers
```

```bash
pbpaste | deploys workers set-key
```

`CLOUDFLARE_API_TOKEN` und `CLOUDFLARE_ACCOUNT_ID` aus der Umgebung gehen vor. Bei mehreren Accounts: `deploys cloudflare account <id>`.

## Push-Deploys abschalten

```bash
deploys workers autodeploy-off <worker>
```

Ein Worker baut über Trigger mit Branch-Filtern (meist einer für den Produktions-Branch und einer für Vorschauen). `autodeploy-off` setzt bei jedem `*` zu den ausgeschlossenen Branches, sodass kein Push baut, und merkt sich in `workers-off.json` im Konfigurationsordner, was vorher ausgeschlossen war. `deploys workers autodeploy-on <worker>` stellt genau das wieder her (`--dry-run` sagt nur, was es täte); ein Trigger, den dieses Tool nicht geändert hat, bleibt wie er ist. `--all` schaltet jeden Worker ab.

## Von Hand deployen

```bash
deploys workers deploy <worker> --yes
```

Das startet einen Build des Produktions-Branches über seinen Trigger; `--sha <Commit>` baut diesen Commit. `deploys workers status <worker> <Build-ID>` verfolgt ihn: `queued`, dann `initializing` und `running` gelten als „baut“, danach zählt das Ergebnis (`success`, `fail`, `cancelled`, `skipped`). `deploys cancel` bricht einen wartenden oder laufenden Build ab. Vorschauen, Rollback und ein Build ohne Cache werden abgelehnt, bevor etwas gesendet wird.

## Weitere Befehle

`deploys workers list`, `deploys workers latest <worker>`, `deploys logs <worker>` (das Build-Log), `deploys history <worker>`, `deploys workers url <worker>`, `deploys workers doctor`.

## Grenzen und Rate-Limits

Die Liste liest je Worker die Trigger und die letzten Builds, vier gleichzeitig (`DEPLOYS_PARALLEL`). Der Doctor meldet `rateLimit`, wie Cloudflare es sendet.

Nicht an einem echten Konto geprüft: Der Anbieter ist nach Cloudflares API-Schema geschrieben und mit Fixtures getestet. Vor allem wurde nicht in echt gesehen, dass ein von Hand gestarteter Build angenommen wird, während der Trigger jeden Branch ausschließt: Lehnt Cloudflare ab, sagt der Befehl das und nichts wird gebaut; zum Deployen schalte den Worker wieder ein.

## Rückgängig

`deploys workers autodeploy-on <worker>`, oder ändere die Branch-Filter unter Settings > Builds des Workers. Dann `deploys providers disable workers`.
