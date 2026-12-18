# Ideen, Runde 70

Eine Suche in den Providern (`providers/*.sh`), über die Pipe-Frage der Runde 67 hinaus. Geprüft und in Ordnung:
die Seitenabfragen (Render, Vercel, Netlify, Cloudflare, DigitalOcean, Heroku, Koyeb, Deno, Firebase, Railway;
Northflank endet nach 20 Seiten mit einem Fehler), Zeiten (UTC, Bruchteile, ms und s), BSD/GNU (kein `date -d`,
`sed -i`, `grep -P`, `stat -c`, `base64 -w`), Schlüssel (`security -i` über stdin, curl über `-K -`).
Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] providers/digitalocean.sh, providers/netlify.sh — die ganze App (ihr Spec kann Klartext-Umgebungswerte tragen) ging jq als Argument (`--argjson`), sichtbar für `ps`; ebenso die PUT-Bodies beim Aus- und Einschalten und die Netlify-Site → über stdin. curl bekam den Body schon immer über eine private Datei. Status: PR.
- [Bug|L] providers/heroku.sh — nach einem Rollback („Rollback to v5“, ohne eigenen Commit) zeigte `lastSha` den Deploy, von dem zurückgerollt wurde; `changed` sagte „up to date“, obwohl der kaputte Commit noch Kopf war → vom aktuellen Release aus, ein Rollback wird bis zu seinem Ziel verfolgt (unbekannt, wenn das Ziel außerhalb der gelesenen 10 liegt). Status: PR.
- [Bug|M] providers/hook.sh `hook remove` — ein kaputtes `hook-state.json` wurde mit nichts überschrieben, der Lock blieb liegen, und die Datei mit der geheimen URL blieb auf der Platte → die URL geht zuerst, der kaputte Zustand wird als `.bak` beiseitegelegt und neu begonnen (wie `hook_record`), der Lock wird immer freigegeben. Status: PR.
- [Bug|M] providers/hook.sh — unter Linux endete `hook add`/`set-key`/`--status-url` bei einem Namen ohne DNS-Antwort still (getent Exit 2 unter pipefail); die Erklärung und `--allow-private` kamen nie → keine Antwort ist „nichts“, `hook_pin` erklärt es. Status: PR.
- [Bug|M] providers/render.sh — ein kaputtes `render-off-mode.json` stellte „After CI checks pass“ als „On Commit“ wieder her (Commits mit rotem CI gingen live) und löschte die Dateien → der Dienst bleibt aus, die Dateien bleiben, mit Hinweis; `--dry-run` nennt den Modus, der zurückkommt. Status: PR.
- [Bug|M] providers/ghpages.sh — ein kaputtes `ghpages.json` ließ alle Sites still verschwinden → klarer Fehler. Status: PR.
- [Tweak|S] providers (cloudflare, coolify, digitalocean, netlify, render, vercel) — „1 … projects/services/sites/apps could not be …“ → Plural. Status: PR.
- [Bug|S] providers/ghpages.sh — nach dem empfohlenen Rollback (ein älterer Lauf neu gestartet) bleibt der neuere, kaputte Lauf nach `created_at` vorn; `run_started_at`/`updated_at` wäre richtig, braucht aber Fixtures mit Neustarts. Status: offen.
- [Bug|S] providers/railway.sh — ist der neueste Deploy gescheitert, ist `lastSha` null statt des letzten erfolgreichen. Status: offen.
- [Bug|S] providers/amplify.sh — `state` war die Phase statt des rohen Status (jetzt der Status, PR); eine 7-stellige Job-Nummer außerhalb der 50 gelesenen gilt als Commit. Status: teils PR, Rest offen.
