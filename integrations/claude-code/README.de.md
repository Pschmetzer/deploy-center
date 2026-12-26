# Claude-Code-Plugin

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Das Claude-Code-Plugin: deployen erst nach deinem Ja](https://deploycenter.app/de/anleitungen/claude-code-plugin-deployen-erst-nach-deinem-ja/).

Deploy Center arbeitet mit Claude Code zusammen. Dieses Plugin bringt Claude bei, wie die `deploys`-CLI in
deine Arbeit passt: Nach einem Push sagt es, was darauf wartet, live zu gehen, es liest die Logs fehlgeschlagener
Builds und behebt die Ursache, und es deployt erst, wenn du Ja sagst. Nichts hier schaltet Auto-Deploy wieder ein.

Claude schreibt den Code und behebt fehlgeschlagene Builds. Du entscheidest, was live geht.

## Installieren

Du brauchst Claude Code und die `deploys`-CLI (sie kommt mit [Deploy Center](https://deploycenter.app)).
In einer Claude-Code-Sitzung:

```text
/plugin marketplace add Pschmetzer/deploy-center
```

```text
/plugin install deploy-center@deploy-center
```

Ab Claude Code v2.1.275 erledigt eine Zeile beides:

```text
/plugin install deploy-center --marketplace Pschmetzer/deploy-center
```

Aus der Shell: `claude plugin install deploy-center --marketplace Pschmetzer/deploy-center`
(ab v2.1.292). `/plugin` > **Installed** listet es; `claude plugin details deploy-center`
zeigt, was es geladen hat. Mehr in [docs/CLAUDE-CODE.de.md](../../docs/CLAUDE-CODE.de.md).

## Was es mitbringt

| Teil | Name in Claude Code | Was es tut |
|---|---|---|
| Skill | `deploy-center` | Claude lädt ihn von selbst, wenn du pushst, deployst oder ein Build fehlschlug. Die Regeln: nie ohne dein OK deployen; nach einem Push `deploys changed --json` ausführen und sagen, was wartet; bei einem fehlgeschlagenen Build `deploys logs <p>` lesen, den ersten Fehler finden und beheben; erklären, warum Auto-Deploy aus ist; `deploys explain` nutzen, wenn Zahlen seltsam aussehen. |
| Befehl | `/deploy-center:deploys-waiting` | Was darauf wartet, live zu gehen (`deploys changed --json`). Nur lesend. |
| Befehl | `/deploy-center:deploys-status` | Was gerade baut, live ist oder fehlschlug (`deploys status --json`). Nur lesend. |
| Befehl | `/deploy-center:deploys-precheck <projekt>` | Vor einem Deploy, nur lesend: was wartet, die Notizen, das Risiko, Secrets im Diff, Deploy-Fenster und Freeze, CI, der Plan. Endet mit **ship now**, **check first** oder **wait**. Deployt nie. |
| Befehl | `/deploy-center:deploys-diagnose <projekt>` | Nach einem fehlgeschlagenen Build oder Deploy, nur lesend: der erste Fehler im Log, ob es am Code, an einer Abhängigkeit, an Einstellungen oder an der Plattform liegt, der passende Commit und die Korrektur, die es machen würde. Ändert nichts. |
| Befehl | `/deploy-center:deploys-fix <projekt>` | Liest das Build-Log und behebt die Ursache im aktuellen Repository. Deployt nie. |
| Befehl | `/deploy-center:deploys-ship <projekt>` | Zeigt, was live gehen würde, und die offenen Punkte deiner `deploys checklist`, fragt „Deploy … now? (yes/no)“ und deployt nur bei yes. |
| Befehl | `/deploy-center:deploys-incident <projekt>` | Eine Live-Seite wirft Fehler oder ist down, nur lesend: wer Bereitschaft hat, ob kurz vorher ein Deploy live ging, der erste Laufzeitfehler, frühere Ausfälle und ein Ausweg (zurückrollen, nach vorn beheben, abwarten). Ändert nichts. |
| Befehl | `/deploy-center:deploys-cost` | Was die Builds diesen Monat bisher kosten, wo der Monat endet und was der nächste Deploy kosten würde, als Schätzung (`deploys forecast`, `deploys plan`). Nur lesend. |
| Befehl | `/deploy-center:deploys-weekly` | Die letzten 7 Tage, nur lesend: was mit seinen Pull Requests live ging, Fehlschläge, wackelige und langsame Builds, was wartet, die Kosten des Monats und ein, zwei Dinge, die sich zu beheben lohnen. |
| Befehl | `/deploy-center:deploys-sites [projekt]` | Die Produktionsseiten, nur lesend: die fünfzehn Seiten-Checks in einem Lauf (`deploys site-check`) und die wenigen Probleme, die sich zuerst zu beheben lohnen, jedes mit seiner Lösung in einer Zeile. Ändert nichts. |
| Befehl | `/deploy-center:deploys-repos` | Die GitHub-Repos, nur lesend: Sicherheitswarnungen, Scans, Branch-Schutz, Actions, Laufzeiten, Ordnung und Bot-Pull-Requests in einem Lauf (`deploys repo-check`) und die Lücken, die sich zuerst zu schließen lohnen. Ändert nichts. |
| Befehl | `/deploy-center:deploys-notes <projekt>` | Die Release Notes dessen, was wartet, und ein, zwei Sätze dazu, was sich für Nutzer ändert. |
| Befehl | `/deploy-center:deploys-rollback <projekt>` | Zeigt die letzten Deploys, fragt „Roll back … ? (yes/no)“ und rollt nur bei yes zurück. |
| Subagent | `ship-reviewer` | Nur lesend: Plan, Notizen und Risiko je Projekt, dann ship now / check first / wait. Deployt nie. |
| Hook | PostToolUse bei `git push` | Eine Zeile, nachdem Claude gepusht hat, zum Beispiel `3 commits waiting on app-web: deploy when ready (deploys changed)`. |
| Hook | PreToolUse vor einem Deploy | Wenn Claude gleich `deploys deploy`, `deploys deploy-changed --yes`, `deploys rollback` oder einen anderen `deploys`-Befehl ausführen will, der etwas ändert, wirst du zuerst gefragt; bei einem Deploy mit Risiko und Deploy-Fenster in der Frage. [Details](#vor-einem-deploy-und-nach-einem-fehlschlag) |
| Hook | PostToolUseFailure bei einem Deploy | Nach einem fehlgeschlagenen Deploy eine Zeile, die Claude auf `/deploy-center:deploys-diagnose <projekt>` hinweist. Führt selbst nichts aus. |
| Befehl | `/deploy-center:deploys-sessions` | Listet die Claude-Code-Sitzungen auf diesem Mac (`deploys control list`) und sagt, welche hängen. Ändert nichts; beendet einen hängenden Aufruf erst nach deinem Ja. Braucht `session_control`. |
| Subagent | `session-watch` | Prüft nur lesend auf hängende Sitzungen. Er schlägt eine Nachricht oder das Ende eines hängenden Aufrufs vor; ohne dein Ja beendet er nichts. |
| Subagent | `build-doctor` | Nur lesend, Haiku: jedes Projekt, dessen Build gerade fehlschlägt, mit dem ersten Fehler, seiner Art und dem Fix. Verweist auf `/deploy-center:deploys-fix`. |
| Subagent | `cost-watch` | Nur lesend, Haiku: Build-Kosten des Monats und Hochrechnung, Team-Budgets, Actions-Minuten, die teuersten Projekte. Setzt kein Limit. |
| Subagent | `pr-queue` | Nur lesend, Haiku: offene Pull Requests und was jeden blockiert, grüne Bot-Pull-Requests, Previews zum Prüfen, was auf Live wartet. Merged nichts. |
| Hook | SubagentStop (Option `agent_runs`) | Schreibt nach jedem Subagenten-Lauf Repo, Agent, Modell, Tokens, eine Schätzung zu API-Preisen und den Anfang der Antwort nach `agent-runs.jsonl` im Konfigurationsordner von Deploy Center, im Hintergrund; `deploys agents runs` und die Karte „Agenten“ in der App zeigen sie. Nur lokal. Aus: `agent_runs` auf false oder `DEPLOYS_AGENT_RUNS=off`. |
| Subagent | `build-learner` | Nur lesend, Haiku: die Ursachen, an denen Builds immer wieder scheitern (Fehlschläge, Autofix-Übergaben, Konflikt-Fixes, wackelige und langsame Builds), als Pre-Push-Checkliste je Projekt. |
| Subagent | `prepush-coach` | Nur lesend, Haiku: vor einem Push, wie weit der Branch hinter origin/main liegt, welche Dateien gemergte Pull Requests auch geändert haben, und welche Checks zuerst laufen sollten. Führt selbst keinen aus. |
| Hook | Sitzungs-Heartbeat (Option `session_control`) | Schreibt je Sitzung eine kleine Datei nach `~/.config/deploys/control` und gibt eine Nachricht von `deploys control send` beim nächsten Schritt an die Sitzung weiter. Standardmäßig aus. [Details](#sitzungssteuerung) |
| MCP | optional, nicht geladen | Siehe [MCP-Server](#mcp-server). |

Plugin-Befehle tragen den Plugin-Namen, also tippe `/deploys` und wähle aus dem Menü. Sie sind als Skills
geschrieben (`skills/<name>/SKILL.md`), das Format, das die Doku für neue Befehle empfiehlt, mit
`disable-model-invocation: true`: Nur du startest sie. Die Ausnahme ist `/deploys-sessions`, mit dem Claude
Sitzungen auflisten darf; alles Weitere wartet auf dein Ja.

## Der Hook

[`scripts/after-push.sh`](scripts/after-push.sh) läuft nach jedem Befehl von Claudes Bash-Werkzeug und endet
sofort, wenn der Befehl kein `git push` war (auch `cd dir && git push` und `git -C dir push`; nicht
`git stash push`, `--dry-run` oder ein abgewiesener Push). Eine Regel `if: Bash(git push *)` würde einige davon
verpassen, deshalb filtert das Skript selbst. Es findet das Repo des Remotes, in das gepusht wurde (`owner/name`
auf GitHub, `gitlab.com/group/name` auf GitLab), ruft `deploys changed --json` auf und gibt eine Zeile für die
Projekte aus, die diesen Branch dieses Repositorys deployen (ein Push auf einen Feature-Branch sagt nichts):
an dich als Hinweis (`systemMessage`) und an Claude als Kontext, mit „do not deploy unless the user says so“.

- **Nur lesend.** Es ruft `deploys changed --json` auf und sonst nichts.
- **Schnell.** Nach einem Push gibt es nach 8 Sekunden auf, beim Sitzungsstart nach 15 (`DEPLOYS_HOOK_TIMEOUT`), und sagt nichts.
- **Still**, wenn `deploys` oder `jq` fehlt, das Remote keine Git-URL ist, die es kennt, nichts wartet
  oder die CLI nicht antwortet. Es endet immer mit 0 und steht einem Push nie im Weg.
- **Abschaltbar.** Mit der Plugin-Option `push_reminder` (`/plugin` > Installed > deploy-center >
  Configure options) oder `DEPLOYS_PUSH_REMINDER=off`.
- **Auf Wunsch eine Zeile je Runde.** Mit der Plugin-Option `push_summary` (standardmäßig aus) oder
  `DEPLOYS_PUSH_REMINDER=turn` merkt sich ein Push nur Repo und Branch; wenn Claude fertig ist, kommt eine Zeile für
  alle zusammen, und die Hoster werden einmal gefragt. Diese Zeile siehst nur du, Claude nicht. Die Notizen liegen in
  `~/.config/deploys/push-turn/` und werden beim Lesen gelöscht.
- **Auf Wunsch auch beim Sitzungsstart.** Die Plugin-Option `session_hint` (standardmäßig aus, weil sie bei
  jedem Start GitHub fragt) gibt dieselbe Zeile aus, wenn eine Sitzung in einem Repository mit wartenden
  Commits beginnt. `DEPLOYS_SESSION_HINT=off` schaltet sie für eine Shell ab.
- Es sucht `deploys` in `DEPLOYS`, dann in `/Applications/Deploy Center.app` und
  `~/Applications/Deploy Center.app`, dann im `PATH`. Das `bin/deploys` des Plugins legt einen kleinen Wrapper in den PATH von
  Claude Code, der für die Skills dasselbe tut. Wer nur die Mac-App installiert hat (die CLI steckt darin),
  braucht also keinen PATH-Eintrag. Ein selbst installiertes `deploys` wird genommen, wenn die App fehlt.
- Nach einem Push nennt die Zeile ein Projekt, dessen neuester Build fehlschlug (`/deploy-center:deploys-fix <projekt>`),
  und sagt es, wenn bei einem der Projekte Auto-Deploy noch an ist, statt zu behaupten, der Push sei nicht live gegangen.

## Das Arbeitsprotokoll eines Pull Requests

Der Skill [`deploys-worklog`](skills/deploys-worklog/SKILL.md) sagt einer Sitzung, was sie an einem Pull Request
eintragen soll ([deploys worklog](../../docs/WORKLOG.de.md)): auf `origin/main` aufgesetzt (im Checkout gemessen), die
Typprüfung, die Tests, mit ihrem Modell. Deploy Center zeigt es neben dem Pull Request; fehlt der Eintrag „Typprüfung
grün“, sagt das nur eine dezente Zeile. Kein Merge wartet darauf.

## Das Projekt-Gedächtnis beim Sitzungsstart

[`scripts/session-state.sh`](scripts/session-state.sh) (SessionStart) gibt Claude das Gedächtnis des Projekts im
Repository der Sitzung mit ([deploys state](../../docs/STATE.de.md)): Entscheidungen, bekannte Fehler und was sie behoben
hat, deine Regeln und die letzten Verlaufszeilen, höchstens etwa 40 Zeilen (`DEPLOYS_STATE_LINES`). Es liest eine Datei
auf diesem Mac (das Repository kommt aus `git remote get-url origin`) und fragt nichts online. Nur Information: Es erlaubt
und verbietet nichts. Still, wenn die Projekte des Repositorys kein Gedächtnis haben. Abschalten mit der Plugin-Option
`state_hint` oder `DEPLOYS_STATE_HINT=off`. Eine Sitzung trägt mit `deploys state <projekt> add decision|error|rule "…"`
ein (oder mit dem MCP-Werkzeug `deploys_state_add`).

## Vor einem Deploy und nach einem Fehlschlag

Zwei weitere Hooks, beide nur lesend, beide standardmäßig an und jeder mit eigenem Schalter.

- [`scripts/before-deploy.sh`](scripts/before-deploy.sh) (PreToolUse, Bash) findet einen Befehl, der über `deploys`
  einen Deploy oder ein Rollback startet (auch hinter `cd dir &&`, `bash -c` und mit Plattformwort wie in
  `deploys vercel deploy web`; `deploys deploy --dry-run`, `deploys rollback --dry-run` und `deploys deploy-changed` ohne `--yes` sind keine Deploys). Er antwortet
  **ask**: Claude Code zeigt seine Berechtigungsfrage, und der Text nennt das Projekt, `Risk: yellow (a lockfile changed).`
  aus `deploys risk` und `Deploy window: closed (…)` aus `deploys window`. Er antwortet nie *allow* und nie *deny*, deine
  eigenen Berechtigungsregeln bleiben also, wie sie sind; er sorgt nur dafür, dass ein Mensch die Frage sieht. Er wartet
  je Abfrage höchstens `DEPLOYS_HOOK_TIMEOUT` Sekunden (8) und fragt ohne die Zusatzzeile, wenn die CLI nicht antwortet.
  Aus mit der Option `deploy_gate` oder `DEPLOYS_DEPLOY_GATE=off`. Ohne `jq` lässt sich nichts lesen, deshalb wird bei
  jedem Befehl, der `deploys` (oder eine Regel der Sperre) nennt, und bei jeder Änderung einer geschützten Datei mit einer
  festen Frage nachgefragt. Der Befehl wird Wort für Wort gelesen, deshalb wird bei
  Wrappern (`command`, `env`, `nohup`, `time`, `sudo`, `xargs`, `eval`), einer Option mit Wert
  (`deploys --config x deploy web`), `(…)` und `{ …; }`, Rümpfen von `for`/`if` und einem unlesbaren Programm
  (`$D deploy web`, `$(which deploys) deploy web`) immer gefragt. Eine zweite Klasse fragt vor jedem anderen
  Befehl, den `deploys readonly` ablehnen würde, auch als `deploys <Plattform> <Verb>`: `autodeploy allow`,
  `freeze clear|remove`, `ignore`, `unlock`, `limit <p> off`, `guard schedule off`, `cancel`, `autodeploy-on|off`,
  `verify` ohne `--no-rollback` (kann zurückrollen), `autoship run --yes`, `prs run --yes`, `prepare run`, `guard`,
  `autofix`, `schedule`, `tasks` und so weiter, und vor `readonly off`. Befehle, die nur lesen (`list`, `status`), und die
  Dry-Runs, die die CLI beachtet, gehen durch. Er fragt auch vor einem Schreibzugriff (`sed -i`, `>`, `tee`, `mv`, `rm`) auf
  `~/.config/deploys/{window,rules,ignored,overrides,vercel-repos,schedule}.json`,
  und bevor ein Befehl eine der Schreibregeln des MCP-Servers oder diese Sperre setzt
  (`DEPLOYS_MCP_ALLOW_DEPLOY`, `DEPLOYS_MCP_CONFIRM`, `DEPLOYS_MCP_MAX_DEPLOYS`, `DEPLOYS_MCP_MAX_PER_HOUR`,
  `DEPLOYS_MCP_ALLOW_PROJECTS`, `DEPLOYS_MCP_ALLOW_REPOS`, `DEPLOYS_DEPLOY_GATE`), wie in
  `claude mcp add -e DEPLOYS_MCP_CONFIRM=client` oder `export`: Mit `DEPLOYS_MCP_CONFIRM=client` würde der Server
  deployen, ohne den Menschen zu fragen.
- [`scripts/before-config-edit.sh`](scripts/before-config-edit.sh) (PreToolUse, `Edit|Write|MultiEdit`) fragt, bevor
  Claude eine dieser Dateien mit einem Editor-Werkzeug ändert, und vor der Änderung einer Einstellungs- oder MCP-Datei
  (`.mcp.json`, `~/.claude.json`, `settings.json`, ein Shell-Profil, eine `.env`), deren neuer Text eine dieser
  Schreibregeln nennt. Code und Doku, die sie nennen (`.mjs`, `.md`, `.sh`), bleiben unberührt. Gleicher Schalter wie oben.
- [`hooks/perf-gate.sh`](hooks/perf-gate.sh) gehört nicht zur `hooks.json` des Plugins: Kopiere es nach `~/.claude/hooks/`
  und füge den Eintrag hinzu, den `deploys perf hook` ausgibt. Es hält schwere Befehle (Build, Test, Install; auch hinter
  `env`, `bash -c`, `sudo`, `npx -y`, `node_modules/.bin/`) zurück, bis der Mac Luft hat. Nur ein Befehl, der selbst
  `deploys perf gate|wait` *ist*, geht ungeprüft durch. Einstellungen: `DEPLOYS_PERF_GATE=0` (aus), `DEPLOYS_PERF_LIB`,
  `DEPLOYS_PERF_MAX_WAIT` (Standard 10m), `DEPLOYS_PERF_HEAVY_EXTRA` (ein erweiterter regulärer Ausdruck für weitere
  Befehle) und `~/.config/deploys/heavy.txt` (ein Ausdruck je Zeile). Liegt [`hook-log.sh`](../hooks/hook-log.sh) daneben in
  `~/.claude/hooks/`, schreibt es eine Zeile, wenn es einen Befehl blockiert oder 5 s oder länger hält, für `deploys hook-stats`.
- [`scripts/after-failure.sh`](scripts/after-failure.sh) (PostToolUseFailure, und PostToolUse für einen Deploy, dessen
  Ausgabe die eigene Fehlerzeile der CLI, eine `Error:`-Zeile oder „build … failed“ enthält, wenn `| tail` oder `|| true`
  den Exit-Code verdeckt hat; „0 errors“ oder ein Commit „fix error handling“ in der Ausgabe eines guten Deploys ist kein
  Fehlschlag) sagt dir und Claude in einer Zeile, dass der Deploy fehlschlug und dass `/deploy-center:deploys-diagnose <projekt>`
  das Log liest. Es ruft nichts auf, und die Notiz an Claude sagt: nicht erneut deployen, nicht zurückrollen, keinen Code
  ändern, außer du sagst es. Aus mit der Option `failure_hint` oder `DEPLOYS_FAILURE_HINT=off`.

Der Projektname aus dem Befehl kommt nur in diese Zeilen, wenn er ein einfaches Wort aus Buchstaben, Ziffern und
`. _ : -` ist. Wer im Terminal von Hand deployt, wird nicht gefragt: Die Hooks sehen nur, was Claude ausführt.

### Nach dem Ship-Befehl: eine Zeile, wenn der Build fertig ist

Wenn du `/deploys-ship` zum ersten Mal in einer Sitzung startest, startet Claude Code
[`scripts/build-watch.sh`](scripts/build-watch.sh) im Hintergrund (ein Plugin-Monitor,
[`monitors/monitors.json`](monitors/monitors.json)). Es liest alle 30 Sekunden `deploys status --json --no-github` und
gibt Claude eine Zeile, wenn ein Build startet, fertig ist oder fehlschlägt, damit niemand nachfragen muss. Es startet
und wiederholt keinen Deploy und endet 20 Minuten nach dem letzten Build, spätestens nach zwei Stunden.
`DEPLOYS_BUILD_WATCH=off` schaltet es ab; `DEPLOYS_BUILD_WATCH_EVERY` und `DEPLOYS_BUILD_WATCH_IDLE` setzen die Sekunden.
Claude Code startet Monitore nur in interaktiven Sitzungen.

## Sitzungssteuerung

Die Option `session_control` (standardmäßig aus; `DEPLOYS_SESSION_CONTROL=1` in der Umgebung tut dasselbe) schaltet zwei
Dinge ein. Das erste ist ein Heartbeat: Jede Sitzung schreibt eine kleine JSON-Datei nach
`~/.config/deploys/control/sessions/` mit ihrem Ordner, ihrem Zustand, dem letzten Schritt und, solange ein Bash-Aufruf
läuft, dessen Befehl und Startzeit. Nichts verlässt den Mac, und der Hook startet nichts. `deploys control list` liest
diese Dateien und markiert eine Sitzung als hängend, wenn ein Bash-Aufruf 20 Minuten oder länger läuft (bei Builds länger:
`deploys control limit`) oder 20 Minuten lang kein Schritt kam. Wenn Claude Code meldet, dass eine Sitzung auf deine
Antwort auf eine Berechtigungsfrage wartet (der Notification-Hook), notiert der Heartbeat das und die Liste markiert die
Sitzung mit `?`: Sie hängt nicht, sie wartet auf dich, und Deploy Center antwortet nie für dich. Das zweite ist der
Posteingang: Eine Nachricht von `deploys control send <sitzung> <text>` erreicht die Sitzung als Kontext nach ihrem nächsten
Werkzeugaufruf oder Prompt. Mit `--stop` wird der nächste Werkzeugaufruf mit der Nachricht als Grund abgelehnt, die Sitzung
hält also an und berichtet. Will eine Sitzung gerade ihren Zug beenden, lässt die Nachricht sie einmal weitermachen, nie
zweimal hintereinander.

- **Eine Nachricht ist reiner Text.** Die Sitzung liest sie; nichts darin wird ausgeführt, und sie erlaubt nie einen
  Werkzeugaufruf und genehmigt keine Berechtigung.
- **Einen hängenden Aufruf beenden** (`deploys control abort <sitzung> --yes`, oder `/deploy-center:deploys-sessions`
  nach deinem Ja) beendet diesen Aufruf und seine Prozesse, und die Sitzung erfährt, warum. Ohne `--yes` listet es sie nur.
- **Grenzen.** Eine untätige Sitzung (sie wartet auf dich) liest eine Nachricht erst, wenn du dort tippst: Vorher läuft kein Hook.
  Cloud-Sitzungen sind nicht erreichbar, weil ihre Dateien nicht auf diesem Mac liegen. Die Posteingangsdateien kannst
  nur du lesen.
- **Alte Nachrichten.** Was du getippt hast, kommt auch später an und sagt, wie alt es ist. Ein Stopp verfällt nach einer
  Stunde, wenn er mit einem neuen Auftrag ankäme, und spätestens nach einem Tag. Was Deploy Center selbst geschrieben hat
  (Anstöße, Hinweise), verfällt nach einer Stunde. Verworfenes steht in `deploys control log <session>`.

## Statuszeile

Claude Code kann unter der Eingabe eine Zeile aus einem Befehl zeigen (`statusLine` in `~/.claude/settings.json`).
Das Prompt-Segment aus [`integrations/prompt/`](../prompt/) passt dorthin: `✗1 ⚙1 ⏳3` (fehlgeschlagen, baut, wartet),
aus einem Zwischenspeicher, die Zeile wartet also nie; nichts, wenn alles live ist. `deploys-prompt.sh` nach
`~/.local/bin/` kopieren und eintragen:

```json
{
  "statusLine": { "type": "command", "command": "~/.local/bin/deploys-prompt.sh" }
}
```

Es liest nur. Mit einer eigenen Statuszeile das Skript daraus aufrufen und seine Ausgabe anhängen. `deploys-prompt.sh --mac`
druckt „Mac gelb, Last 2,1“, solange der Mac beschäftigt ist ([mehr](../prompt/README.de.md#die-last-des-macs)).

## MCP-Server

Den MCP-Server in `integrations/mcp/` (die nur lesenden Werkzeuge `deploys_changed`, `deploys_status`, `deploys_plan`,
`deploys_explain`, `deploys_notes`, `deploys_logs`, `deploys_doctor`, der Prompt `ship-check`, die Schätzungen
`deploys_simulate` und `deploys_ledger`, und für Sitzungen `deploys_control_list`, `deploys_control_log`,
`deploys_control_history`, `deploys_control_send` und `deploys_control_abort`, das dich um Bestätigung bittet; Deploy und
Rollback nur mit `DEPLOYS_MCP_ALLOW_DEPLOY=1`) startet das Plugin nicht: Ein Plugin darf nur auf Dateien in seinem eigenen
Ordner zeigen, und der Server liegt nicht darin. Die Mac-App liefert ihn fertig (mit seinen Paketen) in ihrem Bundle mit,
es braucht also keinen Clone und kein `npm ci`. Füge ihn einmal selbst hinzu:

```bash
claude mcp add deploys -- deploys mcp
```

`deploys mcp` findet den Server selbst: im Bundle der Mac-App oder in einem Klon nach `npm ci` in `integrations/mcp`.
Oder lege [`mcp/deploys.mcp.json`](mcp/deploys.mcp.json) in die `.mcp.json` eines Projekts (sie nennt die App in `/Applications`). Liegt `deploys` nicht in
deinem `PATH`, trage den vollen Pfad ein, zum Beispiel `"/Applications/Deploy Center.app/Contents/Resources/deploys"`. Skill und Befehle funktionieren auch ohne ihn: Sie rufen die CLI auf.

## Dateien

```text
.claude-plugin/marketplace.json        (Repo-Wurzel) der Marketplace: deploy-center
integrations/claude-code/
├── .claude-plugin/plugin.json         das Manifest (Name, Version, die Optionen push_reminder, push_summary, session_hint, state_hint, deploy_gate, failure_hint, session_control)
├── .claude-plugin/icon.png
├── skills/deploy-center/SKILL.md      der Skill, den Claude von selbst lädt
├── skills/deploys-*/SKILL.md          die Befehle (waiting, status, precheck, diagnose, fix, ship, notes, rollback, sessions, incident, weekly, sites, repos, worklog, cost)
├── agents/ship-reviewer.md            der nur lesende Prüf-Subagent
├── agents/session-watch.md            der Subagent, der nach hängenden Sitzungen sucht
├── agents/build-doctor.md             der Subagent, der fehlschlagende Builds untersucht
├── agents/cost-watch.md               der Subagent, der Build-Kosten und Budgets liest
├── agents/pr-queue.md                 der Subagent, der die Pull-Request-Warteschlange liest
├── agents/build-learner.md            der Subagent, der aus fehlgeschlagenen Builds lernt
├── agents/prepush-coach.md            der Subagent, der einen Branch vor dem Push prüft
├── hooks/hooks.json                   PreToolUse und PostToolUse(Failure), Matcher Bash (die Skripte finden den Befehl); SessionStart
├── monitors/monitors.json             startet scripts/build-watch.sh mit dem ersten /deploys-ship
├── scripts/after-push.sh              der Push-Hook (--session-start für den Sitzungshinweis)
├── scripts/build-watch.sh             eine Zeile, wenn ein Build startet, fertig ist oder fehlschlägt
├── scripts/before-deploy.sh           fragt vor einem Deploy, mit Risiko und Fenster
├── scripts/after-failure.sh           weist nach einem fehlgeschlagenen Deploy auf die nur lesende Diagnose hin
├── scripts/deploys-call.sh            findet einen Deploy in einem Bash-Befehl (von den beiden oben eingebunden)
├── scripts/session-beacon.sh          Heartbeat und Posteingang der Sitzung (Option session_control)
├── scripts/session-state.sh           das Projekt-Gedächtnis beim Sitzungsstart (Option state_hint)
└── mcp/deploys.mcp.json               optionale MCP-Konfiguration (der Server aus der App), vom Plugin nicht geladen
```

## Tests

`integrations/tests/run.sh` führt [`integrations/tests/claude-code.sh`](../tests/claude-code.sh) aus. Das prüft beide
JSON-Dateien, `hooks.json` und jede `SKILL.md` gegen das dokumentierte Format (und führt `claude plugin validate --strict`
aus, wenn `claude` installiert ist). Es lässt außerdem shellcheck über den Hook laufen und führt den Hook gegen ein
Ersatz-`deploys` aus, auch ganz ohne `deploys`, wo er nichts ausgeben darf. `integrations/tests/ops.sh` führt die beiden
Deploy-Hooks gegen Ersatzprogramme aus (sie müssen vor einem Deploy fragen, nie erlauben, bei allem anderen still bleiben
und einen fehlgeschlagenen Deploy nennen) und prüft die beiden neuen Skills.

Lokale Änderungen ausprobieren: `claude --plugin-dir integrations/claude-code`.

## Doku, der es folgt

- Plugins, Bestandteile und Aufbau: https://code.claude.com/docs/en/plugins/components
- `plugin.json`: https://code.claude.com/docs/en/plugins-reference (Manifest-Referenz)
- Marketplaces: https://code.claude.com/docs/en/plugin-marketplaces und https://code.claude.com/docs/en/plugins/marketplace-reference
- Installieren: https://code.claude.com/docs/en/plugins/install
- Skills und Slash-Befehle (`SKILL.md`, `$ARGUMENTS`, `disable-model-invocation`): https://code.claude.com/docs/en/skills
- Hooks (PostToolUse, `systemMessage`, `additionalContext`): https://code.claude.com/docs/en/hooks
- Syntax der Berechtigungsregeln in `allowed-tools`: https://code.claude.com/docs/en/permissions
- MCP-Server in Claude Code: https://code.claude.com/docs/en/mcp

Claude und Claude Code sind Marken von Anthropic. Deploy Center ist nicht mit Anthropic verbunden.
