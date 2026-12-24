# shellcheck shell=bash
# lib/x-actions-audit.sh — `deploys actions-audit`: risky patterns in the GitHub Actions workflows of your repos.
#
#   deploys actions-audit [--repo <owner/repo>]... [--exit-zero] [--json]
#
# For each project's GitHub repo (or each --repo), every .yml/.yaml file in .github/workflows (no limit) is read with gh and
# searched line by line. Problems: `permissions: write-all`; `pull_request_target` together with a checkout of the pull
# request's own code (the "pwn request": untrusted code runs with the repo's secrets); and untrusted text from an
# event (an issue or pull request title or body, a branch name, a commit message) put straight into a `run:` script,
# where it can inject shell commands (pass it through env: instead). Warnings: no `permissions:` anywhere in the file
# (the token gets the repo's default, often write), and third-party actions not pinned to a commit SHA (actions/* and
# github/* are left out). The findings of a file are kept in actions-audit-cache.json while its content is unchanged.
# Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Reads only: nothing is changed.
# Sourced by deploys; uses all_json, CONFIG_DIR, atomic_write, die, die_usage, json.
# x-command: actions-audit | risky GitHub Actions workflows: write-all, pwn requests, script injection, unpinned actions | deploys actions-audit [--repo <owner/repo>]... [--exit-zero] [--json]

# aa_scan: a workflow file on stdin to {problems: [...], warnings: [...]}. Pure but for grep, awk and jq.
aa_scan() {
  local y
  y="$(tr -d '\r')"
  {
    grep -qE '^[[:space:]]*permissions:' <<<"$y" || printf 'warning\tno permissions: block: the token gets the repo default (often write)\n'
    grep -qE '^[[:space:]]*permissions:[[:space:]]*["'"'"']?write-all' <<<"$y" && printf 'problem\tpermissions: write-all\n'
    if grep -qE 'pull_request_target' <<<"$y" && grep -qE '^[[:space:]]*ref:.*(github\.event\.pull_request\.head\.(sha|ref)|github\.head_ref|refs/pull/)' <<<"$y"; then
      printf 'problem\tpull_request_target checks out the pull request code: it runs with the repo secrets\n'
    fi
    # Untrusted event text inside run: (on the run: line or in its block), not in env:/with: values.
    awk '
      { line = $0; ind = match(line, /[^ ]/) - 1 }
      inrun && line ~ /[^ ]/ && ind <= runind { inrun = 0 }
      /^[ ]*(- )?run:/ { inrun = 1; runind = match(line, /[^ -]/) - 1; if (line ~ /run:[ ]*[|>]/) next }
      inrun || /^[ ]*(- )?run:/ {
        if (match(line, /\$\{\{[ ]*github\.(head_ref|event\.(issue|pull_request|comment|review|review_comment|discussion|head_commit|commits)[^}]*\.(title|body|message|name|email|label|ref|label)s?)[ ]*\}\}/)) {
          s = substr(line, RSTART, RLENGTH); gsub(/[ ]+/, "", s)
          # pull_request.base.* names the target branch of the repo itself, not text of the author
          if (s !~ /\.base\./) print "problem\tuntrusted " s " in a run: script (pass it through env:)"
        }
      }' <<<"$y" | sort -u
    # A workflow of run: steps only has no uses: line, which is not an error.
    { grep -oE '^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*["'"'"']?[^"'"'"' #]+' <<<"$y" || true; } | sed -E 's/^[^:]*uses:[[:space:]]*["'"'"']?//' | sort -u | while IFS= read -r a; do
      case "$a" in ./*|docker://*|actions/*|github/*) continue ;; esac
      [[ "${a##*@}" =~ ^[0-9a-f]{40}$ ]] && continue
      printf 'warning\t%s is not pinned to a commit\n' "$a"
    done
  } | jq -Rnc '[inputs | select(length > 0) | split("\t")] | {problems: [.[] | select(.[0] == "problem") | .[1]], warnings: [.[] | select(.[0] == "warning") | .[1]]}'
}

# aa_from <rows: [{repo, projects, workflows: [{file, problems, warnings}]}|{repo, projects, unreadable:true}]>: the
# report. Pure.
aa_from() {
  jq -c '
    [ .[] | select(.unreadable | not)
      | .workflows |= sort_by([-(.problems | length), -(.warnings | length), .file])
      | . + {problems: ([.workflows[].problems | length] | add // 0), warnings: ([.workflows[].warnings | length] | add // 0)} ] as $r
    | {repos: ($r | sort_by([-.problems, -.warnings, .repo])),
       problems: ([$r[].problems] | add // 0), warnings: ([$r[].warnings] | add // 0),
       unreadable: [.[] | select(.unreadable) | .repo]}' <<<"$1"
}

aa_print() {
  jq -r 'if (.repos | length) == 0 then "No GitHub repo to check." else
    "GitHub Actions workflows, most problems first: \(.problems) problem\(if .problems == 1 then "" else "s" end), \(.warnings) warning\(if .warnings == 1 then "" else "s" end)",
    (.repos[] | "  \(.repo)  " + (if (.workflows | length) == 0 then "no workflow" else "\(.workflows | length) workflow\(if (.workflows | length) == 1 then "" else "s" end), \(.problems) problem\(if .problems == 1 then "" else "s" end), \(.warnings) warning\(if .warnings == 1 then "" else "s" end)" end),
      (.workflows[] | select((.problems + .warnings | length) > 0) | "    \(.file)",
        (.problems[] | "      PROBLEM  \(.)"), (.warnings[0:8][] | "      warning  \(.)"), (if (.warnings | length) > 8 then "      and \((.warnings | length) - 8) more warning(s): --json lists all" else empty end))) end,
    (if (.unreadable | length) > 0 then "Not readable: \(.unreadable | join(", "))" else empty end),
    (if .problems > 0 then "Fix them in the workflow files (GitHub'"'"'s guide: security hardening for GitHub Actions). Nothing was changed here." else empty end)' <<<"$1"
}

x_actions_audit_main() {
  local zero=0 repos="" all rows="[]" r ps list wf f sha k body found cache cf err keep="[]" out usage="Usage: deploys actions-audit [--repo <owner/repo>]... [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/repo"; repos="$repos$2 "; shift ;;
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys actions-audit reads the workflows with gh: install it and run gh auth login"
  if [ -n "$repos" ]; then
    all="$(tr ' ' '\n' <<<"$repos" | jq -Rnc '[inputs | select(length > 0) | {repo: ., projects: []}] | unique_by(.repo | ascii_downcase)')"
  else
    all="$(x_all_json)" || true
    jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    all="$(jq -c '[map(select((.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))) | group_by(.repo | ascii_downcase)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}]' <<<"$all")"
  fi
  err="$(mktemp)"
  cf="$CONFIG_DIR/actions-audit-cache.json"
  # The rules are part of the cache key: a file that did not change is read again after an update with new rules.
  rv="$(declare -f aa_scan | cksum | cut -d' ' -f1)"
  cache="$(jq -c 'if type == "object" then . else {} end' "$cf" 2>/dev/null)" || cache=""
  [ -n "$cache" ] || cache="{}"
  while IFS=$'\x1f' read -r r ps; do
    [ -n "$r" ] || continue
    if ! gh api "repos/$r" --jq .full_name >/dev/null 2>&1; then
      rows="$(jq -c --arg r "$r" --argjson ps "$ps" '. + [{repo: $r, projects: $ps, unreadable: true}]' <<<"$rows")"
      continue
    fi
    # A repo without .github/workflows answers 404: no workflow.
    list="$(gh api "repos/$r/contents/.github/workflows" --jq '[.[]? | select(.type == "file" and (.name | test("\\.ya?ml$"))) | [.name, .sha] | join("\u001f")] | .[]' 2>"$err")" || {
      list=""
      # only "not found" means no workflow; any other failure leaves the repo unchecked
      grep -qE 'Not Found|HTTP 404' "$err" || { rows="$(jq -c --arg r "$r" --argjson ps "$ps" '. + [{repo: $r, projects: $ps, unreadable: true}]' <<<"$rows")"; continue; }
    }
    wf="[]"
    while IFS=$'\x1f' read -r f sha; do
      [ -n "$f" ] || continue
      k="$r@$sha@$rv"; keep="$(jq -c --arg k "$k" '. + [$k]' <<<"$keep")"
      found="$(jq -c --arg k "$k" '.[$k] // empty' <<<"$cache")"
      if [ -z "$found" ]; then
        body="$(gh api "repos/$r/contents/.github/workflows/$f" --jq '.content // empty' 2>/dev/null | tr -d '\n' | base64 -d 2>/dev/null)" || body=""
        found=""; [ -z "$body" ] || found="$(aa_scan <<<"$body")"
        if [ -n "$found" ]; then cache="$(jq -c --arg k "$k" --argjson v "$found" '. + {($k): $v}' <<<"$cache")"
        else found='{"problems":[],"warnings":["the file could not be read, so it was not checked"]}'; fi
      fi
      wf="$(jq -c --arg f "$f" --argjson v "$found" '. + [{file: $f} + $v]' <<<"$wf")"
    done <<<"$list"
    rows="$(jq -c --arg r "$r" --argjson ps "$ps" --argjson w "$wf" '. + [{repo: $r, projects: $ps, workflows: $w}]' <<<"$rows")"
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$all")
  rm -f "$err"
  # Of the repos read now, only the findings of files as they are now are kept; other repos keep theirs.
  cache="$(jq -c --argjson keep "$keep" --argjson read "$(jq -c '[.[] | select(.unreadable | not) | .repo]' <<<"$rows")" \
    'with_entries(select(.key as $k | ($keep | index($k)) or ($read | index($k | sub("@.*$"; "")) | not)))' <<<"$cache")"
  mkdir -p "$CONFIG_DIR" 2>/dev/null && printf '%s\n' "$cache" | atomic_write "$cf" 2>/dev/null || true
  out="$(aa_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else aa_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}
