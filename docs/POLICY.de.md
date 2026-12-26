# Regeln: warum ein Deploy losgeht oder nicht

Eine Entscheidung, auf dem iPhone und dem Mac gleich: Darf dieser Deploy, diese Preview, dieser Rollback, dieser
Abbruch oder Deploy vieler Projekte jetzt laufen, und wenn nicht, aus welchen Gründen. Die iPhone-App entscheidet in
`ios/App/Policy.swift`; `deploys policy` (lib/x-policy.sh) beantwortet dieselbe Entscheidungstabelle mit denselben
Codes, so lässt sich eine Support-Frage mit einem Code klären, egal welches Gerät abgelehnt hat.

Hier startet nichts. `deploys policy explain` sagt nur, was passieren würde.

## Die Reihenfolge der Prüfungen

Die Prüfungen laufen immer in dieser Reihenfolge, und alle laufen: Eine Ablehnung nennt jeden Grund, nicht nur den ersten.

    device → mdm → role → projects → freeze → window → approval → ticket

| Stufe | Was sie prüft | Quelle |
| --- | --- | --- |
| device | ein Code auf dem iPhone | das Gerät |
| mdm | Deploys oder Rollbacks aus, gesperrte Projekte, höchstens N Projekte auf einmal | die Geräteverwaltung der Firma ([MDM](IPHONE.de.md)) |
| role | die Rolle „nur ansehen“, Beobachter, ein GitHub-Login, Beobachter-Modus am Mac | MDM, `deploy-center.json` und die Mac-Kopplung |
| projects | Fehler in der Teamdatei, Teamregeln älter als eine Stunde, `iphone.allowDeploy`, `iphone.allowRollback`, `rollbackPolicy`, `bulkPolicy` | `deploy-center.json` |
| freeze | ein gemeinsamer Freeze | `deploy-center.json` |
| window | das gemeinsame Fenster, die iPhone-Zeiten | `deploy-center.json` |
| approval | die Zwei-Personen-Regel ([TEAM.de.md](TEAM.de.md)) | GitHub-Reviews und -Labels |
| ticket | eine Ticketnummer in der Änderung (`requireTicket`) | Commit oder Pull Request |

**Im Zweifel nein.** Eine Prüfung, die sich nicht machen lässt (Datei nicht lesbar, Zeitzone unbekannt, GitHub antwortet
nicht), lehnt mit `check.failed` oder `approval.unreadable` ab. Teamregeln vom Mac gelten eine Stunde; danach liest das
iPhone die Teamdatei selbst oder lehnt mit `team.stale` ab. Sie springen nur für eine Datei ein, die die App seit ihrem
Start gelesen hat und die kein `roles`, `phoneUsers` oder `requireSignedCommits` hat.

**Abbrechen geht immer.** Freeze, Fenster, Freigaben, Ticket oder ausgeschaltete Deploys halten einen Abbruch nie auf:
Er stoppt nur etwas. „Nur ansehen“ und Beobachter können trotzdem nicht abbrechen, ein Gerät ohne Code auch nicht.

**Previews** brauchen keine Freigabe und kein Fenster, außer `previewPolicy` sagt es. **Rollbacks** gehen auch im Freeze
und außerhalb des Fensters (sie machen einen schlechten Deploy rückgängig); `rollbackPolicy` kann sie auf dem iPhone
abschalten oder Freigaben verlangen.

## Die Regel-Teile von deploy-center.json

```json
{
  "requireTicket": true,
  "previewPolicy": { "approvals": 0, "window": false },
  "rollbackPolicy": { "allow": true, "approvals": 0 },
  "bulkPolicy": { "max": 5, "approvals": 2 },
  "exceptions": [
    { "project": "shop-web", "rule": "window", "until": "2026-12-20", "reason": "Launch-Woche, im Change Board abgestimmt" }
  ]
}
```

`requireTicket`, `previewPolicy`, `rollbackPolicy` und `bulkPolicy` dürfen auch im Eintrag eines Projekts stehen und
ersetzen dort den oberen Wert. `deploys team validate` und [das Schema](deploy-center.schema.json) kennen sie.
`previewPolicy`, `rollbackPolicy` und `bulkPolicy` wendet die iPhone-App an; am Mac zeigt `deploys policy explain`, was
sie sagen, und vermerkt, dass der echte Befehl sie noch nicht anwendet. Eine Fenster-Ausnahme gilt auf beiden.

**Ausnahmen** heben das Fenster (`window`), die iPhone-Zeiten (`hours`) oder die Ticket-Regel (`ticket`) für ein Projekt
oder `*` (alle) auf, bis zum Ende eines Tages (UTC) oder einer ISO-Zeit. Freeze und Freigaben lassen sich nicht aufheben:
Dafür gibt es `--force "Grund"` am Mac, im Team-Journal vermerkt. Eine Ausnahme ohne Grund gilt nicht.
`deploys policy exceptions` listet sie und markiert die, die in 7 Tagen enden.

## Gründe-Codes

Die Codes bleiben stabil: Audit-Log, Support und Skripte nutzen sie. `deploys policy codes` zeigt die Tabelle;
`scripts/check-policy-codes.py` hält App, CLI und diese Seite zusammen.

| Code | Stufe | Quelle | Bedeutung | Was tun |
| --- | --- | --- | --- | --- |
| `device.passcode` | device | device | Dieses iPhone hat keinen Code. | In Einstellungen › Face ID & Code einen Code festlegen. |
| `device.audit` | device | device | Das Audit-Log lässt sich auf diesem iPhone nicht schreiben. | Etwas Speicher freigeben und erneut versuchen; einen Build abbrechen geht weiterhin. |
| `mdm.deploy.off` | mdm | mdm | Deine Organisation erlaubt keine Deploys von diesem iPhone. | Vom Mac deployen oder die IT fragen. |
| `mdm.rollback.off` | mdm | mdm | Deine Organisation erlaubt keine Rollbacks von diesem iPhone. | Vom Mac zurückrollen oder die IT fragen. |
| `mdm.project.blocked` | mdm | mdm | Deine Organisation sperrt dieses Projekt auf dem iPhone. | Für dieses Projekt einen Mac nutzen. |
| `mdm.bulk.max` | mdm | mdm | Mehr Projekte auf einmal, als deine Organisation erlaubt. | Weniger Projekte wählen. |
| `role.viewer` | role | mdm | Dieses iPhone ist auf „nur ansehen“ gestellt. | Die IT um die Rolle „Deployer“ bitten. |
| `mac.observer` | role | app | Dein Mac ist im Beobachter-Modus. | Dort abschalten, wo er gesetzt ist (deploys readonly off, DEPLOYS_READONLY oder die Beobachter des Teams), dann zum Aktualisieren ziehen. |
| `role.observer` | role | team | Du bist Beobachter in deploy-center.json. | Einen Team-Admin bitten, dich von den Beobachtern zu nehmen. |
| `login.unknown` | role | team | Das Team nennt Beobachter, und dieses iPhone kennt deinen GitHub-Login nicht. | Einen GitHub-Token hinzufügen. |
| `role.team` | role | team | deploy-center.json erlaubt deinem GitHub-Login das nicht vom iPhone (roles, phoneUsers). | Einen GitHub-Token hinzufügen oder einen Team-Admin um eine Rolle bitten. |
| `team.file` | projects | team | deploy-center.json hat Fehler. | Die Datei reparieren (deploys team validate). |
| `team.stale` | projects | team | Die Teamregeln vom Mac sind älter als eine Stunde. | Zum Aktualisieren ziehen, damit das iPhone sie selbst liest. |
| `phone.off` | projects | team | deploy-center.json erlaubt keine Produktions-Deploys vom iPhone. | Vom Mac deployen. |
| `commit.unsigned` | projects | team | GitHub zeigt diesen Commit nicht als verifiziert (requireSignedCommits). | Den Commit signieren und neu pushen. |
| `rollback.plan` | projects | team | Kein erfolgreicher Produktions-Deploy im Verlauf, auf den man zurückrollen kann (requireRollbackPlan). | Vom Mac mit --force und Begründung deployen. |
| `rollback.off` | projects | team | deploy-center.json erlaubt keine Rollbacks vom iPhone (rollbackPolicy, iphone.allowRollback). | Vom Mac zurückrollen. |
| `bulk.max` | projects | team | Mehr Projekte auf einmal, als das Team erlaubt (bulkPolicy). | Weniger Projekte wählen. |
| `freeze.active` | freeze | team | Deploys sind eingefroren. | Bis zum Ende des Freeze warten oder einen Team-Admin fragen. |
| `window.closed` | window | team | Außerhalb des gemeinsamen Deploy-Fensters. | Auf das Fenster warten oder um eine Ausnahme bitten. |
| `hours.outside` | window | team | Außerhalb der Zeiten für Deploys vom iPhone. | Auf die Zeiten warten oder vom Mac deployen. |
| `approval.unreadable` | approval | team | Die Freigaben ließen sich nicht prüfen. | Verbindung und GitHub-Token prüfen, dann erneut versuchen. |
| `approval.blocked` | approval | team | Es wurden Änderungen angefordert. | Erst das Review klären. |
| `approval.missing` | approval | team | Zu wenige Freigaben. | Jemanden im Team um Freigabe bitten. |
| `approval.groups` | approval | team | Die Freigaben kommen nicht aus genug Gruppen. | Jemanden aus einer anderen Gruppe von approverGroups um Freigabe bitten. |
| `ticket.missing` | ticket | team | Keine Ticketnummer in der Änderung. | Das Ticket (z. B. OPS-123) im Commit oder Pull Request nennen. |
| `check.failed` | (jede) | app | Eine Prüfung ließ sich nicht durchführen, deshalb geht nichts weiter. | Erneut versuchen; bleibt es, die Diagnose an den Admin schicken. |

Jede Ablehnung auf dem iPhone kommt ins Audit-Log (`policy.refused`), mit ihren Codes und der Regel-Version: den ersten
12 Hex-Ziffern des SHA-256 der Fakten, auf denen die Entscheidung beruhte.

Lässt sich das Audit-Log nicht schreiben (voller Speicher, kaputte Datei), halten Änderungen mit `device.audit` an: Ein
Deploy ohne seinen Eintrag ließe sich später nicht belegen, also schließt die App (fail closed). Einen Build abbrechen
geht weiterhin, denn Anhalten ist immer sicher. Die Geräteverwaltung kann das nicht aufheben, denn ein verwalteter Wert
verschärft nur.

## Profile (Vorlagen)

`deploys policy template <name>` gibt eine `deploy-center.json` als Start aus; es schreibt nichts. Passe sie für dein Team an.

| Profil | Für | Was es setzt |
| --- | --- | --- |
| `small` | eine Person oder ein kleines Team | keine Freigaben, Werktage 08:00 bis 18:00, Rollback erlaubt |
| `agency` | ein Studio mit mehreren Kunden | eine Freigabe, 72 Stunden gültig, Werktage 09:00 bis 17:00, Ausnahmen je Projekt, Grenze für Sammel-Deploys, Gruppen |
| `regulated` | ein Team, das zeigen muss, wer was freigegeben hat | eine Freigabe, 24 Stunden gültig, „Änderungen angefordert“ blockiert, veraltete Freigaben verfallen, Ticket nötig, Montag bis Donnerstag 09:00 bis 16:00, Freeze zum Jahreswechsel, eingeschränkte iPhone-Zeiten |

Die Punkte jedes Profils stehen in [policy-profiles.json](policy-profiles.json). Auf dem iPhone zeigt Einstellungen › Geltende Regeln, wie viele davon die Teamdatei eines Projekts erfüllt, und teilt einen Monatsbericht; per MDM lässt sich mit `complianceProfile` ein Profil vorgeben ([MDM.de.md](MDM.de.md)).

`deploys team init --strict` gibt `regulated` aus. Die Werte sind Beispiele: Prüfe Freeze-Daten und Zeitzone, bevor du eine
Vorlage benutzt.

Profile sind Empfehlungen, keine Zertifizierung. Wer eines benutzt, wird dadurch nicht konform zu einer Norm, und Deploy
Center zertifiziert niemanden (siehe [COMPLIANCE.de.md](COMPLIANCE.de.md)).

## Am iPhone

Einstellungen › **Geltende Regeln** zeigt je Projekt die Regeln der Geräteverwaltung und der `deploy-center.json` mit ihren
Quellen und wo das iPhone strenger ist als die Datei. **Was wäre, wenn ich … jetzt deploye?** prüft wie ein Deploy.
Es wird nur gelesen: kein Build, keine Face-ID-Frage, kein Audit-Eintrag.

## Am Mac

```bash
deploys policy explain shop-web                    # ginge ein Produktions-Deploy jetzt? jeder Grund
deploys policy explain shop-web --phone --json     # wie die iPhone-App entscheiden würde (allowDeploy, Zeiten)
deploys policy explain shop-web --action rollback  # deploy, preview, rollback, cancel oder bulk
deploys policy diff alt.json deploy-center.json    # was eine Änderung der Teamdatei für welches Projekt ändert
deploys policy export                              # die Teamregeln je Projekt hier, als JSON
deploys policy exceptions --days 7                 # die Ausnahmen, und welche bald enden
deploys policy template regulated                  # eine strenge deploy-center.json als Start (auch: small, agency)
deploys policy decide tests/fixtures/shared/policy-table.json   # die Entscheidungstabelle, Fall für Fall
```

`deploys team init --strict` gibt die Vorlage `regulated` aus; `deploys team doctor [--json]` prüft auch, ob der
Default-Branch, von dem die Datei gelesen wird, geschützt ist und CODEOWNERS die Datei abdeckt ([TEAM.de.md](TEAM.de.md)).
