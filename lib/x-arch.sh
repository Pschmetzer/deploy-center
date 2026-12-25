# shellcheck shell=bash
# lib/x-arch.sh — `deploys doctor` on Apple silicon: a NOTE for every program it calls that is built for Intel only.
# macOS 27 is the last version with Rosetta (https://developer.apple.com/news/?id=w5ngl9k2); after it such a program
# no longer starts. `file` reads the program (lipo would need the Command Line Tools). Scripts are skipped.
# Sourced by deploys (no command of its own).

ARCH_TOOLS="jq gh glab git node perl curl openssl column shasum claude codex vercel render netlify fly flyctl wrangler railway heroku aws az gcloud doctl"

# Not `uname -m`: a bash that runs under Rosetta says x86_64 there.
arch_apple_silicon() { [ "$(uname -s)" = Darwin ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; }

# arch_fix <tool> <path>: how to get the Apple silicon version.
arch_fix() {
  local f="$1"; [ "$f" != flyctl ] || f=fly
  case "$2" in
    /usr/local/Cellar/*|/usr/local/opt/*|/usr/local/Homebrew/*) echo "/opt/homebrew/bin/brew install $f (the one in /usr/local is the Intel Homebrew)" ;;
    /opt/homebrew/*) echo "brew reinstall $f" ;;
    *) echo "install the Apple silicon (arm64) version of $1 again" ;;
  esac
}

arch_doctor_lines() {
  local t p real kind
  arch_apple_silicon && command -v file >/dev/null 2>&1 || return 0
  for t in $ARCH_TOOLS; do
    p="$(type -P "$t" 2>/dev/null)" || continue
    kind="$(file -bL "$p" 2>/dev/null)" || continue
    case "$kind" in *Mach-O*) ;; *) continue ;; esac
    case "$kind" in *arm64*) continue ;; *x86_64*) ;; *) continue ;; esac
    # Homebrew links its programs: the link's target says which Homebrew it is.
    real="$(readlink "$p" 2>/dev/null)" || real=""
    case "$real" in "") real="$p" ;; /*) ;; *) real="$(dirname "$p")/$real" ;; esac
    case "$real" in */bin/../Cellar/*) real="${real%%/bin/../Cellar/*}/Cellar/${real#*/bin/../Cellar/}" ;; esac
    echo "NOTE $t is built for Intel only ($p); it stops working without Rosetta   -> $(arch_fix "$t" "$real")"
  done
  return 0
}
