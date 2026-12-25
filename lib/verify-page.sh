# shellcheck shell=bash
# lib/verify-page.sh - what `deploys verify` can look at besides the status: the home page's shape (--blank-check), the
# errors in its browser console (--console) and a click path script of your own (--script). Sourced by lib/verify.sh;
# uses CONFIG_DIR, LIB_DIR, atomic_write, with_timeout, af_mask.
#
# --blank-check and --console only report: they compare with what the last good run saw (page-checks.json) and never fail a
# check, so a false alarm cannot roll anything back. --accept-page keeps what is there now as the new comparison.

verify_page_file() { echo "$CONFIG_DIR/page-checks.json"; }
verify_page_get() { jq -c --arg k "$1" '.[$k] // {}' "$(verify_page_file)" 2>/dev/null || echo '{}'; }
verify_page_put() {  # verify_page_put <key> <field> <JSON>
  local all; all="$(jq -c 'if type == "object" then . else {} end' "$(verify_page_file)" 2>/dev/null)" || all=""
  mkdir -p "$CONFIG_DIR"
  jq -c --arg k "$1" --arg f "$2" --argjson v "$3" '.[$k][$f] = $v' <<<"${all:-"{}"}" | atomic_write "$(verify_page_file)"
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
