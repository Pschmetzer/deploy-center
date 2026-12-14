# Ideen, Runde 62

`issue-report`, `host-compare`, `env-age`, `whatsnew`, `repo-match`, `meta-check`, `image-check`, `health-paths` und
`error-kind` (Stand nach Runde 61). Geprüft und in Ordnung: `dns-check` ohne Antwort (kein vorzeitiges Ende),
`mcp-policy`, `tls-check`, Exit 2 bei falschem Aufruf, gültiges `--json`. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|L] lib/x-health-paths.sh — fand nie einen Endpunkt: curls `-w` kennt kein `\x1f`, die Felder kamen als ein Feld an, jeder Pfad hieß „HTTP 0“; `--save` speicherte nie etwas (der Test hatte ein curl, das das Byte selbst schrieb) → das Byte selbst wird übergeben; neuer Test mit echtem curl gegen einen lokalen Server. Status: PR.
- [Bug|L] lib/x-meta-check.sh, lib/x-image-check.sh — eine Startseite über 800 KB beendete den Befehl still mit Exit 141 (wie Runde 60: `tr | head -c` unter `pipefail`), auch mit `--exit-zero` → `head` zuerst. Status: PR.
- [Bug|M] lib/x-error-kind.sh — in einem großen Log (über 64 KB) mit dem Fehler oben hieß es „No known kind“: `grep -m 1` beendete `printf` mit SIGPIPE → grep liest aus einem Here-String. Status: PR.
- [Bug|M] lib/x-env-age.sh — ein Name, der kein Projekt ist, oder eine Liste, die sich nicht lesen ließ, hieß „No environment variable is older than 180 days“, Exit 0 → Fehler mit dem Namen. Status: PR.
- [Bug|S] lib/x-issue-report.sh — eine abgeschnittene letzte Journal-Zeile (Absturz, volle Platte) versteckte alle anderen („- none“) → nur sie fällt weg. Status: PR.
- [Bug|S] lib/x-host-compare.sh — `DEPLOYS_VERCEL_USD_PER_MIN=abc` gab einen rohen jq-Fehler und „Could not read the journal“ → die Variable wird übergangen. Status: PR.
- [Bug|S] lib/x-whatsnew.sh — ein wörtliches `\n` im CHANGELOG (etwa in `printf "a\n"`) wurde zum Zeilenumbruch → ein Trennbyte, das in Text nicht vorkommt. Status: PR.
- [UX|S] lib/x-repo-match.sh — ein ungültiger Projektname war Exit 1 statt 2 (falscher Aufruf). Status: PR.
