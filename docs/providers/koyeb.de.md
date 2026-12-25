# Koyeb in Deploy Center

Koyeb baut über seine Git-Integration (oder aus einem Container-Image). Deploy Center zeigt deine Services mit dem Zustand ihres neuesten Deployments und kann **einen Service neu deployen**, mit seiner aktuellen Definition. Einen Commit wählen kann es nicht, und es lädt nie Code hoch.

## Was du brauchst

Ein Koyeb-API-Token (Organization settings, API), das Services und Deployments lesen und einen Service neu deployen darf.

## Einschalten

```bash
deploys providers enable koyeb
```

```bash
pbpaste | deploys koyeb set-key
```

`set-key` probiert das Token zuerst an der API aus und speichert es nur dann im Schlüsselbund (`deploy-center-koyeb`), wenn Koyeb es annimmt. `KOYEB_TOKEN` in der Umgebung gewinnt vor dem Schlüsselbund. Das Token geht über stdin an curl, nie als Argument.

## Seitenadresse

Ein Web-Dienst mit Route bekommt die Adresse seiner App: die erste aktive eigene Domain, sonst die `koyeb.app`-Adresse, dazu der Pfad der Route. Damit greifen `verify`, Zertifikats-, DNS- und Seiten-Checks. Ein Worker hat keine Adresse.

## Wartende Commits und gemeinsame Regeln

Ein aus Git gebauter Dienst ohne festen Commit nennt Repository und Branch, damit `deploys changed` den Branch mit dem laufenden Commit vergleicht (ein Redeploy baut dann den Branch, wie er jetzt ist). Ein fester Commit oder ein Image liefert kein Repository. Die gemeinsamen Regeln des Repositorys (`deploy-center.json`: Freigaben, Beobachter, Sperrzeiten) gelten für einen solchen Dienst, und ein Deploy wird abgelehnt, wenn das Repository nicht gelesen werden kann (`gh` oder `glab` einrichten; `--force "warum"` geht daran vorbei).

## Push-Deploys abschalten

Nicht möglich. Die Git-Integration änderst du in der Koyeb-Konsole; `deploys koyeb autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

```bash
deploys koyeb deploy <service> --yes
```

Der Service wird zuerst gelesen, dann neu deployt. Die Deploy-ID ist das neue Deployment; `deploys koyeb status <service id> <deployment id>` verfolgt es: `PENDING`, `STARTING` und Ähnliches zählen als Bauen, `HEALTHY` als fertig, `ERROR` als fehlgeschlagen. `--sha`, `--preview`, `--no-cache` und Zurückrollen werden abgelehnt, bevor etwas gesendet wird. `deploys cancel` bricht einen Deploy ab, der noch entsteht (ein fertiger wird mit seinem Zustand abgelehnt); `deploys logs <service>` zeigt das Build-Log des neuesten Deployments (oder einer angegebenen ID), `--runtime` das Log des laufenden Dienstes.

## Weitere Befehle

`deploys koyeb list`, `deploys koyeb latest <service id>`, `deploys koyeb doctor`, `deploys koyeb url <service id>`.

## Grenzen und Ratenlimits

Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach der API-Referenz geschrieben und mit Fixtures getestet; ein Feldname braucht beim ersten Einsatz also vielleicht eine kleine Korrektur. Die Liste liest Services zu je 100 (`limit` und `offset`), bis zu 2000.

## Rückgängig machen

Auf Koyeb wurde nichts geändert außer einem neuen Deploy. Widerrufe das Token in der Konsole oder entferne den Schlüsselbund-Eintrag `deploy-center-koyeb`, und führ `deploys providers disable koyeb` aus.
