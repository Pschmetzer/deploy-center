#!/bin/bash
# scripts/changelog.py: fragments go under "## Unreleased" and their files go.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/r/changes"; printf '# Changelog\n\n## Unreleased\n\n- old\n\n## 1.0.0\n' > "$tmp/r/CHANGELOG.md"
echo docs > "$tmp/r/changes/README.md"; printf -- '- two\n' > "$tmp/r/changes/b.md"; printf -- '- one\n  more\n' > "$tmp/r/changes/a.md"
CHANGELOG_ROOT="$tmp/r" python3 -I scripts/changelog.py >/dev/null
expect "merged in name order" "$(tr '\n' '|' < "$tmp/r/CHANGELOG.md")" "# Changelog||## Unreleased||- one|  more|- two|- old||## 1.0.0|"
expect "files removed, README stays" "$(ls "$tmp/r/changes" | tr '\n' ' ')" "README.md "
echo "no bullet" > "$tmp/r/changes/c.md"
CHANGELOG_ROOT="$tmp/r" python3 -I scripts/changelog.py --check >/dev/null 2>&1; expect "bad fragment refused" "$([ $? -ne 0 ] && echo refused)" refused
exit "$fails"
