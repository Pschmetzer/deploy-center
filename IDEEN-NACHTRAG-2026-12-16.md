# Deploy Center: Nachtrag zu den Verbesserungsideen (16.12.2026)

Ideen aus dem Hauptfenster-Screenshot von 22:45. Projektnamen sind erfunden. Im Code geprüft sind nur die Stellen mit Datei:Zeile (`Row.swift:284`, `Row.swift:490`, `MainWindow.swift:2208`, `Savings.swift:175`); der Rest ist aus dem Screenshot abgeleitet.

## Kopfzeile und Zahlen
1. [UX][S] "273 deploys today (210 failed)": 77 % Fehler ist ein Alarm, steht aber als graue Nebenzeile. Rot einfärben und anklickbar machen (Filter "heute gescheitert").
2. [UX][S] Platten-Pille nur bei wenig freiem Platz zeigen (unter 50 GB).
3. [UX][S] "Awake: Unlimited" nur bei Abweichung vom Standard anzeigen.
4. [UX][S] "Claude: 21 done, ready to archive" braucht den Knopf "Alle 21 archivieren" (mit Rückfrage).
5. [UX][S] Mac-Pille zusätzlich mit Last und RAM-Druck.
6. [UX][S] "Builds, 7 days $7.11" ist abgeschnitten. Betrag fest anzeigen, Text kürzen.
7. [UX][S] Fußzeile (Wochenlimit, Opus-Sparmodus, Anzahl Rückfragen) auf zwei Zeilen verteilen oder in ein Detail-Popover legen.
8. [UX][S] "More · 3 errors": beim Hover die drei Fehler als Liste zeigen.
9. [UX][S] "Go live" ausgrauen, solange nichts angehakt ist (`MainWindow.swift:2208`).
10. [UX][S] Abstand zwischen "Tick the projects …" und "as of 10:42 PM" fehlt.
11. [UX][S] Stand-Zeit gelb färben, wenn sie älter als 5 Minuten ist.
12. [UX][S] Spar-Banner: Zeitstempel "as of 4 days ago" mit Knopf "Neu berechnen" (`Savings.swift:175`).
13. [UX][S] Zwei Spar-Zahlen mit unterschiedlicher Definition untereinander (oben gesamt, unten "seit 9. Nov."): eine Definition, ein Ort.
14. [UX][S] Zahlenformat (Tausenderpunkt) folgt der Oberflächensprache.

## Zeilen und Gruppen
15. [UX][S] "build 288 % longer": Tooltip mit Vergleichswert (Median der letzten 10 Builds) und langsamstem Schritt.
16. [Feature][M] Bei langsamen Builds die wahrscheinliche Ursache nennen: neue Abhängigkeit, größeres Bundle, Cache-Miss.
17. [UX][S] "migration"-Warnung: Tooltip nennt Datei und Tabelle.
18. [Feature][M] Migrations-Reihenfolge erzwingen: erst das Backend mit Migration, dann das Web.
19. [Feature][M] "Same changes as above" (`Row.swift:490`): beide Zeilen gemeinsam anhaken und in fester Reihenfolge deployen.
20. [UX][S] Ab etwa 10 wartenden PRs oder 20 Commits Hinweis "in Teilen deployen".
21. [Feature][M] "Bis hierher deployen": in der Commit-Liste einen Commit wählen und genau diesen Stand live stellen.
22. [UX][S] Gruppenkopf ohne Warte-Zahl bekommt dieselbe Kopfzeile wie die anderen.
23. [UX][S] "Tick N waiting" in der Gruppe als Knopf mit Rahmen und Tooltip.
24. [UX][S] Zeilen ohne Warteschlange: zusätzlich letzter Status (grün/rot) als Punkt.
25. [UX][S] Verwandte Projekte (Frontend und Backend desselben Produkts) verknüpfen und gemeinsam deployen.
26. [UX][S] "Cannot be deployed here" (`Row.swift:284`): Knopf "Repo verknüpfen" direkt in der Zeile (`RepoLink.swift` gibt es schon).
27. [UX][S] Auswahl und Anhaken optisch trennen: Die blaue Auswahlzeile verdeckt das Kästchen.
28. [UX][S] Info-Knopf (i) bei Zeilen mit Warnung orange füllen.
29. [UX][S] "Live" mit Zeit: "Live seit 22:31".
30. [UX][S] Domain in der Zeile: Klick öffnet, Rechtsklick kopiert.

## Filter und Suche
31. [Feature][S] Filter-Chips mit Mehrfachauswahl und als Ansicht speicherbar.
32. [Feature][S] Chip "Risiko": Migration plus große Warteschlange.
33. [Feature][S] Suche mit Autovervollständigung für `is:`, `platform:`, `group:`.
34. [Feature][M] Sortierung "Risiko" (Migration, Alter, PR-Zahl) neben "Waiting first".
35. [Feature][M] Eigene Gruppen per Drag & Drop statt nur nach GitHub-Organisation.

## Speed-Modus und Sessions
36. [UX][S] "Speed N open · N merged/h": zeigen, wie viele an Konflikten oder Fehlern hängen.
37. [Feature][M] Klick auf "N open" öffnet die PR-Liste mit Alter, Konflikt-Status und "Jetzt mergen".
38. [Feature][M] Merge-Rate je Stunde als Sparkline, Warnung unter 3/h.
39. [Feature][S] "AI windows" und "Code checks" mit Zähler.
40. [Feature][M] Wochenlimit-Prognose: reicht der Verbrauch bis zum Reset?
41. [Feature][S] Opus-Sparmodus mit Ausschalter und Anzeige der bisherigen Ersparnis.
42. [Feature][M] Erledigte Claude-Sitzungen nach Projekt gruppieren und gruppenweise archivieren.

## Fehler und Build-Qualität
43. [Feature][M] Heutige Fehler nach Ursache gruppieren (Typfehler, Bundle-Budget, fehlende Env, Migration), nach Häufigkeit sortiert.
44. [Feature][M] Wiederholte Fehler zu einer Ursache zusammenfassen: eine Fix-Sitzung statt vieler.
45. [Feature][S] "Fehler seit Commit X": ersten roten Commit je Projekt benennen.
46. [Feature][M] Trockenprüfung vor dem Deploy (Typprüfung in der Cloud), Ergebnis als Ampel in der Zeile.
47. [Feature][S] Fehlerrate je Projekt als kleiner Balken in der Zeile.

## Neue Funktionen für Nutzer
48. [Feature][M] Tagesabschluss-Ansicht: heute live, wartet, gescheitert.
49. [Feature][M] Release-Notizen je Projekt aus den wartenden PRs, mit Kopierknopf.
50. [Feature][L] Deploy-Fenster je Projekt (z. B. nur 06–09 Uhr) mit Erinnerung.
51. [Feature][M] Rollback in einem Klick aus der Zeile "Live", mit Vorschau der Differenz.
52. [Feature][M] iPhone-Hinweis, wenn ein Projekt mit Migration und großer Warteschlange wartet.
53. [Feature][S] Tastenkürzel: J/K Zeilen, Leertaste anhaken, G live stellen (mit Rückfrage).
54. [Feature][M] Kosten je Deploy und was Auto-Deploy gekostet hätte.
55. [Feature][S] "Heute nicht": Projekt bis morgen aus der Warteliste ausblenden.
