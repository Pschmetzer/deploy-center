# Ideen, Runde 48

Die Website-Prüfungen: `lib/x-link-check.sh`, `mixed-content`, `image-check`, `sitemap-check`, `meta-check`,
`headers-check`, `cache-check`, `tls-check`, `seo-check`, `security-txt`, `cookie-check`, `page-weight` (Stand nach
Runde 47). Alle lesen nur. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

- [Bug|M] link-check, mixed-content, image-check, sitemap-check, meta-check, seo-check — ein `grep -o` ohne Treffer (kein Sitemap, keine `<img>`, keine Tags, eine leere Antwort) beendete unter `pipefail` den ganzen Lauf mit Exit 1 und ohne Ausgabe; die Tests liefen mit `set +e` und sahen es nicht → `{ grep … || true; }`, neue Tests unter errexit. Status: PR.
- [Bug|S] headers-check — `Max-Age=` und `Frame-Ancestors` in anderer Schreibweise galten als fehlend (Note „weak“, Exit 1) → ohne Groß-/Kleinschreibung. Status: PR.
- [Bug|S] cache-check, compress-check — relative (`main.4f2a9c1b.js`) und protokoll-relative Bundles derselben Seite wurden nicht geprüft → auflösen wie page-weight. Status: PR.
- [Bug|S] meta-check — ein og:image mit `&amp;` wurde wörtlich geladen; „lädt nicht“ ohne Grund → entschlüsseln. Status: PR.
- [Bug|S] seo-check — `X-ROBOTS-TAG` in Großbuchstaben fehlte, und ein `noindex` auf einer Weiterleitung versteckte die Seite → nur die letzte Antwort, Name in jeder Schreibweise. Status: PR.
- [Bug|S] sitemap-check — ein relativer `Sitemap:`-Wert aus robots.txt galt als kaputt, ein `file:`- oder `-`-Wert ging an curl → Pfad auflösen, nur http(s). Status: PR.
- [Bug|S] tls-check — eine Seite, die nur TLS 1.0/1.1 spricht, hieß „keine Antwort“ ohne Problem, Exit 0 → nachfragen und als Problem melden. Status: PR.
- [UX|S] page-weight, security-txt, cookie-check — „CSS 2 KB in 1)“, „1 contacts“, „expires in 1 days“, „1 cookies“ → Einzahl und das fehlende Wort. Status: PR.
- [Idee|S] headers-check — „ 405“ irgendwo in den Kopfzeilen löst einen zusätzlichen GET aus (harmlos). Status: offen.
