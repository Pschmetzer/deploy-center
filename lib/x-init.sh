# shellcheck shell=bash
# lib/x-init.sh — `deploys init`: a repo made ready for Deploy Center: its deploy-center.json and the rule for coding agents.
#
#   deploys init [<folder>]            what the repo has, what is missing, and the command that adds each
#   deploys init config [<folder>]     the deploy-center.json, on stdout (from this Mac's settings, like `team init`)
#   deploys init agents                the rule block for AGENTS.md, on stdout
#   --json                             {repo, folder, items: [{file, state, command}]}
#
# It writes nothing itself: the commands it shows do (>> and >), and you see the text before. The rule block is the one of
# docs/AGENT-RULES.md. A vercel.json ignoreCommand is only named: whether a push may build is your decision, not this command's.
# x-command: init | makes a repo ready: which of deploy-center.json and the AGENTS.md rule is missing, and the text of both; writes nothing | deploys init [<folder>] | config [<folder>] | agents [--json]

init_agents_block() {
  cat <<'MD'
## Deploys (Deploy Center)

Git auto-deploy is off on this project's hosts. A push does not go live; a person deploys.

- Never run `vercel --prod`, `vercel deploy`, `netlify deploy`, `render deploy` or any other host command that deploys.
  Deploys go only through `deploys`, and only when the user says so for that project in this conversation.
  "Push", "commit" or "fix the build" is not that OK.
- Never turn auto-deploy back on and never change deploy settings.
- After a push run `deploys changed --json` and tell the user in one line what is waiting.
- A failed build: run `deploys status --json`, then `deploys logs <project>`, and find the first error. Fix it if the cause is in
  the code. A missing env var, secret, quota or outage: change nothing, say what to set. Never paste secrets.
- When the user says deploy: `deploys deploy <project> --wait --yes`, one project, then report.
MD
}

# init_repo <folder>: sets INIT_TOP (the top of the git repo) and INIT_REPO (owner/name, or empty when the remote is not on GitHub).
init_repo() {
  local u
  INIT_TOP="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || die "$1 is no git repo. Usage: deploys init [<folder>]"
  u="$(git -C "$INIT_TOP" remote get-url origin 2>/dev/null)" || u=""
  INIT_REPO="$(sed -nE 's#^(https?://([^/@]*@)?|ssh://git@|git@)github\.com[:/]([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)/?$#\3#p' <<<"$u")"; INIT_REPO="${INIT_REPO%.git}"
}

# init_items: stdin nothing; one JSON line per file of INIT_TOP: {file, state: there|missing|look, note, command}.
init_items() {
  local q f n cfg="" rule="" ig; q="$(printf '%q' "$INIT_TOP")"
  for f in deploy-center.json .deploy-center.json; do [ ! -f "$INIT_TOP/$f" ] || cfg="$f"; done
  if [ -n "$cfg" ]; then
    if team_validate "$INIT_TOP/$cfg" >/dev/null 2>&1; then jq -nc --arg f "$cfg" '{file:$f, state:"there", note:"", command:""}'
    else jq -nc --arg f "$cfg" --arg c "deploys team validate $q/$cfg" '{file:$f, state:"look", note:"has mistakes", command:$c}'; fi
  elif [ -z "$INIT_REPO" ]; then jq -nc '{file:"deploy-center.json", state:"missing", note:"origin is not on GitHub: write it by hand (docs/TEAM.md)", command:""}'
  else
    n="$(team_init_json "$INIT_REPO" 2>/dev/null | jq '(.projects // {}) | length' 2>/dev/null)" || n=0
    if [ "${n:-0}" = 0 ]; then jq -nc --arg r "$INIT_REPO" '{file:"deploy-center.json", state:"missing", note:"no project of \($r) is known here yet", command:"deploys list"}'
    else jq -nc --arg q "$q" --argjson n "$n" '{file:"deploy-center.json", state:"missing", note:"\($n) project\(if $n == 1 then "" else "s" end) of this repo", command:"deploys init config \($q) > \($q)/deploy-center.json"}'; fi
  fi
  for f in AGENTS.md CLAUDE.md; do [ ! -f "$INIT_TOP/$f" ] || ! grep -qE 'deploys (changed|deploy)|Deploy Center' "$INIT_TOP/$f" || rule="$f"; done
  if [ -n "$rule" ]; then jq -nc --arg f "$rule" '{file:$f, state:"there", note:"the rule for coding agents", command:""}'
  else jq -nc --arg q "$q" '{file:"AGENTS.md", state:"missing", note:"the rule for coding agents: a push does not deploy", command:"deploys init agents >> \($q)/AGENTS.md"}'; fi
  if [ -f "$INIT_TOP/vercel.json" ]; then
    ig="$(jq -r '.ignoreCommand // empty' "$INIT_TOP/vercel.json" 2>/dev/null)" || ig=""
    [ -n "$ig" ] || jq -nc '{file:"vercel.json", state:"look", note:"no ignoreCommand: only of use while a push still builds (guide: vercel ignoreCommand)", command:""}'
  fi
}

x_init_main() {
  local act="" dir="" out usage="Usage: deploys init [<folder>] | config [<folder>] | agents [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      config|agents) if [ -z "$act$dir" ]; then act="$1"; else dir="$1"; fi ;;
      --json) json=1 ;;
      -h|--help) echo "  $usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$dir" ] || die_usage "$usage"; dir="$1" ;;
    esac
    shift
  done
  if [ "$act" = agents ]; then [ -z "$dir" ] || die_usage "$usage"; init_agents_block; return 0; fi
  init_repo "${dir:-.}"
  if [ "$act" = config ]; then
    [ -n "$INIT_REPO" ] || die "origin of $INIT_TOP is not on GitHub: write the file by hand (docs/TEAM.md)"
    team_init_json "$INIT_REPO"; return
  fi
  out="$(init_items | jq -sc .)"
  if [ "${json:-0}" = 1 ]; then jq --arg r "$INIT_REPO" --arg d "$INIT_TOP" '{repo:(if $r == "" then null else $r end), folder:$d, items:.}' <<<"$out"; return 0; fi
  echo "${INIT_REPO:-$INIT_TOP}"
  jq -r '.[] | "  \(.state | if . == "there" then "ok     " elif . == "look" then "look   " else "missing" end)  \(.file)\(if .note != "" then ": " + .note else "" end)" + (if .command != "" then "\n             \(.command)" else "" end)' <<<"$out"
  echo "Nothing was written. Look at a text first: the same command without its > part prints it."
}
