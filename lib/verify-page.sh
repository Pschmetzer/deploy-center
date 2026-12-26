# shellcheck shell=bash
# shellcheck disable=SC2034  # PAGE_JSON, CONSOLE_JSON and SCRIPT_* are read by lib/verify.sh
# lib/verify-page.sh - what `deploys verify` can look at besides the status: the home page's shape (--blank-check), the
# errors in its browser console (--console) and a click path script of your own (--script). Sourced by lib/verify.sh;
# uses CONFIG_DIR, LIB_DIR, atomic_write, file_lock, with_timeout, af_mask.
#
# --blank-check and --console only report: they compare with what the last good run saw (page-checks.json) and never fail a
# check, so a false alarm cannot roll anything back. --accept-page keeps what is there now as the new comparison.

verify_page_file() { echo "$CONFIG_DIR/page-checks.json"; }
verify_page_get() { jq -c --arg k "$1" '.[$k] // {}' "$(verify_page_file)" 2>/dev/null || echo '{}'; }
verify_page_put() {  # verify_page_put <key> <field> <JSON>
  local f all rc=0; f="$(verify_page_file)"; mkdir -p "$CONFIG_DIR"
  # Read and written under a lock: two checks at once would write over each other's page.
  file_lock "$f" || true
  all="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null)" || all=""
  jq -c --arg k "$1" --arg f "$2" --argjson v "$3" '.[$k][$f] = $v' <<<"${all:-"{}"}" | atomic_write "$f" || rc=$?
  file_unlock "$f"
  return "$rc"
}

# page_shape <file>: {title, text (characters a visitor reads), html (bytes)} of one HTML page.
page_shape() {
  local bytes; bytes="$(wc -c < "$1" | tr -d ' ')"
  LC_ALL=C awk '
    BEGIN { RS = "<" }
    NR == 1 { text = $0; next }
    {
      if (skip != "") {
        if (skip == "!--") { i = index($0, "-->"); if (i) { skip = ""; text = text " " substr($0, i + 3) }; next }
        if (index(tolower($0), "/" skip) != 1) next
        skip = ""; i = index($0, ">"); if (i) text = text " " substr($0, i + 1); next
      }
      if (index($0, "!--") == 1) { i = index($0, "-->"); if (i) text = text " " substr($0, i + 3); else skip = "!--"; next }
      name = tolower($0); sub(/[ \t\r\n\/>].*/, "", name)
      i = index($0, ">"); rest = i ? substr($0, i + 1) : ""
      if (name == "script" || name == "style" || name == "noscript" || name == "template") { skip = name; next }
      if (name == "title") { if (!seen) { title = rest; seen = 1 }; next }
      text = text " " rest
    }
    END {
      gsub(/&nbsp;/, " ", text); gsub(/[ \t\r\n]+/, " ", text); gsub(/^ | $/, "", text)
      gsub(/[ \t\r\n]+/, " ", title); gsub(/^ | $/, "", title)
      printf "%s\n%d\n", substr(title, 1, 200), length(text)
    }' "$1" | jq -Rsc --argjson h "${bytes:-0}" 'split("\n") | {title: .[0], text: (.[1] | tonumber), html: $h}'
}

# page_blank <before JSON> <now JSON>: the reasons why the page looks almost empty, one per line. Nothing without a before.
page_blank() {
  jq -rn --argjson b "$1" --argjson n "$2" '
    if ($b.html // null) == null then empty else
      (if $b.text >= 200 and $n.text * 5 < $b.text then "text: \($n.text) characters, was \($b.text)" else empty end),
      (if $b.html >= 2000 and $n.html * 5 < $b.html then "HTML: \($n.html) bytes, was \($b.html)" else empty end),
      (if ($b.title // "") != "" and $n.title == "" then "the title is gone (was \"\($b.title)\")" else empty end)
    end'
}

# verify_blank <key> <address> <accept> [curl options...]: sets PAGE_JSON; says on stderr what it found.
verify_blank() {
  local key="$1" url="$2" accept="$3" tmp code now before reasons; shift 3
  tmp="$(mktemp)"
  code="$(curl -sS -L --max-redirs 5 --max-filesize 5242880 -o "$tmp" -w '%{http_code}' --proto =http,https --proto-redir =https --connect-timeout 10 --max-time 20 -H 'Cache-Control: no-cache' "$@" -A "DeployCenter (verify)" "$url" 2>/dev/null)" || code=000
  case "$code" in 2??) ;; *) rm -f "$tmp"; echo "Blank page check: $url answered $code, not looked at." >&2; PAGE_JSON='{"checked":false}'; return 0 ;; esac
  now="$(page_shape "$tmp")"; rm -f "$tmp"
  before="$(verify_page_get "$key" | jq -c '.shape // {}')"
  reasons=""; [ -n "$accept" ] || reasons="$(page_blank "$before" "$now")"
  PAGE_JSON="$(jq -nc --argjson n "$now" --argjson b "$before" --arg r "$reasons" '{checked:true, now:$n, before:(if $b == {} then null else $b end), blank:($r | split("\n") | map(select(. != "")))}')"
  if [ -n "$reasons" ]; then
    { echo "Warning: $url answers $code but is almost empty:"; printf '%s\n' "$reasons" | sed 's/^/  /'
      echo "  Meant that way? deploys verify <project> --blank-check --accept-page"; } >&2
  else
    [ "$before" != "{}" ] || echo "Blank page check: first measure of $url kept; the next run compares with it." >&2
    verify_page_put "$key" shape "$now"
  fi
}

# verify_console_ready: says what is missing; the browser is the one `deploys site-walk setup` uses.
verify_console_dir() { echo "$CONFIG_DIR/site-walk"; }
verify_console_ready() {
  command -v node >/dev/null 2>&1 && [ -d "$(verify_console_dir)/node_modules/playwright-core" ]
}

# verify_console <key> <address> <accept>: sets CONSOLE_JSON; says on stderr which console errors are new.
verify_console() {
  local key="$1" url="$2" accept="$3" out err tmp before now new
  tmp="$(mktemp)"
  out="$(with_timeout 90 node "$LIB_DIR/verify-console.mjs" "$(verify_console_dir)" "$url" 2>"$tmp" </dev/null)" || out=""
  err="$(grep -m 1 -E 'Error|error' "$tmp" | cut -c1-200)"; rm -f "$tmp"
  now="$(jq -ce '.errors | arrays' <<<"$out" 2>/dev/null)" || { echo "Console check: $url could not be looked at${err:+ ($err)}." >&2; CONSOLE_JSON='{"checked":false}'; return 0; }
  before="$(verify_page_get "$key" | jq -c '.console // null')"
  new='[]'; [ -n "$accept" ] || [ "$before" = null ] || new="$(jq -nc --argjson n "$now" --argjson b "$before" '$n - $b')"
  CONSOLE_JSON="$(jq -nc --argjson n "$now" --argjson new "$new" --argjson b "$before" '{checked:true, errors:($n | length), new:$new, first:($b == null)}')"
  if [ "$new" != "[]" ]; then
    { echo "Warning: new errors in the browser console of $url:"; jq -r '.[] | "  " + .' <<<"$new"
      echo "  Meant that way? deploys verify <project> --console --accept-page"; } >&2
  else
    [ "$before" != null ] || [ -n "$accept" ] || echo "Console check: first look at $url kept ($(jq length <<<"$now") error(s) there now); the next run reports new ones." >&2
    verify_page_put "$key" console "$now"
  fi
}

# verify_script <file> <address> <project>: a click path of your own (a short Playwright script: sign in, cart, form). It gets
# DEPLOYS_URL and DEPLOYS_PROJECT and, for a .cjs or .js file, the browser driver of `deploys site-walk setup`. Exit 0: it
# passed. Anything else: the check of the deploy failed, and verify goes on as for a site that does not answer. A script
# that never got to run (a module or the browser is missing) is not a failed site: SCRIPT_STATE=notrun.
# Sets SCRIPT_STATE (ok, failed, notrun), SCRIPT_RC, SCRIPT_WHY.
verify_script() {
  local file="$1" log run
  case "$file" in /*) ;; *) file="./$file" ;; esac
  case "$file" in *.js|*.mjs|*.cjs) run=(node "$file") ;; *) run=("$file") ;; esac
  log="$(mktemp)"; SCRIPT_RC=0; SCRIPT_WHY=""; SCRIPT_STATE=ok
  DEPLOYS_URL="$2" DEPLOYS_PROJECT="$3" NODE_PATH="$(verify_console_dir)/node_modules${NODE_PATH:+:$NODE_PATH}" \
    with_timeout "${DEPLOYS_SCRIPT_TIMEOUT:-300}" "${run[@]}" > "$log" 2>&1 </dev/null || SCRIPT_RC=$?
  tail -n 20 "$log" | sed 's/^/  click path: /' >&2
  if [ "$SCRIPT_RC" != 0 ]; then
    SCRIPT_STATE=failed; SCRIPT_WHY="the click path ${file##*/} failed (exit $SCRIPT_RC)"
    if [ "$SCRIPT_RC" = 126 ] || [ "$SCRIPT_RC" = 127 ] || grep -qE "Cannot find (module|package)|ERR_MODULE_NOT_FOUND|Executable doesn't exist" "$log"; then
      SCRIPT_STATE=notrun
    fi
  fi
  rm -f "$log"
}
