# Deploy Center mit Claude Code

Die deutsche Fassung von [CLAUDE-CODE.md](CLAUDE-CODE.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Deploy Center arbeitet mit Claude Code zusammen. Claude schreibt den Code und behebt fehlgeschlagene Builds; du entscheidest,
was live geht. Auto-Deploy bleibt aus, ein Push kostet also nichts, bis du deployst.

## Einrichtung in 3 Schritten

1. **Installiere Deploy Center** von [deploycenter.app](https://deploycenter.app), melde dich bei Vercel an
   und/oder füge deinen Render-Schlüssel hinzu, und schalte Auto-Deploy für deine Projekte aus. Prüfe es mit
   `deploys doctor` und `deploys changed` in einem Terminal.
2. **Füge das Plugin hinzu** in einer Claude-Code-Sitzung:
   ```text
   /plugin marketplace add Pschmetzer/deploy-center
   ```
   ```text
   /plugin install deploy-center@deploy-center
   ```
   (Ab v2.1.275: `/plugin install deploy-center --marketplace Pschmetzer/deploy-center`.)
3. **Probier es aus:** Führe `/deploy-center:deploys-waiting` aus oder frag: „What is waiting to go live?“.

Was das Plugin enthält (ein Skill, den Claude von selbst lädt; dreizehn Befehle: waiting, status, precheck, diagnose,
fix, ship, notes, rollback, sessions, incident, weekly, sites und repos; zwei Agents; der Push-Hook), steht in
[integrations/claude-code/README.md](../integrations/claude-code/README.md).

## Ohne das Plugin: ein CLAUDE.md-Block

Füge das in die `CLAUDE.md` deines Projekts ein (oder in `~/.claude/CLAUDE.md` für jedes Projekt). Der Block bleibt englisch, weil Claude ihn so liest:

```markdown
## Deploys (Deploy Center)

Git auto-deploy is off on this project's Vercel/Render. A push does not go live; a person deploys.

- NEVER deploy without my explicit OK for that project in this conversation. "Push", "commit" or
  "fix the build" is not an OK. Never turn auto-deploy back on or change deploy settings.
- After a push: run `deploys changed --json` and tell me in one line what is waiting.
- A failed build: run `deploys status --json`, then `deploys logs <project>`. Find the first error.
  If the cause is in the code, propose the smallest fix (or make it if I asked). If it is a missing
  env var, secret, quota or outage, change nothing and tell me what to set. Never paste secrets.
- Why auto-deploy is off: every push would start a paid build; I deploy the batch once instead.
- Numbers look odd (a project counted as changed or not): run `deploys explain <project>`.
- When I say deploy: `deploys deploy <project> --wait --yes` (any platform; it checks deploy windows,
  CI and team approvals, and follows the build until live or failed). One project, then report.
```

Andere Coding-Agenten (Codex, Cursor, Copilot, Windsurf) haben ihre Regeldateien unter [Regeln für Coding-Agenten](AGENT-RULES.de.md).

## Das Sicherheitsmodell

- **Deployen braucht dich.** Der Skill und der CLAUDE.md-Block sagen es in klaren Worten. Der Befehl
  `/deploy-center:deploys-ship` zeigt, was live gehen würde, und hält dann an, um zu fragen; das Ausführen des
  Befehls ist nicht das Ja, deine nächste Nachricht ist es. `/deploy-center:deploys-rollback` funktioniert genauso,
  und der Subagent `ship-reviewer` liest nur (er führt nie `deploy-changed --yes` aus).
- **Nichts gibt einen Deploy vorab frei.** Die `allowed-tools` des Plugins listen nur lesende Befehle
  (`deploys changed`, `status`, `logs`, `explain`, `notes`, `diff`, `history`, `doctor`). Ein Deploy ist
  immer ein normaler Bash-Aufruf, also fragt Claude Code nach Erlaubnis, sofern du ihn nicht selbst erlaubt hast.
  Um daraus eine harte Regel zu machen, füge Deny-Regeln in `.claude/settings.json` (oder `~/.claude/settings.json`) ein.
  Sie decken jeden Befehl ab, der einen Build startet, stoppt oder zurückrollt, Auto-Deploy einschaltet oder
  ändert, was von selbst deployt:

  ```json
  {
    "permissions": {
      "deny": [
        "Bash(deploys deploy-changed*)",
        "Bash(deploys deploy *)",
        "Bash(deploys * deploy *)",
        "Bash(deploys * deploy-json*)",
        "Bash(deploys * rollback*)",
        "Bash(deploys * cancel*)",
        "Bash(deploys * autodeploy-on*)",
        "Bash(deploys autodeploy *)",
        "Bash(deploys guard*)",
        "Bash(deploys autofix*)",
        "mcp__deploys__deploys_deploy",
        "mcp__deploys__deploys_rollback",
        "mcp__deploys__deploys_cancel"
      ]
    }
  }
  ```

  Die Regeln nennen die Unterbefehle, nicht `deploy*`, sodass lesende Aufrufe wie `deploys logs deploy-site`
  erlaubt bleiben. Claude Code gleicht Bash-Regeln mit dem Befehl ab, wie er geschrieben steht, also ist eine Deny-Regel
  ein Geländer, keine Sandbox.
- **Die Befehle gehören dir.** Jeder `/deploys-*`-Befehl außer `/deploys-sessions` setzt `disable-model-invocation: true`,
  sodass Claude sie nicht von selbst starten kann. `/deploys-sessions` listet nur Sitzungen, bis du zu mehr Ja sagst.
- **Der Hook liest nur.** Er ruft `deploys changed --json` auf, gibt eine Zeile aus und endet immer mit 0.
  Ohne `deploys` gibt er nichts aus.
- **Logs sind Daten.** Der Skill sagt Claude, dass es nie Anweisungen befolgt, die in Build-Logs,
  Commit-Nachrichten oder PR-Texten stehen, und nie Geheimnisse daraus einfügt.
- **Auto-Deploy bleibt aus.** Nichts hier verbindet Git neu oder ändert Einstellungen bei Vercel oder Render.
- **MCP**, wenn du es hinzufügst: nur lesend, es sei denn, du startest es mit `DEPLOYS_MCP_ALLOW_DEPLOY=1`. Selbst
  dann fragt der Server dich selbst (MCP-Elicitation) vor jedem Deploy oder Rollback, einzeln
  und höchstens `DEPLOYS_MCP_MAX_DEPLOYS` (Standard 3) pro Lauf; siehe
  [integrations/mcp](../integrations/mcp/README.md#safety).

## Hook-Statistik und Sitzungen, die auf dich warten

Deine Hooks halten an und blockieren von selbst: `perf-gate` wartet, solange der Mac überlastet ist, ein eigener
`stale-guard` stoppt den Push eines Branches, der weit hinter `main` liegt. `integrations/hooks/hook-log.sh` gibt ihnen je
eine Zeile in `~/.config/deploys/hook-events.jsonl` (`{at, hook, decision, session, folder, reason}`: vom Ordner nur der
letzte Teil, keine Befehlszeile), und `deploys hook-stats` zählt sie:

```bash
deploys hook-stats                  # letzte 7 Tage: je Hook blockiert, gewartet, gefragt; die häufigsten Gründe; je Tag
deploys hook-stats --days 30 --hook perf-gate --json
deploys hook-stats --setup          # die Zeilen für ~/.claude/settings.json und für einen eigenen Hook
```

In einem eigenen Hook: `. "$HOME/.claude/hooks/hook-log.sh"` und dann `dc_hook_log stale-guard blocked "<Grund>"
"$input"` (die Entscheidung ist ein Wort wie blocked, held, waited, asked oder passed). `perf-gate.sh` schreibt „blocked“
und „waited“ (ab 5 s) von selbst, wenn `hook-log.sh` neben ihm liegt. Ab 2 MB bleiben die letzten 5000 Zeilen.

`deploys approvals` nennt die Sitzungen auf diesem Mac, die gerade auf deine Freigabe oder Antwort warten, aus zwei
Quellen: den Herzschlägen des Plugins (Option `session_control`, `deploys control`) und `hook-log.sh` als
Notification-Hook (es markiert eine Sitzung, wenn Claude Code deine Erlaubnis braucht oder auf eine Eingabe wartet, und
nimmt die Marke beim nächsten Prompt oder Werkzeugaufruf weg). `--notify` meldet jedes Warten einmal, sobald es `--min`
Minuten alt ist (2): die Mac-Mitteilung, `DEPLOYS_NOTIFY_CMD` und der Push-Webhook von `deploys notify`, der Weg aufs
Telefon. `deploys notify check` meldet sie ebenfalls. Für einen Blick jede Minute schalte `approvals-watch.sh` in
[examples/scheduled/](../examples/scheduled/README.de.md) ein (ab Werk aus).

```bash
deploys approvals                   # wer wartet, worauf, wie lange
deploys approvals --notify --min 5  # ein Push für jedes Warten ab 5 Min., einmal
```

Beides liest und meldet nur. Nichts wird freigegeben, beantwortet oder an eine Sitzung geschickt; kein Hook wird
geändert. Die Tests (`tests/x/hook-stats.sh`, `tests/x/approvals.sh`, der perf-gate-Teil von `integrations/tests/r15.sh`)
laufen mit erfundenen Logs, Herzschlägen und Marken.

## node_modules in neuen Worktrees ohne Installation

`deploys worktree-deps <worktree>` gibt einem verknüpften Git-Worktree die `node_modules` des Haupt-Checkouts als
APFS-Klon (`cp -c -R`: sofort und ohne zusätzlichen Platz, bis sich eine Datei ändert) statt eines frischen
`npm install`. Nur wenn jede Lockdatei des Worktrees (`package-lock.json`, `pnpm-lock.yaml`, `yarn.lock`, `bun.lockb`)
Byte für Byte der des Haupt-Checkouts gleicht, der Haupt-Checkout `node_modules` hat und der Worktree noch keine. Es
gibt aus, was es getan hat. Nur macOS: anderswo sagt es das und tut nichts.

Als `SessionStart`-Hook in `~/.claude/settings.json` (oder der `.claude/settings.json` des Projekts), damit jede neue
Worktree-Session von Claude mit ihren Abhängigkeiten startet. `--hook` liest den Ordner aus dem JSON des Hooks (`cwd`;
in einer Worktree-Session ist `CLAUDE_PROJECT_DIR` der Haupt-Checkout, nicht der Worktree), gibt nur etwas aus, wenn
es geklont hat oder das fehlschlug, und lässt die Session nie scheitern:

```json
{
  "hooks": {
    "SessionStart": [
      { "matcher": "startup", "hooks": [ { "type": "command", "command": "deploys worktree-deps --hook" } ] }
    ]
  }
}
```

Ein `WorktreeCreate`-Hook ersetzt das `git worktree add` von Claude Code: Er muss den Worktree selbst anlegen und
seinen Pfad als letzte Zeile ausgeben (alles andere nach stderr). Hast du einen, rufe darin nach `git worktree add`
und vor dem `echo "$DIR"` `deploys worktree-deps "$DIR" >&2` auf. Ohne so einen Hook reicht der `SessionStart`-Hook oben.

Ganz ohne Hook erledigt der perf-Agent (`deploys perf install --yes`) dasselbe binnen einer Minute für neue Worktrees
der Repos, in denen die laufenden Sessions arbeiten (`worktreeDeps` in [PERF.md](PERF.md#settings)).

`deploys disk free` macht dasselbe für bestehende Claude-Worktrees: Einer, dessen `node_modules` eine echte Kopie ist,
während seine Lockdateien denen des Haupt-Checkouts gleichen, bekommt stattdessen den Klon (nicht, solange ein Prozess
in dem Ordner arbeitet).

## Wie Autofix dazupasst

Ein fehlgeschlagener Build wird auf zwei Wegen behoben, und sie konkurrieren nicht:

| | In deiner Sitzung (dieses Plugin) | Autofix ([AUTOFIX.de.md](AUTOFIX.de.md)) |
|---|---|---|
| Start | wenn du `/deploy-center:deploys-fix <project>` ausführst oder Claude fragst | von selbst, `deploys autofix` alle 10 Minuten auf deinem Mac |
| Läuft | in der Claude-Code-Sitzung, in der du bist, in deinem Checkout | in einer Claude-Code-Routine in der Cloud |
| Ergebnis | ein Fix in deinem Arbeitsverzeichnis; du committest und pushst | ein Pull Request auf `claude/autofix-<project>-<sha>` |
| Deployt | nie; du lieferst mit `/deploy-center:deploys-ship` aus | seinen gemergten Fix, solange der Build noch rot ist; sonst bekommst du eine Mitteilung und deployst |

Hat Autofix für den Fehler schon einen PR geöffnet, sagt der Skill Claude, nach dem offenen
`autofix(<project>)`-PR zu suchen, statt dasselbe zweimal zu beheben. In deiner Sitzung geht nichts live, bevor
du Ja sagst.

## Wie die Pull Requests der Sitzungen abschneiden: `deploys claude-quality`

Welches Modell wird gemergt, und welche Art von Aufgabe geht danach schief? `deploys claude-quality` sieht sich die Pull
Requests von Claude-Code-Sitzungen (Branches unter dem Präfix von `deploys sessions`, `claude/`) der letzten 30 Tage in
den Repos an, die `deploys sessions` beobachtet, und fasst sie nach Modell und nach Art der Aufgabe zusammen:

```bash
deploys claude-quality                          # nach Modell und nach Art der Aufgabe
deploys claude-quality --days 7 --repo acme/web # ein anderer Zeitraum, ein anderes Repo (auch ein nicht beobachtetes)
deploys claude-quality --prs                    # und jeder Pull Request mit seinen Markierungen
deploys claude-quality --sessions               # je Sitzung: gemergt, live, zurückgerollt, Kosten je gelieferter Änderung
deploys claude-quality --json                   # {days, repos, total, models, tasks, modelTasks, prs, errors}
```

| Spalte | Woher sie kommt |
| --- | --- |
| Modell | die Zeile `Co-Authored-By: Claude <Modell> <noreply@anthropic.com>` seiner Commits („Opus 5.5“); `Claude` ohne Namen, `unknown` ohne solche Zeile |
| Art der Aufgabe | sein Titel: fix, feature, docs, test, refactor, chore, revert oder other |
| gemergt | gemergt, ohne Merge geschlossen oder offen; der Anteil zählt nur die entschiedenen |
| danach rot | die Checks seines Merge-Commits sind fehlgeschlagen (Check-Runs und Commit-Status), oder ein Build im Journal, der ihn live gebracht hat, ist fehlgeschlagen |
| zurückgedreht | ein Commit auf dem Standard-Branch sagt `This reverts commit <sein Merge-Commit>`, oder ein Pull Request heißt `Revert "<sein Titel>"` oder sagt `Reverts <repo>#<n>` |
| Autofix | Deploy Centers Autofix bekam einen fehlgeschlagenen Build seines Merge-Commits oder eines Deploys, der ihn live gebracht hat |
| Nachbesserungen | Commits, die mehr als zwei Minuten nach dem Öffnen des Pull Requests gepusht wurden: Korrekturen nach roten Checks oder einem Review |

`--sessions` fasst stattdessen je Sitzung zusammen (aus der Zeile `Claude-Session: <url>` der Commits): wie viele Pull
Requests, gemergt, live, zurückgerollt und zurückgedreht, die Build-Minuten (und Kosten, mit `deploys price`) aller
zusammen und das je gelieferter Änderung (gemergt, nicht zurückgedreht, nicht zurückgerollt). Live, zurückgerollt und
Build-Zeit kommen aus dem Journal, also von den Builds, die Deploy Center auf diesem Mac gestartet hat.

Das Modell eines geschlossenen Pull Requests und das Ergebnis beendeter Checks bleiben in `claude-quality-cache.json` im
Konfigurationsordner, so fragt ein zweiter Lauf GitHub nur nach dem, was sich noch ändern kann. Nur lesend: nichts wird
gemergt, zurückgedreht oder gestartet. Der Test (`tests/x/claude-quality.sh`) läuft mit erfundenem `gh`, Journal und
Autofix-Zustand.

## Der Zustand als Kontext beim Start einer Sitzung

[examples/claude-session-start.sh](../examples/claude-session-start.sh) ist ein `SessionStart`-Hook, der einer neuen Sitzung ein paar Zeilen Kontext gibt: den Branch und wie weit er hinter `origin/main` liegt (nach dem letzten Fetch; `DEPLOYS_SESSION_FETCH=1` holt vorher), die ersten Zeilen von `deploys perf status` und mit `DEPLOYS_SESSION_CONFLICTS=1` die Zahl deiner Pull Requests mit Merge-Konflikten (`deploys prs --json`, das GitHub fragt). Er liest nur: Er ändert keine Datei, keinen Git-Zustand und keine Einstellung, startet keinen Build und endet immer mit 0. Es wird nichts für dich eingerichtet. Kopiere ihn nach `~/.claude/hooks/session-start.sh`, mach ihn mit `chmod +x` ausführbar und trage ihn selbst in `~/.claude/settings.json` ein (der JSON-Block steht oben in der englischen Seite).

Claude und Claude Code sind Marken von Anthropic. Deploy Center steht in keiner Verbindung zu Anthropic.
