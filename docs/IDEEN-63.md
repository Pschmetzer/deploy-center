# Ideen, Runde 63

`pr-lead`, `deps-drift`, `cookie-check`, `stale-previews`, `tips`, `mixed-content`, `redirect-check`, `cache-check`
(Stand nach Runde 62). Geprüft und in Ordnung: `redirect-check` zählt eine Domain ohne Antwort nicht als Problem
(das sagt `dns-check`); `cache-check` liest `cc_assets` über einen Here-String, ein SIGPIPE beendet dort nichts;
`pr-lead` zeigt UTC und sagt es. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] lib/x-pr-lead.sh — zwei Projekte gleichen Namens auf zwei Plattformen teilten sich die Journal-Zeilen: „live web (netlify)“ stand da, obwohl nur Vercel gebaut hatte → Plattform verglichen, als Name („Vercel“) wie als ID („vercel“). Status: PR.
- [Bug|M] lib/x-deps-drift.sh — ein Eintrag in `deps-cache.json` von falscher Form brach jeden Lauf mit einem jq-Fehler ab (Exit 5, bis `--refresh`) → er wird neu gefragt. Status: PR.
- [Bug|M] lib/x-cookie-check.sh — `XSRF-TOKEN` und `csrftoken` galten als schwache Session-Cookies (Exit 1); sie sind für Skripte gedacht → nicht mehr. Status: PR.
- [Bug|S] lib/x-tips.sh — der Tipp zu `deploys verify` kam immer wieder: seine Spur („verif“ im Journal) schreibt nichts → ein gespeicherter Health-Pfad oder ein „Check failed“ im Journal zählt. Status: PR.
- [Bug|S] lib/x-mixed-content.sh — `http://` in `alt`- oder `placeholder`-Text zählte als geladenes Bild → nur `src`, `srcset`, `href`, `data`, `poster`. Status: PR.
- [UX|S] lib/x-deps-drift.sh — mit `--package` auf einer Hauptversion stand trotzdem „Packages on more than one major version“ da → „Major versions across the repos“. Status: PR.
- [UX|S] lib/x-stale-previews.sh — „newer than 1 days“ → Einzahl. Status: PR.
