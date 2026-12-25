#!/usr/bin/env bash
# This repo is public. Fails when a tracked file holds something personal: a home folder path,
# an Apple Team ID in a signing identity, Vercel team/project IDs, Render service IDs or keys,
# a token or private key, an email address, a word from your private list, or a file named *PRIVAT*.
# Images are checked by their name and their metadata (scripts/image-meta.py: text chunks, EXIF, GPS);
# what is visible in a screenshot still needs your eyes.
#   scripts/check-public.sh            checks all tracked files (CI runs this)
#   git log --format=%B A..B | scripts/check-public.sh --stdin    checks text on stdin
#   scripts/check-public.sh --commits <git rev-list arguments>    checks these commits: author and committer
#                                      address (no-reply only), message, private words and tokens in what they add
#   scripts/check-public.sh --tag <tag>    checks an annotated tag (tagger address, message)
#   scripts/check-public.sh --history  addresses, private words and tokens in every commit and tag (slow;
#                                      run it after you add a private word)
#   scripts/check-public.sh --dir <clone> [...]    the same for another git clone (the Homebrew tap)
# Private words: one per line in ${DEPLOYS_PRIVATE_WORDS:-~/.config/deploys/private-words} (never in
# the repo): your own project names, domains, people. Matched case-insensitively, as plain text.
# Empty lines and lines starting with # are ignored. CI has no such file; locally it catches what
# follows no pattern.
set -euo pipefail
usage() { echo "Usage: scripts/check-public.sh [--dir <clone>] [--stdin | --history | --tag <tag> | --commits <rev-list args>]" >&2; exit 2; }
mode=tree dir="" tag="" revs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --stdin) mode=stdin ;;
    --history) mode=history ;;
    --tag) [ $# -ge 2 ] || usage; mode=tag; tag="$2"; shift ;;
    --commits) [ $# -ge 2 ] || usage; mode=commits; shift; revs=("$@"); break ;;
    --dir) [ $# -ge 2 ] || usage; dir="$(cd "$2" && pwd)" || exit 2; shift ;;
    *) usage ;;
  esac
  shift
done
cd "$(dirname "$0")/.."
image_meta="$PWD/scripts/image-meta.py"   # found before --dir changes the folder

patterns=(
  '/Users/[A-Za-z0-9._-]+'                      # macOS home folders
  '/home/[a-z][a-z0-9._-]+([^A-Za-z0-9._-]|$)'  # Linux home folders, also at the end of a path
  'Developer ID Application: [^"]*\([A-Z0-9]{10}\)'  # a real Team ID (the placeholder is TEAMID)
  'TeamIdentifier=[A-Z0-9]{10}'                 # codesign -dv output
  'DEVELOPMENT_TEAM *= *"?[A-Z0-9]{10}'         # an Xcode project with the team filled in
  'team_[A-Za-z0-9]{20,}'                       # Vercel team ID
  'prj_[A-Za-z0-9]{20,}'                        # Vercel project ID
  '(srv|crn|usr|tea)-[a-z0-9]{16,}'             # Render IDs
)
# Placeholders that may appear in docs and examples.
# Shared: the system's shared folder, not a person. A whole path part: /Users/Shared-x is not it.
# On Linux: node (the Node images' user), runner (CI) and user are accounts, not people.
allowed='/(Users/(YOURNAME|you|me|name|Shared)|home/(YOURNAME|you|me|name|node|runner|user))([^A-Za-z0-9._-]|$)'
# A placeholder that climbs out again is no placeholder: /Users/me/../someone.
climb='/(Users|home)/[A-Za-z0-9._-]*/\.\./[A-Za-z0-9._-]'

# Tokens and keys. Tests carry made-up ones on purpose (to check the masking): in test folders a token
# passes when it says so itself (fake_token), and so does the header of a key block. Everywhere else none does.
tokens=(
  '\b(gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,})'   # GitHub
  '\bsk-ant-[A-Za-z0-9_-]{20,}'                                  # Anthropic
  '\bglpat-[A-Za-z0-9_-]{20,}'                                   # GitLab
  '\bAKIA[0-9A-Z]{16}\b'                                         # AWS access key
  '\bxox[abprs]-[A-Za-z0-9-]{10,}'                               # Slack
  '\brnd_[A-Za-z0-9]{20,}'                                       # Render API key
)
key_block='-----BEGIN ([A-Z]+ )*PRIVATE KEY-----'
fake_token='FAKE|EXAMPLE|NOTAREAL|LEAKED|SECRET|ABCDEFG|AAAAAAAA|BBBBBBBB'
# The masker (af_mask in lib/autofix.sh: logs, autofix, ai) knows more prefixes than the list above. Its list is read from
# that file itself, so a prefix added there is checked here the same day: one source (tests/cli-r12b-tests.sh runs a
# sample of every prefix through both). Needs perl, which the masker needs too.
mask_re="$( [ -f lib/autofix.sh ] && sed -n -e 's#^    s/\\b(\(sk-.*\))/\[masked\]/g;$#\1#p' -e 's#^    s/\\b(\(hf_.*\))\\b/\[masked\]/g;$#\1#p' lib/autofix.sh | paste -sd'|' - || true)"
is_test_path() { case "$1" in tests/*|*/tests/*|*/Tests/*|*/test/*) return 0 ;; *) return 1 ;; esac; }

# Email addresses: not after ":" or "/" (user:password@host in a URL), and not the placeholders,
# no-reply addresses or git@host remotes. The legal pages carry the contact address the law asks for.
email_at='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
email="(^|[^A-Za-z0-9._%+:/-])$email_at"
# The same after grep -n's "<line>:" in front.
email_n="^[0-9]+:(.*[^A-Za-z0-9._%+:/-])?$email_at"
# The allowed addresses are taken out of a line, one by one, so another address on the same line is still found.
email_ok='cursoragent@cursor\.com|git@[A-Za-z0-9.-]+|[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+\.)*(example|invalid|test|localhost)(\.[A-Za-z0-9-]+)*([^A-Za-z0-9.-]|$)|[A-Za-z0-9._%+-]*(noreply|no-reply)[A-Za-z0-9._%+-]*@[A-Za-z0-9.-]+|[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+\.)*(noreply|no-reply)[A-Za-z0-9.-]*'
email_files='^site/(impressum|datenschutz|privacy)\.html$'

words_file="${DEPLOYS_PRIVATE_WORDS:-$HOME/.config/deploys/private-words}"
words="" t="" texts=""
trap 'rm -f ${words:+"$words"} ${t:+"$t"} ${texts:+"$texts" "$texts.hits"}' EXIT
if [ -f "$words_file" ]; then
  # Without empty and comment lines: an empty pattern for grep -F matches every line.
  words="$(mktemp)"
  sed -e 's/^[[:space:]]*//; s/[[:space:]]*$//' "$words_file" | grep -vE '^(#|$)' > "$words" || true
  [ -s "$words" ] || { rm -f "$words"; words=""; }
fi

# One expression per group: a process per pattern and file adds up over a whole repo.
either() { local IFS='|'; echo "$*"; }
paths_re="$(either "${patterns[@]}")" tokens_re="$(either "${tokens[@]}")"

found=0
report() { while IFS= read -r line; do echo "$1:$line"; done <<<"$2"; found=1; }

# check <name> <file>: every rule against one file (or the text from stdin, saved to a file).
check() {
  local name="$1" file="$2" hits
  # Only the allowed paths are taken out of a line, so another path on the same line is still found.
  if hits="$(grep -nIE -e "$paths_re" "$file" | sed -E "s#${allowed}#<ok>\\4#g" | grep -E -e "$paths_re")"; then report "$name" "$hits"; fi
  if hits="$(grep -nIE -e "$climb" "$file")"; then report "$name" "$hits"; fi
  if is_test_path "$name"; then
    if hits="$(grep -noIE -e "$tokens_re" "$file" | grep -viE "$fake_token")"; then report "$name" "$(cut -d: -f1 <<<"$hits" | sed 's/$/: a token that does not look made up/')"; fi
  else
    if hits="$(grep -nIE -e "$tokens_re|$key_block" "$file")"; then report "$name" "$hits"; fi
    if [ -n "$mask_re" ] && command -v perl >/dev/null 2>&1 \
      && hits="$(RE="$mask_re" perl -ne 'BEGIN { $re = qr/\b($ENV{RE})/ } print "$.:$_" if -T $ARGV && /$re/' "$file")" && [ -n "$hits" ]; then
      report "$name" "$hits"
    fi
  fi
  if ! [[ "$name" =~ $email_files ]] && hits="$(grep -nIE -e "$email" "$file" | sed -E "s#${email_ok}#<ok>#g" | grep -E -e "$email_n")"; then
    report "$name" "$hits"
  fi
  if [ -n "$words" ] && hits="$(grep -nIiF -f "$words" "$file")"; then
    # The line itself may hold the private word: say only where, not what.
    report "$name" "$(cut -d: -f1 <<<"$hits" | sed 's/$/: a word from your private list/')"
  fi
  return 0
}

# mask_re is read from this repo's lib/autofix.sh (above); what is checked may be another clone.
if [ -n "$dir" ]; then cd "$dir"; fi

# Commit addresses end up public and stay in the history: only no-reply ones. The address is never printed.
id_ok='@users\.noreply\.github\.com$|^noreply@(anthropic|github)\.com$'
identity() {  # identity <what> <role> <address>
  [ -n "${DEPLOYS_SKIP_IDENTITY:-}" ] && return 0
  grep -qE "$id_ok" <<<"$3" || { echo "$1: the $2 address is not a no-reply address"; found=1; }
}

# What a commit adds: its names and new lines (removed lines and the diff's context lines are left out).
added() { git show -s --format='%an%n%cn' "$1"; git show --no-color --format= "$1" | grep '^+' || true; }
# Is there a token in what these commits add (git show or git log -p arguments)? In test folders
# a made-up one (fake_token) and a key block's header pass.
tests_paths=(tests '*/tests/*' '*/Tests/*' '*/test/*')
adds_token() {
  git "$@" --no-color --format= -- . ':(exclude)tests' ':(exclude)*/tests/*' ':(exclude)*/Tests/*' \
      ':(exclude)*/test/*' ':(exclude)scripts/check-public.sh' | grep '^+' | grep -E "${token_args[@]}" -e "$key_block" >/dev/null && return 0
  git "$@" --no-color --format= -- "${tests_paths[@]}" | grep '^+' | grep -oE "${token_args[@]}" | grep -viE "$fake_token" >/dev/null
}
token_args=()
for p in "${tokens[@]}"; do token_args+=(-e "$p"); done

# check_added <commit>: private words, tokens and private files in what it brings.
check_added() {
  local short="${1:0:10}" f
  if [ -n "$words" ] && added "$1" | grep -iF -f "$words" >/dev/null; then
    echo "commit $short: a word from your private list in what it adds"; found=1
  fi
  if adds_token show "$1"; then echo "commit $short: a token or private key in what it adds"; found=1; fi
  while IFS= read -r f; do
    case "${f##*/}" in *PRIVAT*) echo "commit $short: adds $f (its name says PRIVAT)"; found=1 ;; esac
  done < <(git show --format= --name-only --diff-filter=AR "$1")
}

check_tag() {  # check_tag <tag or tag object>: only an annotated tag has an address and a message
  local body
  [ "$(git cat-file -t "$1")" = tag ] || return 0
  body="$(git cat-file -p "$1")"
  identity "tag $1" tagger "$(sed -n 's/^tagger .*<\(.*\)>.*/\1/p' <<<"$body" | head -n 1)"
  t="$(mktemp)"; sed -e '1,/^$/d' <<<"$body" > "$t"; check "tag $1" "$t"; rm -f "$t"
}

finish() {  # finish <what was checked>
  if [ "$found" = 1 ]; then echo "check-public.sh: personal data in $1 (above)." >&2; exit 1; fi
  echo "No personal data found in $1."
  exit 0
}

case "$mode" in
  stdin)
    t="$(mktemp)"; cat > "$t"
    check stdin "$t"
    finish "the text on stdin" ;;
  tag)
    check_tag "$tag"
    finish "the tag" ;;
  commits)
    list="$(git rev-list "${revs[@]}")" || { echo "check-public.sh: git rev-list failed" >&2; exit 2; }
    for c in $list; do
      identity "commit ${c:0:10}" author "$(git show -s --format=%ae "$c")"
      identity "commit ${c:0:10}" committer "$(git show -s --format=%ce "$c")"
      t="$(mktemp)"; git show -s --format=%B "$c" > "$t"; check "commit ${c:0:10} message" "$t"; rm -f "$t"
      check_added "$c"
    done
    finish "these commits" ;;
  history)
    while read -r c ae ce; do
      identity "commit $c" author "$ae"
      identity "commit $c" committer "$ce"
    done < <(git log --all --abbrev=10 --format='%h %ae %ce')
    # One pass over everything first; commit by commit only when something is in there.
    hit=0
    if [ -n "$words" ] && git log --all --no-color -p --format='%an%n%cn%n%B' | grep -iF -f "$words" >/dev/null; then hit=1; fi
    if adds_token log --all -p; then hit=1; fi
    if [ "$hit" = 1 ]; then
      for c in $(git rev-list --all); do
        check_added "$c"
        if [ -n "$words" ] && git show -s --format=%B "$c" | grep -iF -f "$words" >/dev/null; then
          echo "commit ${c:0:10}: a word from your private list in its message"; found=1
        fi
      done
    fi
    for c in $(git for-each-ref --format='%(refname:short)' refs/tags); do check_tag "$c"; done
    finish "the history" ;;
esac

# Every rule in check() needs a line that one of these finds, so one pass over all files names the few that
# check() has to look at. (Each file on its own took some fifteen processes: minutes on a busy Mac.)
raw="$paths_re|$climb|$tokens_re|$key_block|$email${mask_re:+|\\b($mask_re)}"
# shellcheck disable=SC2016 # perl and the inner shell read these; grep's 1 is "nothing found", more is an error
suspects() {  # suspects <file with NUL separated names>
  command -v perl >/dev/null 2>&1 || { cat "$1"; return; }
  RE="$raw" xargs -0 perl -ne 'BEGIN { $re = qr/$ENV{RE}/ } if (/$re/) { print "$ARGV\0"; close ARGV }' -- < "$1" || return 1
  [ -z "$words" ] || xargs -0 sh -c 'grep "$@"; [ $? -lt 2 ]' sh --null -lIiF -f "$words" -- < "$1"
}

texts="$(mktemp)"
while IFS= read -r -d '' file; do
  case "${file##*/}" in *PRIVAT*) echo "$file: a private file is tracked (its name says PRIVAT)"; found=1 ;; esac
  [ "$file" = scripts/check-public.sh ] && continue
  [ -f "$file" ] || continue
  case "$file" in
    *.png|*.jpg|*.jpeg|*.gif|*.webp)
      t="$(mktemp)"; printf '%s\n' "$file" > "$t"
      python3 -I "$image_meta" "$file" >> "$t" || { echo "$file: could not read its metadata"; found=1; }
      check "$file" "$t"
      if grep -qx 'EXIF GPS position' "$t"; then echo "$file: its EXIF names where the picture was taken (GPS)"; found=1; fi
      rm -f "$t"; t=""
      continue ;;
    *.icns|*.ico) continue ;;
  esac
  printf '%s\0' "$file" >> "$texts"
done < <(git ls-files -z)
if [ -s "$texts" ]; then
  suspects "$texts" > "$texts.hits" || { echo "check-public.sh: could not search the files" >&2; exit 2; }
  while IFS= read -r -d '' file; do check "$file" "$file"; done < <(LC_ALL=C sort -zu "$texts.hits")
fi

if [ "$found" = 1 ]; then
  echo "check-public.sh: personal data in tracked files (above). Replace it with a placeholder." >&2
  exit 1
fi
echo "No personal data found in tracked files."
