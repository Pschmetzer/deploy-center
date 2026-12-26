#!/bin/bash
# before-deploy.sh — Claude Code PreToolUse hook (plugin deploy-center). When Claude is about to run a command that
# starts a deploy or a rollback (`deploys deploy`, `deploys deploy-changed --yes`, `deploys rollback`, a platform's
# deploy through deploys) or changes anything else through deploys, Claude Code is told to ask the user first. For a
# deploy the question carries what a check reads:
#   Deploy Center: app-web goes to production. Risk: yellow (a lockfile changed). Deploy window: closed (Friday freeze).
#
# It never allows anything: the answer is "ask" (or nothing), so the user's own permission rules cannot be loosened by
# it, and it never denies. Read-only: it calls `deploys risk <project> --json`, `deploys window --json` and
# `deploys park check <project> --json` (a commit parked as "not yet"), nothing else, and gives up after DEPLOYS_HOOK_TIMEOUT seconds (default 8). Commands that only read and the dry runs
# the CLI honours pass without a word. It always exits 0.
#
# Off with the plugin option deploy_gate, or DEPLOYS_DEPLOY_GATE=off. Input: the hook JSON on stdin (tool_input.command).
# Env: DEPLOYS               the CLI to call (default: the app bundle, then deploys on PATH)
#      DEPLOYS_HOOK_TIMEOUT  seconds to wait for each read (default 8)

input="$(cat)"
for v in "${DEPLOYS_DEPLOY_GATE:-}" "${CLAUDE_PLUGIN_OPTION_DEPLOY_GATE:-}"; do
  case "$v" in off|false|0|no) exit 0 ;; esac
done
# Without jq nothing below can read the command: rather than let a deploy pass unasked, every call that names deploys or a
# rule of the gate is asked with a fixed question (the words after "command", so a folder called deploys does not count).
if ! command -v jq >/dev/null 2>&1; then
  case "$input" in
    *'"command"'*deploys*|*'"command"'*DEPLOYS_MCP_*|*'"command"'*DEPLOY_GATE*)
      printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"Deploy Center: jq is not installed, so this deploys command cannot be checked. It may deploy, roll back or lift a safeguard. Confirm only if the user asked for it."}}' ;;
  esac
  exit 0
fi
cmd="$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null)"
# A write to the files that hold the deploy window, rules and ignore list (sed -i, >, tee, mv, rm ...) is asked too:
# it would lift a freeze as well as `deploys freeze clear` does.
# Also the safety files: readonly (observer mode: removing it turns it off), providers.json (which hosts are on) and
# mcp-starts.json (the MCP server's hourly deploy count: removing it resets the cap).
dirs='(deploys|[$][{]?DEPLOYS_CONFIG[}]?"?)'
# A config folder of one's own (DEPLOYS_CONFIG), written out in the command.
[ -z "${DEPLOYS_CONFIG:-}" ] || dirs="($dirs|$(printf '%s' "${DEPLOYS_CONFIG%/}" | sed 's/[][\.*^$()+?{}|]/\\&/g')\"?)"
guarded="$dirs/((window|rules|ignored|overrides|vercel-repos|schedule|providers|mcp-starts|mcp-policy)\.json|readonly([^A-Za-z0-9._-]|\$))"
if printf '%s' "$cmd" | grep -Eq "$guarded" && printf '%s' "$cmd" | grep -Eq '(>|sed[[:space:]]+(-[a-z]*i)|tee|(^|[[:space:];&|(])(rm|mv|cp|truncate|install|ln|unlink)[[:space:]]|perl[[:space:]]+-[a-z]*i|jq[[:space:]].*-i)'; then
  jq -cn '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision: "ask",permissionDecisionReason:"Deploy Center: this changes the deploy window, rules or ignore list on disk, which can lift a freeze. Confirm only if the user asked for it."}}'
  exit 0
fi
# Setting one of the MCP server's write rules (DEPLOYS_MCP_CONFIRM=client, DEPLOYS_MCP_ALLOW_DEPLOY=1, a higher cap, a
# wider allowlist) or switching this gate off, in a command, a `claude mcp add -e ...` or a JSON written by echo: the
# server would then deploy without asking the human, so the human is asked here.
mcp_rules='(^|[^A-Za-z0-9_${])(DEPLOYS_MCP_(ALLOW_DEPLOY|CONFIRM|MAX_DEPLOYS|MAX_PER_HOUR|ALLOW_PROJECTS|ALLOW_REPOS)|DEPLOYS_DEPLOY_GATE|CLAUDE_PLUGIN_OPTION_DEPLOY_GATE)[\\"'"'"']{0,2}[[:space:]]*[=:]'
if printf '%s' "$cmd" | grep -Eq "$mcp_rules"; then
  jq -cn '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision: "ask",permissionDecisionReason:"Deploy Center: this sets a write rule of the deploys MCP server or the deploy gate (who confirms a deploy, how many, which projects). Confirm only if the user asked for it."}}'
  exit 0
fi
case "$cmd" in *deploys*) ;; *) exit 0 ;; esac
# shellcheck source=deploys-call.sh
. "$(dirname "$0")/deploys-call.sh"
deploys_call "$cmd"
[ -n "$DC_SUB" ] && [ "$DC_DRY" = 0 ] || exit 0
if [ "$DC_SUB" = weaken ]; then
  jq -cn --arg w "$DC_WEAKEN" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision: "ask",permissionDecisionReason:("Deploy Center: this " + $w + ", a safeguard of your deploys. Confirm only if the user asked for it.")}}'
  exit 0
fi

if [ "$DC_SUB" = write ]; then
  # Not more than plain words of the command go into the question.
  case "$DC_WEAKEN" in *[!A-Za-z0-9._:\ \(\)/-]*) DC_WEAKEN="a command" ;; esac
  jq -cn --arg w "$DC_WEAKEN" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision: "ask",permissionDecisionReason:("Deploy Center: deploys " + $w + " changes something (it is refused in observer mode). Confirm only if the user asked for it.")}}'
  exit 0
fi

what="a deploy to production"
[ "${DC_PREVIEW:-0}" != 1 ] || what="a preview deploy"
[ "$DC_SUB" != rollback ] || what="a rollback"
if [ "$DC_SUB" = deploy-changed ]; then what="a deploy of every project that has changes waiting"
elif [ -n "$DC_PROJECT" ]; then what="$what of $DC_PROJECT"; fi
note=""

bin="$(deploys_bin)"
# A rollback: name the target and what is live, from the CLI's dry run. Only with a CLI whose help names
# `rollback --dry-run`: an older one would take the flag for nothing and roll back.
if [ -n "$bin" ] && [ "$DC_SUB" = rollback ] && [ -n "$DC_PROJECT" ]; then
  tmp="$(mktemp -d 2>/dev/null)" || tmp=""
  if [ -n "$tmp" ]; then
    trap 'rm -rf "$tmp"' EXIT
    limit="${DEPLOYS_HOOK_TIMEOUT:-8}"; case "$limit" in ''|*[!0-9]*) limit=8 ;; esac
    if run_limited "$limit" "$tmp/help" "$bin" help && grep -Eq '^[[:space:]]*deploys rollback <p>.*--dry-run' "$tmp/help" \
       && run_limited "$limit" "$tmp/roll" "$bin" rollback "$DC_PROJECT" --dry-run --json; then
      r="$(jq -r 'def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:60];
            if type == "object" and .started == false and .known == true and (.target.id | type) == "string" then
              "Goes back to: \((.target.sha // .target.id) | clean | .[0:12])" +
              (if (.target.createdAt | type) == "number" then " from \(.target.createdAt | floor | strftime("%Y-%m-%d %H:%M")) UTC" else "" end) +
              (if (.target.liveId | type) == "string" then ". Live now: \(.target.liveId | clean)" else "" end) + "."
            else empty end' "$tmp/roll" 2>/dev/null)"
      [ -z "$r" ] || note="$note $r"
    fi
  fi
fi
if [ -n "$bin" ] && [ "$DC_SUB" != rollback ]; then
  tmp="$(mktemp -d 2>/dev/null)" || tmp=""
  if [ -n "$tmp" ]; then
    trap 'rm -rf "$tmp"' EXIT
    limit="${DEPLOYS_HOOK_TIMEOUT:-8}"; case "$limit" in ''|*[!0-9]*) limit=8 ;; esac
    if [ -n "$DC_PROJECT" ] && run_limited "$limit" "$tmp/risk" "$bin" risk "$DC_PROJECT" --json; then
      r="$(jq -r 'if type == "object" and (.level | type) == "string" then
            "Risk: \(.level)" + (if (.reasons | type) == "array" and (.reasons | length) > 0 then " (" + ([.reasons[].text | tostring | gsub("[\\x00-\\x1f\\x7f]"; " ")] | join("; ") | .[0:200]) + ")" else "" end) + "."
          else empty end' "$tmp/risk" 2>/dev/null)"
      [ -z "$r" ] || note="$note $r"
    fi
    # The CLI does not hold a preview to the deploy window.
    if [ "${DC_PREVIEW:-0}" != 1 ] && run_limited "$limit" "$tmp/window" "$bin" window --json; then
      w="$(jq -r 'if type == "object" and .configured == true then
            (if .denied == true then "Deploy window: closed (\(.reason // "closed" | tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:120]))." else "Deploy window: open." end)
          else empty end' "$tmp/window" 2>/dev/null)"
      [ -z "$w" ] || note="$note $w"
    fi
    if [ -n "$DC_PROJECT" ] && [ "${DC_PREVIEW:-0}" != 1 ] && run_limited "$limit" "$tmp/park" "$bin" park check "$DC_PROJECT" --json; then
      k="$(jq -r '[.parked[]? | select(.state == "waiting") | "\(.sha | tostring | .[0:7]) \(.reason // "")" | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:120]]
            | if . == [] then empty else "Parked, and this deploy takes it: \(.[0:3] | join("; "))." end' "$tmp/park" 2>/dev/null)"
      [ -z "$k" ] || note="$note $k"
    fi
  fi
fi

jq -cn --arg what "$what" --arg note "$note" --arg p "$DC_PROJECT" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "ask",
    permissionDecisionReason: ("Deploy Center: this is " + $what + "." + $note + " Confirm only if the user asked for it" + (if $p != "" then " (/deploy-center:deploys-precheck " + $p + " shows the full check)" else "" end) + ".")
  }
}'
exit 0
