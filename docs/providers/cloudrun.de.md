# Cloud Run in Deploy Center

Cloud Run führt Container-Images aus. Deploy Center zeigt deine Services mit dem Zustand ihrer neuesten Revision, kann **die neueste Revision neu deployen** und **den Traffic zurücklegen** auf eine frühere. Es baut nie Code und lädt nichts hoch.

## Was du brauchst

Ein OAuth-Zugriffstoken eines Kontos, das Services und Revisionen lesen und einen Service ändern darf (zum Beispiel die Rolle Cloud Run Developer, dazu das Recht, als Laufzeit-Dienstkonto des Services zu handeln), die Projekt-ID und die Regionen deiner Services.

```bash
export CLOUDRUN_PROJECT=my-project CLOUDRUN_REGIONS=europe-west1
export CLOUDRUN_ACCESS_TOKEN_CMD='gcloud auth print-access-token'
```

Statt der Variablen kann `cloudrun.json` im Konfigurationsordner `{"project":"my-project","regions":["europe-west1"]}` enthalten. Die API listet eine Region je Aufruf, nenne also jede Region, die du nutzt.

## Einschalten

```bash
deploys providers enable cloudrun
```

`CLOUDRUN_ACCESS_TOKEN` oder `GOOGLE_OAUTH_ACCESS_TOKEN` gehen auch. `gcloud auth print-access-token | deploys cloudrun set-key` speichert ein Token im Schlüsselbund (`deploy-center-cloudrun`), es hält aber nur etwa eine Stunde. Das Token geht über stdin an curl, nie als Argument.

## Push-Deploys abschalten

Nicht möglich. Ein Continuous Deployment ist ein Cloud-Build-Trigger oder deine CI; `deploys cloudrun autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

```bash
deploys cloudrun deploy <service> --yes
```

Ein Redeploy macht eine neue Revision aus der Vorlage des Services, jedes Image festgenagelt auf den Digest, den die neueste Revision ausführt. Ein seither verschobenes Tag bringt keinen neuen Code mit. Gesendet wird nur die Vorlage, mit dem `etag` des Services. Abgelehnt wird, während ein Rollout läuft, wenn der Digest nicht lesbar ist und wenn der Traffic auf benannte Revisionen festgelegt ist (die neue bekäme nichts). Eine Service-ID ist `<service>.<region>`.

```bash
deploys cloudrun rollback <service>
```

Zurückrollen legt den ganzen Traffic auf die neueste bereite Revision, die älter als die laufende ist (ob sie je Traffic hatte, sagt die API nicht). Der Traffic bleibt dann festgelegt; zurück auf die neueste geht es mit `gcloud run services update-traffic <service> --region <region> --to-latest`. `--sha`, `--preview`, `--no-cache`, Abbrechen und Logs werden abgelehnt, bevor etwas gesendet wird.

## Weitere Befehle

`deploys cloudrun list`, `deploys cloudrun status <service id> <revision oder operation id>`, `deploys cloudrun history <service>` (Revisionen), `deploys cloudrun doctor`, `deploys cloudrun url <service id>`.

## Grenzen und Ratenlimits

Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach dem Discovery-Dokument der Admin API v2 geschrieben und mit Fixtures getestet. Die Liste liest bis zu 2000 Services je Region. Build-Logs liegen in Cloud Logging, das hier nicht gelesen wird.

## Rückgängig machen

Redeploy und Zurückrollen ändern den Service: Den Traffic verschiebst du im Tab Revisionen der Konsole. Entferne den Schlüsselbund-Eintrag `deploy-center-cloudrun` und führ `deploys providers disable cloudrun` aus.
