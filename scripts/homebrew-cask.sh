#!/usr/bin/env bash
# Prints the Homebrew cask for a release, or writes it into a clone of the tap repo
# (github.com/Pschmetzer/homebrew-tap, file Casks/deploy-center.rb).
#   scripts/homebrew-cask.sh                      VERSION and the zip in dist/ (or build/)
#   scripts/homebrew-cask.sh 0.5.0 <sha256>
#   scripts/homebrew-cask.sh --write <tap-dir> [version [sha256]]
# With --write, the published zip is downloaded and must have the same SHA-256
# (--no-check skips that, e.g. before the release is up).
set -euo pipefail
cd "$(dirname "$0")/.."
die() { echo "homebrew-cask.sh: $*" >&2; exit 1; }

write="" check=1 pos=()
while [ $# -gt 0 ]; do
  case "$1" in
    --write) [ $# -ge 2 ] || die "--write needs the tap directory"; write="$2"; shift 2 ;;
    --no-check) check=0; shift ;;
    -h|--help) sed -n '2,/^[^#]/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option: $1" ;;
    *) pos+=("$1"); shift ;;
  esac
done
[ "${#pos[@]}" -le 2 ] || die "too many arguments"
version="${pos[0]:-$(cat VERSION)}"
sha="${pos[1]:-}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "not a version: $version"
if [ -z "$sha" ]; then
  zip=""
  for z in "dist/DeployCenter-${version}-universal.zip" "build/DeployCenter-${version}-universal.zip"; do
    [ -f "$z" ] && { zip="$z"; break; }
  done
  [ -n "$zip" ] || die "no DeployCenter-${version}-universal.zip in dist/ or build/; run ./release.sh first or pass the sha256"
  sha="$(shasum -a 256 "$zip" | cut -d' ' -f1)"
fi
[[ "$sha" =~ ^[0-9a-f]{64}$ ]] || die "not a SHA-256: $sha"

# Forks release under their own name: RELEASE_REPO=owner/name (release.sh passes it on).
repo="${RELEASE_REPO:-Pschmetzer/deploy-center}"
url="https://github.com/${repo}/releases/download/v${version}/DeployCenter-${version}-universal.zip"
# What the app itself is offered: its Sparkle feed. A fork has no feed here, so its releases are asked.
if [ "$repo" = Pschmetzer/deploy-center ]; then
  livecheck='    url "https://deploycenter.app/appcast.xml"
    strategy :sparkle, &:short_version'
else
  livecheck='    url :url
    strategy :github_latest'
fi

# The oldest macOS comes from build.sh (MIN_OS), so the cask cannot say something else.
min_os="$(sed -n 's/^MIN_OS="\([0-9][0-9]*\)[."].*/\1/p' build.sh | head -n 1)"
case "$min_os" in
  13) macos_sym=ventura ;;
  14) macos_sym=sonoma ;;
  15) macos_sym=sequoia ;;
  26) macos_sym=tahoe ;;
  *) die "MIN_OS ${min_os:-?} in build.sh has no Homebrew name here; add it to the table in $0" ;;
esac

cask() {
cat <<CASK
cask "deploy-center" do
  version "${version}"
  sha256 "${sha}"

  url "https://github.com/${repo}/releases/download/v#{version}/DeployCenter-#{version}-universal.zip"
  name "Deploy Center"
  desc "Turn off Git auto-deploy on Vercel, Render and more, and deploy by hand"
  homepage "https://deploycenter.app/"

  livecheck do
${livecheck}
  end

  depends_on formula: "jq"
  depends_on macos: :${macos_sym}

  # The app updates itself (Sparkle, signed appcast on deploycenter.app), so "brew upgrade"
  # leaves it alone unless --greedy is given; brew still sees the new version via livecheck.
  auto_updates true

  app "Deploy Center.app"

  # Every launchd job of the app and the script (guard, autofix, perf, mcp ...) would call a deleted program
  # otherwise, and one with KeepAlive would be started again and again. The wildcards cover new jobs too.
  uninstall launchctl: [
              "app.deploycenter.*",
              "com.deploycenter.*",
            ],
            quit:      "app.deploycenter.mac"

  # ~/.config/deploys stays: it holds which repo each disconnected Vercel project came from.
  zap trash: [
    "~/Library/Application Support/app.deploycenter.mac",
    "~/Library/Caches/app.deploycenter.mac",
    "~/Library/HTTPStorages/app.deploycenter.mac",
    "~/Library/Logs/DeployCenter.log",
    "~/Library/Preferences/app.deploycenter.mac.plist",
    "~/Library/WebKit/app.deploycenter.mac",
  ]

  caveats <<~EOS
    Homebrew 6 installs from this tap only after you trust it once:
      brew trust pschmetzer/tap
    Without admin rights, install into your own Applications folder:
      brew install --cask --appdir="\$HOME/Applications" deploy-center
    The app does not put the deploys command into your Terminal on its own. For that, click
    Settings > Help > Install the deploys command, or:
      brew install pschmetzer/tap/deploys
  EOS
end
CASK
}

[ -n "$write" ] || { cask; exit 0; }

[ -d "$write" ] || die "no directory $write"
if [ "$check" = 1 ]; then
  got="$(curl -fsSL --connect-timeout 15 --max-time 300 --retry 3 "$url" | shasum -a 256 | cut -d' ' -f1)" || die "could not download $url"
  [ "$got" = "$sha" ] || die "the published zip has SHA-256 $got, not $sha ($url)"
fi
mkdir -p "$write/Casks"
cask > "$write/Casks/deploy-center.rb"
echo "Wrote $write/Casks/deploy-center.rb ($version)"
