#!/usr/bin/env bash
# Builds the Claude Desktop extension (.mcpb) of the MCP server: manifest, server and its locked packages in one file.
#   scripts/build-mcpb.sh [--out <file>]           dist/deploy-center-<version>.mcpb
#   scripts/build-mcpb.sh --modules <folder>       takes these node_modules instead of `npm ci` (build.sh has some, tests too)
# The version comes from integrations/mcp/package.json. The extension is read-only: it sets no DEPLOYS_MCP_ALLOW_DEPLOY.
set -euo pipefail
caller="$PWD"; cd "$(dirname "$0")/.."
die() { echo "build-mcpb.sh: $*" >&2; exit 1; }
abs() { case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$caller" "$1" ;; esac; }
version="$(jq -r .version integrations/mcp/package.json)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "integrations/mcp/package.json has no version x.y.z"
out="$PWD/dist/deploy-center-$version.mcpb" modules=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) [ $# -ge 2 ] || die "--out needs a file"; out="$(abs "$2")"; shift 2 ;;
    --modules) [ $# -ge 2 ] && [ -d "$2" ] || die "--modules needs a folder"; modules="$(abs "$2")"; shift 2 ;;
    *) die "unknown option: $1" ;;
  esac
done
command -v zip >/dev/null || die "zip is not installed"
stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
mkdir -p "$(dirname "$out")" "$stage/x"
cp integrations/mcp/server.mjs integrations/mcp/http.mjs integrations/mcp/package.json LICENSE "$stage/x/"
jq --arg v "$version" '.version = $v' integrations/mcp/manifest.json > "$stage/x/manifest.json"
if [ -n "$modules" ]; then cp -R "$modules" "$stage/x/node_modules"
else
  cp integrations/mcp/package-lock.json "$stage/x/"
  (cd "$stage/x" && npm ci --omit=dev --ignore-scripts --no-audit --no-fund >&2) || die "the packages could not be installed (npm ci)"
  rm -f "$stage/x/package-lock.json"
fi
rm -rf "$stage/x/node_modules/.bin"
# The same content gives the same bytes: one fixed time, names in one order, no extra fields.
find "$stage/x" -exec touch -h -t 200001010000 {} +
rm -f "$out"
(cd "$stage/x" && find . -type f | LC_ALL=C sort | sed 's#^\./##' | TZ=UTC zip -q -X -@ "$stage/out.zip") || die "zip failed"
mv "$stage/out.zip" "$out"
echo "Wrote $out"
