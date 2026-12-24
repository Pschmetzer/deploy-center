#!/bin/bash
# Backlog items: atomic_write and completion uninstall keep a symlink, af_notify reaches the webhook, --no-cache only after
# `deploys <provider> deploy`. Fakes only: no account, no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$tmp/dot"

# atomic_write: a linked file is written at its target, the link stays.
echo old > "$tmp/dot/settings.json"; ln -s "$tmp/dot/settings.json" "$HOME/settings.json"
( DEPLOYS_LIB=1; . ./deploys; echo '{"a":1}' | atomic_write "$HOME/settings.json" )
expect "atomic_write: the link stays a link" "$([ -L "$HOME/settings.json" ] && echo link || echo file)" link
expect "atomic_write: the target has the new text" "$(cat "$tmp/dot/settings.json")" '{"a":1}'

# completion uninstall: ~/.zshrc as a link into a dotfiles folder.
printf 'keep\n# Tab completion of deploys (deploys completion install)\neval "$(deploys completion zsh)"\n' > "$tmp/dot/zshrc"
ln -s "$tmp/dot/zshrc" "$HOME/.zshrc"
SHELL=/bin/zsh bash ./deploys completion uninstall zsh --yes >/dev/null 2>&1
expect "completion uninstall: ~/.zshrc stays a link" "$([ -L "$HOME/.zshrc" ] && echo link || echo file)" link
expect "completion uninstall: the target lost the lines" "$(cat "$tmp/dot/zshrc")" keep

# af_notify: the webhook gets the text.
cat > "$tmp/bin/curl" <<'SH'
#!/bin/bash
cat > "$CURL_IN"; printf 200
SH
chmod +x "$tmp/bin/curl"
export CURL_IN="$tmp/curl-in"
# shellcheck disable=SC2034  # read by the sourced deploys
( PATH="$tmp/bin:$PATH" DEPLOYS_NOTIFY_URL=https://hook.example.test/x DEPLOYS_LIB=1; . ./deploys; af_notify "Autofix: hello" >/dev/null )
case "$(cat "$CURL_IN" 2>/dev/null)" in *"Autofix: hello"*) ok "af_notify: webhook called" ;; *) fail "af_notify: webhook called" "no text" ;; esac

# completion: --no-cache only for a provider's deploy.
expect "completion: --no-cache is offered only after a provider deploy" "$(bash ./deploys completion bash | grep -c 'COMPREPLY=(--no-cache)')" 1
echo; [ "$fails" = 0 ] && echo "cli backlog tests: all ok" || { echo "cli backlog tests: $fails failed"; exit 1; }
