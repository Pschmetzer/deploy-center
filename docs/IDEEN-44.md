# Ideen, Runde 44

Die Website (`site/`): Skripte und HTML, in Chromium nachgestellt (Stand nach Runde 43). Keine Konsolenfehler auf
342 Seiten, alle Labels und ids da. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

- [Bug|S] site/js/calculator.js — ein geteilter Link mit von Hand gesetzten Kosten pro Build zeigt nach dem Öffnen die Kosten aus Minuten × Preis → `c` im Link gewinnt; von Hand gesetzte Kosten leeren Minuten und Preis. Status: PR.
- [Bug|S] site/de/vercel-build-kosten-rechner — „1,5“ Minuten wird 15 (das Zahlfeld verwirft das Komma) → Textfeld mit `inputmode="decimal"`, Komma und Punkt. Status: PR.
- [Bug|S] site/js/calculator.js — Minuten × Preis unter einem Cent lässt die alten Kosten stehen → der kleinste Wert des Reglers. Über dem Höchstwert wird weiter gekappt (der Regler endet dort). Status: PR / offen (Kappung sichtbar machen).
- [Bug|S] site/js/calculator.js — die drei Ergebnisse gehen nicht auf ($11 − $1.32 ≠ $9.24) → eine Genauigkeit für alle drei. Status: PR.
- [Bug|S] site/vercel-build-cost-calculator, site/de/vercel-build-kosten-rechner — eingebettet scheitern „Link kopieren“, „Bericht kopieren“ und „Teilen“ → `allow="clipboard-write; web-share"` im Snippet und ein Kopier-Ersatz. Status: PR.
- [Bug|S] site/js/site.js, site/js/home.js — nach dem Neuladen mit gespeichertem Thema hat die Browserleiste die Systemfarbe → gleich beim Laden setzen. Status: PR.
- [Bug|S] site/js/home.js — reduzierte Bewegung beim Laden, dann aus: leere Bahnen, „Pausieren“ ohne Wirkung → sofort starten. Status: PR.
- [Bug|S] site/js/home.js — reduzierte Bewegung an, Tab weg und zurück: die Animation läuft wieder → nicht bei reduzierter Bewegung. Status: PR.
- [Bug|S] site/js/site.js (404) — „Meintest du“ schlägt bei einem gemeinsamen Wort jede Seite vor (der Sprach-Bonus hob 1/3 über die Schwelle) → Schwelle ohne Bonus, ein Tippfehler zählt als gleiches Wort. Status: PR.
- [Bug|S] site/js/site.js (Suche) — jeder Ladefehler heißt „offline“; Tab aus der Liste lässt sie offen → „offline“ nur bei Netzfehler, sonst „ließ sich nicht laden“; Liste schließt, wenn der Fokus die Suche verlässt. Status: PR.
