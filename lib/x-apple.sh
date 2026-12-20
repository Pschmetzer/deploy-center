# shellcheck shell=bash
# lib/x-apple.sh — `deploys apple`: the App Store Connect data an iPhone app upload needs, kept in one place.
#
#   deploys apple [status] [--json]          what is saved and what is still missing
#   deploys apple set team|key-id|issuer <value>
#   deploys apple import-key <AuthKey_XXXX.p8>  copies the key to ~/.appstoreconnect/private_keys (mode 600), saves its id
#   deploys apple flags                      the three xcodebuild flags for -allowProvisioningUpdates, one per line
#
# apple.json in the config folder holds {teamId, keyId, issuerId, keyPath}. None of these is a secret; the key file is,
# so it stays in Apple's own folder with mode 600 and is never printed. ios/build.sh reads this file, so an upload needs
# no Apple ID in Xcode and no question to the person. The same data serves every app of the team.
# x-command: apple | App Store Connect data for iPhone app uploads (team, API key, issuer), saved once | deploys apple [status|set <field> <value>|import-key <file.p8>|flags] [--json]

apple_file() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/apple.json"; }
apple_keydir() { echo "${APPLE_KEY_DIR:-$HOME/.appstoreconnect/private_keys}"; }
apple_get() { jq -r --arg k "$1" '.[$k] // empty' "$(apple_file)" 2>/dev/null || true; }
apple_set() {
  local f cur t; f="$(apple_file)"; cur='{}'
  if [ -f "$f" ]; then cur="$(jq -c 'if type == "object" then . else error("x") end' "$f" 2>/dev/null)" || { echo "Cannot read $f" >&2; return 1; }; fi
  mkdir -p "$(dirname "$f")" && t="$(mktemp "$f.XXXXXX")" || return 1
  jq -c --arg k "$1" --arg v "$2" '.[$k] = $v' <<<"$cur" > "$t" && mv "$t" "$f" || { rm -f "$t"; return 1; }
}

apple_status() {
  local team key issuer path missing=()
  team="$(apple_get teamId)"; key="$(apple_get keyId)"; issuer="$(apple_get issuerId)"; path="$(apple_get keyPath)"
  [ -n "$team" ] || missing+=("team (deploys apple set team <TEAMID>, 10 characters, App Store Connect → Membership)")
  [ -n "$key" ] && [ -n "$path" ] && [ -f "$path" ] || missing+=("API key (deploys apple import-key ~/Downloads/AuthKey_XXXX.p8)")
  [ -n "$issuer" ] || missing+=("issuer (deploys apple set issuer <id>, App Store Connect → Users and Access → Integrations → App Store Connect API, above the key list)")
  if [ "${json:-0}" = 1 ]; then
    jq -n --arg t "$team" --arg k "$key" --arg i "$issuer" --arg p "$path" --argjson ok "$([ ${#missing[@]} = 0 ] && echo true || echo false)" \
      --argjson found "$([ -n "$path" ] && [ -f "$path" ] && echo true || echo false)" \
      '{teamId: $t, keyId: $k, issuerId: $i, keyPath: $p, keyFound: $found, ready: $ok}'
    return 0
  fi
  echo "Team:   ${team:-—}"
  echo "Key:    ${key:-—}$([ -n "$path" ] && { [ -f "$path" ] && echo "  ($path)" || echo "  (file missing: $path)"; })"
  echo "Issuer: ${issuer:-—}"
  if [ ${#missing[@]} = 0 ]; then echo "Ready: ios/build.sh --archive && ios/build.sh --upload needs nothing else."
  else echo "Missing:"; printf '  - %s\n' "${missing[@]}"; fi
}

x_apple_main() {
  local json="${json:-0}" args=()
  for a in "$@"; do case "$a" in --json) json=1 ;; *) args+=("$a") ;; esac; done
  set -- ${args[@]+"${args[@]}"}
  case "${1:-status}" in
    status) apple_status ;;
    set)
      local field="${2:-}" v="${3:-}"
      case "$field" in
        team) [[ "$v" =~ ^[A-Z0-9]{10}$ ]] || die_usage "team: 10 capital letters or digits"; apple_set teamId "$v" ;;
        key-id) [[ "$v" =~ ^[A-Z0-9]{8,12}$ ]] || die_usage "key-id: the id in AuthKey_<id>.p8"; apple_set keyId "$v" ;;
        issuer) [[ "$v" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]] || die_usage "issuer: a UUID like 69a6de7e-…"
                apple_set issuerId "$(tr 'A-F' 'a-f' <<<"$v")" ;;
        *) die_usage "Usage: deploys apple set team|key-id|issuer <value>" ;;
      esac
      apple_status ;;
    import-key)
      local src="${2:-}" base id dir dst
      [ -f "$src" ] || die_usage "Usage: deploys apple import-key <AuthKey_XXXX.p8>"
      base="$(basename "$src")"; id="$(sed -n 's/^AuthKey_\([A-Z0-9]*\)\.p8$/\1/p' <<<"$base")"
      [ -n "$id" ] || die_usage "the file name must be AuthKey_<id>.p8, as App Store Connect gives it"
      grep -q "BEGIN PRIVATE KEY" "$src" || die_usage "$base is not an App Store Connect key"
      dir="$(apple_keydir)"; dst="$dir/$base"
      ( umask 077; mkdir -p "$dir" ) && cp "$src" "$dst" && chmod 600 "$dst" || { echo "Cannot copy the key to $dir" >&2; return 1; }
      apple_set keyId "$id" && apple_set keyPath "$dst"
      echo "Key $id saved to $dst (mode 600). The original stays where it is."
      apple_status ;;
    flags)
      local key issuer path; key="$(apple_get keyId)"; issuer="$(apple_get issuerId)"; path="$(apple_get keyPath)"
      [ -n "$key" ] && [ -n "$issuer" ] && [ -f "$path" ] || { echo "Not complete: deploys apple status" >&2; return 1; }
      printf '%s\n' -authenticationKeyPath "$path" -authenticationKeyID "$key" -authenticationKeyIssuerID "$issuer" ;;
    -h|--help|help) echo "Usage: deploys apple [status|set team|key-id|issuer <value>|import-key <file.p8>|flags] [--json]" ;;
    *) die_usage "Usage: deploys apple [status|set team|key-id|issuer <value>|import-key <file.p8>|flags] [--json]" ;;
  esac
}
