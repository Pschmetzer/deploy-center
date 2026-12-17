# Ideen, Runde 71

Die Integrationen, die Runde 58 nicht ansah: Alfred, SwiftBar, rofi, fzf, gh-Erweiterung, Neovim, Emacs, notify,
Prompt/Waybar, Statusseite, Badge, Digest, Action, Hooks, Docker, vercel-shim, Agent-Regeln, ide. Geprüft und in
Ordnung: jede Action-Eingabe erreicht `run:` über `env:`; `lib/post.sh` gibt URL und Token über stdin an curl; Docker
läuft als `node` und nimmt Schlüssel erst zur Laufzeit; der Scheduler lehnt `--yes` und schreibende Befehle ab;
fzf, rofi, Neovim und Emacs fragen vor einem Start, mit Nein als Vorgabe. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] integrations/agent-rules, integrations/gh-extension, docs/SECURITY-MODEL — die Regeln versprachen einem KI-Agenten „ohne `--yes` zeigt `deploys` nur, was es tun würde“; `deploys deploy`, `rollback` und `cancel` handeln aber sofort (`--yes` ist dort ohne Wirkung). Ein Agent, der „nur schauen“ will, hätte deployt → die Texte sagen, was gilt, und nennen `--dry-run`. Status: PR.
- [Idee|L] deploys — `deploy`, `rollback` und `cancel` ohne `--yes` verweigern, wenn kein Terminal fragt (die App und die Integrationen geben `--yes` nach ihrer eigenen Rückfrage). Ändert jedes Skript, das heute `deploys deploy web` ruft: eine Entscheidung für den Nutzer. Status: offen.
- [Bug|L] integrations/swiftbar, prompt (Waybar, genmon, Prometheus, SketchyBar), fzf, rofi, neovim, emacs, badge, statuspage — „fehlgeschlagen“ hieß nur `error|fail` im rohen Zustand: Railway/Northflank `CRASHED`, Koyeb `UNHEALTHY`/`DEGRADED`, Firebase `ABANDONED`, Netlify `rejected` zeigten „live“ oder ein grünes „up to date“ → die Phase der CLI entscheidet, sonst ein Muster mit diesen Wörtern. Status: PR.
- [Bug|M] integrations/swiftbar, prompt, fzf, alfred — eine leere Liste mit Exit 1 (kein Host lesbar, ein Token abgelaufen) hieß „Everything is live“ → „Could not read the projects“. Status: PR.
- [Bug|M] integrations/digest/examples/approve-deploy.yml — der Weg über das Label deployte nie: die Action verweigert `deploy: true` unter `issues`, ohne `allow-untrusted-event` → nur für dieses Ereignis erlaubt, das der Workflow selbst prüft (`DEPLOYS_APPROVERS`, keine Bots, Titel, unveränderter Kommentar). Status: PR.
- [Bug|M] integrations/digest/examples/approve-deploy.yml — ein verweigerter oder gescheiterter Deploy-Schritt hieß im Bericht und im Issue „Nothing to deploy“ (die Ausgaben sind dann `0`) → der Ausgang des Schritts zählt. Status: PR.
- [Bug|M] integrations/neovim, integrations/emacs — ein Start, der nach 300 s abgebrochen wurde, hieß „did not start“ → „keine Antwort, vielleicht gestartet; erst nachsehen“. Status: PR.
- [Bug|S] integrations/digest/examples/approve-deploy.yml — ein Name auf zwei Plattformen, beide freigegeben, wurde verweigert → nur, wenn nicht alle freigegeben sind. Status: PR.
- [Bug|S] integrations/rofi — das Log öffnete über eine Shell-Zeichenkette mit `printf %q` (`$'…'` versteht dash nicht) → Binary und Projekt als Argumente von `sh`. Status: PR.
- [Tweak|S] integrations/prompt — der Cache behält seine Zahlen, wenn später jedes Lesen scheitert; nichts zeigt sein Alter → die Tooltips von Waybar und genmon nennen es ab dem Dreifachen der TTL. Status: PR.
