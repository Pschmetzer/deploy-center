#!/bin/sh
# install.sh — the dev container feature "deploys": runs as root while the container is built. It installs what deploys
# needs (bash, curl, jq, git, column), then the CLI tarball of a release, checked against the release's checksums.txt.
# Nothing is read from or written to your accounts; keys come from the environment when you use it.
# Env: VERSION (the option "version"); for the tests DEPLOYS_RELEASES, DEPLOYS_PREFIX.
set -eu
version="${VERSION:-latest}"; prefix="${DEPLOYS_PREFIX:-/usr/local}"
base="${DEPLOYS_RELEASES:-https://github.com/Pschmetzer/deploy-center/releases}"
die() { echo "deploys feature: $*" >&2; exit 1; }

need=""
for c in bash curl jq git column; do command -v "$c" >/dev/null 2>&1 || need="$need $c"; done
if [ -n "$need" ]; then
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update && apt-get install -y --no-install-recommends bash curl ca-certificates jq git bsdextrautils && rm -rf /var/lib/apt/lists/*
  elif command -v apk >/dev/null 2>&1; then apk add --no-cache bash curl ca-certificates jq git util-linux-misc
  elif command -v dnf >/dev/null 2>&1; then dnf install -y bash curl ca-certificates jq git util-linux
  else die "missing:$need, and no apt-get, apk or dnf to install them"; fi
fi

if [ "$version" = latest ]; then
  # GitHub answers …/latest with a redirect to …/tag/v<version>.
  version="$(curl -fsSIL -o /dev/null -w '%{url_effective}' "$base/latest" | sed -n 's#.*/tag/v\([0-9][0-9.]*\)$#\1#p')"
fi
case "$version" in ''|*[!0-9.]*) die "version must be a release like 0.18.0, or latest" ;; esac

file="deploys-cli-$version.tar.gz"; tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
curl -fsSL "$base/download/v$version/$file" -o "$tmp/$file" || die "could not download $file"
curl -fsSL "$base/download/v$version/checksums.txt" -o "$tmp/checksums.txt" || die "could not download checksums.txt"
# Only the tarball's own line; no line at all fails too.
(cd "$tmp" && awk -v f="$file" '$2 == f' checksums.txt | sha256sum -c -) >/dev/null 2>&1 || die "the checksum of $file is wrong; nothing was installed"
mkdir -p "$prefix/lib" "$prefix/bin"
tar -xzf "$tmp/$file" -C "$tmp"
[ -f "$tmp/deploys-cli-$version/deploys" ] || die "$file has no deploys in it"
# deploys finds providers/ and lib/ next to itself, also through a link.
rm -rf "${prefix:?}/lib/deploys-cli"; mv "$tmp/deploys-cli-$version" "$prefix/lib/deploys-cli"
chmod -R a+rX "$prefix/lib/deploys-cli"
ln -sf "$prefix/lib/deploys-cli/deploys" "$prefix/bin/deploys"
echo "deploys $version is installed."
