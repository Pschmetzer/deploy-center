# MCP-Server für KI-Agenten

Die deutsche Fassung von [README.md](README.md).

Ein [MCP](https://modelcontextprotocol.io)-Server (stdio), der die `deploys`-CLI umhüllt. Ein Coding-Agent wie
Claude Code, Cursor, Codex oder VS Code Copilot kann dann fragen „Was wartet darauf, live zu gehen?“, Release Notes
und Build-Logs lesen und, nur wenn du es einschaltest, ein Projekt deployen, nachdem du Ja gesagt hast.

Standardmäßig liest er nur. Nichts hier schaltet Auto-Deploy wieder ein.

## Installieren

Braucht Node 22 oder neuer und die `deploys`-CLI (sie kommt mit Deploy Center).

```bash
cd integrations/mcp
```

```bash
npm ci
```

Der Server sucht `deploys` in dieser Reihenfolge: `DEPLOYS_BIN`, dann
`/Applications/Deploy Center.app/Contents/Resources/deploys`, dann dasselbe unter `~/Applications`, dann im `PATH`.
Die Erweiterungen für VS Code und Raycast und der Claude-Code-Hook nutzen dieselbe Reihenfolge, ein älteres `deploys`
im `PATH` gewinnt also nie gegen das der App. Ersetze `/path/to/deploy-center` unten durch den Ort, an den du dieses
Repo geklont hast.

**Warum Node:** Das offizielle TypeScript-SDK läuft als eine einfache `.mjs`-Datei ohne Build-Schritt, und die
Lockfile legt es fest (`@modelcontextprotocol/sdk` 1.32.2). Jeder Agent-Host, der MCP spricht, startet ohnehin
Node-Server, und die Tests steuern ihn über stdio aus `integrations/tests/run.sh` mit demselben Ersatz-`deploys` wie
die anderen Erweiterungen.

`deploys mcp` startet diesen Server von dort, wo dein `deploys` ihn hat (im Bundle der Mac-App oder in einem Klon nach `npm ci`), ein Pfad zu `server.mjs` ist nicht nötig. Ein Client mit Fenster (Claude Desktop, ein Editor) findet `deploys` in seinem kurzen `PATH` manchmal nicht: trage dann den vollen Pfad ein (`which deploys`). Ohne `deploys mcp` (ältere Version) nimm `"command": "node"` mit dem Pfad zu `integrations/mcp/server.mjs`.

### Claude Code

```bash
claude mcp add deploys -- deploys mcp
```

Mit erlaubten Deploys (siehe [Sicherheit](#sicherheit)):

```bash
claude mcp add deploys -e DEPLOYS_MCP_ALLOW_DEPLOY=1 -- deploys mcp
```

Mit `--scope user` ist er in jedem Projekt da. `claude mcp list` zeigt ihn.

### Claude Desktop

Als eine Datei: `scripts/build-mcpb.sh` schreibt `dist/deploy-center-<version>.mcpb`; ein Doppelklick installiert sie. Sie liest nur und ist nicht signiert. Von Hand:

`~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "deploys": {
      "command": "deploys",
      "args": ["mcp"],
      "env": { "DEPLOYS_MCP_ALLOW_DEPLOY": "0" }
    }
  }
}
```

Eine aus dem Dock gestartete App bekommt den `PATH` deiner Shell nicht. Kann Claude Desktop `node` nicht starten,
gib den vollen Pfad an (`which node`). Das `deploys` aus dem App-Bundle wird ohne `PATH` gefunden; ein anderes
braucht `DEPLOYS_BIN`. Die Werkzeuge, die `deploys` selbst aufruft (`jq`, `gh`, `vercel`, `curl`), kommen ebenfalls
aus dem `PATH`: Der Server ergänzt `/opt/homebrew/bin` und `/usr/local/bin`, alles andere braucht seinen Ordner im
`PATH` unter `env` des Servers. Ein `DEPLOYS_MCP_ALLOW_DEPLOY` außer `1` oder `preview` (`true`, `yes`) lässt den
Server nur lesen und sagt das einmal auf stderr.

### Cursor

`~/.cursor/mcp.json` (alle Projekte) oder `.cursor/mcp.json` (ein Projekt):

```json
{
  "mcpServers": {
    "deploys": {
      "command": "deploys",
      "args": ["mcp"]
    }
  }
}
```

### VS Code

`.vscode/mcp.json` im Workspace (oder „MCP: Add Server“ in der Befehlspalette):

```json
{
  "servers": {
    "deploys": {
      "type": "stdio",
      "command": "deploys",
      "args": ["mcp"]
    }
  }
}
```

### Codex, Gemini CLI und Zed

Codex, in `~/.codex/config.toml`:

```toml
[mcp_servers.deploys]
command = "deploys"
args = ["mcp"]
```

Gemini CLI, in `~/.gemini/settings.json` (alle Projekte) oder `.gemini/settings.json` (ein Projekt):

```json
{
  "mcpServers": {
    "deploys": {
      "command": "deploys",
      "args": ["mcp"]
    }
  }
}
```

Zed, in seiner `settings.json` (Zed: Open Settings):

```json
{
  "context_servers": {
    "deploys": {
      "source": "custom",
      "command": "deploys",
      "args": ["mcp"]
    }
  }
}
```

Überall dieselben Werkzeuge; Deploys bleiben aus, solange `DEPLOYS_MCP_ALLOW_DEPLOY=1` nicht in der Umgebung des Servers steht.

## Werkzeuge

Die Beschreibungen, die der Agent sieht, sind englisch. Diese Tabelle sagt auf Deutsch, was jedes Werkzeug tut.

| Werkzeug | Führt aus | |
|---|---|---|
| `deploys_changed` | `deploys changed --json` | Projekte mit Commits oder PRs, die noch nicht live sind. |
| `deploys_plan` | `deploys deploy-changed --json` (ohne `--yes`) | Was ein täglicher Deploy starten würde: Projekt, Commit, wartende Commits, Risiko. Startet nichts. Ohne Kostenschätzung (siehe `deploys_simulate`). |
| `deploys_cost` | `deploys plan --json` | Schätzung: was der nächste Deploy starten würde, ein Preis je Projekt und die Summe; Fenster und Budget. Startet nichts. |
| `deploys_costs` | `deploys costs N` | Die von Vercel abgerechneten Kosten je Tag, je Monat und je Projekt (`days` 1–90, Standard 7); ein Tag, der nicht lesbar war, zählt in `missingDays`, nicht als 0 $. Nur Vercel. Nur lesend. |
| `deploys_why(platform?, query?, limit?)` | `deploys changed --why --json` | Warum jedes wartende Projekt wartet, mit dem Befehl, der es weiterbringt. |
| `deploys_speed_status()` | `deploys speed status --json` | Speed-Modus: Rückstand, Merges, Deploys, was jeder Job tut. Schaltet nichts um. |
| `deploys_disk()` | `deploys disk history --json`, `disk free --dry-run --top 5 --json` | Freier Platz, Verlauf, Tage bis voll und die größten Dinge, die sich zurückholen ließen. Löscht nichts. |
| `deploys_sys_watch()` | `deploys sys-watch --json` | Platte, RAM und Swap, Akku, Container und die größten node_modules und Build-Caches, mit Aufräum-Vorschlägen. Löscht und stoppt nichts. |
| `deploys_stuck_checks()` | `deploys stuck-checks --json` | Test-, Typprüfungs- und Browserläufe deiner Claude-Sitzungen, die zu lange laufen. Listet nur; das Beenden (`--yes`) bleibt ein Befehl, den du selbst ausführst. |
| `deploys_best_account()` | `deploys best-account --json` | Das Claude-Konto mit dem meisten freien 7-Tage-Limit. Schaltet nichts um. |
| `deploys_waiting_sessions()` | `deploys waiting-sessions --json` | Claude-Sitzungen, die auf dich warten, mit Vorschlag (archivieren, anstupsen, öffnen). Listet nur; Archivieren und Anstupsen (`--yes`) bleiben Befehle, die du selbst ausführst. |
| `deploys_start_day()` | `deploys start-day --json` | Der erste Blick des Tages: Anmeldungen, fehlgeschlagene Builds, Fix-Sitzungen, das Konto mit Reserve. |
| `deploys_dora(days?, project?, offline?)` | `deploys dora --json` | Die vier DORA-Kennzahlen mit ihrer Stufe: Deploys pro Tag, Vorlaufzeit, Änderungsfehlerrate, Zeit bis zur Wiederherstellung. `offline` lässt GitHub weg. |
| `deploys_pr_lead(pr)` | `deploys pr-lead <pr> --json` | Der Weg eines Pull Requests: geöffnet, gemergt, live auf jedem Projekt, mit den Wartezeiten dazwischen. `pr` ist `owner/name#42` oder `#42`. |
| `deploys_cost_per_pr(days?, project?, top?)` | `deploys cost-per-pr --json` | Build-Minuten und Kosten hinter jedem Pull Request, die teuersten zuerst, aus dem Journal. |
| `deploys_is_live(ref, repo?)` | `deploys is-live <ref> --exit-zero --json` | Ist ein Commit oder Pull Request (`#42`) schon live, auf welchen Projekten und seit wann. |
| `deploys_verify(project, path?)` | `deploys verify <p> --no-rollback --tries 3 --watch-timeout 60s` | Ist die Live-Seite nach einem Deploy gesund. Es rollt nie zurück. |
| `deploys_wait(project, timeout_minutes?)` | `deploys watch <project> --json` | Folgt dem neuesten Deploy, bis er live, fehlgeschlagen oder abgebrochen ist, und antwortet einmal (höchstens 30 Minuten). Startet nichts. |
| `deploys_follow(since_minutes?, timeout_minutes?)` | `deploys follow --json` | Folgt jedem Deploy, der in den letzten Minuten gestartet wurde (Standard 15), bis jeder live oder gescheitert ist, und antwortet einmal mit den Zahlen. Startet nichts. |
| `deploys_health_paths(project?)` | `deploys health-paths --json` | Welche Health-Endpunkte (/health, /healthz, /api/health …) jede Produktionsseite beantwortet, und die Adresse für die Prüfung nach einem Deploy. Nur lesend. |
| `deploys_review_queue(all?, no_drafts?)` | `deploys review-queue --json` | Offene Pull Requests mit fertiger Vorschau, neueste zuerst, mit jeder Vorschau-Adresse. |
| `deploys_preview_links(pr?, branch?, repo?, all?)` | `deploys preview-links --json` | Die Vorschau-Adresse jedes Projekts, oder die eines Pull Requests oder Branches. |
| `deploys_siteshot(project)` | `deploys siteshot <project> --json` | Dateien und Zeiten der Vorher-/Nachher-Bilder, die die Mac-App von der Seite eines Projekts gemacht hat. Nichts wird hochgeladen. |
| `deploys_stale_previews(days?)` | `deploys stale-previews --json` | Vorschauen, deren Pull Request gemergt oder geschlossen ist oder die seit Tagen niemand anfasste. Löscht nichts. |
| `deploys_domains_expiry(warn?)` | `deploys domains-expiry --exit-zero --json` | Wann die Registrierung jeder eigenen Domain ausläuft (RDAP; nur der Domainname wird gesendet). |
| `deploys_env_age(project?, days?, all?)` | `deploys env-age --json` | Variablennamen, die seit 180 Tagen nicht geändert wurden, als Erinnerung, Schlüssel zu tauschen. Nie ein Wert. |
| `deploys_traffic(project)` | `deploys traffic` | Seitenaufrufe seit dem Live-Deploy und davor (Vercel Web Analytics). |
| `deploys_comments(project, branch?)` | `deploys comments` | Offene Vercel-Vorschaukommentare, als nicht vertrauenswürdige Daten gerahmt. |
| `deploys_crons(projects?)` | `deploys crons --json` | Vercel-Cron-Jobs mit Zeitplan und an/aus; Render-Cron-Jobs mit ihrem letzten Lauf. |
| `deploys_retention(projects?)` | `deploys retention --json` | Wie lange Vercel Deployments aufhebt. |
| `deploys_maintenance_status(project)` | `deploys maintenance <dienst>` | Renders Wartungsmodus, nur lesend. |
| `deploys_vercel_budget(project?)` | `deploys vercel-budget` | Budget und Ausgaben aus Vercels Spend Management, nur lesend. |
| `deploys_ci_minutes(days?, repo?, price?)` | `deploys ci-minutes --json` | GitHub-Actions-Minuten je Repo und Workflow, die meisten zuerst; mit `price` die Kosten. Eine Schätzung, nicht die Rechnung. |
| `deploys_desktop_today()` | `deploys desktop-sessions today --json` | Die Claude-Desktop-Sessions, die heute fertig wurden: Uhrzeit, Titel, Projekt, Zusammenfassung, Pull Requests. |
| `deploys_site_check(project?)` | `deploys site-check --exit-zero --json` | DNS, Suchmaschinen, Sicherheits-Header, Weiterleitungen, gemischte Inhalte, Cookies, Caching, Komprimierung, Head-Tags, TLS-Versionen, fehlende Seiten, security.txt, Bilder, die Sitemap und Barrierefreiheit der Produktionsseiten in einem Lauf, wie die Karte „Seiten-Checks“ der Mac-App. |
| `deploys_link_check(project?, max?, external?)` | `deploys link-check --exit-zero --json` | Kaputte Links auf den Produktionsseiten: die Links der Startseite und die Sitemap. |
| `deploys_cache_check(project?)` | `deploys cache-check --exit-zero --json` | Cache-Control der Produktionsseiten und -Dateien: Erreicht ein Deploy die Browser sofort? |
| `deploys_compress_check(project?)` | `deploys compress-check --exit-zero --json` | brotli oder gzip auf den Produktionsseiten, Skripten und Stylesheets. |
| `deploys_meta_check(project?)` | `deploys meta-check --exit-zero --json` | Titel, Viewport, Canonical-Link und Link-Vorschau-Tags der Produktions-Startseiten. |
| `deploys_tls_check(project?)` | `deploys tls-check --exit-zero --json` | TLS 1.3, altes TLS 1.0/1.1, HTTP/2 und HTTP/3 auf den Produktionsseiten. |
| `deploys_access_check(project?)` | `deploys access-check --exit-zero --json` | Grundlagen der Barrierefreiheit der Produktions-Startseiten: unbenannte Links, Tasten und Felder, gesperrtes Zoomen, Überschriften. |
| `deploys_sitemap_check(project?)` | `deploys sitemap-check --exit-zero --json` | Jede Produktions-Sitemap: gefunden, lesbar, ihre Adressen auf der Seite und mit 200. |
| `deploys_image_check(project?)` | `deploys image-check --exit-zero --json` | Bilder auf den Produktions-Startseiten: Alt-Text, kaputt, zu groß, ohne Breite und Höhe, alte Formate. |
| `deploys_repo_hygiene(repo?)` | `deploys repo-hygiene --json` | README, LICENSE, SECURITY.md, CODEOWNERS, Dependabot- oder Renovate-Konfiguration und .gitignore in jedem Repo. |
| `deploys_repo_check()` | `deploys repo-check --exit-zero --json` | Die sieben Repo-Checks in einem Lauf: Sicherheitswarnungen, Scanning-Warnungen, Branch-Schutz, Workflows, Laufzeiten, Hygiene, Bot-Pull-Requests. |
| `deploys_scan_alerts()` | `deploys scan-alerts --exit-zero --json` | Offene Secret-Scanning- und Code-Scanning-Warnungen jedes Repos (das Secret selbst wird nie gelesen). |
| `deploys_pr_size(days?, project?, top?)` | `deploys pr-size --days 30 --json` | Größen der Pull Requests hinter den Deploys (S/M/L/XL) und wie oft die Builds jeder Größe fehlschlugen. |
| `deploys_bot_prs(stale?)` | `deploys bot-prs --stale 30 --json` | Offene Dependabot- und Renovate-Pull-Requests je Repo: Alter, Checks grün oder rot, veraltet. |
| `deploys_notfound_check(project?)` | `deploys notfound-check --exit-zero --json` | Ob eine fehlende Seite mit 404 antwortet, oder mit 200 (ein Soft-404) oder einem Serverfehler. |
| `deploys_security_txt(project?)` | `deploys security-txt --exit-zero --json` | /.well-known/security.txt auf den Produktionsseiten: Contact, Expires, nicht abgelaufen. |
| `deploys_why_not_live(project, offline?)` | `deploys why <project> --json` | Warum ein Projekt nicht live ist: jeder Check, der es aufhält, mit dem Befehl, der ihn löst. |
| `deploys_changelog(project, authors?)` | `deploys changelog <project> --json` | Was auf den Deploy wartet, als Changelog nach Art gruppiert (Features, Fixes, Doku …). |
| `deploys_now()` | `deploys now --json` | Was wartet, was fehlschlägt, Speed-Modus und Festplatte auf einen Blick. |
| `deploys_whatsnew(version?, since?)` | `deploys whatsnew --json` | Was sich in der installierten Version geändert hat (oder seit einer älteren), aus dem CHANGELOG. |
| `deploys_prs_usage(days?)` | `deploys prs-usage --days 7 --json` | Claude-Läufe und Tokens der Konflikt-Fixes je Repo. |
| `deploys_claude_report(yesterday?, offline?)` | `deploys claude-report --json` | Ein Tag Claude Code: Tokens und geschätzte Kosten, verlinkte und gemergte Pull Requests, fehlgeschlagene Builds, Wartezeit auf dich, die 3 größten Verschwender mit Hinweisen. Nur lesend. |
| `deploys_claude_usage(days?, today?, project?, top?)` | `deploys claude-usage --json` | Tokens und geschätzte Kosten der Claude-Code-Sitzungen auf diesem Mac je Modell, Projekt, Tag und Sitzung, aus den lokalen Verläufen. |
| `deploys_model_check(days?, all?)` | `deploys model-check --json` | Claude-Code-Sitzungen, deren Modell nach der Regel in model-rule.json nicht zur Aufgabe passt, mit vorgeschlagenem Modell. Nur ein Hinweis. |
| `deploys_long_sessions(days?, all?)` | `deploys long-sessions --json` | Claude-Code-Sitzungen, die zu lang wurden oder mehrere Aufgaben haben, mit Gründen und dem Hinweis, zu archivieren und neu zu starten. Nur ein Hinweis. |
| `deploys_repo_match(project?)` | `deploys repo-match --all --json` | Das GitHub-Repo, aus dem ein Projekt ohne Git-Quelle wahrscheinlich deployt. |
| `deploys_jobs()` | `deploys jobs --json` | Jeder Hintergrund-Job, an oder aus, und ob er deployen oder mergen kann. |
| `deploys_evening()` | `deploys evening last --json` | Der neueste gespeicherte Abendbericht: die Zahlen des Tages. |
| `deploys_checklist(project?)` | `deploys checklist --json` | Deine eigenen Punkte, die du vor dem Deploy ansehen willst. |
| `deploys_checklist_kind(task?, files?)` | `deploys checklist kind --json` | Die Art einer Aufgabe (migration, auth, build-fix, api, ui, docs oder small) aus Text und Dateien, und die kurze Checkliste dazu. Hilfe, nie eine Sperre. Nur lesend. |
| `deploys_dispatch(tasks, repo?, bundles?)` | `deploys dispatch plan --task … --json` | Eine Liste von Aufgaben als 1 bis 3 Bündel, je mit vorgeschlagenem Modell und fertigem Session-Brief (Marker, auf origin/main aufsetzen, volle Typprüfung vor jedem Push, ein Pull Request, die Checklisten). Startet nichts. |
| `deploys_cookie_check(project?)` | `deploys cookie-check --exit-zero --json` | Secure, HttpOnly und SameSite der Cookies, die die Produktionsseiten setzen. Nur Namen, nie ein Wert. |
| `deploys_mixed_content(project?)` | `deploys mixed-content --exit-zero --json` | http://-Skripte, -Styles, -Bilder und -Frames auf den https-Produktionsseiten. |
| `deploys_video_list(dirs)` | `deploys video list --dir … --json` | Jede `edit_decisions.json` des Video-Editors unter den Ordnern: Clips, Länge, Format. |
| `deploys_video_show(file)` | `deploys video show --json` | Die Clips eines Schnitts: Ein, Aus, Tempo, Länge auf der Timeline. |
| `deploys_video_check(file)` | `deploys video check --exit-zero --json` | Quellen vorhanden, Aus nach Ein, kein negatives Tempo. |
| `deploys_video_write_cuts(file, cuts)` | schreibt die Datei selbst | Nur mit `DEPLOYS_MCP_VIDEO_EDIT=1`. Ersetzt `cuts`, behält alle anderen Felder und das erste Original als `.bak`; rendert nichts. |
| `deploys_page_weight(project?)` | `deploys page-weight --no-save --json` | Wie viele Bytes jede Produktions-Startseite ausliefert (HTML, JS, CSS) und wie viel sie gewachsen ist. Speichert nie. |
| `deploys_runtimes(warn?)` | `deploys runtimes --exit-zero --json` | Die Node- und Python-Version, die jedes Repo festlegt, und wann ihre Unterstützung endet. |
| `deploys_vulns(min?)` | `deploys vulns --exit-zero --json` | Offene Dependabot-Sicherheitswarnungen je Repo, die schlimmsten zuerst. Nichts wird verworfen. |
| `deploys_deps_drift(package?, dev?)` | `deploys deps-drift --json` | npm-Pakete, die die Repos in verschiedenen Hauptversionen nutzen, die größte Spanne zuerst. |
| `deploys_eta(project?, days?)` | `deploys eta --json` | Wie lange die wartenden Deploys dauern würden, nacheinander und alle zugleich. |
| `deploys_wrapped(year?)` | `deploys wrapped --json` | Das Jahr in Deploys: wie viele, der vollste Tag, der schnellste Build, die längste Serie ohne Fehlschlag. |
| `deploys_since(hours?)` | `deploys since --peek --json` | Was seit dem letzten Blick des Menschen passiert ist; die Marke bleibt, wo sie ist. |
| `deploys_seo_check(project?)` | `deploys seo-check --exit-zero --json` | Produktionsseiten, die versehentlich vor Suchmaschinen verborgen sind: noindex oder eine robots.txt, die alles verbietet. |
| `deploys_dns_check()` | `deploys dns-check --exit-zero --json` | Ob das DNS jeder eigenen Domain auf den Host zeigt, auf dem ihr Projekt läuft. |
| `deploys_redirect_check(project?)` | `deploys redirect-check --exit-zero --json` | Ob http:// und der www-/Apex-Zwilling jeder eigenen Domain zu einer https-Adresse führen. |
| `deploys_headers_check(project?)` | `deploys headers-check --exit-zero --json` | Die Sicherheits-Header jeder Produktionsseite (HSTS, CSP, nosniff, Framing …), bewertet von A bis F. |
| `deploys_unreleased(repo?, min?)` | `deploys unreleased --json` | Commits auf dem Standard-Branch jedes Repos seit dem letzten Release oder Tag, die meisten zuerst. Nichts wird getaggt. |
| `deploys_ci_health(repo?, days?)` | `deploys ci-health --exit-zero --json` | GitHub-Actions-Workflows auf den Standard-Branches: jetzt rot, Erfolgsquote, wackelige Wiederholungen. |
| `deploys_actions_secrets(repo?, days?, all?)` | `deploys actions-secrets --json` | Actions-Secrets, die seit 365 Tagen nicht geändert wurden, als Erinnerung zum Tauschen. Nur Namen und Daten. |
| `deploys_actions_audit(repo?)` | `deploys actions-audit --exit-zero --json` | Riskante Muster in den GitHub-Actions-Workflows: write-all, Pwn-Requests, unsicherer Text in `run:`, nicht festgepinnte Actions. |
| `deploys_branch_protection(repo?)` | `deploys branch-protection --exit-zero --json` | Ob der Standard-Branch jedes Repos geschützt ist (Pull Request, Checks, Force-Push). |
| `deploys_stale_branches(repo?, days?)` | `deploys stale-branches --json` | Gemergte oder alte Branches zum Aufräumen. Nichts wird gelöscht. |
| `deploys_idle(days?)` | `deploys idle --days <n> --json` | Projekte ohne Deploy seit N Tagen (Standard 90): Kandidaten zum Pausieren. Nichts wird pausiert. |
| `deploys_digest(days?)` | `deploys digest --days <n> --json` | Die letzten N Tage (Standard 7) aus dem Journal: Deploys, Fehlschläge und ihre Quote, Rollbacks, erzwungene Starts, der vollste Tag, geschätzte Ersparnis. Nur lesend. |
| `deploys_freeze()` | `deploys freeze status --json` | Sind Deploys gerade durch die Sperrzeiten aus `window.json` zu, und welche Zeiten sind gesetzt. Nur lesend: keine Zeit wird hinzugefügt oder entfernt. |
| `deploys_morning(hours?, offline?)` | `deploys morning --hours N --json --no-notify --no-file` | Was in den letzten 1–168 Stunden passiert ist: deployt, fehlgeschlagen, gemergt, an Autofix übergeben, wartend, Bereitschaft. Keine Mitteilung, keine Datei. |
| `deploys_codex_last(repo?, severity?)` | `deploys codex last --json` | Der neueste Codex-Bug-Scan: Funde nummeriert (n), mit Schwere, Datei, Zeile, Titel und Detail je Repo; noch kein Scan ergibt `{scan:null}`. Nichts wird gescannt oder behoben; den Fix-PR öffnet `deploys codex fix <n>` im Terminal. |
| `deploys_codex_open(repo?)` | `deploys codex open --json` | Alle noch offenen Codex-Funde über alle Prüfungen: Zahlen je Repo oder die Funde eines Repos (ID, Schwere, Datei, Zeile, Titel). Nur lesend. |
| `deploys_codex_fix_status()` | `deploys codex fix-all status --json` | Wie der Lauf steht, der Codex-Funde behebt: Schritt, Repo, behoben, übersprungen, seine Pull Requests und Fehler. Nur lesend; starten musst du ihn selbst. |
| `deploys_prs()` | `deploys prs --json` | Deine offenen Pull Requests in allen Repos und was jeden blockiert. Nur lesend: nichts wird aufgelöst oder gemergt. |
| `deploys_agents()` | `deploys agents --json` | Die Claude-Code-Subagents jedes Repos mit ihrem Stand und Agents, die in einem offenen PR warten. Nur lesend: Hinzufügen, Aktualisieren oder Entfernen ist `deploys agents … --yes`, die Entscheidung eines Menschen. |
| `deploys_audit_list(days?, project?, by?)` | `deploys audit list --days N --json` | Wer hat was getan: das Journal dieses Macs, das Team-Journal und importierte iPhone-Audit-Logs in einer Liste, maskiert. Nur lesend. |
| `deploys_approval_status(project)` | `deploys team ask <p> --no-journal --json` | Was ein Produktions-Deploy nach dem Vier-Augen-Prinzip noch braucht: nötige und erteilte Freigaben, die Pull Requests, wer freigeben darf. Nur lesend: Freigeben ist ein Schritt eines Menschen auf GitHub. |
| `deploys_agent_runs(days?)` | `deploys agents runs --json` | Die auf diesem Mac aufgezeichneten Subagent-Läufe: je Lauf Repo, Agent, Modell, Tokens und geschätzte Kosten zu API-Listenpreisen, dazu die Summe je Agent. Nur lesend. |
| `deploys_compare(a, b)` | `deploys compare <a> <b> --json` | Zwei Projekte nebeneinander (Staging und Produktion): Plattform, Branch, Auto-Deploy, Live-Commit, Zustand, Alter und welche Zeilen sich unterscheiden. Nur lesend. |
| `deploys_secrets(project)` | `deploys secrets <project> --json` | Hinzugefügte Zeilen in dem, was auf Live wartet, die wie ein Schlüssel oder Token aussehen: Datei und maskierte Zeile, nie das Secret. Exit 1 (gefunden) ist eine Antwort. Nur lesend. |
| `deploys_shipped(project?, days?)` | `deploys shipped [<project>] --days N --json` | Welche Pull Requests jeder Deploy live gebracht hat (1–366 Tage, Standard 7), aus dem Journal. |
| `deploys_merges(days?, owners?)` | `deploys merges --days N [--owner o]… --json` | Gemergte Pull Requests je Tag, Owner und Repo und wie viele live gingen (1–90 Tage, GitHub-Suche, zwischengespeichert; das längere Timeout). |
| `deploys_report(period?)` | `deploys report --week\|--month --json` | Die Woche oder der Monat aus dem Journal: Deploys, Fehlschläge, Build-Minuten, Ersparnis, langsamste Builds. |
| `deploys_schedule()` | `deploys schedule status --json` | Der tägliche Deploy-Lauf: seine Uhrzeit (null = aus), Optionen, launchd-Job, übersprungene Tage. Nur lesend; ändern bleibt beim Menschen. |
| `deploys_zones(days?, at?, date?, zones?)` | `deploys zones --json` | Die Sperrzeiten des Deploy-Fensters für die nächsten 1–31 Tage in bis zu 6 Zeitzonen nebeneinander; mit `at` eine Uhrzeit in jeder Zone und ob das Fenster offen ist. |
| `deploys_oncall(date?, list?)` | `deploys oncall [at <date>\|list] --json` | Wer heute, an einem Tag oder in den kommenden Einträgen Bereitschaft hat. Nur lesend: niemand wird eingetragen oder getauscht. |
| `deploys_owners()` | `deploys owners list --json` | Wer sich um welches Projekt kümmert. Nur lesend. |
| `deploys_deputies(project?)` | `deploys deputies list --json`, `deploys deputies who <p> --json` | Wer einen Besitzer vertritt, solange er weg ist; mit `project`, wen man heute fragt. Nur lesend. |
| `deploys_limits()` | `deploys limit list --json` | Die Startgrenzen je Stunde oder Tag mit den jetzt gezählten Starts. Nur lesend: keine Grenze wird gesetzt. |
| `deploys_window_test(when)` | `deploys window test "<when>" --json` | Wäre das Deploy-Fenster um `"fri 16:00"`, `"16:00"` oder `"2026-12-24 16:00"` offen, und welche Regel schließt es. |
| `deploys_agenda(days?)` | `deploys agenda --days N --json` | Alles, was für die nächsten 1–31 Tage geplant ist (täglicher Deploy, prepare, deploy-at, nächtlich), markiert, wo das Fenster es ablehnen würde. Nur lesend. |
| `deploys_agents()` | `deploys agents --json` | Die Claude-Code-Subagents (`.claude/agents`) jedes Repos aus `deploys repos`, mit Modell, Tools und Stand, und die, die noch in einem offenen PR warten. Nur lesend; hinzufügen, ändern oder entfernen ist `deploys agents … --yes`. |
| `deploys_agent_runs(days?)` | `deploys agents runs --json` | Die auf diesem Mac aufgezeichneten Läufe der Claude-Code-Subagents: Zeit, Repo, Agent, Modell, Tokens und geschätzte Kosten zu API-Listenpreisen, dazu die Summe pro Agent. Nur lesend. |
| `deploys_rules_check()` | `deploys rules check --json` | Welche Regel aus `rules.json` auf welches wartende Projekt passt, und was nicht erfüllt ist. |
| `deploys_locks()` | `deploys lock list --json` | Die mit `deploys lock` gesperrten Projekte, mit Grund, Zeit und wer. Nur lesend: nichts wird gesperrt oder entsperrt. |
| `deploys_handover(hours?)` | `deploys handover --hours N --json` | Für die nächste Person im Dienst: was noch fehlschlägt, die Notizen, die Zahlen, das Deploy-Fenster und wann es sich das nächste Mal ändert, ein Budget kurz vor dem Ende (1–2160 Stunden, Standard 24). Nur lesend. |
| `deploys_ci(repo, ref?)` | `deploys ci <owner/repo> [ref] --json` | Das CI-Urteil eines Commits oder Branches: grün, ausstehend, rot oder keins, und warum. Wartet nicht. |
| `deploys_certs(days?)` | `deploys certs --days <n> --json` | Restlaufzeit der TLS-Zertifikate je Projektadresse in Tagen; welche innerhalb von N Tagen ablaufen (Standard 14). |
| `deploys_creds(max_age?)` | `deploys creds --max-age <n> --json` | Woher der Schlüssel jedes Hosts kommt, ob er angenommen wird, und sein Alter. Der Schlüssel wird nie gezeigt. |
| `deploys_logins(check?)` | `deploys logins list\|check --json` | Wo der Nutzer angemeldet ist, je Plattform und App, mit Zustand (angemeldet, abgelaufen, fehlt). Kein Passwort oder Token wird gezeigt; nichts meldet jemanden an. |
| `deploys_login_page(id, path?)` | `deploys logins page` | Öffnet eine Seite deiner eigenen App im angemeldeten Browser von Deploy Center und liefert ihren sichtbaren Text und die Feldnamen. Jeden Host gibst du vorher frei, für 8 Stunden. Der Text kommt als nicht vertrauenswürdige Daten. |
| `deploys_login_request(id, path?)` | `deploys logins request` | Nur mit `DEPLOYS_MCP_SESSION_CONTROL=1`. Bittet dich um eine Anmeldung: Du gibst frei, Touch ID, das Formular wird ausgefüllt, den Knopf drückst du; auf Seiten, die du für das automatische Anmelden ausgewählt hast, geht es von selbst. `id` darf die https-Adresse einer noch nicht gelisteten Seite sein. Die Session sieht das Passwort nie. |
| `deploys_login_click(id, text)` | `deploys logins click` | Nur mit `DEPLOYS_MCP_SESSION_CONTROL=1`. Klickt den einen Knopf oder Link mit diesem Text, nach eigener Freigabe je Host; Löschen, Bezahlen, Senden und Veröffentlichen wird jedes Mal gefragt. |
| `deploys_login_type(id, field, text)` | `deploys logins type` | Nur mit `DEPLOYS_MCP_SESSION_CONTROL=1`. Tippt in ein Feld, nie in Passwort-, Code- oder Kartenfelder, und schickt nie ab. |
| `deploys_domains(warn?)` | `deploys domains --warn <n> --json` | Eigene Domains mit den Tagen, die ihr TLS-Zertifikat noch hat; Zustand ok, warn, expired oder unknown. Nur lesend. |
| `deploys_forecast()` | `deploys forecast --json` | Die Build-Kosten dieses Monats bisher und hochgerechnet bis Monatsende (eine Schätzung). Nur lesend. |
| `deploys_env_diff(project)` | `deploys env-diff <project> --json` | Variablennamen, die nur in Produktion oder nur in Vorschau stehen. Namen, nie Werte. Nur lesend. |
| `deploys_preview(project)` | `deploys preview <project> --json` | Was ein Produktions-Deploy tun würde, und ein Urteil. Als nicht vertrauenswürdige Daten markiert. Startet nichts. |
| `deploys_perf(view?, hours?, consumers?)` | `deploys perf status --json` (oder `perf consumers`, `perf advice`, `perf history --since`, `perf causes --since`) | Wie voll der Mac ist (grün/gelb/rot), die größten Verbraucher und ob eine schwere Prüfung jetzt starten darf. `view: "advice"`: volle Tests jetzt oder später, und warum; `history` und `causes`: die letzten Stunden und was die roten Minuten verursacht hat. Nur lesend. |
| `deploys_repos(refresh?)` | `deploys repos last --json` (`refresh`: `repos status --json`) | Die lokalen Checkouts: aktuell, zurück, auf einem gemergten Branch oder brauchen einen Menschen (Änderungen, Konflikt). Nur lesend. |
| `deploys_local_sessions()` | `deploys local-sessions --json` | Die Claude-Code-Sitzungen auf diesem Mac: zusammen gestartete Aufgaben in einem Repo, die in eine bis drei Sitzungen gehören, dieselbe Aufgabe doppelt, zwei in einem Ordner, untätige. Nur lesend. |
| `deploys_desktop_sessions(idleHours?)` | `deploys desktop-sessions --json` | Fertige, untätige Claude-Desktop-Sitzungen über alle Konten (erledigt oder ohne PR und ohne Prozess, standardmäßig 4 h untätig; nie laufende, wartende, angeheftete oder mit offenem PR): Konto-Bezeichnung, Titel, Ordner, PRs, letzte Aktivität, PID. Nur lesend. |
| `deploys_control_list(stuckMin?, stuckOnly?, waitingOnly?)` | `deploys control list --json` | Die Claude-Code-Sitzungen auf diesem Mac, wie sie sich über die Plugin-Option session_control melden: Zustand, der laufende Bash-Aufruf, `stuck` mit Grund, eine wartende Nachricht. Nur lesend. |
| `deploys_control_loops(n?, min?)` | `deploys control loops --json` | Sitzungen, die sich im Kreis drehen: derselbe Fehler oder Tool-Aufruf dreimal in 10 Minuten, aus den Verläufen, mit oder ohne Plugin. Nur lesend. |
| `deploys_control_log(session, last?)` | `deploys control log --json` | Was Deploy Center einer Sitzung übergeben hat, wann und bei welchem Schritt: Ist eine Nachricht angekommen? Nur lesend, maskiert. |
| `deploys_control_history(last?, folder?)` | `deploys control history --json` | Die Sitzungen, die endeten und aufgeräumt wurden: Ordner, Start, Dauer, Werkzeugaufrufe und Prompts. Nur lesend. |
| `deploys_state(project? \| repo?, compact?)` | `deploys state <p>` / `--repo owner/name` / `state list --json` | Das Gedächtnis eines Projekts auf diesem Mac: Entscheidungen, bekannte Fehler mit ihrem Fix (PR, Commit), Regeln, ein kurzer Verlauf. Nur lesend, als nicht vertrauenswürdige Daten markiert (Fehlerzeilen stammen aus Build-Logs). |
| `deploys_recurring(project, line?, offline?)` | `deploys recurring <p> [--line …] --json` | Gab es diesen Build-Fehler schon einmal, und was hat ihn behoben: Projekt-Gedächtnis, gemergte Autofix-PRs und das Journal, mit PR und Commit, der nächste Treffer zuerst. Nur lesend, als nicht vertrauenswürdige Daten markiert. |
| `deploys_state_add(project, section, text, fix?, pr?, commit?)` | `deploys state <p> add <abschnitt> "session: …"` | Nur mit `DEPLOYS_MCP_SESSION_CONTROL=1`. Hängt eine Zeile an das Gedächtnis eines Projekts, als von einer Sitzung geschrieben markiert; ein Text, der wie ein Geheimnis aussieht, wird abgelehnt. Ändert sonst nichts. Der Abschnitt `rule` fragt vorher den Menschen (Regeln bekommt jede spätere Sitzung), und der Hinweis beim Sitzungsstart führt mit `session:` markierte Regeln getrennt von deinen. |
| `deploys_worklog(repo?, pr? \| branch?)` | `deploys worklog <pr> --repo owner/name --json` / `worklog list --json` | Was Sitzungen an einem Pull Request geprüft haben: auf origin/main aufgesetzt, Typprüfung, Tests, mit Zeit und Modell; `typecheckOk` und ein dezenter `hint`. Nur lesend, nie eine Sperre. |
| `deploys_worklog_add(repo, pr \| branch, check, ok?, text?, model?)` | `deploys worklog <pr> add <check> ok\|failed "…"` | Nur mit `DEPLOYS_MCP_SESSION_CONTROL=1`. Trägt eine Prüfung ein, die die Sitzung gemacht hat. Ändert sonst nichts; kein Merge wartet darauf. |
| `deploys_control_send(session, text?, stop?)` | `deploys control send` | Nur mit `DEPLOYS_MCP_SESSION_CONTROL=1`. Gibt einer Sitzung bei ihrem nächsten Schritt die Nachricht des Menschen (wessen Zug endete, liest sie erst, wenn du dort tippst: `waiting: true`); `stop` bittet sie anzuhalten und zu berichten. Der Server zeigt dem Menschen den genauen Text und sendet erst nach seinem Ja (MCP-Elicitation). Genehmigt nichts. Text mit unsichtbaren, Richtungs- oder Steuerzeichen wird abgelehnt. |
| `deploys_control_abort(session, minAgeS?, note?)` | `deploys control abort --yes` | Nur mit `DEPLOYS_MCP_SESSION_CONTROL=1`. Beendet die hängenden Bash-Aufrufe einer Sitzung (ein Test, der nie endet) und sagt ihr, warum; der Server fragt zuerst den Menschen. Passen nach dem Ja mehr Aufrufe als gezeigt, endet nichts. |
| `deploys_desktop_close(idleHours?)` | `deploys desktop-sessions close --yes` | Nur mit `DEPLOYS_MCP_SESSION_CONTROL=1`. Beendet die Prozesse der fertigen, untätigen Sitzungen, die noch laufen (gibt Speicher frei; archiviert nichts, das macht die Claude-App). Der Server fragt den Menschen selbst und beendet ohne Ja nichts. Passen nach dem Ja mehr Sitzungen als gezeigt, endet nichts. |
| `deploys_desktop_archive(ids?, finished?)` | `deploys desktop-sessions archive` | Nur mit `DEPLOYS_MCP_SESSION_CONTROL=1`. Stellt fertige, nicht angeheftete Claude-Desktop-Sitzungen, deren Pull Requests alle gemergt oder geschlossen sind, zum Archivieren an; es schreibt nur die Warteschlangendatei, und die Claude-App archiviert sie später mit ihrer eigenen Bestätigung. Der Server nennt die Sitzungen und fragt zuerst den Menschen. |
| `deploys_health(days?, project?, ci?)` | `deploys health --days <n> [--project p] [--no-ci] --json` | Gesundheit 0–100 je Projekt, das schlechteste zuerst. Nur lesend. |
| `deploys_sessions(hours?, repo?)` | `deploys sessions [--hours n] [--repo o/n] --json` | Claude-Code-Cloud-Sitzungen auf GitHub: gemergt (ein Platz ist frei), wartend, hängend, mit Links zu Pull Request und Sitzung. Nur lesend. |
| `deploys_weeks(days?, project?)` | `deploys weeks --days <n> --json` | Die letzten N Tage gegen die N davor: Deploys, Fehlerquote, Rollbacks. Nur lesend. |
| `deploys_streak(days?, project?)` | `deploys streak --days <n> --json` | Deploys in Folge ohne Fehlschlag, jetzt und am längsten. Nur lesend. |
| `deploys_insight(report, days?, project?)` | `deploys <report> … --json` | Eine der Auswertungen des Journals, offline: `failing`, `flaky`, `slowbuilds`, `buildtimes`, `besttime`, `overdue`, `outages`, `pairs`, `bursts`, `by-platform`, `after-hours`, `slo`, `trend`, `heatmap`. `days` (1–365), wo die Auswertung es kennt; `project` bei `buildtimes`, `outages`, `slo`, `trend`, `heatmap`. Exit 1 von `failing`, `overdue` und `slo` („etwas gefunden“) ist ihre Antwort, kein Fehler. |
| `deploys_when(days?, by?)` | `deploys when --days <n> --by weekday\|hour --json` | An welchem Wochentag oder zu welcher Stunde Deploys öfter fehlschlugen (UTC). Nur lesend. |
| `deploys_journal_report(month?)` | `deploys journal report [--month YYYY-MM]` | Was in einem Monat passiert ist, als Markdown, aus dem lokalen Journal. |
| `deploys_journal_search(project?, since?, result?, query?, limit?)` | `deploys journal export [--since D] [--project p]` | Das lokale Journal durchsuchen: neueste zuerst, gefiltert nach Projekt, Datum, Ergebnis (`failed`, `rollback`, `forced` …) und Text. Als nicht vertrauenswürdige Daten markiert (den Grund eines erzwungenen Deploys hat ein Mensch getippt); Secrets sind maskiert. Nur lesend. Ein Journal, das größer ist, als der Server liest, wird ab seinem neuesten Teil durchsucht (`olderLeftOut`). |
| `deploys_journal_verify()` | `deploys journal verify --json` | Ist die Hash-Kette des Journals intakt? `{lines, linked, unlinked, broken}`. Nur lesend. |
| `deploys_journal_check(limit?)` | `deploys journal-check --limit N --json` | Die Zeilen des Journals geprüft auf kaputte Zeilen, falsche oder künftige Zeiten, unbekannte Ergebnisse, Reihenfolge und Doppelte: `{lines, problems, byKind, list}`. Exit 1 bei einem Problem kommt als Warnung zurück. Nur lesend. |
| `deploys_tips()` | `deploys tips --json` | Hinweise auf Befehle, die dieser Mac nie genutzt hat: `[{name, command, text}]`. Vorschläge für den Menschen; nichts wird eingerichtet. Nur lesend. |
| `deploys_team_budgets(warn?)` | `deploys team-budget status --warn N --json` | Das Monatslimit je Vercel-Team, die bisherigen Ausgaben und eine Prognose mit `near`/`over`. Nur lesend: kein Limit wird gesetzt. |
| `deploys_rollback_preview(project)` | `deploys history <p> 5 --json`, `deploys rollback <p> --dry-run --json` | Was ein Rollback tun würde: der aktuelle Deploy und der, zu dem Produktion zurückginge (die eigene Wahl des Hosts, wo er sie nennen kann; `targetFrom` sagt, welche). Rollt nichts zurück; das Rollback bleibt ein eigener Schritt, den der Mensch bestätigt. |
| `deploys_status(project?)` | `deploys status --json` | Was gerade baut, und der neueste Zustand jedes Projekts (auch fehlgeschlagene). Mit `project`: nur dieses, über `--no-github` (keine GitHub-Aufrufe), um einem Deploy zu folgen. |
| `deploys_list(platform?, query?, limit?, repo?)` | `deploys list --json` | Jedes Projekt mit Plattform, Repo, Branch und Auto-Deploy-Schalter. Keine GitHub-Aufrufe. Die Filter verkleinern die Liste, bevor sie auf die passende Länge gekürzt wird (`deploys_changed` und `deploys_status` nehmen sie auch; `deploys_status` zusätzlich `only_failed`). |
| `deploys_risk(project)` | `deploys risk <p> --json` | Grün, gelb oder rot für das, was wartet: Migrationen, Lockfiles, Konfiguration, Umfang. |
| `deploys_diff(project)` | `deploys diff <p>` | Commits und Dateien zwischen dem, was live ist, und dem Branch. |
| `deploys_wait(project, timeout_minutes?)` | `deploys watch <p> --timeout <m>m --quiet --json` | Folgt dem neuesten Deploy eines Projekts, bis er live, fehlgeschlagen oder abgebrochen ist, und antwortet dann einmal. Startet nichts. `timeout_minutes` 1–30, Standard 15; danach sagt die Antwort, dass der Build noch lief. Nach `deploys_deploy` statt `deploys_status` immer wieder zu fragen. |
| `deploys_history(project, count?, failed?)` | `deploys history <p> <n> [--failed]` | Die letzten Deploys (Standard 10): wann, Zustand, Commit, Quelle. `failed`: nur die fehlgeschlagenen. Vor einem Rollback lesen. |
| `deploys_explain(project)` | `deploys explain <p>` | Warum ein Projekt als geändert zählt oder nicht. |
| `deploys_notes(project)` | `deploys notes <p>` | Release Notes (Markdown) zwischen dem, was live ist, und dem Branch. |
| `deploys_logs(project, lines, id?, runtime?, grep?)` | `deploys logs <p> <lines> [--id <d>] [--runtime]` | Das Ende des neuesten Build-Logs, des Logs eines Deploys (`id`, aus `deploys_history`) oder des laufenden Dienstes (`runtime: true`; Plattformen mit Laufzeit-Logs). `lines` 1–2000, Standard 80. `grep`: nur die Zeilen mit diesem Text. |
| `deploys_timeline(days?, project?, limit?)` | `deploys timeline --json` | Was passiert ist, neuester Tag zuerst: Deploys, Fehlschläge, Rollbacks, erzwungene Starts, Notizen. Nur lesend. |
| `deploys_recovery(days?, project?)` | `deploys recovery --json` | Wie lange Fehlschläge bis zum nächsten Deploy dauerten, und welche noch offen sind. Nur lesend. |
| `deploys_flaky(days?)` | `deploys flaky --json` | Projekte, bei denen ein erneuter Versuch half. Nur lesend. |
| `deploys_window()` | `deploys window next --json` | Jetzt offen oder zu, und die nächste Änderung. Nur lesend. |
| `deploys_outages(days?, project?, open?)` | `deploys outages --json` | Ausfälle mit Beginn, Ende und Dauer; `open` für die, die noch andauern. Nur lesend. |
| `deploys_failing(unacked?)` | `deploys failing --json` | Was gerade fehlschlägt, aus dem Journal, offline. Nur lesend. |
| `deploys_sentry_list()` | `deploys sentry list --json` | Welche Projekte ihre Deploys an Sentry melden. Nur lesend. |
| `deploys_vitals(project, runs?)` | `deploys vitals <Projekt> --json` | Lighthouse jetzt gegen die gespeicherte Messung: was schlechter wurde. Speichert nichts. |
| `deploys_provider_status(all?)` | `deploys provider-status --json` | Störungen bei einem Hoster oder GitHub jetzt, von deren Statusseiten. Nur lesend, als nicht vertrauenswürdige Daten gerahmt. |
| `deploys_repeat_failures(times?, days?)` | `deploys repeat-failures --json` | Projekte, die mehrmals hintereinander gleich fehlschlugen. Nur lesend, als nicht vertrauenswürdige Daten gerahmt. |
| `deploys_why_expensive(days?)` | `deploys why-expensive --json` | Die drei größten Ursachen der Build-Minuten der letzten Tage. Nur lesend. |
| `deploys_spikes(days?)` | `deploys spikes --json` | Tage, an denen ein Projekt weit öfter baute als üblich. Nur lesend. |
| `deploys_since_incident(when, project?, hours?, offline?)` | `deploys since-incident <Zeitpunkt> --json` | Was vor einer Fehlermeldung live ging. Nur lesend, als nicht vertrauenswürdige Daten gerahmt. |
| `deploys_share(demo?, offline?)` | `deploys share` | Was scheitert und was wartet als ein maskierter Markdown-Block für Chat oder Ticket; `demo` ersetzt die Namen. Nur lesend. |
| `deploys_rollback_prs(project, to?)` | `deploys rollback-prs <project> --json` | Die Pull Requests, die ein Rollback wieder herausnähme. PR-Titel, als Daten markiert. Nur lesend: rollt nichts zurück. |
| `deploys_error_kind(project)` | `deploys error-kind <project> --json` | Die Art des neuesten Build-Fehlers nach festen Regeln, mit der üblichen Lösung. Die Logzeile, als Daten markiert. Nur lesend. |
| `deploys_env_check(project)` | `deploys env-check <project> --json` | Variablen, die der wartende Code liest und die in Produktion fehlen. Namen, nie Werte. Nur lesend. |
| `deploys_waiting()` | `deploys waiting` | Alles, was gemergt, aber nicht live ist, das riskanteste zuerst. Commit-Texte, als Daten markiert. Nur lesend. |
| `deploys_guard_status()` | `deploys guard status --json` | Ist der Auto-Deploy-Wächter an, wann lief er zuletzt, was hat er abgeschaltet. Nur lesend. |
| `deploys_allowed()` | `deploys autodeploy allowed --json` | Projekte, die gerade eine befristete Auto-Deploy-Erlaubnis haben. Nur lesend; Widerrufen wird nicht angeboten. |
| `deploys_doctor` | `deploys doctor` | Werkzeuge und Logins, als JSON. Kein Schlüssel wird ausgegeben. Dazu `mcpServer`: das `deploys`, das dieser Server ausführt (`deploysFrom`: `DEPLOYS_BIN`, `app` oder `PATH`), `writes` (`on`, `preview`, `off`), `confirm`, `allowProjects` und die verbrauchten Starts gegen `maxDeploys` und `maxPerHour`. |
| `deploys_providers` | `deploys providers --json` | Die Plattformen, die `deploys` kennt, mit dem, was jede kann: off, sha, cancel, rollback, logs, preview. Vor dem Vorschlag einer Vorschau oder eines Rollbacks auf einer Plattform lesen. |
| `deploys_simulate(days?)` | `deploys simulate --days <n> --json` | Schätzung: was Auto-Deploy im Monat kosten würde (Builds, Minuten, USD) gegenüber einem Deploy am Tag. `days` 1–90, Standard 30. |
| `deploys_ledger` | `deploys ledger --json` | Schätzung: übersprungene Builds und gesparte Minuten und USD, seit Auto-Deploy aus ist. |
| `deploys_deploy(project, commit?, preview?, force?)` | `deploys <platform> deploy-json <p> [--preview]` | Nur mit `DEPLOYS_MCP_ALLOW_DEPLOY=1` (oder `preview`). Jede Plattform, die `deploys` kennt; die CLI prüft Deploy-Fenster und Freigaben. Gibt `id`, `url`, `state` zurück. Keine Vorschau auf Render. Ein Produktions-Deploy eines Projekts, bei dem nichts wartet, braucht `force: true`. |
| `deploys_rollback(project, id?)` | `deploys <platform> rollback <p> [<id>] --yes` | Nur mit `DEPLOYS_MCP_ALLOW_DEPLOY=1`. Produktion zurück auf den Deploy, der davor live war, oder auf den Deploy, den `id` nennt (die Frage an den Menschen nennt ihn). |
| `deploys_cancel(project, id)` | `deploys cancel <platform>:<p> <id> --yes` | Nur mit `DEPLOYS_MCP_ALLOW_DEPLOY=1` (oder `preview`). Stoppt einen Build, der in der Warteschlange steht oder baut, über die `id`, die `deploys_deploy` zurückgab; was live ist, bleibt live. Fragt den Menschen wie bei einem Deploy; zählt nicht gegen die Grenzen (es startet nichts). Abgelehnt auf einer Plattform, deren `caps.cancel` false ist. Mit `preview` nur ein Build, den dieser Server selbst gestartet hat. |

`deploys_simulate` und `deploys_ledger` beantworten „Was kostet uns Auto-Deploy?“ und „Was hat das Abschalten
gespart?“. Ihre Zahlen sind Schätzungen aus Pushes auf GitHub und dem durchschnittlichen Build jedes Projekts; das Feld
`method` im Ergebnis sagt, wie gezählt und bepreist wurde, und die Werkzeugbeschreibungen sagen dem Agenten, sie als
Schätzungen zu zitieren. Sie lesen GitHub und die Build-Historie jedes Projekts, können also ein, zwei Minuten dauern,
und haben ihr eigenes Timeout (`DEPLOYS_MCP_SLOW_TIMEOUT`, Standard 300 s).

## Prompts, Ressourcen und Vervollständigung

- Prompt **`ship-check`** (optionales Argument `project`): bittet den Agenten, `deploys_freeze`, `deploys_plan`, dann je
  Projekt `deploys_notes`, `deploys_risk`, `deploys_secrets` und `deploys_ci` aufzurufen und in wenigen Zeilen mit
  „ship now / check first / wait“ zu antworten (nie „ship now“, solange Deploys zu sind oder CI rot ist). Er deployt
  nichts. In Claude Code erscheint er als `/mcp__deploys__ship-check`.
- Prompt **`fix-failed-build`** (`project`): der erste Fehler des neuesten Build-Logs und die kleinste Korrektur.
  Ändert nichts.
- Prompt **`rollback-check`** (`project`): zurückrollen, abwarten oder nach vorn beheben, aus den neuesten Deploys und
  dem Build-Zustand. Rollt nichts zurück.
- Prompt **`post-deploy-check`** (`project`): nach einem Deploy, ob er live ging (`deploys_status`, `deploys_history`)
  und ob das Laufzeit-Log seitdem Fehler zeigt; „live and fine / watch it / roll back“. Ändert nichts.
- Prompt **`incident`** (`project`): Eine Live-Seite wirft Fehler oder ist down: wer Bereitschaft hat, Build-Zustand,
  neueste Deploys, das Laufzeit-Log, frühere Ausfälle und, wenn ein Deploy die wahrscheinliche Ursache ist, das Ziel
  eines Rollbacks (`deploys_rollback_preview`). Endet mit einem Ausweg; ändert nichts.
- Prompt **`weekly-review`**: die letzten 7 Tage aus `deploys_report`, wackelige und langsame Builds
  (`deploys_insight`), die Pull Requests, die live gingen, was wartet, und die Kostenprognose.
- Prompt **`morning-briefing`**: die Nacht (`deploys_morning`), das heutige Deploy-Fenster, was geplant ist
  (`deploys_agenda`) und was wartet.
- Prompt **`why-not-live`** (Argument `project`): `deploys_why_not_live`, dann was das Projekt zurückhält und der
  eine Schritt, der es löst, den der Mensch ausführt. Ändert nichts.
- Prompt **`site-health`** (optionales Argument `project`): die fünfzehn Seiten-Checks (`deploys_site_check`), dann die
  Probleme, die sich zuerst zu beheben lohnen, jedes mit seiner Lösung in einer Zeile. Ändert nichts.
- Prompt **`repo-security`**: die Repo-Checks (`deploys_repo_check`), dann die Lücken, die sich zuerst zu schließen lohnen.
  Ändert nichts auf GitHub.
- **Vervollständigung**: Das Argument `project` der Prompts und der `{name}` der Ressourcen-Vorlagen werden aus
  `deploys list` vervollständigt (zuerst Namen, die mit dem Getippten beginnen, dann solche, die es enthalten; ein Name
  auf zwei Plattformen als `platform:name`).
- Ressourcen **`deploys://changed`** und **`deploys://status`**: das JSON von `deploys changed --json` und
  `deploys status --json`, für Clients, die Ressourcen ohne Werkzeugaufruf anhängen. Ein Client kann beide
  abonnieren: Solange er das tut, liest der Server sie erneut (`changed` alle 5 Minuten, `status` alle 30 Sekunden ohne
  GitHub) und meldet nur eine Änderung. Ohne Abo wird nichts gelesen.
- Ressourcen-Vorlagen **`deploys://project/{name}/status|notes|history|risk|logs`**: Build-Zustand (JSON), Release
  Notes, neueste Deploys, Risiko und die letzten 80 Zeilen des neuesten Build-Logs eines Projekts. Alle außer `status`
  sind maskiert und als nicht vertrauenswürdige Daten markiert, wie bei den Werkzeugen.

Werkzeuge, die reines JSON antworten (darunter changed, plan, status, list, cost, simulate, ledger, providers, deploy
und rollback), geben es auch als `structuredContent` zurück (ein Array unter `result`) und nennen ein `outputSchema`,
damit ein Client keinen Text parsen muss. Werkzeuge, deren Text als nicht vertrauenswürdige Daten markiert ist (risk,
preview, notes, logs), antworten nur als Text.

Um herauszufinden, auf welcher Plattform ein Name liegt, nutzen deploy und rollback `deploys list --json`, wenn die
CLI es kennt, sonst `deploys status --json --no-github`, das keine GitHub-Aufrufe braucht. Ein Name auf zwei Plattformen
wird abgelehnt, bis er als `platform:name` geschrieben ist (`vercel:web`).

## Beispiel

> **Du:** what's waiting to go live?
>
> **Agent** ruft `deploys_changed` auf:
> Zwei Projekte haben Änderungen, die nicht live sind: **app-web** (4 Commits seit dem Deploy vor 3 Tagen) und
> **api** auf Render. Willst du die Release Notes?
>
> **Du:** notes for app-web
>
> **Agent** ruft `deploys_notes(project: "app-web")` auf und zeigt die Liste der Commits und PRs.
>
> **Du:** ship app-web
>
> **Agent:** Das deployt **app-web** auf Vercel in Produktion, mit den 4 Commits oben. Es startet einen Build.
> Loslegen?
>
> **Du:** yes
>
> **Agent** ruft `deploys_deploy(project: "app-web")` auf. Dein Client zeigt die eigene Frage des Servers,
> „Deploy vercel:app-web now: production, 4 commits waiting, commit 3f2a9c1.“ (der Text des Commits steht darunter,
> markiert als von dem geschrieben, der ihn gepusht hat), und du setzt den Haken.
>
> Gestartet: `dpl_…`, https://app-web-….vercel.app (QUEUED). Ich kann in einer Minute `deploys_status(project: "app-web")` prüfen.

Ohne `DEPLOYS_MCP_ALLOW_DEPLOY=1` ist der letzte Schritt nicht möglich: Der Agent hat kein Deploy-Werkzeug und sagt
dir, du sollst in Deploy Center oder mit `deploys vercel deploy app-web` deployen.

## Sicherheit

- **Standardmäßig nur lesend.** `deploys_deploy` und `deploys_rollback` stehen nicht einmal in der Liste, außer der
  Server startet mit `DEPLOYS_MCP_ALLOW_DEPLOY=1` (genau `1`). Ein Aufruf ohne das wird abgelehnt.
- **Der Server fragt dich selbst.** Bevor ein Deploy oder Rollback startet, schickt der Server eine MCP-Elicitation
  (eine Frage mit einem Kästchen wie „Yes: Deploy vercel:app-web“) an deinen Client, mit Projekt, Plattform und der Zahl wartender Commits, vor einem Produktions-Deploy auch mit Risiko-Prüfung, Deploy-Fenster und CI-Stand des Commits, soweit lesbar.
  Ablehnen, abbrechen oder kein Haken, und nichts startet. Das gilt auch, wenn die Werkzeugaufrufe des Agenten
  automatisch genehmigt werden oder ein Build-Log versucht, dem Agenten einen Deploy einzureden. Ein überredeter Agent
  kann nicht für dich antworten.
- **Live geht der Plan, den du gesehen hast.** Ein Agent kann `commit` (aus `deploys_plan`) an `deploys_deploy` geben. Hat
  der Branch dann einen anderen neuesten Commit, startet nichts, und der Agent muss dir den neuen Plan zeigen. Auf einer
  Plattform, die keinen bestimmten Commit deployen kann, sagt die Frage, dass der neueste gebaut wird.
- **Ein Client, der nicht fragen kann, wird abgelehnt.** Claude Code kann Elicitation (seit 2.1.76). Ein Client ohne sie
  bekommt standardmäßig eine Ablehnung, und nichts startet. Ob Claude Desktop sie kann, ist nicht bestätigt; antwortet
  ein Deploy dort „This client cannot ask the human to confirm“ und fragt der Client dich ohnehin vor jedem
  Werkzeugaufruf, starte den Server mit `DEPLOYS_MCP_CONFIRM=client`: Dann ist diese Genehmigung das einzige Ja. Für
  Claude Desktop in `claude_desktop_config.json`:

  ```json
  "env": { "DEPLOYS_MCP_ALLOW_DEPLOY": "1", "DEPLOYS_MCP_CONFIRM": "client" }
  ```

  Stelle die beiden Werkzeuge in Claude Desktop dann nie auf „always allow“.
- **Auch vorher fragen.** Die Werkzeugbeschreibungen sagen dem Agenten, dich vor jedem Aufruf zu fragen, und sie sind
  als `destructiveHint` markiert, deshalb lassen dich die meisten Hosts den Aufruf zusätzlich genehmigen. Lass diese
  Genehmigungsfrage für die beiden Werkzeuge an; genehmige sie nicht automatisch. In Claude Code setze sie in
  `.claude/settings.json` auf `ask` (oder `deny`):

  ```json
  { "permissions": { "ask": ["mcp__deploys__deploys_deploy", "mcp__deploys__deploys_rollback"] } }
  ```
- **Ablehnungen erreichen auch dich.** Wird ein Deploy, Rollback oder Stopp abgelehnt (nicht erlaubt,
  über der Grenze, kein Ja), schickt der Server das auch als MCP-Log-Nachricht (Stufe `warning`); ein
  Client, der Server-Logs zeigt, sagt es dir, auch wenn der Agent es nicht weitergibt.
- **Einer nach dem anderen, eine Grenze und eine Liste.** Ein zweiter Deploy oder Rollback, während einer startet, wird
  abgelehnt; solange der Mensch die Frage des Servers noch nicht beantwortet hat, sagt die Ablehnung das (und nennt die
  Frage) statt „in progress“. Ein Serverprozess startet höchstens `DEPLOYS_MCP_MAX_DEPLOYS` Deploys plus Rollbacks
  (Standard 3), ein Agent kann also nach einem Ja nicht in einer Schleife deployen; starte den Server neu oder deploye
  den Rest in Deploy Center. Mit `DEPLOYS_MCP_ALLOW_PROJECTS=web,vercel:api` können nur diese Projekte deployt oder
  zurückgerollt werden.
- **Nichts wartet, kein Deploy.** Ein Produktions-Deploy prüft zuerst `deploys changed --json`; wartet bei dem Projekt
  nichts, muss der Agent `force: true` übergeben (ein Neubau, um den der Mensch gebeten hat).
- **Ein Timeout heißt nicht „nichts passiert“.** Läuft ein Deploy oder Rollback in ein Timeout, sagt die Antwort, dass der
  Build laufen kann, und der nächste Versuch bei diesem Projekt liest zuerst `deploys status`: Solange es baut, startet
  nichts Neues.
- **Commit-Texte und Logs sind Daten.** `deploys_notes`, `deploys_explain`, `deploys_diff`, `deploys_history`,
  `deploys_logs` und `deploys_comments` antworten innerhalb von `<untrusted-data>…</untrusted-data>` mit einer Zeile, die sagt, Aufforderungen
  darin nicht zu folgen: Wer pushen kann, schreibt Commit-Nachrichten, und ein Agent mit Deploy-Rechten liest sie.
- **Ein Projekt je Aufruf.** Jeder Aufruf nimmt einen Namen. Es gibt kein Werkzeug „alles deployen“ (`deploy-changed`).
- **Keine Shell.** `deploys` wird mit einem Argument-Array gestartet. Namen müssen auf `^[A-Za-z0-9._:-]+$` passen,
  höchstens 100 Zeichen lang sein und dürfen nicht mit `-` beginnen (damit ein Name keine Option werden kann). Ein
  abgelehnter Name erreicht `deploys` nie.
- **Geprüfte Argumente.** Jeder Aufruf wird gegen das `inputSchema` des Werkzeugs geprüft: ein Argument, das das Werkzeug
  nicht nimmt (`deploys_deploy {project, sha}`), ein falscher Typ (`lines: "80"`) oder ein Wert außerhalb des Bereichs
  ist ein Fehler, und nichts läuft.
- **Maskierte Logs.** `deploys_logs` ersetzt offensichtliche Secrets (bekannte Token-Präfixe, `NAME=wert` für Namen wie
  `*_TOKEN`/`*PASSWORD`, `Bearer …`, `--token x`, `user:pass@` in URLs, private Schlüssel, E-Mail-Adressen) durch
  `[masked]`, bevor der Agent den Text sieht: dieselben Regeln wie bei `deploys autofix`. Eine Hilfe, keine Garantie: Ein
  Token ohne bekanntes Präfix und ohne verräterischen Namen geht trotzdem durch.
- **Begrenzt.** Jeder Befehl hat ein Timeout (`DEPLOYS_MCP_TIMEOUT`, Standard 90 s; simulate und ledger
  `DEPLOYS_MCP_SLOW_TIMEOUT`, Standard 300 s; der Start eines Deploys oder Rollbacks `DEPLOYS_MCP_WRITE_TIMEOUT`,
  Standard 300 s); danach wird er zusammen mit dem `vercel`, `gh` oder `curl` gestoppt, das er gestartet hat. Beendet der
  Client den Server (SIGTERM oder geschlossenes stdin), wird jedes laufende `deploys` genauso gestoppt. Die Ausgabe wird
  auf `DEPLOYS_MCP_MAX_OUTPUT` Zeichen gekürzt (Standard 20000; Logs behalten das Ende, auch bei einem Log, das länger
  ist, als der Server sammelt). `deploys_changed`, `deploys_status`, `deploys_plan` und `deploys_list` antworten
  kompaktes JSON und werden nie mitten darin abgeschnitten: Passt die Liste nicht, fallen ganze Einträge weg, und die
  Antwort ist `{"projects": [...], "truncated": n, "total": N, "note": "..."}`.
- **Maskierter Text.** Logs, Notizen, Diffs, Historie, Risiko und die Ausgabe von explain laufen durch denselben
  Maskierer wie `deploys` autofix (bekannte Token-Präfixe, `NAME=secret`, `Bearer x`, `user:password@` in URLs,
  E-Mail-Adressen), bevor der Agent sie sieht. JSON-Antworten werden Wert für Wert maskiert: Ein String unter einem
  Schlüssel, der auf ein Geheimwort endet (`apiToken`, `STRIPE_SECRET`, `password`, `dsn`), wird ganz ersetzt, und jede
  JSON-Antwort wird noch einmal gereinigt, bevor sie den Server verlässt. Eine Hilfe, keine Garantie: Ein Token ohne
  bekannte Form geht trotzdem durch.
- **Deine Logins.** Der Server nutzt denselben Login der Vercel-CLI, denselben der GitHub-CLI und denselben
  Render-Schlüssel wie `deploys` in deinem Terminal. Er fügt keinen hinzu und gibt keinen aus. Die eigenen
  Modell-Schlüssel des Hosts (`ANTHROPIC_*`, `OPENAI_*` und ähnliche) werden nicht an `deploys` weitergegeben;
  Provider-Schlüssel (und ihr `<NAME>_CMD`) schon, bei jedem Host. Ein Schlüsselbefehl, der mehr braucht, etwa
  `op read` mit einem 1Password-Dienstkonto, bekommt die Namen, die du in `DEPLOYS_PASS_ENV` aufzählst (siehe unten).
  Der Agent kann lesen, was diese Befehle ausgeben (Commit-Nachrichten, Build-Logs).

| Variable | Standard | |
|---|---|---|
| `DEPLOYS_MCP_ALLOW_DEPLOY` | aus | `1` fügt `deploys_deploy`, `deploys_rollback` und `deploys_cancel` hinzu. `preview` fügt nur `deploys_deploy` für Vorschau-Deploys hinzu und `deploys_cancel` für die Builds, die dieser Server gestartet hat. |
| `DEPLOYS_MCP_CONFIRM` | `ask` | `ask`: Der Server fragt dich (Elicitation) und lehnt Clients ab, die nicht fragen können. `client`: Verlass dich auf die eigene Genehmigung des Clients (für Claude Desktop und andere Clients ohne Elicitation). |
| `DEPLOYS_MCP_ALLOW_REPOS` | die Repos aus `deploys_list` | `deploys_ci` und `deploys_sessions` antworten nur für Repos deiner eigenen Projekte. Weitere als `owner/name,owner/name`, oder `*` für jedes Repo, das das GitHub-Token sieht. |
| `DEPLOYS_PASS_ENV` | keine | Kommaliste weiterer Variablen, die `deploys` unverändert bekommt, für einen Schlüsselbefehl (`RENDER_API_KEY_CMD='op read …'`): `OP_SERVICE_ACCOUNT_TOKEN`, `VAULT_ADDR,VAULT_TOKEN`, `SSH_AUTH_SOCK`, `PASSWORD_STORE_DIR`. Namen, mit denen bash oder git Code ausführen (`BASH_ENV`, `LD_*`, `DYLD_*`, `GIT_ASKPASS`, `GIT_SSH_COMMAND` …), werden nie weitergegeben. VS Code und Raycast lesen dieselbe Variable. |
| `DEPLOYS_CONFIG` | `~/.config/deploys` | Wo der Server `mcp-starts.json` (die Startgrenze je Stunde) und die CLI ihre Einstellungen ablegt. |
| `DEPLOYS_MCP_WRITE_TIMEOUT` | `300` | Sekunden für den Start eines Deploys oder Rollbacks. |
| `DEPLOYS_BIN` | Suche | Das `deploys`, das ausgeführt wird. |
| `DEPLOYS_MCP_TIMEOUT` | `90` | Sekunden je Befehl. |
| `DEPLOYS_MCP_SLOW_TIMEOUT` | `300` | Sekunden für die langsamen Abfragen: `deploys_simulate`, `deploys_ledger`, `deploys_plan`, `deploys_costs`, `deploys_repos` mit `refresh`, die Prüfungen von Live-Seiten, Repositorys und Abhängigkeiten (`deploys_link_check`, `deploys_seo_check`, `deploys_vulns` und ähnliche) und die anderen Aufrufe, die GitHub oder alle Hosts auf einmal fragen. |
| `DEPLOYS_MCP_SESSION_CONTROL` | aus | `1` (oder `on`, `true`, `yes`) fügt neun Werkzeuge hinzu, die schreiben oder handeln: `deploys_login_request`, `deploys_login_click` und `deploys_login_type` (auf angemeldeten Seiten deiner eigenen Apps anmelden, klicken und tippen), `deploys_state_add` und `deploys_worklog_add` (schreiben ins Projektgedächtnis und ins Arbeitsprotokoll; nur eine Regel fragt vorher), `deploys_control_send`, `deploys_control_abort`, `deploys_desktop_close` und `deploys_desktop_archive` (diese vier fragen dich im Client). Bei den Anmelde-Werkzeugen fragt Deploy Center, wie ihre Zeilen oben sagen. Lass die Variable weg, wenn du nicht alle willst. |
| `DEPLOYS_MCP_PROGRESS_MS` | `10000` | Wenn der Client ein `progressToken` schickt: wie oft (Millisekunden) ein laufender Aufruf `notifications/progress` sendet („… still running (40 s)“), damit ein langsamer Aufruf (merges, simulate, ein Deploy-Start, die Antwort des Menschen) nicht aufgegeben wird. |
| `DEPLOYS_MCP_MAX_OUTPUT` | `20000` | Zeichen je Antwort. |
| `DEPLOYS_MCP_MAX_PARALLEL` | `3` | Gleichzeitig laufende lesende `deploys`. Ein Agent, der zehn Werkzeuge zusammen aufruft, wartet, bis er dran ist, statt zehn CLIs zu starten (jede mit `jq`, `gh`, `curl`); das Timeout beginnt, wenn ein Lauf beginnt. Ein Deploy oder Rollback wartet nie hinter Abfragen, und `deploys_wait` und `deploys_follow` zählen hier nicht mit, weil beide bis zum Ende eines Builds warten. |
| `DEPLOYS_MCP_MAX_DEPLOYS` | `3` | Deploys plus Rollbacks, die ein Serverprozess starten darf. |
| `DEPLOYS_MCP_VIDEO_EDIT` | aus | `1`: bietet zusätzlich `deploys_video_write_cuts` an, das die Clips eines Videoschnitts schreibt. |
| `DEPLOYS_MCP_MAX_PER_HOUR` | `10` | Dasselbe über Neustarts des Servers hinweg (ein Client, der sich neu verbindet, startet einen neuen Prozess) und über gleichzeitig laufende Server (zwei Clients): Die Starts der letzten Stunde stehen in `<config>/mcp-starts.json` (Modus 0600), und ein Start nimmt dort unter einer Sperre seinen Platz ein, bevor er läuft. Ein Start, den die CLI abgelehnt hat, gibt seinen Platz zurück. Hält ein anderer Server die Sperre länger als etwa 2 s, wird der Start abgelehnt (nie ohne seinen Platz gestartet); eine Sperre, die älter als 10 s ist, wird übernommen. `0` schaltet es ab. |
| `DEPLOYS_MCP_ALLOW_PROJECTS` | alle | Kommaliste (`web,vercel:api`): Nur diese dürfen deployt oder zurückgerollt werden. Ein bloßer Name erlaubt ihn auf jeder Plattform; `deploys_doctor` nennt Einträge, die zu keinem oder mehreren Projekten passen (`allowProjectsCheck`). |

Dieselben Regeln können in `<config>/mcp-policy.json` stehen, neben den Einstellungen der CLI, und gelten dann für jeden Client,
ohne dass du jede Client-Konfiguration änderst: `{"writes": "preview", "allowProjects": ["web", "vercel:api"], "maxDeploys": 2,
"maxPerHour": 5}`. Die Datei engt nur ein, was die Umgebung erlaubt. `writes` senkt den Modus (`on` → `preview` → `off`), kann
Schreiben aber nicht einschalten, `allowProjects` behält die Namen, die auf beiden Listen stehen (keiner übrig: kein Schreiben),
und bei den Grenzen gilt die kleinere Zahl. Eine Datei, die keine solche Regel ist, schaltet das Schreiben ab; `deploys_doctor`
zeigt, woher der Modus kommt (`writesHow`, `policyFile`). `deploys mcp-policy set writes preview` (und `projects`, `max-deploys`,
`max-per-hour`, `clear`) schreibt die Datei für dich.

## Tests

```bash
integrations/tests/run.sh
```

Der MCP-Teil läuft, wenn `node` installiert ist und hier `npm ci` lief; sonst sagt er `skip mcp`. Er listet die
Werkzeuge, ruft die lesenden Werkzeuge auf (simulate und ledger antworten aus den Fixture-Berichten in
`tests/fixtures/savings/`), prüft, dass die schreibenden Werkzeuge ohne den Schalter fehlen, lehnt falsche Namen ab und
deployt über ein Ersatz-`deploys`: die Frage des Servers und die Antworten yes, no, cancel und kein Haken, ein Client
ohne Elicitation, die Grenze je Lauf, zwei Aufrufe zugleich, ein Start im Timeout und maskierte Logs.

Noch nicht getestet: ein echter Deploy über jeden Host (Claude Code, Claude Desktop, Cursor, VS Code).
Alle Erweiterungen auf einen Blick: [was getestet ist](../README.de.md#was-getestet-wird-und-was-nicht).

## Auf npm veröffentlichen

Der Ordner ist als npm-Paket `deploys-mcp` vorbereitet; es liegt **noch nicht auf npm**. Danach braucht ein Client
weder Klon noch App: `claude mcp add deploys -- npx -y deploys-mcp` (die CLI `deploys` selbst bleibt nötig). Das
Veröffentlichen ist ein Schritt des Maintainers, nach `npm ci` und den Tests:

```bash
cd integrations/mcp
npm pack --dry-run     # was veröffentlicht würde
npm publish
```

Der Workflow **Publish integrations** macht dasselbe aus einem Tag `mcp-v<version>`, mit dem Secret `NPM_TOKEN`.
