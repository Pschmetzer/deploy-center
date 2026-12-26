# shellcheck shell=bash
# lib/x-practice.sh — `deploys practice`: a small example project to try deploy, rollback and autofix on, without
# touching a real one.
#
#   deploys practice [<name>] [--dir <folder>] [--json]     what it would create (nothing is changed)
#   deploys practice [<name>] [--dir <folder>] --yes        create it
#
# It creates three things: a folder with a tiny static site, a private GitHub repository of that name under your own
# account (with gh) and a Vercel project that is linked to it. It starts no build and no deploy, never writes into a
# folder that has something in it and never takes a repository that is already there. Sourced by deploys; uses
# require_write, valid_project, team_q, vercel_call, die, die_usage, json.
# x-command: practice | a small example project (private repo and Vercel project) to try deploy, rollback and autofix safely | deploys practice [<name>] [--dir <folder>] [--yes] [--json]

PRACTICE_USAGE='Usage: deploys practice [<name>] [--dir <folder>] [--yes] [--json]'

# practice_files <folder> <name>: the site. The build fails when index.html has no heading: break it to try autofix.
practice_files() {
  mkdir -p "$1" || return 1
  cat > "$1/index.html" <<HTML
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$2</title>
<h1>Version 1</h1>
<p>A practice project of Deploy Center. Change the heading, push, and deploy it.</p>
</html>
HTML
  cat > "$1/build.js" <<'JS'
// The build: copy the page to public/. Without a heading it fails, which is how you try autofix.
const fs = require("fs");
const page = fs.readFileSync("index.html", "utf8");
if (!/<h1>[^<]+<\/h1>/.test(page)) {
  console.error("build.js: index.html needs a heading like <h1>Version 2</h1>");
  process.exit(1);
}
fs.mkdirSync("public", { recursive: true });
fs.writeFileSync("public/index.html", page);
JS
  printf '{\n  "name": "%s",\n  "private": true,\n  "scripts": { "build": "node build.js" }\n}\n' "$2" > "$1/package.json"
  printf 'public/\n.vercel\n' > "$1/.gitignore"
  cat > "$1/README.md" <<MD
# $2

A practice project: nothing depends on it. Delete the repository and the Vercel project when you are done.

1. **Deploy:** change the heading in \`index.html\`, commit, push, then \`deploys deploy $2 --yes\`.
2. **Rollback:** deploy a second version, then \`deploys rollback $2 --yes\` puts the first one back.
3. **Autofix:** delete the \`<h1>\` line, commit, push and deploy. The build fails; see the Deploy Center docs on autofix.

With \`deploys vercel autodeploy-off $2\` a push builds nothing by itself, so only your own click does.
MD
}

# practice_left <what exists already>: the message of a step that failed half way.
practice_left() { [ -z "$1" ] || echo "Already there: $1. Delete it before you try again, or take another name." >&2; }

x_practice_main() {
  local name="" dir="" yes="" owner repo body out err made=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      --dry-run|-n) ;;
      --json) json=1 ;;
      --dir) [ -n "${2:-}" ] || die_usage "--dir takes a folder"; dir="$2"; shift ;;
      -h|--help) echo "$PRACTICE_USAGE"; return 0 ;;
      -*) die_usage "Unknown option $1. $PRACTICE_USAGE" ;;
      *) [ -z "$name" ] || die_usage "$PRACTICE_USAGE"; name="$1" ;;
    esac
    shift
  done
  name="${name:-deploy-practice}"
  # What GitHub and Vercel both take: lower case letters, digits and hyphens.
  case "$name" in -*|*-|*[!a-z0-9-]*) die_usage "A practice project name has lower case letters, digits and hyphens: $name" ;; esac
  [ "${#name}" -le 60 ] || die_usage "A practice project name is at most 60 characters."
  dir="${dir:-$HOME/$name}"
  case "$dir" in -*) dir="./$dir" ;; esac

  if [ -z "$yes" ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg n "$name" --arg d "$dir" '{name:$n, dir:$d, created:false}'; return 0; fi
    echo "This would create, and nothing else:"
    echo "  a folder      $dir  (a tiny static site)"
    echo "  a repository  $name  (private, under your GitHub account)"
    echo "  a project     $name  on Vercel, linked to that repository"
    echo "No build and no deploy is started. Create it: deploys practice $name --yes"
    return 0
  fi

  require_write "practice"
  command -v gh >/dev/null 2>&1 || die "practice needs the GitHub CLI (gh): https://cli.github.com, then gh auth login"
  command -v git >/dev/null 2>&1 || die "practice needs git"
  # Everything that can say no is asked before anything is made.
  if [ -e "$dir" ] && { [ ! -d "$dir" ] || [ -n "$(ls -A "$dir" 2>/dev/null)" ]; }; then die "$dir is there and not empty. Take another folder with --dir."; fi
  owner="$(gh api user --jq .login 2>/dev/null)" || die "gh is not logged in. Run: gh auth login"
  case "$owner" in ''|*[!A-Za-z0-9-]*) die "Could not read your GitHub login. Run: gh auth status" ;; esac
  repo="$owner/$name"
  ! gh api "repos/$repo" >/dev/null 2>&1 || die "The repository $repo exists already: practice takes no repository that is there. Try another name."
  team_q >/dev/null || exit 1   # not logged in to Vercel, or several teams: said before anything exists

  practice_files "$dir" "$name" || die "Could not write into $dir"
  made="the folder $dir"
  { git -C "$dir" init -q && git -C "$dir" symbolic-ref HEAD refs/heads/main && git -C "$dir" add -A \
      && git -C "$dir" commit -q -m "A practice project for Deploy Center"; } >/dev/null \
    || { practice_left "$made"; die "git could not commit in $dir. Is your name and email set? git config --global user.email"; }
  gh repo create "$repo" --private --source "$dir" --remote origin --push >/dev/null \
    || { practice_left "$made"; die "Could not create the repository $repo"; }
  made="$made, the repository $repo"

  body="$(mktemp)"; err="$(mktemp)"
  jq -nc --arg n "$name" --arg r "$repo" '{name:$n, gitRepository:{type:"github", repo:$r}}' > "$body"
  if ! out="$(vercel_call /v11/projects --method POST --input "$body" 2>"$err")" || ! jq -e '.id' >/dev/null 2>&1 <<<"$out"; then
    cat "$err" >&2; rm -f "$body" "$err"; practice_left "$made"
    die "Vercel did not create the project. Is the Vercel GitHub app allowed to see $repo? You can also import it at https://vercel.com/new"
  fi
  rm -f "$body" "$err"

  if [ "${json:-0}" = 1 ]; then jq -nc --arg n "$name" --arg d "$dir" --arg r "$repo" '{name:$n, dir:$d, repo:$r, created:true}'; return 0; fi
  echo "Created: $dir, the private repository $repo and the Vercel project $name. No build was started."
  echo "First deploy: deploys deploy $name --yes   (the three exercises are in $dir/README.md)"
}
