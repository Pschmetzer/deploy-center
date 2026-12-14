# shellcheck shell=bash
# lib/x-repo-hygiene.sh — `deploys repo-hygiene`: do the projects' repos have the files every repo should have?
#
#   deploys repo-hygiene [--repo <owner/name>]... [--json]
#
# For every project's GitHub repo (`deploys list`; or the --repo ones), gh reads the repo (private, archived) and the
# file names in its root and in .github/ (docs/ too, where GitHub also looks for CODEOWNERS and SECURITY.md). Looked
# for: a README, a LICENSE (public repos: without one nobody may use the code), a SECURITY.md (public repos: where to
# report a hole), CODEOWNERS (who reviews what), a Dependabot or Renovate config (dependencies that update themselves)
# and a .gitignore. Archived repos are skipped. The repos missing most first; a repo that cannot be read is listed.
# Reads only. Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: repo-hygiene | README, LICENSE, SECURITY.md, CODEOWNERS, Dependabot or Renovate config and .gitignore in each project's repo | deploys repo-hygiene [--repo <owner/name>]... [--json]

# rh_from <rows: [{repo, projects, info: {private, archived}|null, files: ["README.md", ".github/dependabot.yml", ...]}]>: the report. Pure.
rh_from() {
  jq -c '
    def has($re): any(.files[]; ascii_downcase | test($re));
    [ .[] | select(.info != null and (.info.archived | not)) | . as $r
      | [{key: "readme", label: "README", ok: has("^(docs/|\\.github/)?readme(\\.[a-z]+)?$"), public: false},
         {key: "license", label: "LICENSE", ok: has("^(licen[cs]e|copying)(\\.[a-z]+)?$"), public: true},
         {key: "security", label: "SECURITY.md", ok: has("^(docs/|\\.github/)?security(\\.[a-z]+)?$"), public: true},
         {key: "codeowners", label: "CODEOWNERS", ok: has("^(docs/|\\.github/)?codeowners$"), public: false},
         {key: "updates", label: "Dependabot or Renovate config", ok: has("^\\.github/dependabot\\.ya?ml$|^(\\.github/)?renovate\\.json5?$|^\\.renovaterc(\\.json5?)?$"), public: false},
         {key: "gitignore", label: ".gitignore", ok: has("^\\.gitignore$"), public: false}]
        | map(select(($r.info.private | not) or (.public | not))) as $items
      | {repo: $r.repo, projects: $r.projects, private: $r.info.private,
         have: [$items[] | select(.ok) | .key], missing: [$items[] | select(.ok | not) | {key, label}], checked: ($items | length)} ] as $repos
    | {repos: ($repos | sort_by(-(.missing | length), .repo)),
       complete: ([$repos[] | select((.missing | length) == 0)] | length),
       archived: [.[] | select(.info != null and .info.archived) | .repo],
       unreadable: [.[] | select(.info == null and (.repo // "") != "") | .repo],
       noRepo: ([.[] | select((.repo // "") == "")] | length)}' <<<"$1"
}

rh_print() {
  if [ "$(jq '.repos | length' <<<"$1")" = 0 ]; then
    echo "No readable GitHub repo among the projects."
  else
    jq -r '
      "Repo hygiene, the repos missing most first (\(.complete) of \(.repos | length) complete):",
      (.repos[] | "  \(.repo)\(if .private then " (private)" else "" end)  \(.checked - (.missing | length))/\(.checked)" + (if (.missing | length) > 0 then "  missing: \([.missing[].label] | join(", "))" else "  complete" end))' <<<"$1"
  fi
  jq -r 'if (.archived | length) > 0 then "Archived, skipped: \(.archived | join(", "))" else empty end,
         if (.unreadable | length) > 0 then "Not readable (no access): \(.unreadable | join(", "))" else empty end' <<<"$1"
  jq -e 'any(.repos[]; (.missing | length) > 0)' <<<"$1" >/dev/null && echo "Add the missing files in each repo (GitHub: Insights → Community standards helps with some). Nothing was changed here."
  return 0
}

x_repo_hygiene_main() {
  local repos_arg=() all repos rows="[]" r ps info files f d out usage="Usage: deploys repo-hygiene [--repo <owner/name>]... [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/name"; repos_arg+=("$2"); shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys repo-hygiene reads the repos with gh: install it and run gh auth login"
  if [ "${#repos_arg[@]}" -gt 0 ]; then
    repos="$(printf '%s\n' "${repos_arg[@]}" | jq -Rnc '[inputs | select(length > 0)] | unique | map({repo: ., projects: []})')"
  else
    all="$(all_json 2>/dev/null)" || true
    jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    repos="$(jq -c 'def gh: (.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$");
      [(map(select(gh)) | group_by(.repo | ascii_downcase)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}),
       (.[] | select(gh | not) | {repo: "", projects: ["\(.platform):\(.name)"]})]' <<<"$all")"
  fi
  while IFS=$'\x1f' read -r r ps; do
    info=null; files="[]"
    if [ -n "$r" ]; then
      info="$(gh api "repos/$r" --jq '{private: (.private // false), archived: (.archived // false)}' 2>/dev/null)" || info=""
      jq -e 'type == "object"' <<<"$info" >/dev/null 2>&1 || info=null
      if [ "$info" != null ] && ! jq -e '.archived' <<<"$info" >/dev/null 2>&1; then
        for d in "" .github docs; do
          f="$(gh api "repos/$r/contents/$d" --jq '[.[] | .name]' 2>/dev/null)" || f=""
          jq -e 'type == "array"' <<<"$f" >/dev/null 2>&1 || continue
          files="$(jq -c --arg d "$d" --argjson f "$f" '. + ($f | map(if $d == "" then . else "\($d)/\(.)" end))' <<<"$files")"
        done
      fi
    fi
    rows="$(jq -c --arg r "$r" --argjson ps "$ps" --argjson i "$info" --argjson f "$files" '. + [{repo: $r, projects: $ps, info: $i, files: $f}]' <<<"$rows")"
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$repos")
  out="$(rh_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else rh_print "$out"; fi
}
