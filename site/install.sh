#!/bin/sh
# Installs the deploys CLI (Deploy Center) from its GitHub release.
#
#   curl -fsSL https://deploycenter.app/install.sh | sh
#   curl -fsSL https://deploycenter.app/install.sh | sh -s -- --prefix /usr/local
#
# Options:
#   --prefix <dir>     install into <dir>/bin and <dir>/lib/deploys (default: ~/.local)
#   --version <x.y.z>  a given release instead of the latest
#   --uninstall        remove what this script installed under the prefix (config stays)
#   --force            replace a deploys in <dir>/bin that this script did not install
#   --sha256 <hash>    the SHA-256 the tarball must have (or DEPLOYS_INSTALL_SHA256); pins a release in CI
#   --dry-run          download and check, then say what would be written; write nothing
#   --quiet            skip the list of tools deploys can use
#   -h, --help         this text
#
# The tarball is checked against the release's checksums.txt (SHA-256) before anything is
# written. sudo is used only when the prefix is not writable, and the script says so first.
# Source: https://github.com/Pschmetzer/deploy-center/blob/main/site/install.sh (MIT)
#
# Everything below is functions; nothing runs until `main` on the last line. If the download is
# cut off halfway (curl … | sh), sh never reaches that line, and nothing is installed.
set -eu

REPO="Pschmetzer/deploy-center"
# Where releases are downloaded from: <base>/latest/download/<file> and
# <base>/download/v<version>/<file>. A mirror, or a local folder (file://…) for tests.
BASE="${DEPLOYS_INSTALL_BASE:-https://github.com/$REPO/releases}"
MARKER="# deploys launcher, written by deploycenter.app/install.sh"

say() { printf '%s\n' "$*"; }
warn() { printf 'install.sh: %s\n' "$*" >&2; }
die() { warn "$*"; exit 1; }
# Piped into sh, $0 is not this file: the help text has to be here, not read from the top.
usage() {
  cat <<'USAGE'
Installs the deploys CLI (Deploy Center) from its GitHub release.

  curl -fsSL https://deploycenter.app/install.sh | sh
  curl -fsSL https://deploycenter.app/install.sh | sh -s -- --prefix /usr/local

Options:
  --prefix <dir>     install into <dir>/bin and <dir>/lib/deploys (default: ~/.local)
  --version <x.y.z>  a given release instead of the latest (--version latest: the newest, also from a pinned copy)
  --uninstall        remove what this script installed under the prefix (config stays)
  --force            replace a deploys in <dir>/bin that this script did not install
  --sha256 <hash>    the SHA-256 the tarball must have (or DEPLOYS_INSTALL_SHA256); pins a release in CI
  --dry-run          download and check, then say what would be written; write nothing
  --quiet            skip the list of tools deploys can use
  -h, --help         this text

Environment:
  DEPLOYS_INSTALL_BASE=<url>  download from a mirror instead of the GitHub releases
  DEPLOYS_REQUIRE_DEPS=1      exit 3 when a tool deploys needs is missing (for CI)
USAGE
}
has() { command -v "$1" >/dev/null 2>&1; }

# --- privileges: sudo only when the prefix cannot be written --------------------------------
# The nearest folder that exists decides: ~/.local/bin may not exist yet, ~/.local does.
writable() {
  p="$1"
  while [ ! -e "$p" ]; do p="$(dirname "$p")"; done
  [ -w "$p" ]
}
SUDO=""
run() { if [ -n "$SUDO" ]; then sudo "$@"; else "$@"; fi; }

ours() { [ -f "$1" ] && grep -qF "$MARKER" "$1" 2>/dev/null; }

# --- download and verify --------------------------------------------------------------------
sha256() {
  if has sha256sum; then sha256sum "$1" | cut -d' ' -f1
  elif has shasum; then shasum -a 256 "$1" | cut -d' ' -f1
  elif has openssl; then openssl dgst -sha256 "$1" | awk '{print $NF}'
  else die "no sha256sum, shasum or openssl to check the download with"; fi
}
# A redirect may lead to https only: the checksum comes from the same place as the archive.
fetch() { curl -fsSL --proto '=https,file' --proto-redir '=https' --connect-timeout 15 --max-time 300 --retry 3 -o "$2" "$1"; }

# Clean up on every exit. Ctrl-C (INT) and TERM also stop the script: a trap alone would clean
# up and then let it carry on with the next step.
tmp=""
# shellcheck disable=SC2329 # called from the traps in main
cleanup() { [ -z "$tmp" ] || rm -rf "$tmp"; }
# shellcheck disable=SC2329 # called from the traps in main
on_signal() { cleanup; trap - EXIT; warn "stopped by $1"; exit "$2"; }

# --- dependencies ---------------------------------------------------------------------------
# How to install a tool here: hint <tool>
hint() {
  case "$1" in
    vercel) say "npm install -g vercel   (needs Node.js: https://nodejs.org), then: vercel login (or VERCEL_TOKEN in CI)"; return ;;
    aws) say "https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html"; return ;;
  esac
  case "$pm:$1" in
    brew:column) say "part of macOS" ;;
    brew:*) say "brew install $1" ;;
    apt:gh) say "${sudo_hint}apt-get install -y gh   (Debian 12+, Ubuntu 23.04+; older: https://github.com/cli/cli/blob/trunk/docs/install_linux.md)" ;;
    apt:glab) say "${sudo_hint}apt-get install -y glab   (or https://gitlab.com/gitlab-org/cli#installation)" ;;
    apt:column) say "${sudo_hint}apt-get install -y bsdextrautils" ;;
    apt:*) say "${sudo_hint}apt-get install -y $1" ;;
    dnf:column) say "${sudo_hint}dnf install -y util-linux" ;;
    dnf:*) say "${sudo_hint}dnf install -y $1" ;;
    pacman:gh) say "${sudo_hint}pacman -S github-cli" ;;
    pacman:column) say "${sudo_hint}pacman -S util-linux" ;;
    pacman:*) say "${sudo_hint}pacman -S $1" ;;
    apk:gh) say "${sudo_hint}apk add github-cli" ;;
    apk:column) say "${sudo_hint}apk add util-linux-misc" ;;
    apk:*) say "${sudo_hint}apk add $1" ;;
    zypper:column) say "${sudo_hint}zypper install util-linux" ;;
    zypper:*) say "${sudo_hint}zypper install $1" ;;
    *:gh) say "https://github.com/cli/cli#installation" ;;
    *:glab) say "https://gitlab.com/gitlab-org/cli#installation" ;;
    *:jq) say "https://jqlang.org/download/" ;;
    *) say "your package manager: $1" ;;
  esac
}

report() {  # report <tool> <required|optional> <what for>
  if has "$1"; then return; fi
  say "  $1 ($2: $3)"
  say "      install: $(hint "$1")"
}

# --- steps ----------------------------------------------------------------------------------
do_uninstall() {
  removed=0
  # Jobs of this deploys keep running from launchd and fail every few minutes once it is gone: every one
  # deploys set up (app.deploycenter.* and com.deploycenter.*), not only guard and autofix.
  for plist in "$HOME"/Library/LaunchAgents/app.deploycenter.*.plist "$HOME"/Library/LaunchAgents/com.deploycenter.*.plist; do
    [ -f "$plist" ] || continue
    job="${plist##*/}"; job="${job%.plist}"
    case "$job" in app.deploycenter.mac|app.deploycenter.mac.*) continue ;; esac   # the Mac app's own
    warn "the scheduled job $job still runs deploys; turn it off first: launchctl bootout gui/\$(id -u) $plist && rm $plist"
  done
  if crontab -l 2>/dev/null | grep -q 'deploys'; then
    warn "your crontab still runs deploys (crontab -e to remove those lines)"
  fi
  if ours "$bindir/deploys"; then run rm -f "$bindir/deploys"; say "Removed $bindir/deploys"; removed=1
  elif [ -e "$bindir/deploys" ] || [ -L "$bindir/deploys" ]; then
    warn "$bindir/deploys was not installed by this script (Homebrew or by hand?); left alone"
  fi
  if [ -f "$libdir/deploys" ]; then run rm -rf "$libdir"; say "Removed $libdir"; removed=1; fi
  if [ "$removed" = 1 ] && [ -f "$prefix/share/man/man1/deploys.1" ]; then run rm -f "$prefix/share/man/man1/deploys.1"; say "Removed $prefix/share/man/man1/deploys.1"; fi
  [ "$removed" = 1 ] || say "Nothing to remove under $prefix."
  say "Kept: your config in \${DEPLOYS_CONFIG:-~/.config/deploys}. Delete that folder to remove it too."
  if has deploys; then say "Another deploys is still on your PATH: $(command -v deploys)"; fi
}

# Downloads checksums.txt and the tarball into $tmp, checks the SHA-256, unpacks it, sets $src.
download() {
  if [ -n "$version" ]; then
    sums_url="$BASE/download/v$version/checksums.txt"
  else
    sums_url="$BASE/latest/download/checksums.txt"
  fi
  say "Downloading $sums_url"
  fetch "$sums_url" "$tmp/checksums.txt" \
    || die "could not download $sums_url. ${version:+Is v$version a release with the CLI (0.8.0 or newer)? }See https://github.com/$REPO/releases"

  cs_lines="$(grep -E '^[0-9a-f]{64}  deploys-cli-[0-9]+\.[0-9]+\.[0-9]+\.tar\.gz$' "$tmp/checksums.txt" || true)"
  [ -n "$cs_lines" ] || die "checksums.txt names no deploys-cli tarball"
  [ "$(printf '%s\n' "$cs_lines" | grep -c .)" = 1 ] || die "checksums.txt names more than one deploys-cli tarball; refusing to guess which one is meant"
  line="$cs_lines"
  want="${line%% *}"
  file="${line##* }"
  got_version="${file#deploys-cli-}"; got_version="${got_version%.tar.gz}"
  if [ -n "$version" ] && [ "$got_version" != "$version" ]; then
    die "release v$version lists $file, not deploys-cli-$version.tar.gz"
  fi
  version="$got_version"

  # From the tagged release, not latest/: latest could move between the two downloads.
  url="$BASE/download/v$version/$file"
  say "Downloading $url"
  fetch "$url" "$tmp/$file" || die "could not download $url"
  got="$(sha256 "$tmp/$file")"
  [ "$got" = "$want" ] || die "SHA-256 mismatch for $file: got $got, checksums.txt says $want. Nothing was installed."
  say "SHA-256 ok: $want"
  if [ -n "$pin" ] && [ "$got" != "$pin" ]; then
    die "the tarball's SHA-256 is $got, not the $pin you asked for. Nothing was installed."
  fi
  # TODO(provenance): the checksum comes from the same release as the tarball, so it catches a
  # broken or swapped download, not a release that was replaced as a whole. No signing key and no
  # build attestation exist for the CLI yet, so there is nothing to check against here. Once
  # releases carry one, verify it at this point and stop on failure, for example
  #   gh attestation verify "$tmp/$file" --repo "$REPO"     (GitHub artifact attestations), or
  #   minisign -Vm "$tmp/$file" -P <public key built into this script>.
  # See SECURITY.md, "Provenance of the CLI download".

  mkdir "$tmp/x"
  # As root (a Docker build), tar would keep the owners stored in the archive: take ours instead.
  # A path that leaves the folder (absolute, or with ..) is refused before anything is unpacked.
  if tar -tzf "$tmp/$file" | grep -Eq '^/|(^|/)\.\.(/|$)'; then
    die "$file holds a path outside its own folder; nothing was unpacked."
  fi
  # Only files and folders: a link in the archive could point outside it, and a later entry would be written through it.
  if tar -tvzf "$tmp/$file" | grep -Eq '^[^-d]'; then
    die "$file holds a link or a special file; nothing was unpacked."
  fi
  tar -xzf "$tmp/$file" -C "$tmp/x" --no-same-owner
  src="$tmp/x/deploys-cli-$version"
  [ -f "$src/deploys" ] || die "$file holds no deploys-cli-$version/deploys"
}

do_install() {
  if [ -n "$SUDO" ]; then
    say "With sudo: mkdir -p $bindir $prefix/lib; copy the files to $libdir; write $bindir/deploys."
  fi
  if { [ -e "$bindir/deploys" ] || [ -L "$bindir/deploys" ]; } && ! ours "$bindir/deploys" && [ "$force" != 1 ]; then
    die "$bindir/deploys exists and was not installed by this script (Homebrew or by hand?). Remove it, pick another --prefix, or pass --force."
  fi

  # A small launcher in bin/ that runs the real script in lib/deploys/, so the script finds
  # VERSION and providers/ next to itself.
  q="$(printf '%s' "$libdir/deploys" | sed "s/'/'\\\\''/g")"
  printf '#!/bin/sh\n%s\nexec '\''%s'\'' "$@"\n' "$MARKER" "$q" > "$tmp/launcher"

  run mkdir -p "$bindir" "$prefix/lib"
  run rm -rf "$libdir.new" "$libdir.old"
  run cp -R "$src" "$libdir.new"
  run chmod -R u=rwX,go=rX "$libdir.new"
  run chmod 0755 "$libdir.new/deploys"
  # Swap with a way back: the old folder is moved aside first and put back if the move fails,
  # so a failed update never leaves nothing installed.
  if [ -e "$libdir" ]; then run mv "$libdir" "$libdir.old"; fi
  if ! run mv "$libdir.new" "$libdir"; then
    if [ -e "$libdir.old" ]; then run mv "$libdir.old" "$libdir"; fi
    die "could not move the new files to $libdir; the previous install is unchanged"
  fi
  run rm -rf "$libdir.old"
  run cp "$tmp/launcher" "$bindir/deploys.new"
  run chmod 0755 "$bindir/deploys.new"
  run mv -f "$bindir/deploys.new" "$bindir/deploys"
  # The manual page, where `man` looks next to the prefix (MANPATH covers $prefix/share/man when bin/ is on PATH).
  if [ -f "$libdir/man/deploys.1" ]; then
    run mkdir -p "$prefix/share/man/man1"
    run cp "$libdir/man/deploys.1" "$prefix/share/man/man1/deploys.1"
    run chmod 0644 "$prefix/share/man/man1/deploys.1"
  fi

  installed="$("$bindir/deploys" --version 2>/dev/null || true)"
  say "Installed deploys $installed: $bindir/deploys (files in $libdir)"
  # the last word of the first line, compared exactly: "0.1.1" must not pass for "10.1.10"
  installed_v="$(printf '%s\n' "$installed" | head -n 1 | awk '{print $NF}')"
  if [ "$installed_v" != "$version" ]; then
    warn "expected version $version, but the installed deploys says '${installed:-nothing}'. Run: deploys doctor --text"
  fi
}

path_hint() {
  case ":${PATH:-}:" in
    *":$bindir:"*) ;;
    *)
      say ""
      say "$bindir is not on your PATH. Add it, then open a new terminal:"
      say "  bash: echo 'export PATH=\"$bindir:\$PATH\"' >> ~/.bashrc"
      say "  zsh:  echo 'export PATH=\"$bindir:\$PATH\"' >> ~/.zshrc"
      say "  fish: fish_add_path $bindir"
      ;;
  esac
  if has deploys && [ "$(command -v deploys)" != "$bindir/deploys" ]; then
    say "Note: \`deploys\` on your PATH is $(command -v deploys), which comes first."
  fi
  say ""
  say "Tab completion (optional): add to ~/.zshrc  eval \"\$(deploys completion zsh)\"   (bash: ~/.bashrc, fish: deploys completion fish | source)."
  say "Manual page: man deploys   (installed to $prefix/share/man/man1; if man does not find it, add that folder to MANPATH)."
}

check_tools() {
  os="$(uname -s 2>/dev/null || echo unknown)"
  distro=""
  if [ "$os" = Linux ] && [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    distro="$(. /etc/os-release && printf '%s %s' "${ID:-}" "${ID_LIKE:-}")"
  fi
  pm=other
  case "$os" in
    Darwin) pm=brew ;;
    Linux)
      case " $distro " in
        *" debian "*|*" ubuntu "*) pm=apt ;;
        *" fedora "*|*" rhel "*|*" centos "*) pm=dnf ;;
        *" arch "*) pm=pacman ;;
        *" alpine "*) pm=apk ;;
        *" suse "*|*" opensuse "*|*opensuse*) pm=zypper ;;
      esac ;;
  esac
  sudo_hint=""; [ "$(id -u)" != 0 ] && sudo_hint="sudo "

  say ""
  say "Checking what deploys uses:"
  out="$(
    report bash required "deploys is a bash script"
    report jq required "everything"
    report curl required "Render and the GitHub API"
    report perl optional "masking secrets in build logs (autofix, ai, check) and the time limit on gh/vercel calls"
    report vercel optional "Vercel projects"
    report gh optional "what is waiting to deploy: commits and PRs; then: gh auth login (or GH_TOKEN in CI)"
    # GitLab works with glab or with GITLAB_TOKEN alone, so glab is named only without a token.
    [ -n "${GITLAB_TOKEN:-}" ] || report glab optional "only for repos on GitLab; then: glab auth login (or GITLAB_TOKEN)"
    report column optional "the tables of status, history and changed"
    report git optional "deploys hooks install (a pre-push check in a repo)"
    report openssl optional "deploys certs (TLS certificate dates)"
    report aws optional "AWS Amplify (through the aws CLI)"
  )"
  if [ -z "$out" ]; then
    say "  all there (bash, jq, curl, perl, vercel, gh, glab, column, git, openssl, aws)."
  else
    say "$out"
  fi
  if [ "$os" = Linux ] && grep -qi microsoft /proc/version 2>/dev/null; then
    say "  (WSL: install these inside the Linux distribution, not on Windows.)"
  fi
}

# Empty here. scripts/build-docs.py writes the release into the copy at deploycenter.app/install/<x.y.z>.sh,
# so that copy installs that release by default (--version latest still asks for the newest).
PINNED_VERSION=""

main() {
  prefix="${DEPLOYS_PREFIX:-}"
  version="$PINNED_VERSION"
  action=install
  force=0
  dry=0
  quiet=0
  pin="${DEPLOYS_INSTALL_SHA256:-}"
  while [ $# -gt 0 ]; do
    case "$1" in
      --prefix) [ $# -ge 2 ] || die "--prefix needs a folder"; prefix="$2"; shift 2 ;;
      --prefix=*) prefix="${1#*=}"; shift ;;
      --version) [ $# -ge 2 ] || die "--version needs a version, like 0.8.0"; version="$2"; shift 2 ;;
      --version=*) version="${1#*=}"; shift ;;
      --uninstall) action=uninstall; shift ;;
      --force) force=1; shift ;;
      --sha256) [ $# -ge 2 ] || die "--sha256 needs a hash"; pin="$2"; shift 2 ;;
      --sha256=*) pin="${1#*=}"; shift ;;
      --dry-run) dry=1; shift ;;
      --quiet) quiet=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) die "unknown option: $1 (see --help)" ;;
    esac
  done

  if [ -z "$prefix" ]; then
    [ -n "${HOME:-}" ] || die "HOME is not set; pass --prefix"
    prefix="$HOME/.local"
  fi
  case "$prefix" in /*) ;; *) prefix="$(pwd)/$prefix" ;; esac
  prefix="${prefix%/}"
  [ -n "$prefix" ] || prefix=/
  bindir="$prefix/bin"
  libdir="$prefix/lib/deploys"
  version="${version#v}"
  pin="$(printf '%s' "$pin" | tr 'A-F' 'a-f')"
  if [ -n "$pin" ]; then
    printf '%s' "$pin" | grep -Eq '^[0-9a-f]{64}$' || die "--sha256 needs 64 hex characters"
  fi
  [ "$version" = latest ] && version=""
  if [ -n "$version" ]; then
    printf '%s' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die "not a version: $version (like 0.8.0)"
  fi

  # $prefix/lib too: the old $libdir is renamed beside it (deploys.old), which needs that folder, not only $libdir.
  if [ "$(id -u)" != 0 ] && { ! writable "$bindir" || ! writable "$libdir" || ! writable "$prefix/lib"; }; then
    has sudo || die "$prefix is not writable and sudo is missing. Use --prefix \"\$HOME/.local\" or run as root."
    SUDO=sudo
    say "$prefix is not writable by $(id -un). The steps that write there run with sudo (it may ask for your password)."
  fi

  if [ "$action" = uninstall ]; then
    do_uninstall
    exit 0
  fi

  # A base from the environment replaces where both the tarball and checksums.txt come from, so
  # the checksum no longer vouches for anything. Say so loudly; a CI job may set it unnoticed.
  if [ -n "${DEPLOYS_INSTALL_BASE:-}" ]; then
    warn "DEPLOYS_INSTALL_BASE is set: downloading from $BASE instead of the GitHub releases."
    warn "The tarball and checksums.txt both come from there; unset it unless you trust that source."
  fi

  has curl || die "curl is needed to download the release (see below for jq, which deploys needs too)"
  has tar || die "tar is needed to unpack the release"

  trap cleanup EXIT
  trap 'on_signal INT 130' INT
  trap 'on_signal TERM 143' TERM
  tmp="$(mktemp -d 2>/dev/null || mktemp -d -t deploys)"

  download
  if [ "$dry" = 1 ]; then
    say "Dry run: the download is verified. Would install deploys $version into $libdir and write $bindir/deploys. Nothing was written."
    exit 0
  fi
  do_install
  path_hint
  [ "$quiet" = 1 ] || check_tools

  say ""
  say "Next: deploys doctor --text   (checks tools and access)."
  say "Keys: vercel login or VERCEL_TOKEN; RENDER_API_KEY for Render (on a Mac also: deploys render set-key)."
  say "Docs: https://deploycenter.app/docs/cli/"
  if ! { has bash && has jq && has curl; }; then
    missing=""
    for t in bash jq curl; do has "$t" || missing="$missing $t"; done
    warn "deploys is installed, but needs the required tools before it can run, and these are missing:$missing"
    # In CI, DEPLOYS_REQUIRE_DEPS=1 makes that a failure (exit 3) instead of a warning.
    [ "${DEPLOYS_REQUIRE_DEPS:-}" != 1 ] || exit 3
  fi
  exit 0
}

main "$@"
