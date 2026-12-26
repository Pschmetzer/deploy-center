#!/bin/bash
# Tests for the CLI's own install paths: scripts/package-cli.sh, site/install.sh and
# scripts/homebrew-formula.sh. A fake release folder stands in for GitHub Releases
# (file:// URLs), so nothing touches the network. Run: tests/install-tests.sh
# INSTALL_SH=dash tests/install-tests.sh runs install.sh with another POSIX shell (default: sh).
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
repo="$PWD"
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect()   { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
contains() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in [$2]" ;; esac; }
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

tmp="$(mktemp -d)"; trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
export HOME="$tmp/home" DEPLOYS_CONFIG="$tmp/config"
mkdir -p "$HOME"
sh_="${INSTALL_SH:-sh}"
version="$(cat VERSION)"

# --- package-cli.sh -------------------------------------------------------------------------
out="$(scripts/package-cli.sh --out "$tmp/pkg" LICENSE 2>&1)"; rc=$?
expect "package: exit 0" "$rc" 0
tarball="$tmp/pkg/deploys-cli-$version.tar.gz"
[ -f "$tarball" ] && ok "package: tarball written" || fail "package: tarball written" "$out"
listing="$(tar -tzf "$tarball" | LC_ALL=C sort | tr '\n' ' ')"
# providers/ goes in when the repo has it (its files, sorted, after deploys).
want="deploys-cli-$version/ deploys-cli-$version/LICENSE deploys-cli-$version/README-CLI.md deploys-cli-$version/VERSION deploys-cli-$version/deploys "
# The pre-push for `deploys hooks install` (INT-082); the list is sorted below.
if [ -f integrations/hooks/pre-push ]; then
  want+="deploys-cli-$version/integrations/ deploys-cli-$version/integrations/hooks/ deploys-cli-$version/integrations/hooks/pre-push "
fi
# The manual page, which install.sh and the Homebrew formula put where `man` looks.
if [ -f man/deploys.1 ]; then want+="deploys-cli-$version/man/ deploys-cli-$version/man/deploys.1 "; fi
# The changelog, for `deploys whatsnew` without asking GitHub.
if [ -f CHANGELOG.md ]; then want+="deploys-cli-$version/CHANGELOG.md "; fi
if [ -d providers ]; then
  want+="deploys-cli-$version/providers/ "
  while IFS= read -r f; do want+="deploys-cli-$version/$f "; done < <(find providers -type f | LC_ALL=C sort)
fi
# lib/ too (team.sh, githost.sh, savings.sh): without it team mode, GitLab, simulate and ledger are gone.
if [ -d lib ]; then
  want+="deploys-cli-$version/lib/ "
  while IFS= read -r f; do want+="deploys-cli-$version/$f "; done < <(find lib -type f | LC_ALL=C sort)
  # Folders inside lib/ (lib/checklists/) are entries of their own in the listing.
  while IFS= read -r f; do want+="deploys-cli-$version/$f/ "; done < <(find lib -mindepth 1 -type d | LC_ALL=C sort)
  # The shortcut list `deploys shortcuts` reads.
  if [ -f app/ShortcutSheet.swift ]; then want+="deploys-cli-$version/app/ deploys-cli-$version/app/ShortcutSheet.swift "; fi
  # The roles table of `deploys identity whoami` and the webhook code of `deploys notify`.
  if [ -f docs/roles.json ]; then want+="deploys-cli-$version/docs/ deploys-cli-$version/docs/deploy-center.schema.json deploys-cli-$version/docs/roles.json "; fi
  if [ -f integrations/lib/post.sh ]; then want+="deploys-cli-$version/integrations/lib/ deploys-cli-$version/integrations/lib/post.sh "; fi
  want="$(printf '%s' "$want" | tr ' ' '\n' | LC_ALL=C sort | tr '\n' ' ')"
fi
expect "package: contents" "$listing" "$want"
contains "package: lib/team.sh goes in" "$listing" "deploys-cli-$version/lib/team.sh"
# Every file deploys sources from next to itself (lib/*.sh by name, providers/*.sh by glob) is in
# the tarball: a new lib/ file the packaging forgets fails here, not on a user's machine.
sourced="$(grep -oE '(lib|providers)/[a-z0-9_-]+\.sh' deploys | LC_ALL=C sort -u)"
[ -n "$sourced" ] && ok "package: deploys names files it sources" || fail "package: deploys names files it sources" "none found"
for f in $sourced; do
  [ -f "$f" ] || continue   # an example in a comment or a message, not a file of the repo
  contains "package: $f (sourced by deploys) goes in" "$listing" "deploys-cli-$version/$f"
done
for f in providers/*.sh; do contains "package: $f goes in" "$listing" "deploys-cli-$version/$f"; done
expect "package: checksums.txt" "$(cat "$tmp/pkg/checksums.txt")" "$(sha256 "$tarball")  deploys-cli-$version.tar.gz
$(sha256 "$tmp/pkg/deploys-cli-$version.spdx.json")  deploys-cli-$version.spdx.json
$(sha256 LICENSE)  LICENSE"
cp LICENSE "$tmp/pkg/"
(cd "$tmp/pkg" && sha256sum -c checksums.txt >/dev/null 2>&1 || shasum -a 256 -c checksums.txt >/dev/null 2>&1) \
  && ok "package: checksums.txt checks with sha256sum -c" || fail "package: checksums.txt checks" "sha256sum -c failed"

# The SBOM: every file of the tarball with the checksum it really has.
expect "package: the SBOM names every file" "$(jq -r '.files[].fileName | ltrimstr("./")' "$tmp/pkg/deploys-cli-$version.spdx.json" | LC_ALL=C sort)" \
  "$(tar -tzf "$tarball" | grep -v '/$' | sed "s#^deploys-cli-$version/##" | LC_ALL=C sort)"
expect "package: the SBOM's SHA-256 of deploys" "$(jq -r '.files[] | select(.fileName == "./deploys") | .checksums[1].checksumValue' "$tmp/pkg/deploys-cli-$version.spdx.json")" \
  "$(python3 -c 'import hashlib; print(hashlib.sha256(open("deploys","rb").read()).hexdigest())')"

# The later layout: providers/ next to deploys. A copy of the repo with one, as a git repo,
# so --ref is tested too.
lay="$tmp/layout"
mkdir -p "$lay/scripts" "$lay/providers"
cp deploys VERSION LICENSE README-CLI.md "$lay/"
cp scripts/package-cli.sh scripts/sbom.py "$lay/scripts/"
printf '#!/bin/bash\necho vercel provider\n' > "$lay/providers/vercel.sh"
(cd "$lay" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) \
  || fail "layout: git repo" "could not commit"
"$lay/scripts/package-cli.sh" --out "$tmp/pkg2" >/dev/null 2>&1
contains "package: providers/ goes in" "$(tar -tzf "$tmp/pkg2/deploys-cli-$version.tar.gz")" "deploys-cli-$version/providers/vercel.sh"
"$lay/scripts/package-cli.sh" --ref HEAD --out "$tmp/ref1" >/dev/null 2>&1
"$lay/scripts/package-cli.sh" --ref HEAD --out "$tmp/ref2" >/dev/null 2>&1
contains "package --ref: providers/ goes in" "$(tar -tzf "$tmp/ref1/deploys-cli-$version.tar.gz")" "deploys-cli-$version/providers/vercel.sh"
expect "package --ref: same commit, same bytes" "$(cat "$tmp/ref1/checksums.txt")" "$(cat "$tmp/ref2/checksums.txt")"
expect "package --ref: deploys stays executable" \
  "$(tar -tvzf "$tmp/ref1/deploys-cli-$version.tar.gz" "deploys-cli-$version/deploys" | cut -c1-10)" "-rwxr-xr-x"
# The two ways to package (git archive, and tar on the working tree) use different tools: same files, same contents.
mkdir -p "$tmp/x-tree" "$tmp/x-ref"
tar -xzf "$tmp/pkg2/deploys-cli-$version.tar.gz" -C "$tmp/x-tree"; tar -xzf "$tmp/ref1/deploys-cli-$version.tar.gz" -C "$tmp/x-ref"
expect "package: a clean tree and --ref hold the same files and contents" "$(diff -r "$tmp/x-tree" "$tmp/x-ref" 2>&1)" ""
expect "package: and the same modes" \
  "$(tar -tvzf "$tmp/pkg2/deploys-cli-$version.tar.gz" | grep -v '/$' | awk '{print $1, $NF}' | LC_ALL=C sort)" \
  "$(tar -tvzf "$tmp/ref1/deploys-cli-$version.tar.gz" | grep -v '/$' | awk '{print $1, $NF}' | LC_ALL=C sort)"
"$repo/scripts/package-cli.sh" --ref no-such-commit --out "$tmp/x" >/dev/null 2>&1
expect "package --ref: unknown commit fails" "$?" 1

# --- a fake GitHub Releases folder ----------------------------------------------------------
rel="$tmp/releases"
release() {  # release <version> <folder with deploys-cli-<version>.tar.gz and checksums.txt>
  mkdir -p "$rel/download/v$1"
  cp "$2/deploys-cli-$1.tar.gz" "$2/checksums.txt" "$rel/download/v$1/"
}
release "$version" "$tmp/pkg"
# An older release with providers/, to install by --version.
old="$tmp/old"; mkdir -p "$old/src/deploys-cli-0.6.9/providers"
cp deploys LICENSE README-CLI.md "$old/src/deploys-cli-0.6.9/"
echo 0.6.9 > "$old/src/deploys-cli-0.6.9/VERSION"
# deploys sources every providers/*.sh: this one prints nothing, and its name is not in the
# newer release, so an update that leaves it behind shows.
echo '# a provider only the old release has' > "$old/src/deploys-cli-0.6.9/providers/oldonly.sh"
(cd "$old/src" && tar -czf ../deploys-cli-0.6.9.tar.gz deploys-cli-0.6.9)
(cd "$old" && printf '%s  %s\n' "$(sha256 deploys-cli-0.6.9.tar.gz)" deploys-cli-0.6.9.tar.gz > checksums.txt)
release 0.6.9 "$old"
mkdir -p "$rel/latest"; cp -R "$rel/download/v$version" "$rel/latest/download"
export DEPLOYS_INSTALL_BASE="file://$rel"

inst() { "$sh_" "$repo/site/install.sh" "$@" 2>&1; }

# --- install.sh -----------------------------------------------------------------------------
out="$(inst --help)"; rc=$?
expect "install --help: exit 0" "$rc" 0
contains "install --help: names --prefix" "$out" "--prefix <dir>"
out="$("$sh_" -s -- --help < site/install.sh 2>&1)"
contains "install --help piped into sh" "$out" "--uninstall"

prefix="$tmp/pre fix"   # a space, as in many home folders
out="$(inst --prefix "$prefix")"; rc=$?
expect "install latest: exit 0" "$rc" 0
contains "install latest: says the checksum is ok" "$out" "SHA-256 ok"
contains "install latest: says what is installed" "$out" "Installed deploys $version"
case "$out" in *"run with sudo"*) fail "install latest: no sudo for a writable prefix" "$out" ;; *) ok "install latest: no sudo for a writable prefix" ;; esac
help="$("$prefix/bin/deploys" --help 2>&1)"; rc=$?
expect "deploys --help: exit 0" "$rc" 0
contains "deploys --help: the command list" "$help" "deploys doctor"
expect "deploys --version" "$("$prefix/bin/deploys" --version)" "$version"
[ -f "$prefix/lib/deploys/README-CLI.md" ] && ok "files in lib/deploys" || fail "files in lib/deploys" "no README-CLI.md"
if [ -d lib ]; then
  [ -f "$prefix/lib/deploys/lib/team.sh" ] && ok "install: lib/ next to deploys" || fail "install: lib/ next to deploys" "no lib/team.sh"
fi
if [ -f man/deploys.1 ]; then
  [ -f "$prefix/share/man/man1/deploys.1" ] && ok "install: the man page goes to share/man/man1" || fail "install: the man page goes to share/man/man1" "no deploys.1"
fi
contains "install: names tab completion" "$out" "deploys completion zsh"
contains "install: PATH hint when bin is not on PATH" "$out" "is not on your PATH"
contains "install: dependency check runs" "$out" "Checking what deploys uses"
out="$(PATH="$prefix/bin:$PATH" inst --prefix "$prefix")"; rc=$?
expect "install again (update): exit 0" "$rc" 0
case "$out" in *"is not on your PATH"*) fail "install: no PATH hint when on PATH" "$out" ;; *) ok "install: no PATH hint when on PATH" ;; esac

# Missing tools: a PATH without jq, gh, vercel shows how to install them.
nojq="$tmp/nojq"; mkdir -p "$nojq"
for t in sh bash curl tar gzip mkdir rm cp mv chmod grep sed cut head dirname uname id mktemp sha256sum shasum awk cat env printf tr ln readlink pwd basename; do
  # The system's own tools first: `command -v` can name a wrapper script that does not work in this small PATH.
  p=""; for d in /bin /usr/bin; do [ -x "$d/$t" ] && { p="$d/$t"; break; }; done
  [ -n "$p" ] || p="$(command -v "$t" 2>/dev/null)"
  [ -n "$p" ] && [ "$t" != "$p" ] && ln -sf "$p" "$nojq/$t"
done
p="$(command -v "$sh_")"; ln -sf "$p" "$nojq/$(basename "$sh_")"
out="$(PATH="$nojq" "$nojq/$(basename "$sh_")" "$repo/site/install.sh" --prefix "$tmp/p2" 2>&1)"; rc=$?
expect "install without jq: still exit 0" "$rc" 0
contains "install without jq: jq is named as required" "$out" "jq (required"
contains "install without jq: with an install command" "$out" "install: "
contains "install without jq: vercel via npm" "$out" "npm install -g vercel"
contains "install without jq: warns at the end" "$out" "needs the required tools"

out="$(inst --prefix "$tmp/p3" --version 0.6.9)"; rc=$?
expect "install --version 0.6.9: exit 0" "$rc" 0
expect "install --version 0.6.9: that version" "$("$tmp/p3/bin/deploys" --version)" 0.6.9
[ -f "$tmp/p3/lib/deploys/providers/oldonly.sh" ] && ok "install: providers/ next to deploys" || fail "install: providers/" "missing"
out="$(inst --prefix "$tmp/p3" --version="v$version")"; rc=$?
expect "install --version=v<x>: exit 0" "$rc" 0
[ ! -e "$tmp/p3/lib/deploys/providers/oldonly.sh" ] && ok "install: an update leaves no old files behind" || fail "install: old files" "providers/oldonly.sh still there"

out="$(inst --prefix "$tmp/p4" --version 9.9.9)"; rc=$?
expect "install a missing version: fails" "$rc" 1
contains "install a missing version: says why" "$out" "could not download"
out="$(inst --prefix "$tmp/p4" --version banana)"; rc=$?
expect "install --version banana: fails" "$rc" 1
out="$(inst --bogus)"; rc=$?
expect "install unknown option: fails" "$rc" 1

# A tarball that does not match checksums.txt is never installed.
bad="$tmp/bad"; cp -R "$rel" "$bad"
printf 'x' >> "$bad/download/v$version/deploys-cli-$version.tar.gz"
out="$(DEPLOYS_INSTALL_BASE="file://$bad" inst --prefix "$tmp/p5")"; rc=$?
expect "bad checksum: fails" "$rc" 1
contains "bad checksum: says so" "$out" "SHA-256 mismatch"
[ ! -e "$tmp/p5/bin/deploys" ] && [ ! -e "$tmp/p5/lib/deploys" ] && ok "bad checksum: nothing installed" \
  || fail "bad checksum: nothing installed" "files written"

# Releases that are wrong in other ways: nothing is unpacked or installed, and the reason is named.
evil_rel() {  # evil_rel <name> <command run inside the folder that becomes deploys-cli-9.0.0 (cwd: its parent)>: a base URL
  local d="$tmp/evil-$1"; mkdir -p "$d/src/deploys-cli-9.0.0" "$d/r/latest/download" "$d/r/download/v9.0.0"
  cp deploys "$d/src/deploys-cli-9.0.0/"; echo 9.0.0 > "$d/src/deploys-cli-9.0.0/VERSION"
  (cd "$d/src" && eval "$2")
  (cd "$d/r/download/v9.0.0" && printf '%s  %s\n' "$(sha256 deploys-cli-9.0.0.tar.gz)" deploys-cli-9.0.0.tar.gz > checksums.txt)
  cp "$d/r/download/v9.0.0/"* "$d/r/latest/download/"
  echo "file://$d/r"
}
# (tar itself strips a leading ../ when it packs: Python writes the name as it is)
b="$(evil_rel dotdot 'echo x > evil.txt; python3 -I -c "import tarfile; t = tarfile.open(\"../r/download/v9.0.0/deploys-cli-9.0.0.tar.gz\", \"w:gz\"); t.add(\"deploys-cli-9.0.0\"); t.add(\"evil.txt\", arcname=\"deploys-cli-9.0.0/../../evil.txt\"); t.close()"')"
out="$(DEPLOYS_INSTALL_BASE="$b" inst --prefix "$tmp/pe1")"; rc=$?
expect "tarball with a .. path: refused" "$rc:$(grep -c 'outside its own folder' <<<"$out")" "1:1"
[ ! -e "$tmp/pe1/bin/deploys" ] && ok "tarball with a .. path: nothing installed" || fail "tarball with a .. path: nothing installed" "installed"
b="$(evil_rel link 'ln -s /etc deploys-cli-9.0.0/etc; tar -czf ../r/download/v9.0.0/deploys-cli-9.0.0.tar.gz deploys-cli-9.0.0')"
out="$(DEPLOYS_INSTALL_BASE="$b" inst --prefix "$tmp/pe2")"; rc=$?
expect "tarball with a symlink: refused" "$rc:$(grep -c 'a link or a special file' <<<"$out")" "1:1"
[ ! -e "$tmp/pe2/bin/deploys" ] && ok "tarball with a symlink: nothing installed" || fail "tarball with a symlink: nothing installed" "installed"
two="$tmp/two"; cp -R "$rel" "$two"
printf '%s  deploys-cli-0.0.1.tar.gz\n' "$(printf 'a%.0s' $(seq 64))" >> "$two/latest/download/checksums.txt"
out="$(DEPLOYS_INSTALL_BASE="file://$two" inst --prefix "$tmp/pe3")"; rc=$?
expect "checksums.txt with two tarballs: refused" "$rc:$(grep -c 'more than one deploys-cli tarball' <<<"$out")" "1:1"
out="$(inst --prefix "$tmp/pe4" --sha256 "$(printf 'b%.0s' $(seq 64))")"; rc=$?
expect "--sha256 that does not match: refused" "$rc:$(grep -c 'not the .* you asked for' <<<"$out")" "1:1"
[ ! -e "$tmp/pe4/bin/deploys" ] && ok "--sha256 mismatch: nothing installed" || fail "--sha256 mismatch: nothing installed" "installed"
out="$(inst --prefix "$tmp/pe5" --sha256 "$(sha256 "$rel/latest/download/deploys-cli-$version.tar.gz")")"; rc=$?
expect "--sha256 that matches: installs" "$rc" 0

# A deploys this script did not put there (Homebrew, by hand) is not replaced without --force.
mkdir -p "$tmp/p6/bin"; printf '#!/bin/sh\necho other\n' > "$tmp/p6/bin/deploys"; chmod +x "$tmp/p6/bin/deploys"
out="$(inst --prefix "$tmp/p6")"; rc=$?
expect "foreign deploys: refused" "$rc" 1
expect "foreign deploys: untouched" "$("$tmp/p6/bin/deploys")" other
out="$(inst --prefix "$tmp/p6" --uninstall)"; rc=$?
expect "foreign deploys: uninstall leaves it" "$("$tmp/p6/bin/deploys")" other
out="$(inst --prefix "$tmp/p6" --force)"; rc=$?
expect "foreign deploys: --force replaces it" "$("$tmp/p6/bin/deploys" --version)" "$version"

# Uninstall.
mkdir -p "$DEPLOYS_CONFIG"; echo '{}' > "$DEPLOYS_CONFIG/vercel-repos.json"
mkdir -p "$tmp/uh/Library/LaunchAgents"; for j in app.deploycenter.nightly com.deploycenter.repos-clean app.deploycenter.mac; do : > "$tmp/uh/Library/LaunchAgents/$j.plist"; done
out="$(HOME="$tmp/uh" inst --prefix "$prefix" --uninstall)"; rc=$?
expect "uninstall: exit 0" "$rc" 0
contains "uninstall: names a scheduled job that still runs deploys" "$out" "app.deploycenter.nightly still runs deploys"
contains "uninstall: also the com.deploycenter ones" "$out" "com.deploycenter.repos-clean still runs deploys"
expect "uninstall: not the Mac app's own" "$(grep -c 'app.deploycenter.mac ' <<<"$out")" 0
[ ! -e "$prefix/bin/deploys" ] && [ ! -e "$prefix/lib/deploys" ] && ok "uninstall: files gone" || fail "uninstall: files gone" "still there"
[ ! -e "$prefix/share/man/man1/deploys.1" ] && ok "uninstall: the man page is gone too" || fail "uninstall: the man page is gone too" "still there"
[ -f "$DEPLOYS_CONFIG/vercel-repos.json" ] && ok "uninstall: config stays" || fail "uninstall: config stays" "removed"
out="$(inst --prefix "$prefix" --uninstall)"
contains "uninstall twice: nothing to remove" "$out" "Nothing to remove"

# sudo only when needed, and said first. Root can write anywhere, so only as another user.
if [ "$(id -u)" != 0 ]; then
  ro="$tmp/ro"; mkdir -p "$ro"; chmod 555 "$ro"
  fake="$tmp/fakesudo"; mkdir -p "$fake"
  printf '#!/bin/sh\necho "$*" >> "%s/sudo.log"\nchmod u+w "%s"\n"$@"\n' "$tmp" "$ro" > "$fake/sudo"; chmod +x "$fake/sudo"
  out="$(PATH="$fake:$PATH" inst --prefix "$ro")"; rc=$?
  expect "read-only prefix: exit 0 (with sudo)" "$rc" 0
  contains "read-only prefix: says sudo is used" "$out" "run with sudo"
  [ -s "$tmp/sudo.log" ] && ok "read-only prefix: sudo was used" || fail "read-only prefix: sudo was used" "no sudo calls"
  expect "read-only prefix: installed" "$("$ro/bin/deploys" --version)" "$version"
  # lib/deploys is ours but lib/ is not: the old folder is renamed inside lib/, so sudo is needed for that too.
  ro2="$tmp/ro2"; mkdir -p "$ro2/bin" "$ro2/lib"; inst --prefix "$ro2" >/dev/null; chmod 555 "$ro2/lib"; : > "$tmp/sudo.log"
  printf '#!/bin/sh\necho "$*" >> "%s/sudo.log"\nchmod u+w "%s/lib"\n"$@"\n' "$tmp" "$ro2" > "$fake/sudo"
  out="$(PATH="$fake:$PATH" inst --prefix "$ro2" --force)"; rc=$?
  expect "lib/ not writable, lib/deploys is: an update asks for sudo and works" "$rc:$(grep -c 'run with sudo' <<<"$out")" "0:1"
  chmod 755 "$ro2/lib" 2>/dev/null || true
else
  echo "skip sudo tests (running as root)"
fi

# --- homebrew-formula.sh --------------------------------------------------------------------
f="$(scripts/homebrew-formula.sh "$version" "$(sha256 "$tarball")")"; rc=$?
expect "formula: exit 0" "$rc" 0
contains "formula: url" "$f" "releases/download/v$version/deploys-cli-$version.tar.gz"
contains "formula: depends on jq" "$f" 'depends_on "jq"'
contains "formula: gh is recommended" "$f" 'depends_on "gh" => :recommended'
contains "formula: installs lib/" "$f" 'libexec.install "lib" if File.directory?("lib")'
# Each folder deploys sources from goes into libexec next to it.
for d in $(printf '%s\n' $sourced providers/x.sh | cut -d/ -f1 | LC_ALL=C sort -u); do
  contains "formula: installs $d/ (deploys sources from it)" "$f" "libexec.install \"$d\""
done
contains "formula: test runs --version" "$f" 'deploys --version'
# deploys hooks install looks for integrations/hooks/pre-push next to deploys: the tarball has it, so the formula installs it there.
contains "formula: installs the pre-push hook next to deploys" "$f" '(libexec/"integrations/hooks").install "integrations/hooks/pre-push"'
contains "app build: the pre-push hook goes in, next to deploys" "$(cat build.sh)" 'cp integrations/hooks/pre-push "$BUILD/Contents/Resources/integrations/hooks/"'
contains "package: the pre-push hook goes in" "$(tar -tzf "$tarball")" "deploys-cli-$version/integrations/hooks/pre-push"
if command -v ruby >/dev/null; then
  ruby -c <<<"$f" >/dev/null 2>&1 && ok "formula: valid Ruby" || fail "formula: valid Ruby" "ruby -c failed"
fi
mkdir -p "$tmp/tap"
scripts/homebrew-formula.sh --write "$tmp/tap" --no-check "$version" "$(sha256 "$tarball")" >/dev/null
[ -f "$tmp/tap/Formula/deploys.rb" ] && ok "formula --write" || fail "formula --write" "no Formula/deploys.rb"
scripts/homebrew-formula.sh 1.2 abc >/dev/null 2>&1
expect "formula: bad version fails" "$?" 1

# --- CI lane: edge cases of install.sh (DOC-073) ---------------------------------------------
# A good install first; each broken release below must leave it as it was.
edge="$tmp/edge"; inst --prefix "$edge" >/dev/null
# The download stopped before checksums.txt: nothing changes.
nosums="$tmp/nosums"; cp -R "$rel" "$nosums"; rm "$nosums/latest/download/checksums.txt"
out="$(DEPLOYS_INSTALL_BASE="file://$nosums" inst --prefix "$edge")"; rc=$?
expect "no checksums.txt: fails and says so" "$rc:$(grep -c 'could not download' <<<"$out")" "1:1"
expect "no checksums.txt: the install before still works" "$("$edge/bin/deploys" --version)" "$version"
# A release whose tarball is cut short, with a checksums.txt that matches it (a broken upload).
cut="$tmp/cut"; cp -R "$rel" "$cut"; t="$cut/download/v$version/deploys-cli-$version.tar.gz"
head -c 200 "$tarball" > "$t"
printf '%s  %s\n' "$(sha256 "$t")" "deploys-cli-$version.tar.gz" > "$cut/latest/download/checksums.txt"
out="$(DEPLOYS_INSTALL_BASE="file://$cut" inst --prefix "$edge")"; rc=$?
[ "$rc" != 0 ] && ok "cut tarball: fails" || fail "cut tarball: fails" "exit 0: $out"
expect "cut tarball: the install before still works" "$("$edge/bin/deploys" --version)" "$version"
[ ! -e "$edge/lib/deploys.new" ] && ok "cut tarball: no half-copied lib/deploys.new" || fail "cut tarball: lib/deploys.new" "left behind"
# A download over plain http is refused by curl itself (no connection is tried), and a redirect
# may only go to https.
out="$(DEPLOYS_INSTALL_BASE="http://127.0.0.1:9" inst --prefix "$tmp/plain" 2>&1)"; rc=$?
case "$rc:$out" in 0:*) fail "http base: refused" "exit 0" ;; *[Pp]rotocol*http*) ok "http base: refused" ;; *) fail "http base: refused" "$out" ;; esac
grep -q -- "--proto-redir '=https'" site/install.sh && ok "redirects: https only" || fail "redirects: https only" "no --proto-redir"

# A system install.sh does not know (Windows shells, an unknown kernel): it installs and only the hints are generic.
fakeos="$tmp/fakeos"; mkdir -p "$fakeos"
for os in MINGW64_NT-10.0-19045 FreeBSD; do
  printf '#!/bin/sh\necho %s\n' "$os" > "$fakeos/uname"; chmod +x "$fakeos/uname"
  out="$(PATH="$fakeos:$PATH" inst --prefix "$tmp/os-$os")"; rc=$?
  expect "uname $os: installs" "$rc:$("$tmp/os-$os/bin/deploys" --version 2>/dev/null)" "0:$version"
done
# install.sh under BusyBox sh (Alpine), when BusyBox is there.
if command -v busybox >/dev/null && busybox sh -c true 2>/dev/null; then
  out="$(busybox sh "$repo/site/install.sh" --prefix "$tmp/bb" 2>&1)"; rc=$?
  expect "busybox sh: installs" "$rc:$("$tmp/bb/bin/deploys" --version 2>/dev/null)" "0:$version"
else
  echo "skip busybox sh (not installed)"
fi
# ===== CLI track (improve/cli): additions, kept together =====
# The tarball carries lib/, and an installed deploys finds it (team mode, GitLab, savings).
contains "package: lib/team.sh goes in" "$listing" "deploys-cli-$version/lib/team.sh"
contains "formula: installs lib/" "$f" 'libexec.install "lib"'
inst --prefix "$tmp/p-lib" >/dev/null
[ -f "$tmp/p-lib/lib/deploys/lib/team.sh" ] && ok "install: lib/ next to deploys" || fail "install: lib/ next to deploys" "no lib/team.sh"
expect "install: an installed deploys has team mode" "$(DEPLOYS_CONFIG="$tmp/cfg-lib" "$tmp/p-lib/bin/deploys" config --json 2>/dev/null | jq -r 'has("projects")')" "true"
# A pinned copy (site/install/<x.y.z>.sh, written by scripts/build-docs.py) installs its own release by default.
grep -q '^PINNED_VERSION=""$' site/install.sh && ok "pinned copy: install.sh has the PINNED_VERSION line to set" || fail "pinned copy: PINNED_VERSION line" "missing in site/install.sh"
pin="$tmp/pinned-0.6.9.sh"; sed 's/^PINNED_VERSION=""$/PINNED_VERSION="0.6.9"/' site/install.sh > "$pin"
"$sh_" "$pin" --prefix "$tmp/p-pin" >/dev/null 2>&1
expect "pinned copy: installs its own release by default" "$("$tmp/p-pin/bin/deploys" --version 2>/dev/null)" "0.6.9"
"$sh_" "$pin" --version latest --prefix "$tmp/p-pin2" >/dev/null 2>&1
expect "pinned copy: --version latest still asks for the newest" "$("$tmp/p-pin2/bin/deploys" --version 2>/dev/null)" "$version"
# --- deploys self-update --check: reads the release list, installs nothing ---
su() { env -u DEPLOYS_LIB bash "$repo/deploys" self-update "$@" 2>&1; }
su_rel() {  # su_rel <version>: a release folder whose latest is <version>
  d="$tmp/su-$1"; mkdir -p "$d/latest/download"
  printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  deploys-cli-%s.tar.gz\n' "$1" > "$d/latest/download/checksums.txt"
  echo "file://$d"
}
# The status itself, not a hash of it: macOS has no md5sum, and two empty hashes would always agree.
before="$(cd "$repo" && git status --porcelain)"
out="$(DEPLOYS_UPDATE_BASE="$(su_rel "$version")" su --check)"; rc=$?
expect "self-update --check: current is up to date (exit 0)" "$rc" 0
contains "self-update --check: says up to date" "$out" "up to date"
out="$(DEPLOYS_UPDATE_BASE="$(su_rel 99.0.0)" su --check)"; rc=$?
expect "self-update --check: newer release: exit 10" "$rc" 10
contains "self-update --check: names both versions" "$out" "$version -> 99.0.0"
contains "self-update --check: prints the update command" "$out" "install.sh"
contains "self-update --check: names whatsnew since this version" "$out" "deploys whatsnew --since $version"
out="$(DEPLOYS_UPDATE_BASE="$(su_rel 99.0.0)" su --check --json)"
expect "self-update --check --json: update true and the latest" "$(jq -r '"\(.update) \(.latest)"' <<<"$out")" "true 99.0.0"
expect "self-update --check --json: the whatsnew command" "$(jq -r .whatsnew <<<"$out")" "deploys whatsnew --since $version"
out="$(DEPLOYS_UPDATE_BASE="$(su_rel 0.0.1)" su --check --json)"; rc=$?
expect "self-update --check: an older release feed is not an update" "$rc:$(jq -r .update <<<"$out")" "0:false"
out="$(DEPLOYS_UPDATE_BASE="file://$tmp/nowhere" su --check)"; rc=$?
expect "self-update --check: offline fails with exit 1" "$rc" 1
contains "self-update --check: offline says why" "$out" "could not read the latest release"
out="$(DEPLOYS_UPDATE_BASE="file://$tmp/nowhere" su --check --json)"
expect "self-update --check --json: offline has an error and no update" "$(jq -r '"\(.update) \(.error != null)"' <<<"$out")" "null true"
out="$(su)"; rc=$?
expect "self-update without --check: a wrong call (exit 2), installs nothing" "$rc" 2
out="$(DEPLOYS_UPDATE_BASE="$(su_rel 99.0.0)" su --check --bogus)"; rc=$?
expect "self-update --bogus: exit 2" "$rc" 2
expect "self-update --check: changes no file in the checkout" "$(cd "$repo" && git status --porcelain)" "$before"
# the proxy variables are curl's own: a dead proxy is the "could not read" path, not a hang
# Both spellings, and no exception: curl takes https_proxy before HTTPS_PROXY.
out="$(https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 no_proxy='' NO_PROXY='' DEPLOYS_UPDATE_BASE="https://example.invalid/releases" su --check)"; rc=$?
expect "self-update --check: a dead proxy fails with exit 1" "$rc" 1
# two CLI tarballs in one checksums.txt is no answer (install.sh refuses it too)
d="$(su_rel 99.0.0)"; printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  deploys-cli-98.0.0.tar.gz\n' >> "${d#file://}/latest/download/checksums.txt"
out="$(DEPLOYS_UPDATE_BASE="$d" su --check)"; rc=$?
expect "self-update --check: two CLI tarballs in checksums.txt is an error" "$rc" 1
# The update command fits the copy that runs: install.sh into the same prefix, brew, the app, a container.
how() { ( selfupdate_in_container() { [ -n "${IN_CT:-}" ]; }; selfupdate_how "$1" ); }
# shellcheck source=../lib/selfupdate.sh
. "$repo/lib/selfupdate.sh"
expect "update command: ~/.local needs no prefix" "$(HOME=/home/u how /home/u/.local/lib/deploys)" "curl -fsSL https://deploycenter.app/install.sh | sh"
expect "update command: another prefix is named" "$(HOME=/home/u how /usr/local/lib/deploys)" "curl -fsSL https://deploycenter.app/install.sh | sh -s -- --prefix /usr/local"
expect "update command: a prefix with a space is quoted" "$(HOME=/home/u how "/opt/my tools/lib/deploys")" "curl -fsSL https://deploycenter.app/install.sh | sh -s -- --prefix '/opt/my tools'"
expect "update command: Homebrew" "$(how /opt/homebrew/Cellar/deploys/1.0.0/libexec)" "brew upgrade deploys"
contains "update command: the copy in the Mac app is updated with the app" "$(how "/Applications/Deploy Center.app/Contents/Resources")" "Check for Updates"
contains "update command: the Docker image" "$(IN_CT=1 how /usr/local/bin)" "docker pull"
expect "update command: /usr/local/bin outside a container" "$(how /usr/local/bin)" "curl -fsSL https://deploycenter.app/install.sh | sh"

# --- doctor where tools are missing (a fresh Linux box): it still answers, and names the command that installs them ---
pathwithout() {  # pathwithout <dir> <program>...: a PATH folder with every program on PATH except these
  local d="$1" f g n skip; shift; mkdir -p "$d"; skip=" $* "
  local IFS=:; for g in $PATH; do [ -d "$g" ] || continue
    for f in "$g"/*; do n="${f##*/}"; [ -x "$f" ] && [ ! -e "$d/$n" ] || continue
      case "$skip" in *" $n "*) continue ;; esac; ln -s "$f" "$d/$n"; done
  done
}
pathwithout "$tmp/nojq" jq apt-get dnf pacman apk zypper brew
# The folder holds links to the real programs: remove a link before writing a stand-in, or the write goes through it
# into /usr/bin (as root it replaces the real uname; on macOS it fails and uname still says Darwin).
rm -f "$tmp/nojq/uname" "$tmp/nojq/dnf"; printf '#!/bin/sh\necho Linux\n' > "$tmp/nojq/uname"; printf '#!/bin/sh\nexit 0\n' > "$tmp/nojq/dnf"; chmod +x "$tmp/nojq/uname" "$tmp/nojq/dnf"
doc() { env -u DEPLOYS_LIB PATH="$tmp/nojq" HOME="$tmp/doc-home" DEPLOYS_CONFIG="$tmp/doc-cfg" bash "$repo/deploys" doctor "$@" 2>&1; }
out="$(doc --text)"; rc=$?
expect "doctor --text without jq: answers (exit 0)" "$rc" 0
contains "doctor --text without jq: says how to install it here (dnf)" "$out" "FIX  jq   -> "
contains "doctor --text without jq: the dnf command" "$out" "dnf install -y jq"
expect "doctor --text without jq: no brew advice on Linux" "$(grep -c 'brew install' <<<"$out")" 0
out="$(doc)"; rc=$?
expect "doctor without jq: the JSON still comes (exit 0)" "$rc" 0
contains "doctor without jq: says jq is missing" "$out" '"jq":false'
expect "doctor without jq: no provider is called broken for it" "$(grep -c 'not JSON' <<<"$out")" 0
out="$(doc --text --strict)"; rc=$?
expect "doctor --text --strict without jq: a failed check (exit 1)" "$rc" 1
ih() { env -u DEPLOYS_LIB PATH="$1" DEPLOYS_LIB=1 bash -c '. "$0"; install_hint "$1"' "$repo/deploys" "$2" 2>/dev/null; }
contains "install_hint: dnf on Linux" "$(ih "$tmp/nojq" gh)" "dnf install -y gh"
pathwithout "$tmp/bare" apt-get dnf pacman apk zypper brew
printf '#!/bin/sh\necho Linux\n' > "$tmp/bare/uname.x"; rm -f "$tmp/bare/uname"; mv "$tmp/bare/uname.x" "$tmp/bare/uname"; chmod +x "$tmp/bare/uname"
expect "install_hint: no package manager, gh's own page" "$(ih "$tmp/bare" gh)" "https://github.com/cli/cli#installation"
printf '#!/bin/sh\necho Darwin\n' > "$tmp/bare/uname"
expect "install_hint: Homebrew on macOS" "$(ih "$tmp/bare" jq)" "brew install jq"

# --- the dev container feature: the same installer, with its two options -----------------------
mkdir -p "$tmp/col"; printf '#!/bin/sh\ncat\n' > "$tmp/col/column"; chmod +x "$tmp/col/column"   # a machine without it must not reach apt
feat() { env PATH="$PATH:$tmp/col" DEPLOYS_INSTALL_SH="$repo/site/install.sh" DEPLOYS_FEATURE_PREFIX="$tmp/feat" "$@" sh "$repo/integrations/devcontainer/install.sh" 2>&1; }
if command -v jq >/dev/null; then
  out="$(feat VERSION=0.6.9 SHA256=)"; expect "devcontainer: installs the version asked for" "$?:$(cat "$tmp/feat/lib/deploys/VERSION")" "0:0.6.9"
  out="$(feat VERSION=0.6.9 SHA256=0000000000000000000000000000000000000000000000000000000000000000)"; rc=$?
  [ "$rc" != 0 ] && ok "devcontainer: a wrong sha256 stops it" || fail "devcontainer: a wrong sha256 stops it" "$out"
  expect "devcontainer: the options are what install.sh reads" "$(jq -r '.options | keys | join(" ")' "$repo/integrations/devcontainer/devcontainer-feature.json")" "sha256 version"
fi

# ===== end CLI track =====

echo
if [ "$fails" -gt 0 ]; then echo "$fails failed"; exit 1; fi
echo "All install tests passed."
