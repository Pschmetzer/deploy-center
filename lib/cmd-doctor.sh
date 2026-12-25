# shellcheck shell=bash
# lib/cmd-doctor.sh — `deploys doctor`: what is installed, set up and working.
# Sourced by deploys only for this command; it gets the arguments of the command line.

cmd_doctor() {
    # Written with printf, not jq: this is the command that has to work when jq is missing.
    # Each provider that is on adds its fields (<p>_doctor prints one JSON object).
    # type -P: the program, not the gh/glab/vercel functions that put a time limit on it.
    has() { type -P "$1" >/dev/null 2>&1 && echo true || echo false; }
    # Each provider's object also goes under "providers":{"<p>":{...}}. Only the old flat ones
    # (vercelCli, renderKey: names of their own) are merged into the top level as well: the newer
    # ones share names like "provider" and "tokenOk", and merged they would repeat a key, so a
    # reader kept only the last one.
    pf=""; pn=""
    # Each one asks its host: all at once, so the wait is the slowest one and not their sum.
    ddir="$(mktemp -d)"; dpids=()
    for p in $(enabled_providers); do ( o="$("${p}_doctor" 2>/dev/null | tr -d '\n')" || o=""; printf '%s' "$o" > "$ddir/$p" ) & dpids+=("$!"); done
    wait ${dpids[@]+"${dpids[@]}"} || true
    for p in $(enabled_providers); do
      o="$(cat "$ddir/$p" 2>/dev/null)"
      case "$o" in '{'*'}') ;; *) continue ;; esac
      # A provider whose answer is not valid JSON must not make the whole doctor unreadable.
      # (Only checked with jq: without it every answer would look broken, and the missing jq is the news.)
      [ "$(has jq)" = false ] || printf '%s' "$o" | jq -e . >/dev/null 2>&1 || o="{\"provider\":\"$p\",\"error\":\"doctor answered something that is not JSON\"}"
      # One shape for every provider under "providers": {keySource, keyOk, error} next to its own fields.
      local_o="$o"
      [ "$(has jq)" = false ] || local_o="$(printf '%s' "$o" | jq -c 'def first_of: map(select(. != null)) | .[0];
        . + {keySource: ([.keySource, .tokenSource, .renderKeySource, (.key | strings)] | first_of),
             keyOk: ([.keyOk, .tokenOk, .tokenValid, .credentialsValid, .renderKeyOk, (if .vercelCli then .vercelLoggedIn else null end)] | first_of), error: (.error // .renderKeyError // .vercelError)}' 2>/dev/null)" || local_o="$o"
      pn="$pn,\"$p\":${local_o:-$o}"
      # Objects with plain keys (provider, key, tokenOk, error: Netlify, Coolify and others) also go
      # under the provider's name at the top: side by side, the last one would win. Vercel, Render
      # and hook keep their prefixed keys at the top, where the app reads them.
      case "$o" in *'"provider":'*) pf="$pf,\"$p\":$o"; continue ;; esac
      o="${o#\{}"; o="${o%\}}"; [ -z "$o" ] || pf="$pf,$o"
    done
    rm -rf "$ddir"
    pf="$pf,\"providers\":{${pn#,}}"
    glogin=false; gh auth status >/dev/null 2>&1 && glogin=true
    # FEA-078: GitHub's hourly budget (gh shapes it, so no jq is needed here); null when not logged in.
    grl=null; [ "$glogin" = false ] || grl="$(gh api rate_limit --jq '.resources.core | {remaining, limit, resetAt:.reset}' 2>/dev/null | tr -d '\n')"
    case "$grl" in '{'*'}') ;; *) grl=null ;; esac
    gllogin=false; gitlab_logged_in && gllogin=true
    # The versions that matter (jq 1.6+ for the date functions).
    # (|| jqv="": without jq the pipe fails, and under pipefail that ended doctor silently, exit 127.)
    jqv="$(jq --version 2>/dev/null | sed 's/^jq-//' | tr -d '"\\')" || jqv=""
    ro=false; [ -z "$(readonly_from)" ] || ro=true
    cfgw=false; { mkdir -p "$CONFIG_DIR" 2>/dev/null && [ -w "$CONFIG_DIR" ]; } && cfgw=true
    # jobsMissing: "autofix:gh" = the autofix job's PATH no longer finds gh; deploys <job> schedule on renews it.
    dj="$(printf '{"jq":%s%s,"githubCli":%s,"githubLoggedIn":%s,"gitlabCli":%s,"gitlabLoggedIn":%s,"jqVersion":"%s","bashVersion":"%s","readonly":%s,"perl":%s,"curl":%s,"npm":%s,"jobsMissing":%s,"githubRateLimit":%s,"configWritable":%s}' \
      "$(has jq)" "$pf" "$(has gh)" "$glogin" "$(has glab)" "$gllogin" "$jqv" "${BASH_VERSION%%(*}" "$ro" "$(has perl)" "$(has curl)" "$(has npm)" "$(job_missing_json)" "$grl" "$cfgw")"
    # doctor --text: one line per thing, "ok" or "FIX" with the command that fixes it (the JSON stays the default:
    # the app reads it). Without jq there is nothing to render with, so the JSON is printed.
    dtext=""; dstrict=""; dfix=""
    for a in "${@:2}"; do case "$a" in --text) dtext=1;; --strict) dstrict=1; dtext=1;; --fix) dfix=1;; *) die "Unknown option $a. Usage: deploys doctor [--text [--strict]] [--fix]";; esac; done
    if [ -n "$dfix" ]; then
      [ "$(has jq)" = true ] || die "doctor --fix needs jq to read its own answer: $(install_hint jq)"
      declare -F fixes_main >/dev/null || die "lib/fixes.sh is not next to deploys."
      fixes_main "$dj"
    elif [ -n "$dtext" ] && [ "$(has jq)" = false ]; then
      # No jq: nothing to render the JSON with, and most commands need it. Say that first, in plain lines.
      dout="FIX  jq   -> $(install_hint jq)"
      for t in curl perl gh git; do
        if [ "$(has "$t")" = true ]; then dout="$dout"$'\n'"ok   $t"; else dout="$dout"$'\n'"FIX  $t   -> $(install_hint "$t")"; fi
      done
      dout="$dout"$'\n'"     bash ${BASH_VERSION%%(*}"$'\n'"     (install jq, then run deploys doctor --text again for the full check)"
      printf '%s\n' "$dout"
      [ -z "$dstrict" ] || exit 1
    elif [ -n "$dtext" ]; then
      dout="$(printf '%s' "$dj" | jq -r --arg hjq "$(install_hint jq)" --arg hgh "$(install_hint gh)" --arg hperl "$(install_hint perl)" --arg hcurl "$(install_hint curl)" "$FIXES_HOST_JQ"'
        def m($b; $t; $fix): (if $b then "ok   " else "FIX  " end) + $t + (if $b then "" else "   -> " + $fix end);
        m(.jq; "jq"; $hjq), m(.githubCli; "gh (GitHub CLI)"; $hgh),
        m(.githubLoggedIn; "gh is logged in"; "gh auth login"), m(.perl; "perl"; $hperl + "   (masking and time limits need it)"),
        m(.curl; "curl"; $hcurl),
        m(.configWritable; "the settings folder is writable"; "chmod u+w the folder in DEPLOYS_CONFIG (default ~/.config/deploys)"),
        "     bash \(.bashVersion), jq \(.jqVersion)",
        (if .readonly then "NOTE observer mode is on: deploys readonly off" else empty end),
        (if .githubRateLimit then "     GitHub budget: \(.githubRateLimit.remaining) of \(.githubRateLimit.limit) calls left" else empty end),
        (if (.jobsMissing | length) > 0 then "FIX  a scheduled job lost a tool on its PATH: \(.jobsMissing | join(", ")); run its schedule on again" else empty end),
        (.providers // {} | to_entries[] | hostfix(.key; .value) as $f | if $f then "FIX  \($f.problem)   -> \($f.command)" elif .value.keyOk == true then "ok   \(.key): the key works" else "     \(.key): \(.value | del(.provider) | tojson | .[0:150])" end)')"
      # Helpers the commands call (each missing one stops only that command, with a message of its own):
      # "ok" when found, "off" with what stops working when not. Only perl, curl, jq and gh can be a FIX.
      dtool() {  # dtool <program> <what needs it>
        if [ "$(has "$1")" = true ]; then printf 'ok   %s\n' "$1"; else printf 'off  %s is missing: %s does not work\n' "$1" "$2"; fi
      }
      dout="$dout"$'\n'"$(dtool openssl "certs"; dtool git "hooks"; dtool column "tables (plain padding is used instead)"
        if [ "$(uname)" = Darwin ]; then dtool security "the keychain (keys fall back to the environment)"; dtool launchctl "schedule, guard, autofix jobs"
        fi
        dtool claude "scan, autofix"; dtool shasum "journal verify"; if declare -F disk_doctor_lines >/dev/null; then disk_doctor_lines; fi; if declare -F lint_doctor_lines >/dev/null; then lint_doctor_lines; fi; if declare -F journal_backup_doctor >/dev/null; then journal_backup_doctor; fi; if declare -F journal_chain_doctor >/dev/null; then journal_chain_doctor; fi; if declare -F plainkeys_doctor >/dev/null; then plainkeys_doctor; fi; if declare -F keyage_doctor >/dev/null; then keyage_doctor; fi; if declare -F control_doctor >/dev/null; then control_doctor; fi; if declare -F settings_backup_doctor >/dev/null; then settings_backup_doctor; fi )"
      printf '%s\n' "$dout"
      # --strict: a FIX line is a failed check (a gate for install tests and CI).
      if [ -n "$dstrict" ] && printf '%s\n' "$dout" | grep -q '^FIX'; then exit 1; fi
    else printf '%s\n' "$dj"; fi
}
