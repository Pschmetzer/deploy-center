#!/bin/bash
# Does a pull request need the macOS jobs? Reads the changed paths (one per line) on stdin and prints `true` or `false`.
#   git diff --name-only HEAD^1 HEAD | scripts/ci-mac-needed.sh
# `false` only when every path is text the macOS jobs never read: Markdown and images under docs/, the website under
# site/ (except install.sh, which the Linux jobs check), Markdown at the top level. Anything else, and an empty
# list, prints `true`: when in doubt, everything runs. The Linux jobs (lint, CLI, links, site checks) always run.
set -u
need=false seen=0
while IFS= read -r p; do
  [ -n "$p" ] || continue
  seen=1
  case "$p" in
    site/install.sh) need=true ;;
    docs/*.md|docs/images/*|site/*) ;;
    */*) need=true ;;
    *.md) ;;
    *) need=true ;;
  esac
done
[ "$seen" = 1 ] || need=true
echo "$need"
