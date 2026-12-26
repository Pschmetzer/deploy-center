#!/usr/bin/env bash
# Builds the CLI release tarball and its checksums, for GitHub Releases, install.sh and the
# Homebrew formula.
#   scripts/package-cli.sh                       from the working tree, into dist/
#   scripts/package-cli.sh --ref <commit>        from that commit (what release.sh uses)
#   scripts/package-cli.sh --out <dir> [file…]   other output folder; the files are added to checksums.txt
# Writes <out>/deploys-cli-<version>.tar.gz, holding one folder deploys-cli-<version>/ with
# deploys, VERSION, LICENSE, README-CLI.md, providers/, lib/, integrations/hooks/pre-push and integrations/lib/post.sh (for
# `deploys hooks install`; each when the repo has it), and
# <out>/deploys-cli-<version>.spdx.json (an SBOM, SPDX 2.3: every file of the tarball with its SHA-256, and the programs it
# calls but does not ship) and <out>/checksums.txt ("<sha256>  <file name>", one per line, the format of sha256sum -c).
set -euo pipefail
caller="$PWD"
cd "$(dirname "$0")/.."
# Paths given on the command line are relative to where it was run, not to the repo.
abs() { case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$caller" "$1" ;; esac; }
die() { echo "package-cli.sh: $*" >&2; exit 1; }

out="$PWD/dist" ref="" extra=()
while [ $# -gt 0 ]; do
  case "$1" in
    --out) [ $# -ge 2 ] || die "--out needs a folder"; out="$(abs "$2")"; shift 2 ;;
    --ref) [ $# -ge 2 ] || die "--ref needs a commit"; ref="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option: $1" ;;
    *) f="$(abs "$1")"; [ -f "$f" ] || die "no file $1"; extra+=("$f"); shift ;;
  esac
done

check_version() { [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION must be x.y.z, not \"$version\""; }
sha256() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
mkdir -p "$out"

if [ -n "$ref" ]; then
  # From git: the same commit gives the same bytes (git archive, gzip -n), so a --publish-only
  # retry uploads what was there before.
  git rev-parse -q --verify "$ref^{commit}" >/dev/null || die "no commit $ref"
  version="$(git show "$ref:VERSION")"
  check_version
  paths=(deploys VERSION LICENSE README-CLI.md)
  for f in "${paths[@]}"; do git cat-file -e "$ref:$f" 2>/dev/null || die "$f is missing at $ref"; done
  # providers/ may not exist at that commit; git archive fails on a missing path.
  git cat-file -e "$ref:providers" 2>/dev/null && paths+=(providers)
  # lib/ (team mode, GitLab, savings) is sourced by deploys; without it those fall away in silence.
  git cat-file -e "$ref:lib" 2>/dev/null && paths+=(lib)
  git cat-file -e "$ref:app/ShortcutSheet.swift" 2>/dev/null && paths+=(app/ShortcutSheet.swift)
  git cat-file -e "$ref:integrations/hooks/pre-push" 2>/dev/null && paths+=(integrations/hooks/pre-push)
  # The shared webhook code `deploys notify` sources (format by host, cut and escaped text).
  git cat-file -e "$ref:integrations/lib/post.sh" 2>/dev/null && paths+=(integrations/lib/post.sh)
  # The roles table `deploys identity whoami` reads.
  git cat-file -e "$ref:docs/roles.json" 2>/dev/null && paths+=(docs/roles.json)
  # The key descriptions `deploys team explain` reads.
  git cat-file -e "$ref:docs/deploy-center.schema.json" 2>/dev/null && paths+=(docs/deploy-center.schema.json)
  # The manual page (install.sh and the Homebrew formula put it where `man` looks).
  git cat-file -e "$ref:man/deploys.1" 2>/dev/null && paths+=(man/deploys.1)
  # The changelog, for `deploys whatsnew` without asking GitHub.
  git cat-file -e "$ref:CHANGELOG.md" 2>/dev/null && paths+=(CHANGELOG.md)
  name="deploys-cli-$version"
  tarball="$out/$name.tar.gz"
  git -c tar.umask=022 archive --format=tar --prefix="$name/" "$ref" -- "${paths[@]}" | gzip -n -9 > "$tarball"
else
  version="$(cat VERSION)"
  check_version
  for f in deploys LICENSE README-CLI.md; do [ -f "$f" ] || die "$f is missing"; done
  name="deploys-cli-$version"
  dir="$stage/$name"
  mkdir -p "$dir"
  cp deploys VERSION LICENSE README-CLI.md "$dir/"
  [ ! -f CHANGELOG.md ] || cp CHANGELOG.md "$dir/"
  # Only what git tracks: a plain cp -R would take .DS_Store, editor backups and untracked drafts
  # (providers/foo.sh.bak with an example token) along.
  if git rev-parse --git-dir >/dev/null 2>&1; then
    while IFS= read -r f; do
      [ -f "$f" ] || continue
      mkdir -p "$dir/$(dirname "$f")"; cp "$f" "$dir/$f"
    done < <(git ls-files -- providers lib)
  else
    [ -d providers ] && cp -R providers "$dir/providers"
    [ -d lib ] && cp -R lib "$dir/lib"
    find "$dir" \( -name '.DS_Store' -o -name '*~' -o -name '*.bak' -o -name '*.orig' -o -name '*.swp' \) -delete
  fi
  if [ -f app/ShortcutSheet.swift ]; then mkdir -p "$dir/app" && cp app/ShortcutSheet.swift "$dir/app/"; fi
  if [ -f man/deploys.1 ]; then mkdir -p "$dir/man" && cp man/deploys.1 "$dir/man/"; fi
  if [ -f docs/roles.json ]; then mkdir -p "$dir/docs" && cp docs/roles.json "$dir/docs/"; fi
  if [ -f docs/deploy-center.schema.json ]; then mkdir -p "$dir/docs" && cp docs/deploy-center.schema.json "$dir/docs/"; fi
  if [ -f integrations/hooks/pre-push ]; then mkdir -p "$dir/integrations/hooks" && cp integrations/hooks/pre-push "$dir/integrations/hooks/"; fi
  if [ -f integrations/lib/post.sh ]; then mkdir -p "$dir/integrations/lib" && cp integrations/lib/post.sh "$dir/integrations/lib/"; fi
  chmod -R u=rwX,go=rX "$dir"
  chmod 0755 "$dir/deploys"
  tarball="$out/$name.tar.gz"
  # The same tree gives the same bytes: one fixed time on every file (SOURCE_DATE_EPOCH, else the date of
  # HEAD, else 2000-01-01) and the names in one order (a sorted list, not the folder's own order).
  epoch="${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct 2>/dev/null || true)}"; epoch="${epoch:-946684800}"
  stamp="$(date -u -r "$epoch" +%Y%m%d%H%M.%S 2>/dev/null || date -u -d "@$epoch" +%Y%m%d%H%M.%S)"
  find "$stage/$name" -exec touch -h -t "$stamp" {} +
  # COPYFILE_DISABLE: no ._ files from macOS tar.
  (cd "$stage" && find "$name" | LC_ALL=C sort > "$stage/.list" \
    && COPYFILE_DISABLE=1 tar -cf - --no-recursion -T "$stage/.list") | gzip -n -9 > "$tarball"
fi

# The SBOM is made from the finished tarball, so it cannot name something else than what ships.
sbom="$out/$name.spdx.json"
mkdir -p "$stage/sbom"; tar -xzf "$tarball" -C "$stage/sbom"
python3 -I scripts/sbom.py "$stage/sbom/$name" "$version" "$(sha256 "$tarball")" > "$sbom" || { rm -f "$sbom"; die "the SBOM could not be written"; }

{
  printf '%s  %s\n' "$(sha256 "$tarball")" "$name.tar.gz"
  printf '%s  %s\n' "$(sha256 "$sbom")" "$name.spdx.json"
  for f in ${extra[@]+"${extra[@]}"}; do printf '%s  %s\n' "$(sha256 "$f")" "$(basename "$f")"; done
} > "$out/checksums.txt"

echo "Wrote $tarball"
echo "Wrote $sbom"
echo "Wrote $out/checksums.txt"
