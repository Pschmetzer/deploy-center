# Argo CD in Deploy Center

Argo CD gleicht deine Kubernetes-Anwendungen aus Git ab (Sync). Deploy Center zeigt jede Anwendung mit dem letzten Sync und ihrem Zustand, schaltet Auto-Sync ab und synct, rollt zurück oder stoppt einen Sync, wenn du es sagst. Es spricht mit der REST-API deines Argo-CD-Servers; die `argocd`-CLI ist nicht nötig.

Flux wird nicht unterstützt: Es hat keine Server-API und führt keine Deploy-Historie.

## Was du brauchst

Die Adresse deines Argo-CD-Servers (https) und ein Token eines Kontos, das die Anwendungen lesen (`get`), syncen (`sync`) und ändern (`update`) darf. Für ein Konto mit der Fähigkeit `apiKey`:

```bash
argocd account generate-token --account deploycenter
```

## Einschalten

```bash
deploys providers enable argocd
```

```bash
deploys argocd set-url https://argocd.example.com
```

```bash
pbpaste | deploys argocd set-key
```

`ARGOCD_SERVER` und `ARGOCD_AUTH_TOKEN` aus der Umgebung haben Vorrang. Eine Anwendung außerhalb des Namespace `argocd` heißt `namespace/name`.

## Auto-Sync abschalten

```bash
deploys argocd autodeploy-off <anwendung>
```

Das entfernt `spec.syncPolicy.automated` und merkt sich in `argocd-off.json` im Konfigurationsordner, was dort stand. `deploys argocd autodeploy-on <anwendung>` setzt genau das zurück (`--dry-run` sagt nur, was passieren würde). `--all` schaltet alle Anwendungen ab.

Wird eine Anwendung selbst aus Git verwaltet (App of Apps, ApplicationSet), schreibt ihr Elternteil die Sync-Policy zurück: Ändere sie dort in Git.

## Von Hand deployen

```bash
deploys argocd deploy <anwendung> --yes
```

Das startet einen Sync; `--sha <commit>` synct diesen Commit (bei aktivem Auto-Sync lehnt Argo CD einen anderen Commit als den des Branches ab). Ein erfolgreicher Sync gilt als „baut“, solange die Anwendung noch `Progressing` ist, und als fehlgeschlagen, wenn sie `Degraded` endet. `deploys cancel` stoppt einen laufenden Sync.

## Rollback

`deploys rollback <anwendung>` geht zum Deployment vor dem aktuellen zurück. Bei aktivem Auto-Sync lehnt Argo CD das ab: erst abschalten.

## Grenzen

Keine Build-Logs (Argo CD baut nicht) und keine Vorschauen. Die Liste ist eine Anfrage für alle Anwendungen. `deploys argocd doctor` prüft Server und Token.

Nicht gegen einen echten Server geprüft: Der Provider ist nach dem API-Schema von Argo CD geschrieben und mit Testdaten geprüft. Der Server gibt einem Sync keine ID, deshalb heißt er nach seiner Startzeit.

## Rückgängig

`deploys argocd autodeploy-on <anwendung>`, dann `deploys providers disable argocd`.
