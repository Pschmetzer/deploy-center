# shellcheck shell=bash
# lib/x-bitbucket.sh — `deploys bitbucket`: the Bitbucket token in the keychain (lib/bitbucket.sh reads with it).
#
#   deploys bitbucket set-token      a token from stdin: a repository or workspace access token, or with BITBUCKET_EMAIL an API token
#   deploys bitbucket forget-token
#
# Sourced by deploys; uses die, die_usage, require_write, key_shape_ok, bitbucket_api.
# x-command: bitbucket | the Bitbucket token for branch heads, comparisons and pull requests | deploys bitbucket set-token | forget-token

x_bitbucket_main() {
  local usage="Usage: pbpaste | deploys bitbucket set-token | deploys bitbucket forget-token" key=""
  [ "$#" = 1 ] || die_usage "$usage"
  case "$1" in
    set-token)
      require_write "bitbucket set-token"
      if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
      key="$(printf '%s' "$key" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
      [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys bitbucket set-token"
      key_shape_ok "$key" || die "That does not look like a Bitbucket token"
      ( BITBUCKET_TOKEN="$key" bitbucket_api "repositories?role=member&pagelen=1" >/dev/null 2>&1 ) \
        || die "Bitbucket did not accept that token; nothing was saved"
      printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$BITBUCKET_KEYCHAIN" "$key" | security -i >/dev/null \
        || die "The token works, but could not be saved in the keychain"
      echo "Bitbucket token saved and working." ;;
    forget-token)
      require_write "bitbucket forget-token"
      security delete-generic-password -a "${USER:-$(id -un)}" -s "$BITBUCKET_KEYCHAIN" >/dev/null 2>&1 || die "No Bitbucket token is saved."
      echo "Bitbucket token removed from the keychain." ;;
    *) die_usage "$usage" ;;
  esac
}
