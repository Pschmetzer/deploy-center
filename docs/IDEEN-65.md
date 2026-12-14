# Ideen, Runde 65

`vercel promote`, `render-job`, `setup`, `notfound-check`, `config import`, `prs-usage`, `updates`, `more`, `traffic` und
die Tabulatoren in sed (Stand nach Runde 64). Geprüft und in Ordnung: alles, was startet oder ändert (`ci-rerun`,
`vercel-budget --set`, `render-job`, `render-scale`, `promote`, `unpause`), braucht `--yes` oder ein „y“ im Terminal;
Exit 2 bei falschem Aufruf; nichts nutzt bash 4. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] deploys — `deploys vercel promote <p> <d> --yes` wurde immer abgewiesen: `provider_cmd` nahm `--yes` für `promote` weg, `vercel_cli_promote` fragte dann nach `--yes`; die Tests riefen die Funktion direkt → `promote` behält `--yes`; neuer Test über die CLI. Status: PR.
- [Bug|L] lib/x-more.sh, x-dns-check.sh, x-link-check.sh, x-runtimes.sh — `\t` in einer sed-Ersetzung: das sed von macOS schreibt dafür ein „t“; `deploys more` bekam eine Spalte statt drei, `runtimes` las `.nvmrc` nicht → der Tabulator selbst oder awk. In lib/diskarchive.sh und lib/perfmcp.sh (andere Sitzungen) steht dasselbe. Status: PR, die zwei offen.
- [Bug|M] lib/x-render-job.sh — `render-job api --dry-run --yes` startete einen bezahlten Job mit dem Befehl `--dry-run` → falscher Aufruf; ein Befehl mit „-“ vorn geht nach `--`. Status: PR.
- [Bug|M] lib/x-setup.sh — bei einem langen Journal hieß Schritt 5 „todo“, obwohl Deploys live gingen (`jq | grep -q` unter `pipefail`) → ein jq ohne Pipe. Status: PR.
- [Bug|M] lib/x-notfound-check.sh — eine 404-Seite über 64 KB bekam die Notiz „no link back“ (`head | grep -q`, SIGPIPE) → ohne Pipe. Status: PR.
- [Bug|M] lib/configio.sh — `config import` schrieb Teile, die kein Objekt sind (`"budget.json": null`), und brach damit `budget`, `rules` und `doctor`; ein gültiger Export auf einer Zeile über 4000 Zeichen galt als Schlüssel → nur Objekte; verglichen wird die Form, die `jq .` druckt. Status: PR.
- [Bug|S] lib/x-prsusage.sh — eine Verbrauchszeile, die sich nicht schreiben ließ (volle Platte), beendete die Konfliktlösung vor Claudes Antwort → übergangen; „in the last 1 days“ → Einzahl. Status: PR.
- [Bug|S] lib/x-updates.sh — ein App-Store-Name mit Klammern („Xcode (Beta)“) wurde falsch zerlegt. Status: PR.
- [UX|S] lib/x-traffic.sh — eine Projektseite, die sich nicht lesen ließ, hieß „has no live deploy“; das Datum war UTC → zwei Meldungen, Ortszeit. Status: PR.
- [Bug|S] lib/x-notfound-check.sh, lib/x-redirect-check.sh — „keine Antwort“ zählt nicht als Problem (Exit 0); das sagt `dns-check`. Status: offen (gewollt?).
- [Bug|S] lib/x-ci-rerun.sh — ohne `ref` gilt „main“; auf einem Repo mit `master` heißt es „No failed run“. Status: PR (Runde 66).
