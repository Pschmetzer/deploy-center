#!/usr/bin/env python3
"""Build site/docs/ from the repo's Markdown. Python 3.9+, standard library only.

    python3 scripts/build-docs.py            # writes site/docs/ and the docs part of site/sitemap.xml,
                                             # puts VERSION into site/index.html and site/llms.txt, and
                                             # the git date of each hand-written page into sitemap.xml

The pages are listed in PAGES below. Links between converted files become links between docs
pages; links to any other file in the repo go to GitHub. A relative link to a file that does not
exist stops the build. scripts/check-links.py then checks every link and #anchor in site/.

The Markdown converter covers what these files use: ATX headings, paragraphs, nested lists,
fenced code (also inside list items), tables, block quotes, rules, `code`, **bold**, *italic*
and [links](url). Raw HTML is shown as text.
"""
import base64
import concurrent.futures
import datetime
import functools
import glob
import hashlib
import html
import json
import os
import posixpath
import re
import shutil
import subprocess
import sys
from html.parser import HTMLParser

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SITE = os.path.join(ROOT, "site")
OUT = os.path.join(SITE, "docs")
OUT_DE = os.path.join(SITE, "de", "docs")   # the German docs (docs/*.de.md), built here, not in git
ASSETS = os.path.join(ROOT, "scripts", "docs-assets")
BASE = "https://deploycenter.app"
REPO = "https://github.com/Pschmetzer/deploy-center"
BRANCH = "main"
# site/img/og.png (1200 x 630), the same picture as on the home page
OG_ALT = "Deploy Center: stop paying for a build on every push. Free Mac app for manual deploys."
# The footer line on every docs page; the home page lists the same names.
TRADEMARKS = ("Not affiliated with Vercel, Render, Netlify, Cloudflare, AWS, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Google, Koyeb, Northflank, Clever Cloud, Platform.sh, Deno, "
              "GitHub, GitLab or Anthropic. Claude is a trademark of Anthropic.")

# slug, nav label, group, source file, description. Order = sidebar order.
PAGES = [
    ("getting-started", "Getting started", "Start", "README.md",
     "Install Deploy Center with Homebrew or by hand, what it needs, and how to connect Vercel, Render and GitHub."),
    ("safe-start", "Try it safely", "Start", "docs/SAFE-START.md",
     "Try Deploy Center without risk: only look first, then turn off auto-deploy for one project, then for all."),
    ("first-start", "First start", "Start", "docs/FIRST-START.md",
     "The three-step tour when Deploy Center opens the first time: only look, a dry run of the cost, then one project. Nothing changes until you confirm."),
    ("install-cli", "Install the CLI", "Start", "README-CLI.md",
     "Install the deploys CLI alone on macOS, Linux, WSL or in CI: the install script, Homebrew, Docker, and the variables CI needs."),
    ("cli", "CLI reference", "Start", "docs/CLI.md",
     "Every command of the deploys CLI: changed, deploy-changed, status, watch, logs, Vercel, Render, autofix, CI variables, exit codes and settings."),
    ("cheat-sheet", "Cheat sheet", "Start", "docs/CHEATSHEET.md",
     "The deploys commands of a normal week on one page, to print or save as a PDF: look, deploy, find an error, auto-deploy and closed times."),
    ("command-versions", "Since which version", "Reference", "docs/COMMAND-VERSIONS.md",
     "With which Deploy Center release each deploys command came, for anyone who runs an older version."),
    ("deploy-from-app", "Deploying from the app", "Using it", "docs/DEPLOY-FROM-APP.md",
     "What you see before and while you deploy from the app: the cost in the bottom bar, the confirmation with commit messages, costs and marks."),
    ("journal", "The deploy journal", "Using it", "docs/JOURNAL.md",
     "The deploy journal on your Mac: verify its hash chain, export it as CSV and write a monthly report with deploys journal."),
    ("search", "Search and saved searches", "Using it", "docs/SEARCH.md",
     "Search operators such as is:failed and host:render, saved searches, repo groups, merged fixes and copying the list of waiting projects."),
    ("auto-deploy", "Auto-deploy off and on", "Using it", "docs/AUTO-DEPLOY.md",
     "What turning off auto-deploy changes on Vercel and Render, and how to turn it back on."),
    ("autofix", "Autofix", "Using it", "docs/AUTOFIX.md",
     "deploys autofix hands a failed Vercel or Render build to a Claude Code routine that opens a fix pull request. It never merges."),
    ("state", "Project memory", "Using it", "docs/STATE.md",
     "deploys state keeps one Markdown file per project on your Mac: decisions, known errors and their fix, rules and a short log; Claude Code sessions get it at the start."),
    ("worklog", "Worklog of a pull request", "Using it", "docs/WORKLOG.md",
     "deploys worklog keeps what sessions checked on a pull request: rebased on origin/main, type check, tests, model and time; shown next to the pull request in the app."),
    ("tasks", "Tasks", "Using it", "docs/TASKS.md",
     "deploys tasks sends prompts of your own to a Claude Code routine for the repos you pick, once, hourly, daily or weekly; it opens pull requests and never deploys."),
    ("scan", "Bug scan and security check", "Using it", "docs/SCAN.md",
     "deploys scan lets Claude Code look through a repo for bugs and open one fix pull request; deploys check runs OSV-Scanner, gitleaks and Semgrep locally."),
    ("live-errors", "Live errors", "Using it", "docs/LIVE-ERRORS.md",
     "deploys live-errors lists what breaks on the running sites, from their logs, from visitors' browsers and from a daily walk through every page, and can let Claude fix it."),
    ("iphone", "The iPhone app", "Using it", "docs/IPHONE.md",
     "The iPhone and iPad app: connect it to the Mac, what it shows, deploy and roll back with Face ID, notifications, widgets and Siri."),
    ("remote", "Control the Mac from the iPhone", "Using it", "docs/REMOTE.md",
     "deploys remote: the iPhone signs commands from a fixed list, the Mac checks them again; classes you switch on or off, live off by default."),
    ("widgets-ios", "Widgets and iPhone app", "Using it", "docs/WIDGETS-IOS.md",
     "The Mac widgets and the iPhone and iPad app: where they get their data, what they show and how to build them."),
    ("safe-deploy", "Safe deploys", "Using it", "docs/SAFE-DEPLOY.md",
     "Batch many pushes into one deploy: deploy only when CI is green, a site check with automatic rollback, deploy windows and a risk score."),
    ("guard", "Auto-deploy guard", "Using it", "docs/GUARD.md",
     "deploys guard notices when auto-deploy comes back on by itself and turns it off again, and allows auto-deploy for a while on purpose."),
    ("test-logins", "Test logins", "Using it", "docs/TEST-LOGINS.md",
     "deploys logins test: a test account for each repo, made by a few lines of the repo itself, with the password only in the keychain; examples for Node with Prisma, Drizzle or Supabase, Django, Laravel and Rails."),
    ("perf", "Performance guard", "Using it", "docs/PERF.md",
     "deploys perf shows how full the Mac is, holds heavy checks like tsc or next build until there is room, and finds orphaned dev processes."),
    ("video-editor", "Video editor", "Using it", "docs/VIDEO-EDITOR.md",
     "The video editor for OpenMontage cuts: opening it, keys, sound, picture, subtitles, export, versions and what is saved."),
    ("local-sessions", "Local session counter", "Using it", "docs/LOCAL-SESSIONS.md",
     "deploys local-sessions counts the Claude Code sessions on this Mac and finds tasks started together that belong in one to three sessions."),
    ("claude-watch", "Watching Claude Code sessions", "Using it", "docs/CLAUDE-WATCH.md",
     "deploys claude-usage, model-check, long-sessions and claude-report: tokens and estimated cost per Claude Code session, sessions whose model does not fit the task or that grew too long, and a daily report, from the local transcripts."),
    ("prs", "Pull request upkeep", "Using it", "docs/PRS.md",
     "deploys prs keeps your open pull requests in every repo free of merge conflicts and merges the green ones (opt-in)."),
    ("extras", "Extra commands", "Using it", "docs/EXTRAS.md",
     "deploys more lists the extra commands that live in lib/x-*.sh, one line each, and how to add one."),
    ("repos", "Repo upkeep", "Using it", "docs/REPOS.md",
     "deploys repos keeps the local checkouts of your projects on top of origin/main and reports the ones that need you."),
    ("savings", "Savings: simulate and ledger", "Using it", "docs/SAVINGS.md",
     "deploys simulate estimates what auto-deploy would cost a month, deploys ledger what turning it off saved, on Vercel and Render."),
    ("team", "Team mode", "Using it", "docs/TEAM.md",
     "The same deploy rules on every teammate's Mac without a server: a shared config file, observers and a two-person rule."),
    ("change-management", "Change management", "Using it", "docs/CHANGE-MANAGEMENT.md",
     "Class, approve, schedule, roll back and record changes to production with Deploy Center, as ITIL and SOC 2 read it."),
    ("keys", "Keys and tokens", "Using it", "docs/KEYS.md",
     "Which permissions to give the Vercel, Render and GitHub keys, one key per device, end dates, rotation, single sign-on and what a company sets."),
    ("enterprise", "Deploy Center in a company", "Using it", "docs/ENTERPRISE.md",
     "For teams and companies: every page in one place, roles, a 30-minute rollout, a checklist before production, known limits."),
    ("policy", "Policy: why a deploy goes ahead", "Using it", "docs/POLICY.md",
     "One decision on the iPhone and the Mac: the order of the checks, the reason codes, exceptions with an end, deploys policy explain."),
    ("claude", "Claude in the app", "Using it", "docs/CLAUDE-IN-APP.md",
     "Ask Claude with your own Anthropic API key why a build failed, for release notes, and whether a deploy is safe to ship."),
    ("chat", "Chat in the app", "Using it", "docs/CHAT.md",
     "The chat in the Deploy Center Mac app: model menu, work shared over your Claude accounts, cloud sessions without a sign-in; it cannot deploy."),
    ("claude-code", "Claude Code", "Using it", "docs/CLAUDE-CODE.md",
     "Deploy Center with Claude Code: the MCP server, the plugin and Autofix. Claude writes and fixes the code, you decide what ships."),
    ("agent-rules", "Rules for coding agents", "Using it", "docs/AGENT-RULES.md",
     "Copy-paste rule files for Codex (AGENTS.md), Cursor, GitHub Copilot and Windsurf: a push does not go live, deploys only through deploys."),
    ("gitlab", "GitLab as a source", "Using it", "docs/GITLAB.md",
     "Read commits and merge requests waiting to deploy from gitlab.com or a self-managed GitLab, with glab or GITLAB_TOKEN."),
    ("deploy-hooks", "Deploy hooks (any host)", "Hosts", "docs/providers/hook.md",
     "Deploy any host with a build-trigger URL by hand: Cloudflare Pages, Netlify, DigitalOcean, Coolify, Dokploy, Amplify."),
    ("vercel", "Vercel", "Hosts", "docs/providers/vercel.md",
     "Vercel in Deploy Center: turn off the Git connection, deploy and preview by hand, roll back, and put it back."),
    ("render", "Render", "Hosts", "docs/providers/render.md",
     "Render in Deploy Center: an API key, auto-deploy off, deploying a service by hand, rollback, and undo."),
    ("netlify", "Netlify", "Hosts", "docs/providers/netlify.md",
     "Netlify in Deploy Center: turn it on, stop builds on push with an ignore line, and deploy sites by hand with a build hook."),
    ("cloudflare-pages", "Cloudflare Pages", "Hosts", "docs/providers/cloudflare.md",
     "Cloudflare Pages in Deploy Center: an API token, turning push-deploys off, a self-test, and deploying projects by hand."),
    ("argo-cd", "Argo CD", "Hosts", "docs/providers/argocd.md",
     "Argo CD in Deploy Center: auto-sync turned off, and sync or rollback of a Kubernetes application started by hand."),
    ("cloudflare-workers", "Cloudflare Workers", "Hosts", "docs/providers/workers.md",
     "Cloudflare Workers in Deploy Center: Workers Builds on push turned off, and builds of a branch or commit started by hand."),
    ("aws-amplify", "AWS Amplify", "Hosts", "docs/providers/amplify.md",
     "AWS Amplify Hosting in Deploy Center: an AWS profile, auto-build off per branch, and deploys by hand."),
    ("digitalocean", "DigitalOcean App Platform", "Hosts", "docs/providers/digitalocean.md",
     "DigitalOcean App Platform in Deploy Center: a token, deploy_on_push off, and deploys by hand."),
    ("coolify", "Coolify", "Hosts", "docs/providers/coolify.md",
     "Coolify in Deploy Center: your instance URL and token, auto-deploy off, and deploys by hand."),
    ("hosts", "Hosts and what they can do", "Hosts", "docs/providers/README.md",
     "A table of what each host supports in Deploy Center: turning auto-deploy off, deploying a commit, cancel, rollback, build logs and previews."),
    ("fly-io", "Fly.io", "Hosts", "docs/providers/fly.md",
     "Fly.io in Deploy Center: see your apps and machines and restart them by hand. It never builds or uploads code."),
    ("railway", "Railway", "Hosts", "docs/providers/railway.md",
     "Railway in Deploy Center: list services, redeploy by hand, cancel, go back to an earlier deployment and read build logs."),
    ("heroku", "Heroku", "Hosts", "docs/providers/heroku.md",
     "Heroku in Deploy Center: your apps and releases, restart dynos by hand, roll back to an earlier release and read the build log."),
    ("firebase-hosting", "Firebase Hosting", "Hosts", "docs/providers/firebase.md",
     "Firebase Hosting in Deploy Center: your sites and live releases, and making a finished version live by hand."),
    ("github-pages", "GitHub Pages", "Hosts", "docs/providers/ghpages.md",
     "GitHub Pages in Deploy Center: the newest run of your Pages workflow, and starting a deploy by dispatching it."),
    ("koyeb", "Koyeb", "Hosts", "docs/providers/koyeb.md",
     "Koyeb in Deploy Center: your services and their newest deployment, and redeploying a service by hand."),
    ("azureswa", "Azure Static Web Apps", "Hosts", "docs/providers/azureswa.md",
     "Azure Static Web Apps in Deploy Center: your static web apps, the state of their production environment and their addresses, read-only."),
    ("cloudrun", "Cloud Run", "Hosts", "docs/providers/cloudrun.md",
     "Google Cloud Run in Deploy Center: your services and their revisions, redeploying the latest revision and rolling traffic back."),
    ("northflank", "Northflank", "Hosts", "docs/providers/northflank.md",
     "Northflank in Deploy Center: the services of your projects and their newest build, and starting a build of a branch or commit by hand."),
    ("scalingo", "Scalingo", "Hosts", "docs/providers/scalingo.md",
     "Scalingo in Deploy Center: your apps and deployments, deploying the linked branch by hand and switching auto-deploy off."),
    ("clevercloud", "Clever Cloud", "Hosts", "docs/providers/clevercloud.md",
     "Clever Cloud in Deploy Center: your applications and their newest deployment, and starting or cancelling one by hand."),
    ("platformsh", "Platform.sh", "Hosts", "docs/providers/platformsh.md",
     "Platform.sh (Upsun) in Deploy Center: your projects, the newest deploy of production, and redeploying it by hand."),
    ("deno-deploy", "Deno Deploy", "Hosts", "docs/providers/deno.md",
     "Deno Deploy in Deploy Center: your apps, their revisions and build logs, and cancelling a build."),
    ("ci", "Deploy from CI", "Using it", "examples/README.md",
     "Run the deploys CLI without a Mac: a daily deploy from GitHub Actions, the environment variables it needs."),
    ("architecture", "Architecture in ten minutes", "Reference", "docs/ARCHITECTURE.md",
     "How Deploy Center fits together: the app, the bash CLI, the host providers, the keychain, the iPhone app, widgets and the MCP server."),
    ("new-mac", "Set up a new Mac", "Using it", "docs/NEW-MAC.md",
     "Move Deploy Center to a new Mac: export the settings, import them, make the keys again."),
    ("uninstall", "Uninstall", "Using it", "docs/UNINSTALL.md",
     "Remove Deploy Center, its Render key, its settings and its scheduled jobs from your Mac."),
    ("upgrading", "Upgrading", "Using it", "docs/UPGRADING.md",
     "What behaves differently after a Deploy Center update, release by release, what to check before and after it, and the command to turn a new default back."),
    ("migrating", "Moving from auto-deploy", "Start", "docs/MIGRATING.md",
     "A plan for moving from every-push deploys to one deploy a day: find what builds, agree a rule, turn it off, set up the daily deploy."),
    ("recipes", "Recipes", "Using it", "docs/RECIPES.md",
     "Short answers to how do I: one deploy a day when CI is green, no deploys on Fridays, is it safe to ship, go back, what did it save. Commands to copy."),
    ("answers", "Answers for forums", "Using it", "docs/ANSWERS.md",
     "Short, sourced answers to common host questions for Reddit, Discord and Stack Overflow, each linking the guide that has the steps."),
    ("missing-guides", "Guides that are missing", "Using it", "docs/MISSING-GUIDES.md",
     "A checklist of guides nobody has written yet, each a small contribution task in the existing guide format."),
    ("security-model", "Security model", "Reference", "docs/SECURITY-MODEL.md",
     "What Deploy Center reads, stores and sends: keys, config, journal, and every host it talks to, in plain language."),
    ("iphone-data", "iPhone app: data and network", "Reference", "docs/IPHONE-DATA.md",
     "For IT and data protection: what the Deploy Center iPhone app sends to whom, every API call, what stays on the device, and what a company network must allow."),
    ("privacy-enterprise", "Data protection in a company", "Reference", "docs/PRIVACY-ENTERPRISE.md",
     "GDPR templates for companies that use the Deploy Center iPhone app: records of processing, a short DPIA, a deletion concept and the works council."),
    ("compliance", "Compliance (SOC 2, ISO 27001)", "Reference", "docs/COMPLIANCE.md",
     "How Deploy Center helps with SOC 2, ISO 27001, NIS2 and DORA controls without a certification: mappings, policy templates and logs for a SIEM."),
    ("security-questionnaire", "Security questionnaire", "Reference", "docs/SECURITY-QUESTIONNAIRE.md",
     "Short answers for a vendor security review of Deploy Center: data, access, application security and the iPhone app's bill of materials."),
    ("mdm", "Managed iPhones (MDM)", "Reference", "docs/MDM.md",
     "Managed app configuration for the iPhone app: every key, policy codes, feedback, hosts for the firewall and offboarding."),
    ("settings", "Settings with examples", "Reference", "docs/SETTINGS.md",
     "The Settings options of Deploy Center, such as reload interval, quiet hours, builds at the same time and the site watch, with an example each."),
    ("numbers", "Numbers explained", "Reference", "docs/NUMBERS.md",
     "How Deploy Center counts changed projects, commits waiting, PRs waiting and open pull requests."),
    ("glossary", "Glossary", "Reference", "docs/GLOSSARY.md",
     "Auto-deploy, Git connection, Ignored Build Step, Blueprint, deploy hook and the other words used in Deploy Center."),
    ("changelog", "Changelog", "Reference", "CHANGELOG.md",
     "What changed in each Deploy Center release, from the first release to the next one: the Mac app, the deploys CLI, the integrations and the website."),
    ("faq", "FAQ", "Reference", "docs/FAQ.md",
     "Short answers: cost, privacy, where the Render key is stored, GitLab, Linux, monorepos, builds that still run."),
    ("troubleshooting", "Troubleshooting", "Reference", "docs/TROUBLESHOOTING.md",
     "The error messages of Deploy Center and the deploys CLI, word for word, and what to do about each."),
    ("providers", "Adding a host", "Reference", "docs/PROVIDERS.md",
     "How a platform plugs into deploys: one file in providers/, its functions, its metadata and the contract tests."),
    ("git-hosts", "Adding a git host", "Reference", "docs/GITHOSTS.md",
     "How deploys asks a git host what is waiting: the repo slug, the functions a host provides, the token rule and the tests."),
    ("verify", "Verify a release", "Reference", "integrations/VERIFY.md",
     "Check a Deploy Center release before you open it: SHA-256, codesign and Gatekeeper."),
    ("integrations", "Overview", "Integrations", "integrations/README.md",
     "Add-ons around the deploys CLI: GitHub Action, status badges, daily summary, pre-push hook, MCP server and Docker image."),
]
# integrations/<name>/README.md: known ones get a label and description; any other folder with a
# README is added under its own H1.
INTEGRATIONS = {
    "action": ("GitHub Action", "A GitHub Action that lists what has changed with deploys changed --json, and deploys only with deploy: true."),
    "badge": ("Status badges", "SVG status badges per project, such as deployed 3 d ago, 4 commits waiting. No server needed."),
    "notify": ("Daily summary", "A daily live today / waiting summary to Discord, Slack, ntfy or Telegram."),
    "statuspage": ("Status page", "A static what-shipped-when page with an Atom feed and status.json, for any static host."),
    "hooks": ("pre-push hook", "A git pre-push hook that warns how many Vercel and Render builds a push would start."),
    "mcp": ("MCP server", "An MCP server for Claude Code, Claude Desktop, Cursor and VS Code: what is waiting, release notes, logs, and opt-in deploys."),
    "docker": ("Docker image", "A Linux image with the deploys CLI, jq, curl, git and gh, for CI and a read-only cron job."),
    "devcontainer": ("Dev container feature", "Installs the deploys CLI in a dev container or Codespace, checked against the release's checksums."),
    "claude-code": ("Claude Code plugin", "A Claude Code plugin: the MCP server, a skill, commands and a push hook, so Claude knows how deploys work."),
    "digest": ("Agent digest", "Once a day, what coding agents pushed per project, with a one-click approval through a GitHub workflow."),
    "raycast": ("Raycast extension", "See which projects have commits waiting and deploy them by hand, from Raycast."),
    "vscode": ("VS Code extension", "What is merged but not live, and a deploy by hand, inside VS Code, Cursor and Windsurf."),
    "neovim": ("Neovim plugin", "What failed, builds and waits, why it is not live and the build log, inside Neovim; a deploy only after you confirm."),
    "emacs": ("Emacs package", "What failed, builds and waits, why it is not live and the build log, inside Emacs; a deploy only after you type yes."),
    "ide": ("JetBrains IDEs and Zed", "What builds, failed and waits, why it is not live, the build log and is-live, from External Tools in JetBrains IDEs, Zed tasks and a Sublime Text build system. Read-only."),
    "fzf": ("fzf picker", "Pick a project with fzf: failed, building, waiting and live in one list, why it is not live in the preview, the log, and a deploy that asks."),
    "rofi": ("rofi, wofi and dmenu", "Your projects in a Linux launcher menu: why it is not live, the site, the build log, and a deploy behind a second menu that starts on No."),
    "alfred": ("Alfred workflow", "An Alfred Script Filter: type a keyword and see which projects are building, failed or waiting. It deploys nothing."),
    "prompt": ("Shell prompt and tmux", "Failed, building and waiting projects in your prompt, tmux, WezTerm, SketchyBar, Hammerspoon, Waybar or the Xfce panel, read from a cache so the prompt stays fast."),
    "swiftbar": ("SwiftBar and xbar", "A menu-bar plugin for SwiftBar and xbar: how many projects failed, build or wait, from the deploys CLI. It deploys nothing."),
    "streamdeck": ("Stream Deck", "Keys for an Elgato Stream Deck that show the deploy counts and open Deploy Center. Read-only: a key never deploys."),
    "vercel-shim": ("vercel shim", "A small vercel in front of the real CLI that passes on Deploy Center's keychain token, so an expired login stops opening the browser."),
}
INTEGRATION_ORDER = ["action", "badge", "statuspage", "notify", "hooks", "mcp", "claude-code", "digest",
                     "raycast", "vscode", "neovim", "emacs", "ide", "fzf", "rofi", "alfred", "swiftbar", "prompt", "streamdeck", "vercel-shim", "docker", "devcontainer"]
GROUPS = ["Start", "Using it", "Hosts", "Reference", "Integrations"]
# CLI help lines without a description of their own.
MISSING = {
    "deploys --help | --version": "this help, or the version",
    "deploys render autodeploy-off <s>|--all": "set auto-deploy to Off for one service, or all",
}
# README sections that make up Getting started.
# The first one must exist; the others are taken when they are there.
README_SECTIONS = ["Install", "How it works", "What it changes, and how to undo it",
                   "Requirements", "Connect your accounts", "Good to know"]
# The same sections in README.de.md, for /de/docs/getting-started/
README_SECTIONS_DE = ["Installieren", "So funktioniert's", "Was es ändert, und wie du es rückgängig machst"]
README_SOURCES = ("README.md", "README.de.md")


class BuildError(Exception):
    pass


# ---------------------------------------------------------------- git

@functools.lru_cache(maxsize=None)
def git(*args):
    try:
        return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


TODAY = datetime.date.today().isoformat()
_warned = []


def _history_warning(path):
    """With a .git folder but no answer from `git log` (a shallow checkout, git missing), every date falls back to
    today: say so once, because "Last updated", dateModified and sitemap lastmod would all be the build date."""
    if _warned or not os.path.exists(os.path.join(ROOT, ".git")):
        return
    _warned.append(1)
    shallow = git("rev-parse", "--is-shallow-repository") == "true"
    why = "this is a shallow checkout (use fetch-depth: 0)" if shallow else "git gave no history for it"
    print(f"build-docs: warning: no git history for {path}: {why}; the date falls back to today ({TODAY})", file=sys.stderr)


def warm_dates(paths, created=True):
    """Ask git for the dates of all pages at once instead of one after the other: a few hundred `git log` calls
    were most of a build. The answers land in the cache of git(), so the functions below stay as they are."""
    asks = [("log", "-1", "--format=%cs", "--", x) for x in paths]
    if created:
        asks += [("log", "--diff-filter=A", "--follow", "--format=%cs", "--", x) for x in paths]
    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 2) as pool:
        list(pool.map(lambda a: git(*a), asks))


def last_updated(path):
    out = git("log", "-1", "--format=%cs", "--", path)
    if not out:
        _history_warning(path)
    return out or TODAY


def first_published(path):
    out = git("log", "--diff-filter=A", "--follow", "--format=%cs", "--", path)
    return out.splitlines()[-1] if out else last_updated(path)


# ---------------------------------------------------------------- markdown

def slugify(text, seen):
    """GitHub's heading ids: lower case, drop punctuation, spaces to hyphens, -1/-2 for repeats."""
    s = re.sub(r"[^\w\- ]", "", text.strip().lower()).replace(" ", "-")
    base, n = s, 1
    while s in seen:
        s = f"{base}-{n}"
        n += 1
    seen.add(s)
    return s


def plain(md):
    """Markdown inline -> plain text (for ids, the TOC, search and descriptions)."""
    s = re.sub(r"`([^`]*)`", r"\1", md)
    s = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", s)
    s = re.sub(r"\*\*(.+?)\*\*", r"\1", s)
    s = re.sub(r"(?<![\w*])\*(\S(?:.*?\S)?)\*(?![\w*])", r"\1", s)
    s = re.sub(r"(?<!\w)_(\S(?:.*?\S)?)_(?!\w)", r"\1", s)
    return s.replace("\\|", "|")


LIST_RE = re.compile(r"^( *)([-*+]|\d+[.)]) +(.*)$")
FENCE_RE = re.compile(r"^( *)(```+|~~~+)\s*([\w+-]*)")


PICTURES = set()   # the files of docs/images that a page shows


class Converter:
    """One Markdown file -> HTML. link(url) rewrites link targets; headings are collected."""

    def __init__(self, link, lang="en"):
        self.link = link
        self.lang = lang        # the words of the landmark names (Table, Code example)
        self.headings = []      # (level, id, text)
        self.seen = set()
        self.h1 = None

    # inline
    def inline(self, s):
        codes = []

        def keep(m):
            code = m.group(2).replace("\n", " ")  # a code span may wrap onto the next line, as in CommonMark
            codes.append("<code>" + html.escape(code.strip() if code.strip() else code) + "</code>")
            return f"\x00{len(codes) - 1}\x00"

        s = re.sub(r"(`+)(.+?)\1", keep, s, flags=re.S)

        def autolink(m):  # <https://…> as in CommonMark
            url = m.group(1)
            codes.append(f'<a href="{html.escape(url)}" rel="noopener">{html.escape(url, quote=False)}</a>')
            return f"\x00{len(codes) - 1}\x00"

        s = re.sub(r"<(https?://[^\s<>]+)>", autolink, s)
        s = html.escape(s, quote=False)

        def link(m):
            text, url = m.group(1), html.unescape(m.group(2))
            href = self.link(url)
            # [NUMBERS.md](NUMBERS.md) reads like GitHub; on the site the page title says more
            label = PAGE_LABELS.get(href.split("#")[0])
            if label and re.fullmatch(r"[\w./-]+(\.md|/)", text):
                text = html.escape(label, quote=False)
            ext = href.startswith("http") and not href.startswith(BASE)
            attrs = ' rel="noopener"' if ext else ""
            return f'<a href="{html.escape(href)}"{attrs}>{text}</a>'

        s = re.sub(r"\[([^\]]+)\]\(([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\)", link, s)
        s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s, flags=re.S)
        s = re.sub(r"(?<![\w*])\*(\S(?:.*?\S)?)\*(?![\w*])", r"<em>\1</em>", s, flags=re.S)
        s = re.sub(r"(?<![\w\x00])_(\S(?:.*?\S)?)_(?![\w\x00])", r"<em>\1</em>", s, flags=re.S)
        s = s.replace("\\|", "|")
        return re.sub(r"\x00(\d+)\x00", lambda m: codes[int(m.group(1))], s)

    # blocks
    def convert(self, text):
        return self.blocks(text.replace("\t", "    ").split("\n"))

    def blocks(self, lines):
        out, i, n = [], 0, len(lines)
        while i < n:
            line = lines[i]
            if not line.strip():
                i += 1
                continue
            if line.lstrip().startswith("<!--"):  # HTML comment: not rendered, links not checked
                while i < n and "-->" not in lines[i]:
                    i += 1
                i += 1
                continue
            m = FENCE_RE.match(line)
            if m:
                ind, fence, lang = len(m.group(1)), m.group(2), m.group(3)
                body, i = [], i + 1
                while i < n and not lines[i].strip().startswith(fence[:3]):
                    body.append(lines[i][ind:] if lines[i][:ind].strip() == "" else lines[i])
                    i += 1
                i += 1
                cls = f' class="language-{lang}"' if lang else ""
                label = f' data-lang="{lang}"' if lang and lang != "text" else ""
                out.append(f'<div class="code"{label}><pre tabindex="0" role="region" aria-label="{html.escape(self.region_name("Code example"))}"><code{cls}>{html.escape(chr(10).join(body), quote=False)}</code></pre></div>')
                continue
            m = re.fullmatch(r"!\[([^\]]+)\]\(images/([\w.-]+)\)", line.strip())
            if m:  # a picture on a line of its own, from docs/images
                PICTURES.add(m.group(2))
                out.append(f'<p><img src="/docs/assets/{m.group(2)}" alt="{html.escape(m.group(1))}" loading="lazy"></p>')
                i += 1
                continue
            m = re.match(r"^(#{1,6}) +(.*?)\s*#*\s*$", line)
            if m:
                out.append(self.heading(len(m.group(1)), m.group(2)))
                i += 1
                continue
            if re.match(r"^ {0,3}([-*_])( *\1){2,} *$", line):
                out.append("<hr>")
                i += 1
                continue
            if line.lstrip().startswith("|") and i + 1 < n and re.match(r"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$", lines[i + 1]):
                rows, i = [line], i + 2
                while i < n and lines[i].lstrip().startswith("|"):
                    rows.append(lines[i])
                    i += 1
                out.append(self.table(rows))
                continue
            if line.lstrip().startswith(">"):
                quote = []
                while i < n and lines[i].lstrip().startswith(">"):
                    quote.append(re.sub(r"^\s*> ?", "", lines[i]))
                    i += 1
                out.append("<blockquote>" + self.blocks(quote) + "</blockquote>")
                continue
            if LIST_RE.match(line):
                html_, i = self.list_(lines, i)
                out.append(html_)
                continue
            # The first line is taken even when it looks like a block no branch above accepted (a "|" row without
            # a header, e.g. a table split by a blank line): leaving it would loop here for ever.
            para, i = [line.strip()], i + 1
            while i < n and lines[i].strip() and not self.starts_block(lines[i]):
                para.append(lines[i].strip())
                i += 1
            out.append("<p>" + self.inline("\n".join(para)) + "</p>")
        return "\n".join(out)

    @staticmethod
    def starts_block(line):
        return bool(FENCE_RE.match(line) or re.match(r"^#{1,6} ", line) or line.lstrip().startswith(">")
                    or LIST_RE.match(line) or line.lstrip().startswith("|"))

    def heading(self, level, md):
        text = plain(md)
        if level == 1 and self.h1 is None:
            self.h1 = text
            return ""  # the page template prints the H1
        hid = slugify(text, self.seen)
        self.section = text
        if level in (2, 3):
            self.headings.append((level, hid, text))
        label = "Link zum Abschnitt" if self.lang == "de" else "Link to section"
        return (f'<h{level} id="{hid}">{self.inline(md)}'
                f'<a class="anchor" href="#{hid}" aria-label="{label}: {html.escape(text)}">#</a></h{level}>')

    def region_name(self, kind):
        """A landmark name of its own: the kind, the section it stands in, and a number when repeated."""
        section = getattr(self, "section", None) or self.h1
        if self.lang == "de":
            kind = {"Table": "Tabelle", "Code example": "Codebeispiel"}.get(kind, kind)
        name = f"{kind}: {section}" if section else kind
        names = self.__dict__.setdefault("region_names", {})
        names[name] = names.get(name, 0) + 1
        return name if names[name] == 1 else f"{name} ({names[name]})"

    def table(self, rows):
        def cells(row):
            row = row.strip()
            row = row[1:] if row.startswith("|") else row
            row = row[:-1] if row.endswith("|") and not row.endswith("\\|") else row
            return [c.strip() for c in re.split(r"(?<!\\)\|", row)]

        # \| is a pipe inside a cell, also inside `code`
        head, body = cells(rows[0]), [cells(r) for r in rows[1:]]
        head = [c.replace("\\|", "|") for c in head]
        body = [[c.replace("\\|", "|") for c in r] for r in body]
        # an empty header cell is no header (a <th> must name its column): it stays an empty <td>
        h = "".join(f'<th scope="col">{self.inline(c)}</th>' if c else "<td></td>" for c in head)
        # | | | has no header to show: then the first cell of a row is its header (WCAG 1.3.1)
        rowth = not any(head)
        b = "".join("<tr>" + "".join(
            f'<th scope="row">{self.inline(c)}</th>' if rowth and n == 0 else f"<td>{self.inline(c)}</td>"
            for n, c in enumerate(r)) + "</tr>" for r in body)
        thead = f"<thead><tr>{h}</tr></thead>" if not rowth else ""
        return f'<div class="tablewrap" role="region" aria-label="{html.escape(self.region_name("Table"))}" tabindex="0"><table>{thead}<tbody>{b}</tbody></table></div>'

    def list_(self, lines, i):
        m = LIST_RE.match(lines[i])
        base = len(m.group(1))
        ordered = m.group(2)[0].isdigit()
        start = int(m.group(2)[:-1]) if ordered else 1
        items, n = [], len(lines)
        while i < n:
            m = LIST_RE.match(lines[i])
            if not m or len(m.group(1)) != base or m.group(2)[0].isdigit() != ordered:
                break
            indent = len(m.group(1)) + len(m.group(2)) + 1
            item, i = [m.group(3)], i + 1
            while i < n:
                l = lines[i]
                if not l.strip():
                    # a blank line ends the item unless the next line is indented into it
                    if i + 1 < n and lines[i + 1].strip() and len(lines[i + 1]) - len(lines[i + 1].lstrip()) >= indent:
                        item.append("")
                        i += 1
                        continue
                    break
                ind = len(l) - len(l.lstrip())
                if ind >= indent or (ind > base and LIST_RE.match(l)):
                    item.append(l[min(ind, indent):])
                elif LIST_RE.match(l) or self.starts_block(l):
                    break
                else:
                    item.append(l.strip())  # lazy continuation
                i += 1
            body = self.blocks(item)
            if body.startswith("<p>") and body.count("<p>") == 1:
                body = body[3:].replace("</p>", "", 1)  # tight item
            items.append(f"<li>{body}</li>")
            # a blank line between items of the same list does not end it
            if i < n and not lines[i].strip() and i + 1 < n:
                nm = LIST_RE.match(lines[i + 1])
                if nm and len(nm.group(1)) == base and nm.group(2)[0].isdigit() == ordered:
                    i += 1
        tag = "ol" if ordered else "ul"
        st = f' start="{start}"' if ordered and start != 1 else ""
        return f"<{tag}{st}>" + "".join(items) + f"</{tag}>", i


# ---------------------------------------------------------------- pages

class Page:
    def __init__(self, slug, label, group, source, description):
        self.slug, self.label, self.group, self.source, self.description = slug, label, group, source, description
        self.url = f"/docs/{slug}/"
        self.title = label
        self.body = ""
        self.headings = []
        self.faq = []        # (question, answer text) for FAQPage
        self.lang = "en"
        self.alt = None      # the url of the same page in the other language, if there is one


def page_list():
    pages = [Page(*p) for p in PAGES]
    names = sorted(d for d in os.listdir(os.path.join(ROOT, "integrations"))
                   if os.path.isfile(os.path.join(ROOT, "integrations", d, "README.md")))
    names.sort(key=lambda d: (INTEGRATION_ORDER.index(d) if d in INTEGRATION_ORDER else 99, d))
    for d in names:
        label, desc = INTEGRATIONS.get(d, (None, None))
        pages.append(Page(f"integrations/{d}", label or d, "Integrations", f"integrations/{d}/README.md", desc or ""))
    return pages


# German twins that do not follow the <NAME>.de.md rule: the German original of NUMBERS.md and the German SAVINGS.md.
DE_TWIN = {"docs/NUMBERS.md": "docs/NUMBERS.de.md", "docs/SAVINGS.md": "docs/SAVINGS.de.md"}


def german_pages(pages):
    """A German twin for every docs page that has a <NAME>.de.md next to it (docs/, integrations/, examples/, and the two
    READMEs at the root):
    /de/docs/<slug>/. Pages without one stay English only."""
    out = []
    for p in pages:
        if not (p.source.startswith(("docs/", "integrations/", "examples/")) or p.source in ("README.md", "README-CLI.md")) \
                or not p.source.endswith(".md") or p.source.endswith(".de.md"):
            continue
        de = DE_TWIN.get(p.source, p.source[:-3] + ".de.md")
        if not os.path.isfile(os.path.join(ROOT, de)):
            continue
        q = Page(p.slug, p.label, GROUPS_DE.get(p.group, p.group), de, "")
        q.lang, q.url, q.alt, q.twin = "de", f"/de/docs/{p.slug}/", p.url, p
        p.alt = q.url
        out.append(q)
    return out


# Hand-written descriptions of the German pages (what a search result shows); a page not listed here takes its first paragraph.
DESC_DE = {
    "extras": "deploys more listet die Zusatzbefehle aus lib/x-*.sh mit je einer Zeile und zeigt, wie man einen eigenen dazulegt.",
    "prs": "deploys prs hält deine offenen Pull Requests in jedem Repo frei von Merge-Konflikten und mergt die grünen (opt-in).",
    "repos": "deploys repos hält die lokalen Checkouts deiner Projekte auf dem Stand von origin/main und meldet die, die dich brauchen.",
    "cloudflare-pages": "Cloudflare Pages in Deploy Center: ein API-Token, Push-Deploys abschalten, ein Selbsttest und Projekte von Hand deployen.",
    "argo-cd": "Argo CD in Deploy Center: Auto-Sync abschalten, Kubernetes-Anwendungen von Hand syncen oder zurückrollen.",
    "cloudflare-workers": "Cloudflare Workers in Deploy Center: Workers Builds bei jedem Push abschalten und Builds von Hand starten.",
    "aws-amplify": "AWS Amplify Hosting in Deploy Center: ein AWS-Profil, Auto-Build je Branch aus und Deploys von Hand.",
    "integrations": "Erweiterungen rund um die deploys-CLI: GitHub Action, Status-Badges, Tageszusammenfassung, Pre-Push-Hook, MCP-Server und Docker-Image.",
    "verify": "Ein Release von Deploy Center prüfen, bevor du es öffnest: SHA-256, codesign und Gatekeeper.",
    "savings": "Mit deploys simulate die Kosten von Auto-Deploy schätzen und mit deploys ledger anzeigen, was bisher gespart wurde.",
    "integrations/hooks": "Ein git-pre-push-Hook, der warnt, wie viele Builds ein Push bei Projekten starten würde, die noch bei jedem Push deployen.",
    "integrations/vercel-shim": "Ein kleines vercel vor der echten CLI, das das Token aus dem Schlüsselbund weitergibt: Eine abgelaufene Anmeldung öffnet keinen Browser mehr.",
    "integrations/badge": "SVG-Status-Badges je Projekt (deployt vor 3 Tagen, 4 Commits warten) und Badges für Fehlerquote, Ersparnis und letzten Deploy. Ohne Server.",
    "integrations/alfred": "Alfred-Script-Filter: Projekte, die bauen, fehlgeschlagen sind oder warten, dazu Kosten, Rollback-Vorschau, Journal und Wächter. Nur lesend.",
    "integrations/raycast": "Eine Raycast-Erweiterung: was wartet, baut und fehlschlug, Kosten, Journal und Zertifikate, und Deploys von Hand, die vorher fragen.",
    "integrations/prompt": "Ein Baustein für Shell-Prompt, tmux, WezTerm, SketchyBar, Hammerspoon, Waybar und das Xfce-Panel: wie viele Projekte fehlschlugen, bauen oder warten, aus einem Cache, ohne den Prompt zu bremsen.",
    "integrations/swiftbar": "Ein Menüleisten-Plugin für SwiftBar und xbar: wie viele Projekte fehlschlugen, bauen oder warten, aus der CLI deploys. Deployt nichts.",
    "integrations/action": "Eine GitHub Action, die mit deploys changed --json auflistet, was sich geändert hat, und nur mit deploy: true die Projekte dieses Repos deployt.",
    "integrations/emacs": "Was fehlschlägt, baut und wartet, warum es nicht live ist und das Build-Log, in Emacs; ein Deploy erst, wenn du yes tippst.",
    "integrations/ide": "Was baut, fehlschlug und wartet, warum es nicht live ist, das Build-Log und is-live, aus den External Tools der JetBrains-IDEs, aus Zed-Tasks und einem Build-System für Sublime Text. Nur lesend.",
    "integrations/devcontainer": "Ein Dev-Container-Feature, das die CLI deploys in Codespaces und andere Dev-Container installiert, geprüft gegen die Prüfsummen des Releases.",
    "integrations/fzf": "Ein Projekt mit fzf auswählen: Fehlgeschlagenes, Bauendes, Wartendes und Live in einer Liste, warum es nicht live ist in der Vorschau, das Log und ein Deploy mit Frage.",
    "integrations/rofi": "Deine Projekte in einem Launcher-Menü unter Linux: warum es nicht live ist, die Seite, das Build-Log und ein Deploy hinter einem zweiten Menü, das auf Nein steht.",
    "integrations/neovim": "Was fehlschlägt, baut und wartet, warum es nicht live ist und das Build-Log, in Neovim; ein Deploy erst nach deiner Bestätigung.",
    "integrations/vscode": "Was gemergt, aber nicht live ist, und ein Deploy von Hand, in VS Code, Cursor und Windsurf. Auf Englisch und Deutsch.",
    "integrations/notify": "Eine tägliche Zusammenfassung (heute live, wartet) an Slack, Discord, Teams, ntfy, Telegram oder per E-Mail, und jeder Deploy, sobald er endet.",
    "integrations/statuspage": "Eine statische Seite „Was wurde wann ausgeliefert“ mit Atom- und JSON-Feed und status.json, für jeden statischen Host.",
    "integrations/digest": "Einmal am Tag, was Coding-Agenten je Projekt gepusht haben, mit einer Freigabe per Klick über einen GitHub-Workflow.",
    "integrations/claude-code": "Das Claude-Code-Plugin: sagt nach einem Push, was wartet, liest fehlgeschlagene Build-Logs und deployt erst nach deinem Ja.",
    "integrations/mcp": "Ein MCP-Server für Claude Code, Cursor und VS Code: was wartet, Release Notes und Build-Logs, Deploys nur, wenn du sie einschaltest.",
    "getting-started": "Deploy Center installieren, mit Homebrew oder von Hand, was es braucht und wie du Vercel, Render und GitHub verbindest.",
    "install-cli": "Die CLI deploys allein installieren, auf macOS, Linux, WSL oder in CI: Skript, Homebrew, Docker und die Variablen für CI.",
    "ci": "Deployen ohne Mac: GitHub-Workflows für den täglichen Deploy, fertige Konfigurationsdateien und Vorlagen für vier Arbeitsweisen.",
    "integrations/docker": "Ein Linux-Image mit der CLI deploys, jq, curl, git und gh, für CI, und eine Cron-Variante, die nur lesende Jobs ausführt.",
    "netlify": "Netlify in Deploy Center: einschalten, Token, Builds bei jedem Push stoppen, von Hand deployen und zurückrollen.",
    "coolify": "Coolify in Deploy Center: einschalten, Instanz und Token, Auto Deploy aus, von Hand deployen und zurückrollen.",
    "auto-deploy": "Auto-Deploy bei Vercel, Render und anderen Hosts ausschalten, damit nicht jeder Push baut, und wieder einschalten.",
    "autofix": "Ein fehlgeschlagener Build geht an eine Claude-Code-Routine, die einen Fix-Pull-Request öffnet. Nichts wird von selbst gemergt.",
    "claude-code": "Deploy Center und Claude Code zusammen: MCP-Server, Plugin, Skills und ein Push-Hinweis, damit der Agent pusht und du deployst.",
    "claude": "Claude in der App: einen Fehler erklären, Release-Notes schreiben, prüfen, ob ein Deploy sicher ist. Aus, bis du es einschaltest.",
    "cli": "Die wichtigsten Befehle der deploys-CLI auf Deutsch: was wartet, deployen, Rollback, Kosten. Maßgeblich ist die englische Doku.",
    "deploy-from-app": "Projekte anhaken, Live deployen drücken, bestätigen: was die App dabei tut und wie du einen Deploy abbrichst.",
    "faq": "Häufige Fragen zu Deploy Center auf Deutsch: Kosten, Daten, Hosts, Claude, Rückweg und Team.",
    "first-start": "Was beim ersten Öffnen von Deploy Center zu sehen ist und was jeder Schritt tut. Nichts davon ändert ein Projekt.",
    "git-hosts": "Wie deploys einen Git-Host nach wartenden Commits fragt: Repo-Name, Funktionen eines Hosts, Token-Regel und Tests.",
    "gitlab": "GitLab als Quelle für wartende Commits und Merge Requests: Token einrichten und was Deploy Center dort liest.",
    "cheat-sheet": "Die deploys-Befehle einer normalen Woche auf einer Seite, zum Drucken oder als PDF: schauen, deployen, Fehler finden, Auto-Deploy und Sperrzeiten.",
    "command-versions": "Mit welcher Version von Deploy Center jeder deploys-Befehl kam, für alle mit einer älteren Version.",
    "glossary": "Die Begriffe von Deploy Center auf Deutsch: Auto-Deploy, Guard, Journal, Preview, Rollback und mehr.",
    "guard": "Der Wächter schaltet Auto-Deploy wieder aus, wenn jemand es einschaltet, und lässt es für eine Weile zu, wenn du es willst.",
    "journal": "Jeder Deploy, jedes Rollback und jeder Abbruch steht in einem Journal auf deinem Mac: ansehen, exportieren, Monatsbericht.",
    "local-sessions": "Der Sitzungszähler zeigt, welche Claude-Code-Sitzungen auf diesem Mac laufen, wie viel sie brauchen und welche hängen.",
    "migrating": "Eine Checkliste für den Umstieg von „jeder Push deployt“ auf „ein Deploy am Tag, wenn du es willst“.",
    "perf": "Der Leistungswächter zeigt, wie voll der Mac ist, und lässt schwere Prüfungen warten, bis wieder Platz ist.",
    "providers": "Wie sich eine Plattform einhängt: eine Datei in providers/, ihre Funktionen, die Metadaten und die Vertragstests.",
    "safe-deploy": "Sicher deployen: Fenster, Freigaben, CI-Prüfung, Seitencheck mit automatischem Rollback und Risiko-Bewertung.",
    "safe-start": "Drei Schritte: erst nur ansehen, dann ein Projekt ändern, dann alle. Jeder Schritt lässt sich zurücknehmen.",
    "scan": "Der Bug-Scan lässt Claude ein Repo durchsuchen und einen Fix-Pull-Request öffnen. Auch der nächtliche Sicherheitscheck.",
    "search": "Das Suchfeld filtert beim Tippen nach Namen, Repos, Notizen, Branch und Commit-Text; Suchen lassen sich speichern.",
    "security-model": "Was Deploy Center liest, speichert und sendet: keine eigenen Server, Keys im Schlüsselbund, nichts ohne Klick.",
    "settings": "Jeder Reiter der Einstellungen mit einem Beispiel: Allgemein, Plattformen, Deploy, Kosten, Claude, iPhone und Team.",
    "team": "Team-Modus ohne Server: gemeinsame Konfiguration im Repo, Beobachter-Modus und eine Zwei-Personen-Regel für Production.",
    "troubleshooting": "Fehlermeldungen von Deploy Center und der deploys-CLI und was dagegen hilft (Kurzfassung, Deutsch).",
    "upgrading": "Was sich nach einem Update von Deploy Center anders verhält, Release für Release, was du vorher und nachher prüfst und wie du einen neuen Standard zurückstellst.",
    "uninstall": "Deinstallieren: was bleibt, wo Keys und Einstellungen liegen, wie du Auto-Deploy zurückholst und Zugänge widerrufst.",
    "iphone": "Die iPhone- und iPad-App: mit dem Mac verbinden, was sie zeigt, mit Face ID deployen und zurückrollen, Mitteilungen, Widgets und Siri.",
    "widgets-ios": "Mac-Widgets und iPhone-App: was sie zeigen, wie sie Daten bekommen und welche Entscheidungen dahinterstehen.",
}
GROUPS_DE = {"Start": "Start", "Using it": "Benutzen", "Hosts": "Hosts", "Reference": "Nachschlagen", "Integrations": "Integrationen"}
# The words around a page, per language.
UI = {
    "en": {"skip": "Skip to content", "docs": "Docs", "guides": "Guides", "guides_url": "/guides/", "menu": "Docs menu",
           "home": "Docs home", "home_crumb": "Home", "home_url": "/", "integrations": "Integrations", "toc": "On this page", "updated": "Last updated",
           "edit": "Edit on GitHub", "search": "Search the docs", "search_ph": "Search docs", "theme": "Switch to light mode",
           "download": "Download", "docs_url": "/docs/", "locale": "en_US"},
    "de": {"skip": "Zum Inhalt springen", "docs": "Doku", "guides": "Anleitungen", "guides_url": "/de/anleitungen/",
           "menu": "Doku-Menü", "home": "Doku-Start", "home_crumb": "Start", "home_url": "/de/", "integrations": "Integrationen", "toc": "Auf dieser Seite",
           "updated": "Zuletzt geändert", "edit": "Auf GitHub bearbeiten", "search": "Die Doku durchsuchen", "search_ph": "Doku durchsuchen",
           "theme": "Zum hellen Modus wechseln", "download": "Herunterladen", "docs_url": "/de/docs/", "locale": "de_DE"},
}
MONTHS_DE = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober",
             "November", "Dezember"]
_md_anchor_cache = {}


def md_anchors(source):
    """The heading ids of a Markdown file (GitHub's rule, outside code fences) and its explicit id="..." anchors."""
    if source not in _md_anchor_cache:
        text = open(os.path.join(ROOT, source), encoding="utf-8").read()
        seen, ids, fence = set(), set(), False
        for line in text.split("\n"):
            if line.lstrip().startswith("```"):
                fence = not fence
                continue
            m = None if fence else re.match(r"^#{1,6}\s+(.*?)\s*#*$", line)
            if m:
                ids.add(slugify(plain(m.group(1)), seen))
        ids.update(re.findall(r'<a\s+(?:id|name)="([^"]+)"', text))
        _md_anchor_cache[source] = ids
    return _md_anchor_cache[source]


def link_rewriter(source, by_source, anchors_of):
    """Return link(url) for Markdown in `source`: docs pages for converted files, GitHub otherwise."""
    src_dir = posixpath.dirname(source)

    def link(url):
        if re.match(r"^[a-z][a-z0-9+.-]*:", url) or url.startswith("//"):
            return url
        path, _, frag = url.partition("#")
        if not path:
            if source in README_SOURCES and frag and frag not in anchors_of(source):
                return f"{REPO}/blob/{BRANCH}/{source}#{frag}"
            if frag and source not in README_SOURCES and source.endswith(".md") and os.path.isfile(os.path.join(ROOT, source)) \
                    and frag not in md_anchors(source):
                raise BuildError(f"{source}: link #{frag} has no heading with that id in the same file")
            return "#" + frag
        target = posixpath.normpath(posixpath.join(src_dir, path))
        if target.startswith(".."):
            raise BuildError(f"{source}: link {url!r} points outside the repo")
        full = os.path.join(ROOT, target)
        if not os.path.exists(full):
            raise BuildError(f"{source}: link {url!r} -> {target} does not exist")
        is_dir = os.path.isdir(full)
        key = target + "/README.md" if is_dir else target
        key = key[2:] if key.startswith("./") else key
        # A folder link in a German page goes to the folder's German README when there is one
        if is_dir and source.endswith(".de.md") and (key[:-3] + ".de.md") in by_source:
            key = key[:-3] + ".de.md"
        page = by_source.get(key)
        if page and (page.source not in README_SOURCES or not frag or frag in anchors_of(page.source)):
            return page.url + (f"#{frag}" if frag else "")
        kind = "tree" if is_dir else "blob"
        return f"{REPO}/{kind}/{BRANCH}/{target}" + (f"#{frag}" if frag else "")

    return link


def readme_part(text, de=False):
    """Getting started: the README's pitch and its install / setup sections (de: the same from README.de.md)."""
    wanted = README_SECTIONS_DE if de else README_SECTIONS
    name = "README.de.md" if de else "README.md"
    parts, cur = {}, None
    for line in text.split("\n"):
        m = re.match(r"^## (.*)$", line)
        if m:
            cur = m.group(1).strip()
            parts[cur] = []
        elif cur:
            # <details><summary>X</summary> folds text on GitHub; on the site it is a sub-heading
            if re.match(r"^\s*</?details>\s*$", line):
                continue
            line = re.sub(r"^\s*<summary>(.*?)</summary>\s*$", r"### \1", line)
            parts[cur].append(line)
    sections = [s for s in wanted if s in parts]
    if wanted[0] not in parts:
        raise BuildError(f"{name}: no '## {wanted[0]}' section for Getting started "
                         f"(update README_SECTIONS{'_DE' if de else ''} in scripts/build-docs.py)")
    pitch = re.search(r"<p[^>]*>\s*<b>([^<]*)</b>\s*<br>(.*?)</p>", text, re.S)
    lead = ""
    if pitch:
        rest = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", pitch.group(2))).strip()
        lead = f"**{pitch.group(1).strip()}** {rest}\n\n"
    md = ("# Erste Schritte\n\n" if de else "# Getting started\n\n") + lead
    for s in sections:
        md += f"## {s}\n" + "\n".join(parts[s]) + "\n"
    if de:
        md += ("## Wie es weitergeht\n\n- [Sicher ausprobieren](docs/SAFE-START.de.md): erst ansehen, dann ein Projekt, dann alle\n"
               "- [CLI auf Deutsch](docs/CLI.de.md): die wichtigsten `deploys`-Befehle\n"
               "- [Fehlerbehebung](docs/TROUBLESHOOTING.de.md), wenn eine Meldung unklar ist\n")
        return md, ["Wie es weitergeht"] + sections
    md += ("## Next steps\n\n- [Try it safely](docs/SAFE-START.md): look first, then one project, then all\n"
           "- [CLI reference](docs/CLI.md): every `deploys` command\n"
           "- [Troubleshooting](docs/TROUBLESHOOTING.md) when a message is unclear\n")
    return md, ["Next steps"] + sections


def help_commands():
    """The command list of `deploys --help`, as Markdown tables per platform."""
    try:
        out = subprocess.run(["bash", os.path.join(ROOT, "deploys"), "--help"], cwd=ROOT,
                             # LC_ALL=C: Python hands children a UTF-8 locale, in which bash 3.2 takes ten times as long.
                             env={**os.environ, "LC_ALL": "C"}, capture_output=True, encoding="utf-8", timeout=60, check=True).stdout
    except (OSError, subprocess.SubprocessError) as e:
        raise BuildError(f"deploys --help failed: {e}") from e
    m = re.search(r"^Commands:\n(.*?)(?=^\S|\Z)", out, re.S | re.M)
    if not m:
        raise BuildError("deploys --help: no Commands: section")
    body = m.group(1).split("\n")
    # the column where descriptions start; a command that runs up to it has one space only
    starts = [m.end(1) + len(m.group(2)) for m in (re.match(r"^(  deploys \S.*?)( {2,})\S", l) for l in body) if m]
    col = max(set(starts), key=starts.count) if starts else 0
    rows = []
    for line in body:
        if not line.strip():
            continue
        m = re.match(r"^  (deploys \S.*?)(?: {2,}(\S.*))?$", line)
        if m and not m.group(2) and col and len(line) > col and line[col - 1] == " " and line[col] != " ":
            rows.append([line[:col].strip(), line[col:].strip()])
        elif m and not line.startswith("   "):
            rows.append([m.group(1).strip(), (m.group(2) or "").strip() or MISSING.get(m.group(1).strip(), "")])
        elif rows:
            rows[-1][1] = (rows[-1][1] + " " + line.strip()).strip()
    if not rows:
        raise BuildError("deploys --help: no commands found")
    groups = {"General": [], "Vercel": [], "Render": [], "Autofix": []}
    for cmd, desc in rows:
        groups[{"vercel": "Vercel", "render": "Render", "autofix": "Autofix"}.get(cmd.split()[1], "General")].append((cmd, desc))
    md = ["## All commands", "",
          "Generated from `deploys --help`, so it always matches the script.", ""]
    for g, items in groups.items():
        if not items:
            continue
        md += [f"### {g} commands", "", "| Command | What it does |", "|---|---|"]
        for cmd, desc in items:
            desc = desc.replace("docs/AUTOFIX.md", "[Autofix](AUTOFIX.md)")  # relative to docs/CLI.md
            md.append(f"| `{cmd.replace('|', chr(92) + '|')}` | {desc.replace('|', chr(92) + '|')} |")
        md.append("")
    return "\n".join(md)


PAGE_LABELS = {}


def build_pages(pages):
    by_source = {p.source: p for p in pages}
    PAGE_LABELS.update({p.url: p.label for p in pages})
    # Getting started has only some README sections; links to the others go to GitHub.
    gs_ids = {src: set() for src in README_SOURCES}
    anchors = lambda src: gs_ids.get(src)
    warm_dates({p.source for p in pages})
    for p in pages:
        src_for_links = p.source
        text = open(os.path.join(ROOT, p.source), encoding="utf-8").read()
        if p.source in README_SOURCES:
            md, kept = readme_part(text, de=p.source == "README.de.md")
            gs_ids[p.source].update(slugify(plain(k), set()) for k in kept)
        elif p.slug == "cli":
            md = text.rstrip("\n") + "\n\n" + help_commands() + "\n"
            p.dates_from = [p.source, "deploys"]
        else:
            md = text
        conv = Converter(link_rewriter(src_for_links, by_source, anchors), p.lang)
        p.body = conv.convert(md)
        p.headings = conv.headings
        p.title = conv.h1 or p.label
        if p.lang == "de":
            p.label = re.split(r"\s*[:(]", p.title)[0].strip() or p.title
        if not p.description:
            paras = [re.sub(r"\s+", " ", re.sub(r"<[^>]+>", "", html.unescape(x))).strip() for x in re.findall(r"<p>(.*?)</p>", p.body, re.S)]
            # A page that starts with its language switch ("Deutsch" / "English") has no description of its own in that line.
            paras = [x for x in paras if x not in ("Deutsch", "English")] or paras
            if p.lang == "de":  # the first paragraph is the note that this is the German version
                paras = [x for x in paras if not x.startswith("Die deutsche Fassung") and not x.startswith("Deutsche Fassung") and not x.startswith("Eine kurze deutsche")] or paras
            p.description = DESC_DE.get(p.slug) or (paras[0] if paras else p.title)
        p.description = short(p.description)
        if p.slug == "faq":
            for q, a in re.findall(r'<h[23] id="[^"]*">(.*?)<a class="anchor".*?</h[23]>\s*(.*?)(?=<h[23] |\Z)', p.body, re.S):
                text = lambda s: re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", s))).strip()
                p.faq.append((text(q), text(a)))
        srcs = getattr(p, "dates_from", [p.source])
        p.updated = max(last_updated(x) for x in srcs)
        p.published = min(first_published(x) for x in srcs)


# ---------------------------------------------------------------- html
def short(s, limit=160):
    """A description of at most `limit` characters: whole sentences if they fill enough of it, else whole words."""
    if len(s) <= limit:
        return s
    end = max((m.end() for m in re.finditer(r"[.!?](?= )", s[:limit + 1])), default=0)
    return s[:end] if end >= 70 else s[:limit].rsplit(" ", 1)[0].rstrip(" ,;:.(") + "…"


def esc(s):
    return html.escape(s, quote=True)


def sidebar(pages, current):
    out = []
    for g in (GROUPS if current.lang == "en" else [GROUPS_DE[x] for x in GROUPS]):
        items = [p for p in pages if p.group == g]
        if not items:
            continue
        out.append(f'<p class="group">{esc(g)}</p><ul>')
        for p in items:
            cur = ' aria-current="page"' if p is current else ""
            out.append(f'<li><a href="{p.url}"{cur}>{esc(p.label)}</a></li>')
        out.append("</ul>")
    return "\n".join(out)


def toc(page):
    if len(page.headings) < 2:
        return ""
    label = UI[page.lang]["toc"]
    items = "".join(f'<li class="l{lvl}"><a href="#{hid}">{esc(text)}</a></li>' for lvl, hid, text in page.headings)
    return (f'<details class="toc" id="toc" open><summary>{label}</summary>'
            f'<nav aria-label="{label}"><p class="group">{label}</p><ul>{items}</ul></nav></details>')


def jsonld(page, crumbs):
    url = BASE + page.url
    org = {"@type": "Organization", "name": "Deploy Center", "url": BASE + "/", "logo": BASE + "/img/icon-192.png"}
    data = [{
        "@context": "https://schema.org",
        "@type": "TechArticle" if page.slug != "" else "CollectionPage",
        "headline": page.title,
        "name": page.title,
        "description": page.description,
        "url": url,
        "mainEntityOfPage": url,
        "inLanguage": page.lang,
        "datePublished": page.published,
        "dateModified": page.updated,
        "author": org,
        "publisher": org,
        "isPartOf": {"@type": "WebSite", "name": "Deploy Center", "url": BASE + "/"},
        "about": {"@type": "SoftwareApplication", "name": "Deploy Center", "operatingSystem": "macOS",
                  "applicationCategory": "DeveloperApplication", "url": BASE + "/"},
    }, {
        "@context": "https://schema.org",
        "@type": "BreadcrumbList",
        "itemListElement": [{"@type": "ListItem", "position": k + 1, "name": name, "item": BASE + href}
                            for k, (name, href) in enumerate(crumbs)],
    }]
    if page.slug == "glossary":   # each term has its own address: /docs/glossary/#rollback
        terms = re.findall(r'<h2 id="([^"]+)">(.*?)<a class="anchor".*?</h2>\s*<p>(.*?)</p>', page.body, re.S)
        flat = lambda s: re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", s))).strip()
        data.append({"@context": "https://schema.org", "@type": "DefinedTermSet", "@id": url, "name": page.title, "url": url,
                     "inLanguage": page.lang, "hasDefinedTerm": [
                         {"@type": "DefinedTerm", "@id": f"{url}#{a}", "url": f"{url}#{a}", "name": flat(t), "description": flat(d),
                          "inDefinedTermSet": url} for a, t, d in terms]})
    if page.faq:
        data.append({"@context": "https://schema.org", "@type": "FAQPage", "mainEntity": [
            {"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}} for q, a in page.faq]})
    return json.dumps(data, ensure_ascii=False).replace("</", "<\\/")


def render(page, pages, assets):
    ui = UI[page.lang]
    crumbs = [(ui["home_crumb"], ui["home_url"]), (ui["docs"], ui["docs_url"])]
    if page.slug:
        integ = ui["integrations"]
        if page.slug.startswith("integrations/"):
            crumbs.append((integ, ui["docs_url"] + "integrations/"))
        crumbs.append((page.label if page.slug != "integrations" else integ, page.url))
    crumb_html = " ".join(
        (f'<li><a href="{h}">{esc(n)}</a></li>' if k < len(crumbs) - 1 else f'<li aria-current="page">{esc(n)}</li>')
        for k, (n, h) in enumerate(crumbs))
    title = page_title(page)
    edit = (f' · <a href="{REPO}/edit/{BRANCH}/{page.source}" rel="noopener">{ui["edit"]}</a>'
            if page.source else "")
    ud = datetime.date.fromisoformat(page.updated)
    updated = (f"{ud:%B} {ud.day}, {ud.year}" if page.lang == "en"  # not %-d: Windows has no such flag
               else f"{ud.day}. {MONTHS_DE[ud.month - 1]} {ud.year}")
    alts = ""
    if page.alt:
        en_url, de_url = (page.url, page.alt) if page.lang == "en" else (page.alt, page.url)
        alts = (f'<link rel="alternate" hreflang="en" href="{BASE}{en_url}">\n<link rel="alternate" hreflang="de" href="{BASE}{de_url}">\n'
                f'<link rel="alternate" hreflang="x-default" href="{BASE}{en_url}">\n')
    search = (f'''<div class="search" role="search">
    <label class="sr" for="q">{ui["search"]}</label>
    <input id="q" type="search" placeholder="{ui["search_ph"]}" autocomplete="off" spellcheck="false" aria-controls="results">
    <div class="sr" id="rstatus" role="status" aria-live="polite"></div>
    <kbd>/</kbd>
    <ul id="results" hidden></ul>
  </div>''')
    toc_html = toc(page)
    return f"""<!doctype html>
<html lang="{page.lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<meta name="description" content="{esc(page.description)}">
<meta name="author" content="Deploy Center">
<meta name="robots" content="index, follow, max-image-preview:large, max-snippet:-1">
<meta name="color-scheme" content="dark light">
<meta name="theme-color" content="#0b0d12" media="(prefers-color-scheme: dark)">
<meta name="theme-color" content="#fbfbfd" media="(prefers-color-scheme: light)">
<link rel="canonical" href="{BASE}{page.url}">
{alts}<meta property="og:type" content="article">
<meta property="og:site_name" content="Deploy Center">
<meta property="og:title" content="{esc(page.title)}">
<meta property="og:description" content="{esc(page.description)}">
<meta property="og:url" content="{BASE}{page.url}">
<meta property="og:image" content="{BASE}/img/og.png">
<meta property="og:image:type" content="image/png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="{OG_ALT}">
<meta property="og:locale" content="{ui["locale"]}">
<meta property="article:published_time" content="{page.published}">
<meta property="article:modified_time" content="{page.updated}">
<meta property="article:author" content="{BASE}/">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="{esc(page.title)}">
<meta name="twitter:description" content="{esc(page.description)}">
<meta name="twitter:image" content="{BASE}/img/og.png">
<meta name="twitter:image:alt" content="{OG_ALT}">
<link rel="icon" href="/img/icon-32.png" sizes="32x32" type="image/png">
<link rel="apple-touch-icon" href="/img/apple-touch-icon.png">
<link rel="manifest" href="/site{".de" if page.lang == "de" else ""}.webmanifest">
<link rel="search" type="application/opensearchdescription+xml" title="Deploy Center" href="/opensearch{".de" if page.lang == "de" else ""}.xml">
<link rel="stylesheet" href="/docs/assets/docs.css?v={assets["docs.css"]}">
<script>document.documentElement.classList.add('js');try{{var t=localStorage.getItem('theme');if(t==='light'||t==='dark')document.documentElement.setAttribute('data-theme',t)}}catch(e){{}}</script>
<script type="application/ld+json">{jsonld(page, crumbs)}</script>
</head>
<body>
<a class="skip" href="#content">{ui["skip"]}</a>
<header class="top"><div class="bar">
  <a class="brand" href="{ui["home_url"]}"><img src="/img/icon-64.png" alt="" width="26" height="26">Deploy Center</a>
  <a class="section" href="{ui["docs_url"]}">{ui["docs"]}</a>
  {search}
  <a class="nav" href="{ui["guides_url"]}">{ui["guides"]}</a>
  <a class="gh" href="{REPO}" rel="noopener">GitHub<span aria-hidden="true"> ★</span></a>
  <button class="theme" type="button" aria-label="{ui["theme"]}" hidden><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4.5"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg></button>
  <a class="dl" href="{REPO}/releases/latest">{ui["download"]}</a>
</div></header>
<div class="layout">
<aside class="side"><details id="sidenav" open><summary>{ui["menu"]}</summary>
<nav aria-label="{ui["docs"]}">
<p class="group"><a href="{ui["docs_url"]}"{' aria-current="page"' if not page.slug else ''}>{ui["home"]}</a></p>
{sidebar(pages, page)}
</nav></details></aside>
<main class="main">
<div class="head">
<nav aria-label="{"Breadcrumb" if page.lang == "en" else "Brotkrumen"}"><ol class="crumbs">{crumb_html}</ol></nav>
<h1 id="content" tabindex="-1">{esc(page.title)}</h1>
<p class="meta">{ui["updated"]} <time datetime="{page.updated}">{updated}</time>{edit}</p>
</div>
{toc_html}
<div class="prose">
{page.body}
</div>
</main>
</div>
<footer><div class="bar">
  <span>Deploy Center · MIT · <a href="/">deploycenter.app</a></span>
  <span><a href="/docs/changelog/">Changelog</a> · <a href="{REPO}/issues" rel="noopener">Issues</a> · <a href="/impressum.html">Impressum</a> · {'<a href="/privacy.html">Privacy</a>' if page.lang == "en" else '<a href="/datenschutz.html">Datenschutz</a>'} </span>
  <span class="fine">{esc(TRADEMARKS)}</span>
</div></footer>
<script src="/docs/assets/docs.js?v={assets["docs.js"]}" defer></script>
</body>
</html>
"""


def page_title(page):
    """<title>: the page, then the brand. A page whose own title names Deploy Center does not get it twice, and a title
    that would run past 60 characters (a search result cuts it there) is shortened at a word."""
    if not page.slug:
        return ("Deploy Center docs: install, CLI, hosts, integrations" if page.lang == "en"
                else "Deploy Center Doku: Installation, CLI, Hosts, Integrationen")
    t = page.title
    full = t if "Deploy Center" in t else f"{t} · Deploy Center " + ("docs" if page.lang == "en" else "Doku")
    if len(full) <= 60:
        return full
    if "Deploy Center" not in t and len(t) <= 60:
        return t
    cut = full[:59].rsplit(" ", 1)[0].rstrip(" ,:;·-")
    return cut + "…"


def index_page_de(pages):
    """/de/docs/: the German pages, by group."""
    p = Page("", "Doku", "", "", "Die deutsche Doku zu Deploy Center, der kostenlosen Mac-App und der deploys-CLI. "
             "Seiten ohne deutsche Fassung sind englisch.")
    p.lang, p.url, p.title = "de", "/de/docs/", "Deploy Center Doku"
    p.alt = "/docs/"
    p.updated = max(x.updated for x in pages)
    p.published = min(x.published for x in pages)
    body = ['<p class="lead">Diese Seiten gibt es auf Deutsch. Alles andere, vor allem die Seiten zu den einzelnen Hosts '
            'und die Integrationen, steht in der <a href="/docs/">englischen Doku</a>.</p>']
    for g in [GROUPS_DE[x] for x in GROUPS]:
        items = [x for x in pages if x.group == g]
        if not items:
            continue
        hid = slugify(g, set())
        p.headings.append((2, hid, g))
        body.append(f'<h2 id="{hid}">{esc(g)}<a class="anchor" href="#{hid}" aria-label="Link zum Abschnitt: {html.escape(g)}">#</a></h2>'
                    '<div class="cards">')
        for x in items:
            body.append(f'<a class="cardlink" href="{x.url}"><b>{esc(x.label)}</b><span>{esc(x.description)}</span></a>')
        body.append("</div>")
    p.body = "\n".join(body)
    return p


def index_page(pages):
    p = Page("", "Docs", "", "", "Documentation for Deploy Center, the free Mac app and deploys CLI that turn off "
             "auto-deploy on Vercel and Render and deploy what changed when you decide.")
    p.url = "/docs/"
    p.title = "Deploy Center docs"
    p.updated = max(x.updated for x in pages)
    p.published = min(x.published for x in pages)
    body = ['<p class="lead">Deploy Center turns off auto-deploy on Vercel and Render and deploys what changed when you '
            'decide: a Mac app, and the <code>deploys</code> CLI it runs, which also works on Linux and in CI.</p>']
    for g in GROUPS:
        items = [x for x in pages if x.group == g]
        hid = slugify(g, set())
        p.headings.append((2, hid, g))
        body.append(f'<h2 id="{hid}">{esc(g)}<a class="anchor" href="#{hid}" aria-label="Link to section: {html.escape(g)}">#</a></h2>'
                    '<div class="cards">')
        for x in items:
            body.append(f'<a class="cardlink" href="{x.url}"><b>{esc(x.label)}</b><span>{esc(x.description)}</span></a>')
        body.append("</div>")
    p.body = "\n".join(body)
    return p


def search_index(pages):
    """One entry per page and per h2/h3 section: title, heading, url, a bit of text."""
    entries = []
    for p in pages:
        parts = re.split(r'(<h[23] id="[^"]+">.*?</h[23]>)', p.body, flags=re.S)
        head, hid = None, None
        for part in parts:
            m = re.match(r'<h[23] id="([^"]+)">(.*?)<a class="anchor"', part, re.S)
            if m:
                hid, head = m.group(1), html.unescape(re.sub(r"<[^>]+>", "", m.group(2)))
                continue
            text = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", part))).strip()
            if not text and not head:
                continue
            entries.append({"p": p.title if p.slug else "Docs", "h": head or "", "u": p.url + (f"#{hid}" if hid else ""),
                            "t": text[:600]})
    return entries + site_entries()


def site_entries():
    """The hand-written pages (guides, blog, calculator, Claude Code page) in the same index, so the
    search on the guides, blog and 404 pages (site/js/site.js) finds them too: title, description and
    the h2 headings as text."""
    entries = []
    for sub in ("guides", "blog", "compare", "de/anleitungen", "de/blog", "de/vergleich"):
        base = os.path.join(SITE, sub)
        if not os.path.isdir(base):
            continue
        for name in sorted(os.listdir(base)):
            path = os.path.join(base, name, "index.html")
            if os.path.isfile(path):
                entries.append(site_entry(path, f"/{sub}/{name}/"))
    for name in ("vercel-build-cost-calculator", "de/vercel-build-kosten-rechner", "claude-code"):
        path = os.path.join(SITE, name, "index.html")
        if os.path.isfile(path):
            entries.append(site_entry(path, f"/{name}/"))
    return [e for e in entries if e]


def site_entry(path, url):
    text = open(path, encoding="utf-8").read()
    t = re.search(r"<title>(.*?)</title>", text, re.S)
    d = re.search(r'<meta name="description" content="([^"]*)"', text)
    if not t:
        return None
    title = re.sub(r"\s*[·|]\s*Deploy Center\s*$", "", html.unescape(t.group(1))).strip()
    art = re.search(r"<article.*?</article>", text, re.S)
    heads = [html.unescape(re.sub(r"<[^>]+>", "", h)).strip()
             for h in re.findall(r"<h2[^>]*>(.*?)</h2>", art.group(0) if art else "", re.S)]
    body = " ".join([html.unescape(d.group(1)) if d else ""] + heads)
    return {"p": title, "h": "", "u": url, "t": re.sub(r"\s+", " ", body).strip()[:600]}


def sync_hand_dates():
    """The pages in site/ written by hand: their <lastmod> in sitemap.xml and the "dateModified"
    of their JSON-LD come from the last commit of the file, so neither is kept up by hand."""
    path = os.path.join(SITE, "sitemap.xml")
    if not os.path.exists(path):
        return
    text = open(path, encoding="utf-8").read()

    warm_dates({os.path.join("site", u.strip("/"), "index.html")
                for u in re.findall(r"<loc>" + re.escape(BASE) + r"(/[^<]*)</loc>", text)
                if not u.startswith(("/docs/", "/de/docs/"))}, created=False)

    def date_of(url_path):
        rel = os.path.join("site", url_path.strip("/"), "index.html")
        return last_updated(rel) if os.path.isfile(os.path.join(ROOT, rel)) else None

    def fix(m):
        if m.group(2).startswith(("/docs/", "/de/docs/")):  # written by this script, with the dates of their sources
            return m.group(0)
        d = date_of(m.group(2))
        if not d:
            return m.group(0)
        page = os.path.join(ROOT, "site", m.group(2).strip("/"), "index.html")
        html_text = open(page, encoding="utf-8").read()
        new = re.sub(r'("dateModified":\s*")\d{4}-\d\d-\d\d"', r"\g<1>" + d + '"', html_text)
        new = re.sub(r'(<meta property="article:modified_time" content=")\d{4}-\d\d-\d\d"', r"\g<1>" + d + '"', new)
        # and the visible "Last updated" / "Zuletzt aktualisiert am", so it says the same as the JSON-LD
        day = datetime.date.fromisoformat(d)
        new = re.sub(r'(Last updated )<time datetime="[^"]*">[^<]*</time>',
                     lambda m: f'{m.group(1)}<time datetime="{d}">{day.day} {day:%B} {day.year}</time>', new)
        new = re.sub(r'(Zuletzt aktualisiert am )<time datetime="[^"]*">[^<]*</time>',
                     lambda m: f'{m.group(1)}<time datetime="{d}">{day.day}. {MONTHS_DE[day.month - 1]} {day.year}</time>', new)
        if new != html_text:
            with open(page, "w", encoding="utf-8") as f:
                f.write(new)
        return f"{m.group(1)}{m.group(2)}</loc><lastmod>{d}</lastmod>"

    new = re.sub(r"(<url><loc>" + re.escape(BASE) + r")(/[^<]*)</loc><lastmod>[^<]*</lastmod>", fix, text)
    if new != text:
        with open(path, "w", encoding="utf-8") as f:
            f.write(new)


def update_sitemap(urls):
    """Replace the docs block in site/sitemap.xml (between markers), leave everything else."""
    path = os.path.join(SITE, "sitemap.xml")
    block = "  <!-- docs: written by scripts/build-docs.py -->\n" + "".join(
        f"  <url><loc>{BASE}{u}</loc><lastmod>{d}</lastmod></url>\n" for u, d in urls) + "  <!-- /docs -->\n"
    if not os.path.exists(path):
        text = '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n</urlset>\n'
    else:
        text = open(path, encoding="utf-8").read()
    # A docs page that is new (or gone) changes the committed sitemap: say so, since check-site only sees the rewritten one.
    before = set(re.findall(r"<loc>" + re.escape(BASE) + r"(/(?:de/)?docs/[^<]*)</loc>", text))
    after = {u for u, _ in urls}
    for verb, diff in (("adds", sorted(after - before)), ("drops", sorted(before - after))):
        if diff:
            print(f"build-docs: site/sitemap.xml {verb} {len(diff)} docs URL{'s' if len(diff) > 1 else ''} "
                  f"({', '.join(diff[:5])}{' …' if len(diff) > 5 else ''}): commit site/sitemap.xml")
    text = re.sub(r"  <!-- docs: written by scripts/build-docs.py -->\n.*?  <!-- /docs -->\n", "", text, flags=re.S)
    # also drop docs URLs someone added by hand, so none is listed twice
    text = re.sub(r"  <url><loc>" + re.escape(BASE) + r"/(?:de/)?docs/[^<]*</loc>.*?</url>\n", "", text)
    if "</urlset>" not in text:
        raise BuildError("site/sitemap.xml has no </urlset>")
    text = text.replace("</urlset>", block + "</urlset>", 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


VERSION_RE = r"\d+\.\d+\.\d+"


# The "Guides" column in the footer of the hand-written pages (site/guides/, site/blog/, the
# calculator, /claude-code/, 404). A new guide goes here once; build-docs writes the list into
# every page that has the column, so no footer is left behind. Order = footer order.
FOOTER_GUIDES = [
    ("/guides/disable-vercel-auto-deploy/", "Disable Vercel auto-deploy"),
    ("/guides/stop-vercel-building-every-push/", "Stop Vercel building every push"),
    ("/guides/vercel-ignored-build-step/", "Vercel Ignored Build Step"),
    ("/guides/render-auto-deploy-off/", "Turn off Render auto-deploy"),
    ("/guides/netlify-stop-builds/", "Stop Netlify builds"),
    ("/guides/vercel-build-minutes-and-build-queue/", "Vercel build minutes and the build queue"),
    ("/guides/deploy-to-vercel-from-github-actions/", "Deploy to Vercel from GitHub Actions"),
    ("/guides/skip-vercel-previews-for-bots-and-agents/", "Skip Vercel previews for bots and agents"),
    ("/guides/ignored-build-step-or-auto-deploy-off/", "Ignored Build Step or auto-deploy off"),
    ("/guides/cloudflare-pages-stop-builds/", "Stop Cloudflare Pages builds"),
    ("/guides/aws-amplify-disable-auto-build/", "Disable AWS Amplify auto-build"),
    ("/guides/digitalocean-app-platform-deploy-on-push/", "Stop DigitalOcean App Platform builds"),
    ("/guides/coolify-auto-deploy-off/", "Coolify: Auto Deploy off"),
    ("/guides/roll-back-vercel-render-deployment/", "Roll back a Vercel or Render deploy"),
    ("/guides/reduce-vercel-costs/", "Reduce Vercel costs"),
    ("/guides/auto-fix-failed-vercel-builds-with-claude/", "Auto-fix failed builds with Claude"),
    ("/guides/deploy-hooks/", "Deploy hooks for any host"),
    ("/claude-code/", "Deploy Center + Claude Code"),
    ("/vercel-build-cost-calculator/", "Build cost calculator"),
    ("/blog/ai-coding-agents-build-bill/", "AI coding agents and your build bill"),
]
# The German twin of a footer guide, where there is one: the footer of the pages under site/de/ links it in German.
FOOTER_GUIDES_DE = {
    "/guides/disable-vercel-auto-deploy/": ("/de/anleitungen/vercel-auto-deploy-abschalten/", "Vercel-Auto-Deploy abschalten"),
    "/guides/stop-vercel-building-every-push/": ("/de/anleitungen/vercel-bei-jedem-push-nicht-bauen/", "Vercel nicht bei jedem Push bauen"),
    "/guides/render-auto-deploy-off/": ("/de/anleitungen/render-auto-deploy-abschalten/", "Render-Auto-Deploy abschalten"),
    "/guides/netlify-stop-builds/": ("/de/anleitungen/netlify-builds-stoppen/", "Netlify-Builds stoppen"),
    "/guides/vercel-build-minutes-and-build-queue/": ("/de/anleitungen/vercel-build-minuten-und-build-warteschlange/", "Vercel-Build-Minuten und Build-Warteschlange"),
    "/guides/deploy-to-vercel-from-github-actions/": ("/de/anleitungen/vercel-aus-github-actions-deployen/", "Aus GitHub Actions auf Vercel deployen"),
    "/guides/skip-vercel-previews-for-bots-and-agents/": ("/de/anleitungen/vercel-vorschauen-fuer-bots-und-agenten-ueberspringen/", "Vercel-Vorschauen für Bots überspringen"),
    "/guides/cloudflare-pages-stop-builds/": ("/de/anleitungen/cloudflare-pages-builds-stoppen/", "Cloudflare-Pages-Builds stoppen"),
    "/guides/aws-amplify-disable-auto-build/": ("/de/anleitungen/aws-amplify-auto-build-abschalten/", "AWS Amplify Auto-Build abschalten"),
    "/guides/digitalocean-app-platform-deploy-on-push/": ("/de/anleitungen/digitalocean-app-platform-builds-stoppen/", "DigitalOcean-App-Platform-Builds stoppen"),
    "/guides/coolify-auto-deploy-off/": ("/de/anleitungen/coolify-auto-deploy-aus/", "Coolify: Auto Deploy aus"),
    "/guides/roll-back-vercel-render-deployment/": ("/de/anleitungen/deploy-zurueckrollen-vercel-render/", "Deploy bei Vercel oder Render zurückrollen"),
    "/guides/reduce-vercel-costs/": ("/de/anleitungen/vercel-kosten-senken/", "Vercel-Kosten senken"),
    "/guides/auto-fix-failed-vercel-builds-with-claude/": ("/de/anleitungen/fehlgeschlagene-builds-mit-claude-autofix/", "Fehlgeschlagene Builds mit Claude fixen"),
    "/guides/deploy-hooks/": ("/de/anleitungen/deploy-hooks-fuer-jeden-hoster/", "Deploy-Hooks für jeden Hoster"),
    "/vercel-build-cost-calculator/": ("/de/vercel-build-kosten-rechner/", "Build-Kosten-Rechner"),
    "/guides/vercel-ignored-build-step/": ("/de/anleitungen/vercel-ignored-build-step/", "Vercel Ignored Build Step"),
    "/guides/ignored-build-step-or-auto-deploy-off/": ("/de/anleitungen/ignored-build-step-oder-auto-deploy-aus/", "Ignored Build Step oder Auto-Deploy aus"),
    "/claude-code/": ("/de/claude-code/", "Deploy Center + Claude Code"),
    "/blog/ai-coding-agents-build-bill/": ("/de/blog/ki-agenten-und-die-build-rechnung/", "KI-Agenten und die Build-Rechnung"),
}
FOOTER_DE_RE = re.compile(r'<footer class="site"(?: lang="en")?><div class="wrap">\n  <div class="cols">\n    <div><h2>(?:Guides|Anleitungen)</h2>.*?</div></footer>', re.S)


def footer_de():
    """The footer of the hand-written German pages: German twins first, then the guides that exist in English only."""
    de = [FOOTER_GUIDES_DE[h] for h, _ in FOOTER_GUIDES if h in FOOTER_GUIDES_DE]
    en = [(h, label) for h, label in FOOTER_GUIDES if h not in FOOTER_GUIDES_DE]
    items = "".join(f'\n      <li><a href="{h}">{html.escape(label)}</a></li>' for h, label in de)
    items += '\n      <li><a href="/de/anleitungen/">Alle Anleitungen</a></li>'
    items += "".join(f'\n      <li><a href="{h}" lang="en">{html.escape(label)}</a></li>' for h, label in en)
    return ('<footer class="site"><div class="wrap">\n  <div class="cols">\n    <div><h2>Anleitungen</h2><ul>' + items +
            '\n    </ul></div>\n    <div><h2>Deploy Center</h2><ul>\n      <li><a href="/de/">Startseite</a></li>'
            '\n      <li><a href="/de/blog/">Blog</a></li>'
            '\n      <li><a href="https://github.com/Pschmetzer/deploy-center/releases/latest">Download für den Mac</a></li>'
            '\n      <li><a href="https://github.com/Pschmetzer/deploy-center">GitHub</a></li>'
            '\n      <li><a href="https://github.com/Pschmetzer/deploy-center/blob/main/CHANGELOG.md" lang="en">Changelog</a></li>'
            '\n      <li><a href="/llms.txt">llms.txt</a></li>\n    </ul></div>'
            '\n    <div><h2>Rechtliches</h2><ul>\n      <li><a href="/impressum.html">Impressum</a></li>'
            '\n      <li><a href="/datenschutz.html">Datenschutz</a></li>\n    </ul></div>\n  </div>'
            '\n  <p class="fine">Deploy Center · kostenlos und Open Source (MIT) · nicht verbunden mit Vercel, Render, Netlify, '
            'Cloudflare, AWS, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Google, Koyeb, Northflank, Clever Cloud, Platform.sh, Deno, GitHub, GitLab oder Anthropic. Claude ist eine Marke von Anthropic.</p>'
            '\n</div></footer>')


FOOTER_GUIDES_RE = re.compile(r"(<div><h2>Guides</h2><ul>)(.*?)(\n *</ul></div>)", re.S)


# The Content-Security-Policy of every page, as a <meta> (GitHub Pages sends no headers). The only
# inline script on a page is the one that sets the theme before the first paint: it is allowed by its
# hash, so a changed script needs this build to run again (check-site.py fails when a hash is stale).
# Nothing else is inline: no style="" attribute, no <style>, no on...= handler.
CSP_TEMPLATE = ("default-src 'self'; script-src 'self'{hashes}; style-src 'self'; img-src 'self' data:; "
                "connect-src 'self'; base-uri 'self'; form-action 'self'; object-src 'none'")
INLINE_SCRIPT_RE = re.compile(r"<script(?![^>]*\b(?:src|type)=)[^>]*>(.*?)</script>", re.S)
CSP_META_RE = re.compile(r'<meta http-equiv="Content-Security-Policy" content="[^"]*">\n?')


def csp_for(text):
    hashes = ""
    for body in INLINE_SCRIPT_RE.findall(text):
        digest = base64.b64encode(hashlib.sha256(body.encode("utf-8")).digest()).decode("ascii")
        hashes += f" 'sha256-{digest}'"
    return CSP_TEMPLATE.format(hashes=hashes)


def sync_csp():
    """Write the Content-Security-Policy <meta> into every page under site/ (docs pages included)."""
    changed = 0
    for dirpath, _, filenames in os.walk(SITE):
        for name in filenames:
            if not name.endswith(".html"):
                continue
            path = os.path.join(dirpath, name)
            text = open(path, encoding="utf-8").read()
            meta = f'<meta http-equiv="Content-Security-Policy" content="{csp_for(text)}">\n'
            body = CSP_META_RE.sub("", text)
            m = re.search(r'<meta charset="utf-8">\n', body)
            if not m:
                raise BuildError(f"{os.path.relpath(path, ROOT)}: no <meta charset> to put the Content-Security-Policy after")
            new = body[:m.end()] + meta + body[m.end():]
            if new != text:
                with open(path, "w", encoding="utf-8") as f:
                    f.write(new)
                changed += 1
    if changed:
        print(f"build-docs: Content-Security-Policy written into {changed} pages")



PIN_LINE = 'PINNED_VERSION=""'


def sync_install_copies(version):
    """site/install/<x.y.z>.sh: install.sh pinned to one release, so a CI job can fetch a script that
    cannot change under it. A release's copy is the script as of its tag, when that script knows about
    pinning; VERSION itself (not yet tagged, or tagged before pinning existed) takes the working copy.
    site/install/ is built, not committed (a tag never changes, so neither does its copy)."""
    src = os.path.join(SITE, "install.sh")
    if not os.path.isfile(src):
        return
    scripts = {}
    tags = subprocess.run(["git", "-C", ROOT, "tag", "--list", "v[0-9]*.[0-9]*.[0-9]*"],
                          capture_output=True, text=True).stdout.split()
    for tag in tags:
        v = tag[1:]
        shown = subprocess.run(["git", "-C", ROOT, "show", f"{tag}:site/install.sh"], capture_output=True, text=True)
        if shown.returncode == 0 and PIN_LINE in shown.stdout and re.fullmatch(VERSION_RE, v):
            scripts[v] = shown.stdout
    if version not in scripts:
        scripts[version] = open(src, encoding="utf-8").read()
    out = os.path.join(SITE, "install")
    if os.path.isdir(out):
        shutil.rmtree(out)
    os.makedirs(out)
    for v, text in sorted(scripts.items()):
        if PIN_LINE not in text:
            raise BuildError("site/install.sh has no PINNED_VERSION line to pin")
        with open(os.path.join(out, f"{v}.sh"), "w", encoding="utf-8") as f:
            f.write(text.replace(PIN_LINE, f'PINNED_VERSION="{v}"', 1))
    print(f"build-docs: install/<version>.sh for {', '.join(sorted(scripts))}")


def sync_footer_guides():
    """Write FOOTER_GUIDES into the footer of every hand-written page that has a Guides column."""
    items = "".join(f'\n      <li><a href="{href}">{html.escape(label)}</a></li>' for href, label in FOOTER_GUIDES)
    items += '\n      <li><a href="/guides/">All guides</a></li>'
    for dirpath, dirnames, filenames in os.walk(SITE):
        if os.path.abspath(dirpath) == os.path.abspath(OUT):
            dirnames[:] = []
            continue
        dirnames[:] = [d for d in dirnames if os.path.join(dirpath, d) != OUT]
        for name in filenames:
            if not name.endswith(".html"):
                continue
            path = os.path.join(dirpath, name)
            text = open(path, encoding="utf-8").read()
            if os.path.relpath(path, SITE).startswith("de" + os.sep):
                # A German page gets the German footer (an English one from an older copy is replaced too)
                new = FOOTER_DE_RE.sub(lambda m: footer_de(), text)
            else:
                new = FOOTER_GUIDES_RE.sub(lambda m: m.group(1) + items + m.group(3), text)
            if new != text:
                with open(path, "w", encoding="utf-8") as f:
                    f.write(new)
                print(f"build-docs: footer guides updated in {os.path.relpath(path, ROOT)}")


def appcast_enclosure(version):
    """(url, length) of the enclosure of <version> in site/appcast.xml, or (None, 0)."""
    path = os.path.join(SITE, "appcast.xml")
    if not os.path.exists(path):
        return None, 0
    for item in re.findall(r"<item>(.*?)</item>", open(path, encoding="utf-8").read(), re.S):
        if f"<sparkle:shortVersionString>{version}</sparkle:shortVersionString>" not in item:
            continue
        m = re.search(r'<enclosure url="(https://[^"]+)" length="(\d+)"', item)
        if m:
            return m.group(1), int(m.group(2))
    return None, 0


def release_day(version):
    """'<time …>20 December 2026</time> · ' for '## <version> - 2026-12-20' in CHANGELOG.md, else ''."""
    path = os.path.join(ROOT, "CHANGELOG.md")
    if not os.path.exists(path):
        return ""
    with open(path, encoding="utf-8") as f:
        m = re.search(r"^## " + re.escape(version) + r" - (\d{4})-(\d\d)-(\d\d)$", f.read(), flags=re.M)
    if not m:
        return ""
    months = ("January February March April May June July August September October November December").split()
    y, mo, d = m.groups()
    return f'<time datetime="{y}-{mo}-{d}">{int(d)} {months[int(mo) - 1]} {y}</time> · '


def sync_site_version(version):
    """Put VERSION into site/index.html: the line under the download button and the JSON-LD.

    scripts/bump.sh does the same, but only from the previous version; this catches any drift.
    """
    if not re.fullmatch(VERSION_RE, version):
        raise BuildError(f"VERSION is not x.y.z: {version!r}")
    path = os.path.join(SITE, "index.html")
    if not os.path.exists(path):
        return
    text = open(path, encoding="utf-8").read()
    new, n1 = re.subn(r'("softwareVersion":\s*")' + VERSION_RE + '"', r"\g<1>" + version + '"', text)
    new, n2 = re.subn(r'(id="version">Version )' + VERSION_RE, r"\g<1>" + version, new)
    if not (n1 and n2):
        raise BuildError("site/index.html: softwareVersion or the Version line is missing")
    # The date of that version, from its heading in CHANGELOG.md; none there, none on the page.
    day = release_day(version)
    new = re.sub(r'(id="version">Version ' + VERSION_RE + r" · )(?:<time [^>]*>[^<]*</time> · )?",
                 lambda m: m.group(1) + day, new)
    # downloadUrl and fileSize in the JSON-LD: the zip of this version, as site/appcast.xml lists it.
    # Before the release is in the appcast, they keep pointing at the previous one.
    zip_url, size = appcast_enclosure(version)
    if zip_url:
        new = re.sub(r'("downloadUrl":\s*")[^"]*"', lambda m: m.group(1) + zip_url + '"', new, count=1)
        mb = f"{size / 1_000_000:.1f} MB"
        if re.search(r'"fileSize":\s*"', new):
            new = re.sub(r'("fileSize":\s*")[^"]*"', lambda m: m.group(1) + mb + '"', new, count=1)
        else:
            new = re.sub(r'("downloadUrl":\s*"[^"]*")', lambda m: m.group(1) + f', "fileSize": "{mb}"', new, count=1)
    if new != text:
        with open(path, "w", encoding="utf-8") as f:
            f.write(new)
        print(f"build-docs: site/index.html now says version {version}")
    path = os.path.join(SITE, "llms.txt")
    if os.path.exists(path):
        text = open(path, encoding="utf-8").read()
        new, n = re.subn(r"(^- Version: )" + VERSION_RE, r"\g<1>" + version, text, flags=re.M)
        if not n:
            raise BuildError("site/llms.txt: the line '- Version: x.y.z' is missing")
        if new != text:
            with open(path, "w", encoding="utf-8") as f:
                f.write(new)
            print(f"build-docs: site/llms.txt now says version {version}")


def llms_full(pages, version):
    """Every docs page as plain text in one file, for AI assistants (llms.txt points here)."""
    out = [f"# Deploy Center documentation (version {version})", "",
           f"> All pages of {BASE}/docs/ as plain text. Generated by scripts/build-docs.py.", ""]
    for p in pages:
        text = re.sub(r"<pre[^>]*>(.*?)</pre>", lambda m: "\n```\n" + m.group(1) + "\n```\n", p.body, flags=re.S)
        text = re.sub(r'<a class="anchor"[^>]*>#</a>', "", text)
        text = re.sub(r"<h([1-6])[^>]*>", lambda m: "\n" + "#" * (int(m.group(1)) + 1) + " ", text)
        text = re.sub(r"<li[^>]*>", "\n- ", text)
        text = re.sub(r"</(p|h[1-6]|tr|ul|ol|blockquote|table)>", "\n", text)
        text = re.sub(r"</t[dh]>", " | ", text)
        text = html.unescape(re.sub(r"<[^>]+>", "", text))
        text = re.sub(r"\n{3,}", "\n\n", text).strip()
        out += [f"## {p.title}", "", f"URL: {BASE}{p.url}", "", text, ""]
    return "\n".join(out)


def main():
    pages = page_list()
    de_pages = german_pages(pages)
    build_pages(pages + de_pages)
    index = index_page(pages)
    index.alt = "/de/docs/"
    index_de = index_page_de(de_pages)
    version = (open(os.path.join(ROOT, "VERSION")).read().strip() if os.path.exists(os.path.join(ROOT, "VERSION")) else "0")
    if version != "0":
        sync_site_version(version)
        sync_install_copies(version)
    sync_footer_guides()
    # ?v= changes only when the file does, so browsers keep the cached copy across commits
    assets = {name: hashlib.sha256(open(os.path.join(ASSETS, name), "rb").read()).hexdigest()[:10]
              for name in ("docs.css", "docs.js")}
    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    os.makedirs(os.path.join(OUT, "assets"))
    for name in os.listdir(ASSETS):
        shutil.copy(os.path.join(ASSETS, name), os.path.join(OUT, "assets", name))
    for name in PICTURES:
        shutil.copy(os.path.join(ROOT, "docs", "images", name), os.path.join(OUT, "assets", name))
    for p in [index] + pages:
        d = os.path.join(OUT, p.slug)
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "index.html"), "w", encoding="utf-8") as f:
            f.write(render(p, pages, assets))
    if os.path.isdir(OUT_DE):
        shutil.rmtree(OUT_DE)
    for p in [index_de] + de_pages:
        d = os.path.join(OUT_DE, p.slug)
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "index.html"), "w", encoding="utf-8") as f:
            f.write(render(p, de_pages, assets))
    # one index per language: a page loads its own, and the other only when a search finds nothing there
    entries = search_index(pages + de_pages)
    for lang in ("en", "de"):
        with open(os.path.join(OUT, f"search-index.{lang}.json"), "w", encoding="utf-8") as f:
            json.dump([e for e in entries if e["u"].startswith("/de/") == (lang == "de")], f, ensure_ascii=False, separators=(",", ":"))
    with open(os.path.join(OUT, "llms-full.txt"), "w", encoding="utf-8") as f:
        f.write(llms_full(pages, version))
    update_sitemap([(x.url, x.updated) for x in [index, index_de] + pages + de_pages])
    sync_hand_dates()
    sync_home_faq()
    sync_page_seo()
    sync_article_ld()
    sync_markdown_twins()
    sync_search_link()
    sync_head_images()
    sync_sitemap_extras()
    sync_blog_feed()
    sync_blog_feed("de/blog", "Deploy Center Blog (Deutsch)", "de")
    sync_changelog_feed()
    sync_changelog_feed(security=True)
    sync_schema_copy()
    sync_csp()
    print(f"build-docs: {len(pages) + 1} pages in site/docs/, {len(de_pages) + 1} in site/de/docs/")


# ---------------------------------------------------------------- what the hand-written pages derive

LD_RE = re.compile(r'(<script type="application/ld\+json">)(.*?)(</script>)', re.S)


def _site_pages():
    """Every hand-written HTML page of site/ (not the generated docs/ and install/)."""
    for dirpath, dirs, files in os.walk(SITE):
        rel_dir = os.path.relpath(dirpath, SITE)
        if rel_dir == "." or rel_dir.split(os.sep)[0] not in ("docs", "install", "img", "css", "js", ".well-known"):
            for name in files:
                if name.endswith(".html"):
                    yield os.path.join(dirpath, name)
        dirs[:] = [d for d in dirs if not (rel_dir == "." and d in ("docs", "install", "img", "css", "js", ".well-known"))]


def _plain_text(fragment):
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", fragment))).strip()


def home_faq_entities(text):
    """The questions and answers of the visible FAQ on the home page: the <details class="q"> blocks."""
    out = []
    for q, a in re.findall(r'<details class="q"[^>]*><summary>(.*?)</summary>\s*<p>(.*?)</p>\s*</details>', text, re.S):
        out.append({"@type": "Question", "name": _plain_text(q),
                    "acceptedAnswer": {"@type": "Answer", "text": _plain_text(a)}})
    return out


def sync_home_faq():
    """The FAQPage JSON-LD of the home page is made from its visible FAQ (Google wants the same text in both)."""
    path = os.path.join(SITE, "index.html")
    if not os.path.exists(path):
        return
    text = open(path, encoding="utf-8").read()
    ents = home_faq_entities(text)
    m = re.search(r'\{"@context": "https://schema.org", "@type": "FAQPage", "mainEntity": ', text)
    if not ents or not m:
        raise BuildError("site/index.html: the FAQ (<details class=\"q\">) or its FAQPage JSON-LD is missing")
    _, end = json.JSONDecoder().raw_decode(text[m.start():])
    new = json.dumps({"@context": "https://schema.org", "@type": "FAQPage", "mainEntity": ents},
                     ensure_ascii=False).replace("</", "<\\/")
    out = text[:m.start()] + new + text[m.start() + end:]
    if out != text:
        with open(path, "w", encoding="utf-8") as f:
            f.write(out)
        print("build-docs: FAQPage JSON-LD of site/index.html made from the visible FAQ")


def _ld_blocks(text):
    """[(match, parsed list)] of the JSON-LD blocks of a page."""
    res = []
    for m in LD_RE.finditer(text):
        try:
            data = json.loads(m.group(2))
        except ValueError:
            continue
        res.append((m, data if isinstance(data, list) else [data]))
    return res


def _howto_steps(text):
    """Numbered steps of a guide: <h2 id="x">1. Title</h2> and the first paragraph after it."""
    steps = []
    for m in re.finditer(r'<h2 id="([^"]+)">\s*(\d+)\.\s*(.*?)</h2>(.*?)(?=<h2 |\Z)', text, re.S):
        hid, num, title, rest = m.groups()
        p = re.search(r"<p[^>]*>(.*?)</p>", rest, re.S)
        steps.append((int(num), hid, _plain_text(title), _plain_text(p.group(1)) if p else ""))
    return steps


def sync_page_seo():
    """author and article times in <head>, a HowTo for guides with numbered steps."""
    for path in _site_pages():
        text = open(path, encoding="utf-8").read()
        if "<title>" not in text or 'name="robots" content="noindex' in text:
            continue
        new = text
        # <meta name="author"> on every page
        if 'name="author"' not in new:
            new = re.sub(r'(<meta name="description" content="[^"]*">\n)', r'\1<meta name="author" content="Deploy Center">\n', new, count=1)
        blocks = _ld_blocks(new)
        article = next((it for _, items in blocks for it in items if it.get("@type") in ("TechArticle", "BlogPosting", "Article")), None)
        if article and article.get("datePublished"):
            tags = [("article:published_time", article["datePublished"]),
                    ("article:modified_time", article.get("dateModified") or article["datePublished"]),
                    ("article:author", BASE + "/")]
            for prop, val in tags:
                line = f'<meta property="{prop}" content="{val}">\n'
                if f'property="{prop}"' in new:
                    new = re.sub(rf'<meta property="{prop}" content="[^"]*">\n', line, new, count=1)
                else:
                    new = re.sub(r'(<meta property="og:locale" content="[^"]*">\n)', lambda m, line=line: m.group(1) + line, new, count=1)
            # a HowTo from numbered <h2> steps (two or more), once
            # German guides live under /de/anleitungen/: without it they never got the HowTo their English twin has
            norm = path.replace(os.sep, "/")
            steps = _howto_steps(new) if ("/guides/" in norm or "/anleitungen/" in norm) else []
            if len(steps) >= 2:
                url = article.get("url") or ""
                how = {"@context": "https://schema.org", "@type": "HowTo", "name": article.get("headline", ""),
                       "description": article.get("description", ""),
                       "step": [{"@type": "HowToStep", "position": i + 1, "name": t, "url": f"{url}#{hid}"}
                                for i, (n, hid, t, tx) in enumerate(steps)]}
                for m, items in _ld_blocks(new):
                    if any(it.get("@type") == "HowTo" for it in items):
                        items = [how if it.get("@type") == "HowTo" else it for it in items]
                        new = new[:m.start(2)] + "\n" + json.dumps(items, indent=1, ensure_ascii=False).replace("</", "<\\/") + "\n" + new[m.end(2):]
                        break
                else:
                    m, items = _ld_blocks(new)[0]
                    items = items + [how]
                    new = new[:m.start(2)] + "\n" + json.dumps(items, indent=1, ensure_ascii=False).replace("</", "<\\/") + "\n" + new[m.end(2):]
        if new != text:
            with open(path, "w", encoding="utf-8") as f:
                f.write(new)
            print(f"build-docs: head and JSON-LD updated in {os.path.relpath(path, ROOT)}")


# ---------------------------------------------------------------- the same pages for machines

# Section of the hand-written articles -> the name of its index page (JSON-LD isPartOf).
ARTICLE_SECTIONS = {"guides": "Guides", "blog": "Blog", "compare": "Comparisons",
                    "de/anleitungen": "Anleitungen", "de/blog": "Blog", "de/vergleich": "Vergleiche"}


def _articles():
    """(section, slug, path, text) of every guide, post and comparison, English and German."""
    for sub in ARTICLE_SECTIONS:
        base = os.path.join(SITE, *sub.split("/"))
        for name in sorted(os.listdir(base)) if os.path.isdir(base) else []:
            path = os.path.join(base, name, "index.html")
            if os.path.isfile(path):
                with open(path, encoding="utf-8") as f:
                    text = f.read()
                if 'name="robots" content="noindex' not in text:
                    yield sub, name, path, text


def article_html(text):
    """What a reader came for: the <article> without breadcrumbs, dates, language switch, download box and link lists."""
    m = re.search(r"<article>(.*?)</article>", text, re.S)
    body = m.group(1) if m else ""
    body = re.sub(r'<p class="(?:crumbs|meta|langnote|reference)">.*?</p>', "", body, flags=re.S)
    return re.split(r'<div class="(?:ctabox|related)">', body)[0].strip()


class _Markdown(HTMLParser):
    """The few tags the articles use, as Markdown. A tag it does not know keeps its text."""

    def __init__(self):
        super().__init__()
        self.out, self.pre, self.lists, self.href, self.row, self.cell = [], False, [], [], None, None
        self.rows = None   # rows of the table so far; None outside a table

    def put(self, s):
        (self.cell if self.cell is not None else self.out).append(s)

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag in ("h1", "h2", "h3", "h4"):
            self.put("\n\n" + "#" * int(tag[1]) + " ")
        elif tag in ("p", "div", "section", "details", "figure") and self.cell is None:
            self.put("\n\n" if not self.lists else " ")
        elif tag == "summary":
            self.put("### ")
        elif tag in ("ul", "ol"):
            self.lists.append([tag, 0])
            if len(self.lists) == 1:
                self.put("\n")
        elif tag == "li":
            top = self.lists[-1] if self.lists else ["ul", 0]
            top[1] += 1
            self.put("\n" + "  " * (len(self.lists) - 1) + (f"{top[1]}. " if top[0] == "ol" else "- "))
        elif tag == "pre":
            self.pre = True
            self.put("\n\n```\n")
        elif tag == "code" and not self.pre:
            self.put("`")
        elif tag in ("b", "strong"):
            self.put("**")
        elif tag == "a":
            self.href.append(a.get("href", ""))
            self.put("[")
        elif tag == "br":
            self.put("\n")
        elif tag == "img" and a.get("alt"):
            self.put(f"(picture: {a['alt']})")
        elif tag == "table":
            self.put("\n\n")
            self.rows = 0
        elif tag == "tr":
            self.row = []
        elif tag in ("td", "th"):
            self.cell = []

    def handle_endtag(self, tag):
        if tag == "pre":
            self.pre = False
            self.put("\n```\n")
        elif tag == "code" and not self.pre:
            self.put("`")
        elif tag in ("b", "strong"):
            self.put("**")
        elif tag in ("ul", "ol") and self.lists:
            self.lists.pop()
            if not self.lists:
                self.put("\n\n")
        elif tag == "a" and self.href:
            href = self.href.pop()
            self.put(f"]({BASE + href if href.startswith('/') else href})")
        elif tag in ("h1", "h2", "h3", "h4", "summary", "caption"):
            self.put("\n\n")
        elif tag in ("td", "th") and self.cell is not None:
            text = re.sub(r"\s+", " ", "".join(self.cell)).strip().replace("|", "\\|")
            self.cell = None
            self.row.append(text)
        elif tag == "tr" and self.row is not None:
            self.put("| " + " | ".join(self.row) + " |\n")
            self.rows += 1
            if self.rows == 1:
                self.put("|" + " --- |" * len(self.row) + "\n")
            self.row = None
        elif tag == "table":
            self.rows = None
            self.put("\n")

    def handle_data(self, data):
        if self.pre:
            self.put(data)
        elif self.rows is None or self.cell is not None or data.strip():
            self.put(re.sub(r"\s+", " ", data))


def to_markdown(fragment):
    p = _Markdown()
    p.feed(fragment)
    p.close()
    parts = re.split(r"(```\n.*?\n```)", "".join(p.out), flags=re.S)
    clean = [x if x.startswith("```") else re.sub(r"\n{3,}", "\n\n", re.sub(r"[ \t]*\n[ \t]?(?! )", "\n", x)) for x in parts]
    return re.sub(r"\n{3,}```", "\n\n```", "".join(clean)).strip() + "\n"


def sync_markdown_twins():
    """<page>/index.md next to every guide, post and comparison, and a <link> to it: the same text without the frame,
    for assistants and scripts. Built, not committed."""
    n = 0
    for sub, name, path, text in _articles():
        updated = re.search(r'"dateModified":\s*"([^"]+)"', text)
        md = to_markdown(article_html(text))
        head = f"<!-- {BASE}/{sub}/{name}/" + (f" · {updated.group(1)}" if updated else "") + " · made by scripts/build-docs.py -->\n\n"
        with open(path[:-len("html")] + "md", "w", encoding="utf-8") as f:
            f.write(head + md)
        link = f'<link rel="alternate" type="text/markdown" href="/{sub}/{name}/index.md">\n'
        if link not in text:
            new = re.sub(r'(<link rel="manifest"[^>]*>\n)', lambda m: link + m.group(1), text, count=1)
            with open(path, "w", encoding="utf-8") as f:
                f.write(new)
        n += 1
    print(f"build-docs: index.md next to {n} guides, posts and comparisons")


def sync_article_ld():
    """JSON-LD of the articles: the section they belong to, what they are about, and which parts read well aloud."""
    for sub, _name, path, text in _articles():
        for m, items in _ld_blocks(text):
            art = next((it for it in items if it.get("@type") in ("TechArticle", "BlogPosting", "Article")), None)
            if not art:
                continue
            blog = sub.endswith("blog")
            art["isPartOf"] = {"@type": "Blog" if blog else "CollectionPage", "name": f"Deploy Center: {ARTICLE_SECTIONS[sub]}", "url": f"{BASE}/{sub}/"}
            art.setdefault("about", {"@type": "SoftwareApplication", "name": "Deploy Center", "url": f"{BASE}/"})
            if 'class="answer"' in text:
                art["speakable"] = {"@type": "SpeakableSpecification", "cssSelector": ["h1", ".answer"]}
            new = text[:m.start(2)] + "\n" + json.dumps(items, indent=1, ensure_ascii=False).replace("</", "<\\/") + "\n" + text[m.end(2):]
            if new != text:
                with open(path, "w", encoding="utf-8") as f:
                    f.write(new)
            break


# The preview picture of each part of the site (scripts/og-images.mjs draws them) and its alt text, English and German.
OG_PARTS = {
    "guides": ("Deploy Center guides: stop builds nobody asked for. Vercel, Render, Netlify, Cloudflare and more.",
               "Deploy Center Anleitungen: Builds stoppen, die keiner wollte. Vercel, Render, Netlify, Cloudflare und mehr."),
    "compare": ("Deploy Center comparisons: which way fits your setup? Switches, scripts, schedules and tools side by side.",
                "Deploy Center Vergleiche: Welcher Weg passt zu dir? Schalter, Skripte, Zeitpläne und Tools nebeneinander."),
    "blog": ("Deploy Center blog: deploying on purpose. Builds, coding agents, freezes and rollbacks.",
             "Deploy Center Blog: Mit Absicht deployen. Builds, Coding-Agenten, Sperrzeiten und Rollbacks."),
    "docs": ("Deploy Center docs: the app, the CLI and every host.", "Deploy Center Doku: die App, die CLI und jeder Host."),
    "calculator": ("Build cost calculator: what does auto-deploy cost you?", "Build-Kosten-Rechner: Was kostet dich Auto-Deploy?"),
}
OG_FOLDERS = {"guides": "guides", "de/anleitungen": "guides", "compare": "compare", "de/vergleich": "compare", "blog": "blog",
              "de/blog": "blog", "docs": "docs", "de/docs": "docs", "vercel-build-cost-calculator": "calculator",
              "de/vercel-build-kosten-rechner": "calculator"}


def sync_head_images():
    """og:image and twitter:image of the part a page belongs to, with an alt text that says what is on it; and the sharp
    icon (SVG) for browsers that take one."""
    docs = [os.path.join(d, f) for d, _, files in os.walk(OUT) for f in files if f.endswith(".html")]
    for path in [*_site_pages(), *docs]:
        with open(path, encoding="utf-8") as f:
            text = new = f.read()
        rel = os.path.relpath(path, SITE).replace(os.sep, "/")
        de = rel.startswith("de/")
        part = OG_FOLDERS.get("/".join(rel.split("/")[:2 if de else 1]))
        if part:
            url, alt = f"{BASE}/img/og-{part}{'-de' if de else ''}.png", html.escape(OG_PARTS[part][de])
            new = new.replace(f"{BASE}/img/og.png", url)
            new = re.sub(r'(<meta (?:property="og|name="twitter):image:alt" content=")[^"]*', lambda m: m.group(1) + alt, new)
        if "/img/icon.svg" not in new:
            new = re.sub(r'(<link rel="icon" href=")', '<link rel="icon" href="/img/icon.svg" type="image/svg+xml">\n\\1', new, count=1)
        if new != text:
            with open(path, "w", encoding="utf-8") as f:
                f.write(new)


def sync_search_link():
    """The browser can offer the site search in its address bar (OpenSearch): one <link> per page, in its language."""
    for path in _site_pages():
        with open(path, encoding="utf-8") as f:
            text = f.read()
        if 'rel="search"' in text:
            continue
        de = '<html lang="de"' in text
        link = ('<link rel="search" type="application/opensearchdescription+xml" title="Deploy Center" '
                f'href="/opensearch{".de" if de else ""}.xml">\n')
        new = re.sub(r'(<link rel="manifest"[^>]*>\n)', lambda m: link + m.group(1), text, count=1)
        if new != text:
            with open(path, "w", encoding="utf-8") as f:
                f.write(new)


def sync_sitemap_extras():
    """The language versions (xhtml:link) and the larger pictures (image:image) of each page in the sitemap, read
    from the page itself, so they never differ from its hreflang links and its <img> tags."""
    path = os.path.join(SITE, "sitemap.xml")
    if not os.path.exists(path):
        return
    with open(path, encoding="utf-8") as f:
        text = f.read()

    def fix(m):
        entry = re.sub(r"<xhtml:link [^>]*/>|<image:image>.*?</image:image>", "", m.group(0))
        page = os.path.join(SITE, m.group(1).strip("/"), "index.html") if m.group(1).endswith("/") else os.path.join(SITE, m.group(1).strip("/"))
        if not os.path.isfile(page):
            return entry
        with open(page, encoding="utf-8") as f:
            src = f.read()
        extra = "".join(f'<xhtml:link rel="alternate" hreflang="{lang}" href="{href}"/>'
                        for lang, href in re.findall(r'<link rel="alternate" hreflang="([^"]+)" href="([^"]+)">', src))
        seen = []
        for tag in re.findall(r"<img [^>]*>", src):
            url, width = re.search(r'src="(/?[^":]+)"', tag), re.search(r'width="(\d+)"', tag)
            if url and width and int(width.group(1)) >= 300 and url.group(1) not in seen:
                seen.append(url.group(1))
        # a relative address is only used on the home page
        extra += "".join(f"<image:image><image:loc>{BASE}/{u.lstrip('/')}</image:loc></image:image>" for u in seen)
        return entry.replace("</url>", extra + "</url>")

    new = re.sub(r"<url><loc>" + re.escape(BASE) + r"(/[^<]*)</loc>.*?</url>", fix, text)
    for ns, url in (("xhtml", "http://www.w3.org/1999/xhtml"), ("image", "http://www.google.com/schemas/sitemap-image/1.1")):
        if f"xmlns:{ns}=" not in new:
            new = re.sub(r"<urlset ([^>]*)>", lambda m, ns=ns, url=url: f'<urlset {m.group(1)} xmlns:{ns}="{url}">', new, count=1)
    if new != text:
        with open(path, "w", encoding="utf-8") as f:
            f.write(new)


def sync_blog_feed(sub="blog", title="Deploy Center blog", lang=None):
    """site/blog/feed.xml (Atom) from the posts, and the <link rel="alternate"> in the blog pages. Built, not committed.
    The German blog (site/de/blog) gets its feed the same way: one generator, no feed kept by hand."""
    blog = os.path.join(SITE, *sub.split("/"))
    if not os.path.isdir(blog):
        return
    posts = []
    for name in sorted(os.listdir(blog)):
        path = os.path.join(blog, name, "index.html")
        if not os.path.isfile(path):
            continue
        text = open(path, encoding="utf-8").read()
        article = next((it for _, items in _ld_blocks(text) for it in items if it.get("@type") in ("TechArticle", "BlogPosting", "Article")), None)
        if not article:
            continue
        posts.append({"url": f"{BASE}/{sub}/{name}/", "title": article.get("headline", name), "summary": article.get("description", ""),
                      "published": article.get("datePublished", ""), "updated": article.get("dateModified") or article.get("datePublished", ""),
                      # the whole post, so a feed reader shows more than one sentence; addresses made absolute
                      "content": re.sub(r'(href|src)="/', rf'\1="{BASE}/', article_html(text))})
    if not posts:
        return
    posts.sort(key=lambda p: p["published"], reverse=True)
    updated = max(p["updated"] for p in posts)
    entries = "".join(
        f"  <entry>\n    <title>{html.escape(p['title'])}</title>\n    <link href=\"{p['url']}\"/>\n    <id>{p['url']}</id>\n"
        f"    <published>{p['published']}T00:00:00Z</published>\n    <updated>{p['updated']}T00:00:00Z</updated>\n"
        f"    <summary>{html.escape(p['summary'])}</summary>\n    <content type=\"html\">{html.escape(p['content'])}</content>\n  </entry>\n" for p in posts)
    xml_lang = f' xml:lang="{lang}"' if lang else ""
    feed = (f'<?xml version="1.0" encoding="utf-8"?>\n<feed xmlns="http://www.w3.org/2005/Atom"{xml_lang}>\n'
            f'  <title>{html.escape(title)}</title>\n  <link href="{BASE}/{sub}/feed.xml" rel="self"/>\n  <link href="{BASE}/{sub}/"/>\n'
            f'  <id>{BASE}/{sub}/</id>\n  <updated>{updated}T00:00:00Z</updated>\n  <author><name>Deploy Center</name></author>\n{entries}</feed>\n')
    with open(os.path.join(blog, "feed.xml"), "w", encoding="utf-8") as f:
        f.write(feed)
    link = f'<link rel="alternate" type="application/atom+xml" title="{html.escape(title)}" href="/{sub}/feed.xml">\n'
    pages = [os.path.join(blog, "index.html")] + [os.path.join(blog, n, "index.html") for n in sorted(os.listdir(blog))]
    for path in pages:
        if not os.path.isfile(path):
            continue
        text = open(path, encoding="utf-8").read()
        if 'type="application/atom+xml"' in text:
            continue
        manifest = '<link rel="manifest" href="/site.de.webmanifest">\n' if '/site.de.webmanifest' in text else '<link rel="manifest" href="/site.webmanifest">\n'
        new = text.replace(manifest, manifest + link, 1)
        if new != text:
            with open(path, "w", encoding="utf-8") as f:
                f.write(new)
    print(f"build-docs: {sub}/feed.xml with {len(posts)} post(s)")


SECURITY_RE = re.compile(r"\b(security|secur\w*|keychain|secret\w*|token\w*|vulnerab\w*|CVE-\d+|leak\w*|mask\w*|passcode|Face ID|jailbr\w*|signature|signed)\b", re.I)
# "Tokens" as what Claude costs or counts (or the colors of the website), not as a key. Only these words are taken out
# before SECURITY_RE looks: a line that also speaks of a key still counts.
TOKEN_USE_RE = re.compile(
    r"\b(?:costs|fewer) tokens\b|\btokens?(?= (?:counts?|cap|bar|limits|usage|per (?:run|model|project|day|session))\b)"
    r"|\btokens(?=,? (?:and )?(?:an )?estimate| \(input)|\bruns and tokens\b|(?<=context, )tokens\b|\bcolor tokens\b|\btokens\.css\b"
    r"|\bToken-(?:Kosten|Verbrauch)\b", re.I)


def security_line(text):
    """Whether a changelog line belongs into security.xml."""
    return bool(SECURITY_RE.search(TOKEN_USE_RE.sub("", text)))


def sync_changelog_feed(limit=20, security=False):
    """site/docs/changelog/feed.xml (Atom): one entry per release of CHANGELOG.md, newest first, with its first lines.
    Watching the repo tells of every commit; this feed tells of releases only. Built, not committed.
    With security=True: site/security.xml, only the releases with a security-relevant line and only those lines, for
    IT teams that watch security fixes. MDM.md links it."""
    src = os.path.join(ROOT, "CHANGELOG.md")
    out_dir = SITE if security else os.path.join(SITE, "docs", "changelog")
    if not os.path.isfile(src) or not os.path.isdir(out_dir):
        return
    releases, cur = [], None
    for line in open(src, encoding="utf-8"):
        m = re.match(r"^## (\d+\.\d+\.\d+) - (\d{4}-\d{2}-\d{2})\s*$", line)
        if m:
            cur = {"version": m.group(1), "date": m.group(2), "items": []}
            releases.append(cur)
        elif line.startswith("## "):
            cur = None
        elif cur is not None and line.startswith("- "):
            # Markdown to plain text: links keep their words, code keeps its text.
            t = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", line[2:].strip()).replace("`", "").replace("**", "")
            if not security or security_line(t):
                cur["items"].append(t)
    if security:
        releases = [r for r in releases if r["items"]]
    releases = releases[:limit]
    if not releases:
        return
    def entry(r):
        url = f"https://github.com/Pschmetzer/deploy-center/releases/tag/v{r['version']}"
        body = "\n".join(f"<li>{html.escape(t)}</li>" for t in r["items"][:12])
        more = f"<p>… and {len(r['items']) - 12} more: {BASE}/docs/changelog/</p>" if len(r["items"]) > 12 else ""
        return (f"  <entry>\n    <title>Deploy Center {r['version']}</title>\n    <link href=\"{url}\"/>\n    <id>{url}</id>\n"
                f"    <updated>{r['date']}T00:00:00Z</updated>\n"
                f"    <content type=\"html\">{html.escape('<ul>' + body + '</ul>' + more)}</content>\n  </entry>\n")
    if security:
        feed = ('<?xml version="1.0" encoding="utf-8"?>\n<feed xmlns="http://www.w3.org/2005/Atom">\n'
                f'  <title>Deploy Center security releases</title>\n  <link href="{BASE}/security.xml" rel="self"/>\n'
                f'  <link href="{BASE}/docs/changelog/"/>\n  <id>{BASE}/security.xml</id>\n'
                f'  <updated>{releases[0]["date"]}T00:00:00Z</updated>\n  <author><name>Deploy Center</name></author>\n'
                + "".join(entry(r) for r in releases) + "</feed>\n")
        with open(os.path.join(SITE, "security.xml"), "w", encoding="utf-8") as f:
            f.write(feed)
        print(f"build-docs: security.xml with {len(releases)} release(s)")
        return
    feed = ('<?xml version="1.0" encoding="utf-8"?>\n<feed xmlns="http://www.w3.org/2005/Atom">\n'
            f'  <title>Deploy Center releases</title>\n  <link href="{BASE}/docs/changelog/feed.xml" rel="self"/>\n  <link href="{BASE}/docs/changelog/"/>\n'
            f'  <id>{BASE}/docs/changelog/</id>\n  <updated>{releases[0]["date"]}T00:00:00Z</updated>\n  <author><name>Deploy Center</name></author>\n'
            + "".join(entry(r) for r in releases) + "</feed>\n")
    with open(os.path.join(out_dir, "feed.xml"), "w", encoding="utf-8") as f:
        f.write(feed)
    page = os.path.join(out_dir, "index.html")
    if os.path.isfile(page):
        text = open(page, encoding="utf-8").read()
        link = '<link rel="alternate" type="application/atom+xml" title="Deploy Center releases" href="/docs/changelog/feed.xml">\n'
        if "/docs/changelog/feed.xml" not in text:
            text = text.replace("</head>", link + "</head>", 1)
            with open(page, "w", encoding="utf-8") as f:
                f.write(text)
    print(f"build-docs: docs/changelog/feed.xml with {len(releases)} release(s)")


def sync_schema_copy():
    """docs/deploy-center.schema.json also at https://deploycenter.app/schema/deploy-center.schema.json: a stable URL with
    the right content type, and no GitHub rate limit for editors that fetch it. Built, not committed."""
    src = os.path.join(ROOT, "docs", "deploy-center.schema.json")
    if not os.path.isfile(src):
        return
    d = os.path.join(SITE, "schema")
    os.makedirs(d, exist_ok=True)
    shutil.copy(src, os.path.join(d, "deploy-center.schema.json"))
    print("build-docs: schema/deploy-center.schema.json")
    # The status page's config and its status.json, so editors validate statuspage.json and readers of status.json
    # have a contract.
    for name, out in (("statuspage.schema.json", "statuspage.schema.json"), ("status.schema.json", "statuspage-status.schema.json")):
        src = os.path.join(ROOT, "integrations", "statuspage", name)
        if os.path.isfile(src):
            shutil.copy(src, os.path.join(d, out))
    # What `deploys … --json` answers, one schema per command (tests/json-schema-tests.sh holds them to the real answers).
    for src in sorted(glob.glob(os.path.join(ROOT, "docs", "schema", "*.schema.json"))):
        shutil.copy(src, os.path.join(d, os.path.basename(src)))


if __name__ == "__main__":
    try:
        main()
    except BuildError as e:
        print(f"build-docs: {e}", file=sys.stderr)
        sys.exit(1)
