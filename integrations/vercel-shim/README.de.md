# vercel-Shim

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Die Vercel-CLI nicht mehr ständig neu anmelden](https://deploycenter.app/de/anleitungen/vercel-cli-nicht-mehr-staendig-neu-anmelden/).

Ein kleines `vercel` vor der echten Vercel-CLI. Es gibt das Token, das Deploy Center im Schlüsselbund des Macs aufbewahrt
(`deploys vercel set-key`), an jeden `vercel`-Aufruf weiter. So öffnet ein einfaches `vercel` in deiner Shell nicht mehr die
Seite „Authorize Device“, wenn die Anmeldung der CLI nach ein paar Stunden abgelaufen ist.

```bash
install -m 755 integrations/vercel-shim/vercel ~/.local/bin/vercel
```

`~/.local/bin` muss in deinem `PATH` vor der echten CLI stehen (`command -v vercel` zeigt dann den Shim).

## Was er tut

- Er sucht das nächste `vercel` im `PATH`, das nicht der Shim ist (auch keine zweite Kopie davon und kein Symlink darauf),
  und führt es mit deinen Argumenten aus, unverändert.
- Das Token geht über die Umgebung an die CLI (`VERCEL_TOKEN`), nie über ihre Befehlszeile, also zeigt `ps` es nicht.
- `vercel login`, `vercel logout`, `vercel help` und `vercel --version` laufen durch, ohne den Schlüsselbund zu lesen.
- `vercel build` und `vercel dev` führen deinen Projektcode aus und bekommen deshalb ebenfalls keinen Token. Fragen sie nach einer Anmeldung, ist das der Grund: mit `vercel login` anmelden.
- Ein ausdrücklich gesetztes `VERCEL_TOKEN` gewinnt: Der Schlüsselbund wird nicht gelesen.
- Ohne Eintrag im Schlüsselbund oder unter Linux (kein `security`-Befehl) läuft die CLI, wie sie ist.
- Er deployt nichts von selbst: Er führt genau den `vercel`-Befehl aus, den du eingegeben hast.

| Einstellung | |
|---|---|
| `VERCEL_REAL_BIN` | Die echte CLI, wenn die Suche im `PATH` die falsche findet. |
| `VERCEL_KEYCHAIN` | Der Dienst im Schlüsselbund (Standard `deploy-center-vercel`, den `deploys vercel set-key` schreibt). |
| `DEPLOY_CENTER_VERCEL_SHIMS` | Setzt der Shim selbst: die Shims, durch die ein Aufruf gelaufen ist. Trifft ein Shim wieder auf sich selbst, hört er mit Exit 127 und einer Meldung auf, statt sich endlos selbst aufzurufen. |

Hört er mit „the real vercel CLI was not found“ auf, installiere die CLI (`npm i -g vercel`) oder setze `VERCEL_REAL_BIN`.

Tests: `integrations/tests/vercel-shim.sh` (Stellvertreter für `vercel` und `security`, kein Netz).
