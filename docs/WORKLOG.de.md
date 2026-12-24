# Arbeitsprotokoll eines Pull Requests: deploys worklog

Die deutsche Fassung von [WORKLOG.md](WORKLOG.md).

Sitzungen tragen ein, was sie an einem Pull Request geprüft haben: dass der Branch auf dem neuesten `origin/main`
aufsetzt, dass die Typprüfung grün ist, welche Tests liefen, mit welchem Modell und wann. Das Protokoll liegt auf diesem
Mac, die App zeigt es neben dem Pull Request, und auf Wunsch kommt es als ein Kommentar an den Pull Request. Es ist
Information: **nichts wartet darauf, und kein Merge wird aufgehalten.**

```bash
deploys worklog 12 add rebased                                    # im Checkout: misst origin/main und HEAD
deploys worklog 12 add typecheck ok "./build.sh --typecheck" --model <modell-id>
deploys worklog 12 add tests ok "tests/state-tests.sh, integrations/tests/run.sh"
deploys worklog 12 add tests failed "tests/state-tests.sh: 2 fehlgeschlagen"
deploys worklog 12 add note "Cache-Schlüssel absichtlich geändert"
deploys worklog claude/cart add typecheck ok                     # bevor es den Pull Request gibt: der Branch
deploys worklog 12                                               # das Protokoll von #12
deploys worklog 12 --json                                        # {repo, pr, branch, entries, checks, models, typecheckOk, hint, log}
deploys worklog                                                  # alle Pull Requests mit Einträgen, die neuesten zuerst
deploys worklog 12 post                                          # der Kommentar, den es posten würde; --yes postet ihn (gh)
```

## Prüfungen

`rebased`, `typecheck`, `tests`, `lint`, `build`, `precheck` und `note`. `typecheck`, `tests`, `lint`, `build` und `precheck` verlangen
`ok` oder `failed`; eine Notiz hat kein Ergebnis. `rebased` wird gemessen, wenn der Befehl in einem Checkout des Repositorys läuft:
der Commit von `origin/main` (oder `--base <ref>`) und ob `HEAD` ihn enthält; außerhalb wird es ohne Ergebnis
eingetragen. Jeder Eintrag hat die Zeit, den Branch (im Checkout), das Modell (`--model`, sonst `ANTHROPIC_MODEL`) und die
Sitzung (`--session`), wenn angegeben.

Einträge am Branch, bevor der Pull Request eine Nummer hatte, zählen auch für den Pull Request, sobald ein Eintrag beides
nennt (ein Eintrag im Checkout mit der Nummer tut das).

## Wo es liegt

`~/.config/deploys/worklog/<owner>__<name>.jsonl`, eine JSON-Zeile pro Eintrag, nur für dich lesbar. Das Repository ist
`--repo owner/name`, sonst der `origin` des Ordners, in dem der Befehl läuft. Ein Text, der wie ein Schlüssel oder Token
aussieht, wird abgelehnt.

## In der App und für Sitzungen

Die Liste der Cloud-Sessions zeigt unter jedem Pull Request die neuesten Einträge zu Aufsetzen, Typprüfung und Tests
(`✓ aufgesetzt · ✓ Typprüfung · ✓ Tests`). Fehlt der Eintrag „Typprüfung grün“, sagt das eine dezente Zeile; nichts wird
rot und nichts gesperrt. Der Tooltip nennt Text und Modell jeder Prüfung.

Das Claude-Code-Plugin hat den Skill `deploys-worklog`, der einer Sitzung sagt, wann und wie sie einträgt, und der
MCP-Server hat `deploys_worklog` (lesend) und, mit Sitzungssteuerung, `deploys_worklog_add`.

## Der Kommentar am Pull Request

`deploys worklog 12 post` zeigt die Markdown-Tabelle, die es posten würde, und postet nichts. `--yes` postet sie als einen
Kommentar am Pull Request, mit der GitHub CLI (`gh api`) und deinem Login. Jedes `post --yes` ist ein neuer Kommentar.
