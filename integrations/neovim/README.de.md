# Deploy Center für Neovim

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Deploy-Status und Deploys von Hand in Neovim](https://deploycenter.app/de/anleitungen/deploy-status-und-deploys-in-neovim/).

Was bei Vercel, Render und jedem anderen Host, den `deploys` kennt, wartet, baut oder fehlgeschlagen ist, direkt in Neovim:
eine Projektliste, „Warum ist es nicht live?“, das Build-Log, „Ist dieser Commit schon live?“ und ein Statuszeilen-Baustein
`✗1 ⚙1 ⏳3`. Es liest mit `deploys status --json --no-github` und `deploys changed --json`, wie das SwiftBar-Plugin und der
Prompt-Baustein. Der einzige Befehl, der etwas startet, `:DeploysDeploy`, fragt vorher. Neovim 0.9 oder neuer.

## Installieren

Mit lazy.nvim, aus einem Klon dieses Repos:

```lua
{ dir = "~/src/deploy-center/integrations/neovim", config = function() require("deploy-center").setup() end }
```

Oder von Hand: `cp -R integrations/neovim ~/.local/share/nvim/site/pack/deploy-center/start/deploy-center`.

Es braucht die `deploys`-CLI. Gesucht wird in `setup({ cli = "…" })`, dann in `$DEPLOYS`, dann in `Deploy Center.app` unter
`/Applications` oder `~/Applications`, dann im `PATH` (auch `/opt/homebrew/bin` und `/usr/local/bin`).

## Befehle

| Befehl | Was er tut |
|---|---|
| `:Deploys` | Die Liste: zuerst fehlgeschlagen, dann baut, dann wartet (mit der Zahl der Commits), dann live. Darin: `<CR>` die Aktionen der Zeile, `w` warum es nicht live ist, `l` das Build-Log, `d` deployen (fragt vorher), `r` neu lesen, `q` schließen. |
| `:DeploysWhy {projekt}` | `deploys why`: was es aufhält (Snooze, Sperre, Fenster, ein Fehlschlag, eine Halte-Regel) und der Befehl, der es aufhebt. |
| `:DeploysLog {projekt}` | `deploys logs`: das neueste Build-Log. |
| `:DeploysLive [commit oder #PR]` | `deploys is-live`: auf welchen Projekten er live ist, seit wann. Ohne Argument: `HEAD` des Repos im aktuellen Verzeichnis. |
| `:DeploysDeploy {projekt}` | Fragt „… jetzt in Produktion deployen?“ und führt dann `deploys <host> deploy <projekt> --yes` aus. Abbrechen startet nichts. |

`:help deploy-center` zeigt dasselbe in Neovim (englisch). Projektnamen ergänzt Tab, sobald die Liste gelesen ist. Ein Name, den es auf zwei Hosts gibt, heißt `plattform:name`.

## Health

`:checkhealth deploy-center` sagt, ob die CLI gefunden wurde, welche Version sie hat, ob `jq` installiert ist und welche Logins `deploys doctor` sieht. Es liest nur.

## Statuszeile

```lua
vim.o.statusline = "%f %m%=%{v:lua.require'deploy-center'.statusline()} %l:%c"
```

Mit lualine: `sections = { lualine_x = { function() return require("deploy-center").statusline() end } }`.

Er wartet nie: Er zeigt, was das letzte Lesen fand, und startet ein Lesen im Hintergrund, wenn das älter als `refresh`
Sekunden ist. Solange alles live ist, steht nichts da.

## Einstellungen

```lua
require("deploy-center").setup({
  cli = nil,        -- Pfad zu deploys; Standard: $DEPLOYS, die App, PATH
  lang = nil,       -- "de" oder "en"; Standard: $DEPLOYS_LANG, dann die Sprache von Neovim
  refresh = 300,    -- Sekunden, bis die Statuszeile neu liest
  timeout = 60,     -- Sekunden, bis ein lesender Befehl abgebrochen wird (ein Deploy bekommt 300)
})
```

Die CLI läuft mit `NO_COLOR=1` und ohne Terminal. Schlüssel bleiben, wo die CLI sie hält (Schlüsselbund oder Umgebung);
das Plugin sieht sie nie.

## Tests

`integrations/tests/neovim.sh` startet Neovim ohne Oberfläche gegen ein Ersatz-`deploys` (kein Netz, keine Konten): die
Reihenfolge der Liste, ein Name auf zwei Hosts, why, is-live, dass Abbrechen nichts startet und Deployen nur den Deploy des
Anbieters startet, deutsche Texte, eine CLI, die fehlschlägt, und eine, die fehlt. Nicht getestet: in deiner eigenen
Neovim-Einrichtung.
