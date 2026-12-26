#!/bin/bash
# Tests for the release and website scripts: scripts/check-release.py (the release gate),
# scripts/bump.sh, scripts/check-site.py, scripts/check-links.py, scripts/check-public.sh,
# scripts/check-strings.py and scripts/homebrew-cask.sh. Each runs on a small copy in a temporary folder; nothing is pushed,
# downloaded or published. Run: tests/release-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
repo="$PWD"
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect()   { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
contains() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in [$2]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
g() { git -C "$1" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c tag.gpgsign=false "${@:2}"; }

# One appcast item as release.sh writes it (a made-up signature in the right shape).
SIG="$(printf 'a%.0s' $(seq 86))=="
appcast_item() {
  echo "<item><title>Version $1</title><sparkle:version>$1</sparkle:version><sparkle:shortVersionString>$1</sparkle:shortVersionString><sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion><enclosure url=\"https://example.com/releases/download/v$1/DeployCenter-$1-universal.zip\" length=\"1000\" type=\"application/octet-stream\" sparkle:edSignature=\"$SIG\" /></item>"
}
# A repo with VERSION, a home page and an appcast. $1 VERSION, $2 site version, $3.. appcast items.
release_repo() {
  local d v="$1" site="$2"; shift 2
  d="$(mktemp -d "$tmp/rel-XXXXXX")"
  mkdir -p "$d/site"
  echo "$v" > "$d/VERSION"
  printf '<script type="application/ld+json">{"@type": "SoftwareApplication", "softwareVersion": "%s"}</script>\n<p id="version">Version %s · <a href="/">notes</a></p>\n' "$site" "$site" > "$d/site/index.html"
  {
    echo '<?xml version="1.0" encoding="utf-8"?>'
    echo '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>t</title>'
    for i in "$@"; do appcast_item "$i"; done
    echo '</channel></rss>'
  } > "$d/site/appcast.xml"
  g "$d" init -q && g "$d" add -A && g "$d" commit -qm init
  echo "$d"
}
gate() { python3 -I "$repo/scripts/check-release.py" "$1" 2>&1; }

# --- check-release.py: the release gate ------------------------------------------------------
d="$(release_repo 1.2.0 1.2.0 1.2.0 1.1.0)"; g "$d" tag v1.2.0
out="$(gate "$d")"; expect "gate: released and in step" "$?" 0
contains "gate: says what it saw" "$out" "VERSION 1.2.0 (tagged), site 1.2.0, appcast 1.2.0"

d="$(release_repo 1.2.0 1.2.0 1.1.0)"
out="$(gate "$d")"; expect "gate: after the bump, before publishing, the appcast may lag" "$?" 0

g "$d" tag v1.2.0
out="$(gate "$d")"; expect "gate: tagged but not in the appcast fails" "$?" 1
contains "gate: names the appcast PR" "$out" "merge the appcast-1.2.0 PR"

d="$(release_repo 1.2.0 1.1.0 1.1.0)"
out="$(gate "$d")"; expect "gate: an old site version fails" "$?" 1
contains "gate: names the line under the button" "$out" 'says "Version 1.1.0", VERSION is 1.2.0'
contains "gate: names the JSON-LD" "$out" '"softwareVersion" is 1.1.0'

d="$(release_repo 1.2.0 1.2.0 1.3.0 1.2.0)"
out="$(gate "$d")"; expect "gate: an appcast newer than VERSION fails" "$?" 1
contains "gate: says which" "$out" "newest item is 1.3.0, newer than VERSION 1.2.0"

d="$(release_repo 1.10.0 1.10.0 1.9.0 1.10.0)"; g "$d" tag v1.10.0
out="$(gate "$d")"; expect "gate: versions compare as numbers, not text" "$?" 0

d="$(release_repo 1.2.0 1.2.0 1.1.0)"; printf '<p>no version here</p>\n' > "$d/site/index.html"
out="$(gate "$d")"; expect "gate: a home page without the version fails" "$?" 1
contains "gate: says it is missing" "$out" 'no "Version x.y.z ·" line'

d="$(release_repo 1.2.0 1.2.0 1.1.0)"; echo '<rss><channel>' > "$d/site/appcast.xml"
out="$(gate "$d")"; expect "gate: a broken appcast fails" "$?" 1

# The JSON-LD download link names a release that exists.
dl_repo() {  # dl_repo <VERSION 1.2.0 site> <version in downloadUrl>
  local d; d="$(release_repo 1.2.0 1.2.0 1.1.0)"
  printf '{"downloadUrl": "https://example.com/releases/download/v%s/DeployCenter-%s-universal.zip"}\n' "$1" "$1" >> "$d/site/index.html"
  g "$d" tag v1.1.0; echo "$d"
}
d="$(dl_repo 1.1.0)"; out="$(gate "$d")"; expect "gate: before publishing, the download link names the release before" "$?" 0
d="$(dl_repo 1.2.0)"; out="$(gate "$d")"; expect "gate: a download link without a tag fails" "$?" 1
contains "gate: says the tag is missing" "$out" "no such tag"
d="$(dl_repo 1.1.0)"; g "$d" tag v1.2.0; out="$(gate "$d")"
contains "gate: once tagged the download link must move on" "$out" 'still names v1.1.0'

# The pins Package.swift repeats, and the version in CITATION.cff.
pins_repo() {  # pins_repo <macOS in Package.swift> <Sparkle in Package.swift> <version in CITATION.cff>
  local d; d="$(release_repo 1.2.0 1.2.0 1.2.0 1.1.0)"
  mkdir -p "$d/scripts"
  printf 'SPARKLE_VERSION=2.0.0\n' > "$d/scripts/sparkle.sh"
  printf 'platforms: [.macOS(.v%s)]\n.package(url: "https://example.com/Sparkle", exact: "%s")\n' "$1" "$2" > "$d/Package.swift"
  printf 'version: "%s"\n' "$3" > "$d/CITATION.cff"
  echo "$d"
}
d="$(pins_repo 15 1.9.0 1.1.0)"
out="$(gate "$d")"; expect "gate: a stale Package.swift and CITATION.cff fail" "$?" 1
contains "gate: names the Sparkle pin" "$out" "the Sparkle version is 1.9.0, scripts/sparkle.sh says 2.0.0"
contains "gate: names the citation" "$out" "CITATION.cff: says version 1.1.0"

# Each appcast item must be one Sparkle can install.
item_case() {  # item_case <name> <sed expression on the appcast> <expected text>
  local d out; d="$(release_repo 1.2.0 1.2.0 1.2.0 1.1.0)"
  sed -i.bak "$2" "$d/site/appcast.xml" && rm -f "$d/site/appcast.xml.bak"
  out="$(gate "$d")"; expect "gate: $1 fails" "$?" 1
  contains "gate: $1 is named" "$out" "$3"
}
item_case "an item without a signature" 's/ sparkle:edSignature="[^"]*"//' "1.2.0: no valid sparkle:edSignature"
item_case "a cut-off signature" 's/sparkle:edSignature="aaaa/sparkle:edSignature="/' "no valid sparkle:edSignature"
item_case "an http enclosure" 's#https://example.com/releases/download/v1.1.0#http://example.com/releases/download/v1.1.0#' "1.1.0: enclosure URL is not https"
item_case "an enclosure of another release" 's#v1.1.0/DeployCenter-1.1.0#v1.2.0/DeployCenter-1.2.0#' "1.1.0: enclosure URL names another release"
item_case "a length of 0" 's/length="1000"/length="0"/' "enclosure length is not a number above 0"
item_case "versions that differ" 's#<sparkle:version>1.1.0</sparkle:version>#<sparkle:version>1.0.9</sparkle:version>#' "sparkle:version 1.0.9 and shortVersionString 1.1.0 differ"
item_case "an item without a minimum macOS" 's#<sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>##' "no sparkle:minimumSystemVersion"
d="$(release_repo 1.2.0 1.2.0 1.2.0 1.2.0)"
out="$(gate "$d")"; expect "gate: a version listed twice fails" "$?" 1
contains "gate: names the twice-listed version" "$out" "1.2.0 is listed twice"

# build.sh: the Sparkle keys of Info.plist
d="$(release_repo 1.2.0 1.2.0 1.2.0)"; cp "$repo/build.sh" "$d/"
out="$(gate "$d")"; expect "gate: the repo's build.sh passes" "$?" 0
grep -v SUVerifyUpdateBeforeExtraction "$repo/build.sh" > "$d/build.sh"
out="$(gate "$d")"; expect "gate: build.sh without SUVerifyUpdateBeforeExtraction fails" "$?" 1
contains "gate: names SUVerifyUpdateBeforeExtraction" "$out" "SUVerifyUpdateBeforeExtraction"
sed 's#SPARKLE_FEED_URL:-https://#SPARKLE_FEED_URL:-http://#' "$repo/build.sh" > "$d/build.sh"
out="$(gate "$d")"; expect "gate: an http feed fails" "$?" 1
contains "gate: names the feed" "$out" "FEED_URL is not an https URL"
sed 's#^PUBLIC_ED_KEY="${SPARKLE_PUBLIC_KEY:-[^}]*}"#PUBLIC_ED_KEY="${SPARKLE_PUBLIC_KEY:-}"#' "$repo/build.sh" > "$d/build.sh"
out="$(gate "$d")"; expect "gate: an empty public key fails" "$?" 1
contains "gate: names the key" "$out" "PUBLIC_ED_KEY is not a 32-byte"

# release.sh reads back what install.sh and self-update trust (it needs a Mac and gh, so only its text is checked here).
expect "release.sh: reads checksums.txt back from the draft" "$(grep -c -- '--pattern checksums.txt' "$repo/release.sh")" 1
expect "release.sh: compares it byte for byte" "$(grep -c 'cmp -s "$got_dir/checksums.txt" "$DIST/checksums.txt"' "$repo/release.sh")" 1
expect "release.sh: fetches the CLI tarball and checksums.txt from their public URLs" "$(grep -c 'releases/download/$TAG/$(basename "$CLI")"\|releases/download/$TAG/checksums.txt"' "$repo/release.sh")" 2

# --- bump.sh: VERSION, CHANGELOG.md and the home page move together ------------------------
bump_repo() {
  local d; d="$(mktemp -d "$tmp/bump-XXXXXX")"
  mkdir -p "$d/scripts" "$d/site"
  cp "$repo/scripts/bump.sh" "$d/scripts/"
  echo "$1" > "$d/VERSION"
  printf '# Changelog\n\n## Unreleased\n\n- A change.\n\n## %s\n\n- Before.\n' "$1" > "$d/CHANGELOG.md"
  printf '[{"softwareVersion": "%s"}, {"softwareVersion": "%s"}]\n<p>Version %s · notes</p>\n' "$2" "$2" "$2" > "$d/site/index.html"
  printf '# Deploy Center\n\n- Version: %s (macOS app and CLI).\n' "$2" > "$d/site/llms.txt"
  echo "$d"
}
d="$(bump_repo 1.2.0 1.2.0)"
out="$(bash "$d/scripts/bump.sh" patch 2>&1)"; expect "bump: patch works" "$?" 0
expect "bump: VERSION" "$(cat "$d/VERSION")" 1.2.1
contains "bump: CHANGELOG has the new section" "$(cat "$d/CHANGELOG.md")" $'## Unreleased\n\n## 1.2.1 - 20'
contains "bump: CHANGELOG moves the entries under it" "$(cat "$d/CHANGELOG.md")" $'\n\n- A change.'
contains "bump: home page line" "$(cat "$d/site/index.html")" "Version 1.2.1 ·"
contains "bump: home page JSON-LD" "$(cat "$d/site/index.html")" '"softwareVersion": "1.2.1"'
expect "bump: both JSON-LD entries (app and CLI) on one line" "$(grep -o '"softwareVersion": "1.2.1"' "$d/site/index.html" | wc -l | tr -d ' ')" 2
contains "bump: llms.txt" "$(cat "$d/site/llms.txt")" "- Version: 1.2.1 (macOS"

d="$(bump_repo 1.2.0 1.2.0)"; mkdir -p "$d/examples"
printf '      - uses: o/deploy-center/integrations/action@v1.2.0\n        env: { DEPLOYS_VERSION: "1.2.0" }\n' > "$d/examples/my flow.yml"
bash "$d/scripts/bump.sh" patch >/dev/null 2>&1
contains "bump: the action pin of an example moves" "$(cat "$d/examples/my flow.yml")" "integrations/action@v1.2.1"
contains "bump: the CLI version of an example moves" "$(cat "$d/examples/my flow.yml")" 'DEPLOYS_VERSION: "1.2.1"'
# On macOS `grep -Z` means "decompress", not "end each name with a NUL byte": the loops would never run there.
expect "bump: no grep -Z (BSD grep reads it as decompress)" "$(grep -cE 'grep -[a-zA-Z]*Z' "$repo/scripts/bump.sh")" 0

d="$(bump_repo 1.2.0 1.1.0)"
out="$(bash "$d/scripts/bump.sh" minor 2>&1)"; expect "bump: a home page on another version stops it" "$?" 1
contains "bump: says why" "$out" "site/index.html has no 'Version 1.2.0 ·'"
expect "bump: and changes nothing" "$(cat "$d/VERSION")" 1.2.0

# The changes/ fragments are merged (and removed) only after every check: a refused bump keeps them.
fragment_repo() {  # fragment_repo <home page version>
  local d; d="$(bump_repo 1.2.0 "$1")"; cp "$repo/scripts/changelog.py" "$d/scripts/"; mkdir -p "$d/changes"
  printf '# Changelog\n\n## Unreleased\n\n## 1.2.0\n\n- Before.\n' > "$d/CHANGELOG.md"
  printf -- '- From a pull request.\n' > "$d/changes/a.md"
  echo "$d"
}
d="$(fragment_repo 1.1.0)"; cp "$d/CHANGELOG.md" "$d/before"
out="$(bash "$d/scripts/bump.sh" patch 2>&1)"; expect "bump: a failed check with fragments stops it" "$?" 1
expect "bump: the fragment is still there" "$([ -f "$d/changes/a.md" ] && echo yes)" yes
expect "bump: and CHANGELOG.md is as it was" "$(cmp -s "$d/before" "$d/CHANGELOG.md" && echo same)" same
d="$(fragment_repo 1.2.0)"
out="$(bash "$d/scripts/bump.sh" patch 2>&1)"; expect "bump: fragments alone are something to release" "$?" 0
contains "bump: the fragment is in the new section" "$(cat "$d/CHANGELOG.md")" "- From a pull request."
expect "bump: and removed" "$([ -f "$d/changes/a.md" ] || echo gone)" gone

for pill in "index.html:New in" "de/index.html:Neu in"; do
  d="$(bump_repo 1.2.0 1.2.0)"; mkdir -p "$d/site/de"
  echo "<a>${pill#*:} 1.2: things</a>" >> "$d/site/${pill%%:*}"
  out="$(bash "$d/scripts/bump.sh" minor 2>&1)"; expect "bump: an old '${pill#*:}' pill stops it" "$?" 1
  contains "bump: names the pill" "$out" "${pill#*:} 1.2"
  expect "bump: and changes nothing" "$(cat "$d/VERSION")" 1.2.0
  out="$(bash "$d/scripts/bump.sh" patch 2>&1)"; expect "bump: a patch release keeps the '${pill#*:}' pill" "$?" 0
done

d="$(bump_repo 1.2.0 1.2.0)"; printf '%s\n' '- nothing' > "$d/CHANGELOG.md"
bash "$d/scripts/bump.sh" patch >/dev/null 2>&1; expect "bump: no Unreleased section fails" "$?" 1

# --- check-site.py and check-links.py: a broken page is caught -----------------------------
site="$tmp/site"; mkdir -p "$site/docs/a"
page() {  # $1 file, $2 canonical path, $3 extra body
  cat > "$site/$1" <<HTML
<!doctype html><html lang="en"><head><title>T</title>
<meta name="description" content="d"><link rel="canonical" href="https://deploycenter.app$2">
<meta property="og:title" content="t"><meta property="og:url" content="https://deploycenter.app$2">
<meta property="og:image" content="https://deploycenter.app/og.png">
<link rel="shortcut icon" href="/favicon.ico">
<script type="application/ld+json">{"@context": "https://schema.org", "@type": "WebPage"}</script>
</head><body><h1 id="top">T</h1>$3</body></html>
HTML
}
page index.html / '<a href="/docs/a/">a</a> <a href="#top">top</a>'
page docs/a/index.html /docs/a/ '<a href="/">home</a>'
touch "$site/favicon.ico"
printf '<urlset><url><loc>https://deploycenter.app/</loc></url><url><loc>https://deploycenter.app/docs/a/</loc></url></urlset>\n' > "$site/sitemap.xml"
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: a good site passes" "$?" 0
out="$(python3 "$repo/scripts/check-links.py" "$site" 2>&1)"; expect "check-links: a good site passes" "$?" 0

# --- check-a11y.py: the pages above have no skip link, no <main> and no footer ----------------
out="$(python3 -I "$repo/scripts/check-a11y.py" "$site" 2>&1)"; expect "check-a11y: a page without skip link and landmarks fails" "$?" 1
contains "check-a11y: names the skip link" "$out" "not a skip link"
contains "check-a11y: names the missing main" "$out" "0 <main>"
mkdir -p "$tmp/a11y/css"; cp "$repo/site/css/tokens.css" "$tmp/a11y/css/"
printf '<!doctype html><html lang="en"><body><a class="skip" href="#main">Skip</a><main id="main"><h1>T</h1><h2>S</h2></main><footer>f</footer></body></html>\n' > "$tmp/a11y/index.html"
out="$(python3 -I "$repo/scripts/check-a11y.py" "$tmp/a11y" 2>&1)"; expect "check-a11y: a page with skip link and landmarks passes" "$?" 0
printf '<!doctype html><html lang="en"><body><a class="skip" href="#main">Skip</a><main id="main"><h1>T</h1><h2 id="s">S</h2><table><tr><th>a</th></tr></table></main><footer>f</footer></body></html>\n' > "$tmp/a11y/index.html"
out="$(python3 -I "$repo/scripts/check-a11y.py" "$tmp/a11y" 2>&1)"; expect "check-a11y: a table without a name fails" "$?" 1
contains "check-a11y: says the table has no name" "$out" "without a name of its own"
sed -i.bak 's/<table>/<table aria-labelledby="s">/' "$tmp/a11y/index.html" && rm -f "$tmp/a11y/index.html.bak"
out="$(python3 -I "$repo/scripts/check-a11y.py" "$tmp/a11y" 2>&1)"; expect "check-a11y: a table named by its heading passes" "$?" 0
sed 's/--muted:#a3abbd/--muted:#555a66/' "$tmp/a11y/css/tokens.css" > "$tmp/a11y/css/t.new" && mv "$tmp/a11y/css/t.new" "$tmp/a11y/css/tokens.css"   # portable: BSD sed -i needs an argument
out="$(python3 -I "$repo/scripts/check-a11y.py" "$tmp/a11y" 2>&1)"; expect "check-a11y: low contrast in the tokens fails" "$?" 1
contains "check-a11y: names the pair" "$out" "--muted on --bg"

rm "$site/favicon.ico"
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: a missing rel=\"shortcut icon\" fails" "$?" 1
contains "check-site: names it" "$out" "broken link /favicon.ico"
touch "$site/favicon.ico"

page docs/a/index.html /docs/a/ '<a href="/docs/gone/">gone</a> <a href="/#nowhere">x</a>'
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: a broken link fails" "$?" 1
contains "check-site: names the link" "$out" "broken link /docs/gone/"
contains "check-site: names the anchor" "$out" "missing anchor /#nowhere"
out="$(python3 "$repo/scripts/check-links.py" "$site" 2>&1)"; expect "check-links: a broken link fails" "$?" 1
contains "check-links: names the link" "$out" "/docs/gone/"

page docs/a/index.html /docs/b/ ''
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: a page missing from the sitemap fails" "$?" 1
contains "check-site: names the canonical" "$out" "canonical https://deploycenter.app/docs/b/ is not in sitemap.xml"
page docs/a/index.html /docs/a/ '<p id="x">a</p><p id="x">b</p>'
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: an id used twice fails" "$?" 1
contains "check-site: names the id" "$out" 'id="x" is used twice'
page docs/a/index.html /docs/a/ '<details><summary>q</summary><p>run <code>deploys rollback <id></code></p></div>'
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: wrong nesting fails" "$?" 1
contains "check-site: names the placeholder read as a tag" "$out" '<id> is still open at </code>'
contains "check-site: names the stray end" "$out" '</div> without a start'

# --- new-guide.py: the template makes two pages that fit in, and a second run adds nothing twice ------------
ng="$tmp/ng"; mkdir -p "$ng/scripts" "$ng/site/de"; cp "$repo/scripts/new-guide.py" "$ng/scripts/"
cp -R "$repo/site/guides" "$ng/site/"; cp -R "$repo/site/de/anleitungen" "$ng/site/de/"; cp "$repo/site/sitemap.xml" "$repo/site/llms.txt" "$ng/site/"
expect "new-guide: the template is complete" "$(python3 "$ng/scripts/new-guide.py" "$repo/examples/guide-template.md" --check)" "new-guide: the file is complete"
python3 "$ng/scripts/new-guide.py" "$repo/examples/guide-template.md" >/dev/null; python3 "$ng/scripts/new-guide.py" "$repo/examples/guide-template.md" >/dev/null
new=turn-off-auto-deploy-on-example-host
# section: compare writes a comparison, into its own index and its own list in llms.txt.
cp -R "$repo/site/compare" "$ng/site/"; cp -R "$repo/site/de/vergleich" "$ng/site/de/"
sed -e 's/^section: guides/section: compare/' -e 's/^slug: .*/slug: example-compared/' -e 's/^slug-de: .*/slug-de: beispiel-vergleich/' "$repo/examples/guide-template.md" > "$tmp/cmp.md"
python3 "$ng/scripts/new-guide.py" "$tmp/cmp.md" >/dev/null
expect "new-guide: a comparison goes under /compare/ in both languages" "$(ls "$ng/site/compare/example-compared" "$ng/site/de/vergleich/beispiel-vergleich" | grep -c index.html):$(grep -c '/compare/example-compared/' "$ng/site/compare/index.html")" "2:2"
expect "new-guide: a comparison is listed under Comparisons" "$(awk '/^## /{h=$0} /example-compared/{print h}' "$ng/site/llms.txt")" "## Comparisons"
expect "new-guide: one card and one list entry, also after a second run" "$(grep -c "$new" "$ng/site/guides/index.html")" 2
expect "new-guide: one line in llms.txt, two addresses in the sitemap" "$(grep -c "$new" "$ng/site/llms.txt") $(grep -c "$new\|auto-deploy-bei-example-host" "$ng/site/sitemap.xml")" "1 2"
expect "new-guide: the FAQ is in the JSON-LD of both languages" \
  "$(for f in "$ng/site/guides/$new" "$ng/site/de/anleitungen/auto-deploy-bei-example-host-abschalten"; do sed -n '/ld+json/,/<\/script>/p' "$f/index.html" | sed '1d;$d' | jq '[.[] | select(.["@type"] == "FAQPage") | .mainEntity[]] | length'; done | tr '\n' ' ')" "2 2 "
sed '/^=== de/,$d' "$repo/examples/guide-template.md" > "$tmp/half.md"
out="$(python3 "$ng/scripts/new-guide.py" "$tmp/half.md" --check 2>&1)"; expect "new-guide: a file without German is not complete" "$?" 1
contains "new-guide: says what is missing" "$out" "no part '=== de'"

page docs/a/index.html /docs/a/ ''
sed -i.bak 's/"@type": "WebPage"/"@type": "WebPage",/' "$site/index.html"
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: broken JSON-LD fails" "$?" 1
contains "check-site: says so" "$out" "index.html: invalid JSON-LD"

# A section index whose ItemList leaves out one of its cards
cat > "$site/index.html" <<'HTML'
<!doctype html><html lang="en"><head><title>T</title>
<meta name="description" content="d"><link rel="canonical" href="https://deploycenter.app/">
<meta property="og:title" content="t"><meta property="og:url" content="https://deploycenter.app/">
<meta property="og:image" content="https://deploycenter.app/og.png">
<link rel="shortcut icon" href="/favicon.ico">
<script type="application/ld+json">{"@context": "https://schema.org", "@type": "CollectionPage", "mainEntity": {"@type": "ItemList", "itemListElement": []}}</script>
</head><body><h1 id="top">T</h1>
  <a href="/docs/a/"><b>A</b></a>
</body></html>
HTML
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: a card missing from the ItemList fails" "$?" 1
contains "check-site: names the card" "$out" "index.html: 1 card(s) not in the ItemList JSON-LD, e.g. /docs/a/"
sed -i.itemlist 's#"itemListElement": \[\]#"itemListElement": [{"@type": "ListItem", "position": 1, "url": "https://deploycenter.app/docs/a/", "name": "A"}]#' "$site/index.html"
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: an ItemList with every card passes" "$?" 0
rm -f "$site/index.html.itemlist"

page index.html / '<a href="/docs/a/">a</a>'
mkdir -p "$site/de" "$tmp/providers"; touch "$tmp/providers/one.sh"
page de/index.html /de/ ''
printf '(2 providers in all)\n' > "$site/llms.txt"
printf '<urlset><url><loc>https://deploycenter.app/</loc></url><url><loc>https://deploycenter.app/docs/a/</loc></url><url><loc>https://deploycenter.app/de/</loc></url></urlset>\n' > "$site/sitemap.xml"
out="$(python3 "$repo/scripts/check-site.py" "$site" 2>&1)"; expect "check-site: a German page without hreflang and a wrong provider count fail" "$?" 1
contains "check-site: names the German page" "$out" 'de/index.html: no hreflang="en"'
contains "check-site: names the provider count" "$out" "llms.txt: says 2 providers, providers/ has 1"
rm -rf "$site/de" "$site/llms.txt" "$tmp/providers"
printf '<urlset><url><loc>https://deploycenter.app/</loc></url><url><loc>https://deploycenter.app/docs/a/</loc></url></urlset>\n' > "$site/sitemap.xml"

# --- check-public.sh: personal data in a tracked file is caught -----------------------------
pub="$tmp/pub"; mkdir -p "$pub/scripts"
cp "$repo/scripts/check-public.sh" "$pub/scripts/"
printf 'Install into /Users/YOURNAME/bin.\nA test token: ghp_abcdefghijklmnopqrstuvwxyz0123\n' > "$pub/README.md"
g "$pub" init -q && g "$pub" add -A
out="$(bash "$pub/scripts/check-public.sh" 2>&1)"; expect "check-public: placeholders pass" "$?" 0
# The leaks are put together at run time, so this file itself passes check-public.sh.
r=Zq81LmX0pRt7Vw2Ys5Kb9Nc4
for leak in "/Us""ers/someone/Projects" "cp /Us""ers/someone/x /Users/Shared/x" "/Us""ers/Shared-other/p" "Team""Identifier=AB12CD34EF" "export GITHUB_TOKEN=gh""p_${r}${r:0:12}" \
            "sk-""ant-api03-$r" "gl""pat-$r" "tea""m_$r"; do
  echo "$leak" > "$pub/leak.txt"; g "$pub" add leak.txt
  out="$(bash "$pub/scripts/check-public.sh" 2>&1)"; rc=$?
  expect "check-public: catches ${leak:0:16}…" "$rc:$(grep -c '^leak.txt:1:' <<<"$out")" "1:1"
done
echo 'only a picture' > "$pub/leak.txt"; g "$pub" add leak.txt
out="$(bash "$pub/scripts/check-public.sh" 2>&1)"; expect "check-public: clean again" "$?" 0
echo 'for r in /Users/*; do [ "$r" = /Users/Shared ] || echo; done; ls /Users/Shared/x' > "$pub/leak.txt"; g "$pub" add leak.txt
out="$(bash "$pub/scripts/check-public.sh" 2>&1)"; expect "check-public: the system folder /Users/Shared passes" "$?" 0

# --- check-strings.py: every L(en, de) has both texts with the same values ------------------
sw="$tmp/strings.swift"
cat > "$sw" <<'SWIFT'
let a = L("\(n) \(n == 1 ? "commit" : "commits") waiting", "\(n) \(n == 1 ? "Commit wartet" : "Commits warten")")
let b = L("Deploy", "Deploy")
SWIFT
out="$(python3 -I scripts/check-strings.py "$sw" 2>&1)"; expect "strings: good pairs pass" "$?" 0
contains "strings: counts them" "$out" "2 L(en, de) pairs in 1 files, 0 problems"
cat > "$sw" <<'SWIFT'
let a = L("\(n) projects", "\(count) Projekte")
let b = L("Turn off auto-deploy for all", "Turn off auto-deploy for all")
let c = L("Open", "")
SWIFT
out="$(python3 -I scripts/check-strings.py "$sw" 2>&1)"; expect "strings: bad pairs fail" "$?" 1
contains "strings: other values" "$out" "strings.swift:1: English and German interpolate different values"
contains "strings: German left out" "$out" "strings.swift:2: the German text is the English one"
contains "strings: empty text" "$out" "strings.swift:3: an empty text"
# Interpolations nested three deep are compared too; a verb form that only picks between literals is not a value;
# a call with expressions instead of two literals is counted as not checked.
cat > "$sw" <<'SWIFT'
let a = L("Deep \(f(g(h(x)))) here", "Tief \(f(g(h(y)))) hier")
let b = L("\(n) \(n == 1 ? "file" : "files") moved", "\(n) \(n == 1 ? "Datei" : "Dateien") \(n == 1 ? "ist" : "sind") verschoben")
let c = L(plural(n, "a", "b"), plural(n, "c", "d"))
let d = L("x \\(word) \(k)", "y \\(Wort) \(k)")
SWIFT
out="$(python3 -I scripts/check-strings.py "$sw" 2>&1)"; expect "strings: three levels deep, other values fail" "$?" 1
contains "strings: three levels deep" "$out" "strings.swift:1: English and German interpolate different values"
expect "strings: a verb form and an escaped backslash are no values" "$(grep -c 'strings.swift:[24]:' <<<"$out")" 0
contains "strings: expressions are counted as not checked" "$out" "3 L(en, de) pairs in 1 files, 1 problems; 1 L(…) calls take expressions"
contains "strings: --unparsed lists them" "$(python3 -I scripts/check-strings.py --unparsed "$sw" 2>&1)" "not checked: "
expect "export-strings: the same pairs as check-strings" "$(python3 -I scripts/export-strings.py "$sw" | tail -n +2 | wc -l | tr -d ' ')" 3
printf 'let v = Text("\\(fmt(Date(timeIntervalSince1970: t), style: .short))")\n' > "$sw"
expect "export-strings: a text that is only an interpolation is no missing pair" "$(python3 -I scripts/export-strings.py --check --strict "$sw" >/dev/null 2>&1; echo $?)" 0

# --- homebrew-cask.sh ----------------------------------------------------------------------
sha="$(printf '%064d' 7)"
cask="$(scripts/homebrew-cask.sh 1.2.3 "$sha" 2>&1)"; expect "cask: exit 0" "$?" 0
contains "cask: version" "$cask" 'version "1.2.3"'
# Every job label of the app and the script is covered by the wildcards, so a new job cannot be forgotten.
contains "cask: uninstall unloads every job" "$cask" 'uninstall launchctl: [
              "app.deploycenter.*",
              "com.deploycenter.*",
            ],'
contains "cask: sha256" "$cask" "sha256 \"$sha\""
contains "cask: url of the release zip" "$cask" 'releases/download/v#{version}/DeployCenter-#{version}-universal.zip'
contains "cask: updates itself (Sparkle)" "$cask" "auto_updates true"
contains "cask: caveats say how to get the deploys command" "$cask" "brew install pschmetzer/tap/deploys"
contains "cask: zap removes the log and the preferences" "$cask" '"~/Library/Preferences/app.deploycenter.mac.plist"'
contains "cask: zap removes the app's history and caches" "$cask" '"~/Library/Application Support/app.deploycenter.mac",
    "~/Library/Caches/app.deploycenter.mac",'
contains "cask: zap removes the built-in browsers' sign-ins" "$cask" '"~/Library/HTTPStorages/app.deploycenter.mac",'
contains "cask: zap removes the built-in browsers' site data" "$cask" '"~/Library/WebKit/app.deploycenter.mac",'
contains "cask: livecheck reads the appcast the app reads" "$cask" 'strategy :sparkle, &:short_version'
contains "cask: macOS 15" "$cask" "depends_on macos: :sequoia"
if command -v ruby >/dev/null; then
  ruby -c <<<"$cask" >/dev/null 2>&1 && ok "cask: valid Ruby" || fail "cask: valid Ruby" "ruby -c failed"
fi
mkdir -p "$tmp/tap"
scripts/homebrew-cask.sh --write "$tmp/tap" --no-check 1.2.3 "$sha" >/dev/null 2>&1
[ -f "$tmp/tap/Casks/deploy-center.rb" ] && ok "cask --write" || fail "cask --write" "no Casks/deploy-center.rb"
scripts/homebrew-cask.sh 1.2 "$sha" >/dev/null 2>&1; expect "cask: bad version fails" "$?" 1
scripts/homebrew-cask.sh 1.2.3 abc >/dev/null 2>&1; expect "cask: bad sha fails" "$?" 1

# --- CI lane: scripts/build-docs.py and scripts/sparkle.sh catch what they promise to catch ---
# build-docs.py on a copy of the tracked files: a good tree builds; a link to a missing file or out
# of the repo stops it, with the file named.
docs="$tmp/docs-copy"; mkdir -p "$docs"
git -C "$repo" ls-files -z | (cd "$repo" && xargs -0 tar -cf - 2>/dev/null) | tar -xf - -C "$docs"
out="$(python3 "$docs/scripts/build-docs.py" 2>&1)"; rc=$?
expect "build-docs: the tree as it is builds" "$rc" 0
n="$(find "$docs/site/docs" -name index.html | wc -l | tr -d ' ')"
[ "$n" -ge 15 ] && ok "build-docs: the pages are written ($n)" || fail "build-docs: the pages are written" "only $n"
cp "$docs/docs/FAQ.md" "$tmp/faq.md"
printf '\nSee [the gone page](GONE.md).\n' >> "$docs/docs/FAQ.md"
out="$(python3 "$docs/scripts/build-docs.py" 2>&1)"; rc=$?
expect "build-docs: a link to a missing file fails" "$rc" 1
contains "build-docs: and names the file and the link" "$out" "docs/FAQ.md: link 'GONE.md'"
cp "$tmp/faq.md" "$docs/docs/FAQ.md"; printf '\nSee [up](../../outside.md).\n' >> "$docs/docs/FAQ.md"
out="$(python3 "$docs/scripts/build-docs.py" 2>&1)"; rc=$?
expect "build-docs: a link out of the repo fails" "$rc:$(grep -c 'points outside the repo' <<<"$out")" "1:1"
cp "$tmp/faq.md" "$docs/docs/FAQ.md"
# A "|" row without a header (a table split by a blank line) once made the build loop for ever.
printf '\n| lost row |\n' >> "$docs/docs/FAQ.md"
perl -e 'alarm 300; exec @ARGV' python3 "$docs/scripts/build-docs.py" >/dev/null 2>&1
expect "build-docs: a table row without a header does not hang the build" "$?" 0
cp "$tmp/faq.md" "$docs/docs/FAQ.md"
# The hand-written sitemap URLs get their lastmod from git (here no git: today), not by hand.
sed -i.bak 's#<loc>https://deploycenter.app/guides/</loc><lastmod>[^<]*#<loc>https://deploycenter.app/guides/</loc><lastmod>1999-01-01#' "$docs/site/sitemap.xml"
python3 "$docs/scripts/build-docs.py" >/dev/null 2>&1
expect "build-docs: a static page's lastmod comes from git, not the hand" \
  "$(grep -c '<lastmod>1999-01-01' "$docs/site/sitemap.xml"):$(grep -c "deploycenter.app/guides/</loc><lastmod>$(date +%Y-%m-%d)" "$docs/site/sitemap.xml")" "0:1"

# sparkle.sh with a stand-in curl: a download with the wrong SHA-256 is refused and not kept.
sp="$tmp/sparkle"; mkdir -p "$sp/scripts" "$sp/bin"
cp "$repo/scripts/sparkle.sh" "$sp/scripts/"
cat > "$sp/bin/curl" <<'C'
#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = -o ] && { echo "not sparkle" > "$2"; }; shift; done
C
chmod +x "$sp/bin/curl"
out="$(PATH="$sp/bin:$PATH" bash "$sp/scripts/sparkle.sh" 2>&1)"; rc=$?
expect "sparkle.sh: a wrong SHA-256 fails" "$rc" 1
contains "sparkle.sh: and says so" "$out" "Sparkle download has SHA-256"
expect "sparkle.sh: nothing is kept" "$(ls "$sp/vendor" 2>/dev/null | wc -l | tr -d ' ')" 0
printf '#!/bin/sh\nexit 22\n' > "$sp/bin/curl"
out="$(PATH="$sp/bin:$PATH" bash "$sp/scripts/sparkle.sh" 2>&1)"; rc=$?
expect "sparkle.sh: a failed download fails" "$rc:$(grep -c 'could not download' <<<"$out")" "1:1"

# check-site.py page rules (on the small site above): lang, alt, one h1, image weight, security.txt.
mv "$site/index.html.bak" "$site/index.html"
cs() { python3 "$repo/scripts/check-site.py" "$site" 2>&1; }
out="$(cs)"; expect "check-site: the small site passes again" "$?" 0
page docs/a/index.html /docs/a/ '<img src="/favicon.ico" width="1" height="1">'
out="$(cs)"; expect "check-site: an img without alt fails" "$?:$(grep -c 'has no alt' <<<"$out")" "1:1"
page docs/a/index.html /docs/a/ '<img src="/favicon.ico" alt="">'
out="$(cs)"; expect "check-site: alt=\"\" passes; no width/height only warns" "$?:$(grep -c '^warning: .*no width and height' <<<"$out")" "0:1"
page docs/a/index.html /docs/a/ '<h1>again</h1>'
out="$(cs)"; expect "check-site: two h1 fail" "$?:$(grep -c '2 <h1>' <<<"$out")" "1:1"
page docs/a/index.html /docs/a/ ''
sed -i.bak 's/<html lang="en">/<html>/' "$site/docs/a/index.html"
out="$(cs)"; expect "check-site: no html lang fails" "$?:$(grep -c 'no <html lang>' <<<"$out")" "1:1"
page docs/a/index.html /docs/a/ ''; rm -f "$site/docs/a/index.html.bak"
head -c 500000 /dev/zero > "$site/big.png"
out="$(cs)"; expect "check-site: an image over the limit fails" "$?:$(grep -c 'big.png: 488 KB' <<<"$out")" "1:1"
rm "$site/big.png"; mkdir -p "$site/.well-known"
printf 'Contact: mailto:security@example.com\n' > "$site/.well-known/security.txt"
out="$(cs)"; expect "check-site: security.txt without Expires fails" "$?:$(grep -c 'no Expires' <<<"$out")" "1:1"
printf 'Contact: mailto:security@example.com\nExpires: 2020-01-01T00:00:00Z\n' > "$site/.well-known/security.txt"
out="$(cs)"; expect "check-site: an expired security.txt fails" "$?:$(grep -c 'expired on 2020' <<<"$out")" "1:1"
printf 'Contact: mailto:security@example.com\nExpires: 2999-01-01T00:00:00Z\n' > "$site/.well-known/security.txt"
out="$(cs)"; expect "check-site: a valid security.txt passes" "$?" 0

# indexnow-urls.py: only what a push changed, and only URLs of the sitemap.
sm="$tmp/sitemap.xml"
printf '<urlset><url><loc>https://deploycenter.app/</loc></url><url><loc>https://deploycenter.app/guides/a/</loc></url><url><loc>https://deploycenter.app/docs/</loc></url><url><loc>https://deploycenter.app/docs/faq/</loc></url><url><loc>https://deploycenter.app/impressum.html</loc></url></urlset>\n' > "$sm"
iu() { printf '%s\n' "$@" | python3 -I "$repo/scripts/indexnow-urls.py" "$sm"; }
expect "indexnow: a changed guide is its URL" "$(iu site/guides/a/index.html)" '["https://deploycenter.app/guides/a/"]'
expect "indexnow: the home page" "$(iu site/index.html site/css/site.css)" '["https://deploycenter.app/"]'
expect "indexnow: a docs source means every docs URL" "$(iu docs/FAQ.md)" '["https://deploycenter.app/docs/", "https://deploycenter.app/docs/faq/"]'
expect "indexnow: a page not in the sitemap and CSS ping nothing" "$(iu site/404.html site/css/site.css app/Store.swift)" '[]'
expect "indexnow: a plain .html page" "$(iu site/impressum.html)" '["https://deploycenter.app/impressum.html"]'
expect "indexnow: --all is the sitemap" "$(python3 -I "$repo/scripts/indexnow-urls.py" "$sm" --all | jq length)" 5

# tests/suites.txt is the one list of suites that all.sh runs (welle10-tests.sh checks it against the files and ci.yml).
expect "suites: all.sh --list names script-tests.sh" "$(bash tests/all.sh --list | grep -c '^tests/script-tests.sh$')" 1
expect "suites: all.sh --jobs needs a number" "$(bash tests/all.sh --jobs x --list >/dev/null 2>&1; echo $?)" 2
expect "suites: all.sh --jobs 3 still lists the same suites" "$(bash tests/all.sh --jobs 3 --only team --list | tr '\n' ' ')" "tests/team-tests.sh "
expect "suites: all.sh --only team picks one" "$(bash tests/all.sh --only team --list | tr '\n' ' ')" "tests/team-tests.sh "

# check-docs.py: every page in docs/README.md, README.md and README.de.md alike, one h1, and the man page is current.
out="$(python3 -I scripts/check-docs.py 2>&1)"; expect "check-docs: the repo passes" "$?" 0
cd_tmp="$(mktemp -d)"; mkdir -p "$cd_tmp/docs"
printf '# Docs\n' > "$cd_tmp/docs/README.md"; printf '# R\n' > "$cd_tmp/README.md"; printf '# R\n' > "$cd_tmp/README.de.md"
printf '# Changelog\n\n## Unreleased\n\n- short\n- %0600d\n\n## 1.0.0\n\n- %0600d\n' 0 0 > "$cd_tmp/CHANGELOG.md"
out="$(python3 -I scripts/check-docs.py "$cd_tmp" 2>&1)"; expect "check-docs: a long Unreleased line only warns" "$?" 0
expect "check-docs: warns about the long Unreleased line, not the released one" "$(printf '%s\n' "$out" | grep -c '^warning: CHANGELOG.md:6: ')/$(printf '%s\n' "$out" | grep -c '^warning:')" "1/1"
printf '# T\n\n```bash\nif then\n```\n\n```bash\ndeploys status <project>\n```\n\n| a |\n|---|\n| 1 |\n\n| 2 |\n' > "$cd_tmp/x.md"
out="$(python3 -I scripts/check-docs.py "$cd_tmp" 2>&1)"
expect "check-docs: a shell example that does not parse is named, a placeholder is fine" "$(printf '%s\n' "$out" | grep -c '^x.md:.*does not parse')" 1
expect "check-docs: warns about a table row without a header" "$(printf '%s\n' "$out" | grep -c '^warning: x.md:15: ')" 1
rm -rf "$cd_tmp"

# build-man.py: the date field is set, so mandoc has nothing to warn about.
expect "man: .TH has a date" "$(sed -n 1p man/deploys.1 | grep -cE '^\.TH DEPLOYS 1 "[0-9]{4}-[0-9]{2}-[0-9]{2}" ')" 1

# The cask's oldest macOS comes from MIN_OS in build.sh.
min_os="$(sed -n 's/^MIN_OS="\([0-9][0-9]*\)[."].*/\1/p' build.sh | head -n 1)"
cask_out="$(RELEASE_REPO=fork/deploy-center scripts/homebrew-cask.sh 1.2.3 "$(printf 'a%.0s' $(seq 1 64))" 2>&1)"
case "$min_os" in 14) sym=sonoma ;; 15) sym=sequoia ;; 26) sym=tahoe ;; *) sym="?$min_os" ;; esac
contains "cask: depends_on macos follows MIN_OS ($min_os)" "$cask_out" "depends_on macos: :$sym"
contains "cask: a fork asks its own releases, not this feed" "$cask_out" "strategy :github_latest"
contains "cask: a fork release names its own repo" "$cask_out" "github.com/fork/deploy-center/releases"
contains "cask: uninstall removes the launchd jobs" "$cask_out" '"app.deploycenter.*"'

# check-site.py: a German page with fewer FAQ questions than its English twin fails; English text there is a warning.
s2="$tmp/s2"; mkdir -p "$s2/de"; touch "$s2/favicon.ico"
twin() {  # $1 file, $2 lang, $3 canonical path, $4 number of FAQ questions, $5 body
  python3 - "$s2/$1" "$2" "$3" "$4" "$5" <<'PY'
import json, sys
f, lang, path, n, body = sys.argv[1:]
qs = [{"@type": "Question", "name": f"Q{i}", "acceptedAnswer": {"@type": "Answer", "text": f"A{i}"}} for i in range(int(n))]
ld = json.dumps({"@context": "https://schema.org", "@type": "FAQPage", "mainEntity": qs})
site = "https://deploycenter.app"
open(f, "w").write(f"""<!doctype html><html lang="{lang}"><head><title>T</title><meta name="description" content="d">
<link rel="canonical" href="{site}{path}"><link rel="alternate" hreflang="en" href="{site}/"><link rel="alternate" hreflang="de" href="{site}/de/">
<meta property="og:title" content="t"><meta property="og:url" content="{site}{path}"><meta property="og:image" content="{site}/og.png">
<link rel="shortcut icon" href="/favicon.ico"><script type="application/ld+json">{ld}</script></head><body><h1>T</h1>
{''.join(f"<p>Q{i}</p><p>A{i}</p>" for i in range(int(n)))}{body}</body></html>""")
PY
}
printf '<urlset><url><loc>https://deploycenter.app/</loc></url><url><loc>https://deploycenter.app/de/</loc></url></urlset>\n' > "$s2/sitemap.xml"
twin index.html en / 2 ''
twin de/index.html de /de/ 2 '<p>Das ist eine Seite mit der Anleitung, die du für dein Projekt nutzen kannst, wenn du willst.</p>'
out="$(python3 "$repo/scripts/check-site.py" "$s2" 2>&1)"; expect "check-site: German and English twins with the same FAQ pass" "$?" 0
twin de/index.html de /de/ 1 '<p>This is a page with the guide that you can use for your project when you want to and it is not hard.</p>'
out="$(python3 "$repo/scripts/check-site.py" "$s2" 2>&1)"; expect "check-site: a German page with a question less fails" "$?" 1
contains "check-site: names the FAQ count" "$out" "1 FAQ questions, the English page index.html has 2"
contains "check-site: warns about an English paragraph" "$out" "reads as English"

# appcast.py --zip: the minimum macOS of the feed is the app's own (IDEEN-15 D126).
python3 - "$tmp/rel.zip" <<'PY'
import plistlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("Deploy Center.app/Contents/Info.plist", plistlib.dumps({"LSMinimumSystemVersion": "15.0"}))
    z.writestr("Deploy Center.app/Contents/Frameworks/Sparkle.framework/Resources/Info.plist", plistlib.dumps({"LSMinimumSystemVersion": "10.13"}))
PY
printf 'Notes\n' > "$tmp/notes.md"
sig="$(printf 'A%.0s' $(seq 1 86))=="
acast() { python3 -I scripts/appcast.py --appcast "$tmp/ac.xml" --version 1.2.3 --url https://example.com/rel.zip --length "$(wc -c < "$tmp/rel.zip" | tr -d ' ')" --signature "$sig" --notes "$tmp/notes.md" "$@" 2>&1; }
out="$(acast --zip "$tmp/rel.zip" --min-os 14.0)"; expect "appcast: --min-os that differs from the zip fails" "$?" 1
contains "appcast: says what the app asks for" "$out" "asks for macOS 15.0"
out="$(acast --zip "$tmp/rel.zip")"; expect "appcast: the zip's minimum is taken" "$?" 0
contains "appcast: writes the app's minimum, not a framework's" "$(cat "$tmp/ac.xml")" "<sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>"
out="$(acast --zip "$tmp/rel.zip" --min-os 15.0)"; expect "appcast: a matching --min-os passes" "$?" 0
out="$(acast --zip "$tmp/rel.zip" --length 11)"; expect "appcast: a --length that is not the zip's size fails" "$?" 1
contains "appcast: says the real size" "$out" "bytes"
out="$(acast --zip "$tmp/rel.zip" --url https://example.com/other.zip)"; expect "appcast: a --url that does not name the zip fails" "$?" 1
contains "appcast: names both files" "$out" "other.zip"

# appcast.py: Sparkle's optional fields, and --remove for a bad release (IDEEN-72 #544, #547).
rm -f "$tmp/ac.xml"
out="$(acast --zip "$tmp/rel.zip" --phased-rollout-interval 86400 --critical --channel beta --minimum-autoupdate-version 0.9.0)"; expect "appcast: the optional fields are accepted" "$?" 0
feed="$(cat "$tmp/ac.xml")"
contains "appcast: phased rollout" "$feed" "<sparkle:phasedRolloutInterval>86400</sparkle:phasedRolloutInterval>"
contains "appcast: critical update" "$feed" "<sparkle:criticalUpdate"
contains "appcast: channel" "$feed" "<sparkle:channel>beta</sparkle:channel>"
contains "appcast: minimum autoupdate version" "$feed" "<sparkle:minimumAutoupdateVersion>0.9.0</sparkle:minimumAutoupdateVersion>"
out="$(acast --zip "$tmp/rel.zip" --channel 'be ta')"; expect "appcast: a channel with a space fails" "$?" 1
out="$(python3 -I scripts/appcast.py --appcast "$tmp/ac.xml" --remove 9.9.9 2>&1)"; expect "appcast: removing a version that is not there fails" "$?" 1
out="$(python3 -I scripts/appcast.py --appcast "$tmp/ac.xml" --remove 1.2.3 2>&1)"; expect "appcast: --remove takes the version out" "$?" 0
case "$(cat "$tmp/ac.xml")" in *"<sparkle:version>1.2.3<"*) fail "appcast: the removed version is still in the feed" ;; *) ok "appcast: the removed version is gone from the feed" ;; esac
contains "appcast: the channel itself stays" "$(cat "$tmp/ac.xml")" "<title>Deploy Center</title>"
rm -f "$tmp/ac.xml"

# appcast.py on a feed as Sparkle's own tools wrote it: CDATA notes, a channel, delta enclosures, and the version as an
# attribute of the enclosure (older generate_appcast). Nothing is lost, and those versions count like the others.
cat > "$tmp/ac.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Deploy Center</title>
<item><title>1.2.3</title><description><![CDATA[<p>Old & <b>bold</b></p>]]></description>
<enclosure url="https://example.com/a.zip" sparkle:version="1.2.3" length="1" type="application/octet-stream"/></item>
<item><title>1.1.0</title><sparkle:version>1.1.0</sparkle:version><sparkle:channel>beta</sparkle:channel><description><![CDATA[<p>a < b</p>]]></description>
<enclosure url="https://example.com/b.zip" length="1" type="application/octet-stream"/>
<sparkle:deltas><enclosure url="https://example.com/d.delta" sparkle:deltaFrom="1.0.0" length="1" type="application/octet-stream"/></sparkle:deltas></item>
<item><title>1.0.0</title><enclosure url="https://example.com/c.zip" sparkle:version="1.0.0" length="1" type="application/octet-stream"/></item>
</channel></rss>
XML
out="$(acast)"; expect "appcast: adds to a feed from Sparkle's tools" "$?" 0
feed="$(cat "$tmp/ac.xml")"
expect "appcast: an item with the version on its enclosure is replaced, not doubled" "$(grep -c '<title>1.2.3</title>' <<<"$feed") $(grep -c '<sparkle:version>1.2.3<' <<<"$feed")" "0 1"
contains "appcast: CDATA notes keep their text" "$feed" "&lt;p&gt;a &lt; b&lt;/p&gt;"
contains "appcast: the channel of an old item stays" "$feed" "<sparkle:channel>beta</sparkle:channel>"
contains "appcast: delta enclosures stay" "$feed" "https://example.com/d.delta"
out="$(python3 -I scripts/appcast.py --appcast "$tmp/ac.xml" --prune 2 2>&1)"; expect "appcast: --prune on that feed" "$?" 0
expect "appcast: --prune drops the oldest there too" "$(grep -c 'c.zip' "$tmp/ac.xml") $(grep -c 'd.delta' "$tmp/ac.xml")" "0 1"

# appcast.py --prune N and --short-notes: a feed that does not grow, notes that are the Highlights and a link.
rm -f "$tmp/ac.xml"
for v in 1.2.1 1.2.2 1.2.3 1.10.0; do python3 -I scripts/appcast.py --appcast "$tmp/ac.xml" --version "$v" --url "https://example.com/rel.zip" --length "$(wc -c < "$tmp/rel.zip" | tr -d ' ')" --signature "$sig" --notes "$tmp/notes.md" >/dev/null 2>&1; done
out="$(python3 -I scripts/appcast.py --appcast "$tmp/ac.xml" --prune 2 2>&1)"; expect "appcast: --prune N works" "$?" 0
expect "appcast: --prune keeps the newest by version, not by text" "$(grep -o '<sparkle:version>[^<]*' "$tmp/ac.xml" | sed 's/.*>//' | tr '\n' ' ')" "1.10.0 1.2.3 "
out="$(python3 -I scripts/appcast.py --appcast "$tmp/ac.xml" --prune 0 2>&1)"; expect "appcast: --prune 0 is refused" "$?" 1
printf '### Highlights\n\n- one big thing\n\n### All changes\n\n- a small thing\n' > "$tmp/long-notes.md"
rm -f "$tmp/ac.xml"
python3 -I scripts/appcast.py --appcast "$tmp/ac.xml" --version 1.2.3 --url https://example.com/rel.zip --length "$(wc -c < "$tmp/rel.zip" | tr -d ' ')" --signature "$sig" --notes "$tmp/long-notes.md" --short-notes --release-page https://example.com/page >/dev/null 2>&1
feed="$(cat "$tmp/ac.xml")"
contains "appcast: --short-notes keeps the Highlights" "$feed" "one big thing"
contains "appcast: --short-notes links the full notes" "$feed" "[All changes](https://example.com/page)"
case "$feed" in *"a small thing"*) fail "appcast: --short-notes leaves the long list out" "still there" ;; *) ok "appcast: --short-notes leaves the long list out" ;; esac
# A section whose bullets go on after a blank line with no heading: only the first block is Highlights.
printf '### Highlights\n\n- one big thing\n- another\n\n- a small thing\n' > "$tmp/long-notes.md"
rm -f "$tmp/ac.xml"
python3 -I scripts/appcast.py --appcast "$tmp/ac.xml" --version 1.2.3 --url https://example.com/rel.zip --length "$(wc -c < "$tmp/rel.zip" | tr -d ' ')" --signature "$sig" --notes "$tmp/long-notes.md" --short-notes >/dev/null 2>&1
feed="$(cat "$tmp/ac.xml")"
contains "appcast: --short-notes keeps the whole first block" "$feed" "another"
case "$feed" in *"a small thing"*) fail "appcast: --short-notes stops at the first blank line" "still there" ;; *) ok "appcast: --short-notes stops at the first blank line" ;; esac
rm -f "$tmp/ac.xml"

# release.sh notes_cap: a GitHub release text stays under the limit, cut between lines, with a link to the rest.
eval "$(sed -n '/^notes_cap()/,/^}/p' release.sh)"
expect "release: short notes stay as they are" "$(printf -- '- a\n- b\n' | notes_cap 100 https://example.com/log)" "$(printf -- '- a\n- b')"
expect "release: long notes are cut between lines and linked" "$(printf -- '- aaaa\n- bbbb\n- c\n' | notes_cap 10 https://example.com/log)" "$(printf -- '- aaaa\n\n[All changes](https://example.com/log)')"
contains "release: the GitHub notes are capped" "$(cat release.sh)" 'notes_of | notes_cap 120000'

# scripts/verify-app.sh: the checks of VERIFY.md in one command (the checks themselves need a Mac; the calls are checked here).
out="$(bash scripts/verify-app.sh 2>&1)"; expect "verify-app: no argument is a usage error" "$?" 2
out="$(bash scripts/verify-app.sh "$tmp/none.zip" 2>&1)"; expect "verify-app: a missing file is refused" "$?" 2
out="$(bash scripts/verify-app.sh "$tmp/rel.zip" --sha256 xyz 2>&1)"; expect "verify-app: a short checksum is refused" "$?" 2
out="$(bash scripts/verify-app.sh --help 2>&1)"; expect "verify-app: --help works" "$?" 0
contains "verify-app: says what it checks" "$out" "Hardened Runtime"

# release.sh: a release runs every suite, and its tag is an annotated one that git made, not the lightweight one of gh.
contains "release: publishing runs every suite" "$(cat release.sh)" 'bash tests/all.sh > "$pre_log"'
rt="$(mktemp -d)"
git init -q --bare "$rt/origin.git"; git init -q "$rt/w"
mkdir -p "$rt/w/scripts" "$rt/bin"; printf '#!/bin/bash\nexit "${PUBLIC_RC:-0}"\n' > "$rt/w/scripts/check-public.sh"; chmod +x "$rt/w/scripts/check-public.sh"
printf '#!/bin/bash\nexit "${TAG_THERE:-1}"\n' > "$rt/bin/gh"; chmod +x "$rt/bin/gh"
git -C "$rt/w" -c user.name=t -c user.email=t@users.noreply.github.com commit -q --allow-empty -m one
git -C "$rt/w" remote add origin "https://github.com/acme/app.git"
# The stand-in for GitHub: the address is exchanged only when git connects.
printf '[url "%s"]\n\tinsteadOf = https://github.com/acme/app.git\n' "$rt/origin.git" > "$rt/gitconfig"
rel_tag() {  # rel_tag <owner/repo>: release_tag of release.sh in the stand-in clone
  ( cd "$rt/w" && PATH="$rt/bin:$PATH" GIT_CONFIG_GLOBAL="$rt/gitconfig" GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@users.noreply.github.com \
    bash -c 'die() { echo "$*" >&2; exit 1; }; eval "$(sed -n "/^release_tag() {/,/^}/p" "$1")"; REPO="$2" TAG=v9.9.9 VERSION=9.9.9 COMMIT="$(git rev-parse HEAD)"; release_tag' _ "$repo/release.sh" "$1" ) 2>&1
}
out="$(PUBLIC_RC=1 rel_tag acme/app)"; expect "release_tag: a tag with personal data is not pushed, and not left behind" \
  "$?:$(git -C "$rt/origin.git" tag | wc -l | tr -d ' '):$(git -C "$rt/w" tag | wc -l | tr -d ' ')" "1:0:0"
out="$(rel_tag acme/app)"; expect "release_tag: succeeds" "$?" 0
expect "release_tag: the pushed tag is annotated and on the commit" \
  "$(git -C "$rt/origin.git" cat-file -t v9.9.9):$(git -C "$rt/origin.git" rev-parse 'v9.9.9^{commit}')" "tag:$(git -C "$rt/w" rev-parse HEAD)"
contains "release_tag: without a signing key it says so" "$out" "not signed"
expect "release_tag: a tag that is on GitHub already is left alone" "$(TAG_THERE=0 rel_tag acme/app >/dev/null; echo $?)" 0
git -C "$rt/w" config user.signingkey ABCD1234
out="$(rel_tag acme/app)"; contains "release_tag: an unsigned tag left from before is not pushed once there is a key" "$out" "is not signed"
git -C "$rt/w" config --unset user.signingkey
git -C "$rt/w" remote set-url origin "https://github.com/xacme/app.git"
printf '[url "%s"]\n\tinsteadOf = https://github.com/xacme/app.git\n[url "%s"]\n\tinsteadOf = https://github.com/acme/app.git\n' "$rt/other.git" "$rt/origin.git" > "$rt/gitconfig"
git init -q --bare "$rt/other.git"; git -C "$rt/origin.git" tag -d v9.9.9 >/dev/null
rel_tag acme/app >/dev/null
expect "release_tag: an origin that only ends like the repository gets no tag" "$(git -C "$rt/other.git" tag | wc -l | tr -d ' '):$(git -C "$rt/origin.git" tag)" "0:v9.9.9"
git -C "$rt/w" remote set-url origin "https://github.com/acme/app.git"
git -C "$rt/w" remote set-url --push origin "https://github.com/xacme/app.git"
git -C "$rt/origin.git" tag -d v9.9.9 >/dev/null
rel_tag acme/app >/dev/null
expect "release_tag: a push address elsewhere gets no tag" "$(git -C "$rt/other.git" tag | wc -l | tr -d ' '):$(git -C "$rt/origin.git" tag)" "0:v9.9.9"
for evil in "https://evil.example/path@github.com/acme/app.git" "https://evil.example?@github.com/acme/app.git" "https://evil.example#@github.com/acme/app.git" 'https://evil.example\@github.com/acme/app.git'; do
  git -C "$rt/w" remote set-url --push origin "$evil"
  printf '[url "%s"]\n\tinsteadOf = %s\n[url "%s"]\n\tinsteadOf = https://github.com/acme/app.git\n' "$rt/other.git" "${evil//\\/\\\\}" "$rt/origin.git" > "$rt/gitconfig"
  git -C "$rt/origin.git" tag -d v9.9.9 >/dev/null 2>&1
  rel_tag acme/app >/dev/null
  expect "release_tag: another host before the @ gets no tag ($evil)" "$(git -C "$rt/other.git" tag | wc -l | tr -d ' '):$(git -C "$rt/origin.git" tag)" "0:v9.9.9"
done
rm -rf "$rt"

# release.sh: --open-prs belongs to publishing, a deadline is a number of time, the pre-upload check is verify-app.sh.
out="$(./release.sh --open-prs --dry-run 2>&1)"; expect "release: --open-prs without --publish is refused" "$?" 1
out="$(NOTARY_DEADLINE=soon ./release.sh --dry-run 2>&1)"; expect "release: a wrong NOTARY_DEADLINE is refused" "$?" 1
contains "release: says what a deadline looks like" "$out" "NOTARY_DEADLINE must be like"
contains "release: the pre-upload check is verify-app.sh" "$(cat release.sh)" 'scripts/verify-app.sh "$ZIP"'
contains "release: the app is smoke-tested before the upload" "$(cat release.sh)" "deploys --version fails inside the app"
contains "release: the stable zip name is an asset" "$(cat release.sh)" "DeployCenter-universal.zip"
# release.sh, the wait for Apple: "info" failing (no network) goes on, more than 30 times, until Apple answers.
wait_loop() {  # wait_loop <rounds without a network> <deadline in seconds>
  bash -c "set -euo pipefail
    down=$1 calls=0 id=abc NOTARY_PROFILE=p NOTARY_DEADLINE_S=$2
    die() { echo \"die: \$*\"; exit 1; }
    refused() { die refused; }
    sleep() { SECONDS=\$((SECONDS + \$1)); }
    xcrun() { [ \"\$2\" = info ] || return 1; [ \"\$try\" -gt \"\$down\" ] || return 1; echo '{\"status\":\"Accepted\"}'; }
    $(sed -n '/^  wait_t0=\$SECONDS$/,/^  done$/p' "$repo/release.sh")
    echo \"accepted after \$try\"" 2>&1
}
expect "release: no network while waiting for Apple goes on past 30 tries" "$(wait_loop 40 100000 | tail -n 1)" "accepted after 41"
out="$(wait_loop 100000 600)"; expect "release: without a network the deadline ends the wait" "$?" 1
contains "release: the end is said, not silent" "$out" "is over and Apple has not answered"

# check-tests.py: a suite without a floor in tests/ok-baseline.txt is named; `nook` and `mac` suites are not asked.
fd="$tmp/floors"; mkdir -p "$fd/tests"
printf '# list\ntests/a.sh\ntests/b.sh tag:cli\ntests/c.sh mac\ntests/d.sh nook\n' > "$fd/tests/suites.txt"
printf 'tests/a.sh 5\n' > "$fd/tests/ok-baseline.txt"
out="$(python3 -I -c 'import runpy,sys; print("\n".join(runpy.run_path(sys.argv[1])["suites_without_floor"](sys.argv[2])))' "$repo/scripts/check-tests.py" "$fd")"
contains "check-tests: a suite without a floor is named" "$out" "tests/b.sh: no line in tests/ok-baseline.txt"
expect "check-tests: only that one" "$(grep -c . <<<"$out")" 1

# build.sh --install: a second copy in /Applications is named, with both paths and which one is old.
second_copy() {  # second_copy <version just installed> <version of the other copy, "" = none>
  local d="$tmp/copies-$1-${2:-none}"
  mkdir -p "$d/new.app/Contents"
  printf '<key>CFBundleShortVersionString</key><string>%s</string>\n' "$1" > "$d/new.app/Contents/Info.plist"
  if [ -n "$2" ]; then mkdir -p "$d/other.app/Contents"; printf '<key>CFBundleShortVersionString</key><string>%s</string>\n' "$2" > "$d/other.app/Contents/Info.plist"; fi
  bash -c "set -euo pipefail; $(sed -n '/^app_version() {/,/^}/p;/^second_copy_note() {/,/^}/p' "$repo/build.sh")
    second_copy_note '$d/new.app' '$d/other.app'" 2>&1
}
expect "build.sh: one copy, nothing to say" "$(second_copy 1.2.0 "")" ""
out="$(second_copy 1.10.0 1.9.0)"
contains "build.sh: a second copy names both paths" "$out" "also there:     $tmp/copies-1.10.0-1.9.0/other.app (1.9.0)"
contains "build.sh: the older second copy is said" "$out" "the older one is $tmp/copies-1.10.0-1.9.0/other.app"
contains "build.sh: an older local build is said" "$(second_copy 1.2.0 1.3.0)" "the older one is $tmp/copies-1.2.0-1.3.0/new.app"
contains "build.sh: the same version: the other copy lacks this build" "$(second_copy 1.2.0 1.2.0)" "both say 1.2.0"
contains "build.sh: --install looks in /Applications" "$(cat build.sh)" 'second_copy_note "$dest" "/Applications/Deploy Center.app"'

# build.sh --typecheck and --install, run for real on a small copy with stand-ins for every tool: which modules are
# checked, which architectures are built, whether a zip is packed. --install writes only below the stand-in HOME.
bs="$tmp/buildsh"; mkdir -p "$bs/bin" "$bs/repo/scripts" "$bs/repo/app/Localizable/de.lproj" "$bs/repo/widgets" "$bs/repo/shared" "$bs/home" "$bs/sparkle/Sparkle.framework"
cp "$repo/build.sh" "$bs/repo/"; echo 1.2.3 > "$bs/repo/VERSION"
touch "$bs/repo/app/A.swift" "$bs/repo/app/ShortcutSheet.swift" "$bs/repo/widgets/W.swift" "$bs/repo/shared/S.swift" "$bs/repo/deploys" \
  "$bs/repo/CHANGELOG.md" "$bs/repo/LICENSE" "$bs/repo/app/Localizable/de.lproj/"{Localizable,AppShortcuts,InfoPlist}.strings "$bs/sparkle/LICENSE"
mkdir -p "$bs/repo/providers" "$bs/repo/lib" "$bs/repo/docs" "$bs/repo/integrations/hooks" "$bs/repo/integrations/lib"
touch "$bs/repo/docs/roles.json" "$bs/repo/docs/deploy-center.schema.json" "$bs/repo/integrations/hooks/pre-push" "$bs/repo/integrations/lib/post.sh"
printf '#!/bin/bash\necho "%s"\n' "$bs/sparkle" > "$bs/repo/scripts/sparkle.sh"
printf '#!/bin/bash\nexit 0\n' > "$bs/repo/scripts/intents-metadata.sh"
cp "$bs/repo/scripts/intents-metadata.sh" "$bs/repo/scripts/dsym.sh"
echo 'print("")' > "$bs/repo/scripts/third-party-notices.py"
for t in codesign plutil strip otool xattr xcrun osascript; do printf '#!/bin/bash\nexit 0\n' > "$bs/bin/$t"; done
printf '#!/bin/bash\nexit 1\n' > "$bs/bin/pgrep"
cat > "$bs/bin/swiftc" <<'SH'
#!/bin/bash
[ "$1" = -version ] && { echo "stand-in swiftc"; exit 0; }
echo "$*" >> "$SWIFTC_LOG"
o=""; t=""; while [ $# -gt 0 ]; do case "$1" in -o) o="$2" ;; -target) t="${2%%-*}" ;; esac; shift; done
[ -z "$o" ] || echo "$t" > "$o"
SH
cat > "$bs/bin/lipo" <<'SH'
#!/bin/bash
if [ "$1" = -create ]; then shift; in=(); while [ "$1" != -output ]; do in+=("$1"); shift; done; cat "${in[@]}" > "$2"
else tr '\n' ' ' < "$2"; fi
SH
cat > "$bs/bin/ditto" <<'SH'
#!/bin/bash
if [ "$1" = -c ]; then touch "${@: -1}"; else mkdir -p "$2"; cp -R "$1/." "$2/"; fi
SH
chmod +x "$bs/bin"/* "$bs/repo/scripts/"*.sh
bsh() {  # bsh <build.sh arguments...>: the swiftc calls end up in $bs/swiftc.log
  : > "$bs/swiftc.log"
  env HOME="$bs/home" PATH="$bs/bin:$PATH" SWIFTC_LOG="$bs/swiftc.log" DC_MODULE_CACHE="$bs/modules" DEVELOPER_ID=- bash "$bs/repo/build.sh" "$@" 2>&1
}
targets() { sed -n 's/.*-target \([a-z0-9_]*\)-apple.*/\1/p' "$bs/swiftc.log" | sort -u | tr '\n' ' '; }
zip="$bs/repo/build/DeployCenter-1.2.3-universal.zip"
contains "build.sh: --typecheck passes" "$(bsh --typecheck)" "type check passed"
expect "build.sh: --typecheck checks the app and the widgets" "$(sed -n 's/.*-module-name \([A-Za-z]*\).*/\1/p' "$bs/swiftc.log" | tr '\n' ' ')" "DeployCenter DeployCenterWidgets "
contains "build.sh: --typecheck reads the widgets as an extension" "$(grep DeployCenterWidgets "$bs/swiftc.log")" "-application-extension"
contains "build.sh: --typecheck reads widgets/ and shared/" "$(grep DeployCenterWidgets "$bs/swiftc.log")" "widgets/W.swift shared/S.swift"
out="$(bsh --install)"
expect "build.sh: --install builds only this Mac's architecture" "$(targets)" "$(uname -m) "
contains "build.sh: --install is optimized" "$(cat "$bs/swiftc.log")" "-O -g"
expect "build.sh: --install packs no zip" "$([ -e "$zip" ] && echo zip || echo none)" none
contains "build.sh: --install says there is no zip" "$out" "no zip"
bsh --install --universal >/dev/null
expect "build.sh: --install --universal builds both" "$(targets)" "arm64 x86_64 "
expect "build.sh: --install --universal packs the zip" "$([ -e "$zip" ] && echo zip || echo none)" zip
bsh >/dev/null
expect "build.sh: without --install both are built, as for a release" "$(targets)" "arm64 x86_64 "

# build.sh: one notarize function for both signing branches, a clean-up trap, the new options.
expect "build.sh: notarize is defined once" "$(grep -c '^notarize() {' build.sh)" 1
expect "build.sh: both branches call it" "$(grep -c '^    notarize$' build.sh)" 2
expect "build.sh: notarytool is called in one place" "$(grep -c 'notarytool submit' build.sh)" 1
contains "build.sh: the notarization leftovers go with a trap" "$(grep -n "^trap " build.sh)" "notarize.zip"
contains "build.sh: Apple's log is printed on a refusal" "$(cat build.sh)" 'notarytool log "$nid"'
contains "build.sh: the strings files are linted" "$(cat build.sh)" "plutil -lint -s"
contains "build.sh: --typecheck is an option" "$(bash build.sh --help 2>&1)" "--typecheck"
contains "build.sh: --prune is an option" "$(bash build.sh --help 2>&1)" "--prune"
contains "build.sh: the Sparkle check interval is written down" "$(cat build.sh)" "<key>SUScheduledCheckInterval</key><integer>86400</integer>"
contains "build.sh: a release stops on a foreign library" "$(cat build.sh)" "not packing a release"

# build-docs.py security.xml: "tokens" as cost or usage is no security line, a token as a key is.
out="$(python3 -I - "$repo/scripts/build-docs.py" <<'PY'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
ns = {"re": re}
exec(src[src.index("SECURITY_RE = re.compile"):src.index("def sync_changelog_feed")], ns)
for line in ("claude-usage: tokens (input, output, cache) and an estimated cost",
             "long sessions: context, tokens, answers",
             "autofix gets a shorter build log: fewer tokens per run",
             "Pushover: the app token no longer appears among the process arguments",
             "the Claude token bar turns orange; a hook token is masked in the log"):
    print(int(ns["security_line"](line)), end="")
PY
)"
expect "build-docs: the security feed leaves token costs out and keeps keys" "$out" "00011"

# verify-feed.py: the newest item of the live feed, its size and its version (IDEEN-72 #543). The download is faked.
mkdir -p "$tmp/vf"; printf 'zipdata' > "$tmp/vf/r.zip"
cat > "$tmp/vf/feed.xml" <<'XML'
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
<item><sparkle:version>1.2.0</sparkle:version><enclosure url="https://example.com/old.zip" length="7" sparkle:edSignature="old"/></item>
<item><sparkle:version>1.10.0</sparkle:version><enclosure url="https://example.com/r.zip" length="LEN" sparkle:edSignature="sigsig"/></item>
</channel></rss>
XML
vf() {  # vf <length in the feed> <expected version>: the download is the local r.zip
  sed "s/LEN/$1/" "$tmp/vf/feed.xml" > "$tmp/vf/f.xml"
  python3 -I - "$repo/scripts/verify-feed.py" "$tmp/vf" "$2" <<'PY' 2>&1
import importlib.util, shutil, sys
spec = importlib.util.spec_from_file_location("vf", sys.argv[1]); vf = importlib.util.module_from_spec(spec); spec.loader.exec_module(vf)
d, expect = sys.argv[2], sys.argv[3]
real = vf.fetch
def fake(src, dest=None, limit=None):
    if dest is None:
        return real(d + "/f.xml")
    shutil.copy(d + "/r.zip", dest); return 7
vf.fetch = fake
vf.main(["--feed", "x", "--expect", expect, "--out", d + "/out"])
PY
}
out="$(vf 7 1.10.0)"; expect "verify-feed: the newest version (1.10 above 1.2) with the right size passes" "$?" 0
contains "verify-feed: prints what to check" "$out" "signature=sigsig"
out="$(vf 9 1.10.0)"; expect "verify-feed: a size that differs fails" "$?" 1
contains "verify-feed: names both sizes" "$out" "7 bytes, the feed says 9"
out="$(vf 7 1.11.0)"; expect "verify-feed: a feed still on the old version fails" "$?" 1
contains "verify-feed: says what to look at" "$out" "appcast PR"

# check-links.py --external: a failure is asked again, the allow list skips known false alarms and expires.
out="$(cd "$repo/scripts" && python3 -I - "$tmp/allow.txt" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("cl", "check-links.py"); cl = importlib.util.module_from_spec(spec); spec.loader.exec_module(cl)
open(sys.argv[1], "w").write("# note\nhttps://blocked.example.net/ 2999-01-01 bot wall\nhttps://old.example.net/ 2000-01-01 was down\nnot a line\n")
allow, stale = cl.load_allow(sys.argv[1], today="2026-12-14")
print("allow", len(allow), "stale", len(stale))
calls = []
def asker(url):
    calls.append(url)
    return 503 if calls.count(url) == 1 else 200
print("flaky", cl.check_external({"https://flaky.example.net/": {"a.html"}}, asker, allow, wait=0), len(calls))
print("dead", len(cl.check_external({"https://dead.example.net/": {"a.html"}}, lambda u: 404, allow, wait=0)))
print("skipped", cl.check_external({"https://blocked.example.net/x": {"a.html"}}, lambda u: 404, allow, wait=0))
PY
)"
contains "check-links: one valid allow line, two stale" "$out" "allow 1 stale 2"
contains "check-links: a passing failure is asked again" "$out" "flaky [] 2"
contains "check-links: a dead link stays dead" "$out" "dead 1"
contains "check-links: an allowed address is skipped" "$out" "skipped []"

# make-dmg.sh with fake Mac tools: an Applications link next to the app, signed, notarized; a refusal leaves no image.
fake="$tmp/dmg-bin"; mkdir -p "$fake" "$tmp/dmg/Deploy Center.app"
printf '#!/bin/sh\ncp -R "$1" "$2"\n' > "$fake/ditto"
printf '#!/bin/sh\nwhile [ $# -gt 1 ]; do [ "$1" = -srcfolder ] && src="$2"; shift; done\nls -l "$src" > "$1"\n' > "$fake/hdiutil"
printf '#!/bin/sh\necho "codesign $*" >> "%s/log"\n' "$tmp/dmg" > "$fake/codesign"
printf '#!/bin/sh\necho "xcrun $1 $2" >> "%s/log"\n[ "$1" = notarytool ] && echo "{\\"status\\":\\"${FAKE_STATUS:-Accepted}\\"}"\nexit 0\n' "$tmp/dmg" > "$fake/xcrun"
chmod +x "$fake"/*
PATH="$fake:$PATH" scripts/make-dmg.sh "$tmp/dmg/Deploy Center.app" "$tmp/dmg/a.dmg" "Developer ID Application: Example" prof >/dev/null 2>&1
expect "dmg: made" "$?" 0
contains "dmg: the Applications link" "$(cat "$tmp/dmg/a.dmg")" "Applications -> /Applications"
contains "dmg: the app" "$(cat "$tmp/dmg/a.dmg")" "Deploy Center.app"
contains "dmg: signed, then stapled" "$(tr '\n' ' ' < "$tmp/dmg/log")" "xcrun notarytool submit xcrun stapler staple"
FAKE_STATUS=Invalid PATH="$fake:$PATH" scripts/make-dmg.sh "$tmp/dmg/Deploy Center.app" "$tmp/dmg/b.dmg" "Developer ID Application: Example" prof >/dev/null 2>&1
expect "dmg: refused by Apple fails" "$?" 1
expect "dmg: and leaves no image" "$([ -e "$tmp/dmg/b.dmg" ] && echo there)" ""

# dsym.sh with fake tools: both slices end in one dSYM; a missing one is an error, not half a file.
printf '#!/bin/sh\nshift; out=""; in=""\nwhile [ $# -gt 0 ]; do if [ "$1" = -output ]; then out="$2"; shift; else in="$in $1"; fi; shift; done\ncat $in > "$out"\n' > "$fake/lipo"
chmod +x "$fake/lipo"
for a in arm64 x86_64; do
  d="$tmp/dsym/App-$a.dSYM/Contents"; mkdir -p "$d/Resources/DWARF"; echo "$a" > "$d/Resources/DWARF/App-$a"; echo plist > "$d/Info.plist"
done
PATH="$fake:$PATH" scripts/dsym.sh merge App "$tmp/dsym/out" "$tmp/dsym/App-arm64" "$tmp/dsym/App-x86_64"
expect "dsym: both architectures" "$(tr '\n' ' ' < "$tmp/dsym/out/App.dSYM/Contents/Resources/DWARF/App")" "arm64 x86_64 "
PATH="$fake:$PATH" scripts/dsym.sh merge App "$tmp/dsym/none" "$tmp/dsym/App-arm64" "$tmp/dsym/App-riscv" 2>/dev/null
expect "dsym: a missing slice fails" "$?" 1
expect "dsym: and writes nothing" "$([ -e "$tmp/dsym/none" ] && echo there)" ""

# Product names are written as their owners write them (the pattern is split so this file does not match itself).
wrong='(^|[^A-Za-z])Git''hub([^A-Za-z]|$)|Digital ?ocean([^A-Za-z.]|$)|Digital Ocean|Cloudflare pages|Aws Amplify|AWS amplify|Net''Lify|Ver''Cel'
out="$(git -C "$repo" grep -nIE "$wrong" -- docs site app shared ios/App widgets '*.md' ':!CHANGELOG.md' ':!docs/ROADMAP.md' ':!site/appcast.xml' | grep -v 'not "Digitalocean"' | head -5)"
expect "brands: GitHub, DigitalOcean, Cloudflare Pages and the others are spelled right" "$out" ""

echo
if [ "$fails" -gt 0 ]; then echo "$fails failed"; exit 1; fi
echo "All release tests passed."
