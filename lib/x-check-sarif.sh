# shellcheck shell=bash
# lib/x-check-sarif.sh — `deploys check-sarif <id> [--out <file>]`: the findings of a `deploys check` as SARIF 2.1.0, the format
# GitHub code scanning takes (`gh api repos/<owner>/<repo>/code-scanning/sarifs`). Rule, place and message; a leaked key is
# named by its place only, and only with --with-secrets: code scanning of a public repo is public to everyone with write access.
# Sends nothing. Sourced by deploys; uses SCAN_DIR, die, die_usage, deploys_version, export_write (lib/export.sh).
# x-command: check-sarif | the findings of a security check as SARIF for GitHub code scanning | deploys check-sarif <id> [--with-secrets] [--out <file>]

# sarif_from <version> <with secrets: 1 or empty>: stdin is a checks/<id>.json
sarif_from() {
  jq --arg v "$1" --arg sec "${2:-}" '
    def lvl: (. // "" | ascii_downcase) | if IN("error", "critical", "high") then "error" elif IN("warning", "medium", "moderate") then "warning" else "note" end;
    def one($rule; $level; $msg; $file; $line): {ruleId:$rule, level:$level, message:{text:($msg | .[0:1000])},
      locations:[{physicalLocation:({artifactLocation:{uri:($file | ltrimstr("./"))}} + (if ($line | type) == "number" and $line > 0 then {region:{startLine:$line}} else {} end))}]};
    [ (.osv.items[]? | one("osv/" + (.ids[0] // "unknown"); "warning"; "\(.package) \(.version) (\(.ecosystem)) has known vulnerabilities: \(.ids | join(", "))"; .file; null)),
      (.semgrep.items[]? | one(.rule; (.severity | lvl); (.message // .rule); .file; .line)),
      (if $sec == "1" then (.gitleaks.items[]?, .semgrep.secrets[]?) | one("secret/" + ((.rule // "key") | tostring); "error"; "A key or token is in this file. Change it at its service, then remove it."; .file; .line) else empty end)
    ] as $r
    | {"$schema":"https://json.schemastore.org/sarif-2.1.0.json", version:"2.1.0", runs:[{tool:{driver:{name:"deploys check", version:$v, informationUri:"https://github.com/Pschmetzer/deploy-center",
        rules:([$r[].ruleId] | unique | map({id:.}))}}, versionControlProvenance:[{repositoryUri:"https://github.com/\(.repo)", revisionId:(.sha // ""), branch:(.base // "")}], results:$r}]}'
}
x_check_sarif_main() {
  local id="" out="" sec="" f doc
  while [ $# -gt 0 ]; do
    case "$1" in
      --out) [ -n "${2:-}" ] || die_usage "--out takes a file"; out="$2"; shift ;;
      --with-secrets) sec=1 ;;
      -*) die_usage "Usage: deploys check-sarif <id> [--with-secrets] [--out <file>]" ;;
      *) [ -z "$id" ] || die_usage "Usage: deploys check-sarif <id> [--with-secrets] [--out <file>]"; id="$1" ;;
    esac
    shift
  done
  case "$id" in ''|*[!A-Za-z0-9._-]*|*..*) die_usage "Usage: deploys check-sarif <id> [--with-secrets] [--out <file>] (the ids: deploys scan status)" ;; esac
  f="$SCAN_DIR/checks/$id.json"; [ -s "$f" ] || die "no check $id"
  doc="$(sarif_from "$(deploys_version)" "$sec" < "$f")" || die "The check $id could not be read"
  [ -n "$sec" ] || [ "$(jq '((.gitleaks.items // []) + (.semgrep.secrets // [])) | length' "$f")" = 0 ] || echo "Note: places of leaked keys are left out (--with-secrets adds them)." >&2
  if [ -n "$out" ]; then export_write "$out" "$doc"; echo "Written to $out." >&2; else printf '%s\n' "$doc"; fi
}
