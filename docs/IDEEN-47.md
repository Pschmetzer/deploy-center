# Ideen, Runde 47

Die Statistik-Befehle (`lib/x-wrapped.sh`, `dora`, `bursts`, `slo`, `trend`, `heatmap`, `flaky`, `after-hours`,
`besttime`, `eta`, `since`) und offene Punkte älterer Runden (Stand nach Runde 46). Alle lesen nur. Status: **PR** =
umgesetzt, **offen** = bleibt für eine spätere Runde.

- [Bug|S] lib/x-wrapped.sh — ohne Build mit Dauer (die CLI schreibt `seconds:null`) endete `deploys wrapped` nach der Ausgabe mit Exit 1; „my app“ wurde zu „my, app“ → Tab-getrennt, `|| true`. Status: PR.
- [Bug|S] lib/x-dora.sh — das Frequenz-Band rechnete mit dem gerundeten `perDay` (1 Deploy in 30 Tagen: „low“ statt „medium“) → ungerundet vergleichen. Status: PR.
- [Bug|S] lib/x-dora.sh — 3570–3599 s hießen „60m“ → ab dort Stunden. Status: PR.
- [Bug|S] lib/x-dora.sh — Projekte nur nach Namen verglichen; ein Rollback von Render/shop zählte als Fehlschlag von Vercel/shop → Plattform und Name. Status: PR.
- [Bug|S] bursts, buildtimes, besttime, flaky, after-hours, eta, slo, trend, heatmap — `00` kam an der Prüfung „1 oder mehr“ vorbei (`--factor 00`: jeder Tag ein Sturm, `--factor 01` ergab 1) → nur Nullen ablehnen; `08` bleibt erlaubt (Runde 37). Status: PR.
- [Bug|S] lib/x-since.sh — `--hours 18446744073709551615` lief über und wurde -1 → mehr als vier Stellen sind „8760 at most“. Status: PR.
- [Bug|S] lib/x-after-hours.sh — `--hours 08-9` wurde abgelehnt, `8-9` nicht → beide. Status: PR.
- [Bug|S] lib/x-eta.sh — „der Median der anderen“ nahm bei gerader Anzahl den oberen Wert → Mittel der beiden. Status: PR.
- [UX|S] slo, trend, heatmap, bursts, flaky, after-hours, besttime, dora — „1 deploys“, „1 failures“, „1 weeks“, „1 pull requests“ → Einzahl. Status: PR.
- [Perf|M] app/MainWindow.swift — `pr:` in der Suche las bei jedem Neuzeichnen alle Journal-Archive (IDEEN-41) → `SearchJournal` hält sie 30 s oder bis die App schreibt. Swift durch Lesen. Status: PR.
- [Doku|S] docs/CLI.md — `DEPLOYS_TRASH_DIR` stand zweimal da (IDEEN-43) → eine Zeile. Status: PR.
- [Doku|S] docs/TROUBLESHOOTING.md — die Render-404-Überschrift (IDEEN-43) stimmt wieder mit dem Code überein. Status: erledigt.
- [Bug|S] widgets — der erste Eintrag der Zeitleiste (IDEEN-39) trägt schon die Laufzeit. Status: erledigt.
- [Bug|M] lib/x-merges.sh, app/Shipped.swift — „heute“ ist der UTC-Tag (IDEEN-37); dokumentiert so, der Cache ist nach UTC-Datum geschlüsselt → eigene Runde. Status: offen.
- [Bug|S] lib/x-slowbuilds.sh — Sekundenbruchteile in `.at` und künftige Einträge; heutige Schreiber erzeugen keine. Status: offen.
