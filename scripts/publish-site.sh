#!/usr/bin/env bash
# Publishes the website from this Mac, for when GitHub Actions is off (docs/RELEASING.md).
#   scripts/publish-site.sh          builds origin/main in a temporary clone and checks it; publishes nothing
#   scripts/publish-site.sh --yes    then pushes the built site/ to the gh-pages branch (GitHub Pages must use it)
set -euo pipefail
die() { echo "publish-site.sh: $*" >&2; exit 1; }
yes=""
case "$#:${1:-}" in 0:) ;; 1:--yes) yes=1 ;; *) die "usage: scripts/publish-site.sh [--yes]" ;; esac
cd "$(dirname "$0")/.."
git fetch -q --tags origin main
url="$(git remote get-url origin)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
# A clone, not an export: build-docs takes "Last updated" from git log. Uncommitted files here are never published.
git clone -q --no-checkout . "$tmp/repo"
cd "$tmp/repo"
git checkout -q --detach "$(git -C "$OLDPWD" rev-parse origin/main)"
version="$(cat VERSION)"
git rev-parse -q --verify "refs/tags/v$version" >/dev/null || die "v$version is not released yet; the site announces it. Release first (./release.sh --publish)"
python3 scripts/build-docs.py
for c in check-release check-links check-site check-a11y; do
  args=""; [ "$c" != check-links ] || args=site
  python3 -I "scripts/$c.py" $args || die "scripts/$c.py fails; nothing was published"
done
sha="$(git rev-parse --short HEAD)"
if [ -z "$yes" ]; then echo "publish-site.sh: $sha builds and passes. Nothing was published (--yes does that)."; exit 0; fi

cd - >/dev/null
type="$(gh api 'repos/{owner}/{repo}/pages' --jq '.build_type + " " + .source.branch')"
[ "$type" = "legacy gh-pages" ] || die "GitHub Pages is set to \"$type\"; set it to deploy from the gh-pages branch first (docs/RELEASING.md)"
email="$(git config user.email || true)"
case "$email" in *@users.noreply.github.com) ;; *) die "git user.email must be a no-reply address: the commit is public" ;; esac
cname="$(gh api 'repos/{owner}/{repo}/pages' --jq '.cname // ""')"
[ -z "$cname" ] || echo "$cname" > "$tmp/repo/site/CNAME"
: > "$tmp/repo/site/.nojekyll"
# The built folder as one commit on top of gh-pages, without touching this checkout; a normal push, never forced.
parent=""
if git fetch -q origin gh-pages 2>/dev/null; then parent="$(git rev-parse FETCH_HEAD)"; fi
tree="$(GIT_INDEX_FILE="$tmp/index" git --work-tree="$tmp/repo/site" add -A -f . && GIT_INDEX_FILE="$tmp/index" git write-tree)"
commit="$(git commit-tree "$tree" ${parent:+-p "$parent"} -m "site: $sha")"
git push -q "$url" "$commit:refs/heads/gh-pages"
gh api -X POST 'repos/{owner}/{repo}/pages/builds' >/dev/null || echo "publish-site.sh: pushed, but the build request failed; see Settings, Pages" >&2
echo "publish-site.sh: pushed $sha to gh-pages. Check: https://${cname:-the Pages address}/appcast.xml"
