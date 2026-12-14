# Ideen, Runde 53

Die offenen Punkte aus Runde 52 (Cloudflare, Deno, GitHub Pages, Northflank) und älteren Runden (headers-check,
`merges`) (Stand nach Runde 52). Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] providers/cloudflare.sh — `latest_deployment` kann ein Preview sein: ein fehlgeschlagenes Preview zeigte die Production-Zeile als „failed“, `watch`, Logs und Autofix folgten dem Preview → nur ein Production-Deploy zählt, sonst steht der Live-Deploy (`canonical_deployment`) dafür, ohne weiteren Abruf. Status: PR.
- [Bug|M] providers/deno.sh — nur die neuesten 20 Deploys: 20 Preview-Deploys in Folge verdeckten Production, `deploy` starb mit „only of other branches“ → dann einmal die neuesten 100 lesen (Liste, `latest`, `deploy`). Status: PR.
- [Bug|S] providers/ghpages.sh — fünf Läufe ohne Erfolg machten den Live-Commit unbekannt → dann einmal 30 Läufe lesen. Status: PR.
- [Bug|S] lib/x-headers-check.sh — „ 405“ irgendwo in den Headern (etwa `content-length: 4051`) löste einen zweiten Abruf aus → nur der Status der letzten Antwort zählt; ein Abbruch von curl ergibt leere Header statt eines Fehlers. Status: PR.
- [Bug|S] providers/northflank.sh — `lastSha` vom neuesten Build, auch einem fehlgeschlagenen; braucht eine größere Build-Seite, und die Fixtures hängen an `per_page=1`. `repo` ist null, `changed` also nicht betroffen. Status: offen.
- [Bug|M] lib/x-merges.sh — „heute“ ist der UTC-Tag; lokale Tage brauchen Suchbereiche mit Zone und einen neuen Cache-Schlüssel. Status: offen.
