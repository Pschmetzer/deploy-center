#!/bin/sh
# Dev container feature: installs the deploys CLI into the image, for Codespaces and other dev containers.
# The options of devcontainer-feature.json arrive as VERSION and SHA256. The work is done by the website's
# install.sh, which checks the tarball against the release's checksums.txt. No key is read, asked for or stored.
set -eu

need=""
for t in bash curl jq git tar; do command -v "$t" >/dev/null 2>&1 || need="$need $t"; done
# column (used by the tables) is in bsdextrautils on Debian and Ubuntu, in util-linux-misc on Alpine.
column=bsdextrautils; ! command -v apk >/dev/null 2>&1 || column=util-linux-misc
command -v column >/dev/null 2>&1 || need="$need $column"
if [ -n "$need" ]; then
  if command -v apt-get >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    apt-get update && apt-get install -y --no-install-recommends ca-certificates $need && rm -rf /var/lib/apt/lists/*
  elif command -v apk >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    apk add --no-cache ca-certificates $need
  else
    echo "deploys feature: install these first:$need" >&2; exit 1
  fi
fi

# The installer in one piece before it runs. DEPLOYS_INSTALL_SH: a copy of it instead of the website's (the tests).
sh_file="$(mktemp)"; trap 'rm -f "$sh_file"' EXIT
if [ -n "${DEPLOYS_INSTALL_SH:-}" ]; then cp "$DEPLOYS_INSTALL_SH" "$sh_file"
else curl -fsSL --retry 3 -o "$sh_file" https://deploycenter.app/install.sh; fi
set -- --prefix "${DEPLOYS_FEATURE_PREFIX:-/usr/local}" --version "${VERSION:-latest}" --quiet
[ -z "${SHA256:-}" ] || set -- "$@" --sha256 "$SHA256"
sh "$sh_file" "$@"
