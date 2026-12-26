#!/bin/bash
# Builds a release: signed, notarized, stapled, zipped, with its SHA-256. The steps and what to do when one fails:
# docs/RELEASING.md.
#   ./release.sh                 build and notarize; the zip ends up in dist/
#   ./release.sh --publish       also create the GitHub release vVERSION (app zip, CLI tarball,
#                                checksums.txt), sign the zip for Sparkle into site/appcast.xml,
#                                and write the Homebrew cask and formula
#   ./release.sh --publish-only  publish the zip already in dist/ (after a failed upload; no new build)
#   ./release.sh --finish        after a release that is public already: only the appcast, cask and formula for
#                                the zip in dist/ (when signing, the appcast or the tap failed after publishing)
#   ./release.sh --verify-feed   after the appcast PR is merged: read the live feed, download the newest zip, check its size,
#                                its EdDSA signature and notarization ticket (nothing is changed anywhere)
#   ./release.sh --check-addons  only check that every add-on changed since the last release has a new version
#   ./release.sh ... --dry-run   run the checks, then only print what would be built, tagged and uploaded
#   ./release.sh --publish --open-prs   after publishing, also open the appcast pull request here and the tap pull request there
#                                (gh pr create); without it the commands are printed for you to run
#   ./release.sh --publish-only --force-republish   replace the files of a release that is already public (refused otherwise)
#
# Needs a "Developer ID Application" certificate and a notarytool profile. Give them as
# DEVELOPER_ID and NOTARY_PROFILE, or put them in .release.env (not tracked):
#   DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"
#   NOTARY_PROFILE=deploy-center
# The Sparkle signing key (EdDSA) lives in the login keychain; scripts/sparkle.sh fetches the tools.
#   SPARKLE_ACCOUNT=<keychain account of the key> (default: deploy-center; create once with
#   "$(scripts/sparkle.sh)/bin/generate_keys --account deploy-center").
# Optional: RELEASE_REPO=owner/name (default: the repo of the remote "origin"),
#           TAP_DIR=<a local clone of the Homebrew tap> (default: a fresh clone in dist/),
#           NOTARY_DEADLINE=3h (or 90m, 7200s, 600: seconds): the longest this script waits for Apple in all (default 6h).
# DEVELOPER_ID may also come from ~/.config/deploys/signing-identity, the file build.sh reads (.release.env wins, and a difference is said).
#
# Apple's answer can take an hour the first time. If the network drops while waiting, the
# submission keeps going at Apple; this script waits for the same submission again instead
# of giving up (build.sh's own --wait cannot). The notarized zip lives in dist/, which
# build.sh never touches, so a later ./build.sh cannot replace it with an unnotarized one.
set -euo pipefail
cd "$(dirname "$0")"

# The help is the first block of comment lines (up to the first empty comment line), not a fixed range of lines.
usage() { awk 'NR > 1 && /^#$/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0"; }
die() { echo "release.sh: $*" >&2; exit 1; }
# Temp files and folders of this run, removed on every way out (a failed upload must not leave the notes behind).
TMPS=()
cleanup() { [ "${#TMPS[@]}" -eq 0 ] || rm -rf "${TMPS[@]}"; }
trap cleanup EXIT

mode=build; dry=""; republish=""; open_prs=""
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry=1 ;;
    --force-republish) republish=1 ;;
    --open-prs) open_prs=1 ;;
    --publish|--publish-only|--finish)
      [ "$mode" = build ] || die "use only one of --publish, --publish-only and --finish"
      mode="${arg#--}" ;;
    --check-addons) mode="check-addons" ;;
    --verify-feed) mode="verify-feed" ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; echo >&2; echo "release.sh: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

[ -z "$open_prs" ] || [ "$mode" = publish ] || [ "$mode" = finish ] || [ "$mode" = publish-only ] || die "--open-prs belongs to --publish, --publish-only or --finish"

# Add-ons update by their own version (Claude Code reads plugin.json, VS Code and npm package.json):
# one that changed since the last release tag but kept its version never reaches anyone.
# Which number comes next stays the maintainer's call; this only refuses to forget it.
ADDON_VERSION_FILES="integrations/claude-code/.claude-plugin/plugin.json integrations/mcp/package.json integrations/vscode/package.json"
check_addons() {  # check_addons <commit>
  local base f dir old new bad=""
  base="$(git describe --tags --abbrev=0 --match 'v[0-9]*' "$1^" 2>/dev/null)" || { echo "release.sh: no earlier release tag; add-on versions not compared"; return 0; }
  for f in $ADDON_VERSION_FILES; do
    git cat-file -e "$1:$f" 2>/dev/null || continue
    dir="${f%/package.json}"; dir="${dir%/.claude-plugin/plugin.json}"
    [ -n "$(git diff --name-only "$base" "$1" -- "$dir" 2>/dev/null)" ] || continue
    new="$(git show "$1:$f" | jq -r '.version // empty')"
    old="$(git show "$base:$f" 2>/dev/null | jq -r '.version // empty' 2>/dev/null || true)"
    [ "$new" != "$old" ] || bad="$bad $dir ($new)"
  done
  [ -z "$bad" ] || die "changed since $base but still the same version:$bad. Raise their version first"
  echo "Add-on versions: fine (compared with $base)."
}
# --check-addons only checks; a --dry-run next to it asks for something it does not do, so it is said, not ignored.
if [ "$mode" = "check-addons" ] && [ -n "$dry" ]; then echo "release.sh: --check-addons only checks (nothing to dry-run); drop --dry-run" >&2; exit 2; fi
if [ "$mode" = "check-addons" ]; then check_addons HEAD; exit 0; fi

# --verify-feed: what a Sparkle client would get from the live feed (read only, nothing built).
if [ "$mode" = "verify-feed" ]; then
  [ -z "$dry" ] || { echo "release.sh: --verify-feed only reads (nothing to dry-run); drop --dry-run" >&2; exit 2; }
  feed_out="$(mktemp -d)"; TMPS+=("$feed_out")
  line="$(python3 -I scripts/verify-feed.py --feed "${FEED_CHECK_URL:-https://deploycenter.app/appcast.xml}" --expect "$(cat VERSION)" --out "$feed_out")" || exit 1
  echo "$line"
  feed_file="${line##* file=}"; feed_sig="$(printf '%s\n' "$line" | sed -n 's/.* signature=\([^ ]*\) .*/\1/p')"
  if [ "$(uname -s)" = Darwin ]; then
    SPARKLE="$(scripts/sparkle.sh)"
    "$SPARKLE/bin/sign_update" --account "${SPARKLE_ACCOUNT:-deploy-center}" --verify "$feed_file" "$feed_sig" >/dev/null 2>&1 \
      || die "the EdDSA signature in the live feed does not verify for the zip it points to"
    ditto -x -k "$feed_file" "$feed_out/app" && xcrun stapler validate "$feed_out/app/Deploy Center.app" >/dev/null 2>&1 \
      || die "the zip the live feed points to has no valid notarization ticket"
    echo "Live feed: $(cat VERSION) is offered, the signature verifies and the app is notarized."
  else
    echo "Live feed: $(cat VERSION) is offered and the size matches (signature and ticket are checked on a Mac only)."
  fi
  exit 0
fi

# .release.env is sourced, so it is code: only a file of this user that nobody else can write.
if [ -f .release.env ]; then
  [ -O .release.env ] || die ".release.env is not owned by you; it is run as a script, so it is not used"
  [ -z "$(find .release.env -perm -020 -o -perm -002 2>/dev/null)" ] || die ".release.env can be written by others (chmod 600 .release.env)"
  # shellcheck disable=SC1091  # the file exists on the release machine only
  . ./.release.env
fi
# One signing identity for build.sh and release.sh: build.sh reads ~/.config/deploys/signing-identity; release.sh takes it from there
# too when nothing else names one, and says so when .release.env or the environment names another.
_id_file="$HOME/.config/deploys/signing-identity"
if [ -s "$_id_file" ]; then
  _file_id="$(head -n1 "$_id_file")"
  if [ -z "${DEVELOPER_ID:-}" ]; then DEVELOPER_ID="$_file_id"
  elif [ "$DEVELOPER_ID" != "$_file_id" ] && [ "$DEVELOPER_ID" != "-" ]; then
    echo "release.sh: DEVELOPER_ID differs from $_id_file (build.sh would use that one on its own); this run signs as \"$DEVELOPER_ID\"" >&2
  fi
fi
# A release always trusts the built-in key and feed: the two overrides are for local update tests
# only. Set in a shell (or in .release.env), they would ship an app whose updates break or go elsewhere.
for v in SPARKLE_PUBLIC_KEY SPARKLE_FEED_URL; do
  [ -z "${!v:-}" ] || echo "release.sh: ignoring $v (only for local update tests)" >&2
  unset "$v"
done
# Whether this run builds and notarizes (--publish-only and --finish use the zip in dist/).
builds() { [ "$mode" = build ] || [ "$mode" = publish ]; }
if builds && [ -z "$dry" ]; then
  : "${DEVELOPER_ID:?Set DEVELOPER_ID (see the top of this file)}"
  : "${NOTARY_PROFILE:?Set NOTARY_PROFILE (see the top of this file)}"
fi

VERSION="$(cat VERSION)"
APP="build/Deploy Center.app"
DIST="dist"
ZIP="$DIST/DeployCenter-${VERSION}-universal.zip"
MARK="$ZIP.release"   # what was built: commit and zip SHA-256, one "key value" per line
DMG="$DIST/DeployCenter-${VERSION}-universal.dmg"
TAG="v$VERSION"

# release_tag: $TAG on $COMMIT on GitHub, as an annotated tag, signed when git has a signing key (user.signingkey).
# A tag that is there already is left as it is (its commit was compared before the build).
release_tag() {
  local kind=-a remote
  ! gh api "repos/$REPO/git/ref/tags/$TAG" >/dev/null 2>&1 || return 0
  if [ -n "$(git config --get user.signingkey || true)" ]; then kind=-s
  else echo "release.sh: git has no signing key (user.signingkey), so $TAG is annotated but not signed" >&2; fi
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    # From an attempt whose push failed.
    [ "$(git rev-parse "refs/tags/$TAG^{commit}")" = "$COMMIT" ] && [ "$(git cat-file -t "refs/tags/$TAG")" = tag ] \
      || die "a local tag $TAG exists and is not an annotated tag of $COMMIT (git tag -d $TAG); $TAG stays a draft"
    [ "$kind" = -a ] || git cat-file tag "refs/tags/$TAG" | grep -q -- '-----BEGIN [A-Z ]*SIGN' \
      || die "the local tag $TAG is not signed, but git has a signing key (git tag -d $TAG, then run again); $TAG stays a draft"
  else
    git tag "$kind" -m "Deploy Center $VERSION" "$TAG" "$COMMIT" || die "could not create the tag $TAG; it stays a draft"
  fi
  # The tagger's address is public for good, like a commit's.
  scripts/check-public.sh --tag "$(git rev-parse "refs/tags/$TAG")" \
    || { git tag -d "$TAG" >/dev/null; die "the tag $TAG holds personal data (above); nothing was pushed, $TAG stays a draft"; }
  # Where origin pushes to (pushurl, else url; as configured, before any insteadOf), only when that is exactly this
  # repository on GitHub. The tag is pushed to the address checked here, not to the remote's name.
  remote="$(git config --get remote.origin.pushurl || git config --get remote.origin.url || true)"
  case "$remote" in
    # A /, ?, # or \ before the @ ends the host name early: the host is then not the one after the @.
    "https://"*[/?#\\]*"@"*) remote="https://github.com/$REPO.git" ;;
    "https://github.com/$REPO"|"https://github.com/$REPO.git"|"https://"*"@github.com/$REPO"|"https://"*"@github.com/$REPO.git") ;;
    "git@github.com:$REPO"|"git@github.com:$REPO.git"|"ssh://git@github.com/$REPO"|"ssh://git@github.com/$REPO.git") ;;
    *) remote="https://github.com/$REPO.git" ;;
  esac
  # (precheck ran for this commit before the build)
  DEPLOYS_SKIP_PRECHECK=1 git push "$remote" "refs/tags/$TAG" || die "could not push the tag $TAG; it stays a draft (run ./release.sh --publish-only)"
}

# The release notes: the "## VERSION" section of CHANGELOG.md. Accepts "## 0.7.0",
# "## [0.7.0]" and "## 0.7.0 - 2026-01-01".
notes_of() {
  awk -v v="$VERSION" '
    /^## / { h=$2; gsub(/[][]/, "", h); sub(/^v/, "", h); f=(h==v); next }
    f' CHANGELOG.md
}

# GitHub refuses a release text over 125,000 characters: stop at a line before and link the rest. Counts bytes (never fewer).
notes_cap() {  # notes_cap <max bytes> <link>; stdin: the notes
  LC_ALL=C awk -v max="$1" -v link="$2" '
    { n += length($0) + 1 }
    n <= max { print }
    END { if (n > max) print "\n[All changes](" link ")" }'
}

publishing() { [ "$mode" != build ]; }

# NOTARY_DEADLINE: the longest the whole wait for Apple may take (the loop below ends only there).
deadline_secs() {  # 3h, 90m, 7200s or plain seconds
  [[ "${1:-6h}" =~ ^[1-9][0-9]*[hms]?$ ]] || return 0   # empty: refused below, before any arithmetic
  case "${1:-6h}" in
    *h) echo $(( ${1%h} * 3600 )) ;;
    *m) echo $(( ${1%m} * 60 )) ;;
    *s) echo "${1%s}" ;;
    *) echo "$1" ;;
  esac
}
NOTARY_DEADLINE_S="$(deadline_secs "${NOTARY_DEADLINE:-6h}")"
[[ "$NOTARY_DEADLINE_S" =~ ^[1-9][0-9]*$ ]] || die "NOTARY_DEADLINE must be like 3h, 90m, 7200s or a number of seconds"

# The Sparkle key and feed the app is built with: the defaults in build.sh.
want_key="$(sed -n 's/^PUBLIC_ED_KEY="\${SPARKLE_PUBLIC_KEY:-\(.*\)}"$/\1/p' build.sh)"
want_feed="$(sed -n 's/^FEED_URL="\${SPARKLE_FEED_URL:-\(.*\)}"$/\1/p' build.sh)"
[ -n "$want_key" ] && [ -n "$want_feed" ] || die "could not read the Sparkle key and feed from build.sh"

# --- checks before anything slow ---------------------------------------------------------
# Every tool the release uses, found now: a missing one must not turn up after an hour of building.
# The macOS tools only on a Mac: the tests run a dry run on Linux too, where there is nothing to build.
tools="jq git shasum python3"
if publishing; then tools="$tools gh"; fi
if [ "$(uname -s)" = Darwin ]; then
  tools="$tools ditto codesign xcrun"
  if builds; then tools="$tools npm plutil lipo swiftc"; fi
fi
for t in $tools; do command -v "$t" >/dev/null || die "$t is missing (install Xcode or the Command Line Tools: xcode-select --install; jq, gh, node: brew install jq gh node)"; done
if [ "$(uname -s)" = Darwin ]; then
  for t in /usr/libexec/PlistBuddy /usr/sbin/spctl; do [ -x "$t" ] || die "$t is missing"; done
  # (not in a dry run, which only reads and must not call xcrun: the tests count its calls)
  if [ -z "$dry" ]; then
    xcrun --find notarytool >/dev/null 2>&1 || die "xcrun notarytool is missing (Xcode 13 or newer)"
    xcrun --find stapler >/dev/null 2>&1 || die "xcrun stapler is missing (Xcode)"
  fi
fi
if publishing; then
  REPO="${RELEASE_REPO:-$(gh repo view "$(git remote get-url origin)" --json nameWithOwner -q .nameWithOwner)}"
  [ -n "$REPO" ] || die "could not tell the GitHub repo; set RELEASE_REPO=owner/name"
  grep -q '^- ' <<<"$(notes_of)" \
    || die "CHANGELOG.md has no entries under \"## $VERSION\"; rename Unreleased first (scripts/bump.sh)"
  # The key in the keychain must be the one the app trusts, or no installed copy accepts the update.
  # A dry run downloads nothing: it checks the key only when the Sparkle tools are here already.
  SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-deploy-center}"; key_note="matches build.sh"
  # The version scripts/sparkle.sh pins, not the last folder by name (2.9 sorts after 2.10).
  if [ -n "$dry" ]; then SPARKLE="vendor/Sparkle-$(sed -n 's/^SPARKLE_VERSION=//p' scripts/sparkle.sh)"; [ -d "$SPARKLE" ] || SPARKLE=""
  else
    rm -f vendor/Sparkle-*/.sha256   # a release unpacks the verified tarball again, not what lay around
    SPARKLE="$(scripts/sparkle.sh)"; fi
  if [ -n "$SPARKLE" ] && [ -x "$SPARKLE/bin/generate_keys" ]; then
    have="$("$SPARKLE/bin/generate_keys" --account "$SPARKLE_ACCOUNT" -p 2>/dev/null)" \
      || die "no Sparkle key \"$SPARKLE_ACCOUNT\" in the keychain (see the top of this file)"
    [ "$have" = "$want_key" ] || die "the Sparkle key in the keychain ($have) is not the one in build.sh ($want_key)"
  else key_note="not checked (the Sparkle tools are not fetched in a dry run)"; fi
fi
if [ "$mode" = build ]; then
  awk '/^## Unreleased/{f=1;next} /^## /{f=0} f&&/^- /{n++} END{exit n?0:1}' CHANGELOG.md \
    || grep -q '^- ' <<<"$(notes_of)" || die "CHANGELOG.md has nothing under Unreleased or $VERSION"
fi

if ! builds; then
  # The two files a release writes itself may differ (a --finish that is run again); nothing else may.
  other="$(git status --porcelain -- . ':!site/appcast.xml' ':!site/index.html')"
  [ -z "$other" ] || die "the working tree has uncommitted or untracked files: $(printf '%s' "$other" | head -5 | tr '\n' ' ')"
  [ -f "$ZIP" ] && [ -f "$MARK" ] || die "no $ZIP with its $MARK; run ./release.sh first"
  SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
  [ "$SHA" = "$(awk '$1=="sha256"{print $2}' "$MARK")" ] || die "$ZIP changed since it was notarized"
  COMMIT="$(awk '$1=="commit"{print $2}' "$MARK")"
  [ -n "$COMMIT" ] || die "$MARK names no commit"
  [ "$(awk '$1=="dirty"{print $2}' "$MARK")" != 1 ] || die "$ZIP was built from a tree with uncommitted files, not from $COMMIT; run ./release.sh again on a clean tree"
  check="$(mktemp -d)"; TMPS+=("$check")
  ditto -x -k "$ZIP" "$check"
  xcrun stapler validate "$check/Deploy Center.app" >/dev/null || die "$ZIP holds an app without a notarization ticket"
else
  if publishing; then
    # Untracked files count too: build.sh takes app/*.swift, providers/*.sh and lib/*.sh by glob,
    # so a new file that is in no commit would ship. (.gitignore'd ones, like build/, do not count.)
    [ -z "$(git status --porcelain)" ] || die "the working tree has uncommitted or untracked files: $(git status --porcelain | head -5 | tr '\n' ' ')"
    [ "$(git symbolic-ref --short -q HEAD)" = main ] || die "releases are built from main"
  fi
  COMMIT="$(git rev-parse HEAD)"
  # A build from a tree with changes is not COMMIT: noted in the marker, so --publish-only refuses it.
  DIRTY=""; [ -z "$(git status --porcelain)" ] || DIRTY=1
fi

if publishing; then
  # The commit must be on GitHub's main (no remote names involved: two remotes broke this once).
  cmp="$(gh api "repos/$REPO/compare/main...$COMMIT" -q .status 2>/dev/null)" || die "$COMMIT is not on GitHub ($REPO); push first"
  case "$cmp" in identical|behind) ;; *) die "$COMMIT is not on $REPO main ($cmp); push it first" ;; esac
  # An existing tag must point at this commit; then the release is resumed, not refused.
  # gh prints the error body on stdout when the tag is missing, so only a SHA counts.
  tag_sha="$(gh api "repos/$REPO/commits/$TAG" -q .sha 2>/dev/null || true)"
  [[ "$tag_sha" =~ ^[0-9a-f]{40}$ ]] || tag_sha=""
  [ -z "$tag_sha" ] || [ "$tag_sha" = "$COMMIT" ] || die "$TAG exists already on another commit ($tag_sha): raise VERSION"
  # A version that is public already is not built and notarized again only to be refused at the upload. Only a clear
  # "not a draft" stops here; no release and an unreadable answer go on (the check before the upload stays strict).
  if [ "$mode" != finish ] && [ -z "$republish" ] \
    && [ "$(gh release view "$TAG" --repo "$REPO" --json isDraft -q .isDraft 2>/dev/null || true)" = false ]; then
    die "$TAG is published already; its files are not replaced. Appcast and tap only: ./release.sh --finish. Replace on purpose: --force-republish"
  fi
  # The CLI tarball is packed from this commit after the slow part; fail now if it cannot be.
  git cat-file -e "$COMMIT:README-CLI.md" 2>/dev/null || die "$COMMIT has no README-CLI.md, which the CLI tarball needs"
  check_addons "$COMMIT"
fi

# The Developer ID certificate runs out: said with 60 days to go (a signature made before stays valid, a new one is not possible).
cert_days_left() {  # cert_days_left <identity>
  local end ts now days
  command -v openssl >/dev/null || return 0
  end="$(security find-certificate -c "$1" -p 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | sed 's/^notAfter=//')" || return 0
  [ -n "$end" ] || return 0
  ts="$(date -j -f '%b %e %T %Y %Z' "$end" +%s 2>/dev/null || date -d "$end" +%s 2>/dev/null)" || return 0
  [ -n "$ts" ] || return 0
  now="$(date +%s)"; days=$(( (ts - now) / 86400 ))
  if [ "$days" -lt 0 ]; then die "the signing certificate \"$1\" ran out on $end"
  elif [ "$days" -lt 60 ]; then echo "release.sh: the signing certificate \"$1\" runs out in $days days ($end); order a new one in time" >&2
  else echo "Signing certificate: valid for $days more days"; fi
}
# The SDK this Xcode builds with against the last release's (dist/build-info-*.json): an Xcode that went back ships an older SDK, said.
sdk_check() {
  local now last prev
  now="$(xcrun --show-sdk-version 2>/dev/null)" || return 0
  [ -n "$now" ] || return 0
  last="$(find "$DIST" -maxdepth 1 -name 'build-info-*.json' ! -name "build-info-$VERSION.json" 2>/dev/null | sort -V | tail -n 1)"
  [ -n "$last" ] || return 0
  prev="$(jq -r '.macosSdk // empty' "$last" 2>/dev/null)"
  [ -n "$prev" ] || return 0
  if [ "$(printf '%s\n%s\n' "$prev" "$now" | sort -V | head -n 1)" != "$prev" ]; then
    echo "release.sh: this Xcode builds with macOS SDK $now, the release of $(basename "$last" .json | sed 's/^build-info-//') used $prev; an older SDK ships an app built for the past (Xcode rolled back?)" >&2
  fi
}

# The two usual reasons for a stop after a long build and an hour of waiting, looked at before (both only read).
preflight_signing() {
  builds && [ "$(uname -s)" = Darwin ] || return 0
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
      || die "the notarization profile \"$NOTARY_PROFILE\" does not work (xcrun notarytool store-credentials)"
  fi
  if [ -n "${DEVELOPER_ID:-}" ] && [ "${DEVELOPER_ID:-}" != "-" ]; then
    security find-identity -v -p codesigning 2>/dev/null | grep -qF "$DEVELOPER_ID" \
      || die "no signing certificate \"$DEVELOPER_ID\" in the keychain (security find-identity -v -p codesigning)"
    cert_days_left "$DEVELOPER_ID"
  fi
  sdk_check
}
preflight_signing

# --dry-run: the checks above passed (they only read); this is what a real run would do next.
if [ -n "$dry" ]; then
  if builds; then built="built from $COMMIT"; else built="the one in $ZIP"; fi
  echo "Dry run: nothing was built, notarized, tagged, uploaded or written."
  echo "  version     $VERSION (tag $TAG)"
  echo "  commit      $COMMIT"
  if publishing; then
    echo "  repo        $REPO"
    if [ -n "${tag_sha:-}" ]; then echo "  release     $TAG exists on this commit: resumed (assets replaced, notes updated)"
    else echo "  release     $TAG is new: created at $COMMIT"; fi
    echo "  Sparkle key ${key_note:-}"
  fi
  [ "$mode" != publish ] || echo "would run   scripts/check-public.sh, scripts/precheck.sh and every test suite (tests/all.sh)"
  if builds; then
    echo "would build ./build.sh --widgets, signed as ${DEVELOPER_ID:-<DEVELOPER_ID is not set>}"
    echo "would send  build/notarize.zip to Apple (profile ${NOTARY_PROFILE:-<NOTARY_PROFILE is not set>}), staple, zip to $ZIP and make $DMG"
  fi
  if publishing && [ "$mode" != finish ]; then
    echo "would pack  the CLI tarball and checksums.txt from $COMMIT"
    echo "would tag   $TAG annotated (signed when git has a signing key) and push it before the release is made public"
    echo "would upload $ZIP ($built), its .dmg, the CLI tarball and checksums.txt to the GitHub release $TAG"
    echo "would sign  the zip for Sparkle and add $VERSION to site/appcast.xml"
    echo "would write the Homebrew cask and formula in ${TAP_DIR:-a fresh clone in $DIST} (nothing pushed)"
  fi
  if [ "$mode" = finish ]; then
    echo "would check the public files of $TAG, sign the zip into site/appcast.xml and write the cask and formula"
  fi
  exit 0
fi

# Before a release goes out: the tests, and the guard against personal data in the public repo
# (CI runs both too, but a release can be built from a commit CI never saw).
if [ "$mode" = publish ]; then
  scripts/check-public.sh || die "scripts/check-public.sh found personal data; nothing was built"
  # The same checks as scripts/precheck.sh (docs, man page, texts, lint) and the release numbers; a failure shows its last lines.
  pre_log="$(mktemp)"; TMPS+=("$pre_log")
  if ! scripts/precheck.sh > "$pre_log" 2>&1; then tail -n 20 "$pre_log" >&2; die "scripts/precheck.sh fails (the last lines are above). Nothing was built"; fi
  if ! python3 -I scripts/check-release.py > "$pre_log" 2>&1; then tail -n 20 "$pre_log" >&2; die "scripts/check-release.py fails (the last lines are above). Nothing was built"; fi
  # The feed and the sitemap are read by every installation and every crawler: broken XML must not reach them.
  if command -v xmllint >/dev/null; then
    for x in site/appcast.xml site/sitemap.xml; do
      [ ! -f "$x" ] || xmllint --noout "$x" 2>"$pre_log" || { tail -n 20 "$pre_log" >&2; die "$x is not well-formed XML (xmllint). Nothing was built"; }
    done
  fi
  # Every suite, not a picked few (tests/suites.txt: CLI, integrations, and the app tests on a Mac). The summary at the end names what failed.
  echo "release.sh: running every test suite (tests/all.sh); this takes a while"
  if ! bash tests/all.sh > "$pre_log" 2>&1; then tail -n 40 "$pre_log" >&2; die "tests/all.sh fails (the last lines are above). Nothing was built"; fi
  # scripts/ci-local.sh leaves the commit it passed for in .git/ci-local-ok: a release of another commit is said (not refused).
  if [ "$(cat "$(git rev-parse --git-dir)/ci-local-ok" 2>/dev/null)" != "$(git rev-parse HEAD)" ]; then
    echo "release.sh: scripts/ci-local.sh has not passed for $(git rev-parse --short HEAD) on this clone (.git/ci-local-ok); going on" >&2
  fi
  # The MCP server is inside every app: known high-severity advisories in its production packages are said out loud
  # (only said: the advisory database is a network answer and changes by the day).
  if [ -f integrations/mcp/package-lock.json ] && command -v npm >/dev/null; then
    (cd integrations/mcp && npm audit --omit=dev --audit-level=high >&2) \
      || echo "release.sh: npm audit reports high-severity advisories (or could not ask) for the MCP server's packages, see above; read them before you publish (going on)" >&2
  fi
fi

# --- build and notarize ------------------------------------------------------------------
if builds; then
  # What was sent to Apple last time and not yet accepted: the same commit waits for that submission
  # again instead of building and submitting a second time.
  STATE="$DIST/notarize.state"; SENT="$DIST/notarize-submitted.zip"; id=""
  plist="$APP/Contents/Info.plist"
  if [ -z "$DIRTY" ] && [ -f "$STATE" ] && [ -f "$SENT" ] \
    && [ "$(awk '$1=="commit"{print $2}' "$STATE")" = "$COMMIT" ] && [ "$(awk '$1=="version"{print $2}' "$STATE")" = "$VERSION" ] \
    && [ "$(awk '$1=="sha256"{print $2}' "$STATE")" = "$(shasum -a 256 "$SENT" | cut -d' ' -f1)" ]; then
    id="$(awk '$1=="id"{print $2}' "$STATE")"
  fi
  if [ -n "$id" ]; then
    echo "Resuming the submission $id of this commit (to build anew: rm $STATE)"
    rm -rf "$APP"; mkdir -p build; ditto -x -k "$SENT" build
  else
    # Signed by build.sh (which puts the MCP server's production packages in, from a fresh copy);
    # notarized here, so the wait can be resumed. The widgets ship with every release
    # (App Group <TEAMID>.app.deploycenter, no profile needed on macOS).
    rm -rf build/mcp
    DEVELOPER_ID="$DEVELOPER_ID" NOTARY_PROFILE="" DEPLOYS_REQUIRE_MCP=1 DEPLOYS_REQUIRE_INTENTS=app ./build.sh --widgets
    # Kept in dist/ (build.sh never touches it), before the wait for Apple: a resumed run has it already. Not uploaded.
    scripts/dsym.sh zip build/dSYM "$DIST/DeployCenter-${VERSION}-dSYM.zip" \
      || echo "release.sh: the debug symbols of $VERSION were not archived (above); going on" >&2
  fi
  # What the built app trusts for updates must be the built-in key and feed (see above).
  [ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist" 2>/dev/null)" = "$want_key" ] \
    || die "the built app does not carry the Sparkle key from build.sh ($want_key)"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$plist" 2>/dev/null)" = "$want_feed" ] \
    || die "the built app does not carry the update feed from build.sh ($want_feed)"

  # No debugging entitlement in a release: get-task-allow lets any process attach to the app, and the cs.* ones
  # switch off parts of the Hardened Runtime. The app and every extension are read as signed, before the upload: Apple's wait can be an hour.
  for code in "$APP" "$APP"/Contents/PlugIns/*.appex; do
    [ -e "$code" ] || continue
    ents="$(codesign -d --entitlements - --xml "$code" 2>/dev/null || true)"
    for bad in com.apple.security.get-task-allow com.apple.security.cs.disable-library-validation \
               com.apple.security.cs.allow-unsigned-executable-memory com.apple.security.cs.allow-dyld-environment-variables; do
      [[ "$ents" != *"$bad"* ]] || die "$(basename "$code") is signed with $bad, which no release may carry (see build/*.entitlements)"
    done
  done
  if [ -z "$id" ]; then
    (cd build && ditto -c -k --keepParent "Deploy Center.app" notarize.zip)
    id="$(xcrun notarytool submit build/notarize.zip --keychain-profile "$NOTARY_PROFILE" --output-format json | jq -r .id)" \
      || die "submitting to Apple failed (xcrun notarytool history --keychain-profile $NOTARY_PROFILE shows what arrived)"
    [ -n "$id" ] && [ "$id" != null ] || die "submitting to Apple failed"
    echo "Submitted to Apple: $id"
    if [ -z "$DIRTY" ]; then
      mkdir -p "$DIST"; mv build/notarize.zip "$SENT"
      printf 'commit %s\nversion %s\nid %s\nsha256 %s\n' "$COMMIT" "$VERSION" "$id" "$(shasum -a 256 "$SENT" | cut -d' ' -f1)" > "$STATE"
    fi
  fi

  refused() {
    rm -f "$STATE" "$SENT"
    xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    die "Apple refused the app ($1). The log is above."
  }
  wait_t0=$SECONDS
  # Only NOTARY_DEADLINE ends this: without a network "wait" fails at once, so a count of rounds would give up early.
  try=0
  while :; do
    try=$((try + 1))
    [ $((SECONDS - wait_t0)) -lt "$NOTARY_DEADLINE_S" ] \
      || die "NOTARY_DEADLINE (${NOTARY_DEADLINE:-6h}) is over and Apple has not answered; the submission $id keeps going. Run ./release.sh again to wait for it (or: xcrun notarytool info $id --keychain-profile $NOTARY_PROFILE)"
    wait_for_s=$((NOTARY_DEADLINE_S - (SECONDS - wait_t0))); [ "$wait_for_s" -le 1800 ] || wait_for_s=1800
    if xcrun notarytool wait "$id" --keychain-profile "$NOTARY_PROFILE" --timeout "${wait_for_s}s" >/dev/null 2>&1; then break; fi
    status="$(xcrun notarytool info "$id" --keychain-profile "$NOTARY_PROFILE" --output-format json 2>/dev/null | jq -r '.status // "unknown"')" || status=unknown
    case "$status" in
      Accepted) break ;;
      Invalid|Rejected) refused "$status" ;;
      *) echo "Still waiting for Apple ($status), try $try …"; sleep 60 ;;
    esac
  done

  # "wait" also ends without an error when Apple says Invalid, so look again.
  status="$(xcrun notarytool info "$id" --keychain-profile "$NOTARY_PROFILE" --output-format json | jq -r .status)" \
    || die "could not ask Apple about submission $id. Look again later: xcrun notarytool info $id --keychain-profile $NOTARY_PROFILE"
  case "$status" in
    Accepted) ;;
    Invalid|Rejected) refused "$status" ;;
    *) die "not accepted yet ($status). Look again later: xcrun notarytool info $id" ;;
  esac

  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl -a -vv "$APP"
  # Apple's answer is kept, also when it accepted: warnings in it (an unsigned helper, an old SDK) become errors in
  # a later macOS, and the log is the only place that names them.
  mkdir -p "$DIST"
  if xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" "$DIST/notarization-$VERSION.json" >/dev/null 2>&1; then
    issues="$(jq '(.issues // []) | length' "$DIST/notarization-$VERSION.json" 2>/dev/null || echo 0)"
    [ "$issues" = 0 ] || echo "release.sh: Apple accepted the app with $issues warning(s); see $DIST/notarization-$VERSION.json" >&2
  else
    echo "release.sh: could not fetch the notarization log (xcrun notarytool log $id); going on" >&2
  fi
  rm -f build/notarize.zip "$STATE" "$SENT"
  mkdir -p "$DIST"
  rm -f "$ZIP" "$ZIP.sha256" "$MARK" "$DMG"
  ditto -c -k --keepParent "$APP" "$ZIP"
  SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
  printf 'commit %s\nsha256 %s\n' "$COMMIT" "$SHA" > "$MARK"
  [ -z "${DIRTY:-}" ] || echo "dirty 1" >> "$MARK"
  # The same app as a disk image with a link to Applications. The zip stays what Sparkle, Homebrew and the website use,
  # so a failure here is said and the release goes on without the image.
  if scripts/make-dmg.sh "$APP" "$DMG" "$DEVELOPER_ID" "$NOTARY_PROFILE" >/dev/null; then
    printf 'dmg %s\n' "$(shasum -a 256 "$DMG" | cut -d' ' -f1)" >> "$MARK"
  else
    echo "release.sh: could not make $(basename "$DMG") (above); going on with the zip only" >&2
  fi
  # The tool chain of this build, next to the zip: the start of any attempt to build the same app again.
  # Only said, never a reason to stop.
  _sparkle="$(sed -n 's/^SPARKLE_VERSION=//p' scripts/sparkle.sh | head -n 1)"
  _npm="$( (cd integrations/mcp 2>/dev/null && npm ls --omit=dev --all --parseable 2>/dev/null) | sed -n 's|.*/node_modules/||p' | sort -u | tr '\n' ' ')"
  jq -n --arg commit "$COMMIT" --arg version "$VERSION" --arg swiftc "$(swiftc -version 2>&1 | head -n 1)" \
    --arg xcode "$(xcodebuild -version 2>/dev/null | tr '\n' ' ')" --arg sdk "$(xcrun --show-sdk-version 2>/dev/null)" \
    --arg sparkle "$_sparkle" --arg sparkleSha "$(shasum -a 256 "vendor/Sparkle-${_sparkle}.tar.xz" 2>/dev/null | cut -d' ' -f1)" \
    --arg zipSha "$SHA" --arg npm "${_npm% }" \
    '{commit:$commit, version:$version, swiftc:$swiftc, xcode:$xcode, macosSdk:$sdk, sparkle:$sparkle, sparkleTarballSha256:$sparkleSha, zipSha256:$zipSha, mcpPackages:($npm|split(" ")|map(select(length>0)))}' \
    > "$DIST/build-info-$VERSION.json" 2>/dev/null || echo "release.sh: could not write $DIST/build-info-$VERSION.json; going on" >&2
fi
(cd "$DIST" && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")
echo "Ready: $ZIP"
echo "SHA-256: $SHA"
echo "Commit: $COMMIT"
publishing || exit 0

if [ "$mode" = finish ]; then
  # Published already: nothing is uploaded or changed there. The public files are checked below as usual.
  [ "$(gh release view "$TAG" --repo "$REPO" --json isDraft -q .isDraft)" = false ] \
    || die "$TAG is not a public release (or could not be asked); use --publish-only"
  CLI="$DIST/deploys-cli-${VERSION}.tar.gz"
  [ -f "$CLI" ] && [ -f "$DIST/checksums.txt" ] || die "no $CLI and $DIST/checksums.txt from the publishing run"
  CLI_SHA="$(shasum -a 256 "$CLI" | cut -d' ' -f1)"
else
# --- the CLI on its own: tarball and checksums.txt, from the same commit as the app --------
CLI="$DIST/deploys-cli-${VERSION}.tar.gz"
scripts/package-cli.sh --ref "$COMMIT" --out "$DIST" "$ZIP"
CLI_SHA="$(shasum -a 256 "$CLI" | cut -d' ' -f1)"
# The same zip under a name without the version, for scripts and provisioning (MDM): releases/latest/download/DeployCenter-universal.zip.
STABLE_ZIP="$DIST/DeployCenter-universal.zip"
cp -f "$ZIP" "$STABLE_ZIP"
# install.sh of this commit with its checksum, so `curl | sh` can be pinned like the tarball (shasum -a 256 -c install.sh.sha256).
git show "$COMMIT:site/install.sh" > "$DIST/install.sh" || die "$COMMIT has no site/install.sh"
(cd "$DIST" && shasum -a 256 install.sh > install.sh.sha256)
ASSETS=("$ZIP" "$ZIP.sha256" "$STABLE_ZIP" "$CLI" "$DIST/checksums.txt" "$DIST/install.sh" "$DIST/install.sh.sha256")
# The disk image of this build (its hash is in $MARK: a leftover of another build is not uploaded), also without the version.
if [ -f "$DMG" ] && [ "$(shasum -a 256 "$DMG" | cut -d' ' -f1)" = "$(awk '$1=="dmg"{print $2}' "$MARK")" ]; then
  cp -f "$DMG" "$DIST/DeployCenter-universal.dmg"
  ASSETS+=("$DMG" "$DIST/DeployCenter-universal.dmg")
fi
# What was built with: the tool chain and Apple's answer, next to the zip, for anyone who has to build the same app again.
for extra in "${CLI%.tar.gz}.spdx.json" "$DIST/build-info-$VERSION.json" "$DIST/notarization-$VERSION.json"; do
  [ ! -f "$extra" ] || ASSETS+=("$extra")
done
# The zip grew by more than a fifth since the last release in the feed? Said, not refused: a new framework is a reason, a stray folder is not.
prev_len="$(sed -n 's/.*<enclosure [^>]*length="\([0-9]*\)".*/\1/p' site/appcast.xml 2>/dev/null | head -n 1)"
now_len="$(wc -c < "$ZIP" | tr -d ' ')"
if [[ "${prev_len:-}" =~ ^[0-9]+$ ]] && [ "$prev_len" -gt 0 ] && [ "$now_len" -gt $((prev_len * 12 / 10)) ]; then
  echo "release.sh: the zip is $((now_len / 1000000)) MB, the last release in the feed $((prev_len / 1000000)) MB (more than 20 % larger); look at what grew (unzip -l, du -sh on the app)" >&2
fi

# --- publish -----------------------------------------------------------------------------
notes="$(mktemp)"; TMPS+=("$notes")
# The brew name follows the tap repository (owner/homebrew-tap is owner/tap), as written further down.
_tap="${TAP_REPO:-${REPO%%/*}/homebrew-tap}"; BREW_TAP="${_tap%%/*}/${_tap#*/homebrew-}"
{ notes_of | notes_cap 120000 "https://github.com/$REPO/blob/$TAG/CHANGELOG.md"
  printf '\nNotarized by Apple: opens without a warning.\n\nSHA-256 of the zip: `%s`\n' "$SHA"
  printf '\nThe CLI on its own (macOS, Linux, CI): `curl -fsSL https://deploycenter.app/install.sh | sh` or `brew install %s/deploys`. SHA-256 of %s: `%s`\n' "$BREW_TAP" "$(basename "$CLI")" "$CLI_SHA"; } > "$notes"
# The zip as it is about to go up, unpacked: seal, architectures and ticket are read before the upload (the check on the
# downloaded copy below finds the same too late, when a draft exists already).
pre_dir="$(mktemp -d)"; TMPS+=("$pre_dir")
ditto -x -k "$ZIP" "$pre_dir" && [ -d "$pre_dir/$(basename "$APP")" ] || die "$ZIP cannot be unpacked"
# (scripts/verify-app.sh: seal, Hardened Runtime, entitlements, architectures and ticket; the Gatekeeper check follows on the download.)
scripts/verify-app.sh "$ZIP" --skip-gatekeeper --archs "arm64 x86_64" || die "the app in $ZIP fails scripts/verify-app.sh (above); nothing was uploaded"
# The packed CLI runs from inside the app, and every file of providers/ and lib/ and the pre-push hook are in it (a file missing here is found by the user otherwise).
pre_app="$pre_dir/$(basename "$APP")"
pre_ver="$(DEPLOYS_TESTING=1 HOME="$pre_dir" "$pre_app/Contents/Resources/deploys" --version 2>&1)" \
  || die "deploys --version fails inside the app in $ZIP (\"$pre_ver\"); nothing was uploaded"
case "$pre_ver" in *"$VERSION"*) ;; *) die "deploys inside the app says \"$pre_ver\", not $VERSION; nothing was uploaded" ;; esac
for f in $(git ls-tree -r --name-only "$COMMIT" -- providers lib | grep '\.sh$') integrations/hooks/pre-push; do
  [ -f "$pre_app/Contents/Resources/$f" ] || die "$f is in $COMMIT but not in the app in $ZIP; nothing was uploaded"
done
rm -rf "$pre_dir"
# A new release is made as a draft: nobody can download it until its files are checked below.
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  # A release that is public already has people downloading it: its files are not swapped unless asked for.
  # Only a release that says it is a draft is written over; an unreadable answer is not "draft".
  if [ "$(gh release view "$TAG" --repo "$REPO" --json isDraft -q .isDraft 2>/dev/null)" != true ] && [ -z "$republish" ]; then
    die "$TAG is published already (or gh could not say); its files are not replaced. Appcast and tap only: --finish. Replace on purpose: --force-republish"
  fi
  echo "Release $TAG exists; replacing its files."
  gh release upload "$TAG" "${ASSETS[@]}" --repo "$REPO" --clobber
  # The notes too: a resumed release must not keep those of the failed attempt.
  gh release edit "$TAG" --repo "$REPO" --notes-file "$notes" >/dev/null
else
  gh release create "$TAG" "${ASSETS[@]}" --repo "$REPO" --target "$COMMIT" --draft \
    --title "Deploy Center $VERSION" --notes-file "$notes"
fi
rm -f "$notes"

# The files people download must be the ones that were notarized and packed. Read back with gh
# (signed in), which also works while the release is still a draft.
got_dir="$(mktemp -d)"; TMPS+=("$got_dir")
gh release download "$TAG" --repo "$REPO" --dir "$got_dir" --pattern "$(basename "$ZIP")" --pattern "$(basename "$CLI")" --pattern checksums.txt \
  || { rm -rf "$got_dir"; die "could not download the files of $TAG back to check them"; }
got="$(shasum -a 256 "$got_dir/$(basename "$ZIP")" | cut -d' ' -f1)"
cgot="$(shasum -a 256 "$got_dir/$(basename "$CLI")" | cut -d' ' -f1)"
# checksums.txt is what install.sh and self-update trust: it must be the one written here, byte for byte.
sums_same=0; cmp -s "$got_dir/checksums.txt" "$DIST/checksums.txt" && sums_same=1
# Gatekeeper on the zip as a visitor gets it: unpacked, quarantined as a browser would, then assessed. A ticket or a
# seal lost on the way is found while the release is still a draft.
gk_ok=0; gk_app="$got_dir/unzipped/$(basename "$APP")"
if ditto -x -k "$got_dir/$(basename "$ZIP")" "$got_dir/unzipped" 2>/dev/null && [ -d "$gk_app" ]; then
  xattr -w com.apple.quarantine "0081;$(printf '%x' "$(date +%s)");Safari;" "$gk_app" 2>/dev/null || true
  spctl -a -t exec -vv "$gk_app" >/dev/null 2>&1 && xcrun stapler validate "$gk_app" >/dev/null 2>&1 && gk_ok=1
fi
rm -rf "$got_dir"
[ "$gk_ok" = 1 ] || die "the uploaded zip does not pass Gatekeeper once quarantined (spctl -a -t exec, stapler validate); $TAG stays a draft (or as it was)"
[ "$got" = "$SHA" ] || die "the uploaded zip has SHA-256 $got, expected $SHA; $TAG stays a draft (or as it was)"
[ "$cgot" = "$CLI_SHA" ] || die "the uploaded CLI tarball has SHA-256 $cgot, expected $CLI_SHA; $TAG stays a draft (or as it was)"
[ "$sums_same" = 1 ] || die "the uploaded checksums.txt differs from $DIST/checksums.txt; $TAG stays a draft (or as it was)"
# Only now public (a release that was public already stays so). The tag goes up first, annotated: left to GitHub,
# publishing would make a lightweight, unsigned one.
release_tag
gh release edit "$TAG" --repo "$REPO" --draft=false >/dev/null
fi
url="https://github.com/$REPO/releases/download/$TAG/$(basename "$ZIP")"
# A network that hangs must not hold the release for ever.
CURL_LIMITS=(--connect-timeout 15 --max-time 300)
got="$(curl -fsSL "${CURL_LIMITS[@]}" --retry 6 --retry-all-errors --retry-delay 5 "$url" | shasum -a 256 | cut -d' ' -f1)"
[ "$got" = "$SHA" ] || die "the published zip has SHA-256 $got, expected $SHA ($url)"
# The CLI as install.sh fetches it: the tarball and checksums.txt from their public URLs.
url="https://github.com/$REPO/releases/download/$TAG/$(basename "$CLI")"
got="$(curl -fsSL "${CURL_LIMITS[@]}" --retry 6 --retry-all-errors --retry-delay 5 "$url" | shasum -a 256 | cut -d' ' -f1)"
[ "$got" = "$CLI_SHA" ] || die "the published CLI tarball has SHA-256 $got, expected $CLI_SHA ($url)"
url="https://github.com/$REPO/releases/download/$TAG/checksums.txt"
curl -fsSL "${CURL_LIMITS[@]}" --retry 6 --retry-all-errors --retry-delay 5 "$url" | cmp -s - "$DIST/checksums.txt" \
  || die "the published checksums.txt differs from $DIST/checksums.txt ($url)"
echo "Published: https://github.com/$REPO/releases/tag/$TAG"

# --- Sparkle: sign the published zip, add it to the appcast (served by the website) --------
sig="$("$SPARKLE/bin/sign_update" --account "$SPARKLE_ACCOUNT" -p "$ZIP")" || die "sign_update failed"
"$SPARKLE/bin/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$ZIP" "$sig" >/dev/null || die "the EdDSA signature does not verify"
notes="$(mktemp)"; TMPS+=("$notes")
notes_of > "$notes"
length="$(wc -c < "$ZIP" | tr -d ' ')"   # not stat: GNU coreutils on the PATH read -f%z differently
# The oldest macOS comes from the app itself (build.sh MIN_OS), so Sparkle never offers the update
# to a Mac it does not start on.
min_os_dir="$(mktemp -d)"; TMPS+=("$min_os_dir")
ditto -x -k "$ZIP" "$min_os_dir"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$min_os_dir/Deploy Center.app/Contents/Info.plist" 2>/dev/null || true)"
rm -rf "$min_os_dir"
[[ "$MIN_OS" =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "the app in $ZIP names no LSMinimumSystemVersion"
python3 -I scripts/appcast.py --appcast site/appcast.xml --version "$VERSION" --min-os "$MIN_OS" --zip "$ZIP" \
  --url "https://github.com/$REPO/releases/download/$TAG/$(basename "$ZIP")" \
  --length "$length" --signature "$sig" --notes "$notes" \
  --release-page "https://github.com/$REPO/releases/tag/$TAG" --short-notes
rm -f "$notes"
# The download link and size in the home page's JSON-LD. Only here, after the release exists: scripts/bump.sh
# leaves the link alone, or it would name a release that is not there yet (scripts/check-release.py checks both).
sed -i.bak -E "s#/download/v[0-9.]+/DeployCenter-[0-9.]+-universal\.zip#/download/$TAG/DeployCenter-$VERSION-universal.zip#g" site/index.html && rm -f site/index.html.bak
if grep -q '"fileSize": "' site/index.html; then
  mb="$(awk -v n="$length" 'BEGIN { printf "%.1f", n / 1000000 }')"
  sed -i.bak -E "s/(\"fileSize\": \")[0-9.]+ MB\"/\1$mb MB\"/g" site/index.html && rm -f site/index.html.bak
fi

# --- Homebrew: write the cask and the formula, print how to propose them (nothing is pushed)
TAP_REPO="${TAP_REPO:-${REPO%%/*}/homebrew-tap}"
tap="${TAP_DIR:-$DIST/homebrew-tap}"
if [ -z "${TAP_DIR:-}" ]; then
  rm -rf "$tap"
  gh repo clone "$TAP_REPO" "$tap" -- --quiet --depth 1
fi
RELEASE_REPO="$REPO" scripts/homebrew-cask.sh --write "$tap" "$VERSION" "$SHA"
RELEASE_REPO="$REPO" scripts/homebrew-formula.sh --write "$tap" "$VERSION" "$CLI_SHA"
# The tap is public too: the same check for its files, before anything is proposed there.
tap_ok=1
scripts/check-public.sh --dir "$tap" || tap_ok=""
# Homebrew's own style check of what was written, when brew is here (said, not refused: the tap's CI has the last word).
if command -v brew >/dev/null; then
  brew style "$tap/Casks/deploy-center.rb" "$tap/Formula/deploys.rb" >&2 || echo "release.sh: brew style has remarks on the cask or the formula (above); the tap pull request will show them too" >&2
fi
branch="deploy-center-$VERSION"
# --open-prs: the two pull requests are opened here instead of printed (gh pr create). Nothing is merged.
if [ -n "$open_prs" ]; then
  [ -n "$tap_ok" ] || die "the tap holds personal data (above); no pull request was opened"
  [ -z "$(git status --porcelain -- . ':!site/appcast.xml' ':!site/index.html')" ] || die "--open-prs wants a tree with no other changes than site/appcast.xml and site/index.html"
  git switch -c "appcast-$VERSION" && git add site/appcast.xml site/index.html && git commit -q -m "appcast: $VERSION" site/appcast.xml site/index.html \
    && git push -u origin "appcast-$VERSION" && gh pr create --repo "$REPO" --base main --head "appcast-$VERSION" --title "appcast: $VERSION" --body "The Sparkle feed and the download link and size on the home page for $VERSION (written by release.sh)." \
    || die "could not open the appcast pull request; do the steps by hand (docs/RELEASING.md)"
  git switch main >/dev/null 2>&1 || true
  ( cd "$tap" && git switch -c "$branch" && git add Casks/deploy-center.rb Formula/deploys.rb && git commit -q -m "deploy-center $VERSION, deploys $VERSION" \
      && git push -u origin "$branch" && gh pr create --repo "$TAP_REPO" --title "deploy-center $VERSION, deploys $VERSION" --body "The cask and the formula for $VERSION (written by release.sh)." ) \
    || die "could not open the tap pull request; do the steps by hand (docs/RELEASING.md)"
  echo "Both pull requests are open; review and merge them (nothing was merged)."
  exit 0
fi
cat <<NEXT

Appcast updated: site/appcast.xml (and the download link and size in site/index.html). Installed copies see the update once it is on main
(publish site/ with scripts/publish-site.sh, or the Website workflow when Actions is on; docs/RELEASING.md):
  git switch -c appcast-$VERSION
  git commit -m "appcast: $VERSION" site/appcast.xml site/index.html
  git push -u origin appcast-$VERSION
  gh pr create --fill
NEXT
if [ -z "$tap_ok" ]; then
  echo
  echo "release.sh: the tap in $tap holds personal data (above). Fix those lines and check again (scripts/check-public.sh --dir \"$tap\") before anything is proposed there." >&2
  exit 1
fi
cat <<NEXT

Written: $tap/Casks/deploy-center.rb and $tap/Formula/deploys.rb. To propose them in $TAP_REPO
(review the diff first):
  cd "$tap"
  git add Casks/deploy-center.rb Formula/deploys.rb
  git diff --cached
  git switch -c $branch
  git commit -m "deploy-center $VERSION, deploys $VERSION"
  git push -u origin $branch
  gh pr create --repo $TAP_REPO --fill
NEXT
