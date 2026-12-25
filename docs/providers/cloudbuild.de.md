# Google Cloud Build in Deploy Center

Ein Cloud-Build-Trigger, der auf Push läuft, deployt bei jedem Push nach Cloud Run (und überall sonst, wohin deine Build-Datei liefert). Deploy Center listet deine Trigger, deaktiviert sie, damit nichts von selbst baut, und führt einen für einen Branch oder Commit aus, wenn du es sagst.

## Was du brauchst

Die Id eines Google-Cloud-Projekts, die Region deiner Trigger (`global`, wenn du keine gewählt hast) und ein Zugriffstoken eines Kontos mit der Rolle Cloud Build Editor. Für Build-Logs muss das Konto auch den Log-Bucket lesen dürfen.

## Einschalten

```bash
deploys providers enable cloudbuild
export CLOUDBUILD_PROJECT=my-project
export CLOUDBUILD_ACCESS_TOKEN_CMD='gcloud auth print-access-token'
```

Ein Token gilt etwa eine Stunde; bequem ist deshalb ein Befehl, der jedes Mal ein neues ausgibt. `CLOUDBUILD_ACCESS_TOKEN` oder `GOOGLE_OAUTH_ACCESS_TOKEN` gehen auch. Projekt und Region können stattdessen in `cloudbuild.json` im Konfigordner stehen: `{"project":"my-project","location":"europe-west1"}`.

## Push-Deploys ausschalten

```bash
deploys cloudbuild autodeploy-off <trigger> --yes
deploys cloudbuild autodeploy-off --all --yes
deploys cloudbuild autodeploy-on --all --dry-run
```

Das setzt das Feld `disabled` des Triggers und sonst nichts. `--all` nimmt die Trigger, die auf Push laufen; Prüfungen für Pull Requests sowie manuelle, Webhook- und Zeitplan-Trigger bleiben, wie sie sind. `autodeploy-on --all` aktiviert genau die, die dieses Werkzeug deaktiviert hat.

## Von Hand deployen

```bash
deploys cloudbuild deploy <trigger> --yes
deploys cloudbuild deploy <trigger> --sha <volle commit-id> --yes
```

Das führt den Trigger aus (`triggers.run`), auch einen deaktivierten. Ohne `--sha` muss der Trigger genau einen Branch nennen (`^main$`); ein Muster wie `release/.*` braucht den Commit.

## Abbrechen und Logs

```bash
deploys cloudbuild cancel <trigger> --yes
deploys cloudbuild logs <trigger> [zeilen] [<build-id>]
```

Die Logs kommen aus dem Log-Bucket des Builds. Ein Build, der nur nach Cloud Logging schreibt, hat dort keine Datei; der Befehl nennt dann seine Seite in der Konsole. Einen Rollback gibt es nicht: Baue den früheren Commit, oder lenke in der Konsole den Verkehr von Cloud Run auf eine frühere Revision.

## Weitere Befehle

`deploys cloudbuild list`, `latest`, `url`, `doctor` und `deploys history <trigger>` (mit der Build-Zeit, die Cloud Build abrechnet).

## Grenzen und Rate Limits

Ein Repository ist bei Triggern der GitHub App bekannt und bei Triggern mit einer Quelladresse bei GitHub, GitLab oder Bitbucket; andere stehen ohne Repository in der Liste und zählen nie als „geändert“. Nicht an einem echten Projekt geprüft: nach Googles veröffentlichter API-Beschreibung geschrieben und mit Fixtures getestet.

## Rückgängig

`deploys cloudbuild autodeploy-on --all --yes` aktiviert die Trigger wieder. Nimm dem Konto die Rolle oder entferne den Schlüsselbund-Eintrag `deploy-center-cloudbuild`, und führe `deploys providers disable cloudbuild` aus.
