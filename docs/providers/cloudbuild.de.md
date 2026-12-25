# Google Cloud Build und Cloud Run in Deploy Center

Ein Cloud-Build-Trigger läuft bei jedem Push, bis er deaktiviert ist, und jeder Lauf kostet Build-Minuten. Deploy Center listet die Trigger eines Projekts und einer Region, deaktiviert sie (und aktiviert sie wieder), startet einen von Hand (auch für einen bestimmten Commit), zeigt das Build-Log und bricht einen laufenden Build ab. Bei einem Trigger, der einen Cloud-Run-Dienst deployt, steht dessen Adresse dabei.

Es läuft über die `gcloud`-CLI und deren Anmeldung. Kein Schlüssel wird gelesen oder gespeichert. Getestet mit einem Ersatz für `gcloud`, **noch nicht an einem echten Projekt erprobt**. Eine Annahme ist beim ersten Mal zu prüfen: dass Google einen deaktivierten Trigger von Hand ausführt. Lehnt Google das ab, sagt `deploys deploy` es und nichts startet.

## Was du brauchst

Die `gcloud`-CLI, angemeldet (`gcloud auth login`), mit dem Recht, Build-Trigger zu lesen und zu ändern und Builds zu starten.

## Einschalten

```bash
deploys providers enable cloudbuild
deploys cloudbuild set-project mein-projekt europe-west1
```

`DEPLOYS_GCP_PROJECT` und `DEPLOYS_GCP_REGION` haben Vorrang. Ohne Projekt gilt das von `gcloud`, ohne Region `global`. Ein Projekt und eine Region auf einmal.

## Push-Builds abschalten

```bash
deploys cloudbuild autodeploy-off mein-trigger     # oder --all
deploys cloudbuild autodeploy-on mein-trigger
```

`gcloud` hat keinen einen Schalter „deaktiviert“ für jede Trigger-Art. Darum wird der Trigger gelesen, `disabled` gesetzt und alles sonst unverändert wieder importiert.

## Von Hand starten

`deploys deploy mein-trigger` startet ihn auf seinem Branch. `--sha <commit>` (alle 40 Zeichen) baut diesen Commit. Ein Trigger, dessen Branch-Filter ein Muster ist, braucht `--sha`.

## Abbrechen, Logs, Zurückrollen

`deploys cancel` bricht einen laufenden Build ab, `deploys logs mein-trigger` zeigt das Ende seines Logs. Zurückrollen geht hier nicht: Lenke in der Konsole den Traffic des Cloud-Run-Dienstes auf eine frühere Revision.

## Was die Liste zeigt

Repo und Branch von GitHub-Triggern, verbundenen Repositories (2. Generation) und manuellen Triggern. Der live laufende Commit ist der des neuesten erfolgreichen Builds. Die Adresse kommt vom Cloud-Run-Dienst, den `_SERVICE_NAME` und `_DEPLOY_REGION` des Triggers nennen.

## Rückgängig machen

`deploys cloudbuild autodeploy-on mein-trigger`, dann `deploys providers disable cloudbuild`.
