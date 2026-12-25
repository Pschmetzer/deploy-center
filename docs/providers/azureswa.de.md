# Azure Static Web Apps in Deploy Center

Deploy Center zeigt deine Static Web Apps mit dem Zustand ihrer Produktionsumgebung und ihrer Adresse. Es **liest nur**: Die API von Azure Resource Manager hat keinen Aufruf, der eine Seite erneut baut oder deployt, darum werden Deployen, Abbrechen und Zurückrollen abgelehnt. Eine Seite deployt ihr Workflow im Repository.

## Was du brauchst

Ein Zugriffstoken für Azure Resource Manager eines Kontos, das Static Web Apps lesen darf (die Rolle Leser reicht), und die Subscription-ID.

```bash
export AZURE_SUBSCRIPTION_ID=<subscription id>
export AZURE_ACCESS_TOKEN_CMD='az account get-access-token --query accessToken -o tsv'
```

Statt der Variable kann `azureswa.json` im Konfigurationsordner `{"subscription":"<subscription id>"}` enthalten.

## Einschalten

```bash
deploys providers enable azureswa
```

`AZURE_ACCESS_TOKEN` geht auch. `az account get-access-token --query accessToken -o tsv | deploys azureswa set-key` speichert ein Token im Schlüsselbund (`deploy-center-azureswa`), wenn es dort hineinpasst, es hält aber nur etwa eine Stunde. Das Token geht über stdin an curl, nie als Argument.

## Push-Deploys abschalten

Nicht möglich. Deaktiviere den Workflow im Repository; `deploys azureswa autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

Nicht möglich: Push auf den Branch der Seite oder starte ihren Workflow. `deploy`, `cancel`, `rollback`, `logs`, `--sha` und `--preview` werden abgelehnt, bevor etwas gesendet wird.

## Weitere Befehle

`deploys azureswa list`, `deploys azureswa status <site id> <umgebung>`, `deploys azureswa latest <site id>`, `deploys azureswa doctor`, `deploys azureswa url <site id>`. Eine Seiten-ID ist `<name>.<ressourcengruppe>`; `default` ist die Produktionsumgebung.

## Grenzen und Ratenlimits

Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach der Azure-REST-API-Spezifikation (Version 2025-03-01) geschrieben und mit Fixtures getestet. Ressourcengruppen mit Buchstaben außerhalb von ASCII stehen mit einem Fehler in der Liste. Die Liste liest höchstens 20 Seiten.

## Rückgängig machen

Auf Azure wird nichts geändert. Entferne den Schlüsselbund-Eintrag `deploy-center-azureswa` und führ `deploys providers disable azureswa` aus.
