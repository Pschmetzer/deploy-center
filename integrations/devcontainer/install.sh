#!/bin/sh
# Dev container feature: installs the deploys CLI into the image, for Codespaces and other dev containers.
# The options of devcontainer-feature.json arrive as VERSION and SHA256. The work is done by the website's
# install.sh, which checks the tarball against the release's checksums.txt. No key is read, asked for or stored.
set -eu

# What is missing, as the arguments of this script (sh has no arrays).
set --
for t in bash curl jq git tar; do command -v "$t" >/dev/null 2>&1 || set -- "$@" "$t"; done
# column (used by the tables) is in bsdextrautils on Debian and Ubuntu, in util-linux-misc on Alpine.
column=bsdextrautils; ! command -v apk >/dev/null 2>&1 || column=util-linux-misc
command -v column >/dev/null 2>&1 || set -- "$@" "$column"
if [ $# -gt 0 ]; then
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update
    apt-get install -y --no-install-recommends ca-certificates "$@"
    rm -rf /var/lib/apt/lists/*
  elif command -v apk >/dev/null 2>&1; then
    apk add --no-cache ca-certificates "$@"
  else
    echo "deploys feature: install these first: $*" >&2; exit 1
  fi
fi

# The installer in one piece before it runs. DEPLOYS_INSTALL_SH: a copy of it instead of the website's (the tests).
sh_file="$(mktemp)"; trap 'rm -f "$sh_file"' EXIT
if [ -n "${DEPLOYS_INSTALL_SH:-}" ]; then cp "$DEPLOYS_INSTALL_SH" "$sh_file"
else curl -fsSL --retry 3 -o "$sh_file" https://deploycenter.app/install.sh; fi
set -- --prefix "${DEPLOYS_FEATURE_PREFIX:-/usr/local}" --version "${VERSION:-latest}" --quiet
[ -z "${SHA256:-}" ] || set -- "$@" --sha256 "$SHA256"
sh "$sh_file" "$@"
