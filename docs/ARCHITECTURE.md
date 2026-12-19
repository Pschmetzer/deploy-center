# Architecture in ten minutes

[Deutsch](ARCHITECTURE.de.md)

How the parts fit, in one page. For the details, each part has its own page; this one only says where to look.

```text
 Mac app (app/, SwiftUI) ──┐ run                    ┌── providers/<host>.sh ── host APIs
 integrations/ (MCP, VS    ├──────►  deploys (bash) ┤
   Code, Raycast, fzf ...) ┘          + lib/        ├── GitHub (gh) ─────────── GitHub
                                          │          └── macOS keychain (keys)
                                          ▼
                              config folder: settings, journal, caches

 Mac widgets (widgets/): show the last state the app saved

 iPhone app (ios/) ── its own keys, talks to Vercel, Render and GitHub directly; no `deploys`, no server of ours
```

## The CLI is the core

The app is a window over one bash script, `deploys` (with helpers in `lib/`). The app and the integrations run it and read its JSON; none of them has a second copy of the logic. So anything the app shows, you can ask on the command line too: [CLI.md](CLI.md).

## Hosts are providers

Each host (Vercel, Render, Netlify ...) is one file, `providers/<host>.sh`, that answers the same few questions: list the projects, say what is live, start a deploy, roll back. The contract and what a host's API can and cannot do: [PROVIDERS.md](PROVIDERS.md).

## Keys, settings and the journal stay on the Mac

Keys live in the macOS keychain (items named `deploy-center-…`) or come from environment variables; they are never put on a command line or in a log. Settings and the deploy journal are files in the config folder. Nothing is sent to a server of ours: [SECURITY-MODEL.md](SECURITY-MODEL.md), [JOURNAL.md](JOURNAL.md).

## Nothing starts by itself

A build, a deploy or a rollback starts only after a click in the app or a command with `--yes` (a rollback starts when you run it without `--dry-run`). Background jobs only look, or act where you turned that job on: `deploys jobs` lists them ([UNINSTALL.md](UNINSTALL.md) shows how to stop each).

## The iPhone app is separate

It gets its keys from the Mac (iCloud Keychain, or a QR code) and then talks to the hosts itself. It shows Vercel and Render only. Widgets read the last state the app saved and hold no keys: [IPHONE.md](IPHONE.md), [WIDGETS-IOS.md](WIDGETS-IOS.md).

```text
 iPhone app                     Hosts                          Mac app and deploys CLI
 ──────────                     ─────                          ───────────────────────
 keys in its Keychain  ──HTTPS──▶ Vercel, Render API  ◀──HTTPS── keys in the Keychain
 audit log (hash chain)          GitHub API          ◀──HTTPS── journal (hash chain)
 reads deploy-center.json ◀──────  (team file in      ──────▶ reads deploy-center.json
   itself                           each repo)
        ▲                                                       │
        │ MDM: AppConfig (rules that only tighten)              │ snapshot for widgets (App Group,
        │                                                       │ same Mac only; team block < 1 h)
   your device management                                       ▼
                                                           Mac widgets
 audit log file ── AirDrop or Files ──▶ deploys audit import (on the Mac, by hand)
```

No Deploy Center server sits in between: every arrow to a host is the app's own request with the person's own key.
The iPhone and the Mac share keys only through iCloud Keychain or a QR code, never team data. More:
[ENTERPRISE.md](ENTERPRISE.md), [IPHONE-DATA.md](IPHONE-DATA.md).

## Agents

The [MCP server](../integrations/mcp/README.md) wraps the CLI for coding agents. It is read-only until you turn deploying on, and a deploy needs your yes: [CLAUDE-CODE.md](CLAUDE-CODE.md).
