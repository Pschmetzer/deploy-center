#!/bin/bash
# scripts/command-versions.py reads from the release tags which release brought a command. Runs in a made-up clone.
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"; tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail=0
ok() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
g() { git -C "$tmp" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c tag.gpgsign=false "$@" >/dev/null 2>&1; }

mkdir -p "$tmp/scripts" "$tmp/docs" "$tmp/lib"; cp "$root/scripts/command-versions.py" "$tmp/scripts/"
printf 'deploys alpha\ndeploys beta --json\ndeploys gamma\ndeploys newest\n' > "$tmp/docs/CLI.md"
g init
printf '#   deploys alpha   first\n' > "$tmp/deploys"; g add .; g commit -m one; g tag v0.9.0
printf '#   deploys alpha   first\ncase x in\n  "beta "*|"hidden "*) : ;;\nesac\n' > "$tmp/deploys"; g add .; g commit -m two; g tag v0.10.0
printf '# x-command: gamma reads things\n' > "$tmp/lib/x-gamma.sh"; g add .; g commit -m three; g tag v0.11.0

ok "without pages --check fails" "$(python3 "$tmp/scripts/command-versions.py" --check >/dev/null; echo $?)" 1
python3 "$tmp/scripts/command-versions.py" >/dev/null
rows="$(grep '^| 0' "$tmp/docs/COMMAND-VERSIONS.md" | tr '\n' ' ')"
ok "newest release first, 0.10 after 0.9, lib commands counted" "$rows" "| 0.11.0 | \`gamma\` | | 0.10.0 | \`beta\` | | 0.9.0 | \`alpha\` | "
ok "a command no release has is not listed" "$(grep -c newest "$tmp/docs/COMMAND-VERSIONS.md")" 0
ok "an undocumented word is not listed" "$(grep -c hidden "$tmp/docs/COMMAND-VERSIONS.md")" 0
ok "the German page has the same rows" "$(grep '^| 0' "$tmp/docs/COMMAND-VERSIONS.de.md" | tr '\n' ' ')" "$rows"
ok "then --check passes" "$(python3 "$tmp/scripts/command-versions.py" --check >/dev/null; echo $?)" 0
exit "$fail"
